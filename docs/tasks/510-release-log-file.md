# 510: The release writes its log to the data folder

Milestone: weak machines and the public release's reports (the audit's step 1) | Branch: task/510-release-log-file from batch/m2 | Status: OPEN

## Goal
Every performance report so far (GitHub issues 1 and 4, two ROG Ally comments) came without numbers, and the method
that found the two measured causes (tasks 505 to 508) was numbers. The release cannot give any: on Windows it is
built with the windows subsystem (CMakeLists.txt, `WIN32_EXECUTABLE` under `PORTABLEKIT_RELEASE`, task 061), so a
program started from Explorer has no console and everything it prints is lost; the macOS app started from Finder is
the same. A player can only read the Performance overlay (F3) off the screen. PortableKit's Android app already
solves this for phones: `redirect_output` in vendor/portablekit/host/platform/android_app.cpp reopens stdout
(line-buffered) and stderr (unbuffered) on `<app_name>.log` in the app's storage, keeping the previous run's as
`<app_name>-previous.log` for a crash report. When this task is done the desktop release does the same into the data
folder the Esc menu already opens (System tab, "Open the data folder"; `%APPDATA%\pure-recomp\PureNative\` on
Windows, SDL's preference folder, or `PURE_DATA_DIR`), the log opens with one line that says what the machine is, and
the per-second `[perf]` line is in it whether or not the player turned the overlay on. A report then comes with the
GPU, the display's refresh, the scale, the present mode and a `[perf]` line for every second played.

## Read first
- vendor/portablekit/host/platform/android_app.cpp, `redirect_output` (read only: the pattern to copy; no vendor
  change for the redirect itself).
- src/host/pure_main.cpp (ours, whole: 70 lines; the entry point, where the redirect goes before `portablekit_main`).
- CMakeLists.txt lines 58 to 68 (the windows subsystem in a release; `PURE_MODELS` shows how a release-only define
  reaches pure_main.cpp).
- vendor/portablekit/host/settings/settings.cpp, the `video.performance` entry (`PERF`: `1` the overlay and the log,
  `log` the log only; an environment value locks the row, so the release must not set `PURE_PERF`), and
  vendor/portablekit/host/perf/frame_stats.cpp, `print(const Summary &)` and its caller (where the `[perf]` line is
  printed and what gates it); how the data directory is found (grep `PrefPath` or `DATA_DIR` under
  vendor/portablekit/host/).
- docs/developing.md, the run-control rows' format; docs/release.md, "Windows" (what the bundle holds, the eight
  checks) and the data directory paragraph; README.md, "Known issues" and "FAQ" (where a "reporting a problem"
  paragraph goes).
- tools/stall_watchdog_check.sh (task 509, merged 2026-11-09): the shape of a small headless check with lanes.

## Deliverable
1. **The redirect**, in src/host/pure_main.cpp, before `portablekit_main`: when the program has no console or
   terminal to print to (Windows: the standard output handle is absent or invalid, which is the windows-subsystem
   release started from Explorer; macOS: stdout is not a terminal and is /dev/null, which is the app started from
   Finder; a developer build run from a shell or a tool's pty is never redirected), stdout and stderr go to
   `<data dir>/PureNative.log`, the previous run's renamed to `PureNative-previous.log` first, with the Android
   code's buffering (stdout line-buffered, stderr unbuffered, so a crash loses nothing). `PURE_LOG_FILE=PATH` forces
   the redirect to PATH in any build (the check's lane; the `-previous` rename applies there too), `PURE_LOG_FILE=0`
   disables it. The data directory is found the way the framework finds it (`PURE_DATA_DIR`, else SDL's preference
   folder); if that needs code the framework does not expose before `portablekit_main` runs, compute it the same way
   in pure_main.cpp (SDL_GetPrefPath with the framework's organisation and app names) and say so in Result.
2. **The `[perf]` line in the log** regardless of the overlay row: a small vendor patch (`tools/patches.sh export
   0037-perf-log-switch`, its row in patches/README.md) adding `<PREFIX>_PERF_LOG=1`, read once in frame_stats.cpp:
   the per-second `[perf]` line is printed when it is set even with `video.performance` Off (the overlay keeps
   following the row; the row is not locked, since this is not `PERF`). pure_main.cpp sets `PURE_PERF_LOG=1` (with
   its `set_default`, so an explicit value wins) whenever it redirects to a file. One line a second is the cost.
3. **The banner**: the first lines of every run (every build, not only redirected ones), `[pure] host: <OS and
   version>, <CPU name or core count>, <memory GB>` and, once the window exists, `[pure] display: WxH at R Hz,
   fullscreen|window WxH, scale S (target WxH)`, from what the shell and SDL already know (SDL_GetCurrentDisplayMode,
   the window's flags; the Vulkan renderer's `[render] device NAME (N found)` of patch 0036-gpu-choice and
   `Renderer: Vulkan on ...` lines already name the GPU and the target, so do not repeat those: the banner adds
   what is missing). Add the program's version (the one `packaging/windows/pure.rc` and the bundle carry; find how
   the build exposes it, `PROJECT_VERSION` or a define, and pass it to pure_main.cpp if it does not yet) to the
   host line. If the display line needs the shell's window and our profile cannot reach it without a vendor change,
   print it from the profile's first flip through SDL's own calls (SDL_GetDisplays, the primary display), and say so.
4. **The check**, `tools/log_file_check.sh`: headless, the frontend route, three lanes, PASS or FAIL each and
   overall: (a) `PURE_LOG_FILE=out/log_file_check/run.log`: the file exists, its first lines hold the `[pure] host:`
   line, it holds the `[pure] sixty fps` and `[pure] display rate` lines the run prints, and `[perf]` lines (if the
   headless shell prints none even with `PURE_PERF_LOG=1`, say so and check the switch under `PURE_PERF=log`'s
   path instead, or with a 2 s window run only if the brief's session books the screen: otherwise list it); run it
   twice: `run-previous.log` exists after the second and holds the first run's banner; (b) `PURE_LOG_FILE=0` with
   stdout to a pipe: no file is made; (c) no switch, stdout a pty (run_boot's): no file is made and the log reaches
   stdout as today. Rows for the check in docs/developing.md (tools table) and docs/verification.md.
5. **Docs**: docs/developing.md rows for `PURE_LOG_FILE` and `PURE_PERF_LOG`; README.md, a short "Reporting a
   problem" paragraph under Known issues or the FAQ (the log and the previous log in the data folder, the System
   tab's button opens it, what to attach to an issue: the log and the F3 line); docs/release.md's data directory
   paragraph gains the two log files; docs/status.md's Next bullet for 510.

## Acceptance criteria
- [ ] `tools/log_file_check.sh` PASS on all three lanes.
- [ ] A developer build run from Git Bash or under tools/run_boot.py prints to stdout exactly as before (the headless
      suite's first scene, or `tools/frame_regress.sh` if cheap, unchanged).
- [ ] The banner's host and display lines appear in a run's first lines; the display line names the refresh.
- [ ] `tools/patches.sh check` reproduces vendor/portablekit with 0037 last; `python3 tools/docs_check.py` PASS.
- [ ] No vendor change beyond patch 0037; no change to the Esc menu.

## Verify
`tools/patches.sh check && tools/log_file_check.sh && python3 tools/docs_check.py`

## May touch
- src/host/pure_main.cpp, CMakeLists.txt (a version define for pure_main.cpp only)
- vendor/portablekit/host/perf/frame_stats.cpp through the patch series only (`tools/patches.sh export 0037-...`);
  patches/, patches/README.md
- src/profile/ only if the display line must come from the profile's first flip (say so)
- tools/log_file_check.sh (new)
- README.md (the one paragraph), docs/developing.md, docs/verification.md, docs/release.md (the data directory
  paragraph), docs/status.md (the 510 bullet), this file

## Must not touch
- vendor/ outside frame_stats.cpp, include/psprecomp/, generated/, the Esc menu, tools/bundle*.sh, everything not
  listed above

## Window checks for Result (not run by the worker)
- A release build (`tools/build.sh release`, the planning session's or Erik's: a full rebuild) started from Explorer:
  `%APPDATA%\pure-recomp\PureNative\PureNative.log` written, the banner first, `[perf]` lines once a second in a
  race with the overlay off, `PureNative-previous.log` after a second start.
- The same on the Mac from Finder (the app bundle), the log in `~/Library/Application Support/pure-recomp/PureNative/`.

## Estimated turns
45

## Escalate when
The redirect needs the data directory before SDL is initialised and the framework's way of finding it cannot be
reproduced in pure_main.cpp (then report what it needs); the `[perf]` line's gate lives somewhere a 20-line patch
cannot reach; the version is not available to the build in any form.

## Result
Status: DONE

Changed:
- src/host/pure_main.cpp: the redirect before `portablekit_main` (Windows: no or invalid standard output handle;
  macOS/POSIX: stdout not a tty and the same inode as /dev/null), to `<data dir>/PureNative.log` with the previous
  run's renamed to `PureNative-previous.log` first. The file is truncated once, then both streams are reopened in
  append mode on it (stdout line-buffered, stderr unbuffered); the Android code opens stdout "w" and stderr "a",
  which lets stdout's offset overwrite stderr's lines, so this deviates on purpose. `PURE_LOG_FILE=PATH` forces it
  (previous kept as `<stem>-previous<ext>`), `PURE_LOG_FILE=0` disables it; a redirected run calls
  `set_default("PURE_PERF_LOG", "1")`. The data directory is computed here, since the framework's
  `user_data_directory()` needs the profile before `portablekit_main` runs: `PURE_DATA_DIR`, else
  `SDL_GetPrefPath("pure-recomp", "PureNative")` (the profile's names, duplicated as literals), else the APPDATA/HOME
  paths for a build without SDL. The `[pure] host:` line is printed on every run (not `--replay`): version, OS
  (RtlGetVersion on Windows, kern.osproductversion on macOS), CPU brand (cpuid on x64 Windows,
  machdep.cpu.brand_string on macOS) with SDL's thread count, and SDL_GetSystemRAM in GB.
- CMakeLists.txt: `PURE_VERSION="${PROJECT_VERSION}"` for pure_main.cpp only (the version pure.rc carries), and
  src/profile/display_banner.cpp in the SOURCES list (needed for the display line; see below).
- src/profile/display_banner.cpp (new) and src/profile/pure_profile.cpp (a declaration and one call at flip 1): the
  `[pure] display: WxH at R Hz, fullscreen|window WxH, scale S (target WxH)` line, from SDL calls on the shell's
  window (`ui::Layer::get().shell().window()`), since the window does not exist when pure_main.cpp runs. Headless it
  prints `[pure] display: none (no window)`. It comes from the profile's first flip, in a file of its own, so
  task 507's files (enhancements.cpp, rate_fallback.cpp, test_hooks.cpp) are untouched. The line comes at the first
  flip (line about 56 of a run), not among the first five lines; the host line is line 1.
- patches/0037-perf-log-switch.patch + its row and section in patches/README.md: `<PREFIX>_PERF_LOG` (non-empty,
  not `0`), read once in `end_frame`, ORed into the `[perf]` print gate; the row is not locked.
- tools/log_file_check.sh (new): three lanes on the headless frontend route to flip 3000 (2100 and 1500 flips
  ran under one second of real time unpaced, so no `[perf]` window closed). It also checks the `[pure] display:`
  line and the frame exit in the file, and that the terminal lane logs no `[perf]` line.
- README.md ("Reporting a problem" under Known issues), docs/developing.md (rows for `PURE_LOG_FILE`,
  `PURE_PERF_LOG` and the check), docs/verification.md (the check's row), docs/release.md (the two log files in the
  data directory table), docs/status.md (the 510 bullet).

Verify output (last 20 lines):
```
ok: 36 patch(es) reproduce vendor/portablekit at 8b0c3fe
log_file_check: the frontend route to flip 3000, headless, out out/log_file_check
log_file_check: waiting: another PureNative is running ([(16468, 'PureNative.exe')])
log_file_check: another PureNative is running: free after 61 s
log_file_check: run file1: run_boot exit 4, 3 s
log_file_check: run file2: run_boot exit 4, 3 s
log_file_check: run off: exit 4, 2 s
log_file_check: run terminal: run_boot exit 0, 3 s
log_file_check: file: PASS (318 lines, 1 [perf] lines; previous 318 lines)
log_file_check: off: PASS (267 lines through the pipe, log files in the data folder: 0)
log_file_check: terminal: PASS (318 lines on the pty, log files in the data folder: 0)
log_file_check: PASS
docs_check: 40 files, 0 findings: PASS
```
(Exit 4 is the game's own status at `PURE_EXIT_AT_FRAME`. run_boot maps it to 0 only when it sees
`[pure] exit at frame` on its pty, which a redirected run does not print there. The check looks for the line in the
file instead.) The headless host line on the rig:
`[pure] host: PureNative 0.2.0, Windows 10.0.19045, Intel(R) Core(TM) i5-8600K CPU @ 3.60GHz (6 threads), 64 GB`.

Window checks (not run):
- A release build (`tools/build.sh release`) started from Explorer: `%APPDATA%\pure-recomp\PureNative\PureNative.log`
  written, `[pure] host:` first, `[pure] display:` with the refresh at the first flip, `[perf]` lines once a second in
  a race with the overlay off, `PureNative-previous.log` after a second start.
- The same on the Mac from Finder (the app bundle), in `~/Library/Application Support/pure-recomp/PureNative/`
  (this also tests the /dev/null detection, which no run here exercised).
- A windowed developer run (`--window`): the display line's values (refresh, fullscreen/window size, scale/target).

Open questions:
- On Windows, a release started from Git Bash or cmd with stdout not redirected still has a valid handle only if the
  parent passes one. A windows-subsystem program started from cmd gets no handle and so logs to the file. That seems
  right, but nobody has watched it happen.
- The org/app names in pure_main.cpp duplicate pure_profile.cpp's `data_organization`/`data_application`. If those
  change, both must change together.
- The build in this worktree first configured without SDL3 (no renderer). I re-ran
  `tools/build.sh configure -DSDL3_ROOT=H:/errei/Documents/dev-stuff/deps/SDL3-3.4.18` as the dispatch said.

## Review
Verify rerun: on batch/m2 after the merge (5a9e12c), the vendor tree brought to the series (36 patches, 0037 last) and
`tools/build.sh profile` rebuilt (no new warning): `tools/verify_task.sh 510` PASS, the same three lanes (file 318
lines with 1 `[perf]` line and the previous log kept, off 0 files, terminal 0 files), docs_check PASS.
Spot-read: the redirect's detection (Windows: no or invalid standard output handle; POSIX: not a tty and /dev/null's
inode), the data directory computed as the framework does (`PURE_DATA_DIR`, else SDL's preference folder with the
profile's names), the truncate-then-append reopen that keeps stdout from overwriting stderr; the display line from
SDL on the shell's window at flip 1 in a file of its own; patch 0037 is nine lines ORing `<PREFIX>_PERF_LOG` into the
`[perf]` print gate with the row untouched. The org and app names are literals in pure_main.cpp beside the profile's:
accepted, with the worker's note. README's paragraph says every run writes the log, which is true of the release as
players start it.
Merged: 2026-11-09 into batch/m2 (5a9e12c).
Notes: the release build's behaviour from Explorer and the Mac's /dev/null detection from Finder are unexercised: the
two window checks under "Open calls for Erik". The frame exit's status 4 is why the check reads the file, not the pty.
