# 507: The race drops to a lower rate instead of slowing down (GitHub issue 1)

Milestone: weak machines (GitHub issue 1) | Branch: task/507-race-rate-fallback from batch/m2 | Status: OPEN

## Goal
GitHub issue 1 (an i7-6600U with HD 520) and its comments (two ROG Ally owners, 2026-10-30 and 2026-10-31) describe
the same thing: on a host that cannot finish a frame in time the race runs in slow motion, with the sound slowed
too. The rig reproduced it on its Intel UHD 630 (task 506's `PURE_GPU=integrated`, 2026-11-05, `out/igpu/run.log`,
not committed), Erik playing a Vineta K race through the Vulkan shell, FIFO, 2560x1440 fullscreen at 60 Hz:

| Setting | speed | fps | guest / render ms | GPU ms |
|---|---|---|---|---|
| Resolution Auto (fullscreen 1440p) | 22 to 31% | 13 to 18 | 3.3 / 12.7 | 40 to 57 |
| 1x, crowd models on (task 508) | 58 to 60% | 35 | 3.6 / 12.5 | 15 |
| 1x, after the crowd's buffers emptied | 100% | 60 | 4.1 / 3.9 | 4.6 |
| 2x, fullscreen | 63 to 67% | 38 | 4.4 / 4.5 | 11 |
| 2x, a 2006x1211 window | about 100%, seconds at 30 to 44 fps | 44 to 60 | 4.5 / 4.2 | 7.5 |

At 2x fullscreen the GPU needs 11 ms and the CPU 9, yet the game runs at 65%: with FIFO a frame that misses its
vblank waits for the next one, so the frame takes two refreshes, and the kernel's pacer
(`Kernel::pace_to_real_time`, vendor/portablekit/host/kernel/kernel.cpp: more than 100 ms behind, it drops the
debt) turns every lost refresh into lost game time. The race does not need its 60 Hz: its physics, camera and
timers integrate measured dt (docs/timing.md, "The game's clock in a race"), which E8 already exploits upward
(the race at the display's 100 or 120 Hz, task 089), and task 107 fixed the one effect that did not follow dt
at a rate above 60.

When this task is done, a race on a host that cannot hold the race's rate lowers the race's vblank rate by itself
(the period E8 sets: `Kernel::set_vblank_period_us`), so the game keeps real time and its sound plays at the right
speed, with fewer frames; and returns to the full rate when the host can hold it again. Outside a race nothing
changes (the frontend and the save dialog keep the PSP's cadence: docs/timing.md, E8, "Why the frontend keeps
the PSP's rate"). A host that holds its rate sees no change at all.

GitHub issue 4 (2026-11-06, blof06: a Ryzen 5700X3D with an RTX 4070 Ti Super at 20 to 25 fps, sound and picture
stuttering) is most likely the same mechanism from the other side: a display above 120 Hz at Display asks for more
game frames a second than any host measured here can make (the rig's race frame costs 11.7 ms of host work, so it
holds 85% at 100 Hz; docs/timing.md, "On the rig's 100 Hz display"), and no tested machine has such a display. The
reporter is asked for the overlay's figures and a race at Original. So the fallback steps from whatever the display's
rate is, 240 Hz (E8's clamp) included, and the Mac's 120 is only the case the check can run.

Why not frame skipping: PortableKit's open PR 44 (2026-10-14, the Ghost of Sparta bring-up, unmerged) keeps a slow
device at full speed by skipping the drawing of every other frame (never two in a row) and offers a 30 fps limit.
For this game a lower vblank rate is the better tool: the race integrates measured dt, so a frame not made costs
nothing, while a skipped frame still costs the guest thread its list parse and the game its whole frame of work
(9.7 ms of the rig's 16.7, task 505), which is the cost that made it miss. Frame skipping stays an option for a host
that cannot hold 30.

## Read first
- docs/timing.md: "E8: the display rate (task 089)", "The margin (task 091)", "The shield effect (task 107)" (its
  census: ten more functions step in whole 60 Hz frames of dt) and "The game's clock in a race (task 046)" (the dt
  clamp at 0.067 s; the port's 1 ms clock steps).
- src/profile/enhancements.cpp: `display_hz`, `display_margin`, `display_rate` (the period, the race gate
  `race_backend`, the one-line-a-change announcement), and where it is called (E6's `sceGeDrawSync` wrap).
- src/profile/shield_step.cpp: how task 107's override decides it is needed (the race faster than the PSP's); a
  slower race must keep it consistent (registered only when needed, or correct at both).
- vendor/portablekit/host/kernel/kernel.cpp, `pace_to_real_time` (read only); vendor/portablekit/host/perf/
  frame_stats.hpp, `Summary` and `last_second()` (read only: the measured second's speed, fps, frame and GPU times).
- docs/tasks/505-render-thread.md, "What the rig measured" (the per-frame budget on the rig).
- src/profile/pure_profile.cpp, `PURE_PACED_FROM` (a headless run held to real time from flip N).

## Deliverable
- **The fallback**, in src/profile/ (a file of its own, `rate_fallback.cpp`, or beside `display_rate` in
  enhancements.cpp): in a race (E8's gate), when the measured seconds say the host misses the race's rate (speed
  under about 95% for two consecutive measured seconds, or the signal you find more direct, such as the pacer's
  dropped debt: say which and why in Result), the race's period steps down; when the host's busy time a frame
  (frame time less wait, and the GPU's) shows room for the next rate up with a margin for some seconds, it steps
  back up. Hysteresis so it does not oscillate: the step up asks for more room and a longer stretch than the step
  down. The steps:
  - from Display (the display's rate: 100 or 120 Hz on the machines here, any rate up to E8's clamp of 240) to the
    PSP's 59.94 Hz in one step, then to 29.97 Hz (two PSP vblanks); no step between 240 and 59.94 unless the measure
    says a host that misses 240 holds 120 (then say so in Result, and add it only if cheap);
  - at Original, from 59.94 to 29.97;
  - nothing below 29.97 (the game's dt clamp is 0.067 s; a host that cannot hold 30 slows as today).
  Keep to rates the race already runs at: 29.97 is the game's own 30-fps cadence (two vblanks of the PSP's period),
  so the census's whole-60-Hz-frame steps (`n = (int)(dt / 0.016666668)`, n of 1 or 2) behave as in the game's 30
  fps modes. Check that the 30-fps modes row and Time Trial at 30 do not double up (a race already at 30 fps by the
  game's own lock must not be halved again: read `+0x116c`, E4).
- **The sound**: confirm the audio stays continuous across a step (the sink's `resyncs=` count on the `[audio]`
  lines, `PURE_TRACE_AUDIO=1`): a step changes the game's frame rate, not its clock, so none is expected; one
  resync at a step is acceptable, more is not.
- **Frame interpolation**: the Vulkan shell's Frame rate row follows `game_rate()` (docs/timing.md, E8's last
  bullet); at the fallen rate it must keep working (Match display interpolates the race at 30 up to the display).
  Say in Result what the row offers at 29.97 and whether interpolation hides the step.
- **Lines**: one per step, `[pure] race rate: 59.94 Hz -> 29.97 Hz (speed 64% over 2 s)` and `[pure] race rate:
  29.97 Hz -> 59.94 Hz (busy 9.1 ms a frame over 5 s)`, or the like; the `[perf]` line already shows game fps.
- **Switches** (docs/developing.md rows): `PURE_RATE_FALLBACK=0` turns the fallback off (today's behaviour), and a
  test switch to simulate a slow host, `PURE_TEST_FRAME_COST_MS=N` (the guest thread busy-waits N ms of real time
  at each race flip; a sleep would let the pacer count it as idle), with an optional `:FLIP` start to switch it off
  part way (to test the step back up).
- **The check**, `tools/rate_fallback_check.sh`: headless, held to real time from the race (`PURE_PACED_FROM`, the
  Vineta K drive route the shield check uses), three lanes: no cost (the rate never moves, speed near 100%); a cost
  that misses 60 but holds 30 (for example 22 ms: the step down within 3 s of the race start, speed back near
  100% after it, the race's game clock against real time within 3%); the same cost switched off part way (the step
  back up within 10 s). Plus `PURE_RATE_FALLBACK=0` with the cost (no step, speed under 70%, today's behaviour).
  Prints PASS or FAIL per lane and overall. If headless does not compute `last_second()` (the shell may feed it
  only in a window), say so and feed the decision from what headless does have.
- docs/timing.md: a section "The race rate fallback (task 507)" with the rule, the steps, the lanes' figures and
  what it leaves (a host that cannot hold 30). docs/status.md: the weak-machines bullet updated.

## Acceptance criteria
- [ ] With no simulated cost the race's rate never changes and the check's figures match today's.
- [ ] With a cost that misses 60, the race steps to 29.97 within 3 s and then runs at 97% speed or better, its
      game clock within 3% of real time.
- [ ] With the cost removed the race steps back to its full rate within 10 s, and does not oscillate (at most one
      step down and one up in the lane).
- [ ] The frontend never changes rate (the `[pure] race rate` lines only between the race load and its end).
- [ ] `PURE_RATE_FALLBACK=0` gives today's behaviour.
- [ ] `tools/shield_check.sh` still PASS (task 107's override with a race below the PSP's rate).
- [ ] `tools/display_rate_check.sh` still PASS.

## Verify
`tools/rate_fallback_check.sh && tools/shield_check.sh && tools/display_rate_check.sh`

## May touch
- src/profile/ (a new `rate_fallback.cpp` or enhancements.cpp, shield_step.cpp only as the rate rule needs,
  test_hooks.cpp for the test switch, CMake's source list for a new file)
- tools/rate_fallback_check.sh (new)
- docs/timing.md, docs/developing.md, docs/status.md, this file

## Must not touch
- vendor/ (the kernel's pacer and the perf stats are read, not changed; if the decision needs a value the vendor
  code does not expose, stop and say which), include/psprecomp/, generated/, everything not listed above

## Window checks for Result (not run by the worker)
- Erik on the rig: `PURE_GPU=integrated PURE_PERF=log` a Vineta K race at 2x fullscreen and at Auto, the overlay
  on: the step lines, the speed after them, the sound by ear, Frame rate at Match display.
- The same at Display on the Mac (120 Hz, internal scale 6): no step on a host that holds 120.

## Estimated turns
60

## Escalate when
The step needs a change to the kernel's pacer or vblank code beyond `set_vblank_period_us`; a lower rate changes
the race's physics beyond what E8 measured at 120 (the standing start to 1.5 s more than 3% off, or laps more than
10% off in the check's lanes: then report the figures and stop); the sound resyncs more than once a step.

## Result
**Status: PARTIAL.** The fallback works in the lanes: it steps down, holds real time, steps back up, and the frontend
never steps. Verify FAILs on all three tools, each for a reason recorded below. None of the reasons is the
fallback misbehaving, but three of them need a decision or a file outside "May touch". The run was on the Windows
machine (Git Bash), headless.

**Changed:** `src/profile/rate_fallback.{hpp,cpp}` (new), `src/profile/enhancements.{hpp,cpp}` (`display_rate`
returns its period; the fallback runs after E4/E6 in the GE-sync wrap; `race_running()` exposed),
`src/profile/test_hooks.cpp` (`PURE_TEST_FRAME_COST_MS=N[:FLIP]`), `CMakeLists.txt` (source list),
`tools/rate_fallback_check.sh` (new), `docs/timing.md` (section "The race rate fallback (task 507)"),
`docs/developing.md` (rows `PURE_RATE_FALLBACK`, `PURE_TRACE_RATE`, `PURE_TEST_FRAME_COST_MS`), `docs/status.md`
(the weak-machines bullet).

**The signal and the rule.** The signal is the measured second's `speed` from `perf::last_second()`. Headless runs
compute it too, because every flip closes a frame. The pacer's dropped debt would be more direct, but the kernel does
not expose it, and `speed` reads the same loss whatever causes it. A second counts only while it is held to real time
(`Kernel::real_time_of(now)` non-empty). It does not count when the run is unpaced, at Unthrottled, during a fast
load, in the race's first two seconds, or in the second after a step. Two counted seconds under 95% step the period
down: Display goes to 59.94 Hz, then 59.94 goes to 29.97 Hz (33366 us). Five seconds at speed whose busy time is under
75% of the next rate up's frame step it back up. Busy time is guest plus render, or GPU time if larger. The floor is
a game frame of 29.97 Hz: when `+0x116c` is 0 (two vblanks a frame), the lowest period is the PSP's. No step was added
between 240 Hz and 59.94 Hz, because nothing measures that range. `shield_step.cpp` needed no change: at 59.94 Hz and
at 29.97 Hz it is not "faster than the PSP", so it hands over the real dt.

**Figures** (`out/rate_fallback_check/`, 2026-11-09, 22 ms cost, paced from flip 5650):

| Lane | Steps | Speed after | Race clock per real second | Result |
|---|---|---|---|---|
| none | 0 | median 99.8% over 213 s | n/a | passes |
| cost | 59.94 to 29.97 Hz at 67% over 2 s | median 100.0% over 216 s | 1.0001 (recomputed lap by lap) | the check printed 0.0848 |
| off | 59.94 to 29.97 Hz at 55%; back up 5.8 s after the cost ended (busy 7.1 ms) | median 99.9% | 0.9998 | one down, one up |
| legacy | 0, off line printed | `[perf]` median 53% | n/a | the check read no seconds |

- Both step-downs happened before the race clock started (race clock 0.00 s). The race load's paced countdown is
  the first measured stretch.
- The check failed on two parsing bugs, both fixed in commit "Read the race clock per lap..." after the run, and not
  re-run:
  - the race records' clock restarts each lap, so the whole-race ratio read 0.0848;
  - with the fallback off, no trace lines print, so legacy read no seconds.
  The 1.0001, 0.9998 and 53% figures above were recomputed by hand from the same logs.
- The off lane read "4 laps": the lap counter carries a finish bit. The bound is now at least 3.

**Why each Verify part fails:**
1. **`rate_fallback_check`, the sound** (the brief's escalation condition, so it is reported here, not tuned). With
   `--sound` headless on this machine, the sink snaps its producers about 10 times a second (`resynced=25600` each
   second):
   - in the unpaced menus (audio seconds 1 to 2 and 181 to 187), before any step;
   - from the step down onwards, at 29.97 Hz, and on after the step back up to 59.94 Hz with no cost.
   The paced countdown at 59.94 Hz under cost (seconds 188 to 197) had none. Measured against the race's median
   second (0), the step down's window counts 0 and the step up's counts 41. So the snapping starts with the step
   down and does not stop when the rate comes back. I cannot tell from this run whether that is the step or this
   machine's headless sink: it showed the same state in the menus. Settling it needs a lane with sound and no cost
   (none was run) and the rig's window check by ear.
2. **`rate_fallback_check`, physics bounds unmeasured.**
   - The route holds Cross at flip 6100, which is counted in flips. At 29.97 Hz the race clock has been running for
     about 8 s by then, so the standing-start bins read 0.1 km/h in `cost` and `off`. They are not comparable, and
     the "start within 3%" escalation figure cannot be measured on this route.
   - The sweep printed no lap times, because every lane ended in TIMEOUT on the results screen. So the mean lap was
     not bounded either.
   - Contacts per lap were 21/21/17 at 29.97 Hz against 13/15/15 in `none`. The follower reads its steering every
     10 flips, which is 3 times a second at 30 fps.
3. **`shield_check` FAIL** (lane 1 rise and fade 0.416 s against 0.25 s). This is the fallback working: headless on
   this machine, the 119.40 Hz lane ran at 92%, so the fallback stepped to 59.94 Hz. There the override hands over
   the real dt, which gives Original's easing. It stepped back up about 168 s later. With `PURE_RATE_FALLBACK=0` the
   same check PASSes (`out/shield_check-nofallback`):
   `shield_check: PASS (lanes 0 and 1: 8 and 14 effects, median life 5.421 and 5.226 s, rise 0.459 and 0.251 s, fade
   0.433 and 0.226 s)`. Fixing it needs `PURE_RATE_FALLBACK=0` in shield_check.sh's lane 1, and that file is outside
   "May touch".
4. **`display_rate_check` FAIL in both lanes, the PSP lane included.** The race never loads and no shots are taken.
   This is the known Windows gap: the route runs headless `--backend metal`, which falls back to the Vulkan GE
   backend headless (tools/purelib/port.py, `BLIND`). It does not depend on this change.

**Verify output (last 20 lines):**
```
  ship 1 from flip 14121 (t=296.452): deleted, life 5.290, rise 0.385, fade 0.300, steps 228
  ship 0 from flip 14553 (t=303.660): deleted, life 5.405, rise 0.368, fade 0.417, steps 189
  ship 6 from flip 14708 (t=306.246): deleted, life 5.439, rise 0.418, fade 0.450, steps 181
  ship 1 from flip 14857 (t=308.732): deleted, life 5.423, rise 0.451, fade 0.435, steps 185
  ship 3 from flip 17928 (t=360.232): deleted, life 5.438, rise 0.018, fade 0.449, steps 215
  ship 0 from flip 18333 (t=366.988): deleted, life 5.372, rise 0.418, fade 0.384, steps 177
  ship 1 from flip 18698 (t=373.077): deleted, life 5.304, rise 0.416, fade 0.316, steps 206
  [pure] shield step: FUN_08946918 overridden, ... (now 119.40 Hz; PURE_SHIELD_STEP=0 keeps the generated code)
shield_check: FAIL (lanes 0 and 1: 8 and 13 effects, median life 5.380 and 5.404 s, rise 0.433 and 0.416 s, fade 0.392 and 0.416 s; lane 1's median rise 0.416 s (not 0.25 s +-10%: 15 steps at 60 a second); lane 1's median fade 0.416 s (not 0.25 s +-10%: 15 steps at 60 a second))
SHIELD rc=1
display_rate_check: route, headless, backend metal, 120 Hz against the PSP's, margin the default, out .../out/display_rate_check/route
display_rate_check: PURE_DISPLAY_RATE=0: run_boot exit 0, frame 7000 reached: yes, 28 s, log .../route/0/run.log
  hud_check: no shots in .../out/display_rate_check/route/0/shots
display_rate_check: PURE_DISPLAY_RATE=1 PURE_DISPLAY_HZ=120: run_boot exit 0, frame 8000 reached: yes, 27 s, log .../route/1/run.log
  hud_check: no shots in .../out/display_rate_check/route/1/shots
PSP (16683 us a vblank): frontend flips 4000-5000 median 33.37 ms, 29.97 flips a second; race flips --- (race clock 1 to 6 s) median - ms, - flips a race-clock second; the race clock starts at flip -; the fade not found; ...
the run at 120 Hz: margin -, - us a vblank, 120.00 flips a race-clock second expected (bound 117.00 to 123.00)
120 Hz (16683 us a vblank): frontend flips 4000-5000 median 33.37 ms, 29.97 flips a second; race flips --- ...
display_rate_check: FAIL (frontend 29.97/29.97 and race -/- flips a second, PSP/120; the margin - at 120 (117.00 to 123.00); no fade; PSP: race median - ms (not 15 to 18); PSP: race - flips a race-clock second (not 58 to 61); PSP: no race-start fade; ...
DRC rc=1
```
The rate_fallback_check part of the run ended: `rate_fallback_check: FAIL (off: 4 laps, not 3 (the sweep TIMEOUT);
cost: the race clock 0.0848 s a real second after the step (not 1 +-3%); off: audio resyncs over the median around a
step [0, 41] (at most one a step): ESCALATE; legacy: race speed median - (not under 70%))`, `RFC rc=1`. Of these,
only the audio line still stands after the fixes above. Verify was run as
`tools/rate_fallback_check.sh; PURE_SHELL=headless PURE_GE_BACKEND=null tools/shield_check.sh; tools/display_rate_check.sh`.
The environment variables keep the shield check headless: its default on Windows is a Vulkan window.

**Frame interpolation** (read from the vendor code, not run):
- `pacing::game_rate()` follows the period, so at 29.97 Hz it reads 30.0, and the Frame rate row offers the game's
  "30" and the rates above it.
- At Match display the governor's wanted rate is the display's whatever the game's rate is, so its ladder is not
  rebuilt at a step. It keeps presenting at the display's rate and interpolates the fallen race up to it. That should
  hide the step, but on an already slow host the blending adds cost.

**Window checks for Erik's screen:**
- The rig: `PURE_GPU=integrated PURE_PERF=log PURE_TRACE_AUDIO=1` on a Vineta K race at 2x fullscreen and at Auto,
  overlay on. Look for the step lines, the speed after them, the sound by ear (and the `resyncs=` around the steps),
  and Frame rate at Match display.
- The Mac at Display (120 Hz, internal scale 6): no step on a host that holds 120.

**Open questions:**
1. The audio after the step down (item 1): is the snapping the step or this machine's headless sink? It needs a
   sound lane with no cost as a baseline, and the rig's ear.
2. Should shield_check.sh (and display_rate_check.sh `--race`/`--audio`) set `PURE_RATE_FALLBACK=0`? They measure E8 at
   a named rate, and a headless host that cannot hold that rate now steps away from it.
3. The physics escalation figures (the start and the laps) cannot be measured on this route at 29.97 Hz, because the
   Cross hold is counted in flips. It needs a route whose Cross hold is timed by the race clock, or the step placed
   after the start.
4. docs/verification.md should list `tools/rate_fallback_check.sh`. That file is outside "May touch".

## Review
(Fable fills) Verify rerun: | Spot-read: | Merged: | Notes:

## Stage 2 (the review of 2026-11-09)
PARTIAL accepted, not merged. The escalation on the sound was right. Commit after each numbered item; about 40 turns;
report PARTIAL with figures rather than iterate.

1. The sound's cause, and the alternative step. The 29.97 Hz step sets the kernel's vblank period to 33366 us; no
   sound path here has ever run under a vblank longer than 16.7 ms: the game's own 30 fps modes keep the PSP's
   59.94 Hz vblank and wait two of them a frame through the frame object's byte at +0x116c (E4's `kFreeRunning`).
   Implement the 29.97 step as that byte instead: while stepped down to 29.97 the period stays at 16683 us and the
   fallback holds the byte at 0 at the same GE sync (E4's store yields to the fallback while the step holds; E6's
   Smooth then does nothing at that rate, as in the 30 fps modes at Original: say so in docs/timing.md); at the step
   up the byte returns to E4's rule. Keep the period variant behind `PURE_RATE_FALLBACK=period` for the comparison.
   Three paced headless lanes with `--sound` on the race route, resyncs per second from the `[audio]` lines before,
   during and after the steps: (a) no cost; (b) 22 ms cost, lock-byte step; (c) the same, period step. Table them.
   Keep the lock-byte step if (b) is at the baseline's level within one resync a step; if neither is clean, report
   the figures and stop.
2. The physics bounds. `PURE_TEST_FRAME_COST_MS=N[:START[:END]]` (the cost between flips START and END; the old
   `:FLIP` is END with START 0). In the check's cost and off lanes start the cost about two seconds after the Cross
   hold (START about 6250), so the standing start 0 to 1.5 s compares with the none lane. Find why the sweep
   TIMEOUTs on the results screen at 29.97 Hz and bound the mean lap against the none lane (within 10%).
3. tools/shield_check.sh and tools/display_rate_check.sh set `PURE_RATE_FALLBACK=0` for their lanes, one header line
   each saying why; docs/verification.md gets the row for tools/rate_fallback_check.sh. Do not change what those two
   checks measure.
4. Verify on this machine: `tools/rate_fallback_check.sh && PURE_SHELL=headless PURE_GE_BACKEND=null
   tools/shield_check.sh && python3 tools/docs_check.py` (tools/display_rate_check.sh is the Mac's at the review).
   Result in "## Result, stage 2": Verify's last 20 lines, the three sound lanes' table, the start and lap figures,
   the window checks, the open questions.
