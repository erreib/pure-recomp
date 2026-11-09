#!/bin/bash
# The log file check (task 510): guards the redirect in src/host/pure_main.cpp (a run with no console or terminal writes
# stdout and stderr to PureNative.log in the data folder, the previous run's kept as PureNative-previous.log), the
# switches PURE_LOG_FILE and PURE_PERF_LOG (patch 0037-perf-log-switch) and the banner's `[pure] host:` line. Headless
# runs of the frontend route (config/pad_scripts/frontend.txt, the null GE backend, unpaced; a few seconds each), each
# lane PASS or FAIL:
#   file      PURE_LOG_FILE=DIR/run.log, twice under tools/run_boot.py: the file exists, its first lines hold the
#             `[pure] host:` line, it holds the run's `[pure] sixty fps`, `[pure] display rate` and `[pure] display:`
#             lines, `[perf]` lines (PURE_PERF_LOG defaulted by the redirect, the Performance row Off) and the run's
#             `[pure] exit at frame`; after the second run DIR/run-previous.log is the first run's log, byte for byte;
#   off       PURE_LOG_FILE=0, the program started directly with stdout to a pipe: the pipe gets the banner and the
#             frame exit, and no PureNative.log appears in the run's data folder;
#   terminal  no switch, under tools/run_boot.py (a pty, a pseudoconsole on Windows): no PureNative.log appears in the
#             data folder, the folded log starts with the `[pure] host:` line, ends at the frame exit and holds no
#             `[perf]` line (the developer build prints as before).
#   tools/log_file_check.sh [--out DIR]     (default out/log_file_check, removed first)
# The data directories are DIR/data_<lane>. Waits while another PureNative runs (one game at a time). Prints a line per
# lane and `log_file_check: PASS` or `FAIL`; exit 0 only on PASS.
set -u
cd "$(dirname "$0")/.."
export PURE_ROOT="$PWD"
. tools/env.sh
. tools/lib.sh

FRAMES=3000

OUT=
usage() {
  echo "usage: tools/log_file_check.sh [--out DIR]"
  exit 2
}
while [ $# -gt 0 ]; do
  case $1 in
    --out) [ $# -ge 2 ] || usage; OUT=$2; shift 2 ;;
    -h|--help) usage ;;
    *) echo "log_file_check: unknown argument $1"; usage ;;
  esac
done
OUT=${OUT:-out/log_file_check}
need_game
unset PURE_LOG_FILE PURE_PERF_LOG PURE_PERF PURE_FRAME_LOG PURE_EXIT_AT_FRAME PURE_DATA_DIR

rm -rf "$OUT"
mkdir -p "$OUT"
echo "log_file_check: the frontend route to flip $FRAMES, headless, out $OUT"

boot() {   # boot NAME DATA_DIR [run_boot args...]: one run under run_boot, its folded log OUT/NAME.log
  local name=$1 data=$2
  shift 2
  wait_game log_file_check || exit 2
  local t0=$SECONDS
  python3 tools/run_boot.py --shell headless --script config/pad_scripts/frontend.txt --frames "$FRAMES" \
    --data-dir "$data" "$@" "$OUT/$name.log" > "$OUT/$name.stdout" 2>&1
  echo "$?" > "$OUT/$name.rc"
  echo "log_file_check: run $name: run_boot exit $(cat "$OUT/$name.rc"), $((SECONDS - t0)) s"
}

# file: two runs to the one file; the first run's log is kept to compare with run-previous.log.
boot file1 "$OUT/data_file" --env PURE_LOG_FILE="$OUT/run.log"
[ -f "$OUT/run.log" ] && cp "$OUT/run.log" "$OUT/first_run.log"
boot file2 "$OUT/data_file" --env PURE_LOG_FILE="$OUT/run.log"

# off: the program itself, stdout a pipe, the environment run_boot would give a headless run.
wait_game log_file_check || exit 2
t0=$SECONDS
mkdir -p "$OUT/data_off"
env PURE_LOG_FILE=0 PURE_DATA_DIR="$OUT/data_off" PURE_GAME_DIR="$PWD/game" PURE_NO_RENDER=1 PURE_NO_AUDIO=1 \
  PURE_SHELL=headless PURE_GE_BACKEND=null PURE_EXIT_AT_FRAME="$FRAMES" timeout 120 "$EXE" 2>&1 | cat > "$OUT/off.log"
echo "log_file_check: run off: exit ${PIPESTATUS[0]}, $((SECONDS - t0)) s"

# terminal: no switch, under run_boot's pty.
boot terminal "$OUT/data_terminal"

python3 - "$OUT" "$FRAMES" <<'EOF' | tee "$OUT/summary.txt"
import os, sys

out, frames = sys.argv[1], int(sys.argv[2])
ok_all = True
HEAD = 5   # the banner's host line must be among a run's first lines


def read(path):
    if not os.path.exists(path):
        return None
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read().splitlines()


def report(name, problems, detail):
    global ok_all
    ok_all &= not problems
    print(f"log_file_check: {name}: {'PASS' if not problems else 'FAIL'} ({detail})")
    for p in problems:
        print(f"  {p}")


def has(lines, prefix):
    return any(l.startswith(prefix) for l in lines)


def host_first(lines, problems, what):
    if not any(l.startswith("[pure] host: ") for l in lines[:HEAD]):
        problems.append(f"no [pure] host: line in the first {HEAD} lines of {what}")


def exited(lines, problems, what):
    if not has(lines, f"[pure] exit at frame {frames}"):
        problems.append(f"{what} does not reach the frame exit at {frames}")


# file
problems = []
log = read(f"{out}/run.log")
previous = read(f"{out}/run-previous.log")
first = read(f"{out}/first_run.log")
perf = 0
if log is None:
    problems.append("run.log was not written")
else:
    host_first(log, problems, "run.log")
    for prefix in ("[pure] sixty fps", "[pure] display rate", "[pure] display: "):
        if not has(log, prefix):
            problems.append(f"no {prefix!r} line in run.log")
    perf = sum(l.startswith("[perf] ") for l in log)
    if perf == 0:
        problems.append("no [perf] line in run.log")
    exited(log, problems, "run.log")
if first is None:
    problems.append("the first run wrote no run.log")
elif previous is None:
    problems.append("run-previous.log is missing after the second run")
elif previous != first:
    problems.append("run-previous.log is not the first run's log")
else:
    host_first(previous, problems, "run-previous.log")
report("file", problems, f"{len(log or [])} lines, {perf} [perf] lines; previous {len(previous or [])} lines")

# off
problems = []
lines = read(f"{out}/off.log") or []
host_first(lines, problems, "the pipe's output")
exited(lines, problems, "the pipe's output")
made = [n for n in os.listdir(f"{out}/data_off") if n.endswith(".log")]
if made:
    problems.append(f"log files made: {made}")
report("off", problems, f"{len(lines)} lines through the pipe, log files in the data folder: {len(made)}")

# terminal
problems = []
lines = read(f"{out}/terminal.log") or []
host_first(lines, problems, "run_boot's log")
exited(lines, problems, "run_boot's log")
perf = sum(l.startswith("[perf] ") for l in lines)
if perf:
    problems.append(f"{perf} [perf] lines without a switch")
data = f"{out}/data_terminal"
made = [n for n in os.listdir(data) if n.endswith(".log")] if os.path.isdir(data) else []
if made:
    problems.append(f"log files made: {made}")
report("terminal", problems, f"{len(lines)} lines on the pty, log files in the data folder: {len(made)}")

print(f"log_file_check: {'PASS' if ok_all else 'FAIL'}")
sys.exit(0 if ok_all else 1)
EOF
exit "${PIPESTATUS[0]}"
