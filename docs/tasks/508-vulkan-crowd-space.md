# 508: The crowd overflows the Vulkan renderer's index space; Auto on integrated GPUs

Milestone: weak machines (GitHub issue 1) | Branch: task/508-vulkan-crowd-space from batch/m2 | Status: OPEN

## Goal
The rig's iGPU race (task 506's `PURE_GPU=integrated`, Intel UHD 630, 2026-11-05, `out/igpu/run.log`, not
committed; a dev build, so the Crowds and people row at Models since task 105, drawn by Vulkan) printed `[render] a
frame ran out of index space; the draws past it are not drawn` on every race frame from the first (54001 times by
the long menu), and its `[perf]` lines read `space vertex 25.0 index 4.0 MiB`: the most a frame took of the vertex
buffer (32 MiB a frame region, `kVertexBufferBytes` in vendor/portablekit/host/gpu/vulkan_renderer.cpp) and all of
the index buffer (4 MiB, `kIndexBufferBytes`). After a 27.8 s visit to the Esc menu (what Erik changed in it is not
logged: likely the Crowds and people row) the same race read `space vertex 2.8 index 0.3 MiB`, render 3.9 ms instead
of 12.5, GPU 4.6 ms instead of 15, and full speed instead of 58% at 1x. So with the crowd on, a frame carries about
nine times the geometry and drops draws past the index limit (the interface is drawn last: it is what goes missing
first). The crowd's own models are small (8 models of about 310 vertices and 340 triangles, the marshal 2232
vertices: the `[models]` line), so 22 MiB more a frame is either a great many instances or the same batches sent
more than once a frame (per pass, per target, or rebuilt as new geometry each frame though task 105 gave them stable
ids). Task 104's review measured the crowd through Vulkan at 60 fps at 960x544 on the RTX 3080 (render 6.9 to 7.2 ms),
but did not look at the space or at this line.

When this task is done: the crowd through the Vulkan renderer fits its buffers with room to spare (no overflow line
in a race, the busiest tracks included), costs the guest and render threads what its geometry is worth, and the
reason for the 25 MiB is in docs. And, the second part: Resolution Auto on an integrated GPU picks a scale that GPU
can draw (at 1440p fullscreen Auto took the UHD 630 to 40 to 57 ms a frame and 22% speed).

## Read first
- src/gpu/models_backend.cpp and .hpp (the backend that draws figures as 3D models over another backend).
- docs/tasks/104-crowd-models.md and docs/tasks/105-static-batches.md (the batches, `vertex_address` 0 and then a
  stable id and a version, indices kept on Vulkan, the reviews' Vulkan figures).
- vendor/portablekit/host/gpu/vulkan_renderer.cpp, read only to start: `kVertexBufferBytes`, `kIndexBufferBytes`,
  `kFrameRegions`, the overflow line and `note_frame_space`; `wanted_target_extent` (the Auto scale: the smallest
  multiple of 480x272 that covers the window, up to `kMaxAutoLines`, six times 272) and the device choice
  (`deviceType`, patch 0036-gpu-choice).
- patches/README.md (the series; 0018-vulkan-effects-at-1x for the scale) and docs/developing.md (`PURE_GPU`).

## Deliverable
1. **Measure first.** On the rig with the RTX 3080 and with `PURE_GPU=integrated`, a race with the crowd on and
   off (`PURE_PERF=log`, a headless run with `PURE_NO_RENDER` unset if the Vulkan renderer runs headless, else the
   window: see "Window checks"): the `space` field, the overflow count, render and GPU ms, the draws, on Vineta K and
   on the busiest crowd track you find. Then find where the bytes come from: count the crowd's batches, instances,
   vertices and indices a frame as the models backend hands them over, against what the Vulkan renderer writes.
   Record the figures in Result and in docs/tasks/104's notes or docs/vendor-map.md as fits.
2. **The fix** where the cause is: in src/gpu/models_backend.cpp if the crowd sends too much (duplicated batches,
   geometry rebuilt each frame, instances off screen), or in the Vulkan renderer as a patch if the renderer copies
   too much of what it is handed (for example a batch's whole vertex range written again for every draw that uses
   it). Growing `kIndexBufferBytes` alone is not the fix unless the measure shows the crowd's real geometry needs
   it; if it is part of it, say why, and keep the three frame regions in mind (frame interpolation keeps three
   frames: memory is three times the size).
3. **Auto on an integrated GPU** (a patch on the Vulkan renderer, `tools/patches.sh export 0037-...`, its row in
   patches/README.md): when the device is `VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU`, Auto caps the scale at 2x
   (960x544), or at the scale whose GPU time the measure in step 1 shows fits 60 Hz on the UHD 630, whichever is
   lower; a scale the player sets by hand is never capped. A switch to compare: `PURE_AUTO_SCALE_CAP=N` (0 no cap).
   One `[render]` line at start says the cap and why (`Auto at most 2x on an integrated GPU`).
4. docs/status.md, the weak-machines bullet; docs/developing.md, the new switch.

## Acceptance criteria
- [ ] A Vineta K race with the crowd on prints no `ran out of index space` line, on both GPUs.
- [ ] The crowd's `space` figures are explained (bytes a frame from the crowd against its batches and instances).
- [ ] With the crowd on, render and GPU ms a frame on the UHD 630 at 1x within 30% of the crowd off (Result gives
      both).
- [ ] Auto on the integrated GPU at 2560x1440 fullscreen picks at most 2x; on the RTX it is unchanged.
- [ ] `tools/patches.sh check` reports the series reproduces vendor/portablekit; `tools/models_check.sh` PASS.

## Verify
`tools/patches.sh check && tools/models_check.sh`

## May touch
- src/gpu/models_backend.cpp, src/gpu/models_backend.hpp
- vendor/portablekit/host/gpu/vulkan_renderer.cpp and .hpp, only through the patch series (`tools/patches.sh
  open`/`close` or `export`); patches/, patches/README.md
- docs/status.md, docs/developing.md, docs/vendor-map.md, docs/tasks/104-crowd-models.md (notes), this file

## Must not touch
- vendor/ outside the two files above, include/psprecomp/, generated/, src/gpu/metal_* (the Metal backend expands
  the indices and is a separate question: say in Result whether it carries the same bytes), everything not listed

## Window checks for Result
The rig's screen is Erik's: list them rather than run them, unless the brief's session books it. A race with the
crowd on through the Vulkan shell on both GPUs (`PURE_GPU=integrated` and default), `PURE_PERF=log`, the interface
whole in the picture; Auto at 1440p fullscreen on the iGPU (the cap's line and the scale on the `[perf]` line).

## Estimated turns
50

## Escalate when
The bytes come from the generated code's own draws rather than the crowd (then the 25 MiB is not the crowd's and the
brief's premise is wrong: report the measure and stop); the fix needs a change to the GE backend interface
(ge_backend.hpp) or to frame interpolation's matching.

## Result
(worker fills) Status: | Changed: | Verify output (last 20 lines): | Open questions:

## Review
(Fable fills) Verify rerun: | Spot-read: | Merged: | Notes:
