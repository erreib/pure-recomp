# 511: The slow-host matrix on the rig (the audit's measured step)

Milestone: weak machines (GitHub issues 1 and 4) | Branch: task/511-slow-host-matrix from batch/m2 | Status: OPEN
(needs Erik's screen: every cell is a window run)

## Goal
The performance reports come from machines that differ from the rig and the Mac on a few axes: the display's
refresh (120 Hz on the Allys, probably 144 to 240 on issue 4's desktop), the pixels drawn (1080p handhelds to 4K,
Auto up to 6x), the GPU (Intel, AMD, Nvidia), the CPU (two cores at 15 W) and fullscreen against a window. Two
mechanisms are measured (a missed vblank costs game time, task 507; Auto on an integrated GPU, task 508); the rest
is unmeasured, and one finding says there is more: on the rig's UHD 630 lane the CPU-side render time went from 4.5
ms at 2x to 12.7 ms at Auto (task 507's table), so some per-pixel work runs on the CPU, and a 4K player at Auto pays
nine times the pixels of 2x. When this task is done, one table says what a Vineta K race costs the rig per axis
(guest, render, GPU and wait ms, speed and fps) on both of its GPUs, which costs scale with the pixels and with the
rate, and, for each that does, where it is in the code and which switch or cap bounds it; and the briefs that
follow from it are written (or the finding that none is needed). A code read happens only where the table points.

## Read first
- docs/tasks/505-render-thread.md, "What the rig measured" (the per-frame budget and the `[render-split]` trace,
  `PURE_TRACE_RENDER=1`) and "A weak CPU on the rig" (the capped-CPU method, `start /affinity` and the power plan).
- docs/tasks/507-race-rate-fallback.md, the Goal's table (the UHD 630 cells of 2026-11-05: the format to extend).
- docs/tasks/506-gpu-choice.md (merged 2026-11-09): `PURE_GPU=integrated|discrete|index|name`, `[render] device
  NAME (N found)`; its Intel figures.
- tools/stutter_check.sh, header only (the race cell, its switches, the window guard that voids a run whose window
  is not on screen, the live-file flips to leave out) and tools/purelib/logs.py (`[perf]` and `[stalls]` readers).
- docs/developing.md rows: `PURE_INTERNAL_SCALE`, `PURE_WINDOW_SIZE`, `PURE_DISPLAY_RATE`, `PURE_DISPLAY_HZ`,
  `PURE_PERF`, `PURE_TRACE_STALLS`; vendor/portablekit/host/settings/settings.cpp for `video.fullscreen`'s switch, if
  it has one (else the cell's settings.ini in its own `PURE_DATA_DIR`).
- patches/README.md rows 0022-vulkan-async-readback and 0023 (what the depth write-back and the captures cost and
  where); vendor/portablekit/host/gpu/vulkan_renderer.cpp, read only and only after the table: `write_back_depth`,
  `store_depth`, `write_back_frame` and the target snapshots, the per-pixel CPU suspects.

## Deliverable
1. **The matrix**, each cell one Vineta K Single Race through the Vulkan shell, the sweep's cell as
   tools/stutter_check.sh runs it but cut to about 75 s of paced race (`PURE_EXIT_AT_FRAME`, or the sweep's frame
   bound), with `PURE_PERF=log PURE_TRACE_STALLS=1 PURE_TRACE_RENDER=1`, the shipped enhancement defaults as
   stutter_check names them, the crowd off (the tools' pin; the release ships without it), the window on screen and
   uncovered (the guard decides; a voided cell is rerun, not reported), one warm-up run first for the pipeline cache.
   Cells, in this order, the RTX 3080 first and then `PURE_GPU=integrated`:
   - fullscreen (3440x1440) at scale 1x, 2x, 4x, 6x, Display rate Original;
   - a 960x544 window at 2x, Original (the baseline every earlier figure used);
   - fullscreen at 2x and at 6x with Display rate Display (the rig's 100 Hz; the RTX only, the Intel GPU cannot hold
     60 at 6x);
   - the 6x fullscreen cell once more with `PURE_DISPLAY_HZ=240 PURE_DISPLAY_RATE=1` on the RTX: not a real 240 Hz
     display (FIFO still presents at 100), but it shows what the game's side does when asked for 240 frames a second.
   About 13 cells at 2 to 3 minutes each; a cell that cannot reach the race (the Intel GPU at 6x may not) is
   reported as such with its last `[perf]` line.
   Per cell, the medians over the paced race seconds (the live-file flips left out as stutter_check does) of: fps,
   speed, frame avg and max, guest, render, GPU, wait, the `[stalls]` readback and fence figures, and the `[perf]`
   line's `space` fields; plus the first `[render]` device and target lines. A table in this file, one row a cell.
2. **The reading**: for render (CPU) and GPU ms against scale on each GPU, is the growth linear in pixels, and how
   much of render is a GPU wait (the `[stalls]` fence lines) against CPU work? For the Display cells, what the rate
   costs beyond the pixels. For the 240 cell, what the game does (speed, the `[pure] display rate` line, the sound's
   `resyncs=` if `PURE_TRACE_AUDIO=1` is cheap to add). State each conclusion with the two or three cells that carry it.
3. **The code read, only where the table points**: if render ms grows with the pixels on the RTX (a CPU-side
   per-pixel cost), a sampling profile of the 6x fullscreen cell (Very Sleepy or Windows Performance Recorder on the
   profile build with symbols, as 505 stage 1 planned) naming the functions; read `write_back_depth`, `store_depth`,
   `write_back_frame` and the snapshots for the one the profile names. If GPU ms alone grows, no code read: the cap
   of task 508 and the fallback of 507 are the answer and the finding says so.
4. **The briefs**: for each cost found that a switch or cap does not already bound, a brief in docs/tasks/ (the rig's
   numbers, 512 onward) with the cell figures as its facts, or a sentence here that none is needed. docs/status.md's
   weak-machines bullet gets the matrix's two or three conclusions and the links; docs/timing.md gets nothing (the
   measurements stay here).

## Acceptance criteria
- [ ] Every cell's row has the medians, the device line and the target size; the voided cells reran.
- [ ] The scale axis is read on both GPUs: linear or not, CPU or GPU, with the cells named.
- [ ] Each cost that grows with an axis has a named location (a function, or "GPU fill") and a named bound (an
      existing switch or cap, or a brief).
- [ ] The run logs are under out/511/ (not committed) and each table row names its log.
- [ ] `python3 tools/docs_check.py` PASS.

## Verify
`python3 tools/docs_check.py && test -s out/511/matrix.tsv` (the table as data beside the logs, one row a cell; the
cells themselves are the deliverable and are read by the planning session)

## May touch
- docs/tasks/511-slow-host-matrix.md, new briefs under docs/tasks/ (512 onward), docs/status.md (the weak-machines
  bullet), out/511/ (never committed)
- tools/matrix_cells.sh (new, optional: the loop that runs the cells and writes matrix.tsv, if it saves turns; its
  header then says what it does, and docs/developing.md gets its row)

## Must not touch
- vendor/, src/, include/psprecomp/, generated/, patches/, the existing tools, everything not listed above: this task
  measures and briefs, it does not fix

## Estimated turns
50 (the cells are wall-clock, about 40 minutes of screen time; commit the table after each GPU's cells)

## Escalate when
The window guard voids a cell twice in a row (the screen is not actually free: stop and say so); the Intel GPU cell
at 1x does not match task 506's 100% within 10% (the build or the machine changed: report and stop); a cell crashes.

## Result
(worker fills) Status: | Changed: | Verify output (last 20 lines): | Open questions:

## Review
(Fable fills) Verify rerun: | Spot-read: | Merged: | Notes:
