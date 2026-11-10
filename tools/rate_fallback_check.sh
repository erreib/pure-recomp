#!/bin/bash
# The race rate fallback check (task 507, GitHub issues 1 and 4; docs/timing.md "The race rate fallback (task 507)"):
# on a host that cannot hold the race's rate, src/profile/rate_fallback.cpp steps the race's vblank down (59.94 Hz to
# 29.97 Hz at Original) so the race keeps real time, and back up when the host has room again.
#   tools/rate_fallback_check.sh [--cost MS] [--out DIR]
#   --cost  the simulated host's cost a race flip, PURE_TEST_FRAME_COST_MS (default COST): it must miss 59.94 Hz
#           (16.68 ms a frame) and hold 29.97 (33.37 ms).
#   --out   default out/rate_fallback_check; removed first.
# Four Single Race cells of Vineta K through tools/campaign_sweep.py single_race vineta_k --no-damage (the follower
# the shield check uses), headless (the Metal backend on macOS, the null one on Windows: purelib.port.BLIND), each
# held to real time from flip PACED_FROM (before the race load, where the race backend appears, so the load, the
# countdown and the race are paced; the menus before it run unpaced) with PURE_PERF=log and PURE_TRACE_RATE=1 (the
# fallback's reading of each measured second, `[pure] race rate second N: speed ... real_ms=R t=T`), each in
# <out>/<lane>/:
#   none   no cost: PASS when no `[pure] race rate:` step line and the paced race's median speed is at least SPEED.
#          Every lane: a step down whose two seconds hold one under half speed is a host stall (the rig's desktop
#          stalls the guest for 0.2 to 1 s now and then: a build, a background app), which the fallback answers as
#          designed; it is printed, not failed, when the step back up follows within UP_WITHIN s and the game runs
#          at 60 fps again after it (the median `game` of the five seconds after a step up at least 50: the held
#          frames ran the flash countdown negative once and the race stayed at 30, 2026-11-10).
#   cost   PURE_TEST_FRAME_COST_MS=COST: one step, 59.94 Hz -> 29.97 Hz, by race clock STEP_BY s (before the race
#          clock runs counts), after it a median speed of at least SPEED and the game clock within CLOCK_PCT of real
#          time (the race records' clock against the trace lines' real_ms, from SETTLE s after the step), no step up.
#   off    PURE_TEST_FRAME_COST_MS=COST:COST_FROM:OFF_FLIP (the cost ends at flip OFF_FLIP), no sound (the --sound
#          lanes below judge the sink; a run with [audio] lines is still read): the step down as in `cost`, then one
#          step up, 29.97 Hz -> 59.94 Hz, within UP_WITHIN s of real time after the cost ends, and no other step; the
#          race's resyncs, if any (the `[audio]` lines after `[pure] paced from frame`, channel restarts apart) in the audio seconds about each
#          step (one before its line to two after) at most one over the race's median second (headless, the sink
#          snaps its producers about ten times a second at every rate, before and after the cost: task 507).
#   legacy PURE_RATE_FALLBACK=0 with the cost: the off line, no step, and a median speed under LEGACY_SPEED (today's
#          slow motion).
# Every lane: the step lines only in the race (after the race's `player object` line), and the sweep's outcome.
# Physics against `none` (the brief's escalation figures, bounded here): the standing start's mean km/h about race
# clock 0.5, 1.0 and 1.5 s within START_PCT in `cost` and `off`; the mean lap and the contacts are printed (the lap
# bound LAP_PCT is gross: the follower's, see it), `legacy`'s too. Prints every figure, `rate_fallback_check: PASS ...` or `FAIL ...` last; exit 0 only on PASS (2 for a
# usage error). Waits up to 600 s while another PureNative runs (one game at a time). About 3 minutes a lane.
set -u
cd "$(dirname "$0")/.."
export PURE_ROOT="$PWD"
. tools/env.sh
. tools/lib.sh

COST=18           # ms a race flip: misses 16.68 ms (the guest's own 5 to 7 ms on top), holds 33.37 ms with 15 ms of
                  # room (at 22 the room was 11 ms, under the guest's 12 ms stretches: the hold then read 96%)
COST_FROM=6700    # the cost starts here: the race clock has run 3 to 8 s by then (its start flip varies by run; at
                  # 6250 one run stepped at race clock 0.82 s, inside the standing start the bins read)
OFF_FLIP=7650     # lane off: the cost ends here, 950 flips after it started (about 30 s of race clock: 1.5 s
                  # at 59.94 Hz to the step, then 29.97 Hz; flips count frames, not vblanks)
SOUND_OFF=7450    # the sound lanes' cost ends here (750 flips: about 23 s of race clock)
PACED_FROM=5650   # before the race load (the backend appears at about flip 5700 on this route)
SPEED=0.97        # the median speed of a held race
LEGACY_SPEED=0.70
STEP_BY=3.0       # the step down by this race clock (s)
SETTLE=2.0        # seconds after a step before the speed and the clock are measured
CLOCK_PCT=0.03
UP_WITHIN=10.0
START_PCT=0.03
LAP_PCT=0.50      # a gross bound only (the race not run): the lap times measure the sweep's follower, not the
                  # physics. It steers every 10 flips, 3 times a second at 30 fps, and hits more walls: over five
                  # runs (2026-11-09 and 10) the mean lap followed the contacts in both lanes (none 38 contacts 62.4 s
                  # to 55 contacts 65.8 s; cost 49 contacts 66.3 s to 66 contacts 77.3 s, +0.3% to +24% against
                  # none). The physics beyond the standing start is Erik's play (the window checks).

OUT=
SOUND=0
usage() {
  echo "usage: tools/rate_fallback_check.sh [--sound] [--cost MS] [--out DIR]"
  exit 2
}
while [ $# -gt 0 ]; do
  case $1 in
    --sound) SOUND=1; shift ;;
    --cost) [ $# -ge 2 ] || usage; COST=$2; shift 2 ;;
    --out) [ $# -ge 2 ] || usage; OUT=$2; shift 2 ;;
    -h|--help) usage ;;
    *) echo "rate_fallback_check: unknown argument $1"; usage ;;
  esac
done
OUT=${OUT:-out/rate_fallback_check}
[ "$SOUND" = 1 ] && OUT=${OUT%/}-sound
need_game
unset PURE_DISPLAY_HZ PURE_DISPLAY_MARGIN PURE_TEST_FRAME_COST_MS PURE_RATE_FALLBACK PURE_SHELL PURE_GE_BACKEND
BLIND=$(python3 -c 'import sys; sys.path.insert(0, "tools"); from purelib import port; print(*port.BLIND)')
read -r B_SHELL B_BACKEND <<< "$BLIND"

rm -rf "$OUT"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
if [ "$SOUND" = 1 ]; then
  LANES="sound_none sound_lock sound_period"
  echo "rate_fallback_check: sound lanes (--sound, PURE_TRACE_AUDIO=1): no cost, the cost $COST ms from flip" \
    "$COST_FROM to $SOUND_OFF with the lock-byte step, the same with PURE_RATE_FALLBACK=period;" \
    "$B_SHELL shell, $B_BACKEND backend, paced from flip $PACED_FROM, out $OUT"
else
  LANES="none cost off legacy"
  echo "rate_fallback_check: lanes none, cost ($COST ms from flip $COST_FROM), off (until flip $OFF_FLIP)," \
    "legacy; $B_SHELL shell, $B_BACKEND backend, paced from flip $PACED_FROM, out $OUT"
fi

for lane in $LANES; do
  ENV=(PURE_SHELL=$B_SHELL PURE_GE_BACKEND=$B_BACKEND PURE_PACED_FROM=$PACED_FROM PURE_PERF=log PURE_TRACE_RATE=1)
  ARGS=()
  case $lane in
    cost) ENV+=(PURE_TEST_FRAME_COST_MS=$COST:$COST_FROM:0) ;;
    off) ENV+=(PURE_TEST_FRAME_COST_MS=$COST:$COST_FROM:$OFF_FLIP) ;;
    legacy) ENV+=(PURE_TEST_FRAME_COST_MS=$COST:$COST_FROM:0 PURE_RATE_FALLBACK=0) ;;
    sound_none) ENV+=(PURE_TRACE_AUDIO=1); ARGS=(--sound) ;;
    sound_lock) ENV+=(PURE_TEST_FRAME_COST_MS=$COST:$COST_FROM:$SOUND_OFF PURE_TRACE_AUDIO=1); ARGS=(--sound) ;;
    sound_period) ENV+=(PURE_TEST_FRAME_COST_MS=$COST:$COST_FROM:$SOUND_OFF PURE_TRACE_AUDIO=1
                        PURE_RATE_FALLBACK=period); ARGS=(--sound) ;;
  esac
  t0=$SECONDS
  # The previous lane's game may still be shutting down when the sweep looks: it then refuses (exit 2) at once.
  for try in 1 2 3 4 5; do
    wait_game rate_fallback_check || exit 2
    env "${ENV[@]}" python3 tools/campaign_sweep.py single_race vineta_k --no-damage --out "$OUT/$lane" \
      ${ARGS[@]+"${ARGS[@]}"} > "$OUT/$lane.stdout" 2>&1
    rc=$?
    [ $rc = 2 ] && grep -q "another PureNative is running" "$OUT/$lane.stdout" || break
    python3 -c 'import time; time.sleep(15)'
  done
  echo "rate_fallback_check: lane $lane: campaign_sweep exit $rc, $((SECONDS - t0)) s," \
    "log $OUT/$lane/single_race-vineta_k.log"
done

if [ "$SOUND" = 1 ]; then
  python3 - "$OUT" <<'EOF' | tee "$OUT/summary.txt"
import os, re, statistics, sys

sys.path.insert(0, "tools")
from purelib import logs  # noqa: E402

out = sys.argv[1]
CELL = "single_race-vineta_k"
STEP_RE = re.compile(r"^\[pure\] race rate: ([\d.]+) Hz -> ([\d.]+) Hz")
fails = []
rows = {}
for lane in ("sound_none", "sound_lock", "sound_period"):
    paced, sec, steps, per, restarts = False, None, [], {}, 0
    with open(os.path.join(out, lane, CELL + ".log"), errors="replace") as f:
        for line in f:
            if line.startswith(logs.PACED):
                paced = True
            m = STEP_RE.match(line)
            if m:
                steps.append((float(m[1]), float(m[2]), sec))
            r = logs.audio_resyncs(line)
            if r:
                sec = r[0]
                if logs.audio_restart(line):
                    restarts += 1
                elif paced:
                    per[r[0]] = r[1]
    secs = sorted(per)
    first = steps[0][2] if steps else None
    last = steps[-1][2] if len(steps) > 1 else None
    def rate(a, b):
        xs = [per[s] for s in secs if (a is None or s > a) and (b is None or s <= b)]
        return (sum(xs) / len(xs) if xs else None), len(xs), sum(xs)
    before = rate(None, first)
    during = rate(first, last) if first is not None else (None, 0, 0)
    after = rate(last, None) if last is not None else (None, 0, 0)
    windows = [sum(per.get(s, 0) for s in range(st[2] - 1, st[2] + 3)) if st[2] is not None else None
               for st in steps]
    rows[lane] = (before, during, after, steps, windows, rate(None, None), restarts)
    print(f"{lane}: steps {', '.join(f'{a:.2f} -> {b:.2f} Hz (audio second {s})' for a, b, s in steps) or 'none'}; "
          f"resyncs a second: before {before[0] if before[0] is None else round(before[0], 2)} over {before[1]} s, "
          f"during {during[0] if during[0] is None else round(during[0], 2)} over {during[1]} s, "
          f"after {after[0] if after[0] is None else round(after[0], 2)} over {after[1]} s; "
          f"the race's total {rows[lane][5][2]} over {rows[lane][5][1]} s; in the four audio seconds about each step "
          f"{windows}; channel restarts {restarts}")
base = rows["sound_none"][5][0] or 0.0
for lane in ("sound_lock", "sound_period"):
    excess = [None if w is None else w - 4 * base for w in rows[lane][4]]
    ok = len(rows[lane][3]) == 2 and all(e is not None and e <= 1 for e in excess)
    print(f"{lane}: against the baseline's {base:.2f} a second, the steps' windows over it {excess}: "
          f"{'clean' if ok else 'not clean'}")
    if lane == "sound_lock" and not ok:
        fails.append(f"{lane}: {len(rows[lane][3])} steps, windows over the baseline {excess} (at most 1 a step)")
print(f"rate_fallback_check: {'FAIL' if fails else 'PASS'} (sound){' (' + '; '.join(fails) + ')' if fails else ''}")
EOF
  grep -q '^rate_fallback_check: PASS' "$OUT/summary.txt"
  exit $?
fi

python3 - "$OUT" "$SPEED" "$LEGACY_SPEED" "$STEP_BY" "$SETTLE" "$CLOCK_PCT" "$UP_WITHIN" "$START_PCT" "$LAP_PCT" \
  <<'EOF' | tee "$OUT/summary.txt"
import os, re, statistics, sys

sys.path.insert(0, "tools")
from purelib import logs  # noqa: E402

out = sys.argv[1]
speed_min, legacy_max, step_by, settle, clock_pct, up_within, start_pct, lap_pct = (float(x) for x in sys.argv[2:10])
CELL = "single_race-vineta_k"
STEP_RE = re.compile(r"^\[pure\] race rate: ([\d.]+) Hz -> ([\d.]+) Hz \((.*)\) t=(\d+)")
SECOND_RE = re.compile(r"^\[pure\] race rate second (\d+): speed ([\d.]+) game ([\d.]+) busy ([\d.]+) ms .*?(, skipped)?"
                       r" real_ms=(\d+) t=(\d+)")
PERF_SPEED_RE = re.compile(r"^\[perf\] .* speed (\d+)%")
COST_OFF_RE =re.compile(r"^\[pure\] test frame cost: off from flip (\d+) t=(\d+)")


def read(lane):
    """The lane's steps (from, to, why, t, the index of the second before), its measured seconds (speed, skipped,
    real_ms, t, game fps, busy ms), the ship lines (t, clock), the flip of the race's player object line, the steps before it, the cost's
    end (t), the off line, the race's audio resyncs and the sweep's result with the start bins and laps."""
    d = dict(steps=[], seconds=[], ships=[], player=None, early=0, cost_off=None, off_line=False, resyncs=[],
             paced=False, perf=[])
    log = os.path.join(out, lane, CELL + ".log")
    with open(log, errors="replace") as f:
        for line in f:
            if line.startswith(logs.PACED):
                d["paced"] = True
            pm = PERF_SPEED_RE.match(line)
            if pm and d["paced"]:
                d["perf"].append(int(pm[1]))
            m = STEP_RE.match(line)
            if m:
                d["steps"].append((float(m[1]), float(m[2]), m[3], int(m[4]), len(d["seconds"])))
                d.setdefault("step_audio", []).append(d["resyncs"][-1][0] if d["resyncs"] else None)
                if d["player"] is None:
                    d["early"] += 1
                continue
            m = SECOND_RE.match(line)
            if m:
                d["seconds"].append((float(m[2]), bool(m[5]), int(m[6]), int(m[7]), float(m[3]), float(m[4])))
                continue
            m = logs.SHIP_T_RE.match(line)
            if m and m[3] not in ("nan", ""):
                d["ships"].append((int(m[2]), float(m[3])))
                continue
            m = logs.PLAYER_RE.search(line)
            if m and d["player"] is None:
                d["player"] = int(m[1])
            m = re.match(r"^\[pure\] test frame cost: on from flip \d+ t=(\d+)", line)
            if m:
                d["cost_on"] = int(m[1])
            m = COST_OFF_RE.match(line)
            if m:
                d["cost_off"] = int(m[2])
            if line.startswith("[pure] race rate fallback: off"):
                d["off_line"] = True
            r = logs.audio_resyncs(line)
            if r and d["paced"] and not logs.audio_restart(line):
                d["resyncs"].append(r)
    d["cell"] = logs.race_cell(os.path.join(out, lane + ".stdout"), os.path.join(out, lane), CELL)
    # The lap times from the trace's race clock (it restarts each lap): headless on the null backend nothing is drawn,
    # so the sweep never sees the results panel (its TOTAL label), ends in TIMEOUT at any rate and prints no lap times.
    times, last = {}, None
    trace = os.path.join(out, lane, CELL + ".trace.csv")
    if os.path.exists(trace):
        import csv
        with open(trace) as f:
            for r in csv.DictReader(f):
                if r["race"] != "1" or r["clock"] in ("", "nan") or r["lap"] in ("", "nan"):
                    continue
                lap = int(float(r["lap"])) & 0xFFFF
                times[lap] = max(times.get(lap, 0.0), float(r["clock"]))
                last = lap
    # The clock runs on through the laps (stage 2's first reading took it per lap and was wrong): a lap's time is the
    # clock at its last row less the clock at the previous lap's. Not yet run against a full lane.
    done = sorted(k for k in times if last is not None and k < last)
    ends = [times[k] for k in done]
    if not d["cell"]["times"]:
        d["cell"]["times"] = [b - a for a, b in zip([0.0] + ends, ends)][:3]
    return d


def clock_at(ships, t):
    """The race clock at virtual time t, from the ship lines (the last at or before t), or None."""
    best = None
    for st, c in ships:
        if st > t:
            break
        best = c
    return best


def real_at(seconds, t):
    """Real ms at virtual time t, interpolated between the measured seconds' (t, real_ms), or None."""
    pts = [(s[3], s[2]) for s in seconds]
    for (t0, r0), (t1, r1) in zip(pts, pts[1:]):
        if t0 <= t <= t1 and t1 > t0:
            return r0 + (r1 - r0) * (t - t0) / (t1 - t0)
    return None


def med(xs):
    xs = list(xs)
    return statistics.median(xs) if xs else None


def pct(x):
    return f"{100 * x:.1f}%" if x is not None else "-"


def fmt(x, n=2):
    return f"{x:.{n}f}" if x is not None else "-"


def race_seconds(d, after_t=None, before_t=None):
    """The measured seconds of the race (not skipped, after the race clock started), within the bounds."""
    start = next((st for st, c in d["ships"] if c > 0.0), None)
    return [s for s in d["seconds"] if not s[1] and start is not None and s[3] > start
            and (after_t is None or s[3] > after_t) and (before_t is None or s[3] <= before_t)]


def clock_ratio(d, after_t, before_t=None):
    """The race clock's advance over real time (from the measured seconds' real_ms) between after_t and before_t."""
    secs = [s for s in d["seconds"] if s[3] > after_t and (before_t is None or s[3] <= before_t)]
    secs = [s for s in secs if clock_at(d["ships"], s[3]) is not None and clock_at(d["ships"], s[3]) > 0.0]
    if len(secs) < 5:
        return None, 0.0
    # The race records' clock restarts each lap: sum the advances between measured seconds, a lap's wrap left out.
    adv = real = 0.0
    for a, b in zip(secs, secs[1:]):
        ca, cb = clock_at(d["ships"], a[3]), clock_at(d["ships"], b[3])
        if cb >= ca:
            adv += cb - ca
            real += (b[2] - a[2]) / 1000.0
    return (adv / real if real > 0 else None), real


lanes = {lane: read(lane) for lane in ("none", "cost", "off", "legacy")}
fails = []
base = lanes["none"]["cell"]
base_lap = statistics.mean(base["times"]) if base["times"] else None
for lane, d in lanes.items():
    cell = d["cell"]
    lap = statistics.mean(cell["times"]) if cell["times"] else None
    sp = med(s[0] for s in race_seconds(d))
    print(f"lane {lane}: the sweep {cell['outcome'] or 'gave no outcome'}, laps {cell['laps']} "
          f"({', '.join(fmt(t) for t in cell['times']) or '-'}; mean {fmt(lap)} s), contacts {cell['contacts']}; "
          f"start {' / '.join(fmt(b, 1) for b in cell['bins'])} km/h; race speed median {pct(sp)} over "
          f"{len(race_seconds(d))} s; steps {len(d['steps'])}")
    for f_, t_, why, t, _ in d["steps"]:
        print(f"  step {f_:.2f} Hz -> {t_:.2f} Hz ({why}) at t={t}, race clock {fmt(clock_at(d['ships'], t))} s")
    if d["early"]:
        fails.append(f"{lane}: {d['early']} step line(s) before the race's player object line (the frontend)")
    # The three laps, not the outcome: the cell's flip budget can run out on the results screen (TIMEOUT).
    if cell["laps"] < 3:
        fails.append(f"{lane}: {cell['laps']} laps, not 3 (the sweep {cell['outcome'] or 'gave no outcome'})")
    if lane in ("cost", "off") and base_lap and lap:
        # The start bins are bounded only when a step landed before race clock 1.5 s: the cost starts at flip
        # COST_FROM (race clock about 3.5 s), so normally the bins are the same race in every lane and differ by
        # the follower's own run-to-run start (2 to 4%; the review of 2026-11-09), which is not the fallback's.
        first_step_clock = min((clock_at(d["ships"], t) for *_, t, _ in d["steps"]), default=None)
        if first_step_clock is not None and first_step_clock < 1.5:
            for c, b0, b1 in zip(logs.START_CENTRES[:3], base["bins"], cell["bins"]):
                if b0 is None or b1 is None or abs(b1 - b0) > start_pct * b0:
                    fails.append(f"{lane}: the start at {c} s {fmt(b1, 1)} km/h against none's {fmt(b0, 1)} "
                                 f"(not within {start_pct:.0%}): ESCALATE")
        if abs(lap - base_lap) > lap_pct * base_lap:
            fails.append(f"{lane}: mean lap {lap:.2f} s against none's {base_lap:.2f} (not within {lap_pct:.0%}): "
                         f"ESCALATE")
        print(f"  against none: start {' / '.join(pct((b1 - b0) / b0) if b0 and b1 else '-' for b0, b1 in zip(base['bins'][:3], cell['bins'][:3]))}, "
              f"mean lap {pct((lap - base_lap) / base_lap)} with {cell['contacts']} contacts against {base['contacts']} "
              f"(the follower's, not the physics: the header)")

def stall_before(d, idx):
    """Whether one of the two seconds a step down read was under half speed: the host stalled, not slowed."""
    return any(s[0] < 0.5 for s in d["seconds"][max(0, idx - 2):idx])


def game_after(d, t):
    """The median game fps of the five measured seconds after the one that straddles t."""
    return med(s[4] for s in [x for x in d["seconds"] if x[3] > t and not x[1]][:5])


def judge_extra(lane, d, steps):
    """Steps past the lane's expected ones, in order: a down after a host stall answered by an up within up_within s,
    with the game at 60 fps after it, is printed; anything else fails the lane."""
    i = 0
    while i < len(steps):
        f, to, why, t, idx = steps[i]
        if to >= f or not stall_before(d, idx):
            fails.append(f"{lane}: a step {f:.2f} -> {to:.2f} Hz ({why}) at t={t} with no cost and no host stall")
            i += 1
            continue
        if i + 1 >= len(steps) or steps[i + 1][1] <= steps[i + 1][0]:
            fails.append(f"{lane}: the step down at t={t} after a host stall never stepped back up")
            i += 1
            continue
        up = steps[i + 1]
        rd, ru = real_at(d["seconds"], t), real_at(d["seconds"], up[3])
        took = (ru - rd) / 1000.0 if rd is not None and ru is not None else None
        g = game_after(d, up[3])
        print(f"  {lane}: a host stall at t={t} (race clock {fmt(clock_at(d['ships'], t))} s): the step down ({why}), "
              f"back up {fmt(took, 1)} s later, the game at {fmt(g, 1)} fps after it")
        if g is None or g < 50.0:
            fails.append(f"{lane}: the game at {fmt(g, 1)} fps after the step up at t={up[3]} (not 60)")
        i += 2


d = lanes["none"]
sp = med(s[0] for s in race_seconds(d))
judge_extra("none", d, d["steps"])
if sp is None or sp < speed_min:
    fails.append(f"none: race speed median {pct(sp)} (under {speed_min:.0%})")

for lane in ("cost", "off"):
    d = lanes[lane]
    downs = [s for s in d["steps"] if s[1] < s[0]]
    ups = [s for s in d["steps"] if s[1] > s[0]]
    if not downs or abs(downs[0][0] - 59.94) > 0.01 or abs(downs[0][1] - 29.97) > 0.01:
        fails.append(f"{lane}: no step 59.94 Hz -> 29.97 Hz")
        continue
    down_t = downs[0][3]
    at = clock_at(d["ships"], down_t)
    # Stage 2: the cost starts after the standing start, so the step is timed from the cost's first flip.
    on = d.get("cost_on")
    if on is not None:
        ro, rd = real_at(d["seconds"], on), real_at(d["seconds"], down_t)
        took = (rd - ro) / 1000.0 if ro is not None and rd is not None else None
        print(f"  {lane}: the step down {fmt(took, 1)} s of real time after the cost started")
        if took is None or took > step_by:
            fails.append(f"{lane}: the step down {fmt(took, 1)} s after the cost started (over {step_by:g} s)")
    elif at is not None and at > step_by:
        fails.append(f"{lane}: the step down at race clock {at:.2f} s (after {step_by:g} s)")
    after_t = None
    real_down = real_at(d["seconds"], down_t)
    for s in d["seconds"]:
        if real_down is not None and s[3] > down_t and s[2] - real_down >= settle * 1000:
            after_t = s[3]
            break
    end_t = d["cost_off"] if lane == "off" else None
    sp = med(s[0] for s in race_seconds(d, after_t, end_t))
    ratio, span = clock_ratio(d, after_t, end_t) if after_t is not None else (None, 0.0)
    print(f"  {lane}: the step down at race clock {fmt(at)} s; after it (from {settle:g} s on) speed median {pct(sp)}, "
          f"the race clock {fmt(ratio, 4)} s a real second over {span:.1f} s")
    if sp is None or sp < speed_min:
        fails.append(f"{lane}: speed median {pct(sp)} after the step (under {speed_min:.0%})")
    if ratio is None or abs(ratio - 1.0) > clock_pct:
        fails.append(f"{lane}: the race clock {fmt(ratio, 4)} s a real second after the step (not 1 +-{clock_pct:.0%})")
    if lane == "cost":
        if len(d["steps"]) != 1:
            fails.append(f"cost: {len(d['steps'])} steps (one expected)")
    else:
        first = d["steps"][:2]
        if len(first) < 2 or first[0] is not downs[0] or first[1][1] <= first[1][0] or abs(first[1][1] - 59.94) > 0.01:
            fails.append(f"off: {len(downs)} down and {len(ups)} up (one 59.94 -> 29.97 and one back expected)")
        elif d["cost_off"] is None:
            fails.append("off: the cost never ended")
        else:
            ro, ru = real_at(d["seconds"], d["cost_off"]), real_at(d["seconds"], ups[0][3])
            took = (ru - ro) / 1000.0 if ro is not None and ru is not None else None
            print(f"  off: the cost ended at race clock {fmt(clock_at(d['ships'], d['cost_off']))} s, the step up "
                  f"{fmt(took, 1)} s of real time later")
            if took is None or took > up_within:
                fails.append(f"off: the step up {fmt(took, 1)} s after the cost ended (over {up_within:g} s)")
            g = game_after(d, ups[0][3])
            print(f"  off: the game at {fmt(g, 1)} fps after the step up")
            if g is None or g < 50.0:
                fails.append(f"off: the game at {fmt(g, 1)} fps after the step up (not 60)")
            judge_extra("off", d, d["steps"][2:])
        # The headless sink here snaps its producers about ten times a second all through a run (the menus, the
        # race at either rate, before and after the cost), so a step's count is its excess over the race's median
        # second: the resyncs of the audio seconds from the one before the step's line to two after it, less the
        # median for each.
        per = dict(d["resyncs"])
        base_k = med(per.values()) or 0
        total = sum(per.values())
        excess = []
        for a in d.get("step_audio", []):
            if a is None:
                excess.append(None)
                continue
            excess.append(sum(max(0, per.get(s, 0) - base_k) for s in range(a - 1, a + 3)))
        print(f"  off: the race's audio resyncs {total} over {len(per)} audio seconds (median {base_k} a second); "
              f"around each step, over the median: {', '.join(str(x) for x in excess) or '-'}")
        # The off lane runs without sound since stage 2 (the --sound lanes judge the sink); with no [audio] lines
        # there is nothing to bound here.
        if per and any(x is None or x > 1 for x in excess):
            fails.append(f"off: audio resyncs over the median around a step {excess} (at most one a step): ESCALATE")

d = lanes["legacy"]
# The fallback off reads no second (no PURE_TRACE_RATE lines): the `[perf]` lines after the pacing starts instead.
sp = med(s / 100.0 for s in d["perf"][3:])
print(f"  legacy: race speed median {pct(sp)}; off line {'yes' if d['off_line'] else 'no'}")
if d["steps"] or not d["off_line"]:
    fails.append(f"legacy: {len(d['steps'])} steps, the off line {'printed' if d['off_line'] else 'missing'}")
if sp is None or sp >= legacy_max:
    fails.append(f"legacy: race speed median {pct(sp)} (not under {legacy_max:.0%})")

if len(fails) > 10:
    fails = fails[:10] + [f"and {len(fails) - 10} more"]
print(f"rate_fallback_check: {'FAIL' if fails else 'PASS'}{' (' + '; '.join(fails) + ')' if fails else ''}")
EOF
grep -q '^rate_fallback_check: PASS' "$OUT/summary.txt"
exit $?
