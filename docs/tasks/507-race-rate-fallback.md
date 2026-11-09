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
(worker fills) Status: | Changed: | Verify output (last 20 lines): | Open questions:

## Review
(Fable fills) Verify rerun: | Spot-read: | Merged: | Notes:
