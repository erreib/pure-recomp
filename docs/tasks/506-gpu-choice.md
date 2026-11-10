# 506: The rig's Intel GPU as the reporter's, by a device switch

Milestone: weak machines (GitHub issue 1) | Branch: task/506-gpu-choice from batch/m2 | Status: DONE (the rig, the
planning session, 2026-10-22; rule 1, a small change made directly)

## Goal
Task 505's capped-CPU race ran at 88 to 100% speed, so issue 1's slow motion on an i7-6600U with HD 520 pointed at
the Intel GPU. Erik enabled the i5-8600K's UHD 630 in the BIOS (the same Gen9 generation; Intel driver
31.0.101.2140, Vulkan 1.3.215 as the reporter's); the renderer always took the first discrete GPU.

## Deliverable
Patch 0036-gpu-choice: `<PREFIX>_GPU` (`integrated`, `discrete`, an index, or part of a device's name) and a
`[render] device NAME (N found)` line on every run. patches/README.md, docs/developing.md.

## Verify
`tools/patches.sh check && python3 tools/docs_check.py`; the stutter route on the Intel GPU.

## Result
Status: DONE. `tools/patches.sh check`: ok, 32 patches. `docs_check`: PASS.

The stutter route (`tools/stutter_check.sh --shell vulkan`, Vineta K Single Race, enhancements off as the harness
pins them; the window on the 100 Hz monitor on the RTX 3080, so FIFO at 100 Hz and a cross-adapter copy), medians of
the paced seconds (`out/506/`):

| Run | speed | fps | guest | render | GPU | seconds under 95% | stutter_check |
|---|---|---|---|---|---|---|---|
| RTX 3080, 2x (task 505's) | 100% | 59.9 | 5.2 ms | 4.5 ms | 2.3 ms | | |
| UHD 630, 2x (Auto in the 960x544 window) | 79% | 47.5 | 5.5 | 4.9 | 11.7 (p90 14.3) | 244 of 244 | FAIL |
| UHD 630, 2x, `PURE_NO_FB_TEXTURES=1` | 81% | 48.7 | 5.6 | 5.5 | 10.4 | | FAIL |
| UHD 630, 1x | 100% | 59.9 | 5.4 | 4.4 | 4.7 (p90 6.1) | 0 of 197 | PASS |
| UHD 630, 1x, CPU at 60% and pinned to two logical cores | 87% | 51.4 | 9.2 | 7.9 | 4.8 | 212 of 273 (min 30%) | |

Readings:
- At 2x the Intel GPU's own work (10 to 17 ms a frame, up to 13 passes in the effect-heavy seconds) misses the
  10 ms refresh, and the race runs at 79%. The frame write-back's wait is not the cause (81% without it).
- At 1x the same GPU has 5 ms of work and the race keeps real time: a GPU of this generation runs the port at 1x.
- With the CPU capped as well the race is CPU-bound (17 ms of guest and render, GPU 4.8): 87%, worse than the capped
  CPU on the RTX 3080 (97%, task 505), as the integrated GPU shares the chip's cache and power. Task 505's render
  thread is the lever for this case.
- Nothing here reaches issue 1's sub-10 fps. The candidate is the scale: Resolution at Auto follows the window, so
  fullscreen at 1920x1080 draws at 4x (four times 2x's pixels, about 40 ms a frame on this GPU by the 2x figure),
  which on a 15 W HD 520 sharing its budget with the CPU would be under 10 fps. The question for the reporter: which
  row was at 1x, Resolution or Window size, and was the game fullscreen.

Open questions: the cross-adapter copy and the 100 Hz FIFO are this rig's, not the laptop's; a monitor on the
board's output would measure without them.
