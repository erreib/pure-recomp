#!/bin/bash
# The stall watchdog check (task 509): guards patch 0035-stall-watchdog (upstream's stall watchdog, PortableKit
# fe86456 and 56cb885) and the test switch PURE_TEST_STALL_AT_FLIP (src/profile/test_hooks.cpp). Three headless runs
# of the frontend route (config/pad_scripts/frontend.txt, the null GE backend, unpaced, to flip 2100; a few seconds
# each, the stall lane eight more), each PASS or FAIL:
#   quiet  no switch, the default watchdog (five seconds): no `[stall]` line, so a boot and the frontend's loads go
#          without five seconds between two flips;
#   stall  PURE_TEST_STALL_AT_FLIP=400 (the flipping thread waits 8 s of real time after flip 400, every guest thread
#          blocked) with PURE_STALL_WATCHDOG=2: `[stall]` lines appear after `[pure] stall at flip 400: begins`, the
#          first saying "no frame for X s" with X at most 4 (the watchdog's own measure of the real time since the last
#          flip, the stall's start); they name a thread with its pc (the idle loop's Kernel::dump_state) or give the
#          seconds since the last frame (the watchdog thread's report); a `[pure] frame` line follows the stall's end
#          and the run ends at flip 2100 (`[pure] exit at frame 2100`, exit 0);
#   off    the same with PURE_STALL_WATCHDOG=0: the stall happens (its begins and ends lines) and no `[stall]` line.
#   tools/stall_watchdog_check.sh [--out DIR]     (default out/stall_watchdog_check, removed first)
# Each lane's log is DIR/<lane>.log (tools/run_boot.py's folded log). The data directory is
# out/data/stall_watchdog_check. Waits while another PureNative runs (one game at a time). Prints a line per lane and
# `stall_watchdog_check: PASS` or `FAIL`; exit 0 only on PASS.
set -u
cd "$(dirname "$0")/.."
export PURE_ROOT="$PWD"
. tools/env.sh
. tools/lib.sh

FRAMES=2100
STALL_AT=400

OUT=
usage() {
  echo "usage: tools/stall_watchdog_check.sh [--out DIR]"
  exit 2
}
while [ $# -gt 0 ]; do
  case $1 in
    --out) [ $# -ge 2 ] || usage; OUT=$2; shift 2 ;;
    -h|--help) usage ;;
    *) echo "stall_watchdog_check: unknown argument $1"; usage ;;
  esac
done
OUT=${OUT:-out/stall_watchdog_check}
need_game
unset PURE_STALL_WATCHDOG PURE_TEST_STALL_AT_FLIP PURE_FRAME_LOG PURE_EXIT_AT_FRAME

rm -rf "$OUT"
mkdir -p "$OUT"
echo "stall_watchdog_check: the frontend route to flip $FRAMES, headless, out $OUT"

run_lane() {
  local lane=$1
  shift
  wait_game stall_watchdog_check || exit 2
  local t0=$SECONDS
  python3 tools/run_boot.py --shell headless --script config/pad_scripts/frontend.txt --frames "$FRAMES" \
    --data-dir out/data/stall_watchdog_check --env PURE_FRAME_LOG=100 "$@" "$OUT/$lane.log" > "$OUT/$lane.stdout" 2>&1
  echo "$?" > "$OUT/$lane.rc"
  echo "stall_watchdog_check: lane $lane: run_boot exit $(cat "$OUT/$lane.rc"), $((SECONDS - t0)) s"
}

run_lane quiet
run_lane stall --env PURE_TEST_STALL_AT_FLIP=$STALL_AT --env PURE_STALL_WATCHDOG=2
run_lane off --env PURE_TEST_STALL_AT_FLIP=$STALL_AT --env PURE_STALL_WATCHDOG=0

python3 - "$OUT" "$FRAMES" "$STALL_AT" <<'EOF' | tee "$OUT/summary.txt"
import re, sys

out, frames, stall_at = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
ok_all = True


def lane(name):
    with open(f"{out}/{name}.log", encoding="utf-8", errors="replace") as f:
        lines = f.read().splitlines()
    rc = open(f"{out}/{name}.rc").read().strip()
    return lines, rc


def report(name, problems, detail):
    global ok_all
    ok_all &= not problems
    print(f"stall_watchdog_check: {name}: {'PASS' if not problems else 'FAIL'} ({detail})")
    for p in problems:
        print(f"  {p}")


def ended(lines, rc, problems):
    if rc != "0" or not any(l.startswith(f"[pure] exit at frame {frames}") for l in lines):
        problems.append(f"the run did not end at flip {frames} (run_boot exit {rc})")


def stall_lines(lines):
    return [l for l in lines if l.startswith("[stall]")]


# quiet: the default watchdog says nothing in an ordinary run.
lines, rc = lane("quiet")
problems = []
ended(lines, rc, problems)
quiet = stall_lines(lines)
if quiet:
    problems.append(f"{len(quiet)} [stall] lines, the first: {quiet[0]}")
report("quiet", problems, f"{len(quiet)} [stall] lines")

# stall: the watchdog reports within 4 s, names threads or the time since the last frame, and the run goes on.
lines, rc = lane("stall")
problems = []
ended(lines, rc, problems)
begins = next((i for i, l in enumerate(lines) if l.startswith(f"[pure] stall at flip {stall_at}: begins")), None)
ends = next((i for i, l in enumerate(lines) if l.startswith(f"[pure] stall at flip {stall_at}: ends")), None)
if not any(l.startswith(f"[pure] TEST SWITCH: stall at flip {stall_at}") for l in lines):
    problems.append("no TEST SWITCH line")
stalls = stall_lines(lines)
first_s = None
if begins is None or ends is None:
    problems.append("the stall's begins or ends line is missing")
elif not stalls:
    problems.append("no [stall] line")
else:
    first = next(i for i, l in enumerate(lines) if l.startswith("[stall]"))
    if first < begins:
        problems.append(f"a [stall] line before the stall: {lines[first]}")
    m = re.search(r"no frame for ([0-9.]+) s", lines[first])
    if not m:
        problems.append(f"the first [stall] line gives no time: {lines[first]}")
    else:
        first_s = float(m.group(1))
        if first_s > 4.0:
            problems.append(f"the first [stall] line came {first_s} s after the last frame (over 4 s)")
    threads = [l for l in stalls if re.match(r"\[stall\] thread \d+ '.*' .* pc 0x[0-9A-F]{8}", l)]
    no_frame = [l for l in stalls if re.search(r"no frame for [0-9.]+ s after \d+ frames", l)]
    if not threads and not no_frame:
        problems.append("no [stall] line names a thread with its pc or the seconds since the last frame")
    if not any(re.match(r"\[pure\] frame \d+", l) for l in lines[ends:]):
        problems.append("no [pure] frame line after the stall's end")
report("stall", problems,
       f"{len(stalls)} [stall] lines, the first {first_s} s after the last frame" if stalls else "no [stall] line")

# off: PURE_STALL_WATCHDOG=0 silences it through the same stall.
lines, rc = lane("off")
problems = []
ended(lines, rc, problems)
if not any(l.startswith(f"[pure] stall at flip {stall_at}: ends") for l in lines):
    problems.append("the stall did not happen (no ends line)")
off = stall_lines(lines)
if off:
    problems.append(f"{len(off)} [stall] lines, the first: {off[0]}")
report("off", problems, f"{len(off)} [stall] lines")

print(f"stall_watchdog_check: {'PASS' if ok_all else 'FAIL'}")
sys.exit(0 if ok_all else 1)
EOF
exit "${PIPESTATUS[0]}"
