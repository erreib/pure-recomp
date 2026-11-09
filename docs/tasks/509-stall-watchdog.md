# 509: Upstream's stall watchdog as a patch of ours

Milestone: weak machines and the public release's reports | Branch: task/509-stall-watchdog from batch/m2 | Status: OPEN

## Goal
A player whose game hangs today can tell us nothing: the window stops, the log (if they ran from a terminal) ends
with the last ordinary line, and the window's close button is dead, since the shell's events are only read when the
game flips. PortableKit's main gained a stall watchdog after our pin (commits fe86456 "Say what the emulated PSP is
doing when a game stops drawing" and 56cb885 "Answer closing the window and SIGTERM while a game stalls", both
2026-09-30, by MHunterG): when no new frame has been shown for five seconds outside the paused menu it prints, on
stderr and flushed, every guest thread's status, priority, pc, ra and sp, what it waits on (the semaphore, flag,
mutex or mailbox by name, its count or pattern, the deadline), the kernel's clock, vblank count and pacing state
(`Kernel::dump_state`), once when noticed and every 30 s while the stall lasts; a thread of its own covers a stall
outside the scheduler's idle loop (how long since the last frame, when the scheduler last idled, the last pad
words); and while a stall lasts it pumps the window's events about ten times a second, so the close button and
SIGTERM still end the run. `<PREFIX>_STALL_WATCHDOG=0` turns it off, `=N` waits N seconds. When this task is done
the same behaviour is in our vendor tree as one patch in the series (the pin does not move: docs/upstream.md, "Last
checked 2026-11-09"), routed through our shell seam, with a test switch that makes a stall on demand and a check
that proves the lines and their absence.

## Read first
- The two upstream commits, in the vendor clone: `git -C vendor/portablekit fetch origin` (a fresh worktree's clone
  may not have origin/main yet), then `git -C vendor/portablekit show fe86456` and `show 56cb885`. The files they add
  or change: host/kernel/stall_watchdog.{hpp,cpp} (new), host/kernel/kernel.{hpp,cpp} (`dump_state`, the `idle()`
  call in `Kernel::schedule`'s idle loop), host/hle/hle_media.cpp (`note_frame` at `sceDisplaySetFrameBuf`,
  `note_menu` around `ui::run_menu`, `note_pad` in `sample_ctrl`, the stalled pump in `present_frame`), CMakeLists.txt
  (the new source). Together about 250 new lines and 90 changed.
- Our hle_media.cpp as patched: `present_frame` (the shell seam, patch 0004: `active_shell()->pump_events()` returns
  whether the window is open; the Metal, Vulkan and headless shells all implement it, headless returning `!quit_`),
  `sample_ctrl`, the `sceDisplaySetFrameBuf` handler, the menu's `run_menu` call and the `rt.stop(...)` the window's
  close already uses. Our kernel.cpp as patched (0005 and 0030 touch the scheduler's loop and the vblank period):
  the idle loop upstream's hunk lands in.
- tools/patches.sh, its header (export, check); patches/README.md's last rows (the row format).
- docs/developing.md, the "Test switches" table's first rows (the row format) and src/profile/test_hooks.cpp's
  header (how a test switch is written: `env_on`, its README text in the comment, `test_hooks::flip(rt, frame)`
  called at every flip).
- docs/tasks/500-rig-batch.md, "The steps, in order", steps 1 and 2 (the rig's build; if a worktree build loses the
  renderer, `tools/build.sh configure -DSDL3_ROOT=H:/errei/Documents/dev-stuff/deps/SDL3-3.4.18`).

## Deliverable
1. **The patch**, `patches/NNNN-stall-watchdog.patch` through `tools/patches.sh export`, NNNN the next number after
   the last file in patches/ at the time you export (0035 unless another task's patch lands first; the number in a
   brief is a placeholder, the series' order is what counts), its row in patches/README.md (column 2 names this task,
   column 4 "candidate (upstream's own code)", column 5 what it does and where ours differs from upstream's). The
   content is upstream's two commits applied to our tree, with these differences:
   - the stalled pump calls `active_shell()->pump_events()` through our seam, not `media().renderer->pump_events()`,
     and stops the run as our `present_frame` does when the window closes, so all three shells get it (headless: a
     `quit` in the input script still ends a stalled run);
   - the switch is `PURE_STALL_WATCHDOG` (the framework's `env("STALL_WATCHDOG")` gives the prefix);
   - the lines keep upstream's `[stall]` tag; add it to CLAUDE.md's tag list in the Conventions line and to
     docs/developing.md's switch table as a run-control row (`PURE_STALL_WATCHDOG=0|N`).
   Take upstream's code as it is where it fits; say in the patch's README row what you changed and why.
2. **A test switch** in src/profile/test_hooks.cpp, `PURE_TEST_STALL_AT_FLIP=N[:S]`: at flip N the guest thread
   stops flipping for S seconds of real time (default 8), by the simplest means that makes both of the watchdog's
   paths fire if the kernel's API allows it (the thread path: a busy wait on the guest thread inside `flip`; the
   idle path: every guest thread blocked, for example the flipping thread put into a kernel delay of S seconds of
   guest time through `Kernel::delay_current(ctx, us)` from an HLE wrap, or whatever `kernel.hpp` offers), then
   resumes. If only the thread path can be made from our profile, make that one and say so in Result; the idle
   path is then proven by reading. Prints `[pure] TEST SWITCH: stall at flip N for S s` at start. Its row in
   docs/developing.md's test-switch table.
3. **The check**, `tools/stall_watchdog_check.sh`: headless, the null backend, the frontend route (the one
   `tools/run_boot.py --shell headless --script config/pad_scripts/frontend.txt` runs), three lanes, each PASS or
   FAIL and an overall line:
   - quiet: no switch, the default watchdog: no `[stall]` line in the run;
   - stall: `PURE_TEST_STALL_AT_FLIP=400 PURE_STALL_WATCHDOG=2` (a 2 s wait so the lane is short): `[stall]` lines
     appear, the first within 4 s of real time after the switch's own line or the flip's `[pure] frame` line
     (`PURE_FRAME_LOG` anchors it), and they name at least one thread with a pc, or the no-frame report with the
     seconds since the last frame; the run then goes on past the stall (a later flip is logged) and ends normally;
   - off: the same with `PURE_STALL_WATCHDOG=0`: no `[stall]` line.
   The script's header says what it guards; one line for it in docs/developing.md's tools table and one in
   docs/verification.md.
4. docs/status.md's Next bullet for 509 updated to what landed; the Result section here.

## Acceptance criteria
- [ ] `tools/patches.sh check` says the series reproduces vendor/portablekit, with the new patch last.
- [ ] `tools/build.sh profile` builds on the rig with no new warning in the patched files.
- [ ] `tools/stall_watchdog_check.sh` PASS on all three lanes.
- [ ] An ordinary headless frontend run and the headless suite's first scene (if cheap) print no `[stall]` line:
      the watchdog is silent during loads (the race load shows frames; if a load is found to go five seconds
      without a flip, report its length and raise the default rather than drop the line).
- [ ] The Esc menu held open for more than five seconds prints nothing (upstream's `note_menu`; listed as a window
      check if it cannot be run headless).

## Verify
`tools/patches.sh check && tools/stall_watchdog_check.sh && python3 tools/docs_check.py`

## May touch
- vendor/portablekit/host/kernel/stall_watchdog.{hpp,cpp} (new), host/kernel/kernel.{hpp,cpp}, host/hle/hle_media.cpp,
  vendor/portablekit/CMakeLists.txt, only through the patch series (`tools/patches.sh export`, or `open`/`close`)
- patches/, patches/README.md
- src/profile/test_hooks.cpp, src/profile/test_hooks.hpp
- tools/stall_watchdog_check.sh (new)
- CLAUDE.md (the tag list only), docs/developing.md, docs/verification.md, docs/status.md (the 509 bullet), this file

## Must not touch
- vendor/ outside the files above, include/psprecomp/, generated/, the kernel scheduler's logic beyond upstream's
  one-line `idle()` call, src/ outside test_hooks, everything not listed above

## Window checks for Result (not run by the worker)
- The rig: a Vulkan window with `PURE_TEST_STALL_AT_FLIP=3000` (the title screen): the `[stall]` lines on stderr,
  and the window's close button ending the run during the stall (today it does nothing until the game flips).
- The Esc menu open for 10 s in a race: no `[stall]` line.

## Estimated turns
40

## Escalate when
Upstream's kernel hunks do not apply over patches 0005 and 0030 without changing the scheduler's logic (then stop
and report the conflict); `Kernel::dump_state` needs a member the pinned kernel does not have; the watchdog fires in
an ordinary run (a load longer than five seconds without a flip) and the fix is not a longer default.

## Result
Status: DONE

Changed:
- patches/0035-stall-watchdog.patch (new, last in the series; through `tools/patches.sh export`) and its row in
  patches/README.md. Upstream's fe86456 and 56cb885 as they are: host/kernel/stall_watchdog.{hpp,cpp} (new),
  `Kernel::dump_state` and the one `stall_watchdog::idle(*this)` call in `Kernel::schedule`'s idle loop (the kernel
  hunks applied over 0005 and 0030 at an offset, no conflict, no scheduler logic changed), and in hle_media.cpp
  `note_frame` at `sceDisplaySetFrameBuf`, `note_menu` around `ui::run_menu`, `note_pad` in `sample_ctrl`. Ours
  differs in the stalled pump only: it calls `active_shell()->pump_events()` (our seam, patch 0004) and stops the run
  with `present_frame`'s own reason (window closed, or quit from the input script), so the Metal, Vulkan and headless
  shells all get it; it is installed at the top of `present_frame`, before the backend check. The switch is
  `PURE_STALL_WATCHDOG` through upstream's own `env("STALL_WATCHDOG")`.
- The source list: upstream adds stall_watchdog.cpp to `cmake/PortableKit.cmake` (`PORTABLEKIT_HOST_SOURCES`), not to
  CMakeLists.txt as the brief's May touch says; the file list is in cmake/PortableKit.cmake in our pin too, so the
  one-line add is there (inside the patch). Flagged for the review.
- src/profile/test_hooks.cpp: `PURE_TEST_STALL_AT_FLIP=N[:S]` (default 8 s). A wrap of sceDisplaySetFrameBuf around
  the profile's flip counter: after flip N ran, if the CPU is still with the caller and not in an interrupt, the
  thread enters `Kernel::wait_host(ctx, none, poll, real_time=true)`, the poll returning 0 once S seconds of real
  time have passed (else tried at the next flip). Every guest thread is then blocked, so the idle path
  (`dump_state`, the thread lines with pc/ra/sp) fires, and the watchdog's own thread fires too (its "no frame for X s
  ... the scheduler last went idle N ms ago" line): both paths from one switch, no busy wait needed. The flip itself is
  shown; nothing is skipped. Prints `[pure] TEST SWITCH: stall at flip N for S s (...)` and `[pure] stall at flip N:
  begins` / `ends`. test_hooks.hpp unchanged.
- tools/stall_watchdog_check.sh (new): three headless lanes of the frontend route to flip 2100 (null backend,
  unpaced): quiet, stall (`PURE_TEST_STALL_AT_FLIP=400 PURE_STALL_WATCHDOG=2`), off (`=0`). The "within 4 s" bar is
  read from the watchdog's own "no frame for X s" (real time since the last flip, the stall's start), since
  run_boot.py's log has no timestamps; the first [stall] line must also follow the stall's begins line. About 25 s.
- CLAUDE.md (the `[stall]` tag), docs/developing.md (tools row, `PURE_STALL_WATCHDOG=0|N` run-control row,
  `PURE_TEST_STALL_AT_FLIP` test-switch row), docs/verification.md (the check's row), docs/status.md (the 509 bullet).

Other runs: `tools/build.sh profile` builds with no warning in the patched files or test_hooks.cpp (the warnings the
build prints are the old getenv/sscanf/fopen ones in other files). A paced headless run of the race route
(main_menu.txt + single_race.txt to flip 6016, `PURE_PACED_FROM=0`, the default 5 s watchdog, 199 s): 0 `[stall]`
lines, so the loads through the race start go under five seconds without a flip and the default stands. The stall
lane's dump lists user_main and 'Main thread' in the host wait, 'TRC Reset System' asleep, snd_tick_timer_thread,
readThread and soundThread in delays, with pc/ra/sp each.

Verify output (last 20 lines, `tools/verify_task.sh 509`, git apply's whitespace warnings for 0004/0007/0034 removed):
```
verify 509: tools/patches.sh check && tools/stall_watchdog_check.sh && python3 tools/docs_check.py
ok: 34 patch(es) reproduce vendor/portablekit at 8b0c3fe
stall_watchdog_check: the frontend route to flip 2100, headless, out out/stall_watchdog_check
stall_watchdog_check: lane quiet: run_boot exit 0, 3 s
stall_watchdog_check: lane stall: run_boot exit 0, 11 s
stall_watchdog_check: lane off: run_boot exit 0, 11 s
stall_watchdog_check: quiet: PASS (0 [stall] lines)
stall_watchdog_check: stall: PASS (13 [stall] lines, the first 2.007 s after the last frame)
stall_watchdog_check: off: PASS (0 [stall] lines)
stall_watchdog_check: PASS
docs_check: 40 files, 0 findings: PASS
verify 509: PASS
```
(34 patches: the series has a gap in its numbers, and 0035-stall-watchdog is the last file.)

Window checks (not run, Erik's screen):
- The rig: a Vulkan window with `PURE_TEST_STALL_AT_FLIP=3000` (the title screen; `:30` for a longer stall): the
  `[stall]` lines on stderr, and the window's close button ending the run during the stall ("[stall] the window was
  closed while the game stalled; stopping").
- The Esc menu held open for 10 s in a race: no `[stall]` line (upstream's `note_menu`, not runnable headless).

Open questions:
- cmake/PortableKit.cmake vs the brief's CMakeLists.txt (above): the review should confirm the one-line source add
  there is fine.
- The headless shell's `quit` during a stall: the pump runs only from the idle loop (upstream's design), so a stall
  with a guest thread spinning (not idle) still ignores the close, as upstream does.

## Review
Verify rerun: on batch/m2 after the merge (610f32c), the vendor tree brought to the series with
`tools/vendor_setup.sh` and `tools/build.sh profile` (no new warning): `tools/verify_task.sh 509` PASS, the same three
lanes (quiet 0 lines, stall 13 lines with the first 2.001 s after the last frame, off 0 lines), docs_check PASS.
Spot-read: the kernel.cpp, kernel.hpp and hle_media.cpp hunks are upstream's verbatim (`dump_state`, the one `idle()`
call, `note_frame`, `note_menu`, `note_pad`); the pump is the one hunk of ours and does what the brief asked
(`active_shell()->pump_events()`, the run stopped with `present_frame`'s own reason); the source add in
cmake/PortableKit.cmake is right, the brief named CMakeLists.txt by mistake. The test switch wraps `sceDisplaySetFrameBuf`
behind the profile's flip counter and parks the flipping thread in `Kernel::wait_host` with real time passing, so the
idle path fires as well as the watchdog thread, which is more than the brief asked and is what the check reads.
Merged: 2026-11-09 into batch/m2 (610f32c).
Notes: the pump runs from the scheduler's idle loop only, so a stall with a guest thread spinning still ignores the
close button (upstream's design; a spinning guest is the rarer hang here, every stall seen so far was a wait). The
window checks stay Erik's: a Vulkan window with `PURE_TEST_STALL_AT_FLIP=3000` (the `[stall]` lines on stderr, the
close button ending the run), and the Esc menu held open 10 s in a race (no line).
