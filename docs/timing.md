# Frame pacing and the 30/60 fps split (spike S8, 2026-10-05)

Source: Ghidra decompile of `FUN_0886511c` (0x0886511c-0x08865357), the end-of-frame routine, in `out/limiter.txt`.
Addresses are for US v2.00 (UCUS-98612). The CWCheat "60 fps" code `0x200652A8` targets `0x088652A8`.

## What the routine does, in order
1. `FUN_088eda8c(0,0)`: GE sync (this function is the only caller of `sceGeDrawSync`; it also calls `sceGeListSync`).
2. Display-list bookkeeping (`FUN_08866200`, `FUN_088662fc`, `FUN_088913d8`, `FUN_08866498`, `FUN_08897f20`).
3. If a debug byte at `0x08a8f1fc` is set: a debug overlay (`FUN_08865f7c`, which animates with `sceDisplayGetVcount`).
4. `sceKernelGetGPI()` bits 0x40/0x20 switch `sceDisplaySetMode` between mode 0 and debug modes 0x60/0x1a at 480x272.
   GPI is the dev-kit switch block; on retail it reads 0, so mode 0 is used. Our HLE returns 0.
5. Pacing, chosen by GPI bit 0x80 (always 0 on retail), then by two fields of the frame object `param_1`:
   - if `*(u8*)(param_1+0x116c) == 0` (mode is vblank-locked) **or** `*(int*)(param_1+0x117c) != 0` (a countdown
     of frames that forces locking, decremented here): `n = 2 - (sceDisplayGetVcount() - lastVcount)`, clamped to
     1..2, then `n` times `sceDisplayWaitVblankStartCB()`. That is a **30 fps lock**: two vblanks per frame.
   - else `sceKernelDelayThreadCB(150)`: the frame runs free, bounded only by the GE sync in step 1. This is the
     "60 fps target" of Single Race and Tournament; the actual rate is whatever the frame costs.
6. `lastVcount = sceDisplayGetVcount()`.
7. `FUN_088ef6b8()`: frame-buffer swap (one of the three `sceDisplaySetFrameBuf` callers), result stored at
   `param_1+0x5df1`.

The cheat replaces the `bne a0,zero,0x08865298` at `0x088652a8` (the loop branch of step 5) with a NOP, so the
locked modes wait one vblank instead of two. Game logic that advances per frame then runs at double speed, which is
the reported "double speed in 30 fps areas".

## Consequences for the runtime
- Implement on the virtual clock: `sceDisplayGetVcount` (vblank counter), `sceDisplayWaitVblankStartCB` (block
  until the next vblank, run callbacks), `sceKernelDelayThreadCB`, `sceDisplaySetMode`, `sceDisplaySetFrameBuf`,
  `sceKernelGetGPI` (returns 0). Yakumo does not register `sceDisplayWaitVblankStart*` (MHP3rd paces through
  `sceCtrlReadBuffer`); PortableKit does (`host/hle/hle_media.cpp`: the waits, `sceDisplayGetVcount`), so the port
  needed no HLE of its own here. Our profile answers `sceKernelGetGPI` (`src/profile/pure_profile.cpp`: 0 as on
  retail, 1 under the test switch `PURE_TEST_UNLOCK_ALL`).
- The free-running modes are bounded by `FUN_088eda8c`'s GE sync: with a fast GPU backend they will reach the
  60 fps vblank rate; the vblank itself must still tick at 59.94 Hz on the virtual clock so `GetVcount` is sane.
- E4 (60 fps in locked modes) is not a one-instruction patch for us: the right change is to find what reads
  `param_1+0x116c` (the per-mode lock flag) and what advances per frame while locked. Callers of `sceDisplayGetVcount`:
  `FUN_0886511c`, `FUN_08865f7c` (debug overlay), `LoadingScreen_cpp__088822dc` (loading screen animation).
  Done as task 072 (D-017, "E4" below): the byte's readers are step 5 and the save dialog, and the race integrates dt.
- Input is read by `FUN_08898568` / `FUN_0889859c` (`sceCtrlReadBufferPositive`), not tied to pacing.

## The two lock fields (answered by the fidelity audit, task 035)
- `+0x116c` is set to 1 by the race backend's constructor (free-running frames: Single Race and Tournament) and back
  to 0 by its destructor and by the race managers of Free Play and the other 30-fps modes.
- `+0x117c` is FxScreen's countdown: the full-screen flash sets it to 2 on every frame it runs (an explosion near
  the camera, the ship put back on the track, the race-start fade), so a flash and the frame after it wait two
  vblanks. These are the race's two-vblank stretches, the game's own and PPSSPP's too (docs/fidelity.md; every
  writer: [What writes the two fields](history/fidelity.md#what-writes-the-two-fields)).

## E6: the flash lock cleared (task 070)
D-016: the player's Esc menu has a Flashes row (Video tab, Game section; `game.smooth_flashes`, `PURE_SMOOTH_FLASHES`;
patch 0019-game-option-rows), Smooth by default. With Smooth, `src/profile/enhancements.cpp` wraps `sceGeDrawSync`
(NID 0xB287BD61), which the end-of-frame routine calls once a frame at step 1, before step 5 reads the fields: when
the frame object (`*0x08A8E960`) is in user RAM and `+0x116c` is 1 (Single Race, Tournament), it stores 0 to `+0x117c`
first, so a flash frame takes the free path (`sceKernelDelayThreadCB(150)`) like any other. With `+0x116c` 0 (Time
Trial, Free Play, Zone, the frontend) nothing is written: their 30 fps is E4's question ("E4", below). No generated
code changes.
- The only reader of `+0x117c` in the corpus is `FUN_0886511c` (the load at 0x08865248, emitted twice in
  `generated/` as a branch delay slot; its decrement's store at 0x0886525C); the other stores are FxScreen's
  (`FUN_0882da04`, 0x0882E198) and the render manager's set-up (`RenderManager_cpp__088666c4`, 0x08866BC0). The only
  other `4476` in an address is `FUN_0889e5ac`'s constant 0x08A5117C, a string of the network error names, not the
  frame object.
- On the Vineta K start route (`tools/flash_check.sh`): with Original the fade waits two vblanks for 57 flips
  (5708 to 5764, 1.90 s); with Smooth none of flips 5708 to 6100 does, and the race clock starts 10.02 s after the
  fade's first flip (flip 6309) where it starts 10.04 s after it with Original (flip 6253): the same time in more
  flips, since the intro runs on the measured dt. A traced run shows one `sceGeDrawSync` a flip from the race's first
  frame on. TEAM SELECTION and the race load (to flip 5706) keep their two vblanks with either choice: the load's
  flips wait so with `+0x116c` 1 and the countdown 0, so their pace is not step 5's.
- Every tool run has Original unless it names the variable (`tools/purelib/port.py`'s `original_pacing`), so the
  suites, the HUD check and the sweep measure the PSP's pacing; `tools/flash_check.sh --race` has a swept race's
  stretches and laps with both. Task 070's run of Vineta K: Original, 4 stretches of 16 to 22 flips and laps of 59.6,
  64.1 and 56.4 s; Smooth, no stretch and laps of 62.9, 55.4 and 58.2 s (the mean 2.0% lower, inside the 5% the check
  allows; the follower's laps vary by more than that from lap to lap).

## E4: the 30-fps modes free-running (task 072)
D-017: the Esc menu's 30 fps modes row (Video tab, Game section, before Flashes; `game.sixty_fps`, `PURE_SIXTY_FPS`;
patch 0019-game-option-rows), 60 fps by default. In E6's `sceGeDrawSync` wrap and before E6's clear,
`src/profile/enhancements.cpp` stores 1 to the frame object's `+0x116c` when it reads 0 there while the race backend
lives (`DAT_08a8c5f4`, 0x08A8C5F4, and the frame object pointer both in user RAM). Time Trial, Free Play and Zone then
take step 5's free path as Single Race does; with Smooth E6 clears their flash countdown too, and with Original a
flash frame still waits two vblanks there. The frontend has no backend, so its byte is never written. No generated
code changes.
- The gate. `DAT_08a8c5f4` is 0 in the executable's .data; its only writers (Ghidra's references to it, and the stores
  at offset -14860 from 0x08A90000 in `generated/`) are the backend's constructor `BackendRoot_cpp__0880c068`, which
  stores the backend at 0x0880C0CC right after its 1 to `+0x116c` (0x0880C0C8), and its destructor
  `BackendRoot_cpp__0880c328`, which zeroes it at 0x0880C5CC (the byte at 0x0880C378). The other 25 references are
  reads.
- The byte's readers (the loads at offset 4460 in `generated/`): `FUN_0886511c` (0x08865240, step 5) and eight
  functions of MemStickUtil.cpp's save dialog, `FUN_088965e0`, `MemStickUtil_cpp__08896730`, `FUN_088968f4`,
  `MemStickUtil_cpp__08896b68`, `FUN_08896ea4`, `FUN_08897050`, `FUN_08897180` and `FUN_088972b8`, each of which
  saves it to `DAT_08b17c14` and stores 0 (the dialog runs at two vblanks; it calls `sceUtilitySavedataUpdate(2)`);
  the dialog driver `FUN_08897f20` (called at step 2), `FUN_08896d7c` and `FUN_08896e30` store the saved value back.
  Nothing else reads it. The race managers that store its 0 are `LinkObj_etc__08818d80` (SPFreePlay_RaceManager.cpp),
  `LinkObj_etc__08819a0c` (SPTimeTrial_RaceManager.cpp) and `LinkObj_etc__0881bc8c` (SPZone_RaceManager.cpp); every
  writer: [What writes the two fields](history/fidelity.md#what-writes-the-two-fields).
- What follows from step 5's code (read, not measured): a locked frame decrements the countdown even when it is 0
  (0x08865254), so it runs negative through a 30-fps race, and the hook never stores 0. With the option on from the
  race's start the byte is 1 at every step 5 and the countdown stays 0 outside a flash. Set to 60 fps in the menu
  during a 30-fps race, the race runs free at once with Smooth (E6 clears the countdown) but with Original only once a
  flash has counted down from 2; set back to Original, the byte stays 1 until the backend's destructor and the race
  ends at 60. A save dialog while the backend lives (the ghost's auto-load, `GhostShip_etc__0891e4cc` calling
  `MemStickUtil_cpp__08896b68`) runs free with the option on, the byte stored back to 1 the next frame; the port's
  savedata dialog does not read the update's vblank count.
- On the Time Trial route (`tools/framerate_check.sh`, Flashes Original in both): the frontend's flips 4000 to 5000
  have a median of 33.37 ms with either choice; the race's flips 6300 to 6900 33.37 ms and 29.97 flips a race-clock
  second with Original, 16.68 ms and 59.94 with 60 fps. The `on` line comes after flip 5704, in the race load after
  the TEAM SELECTION confirm (flip 5700): the backend is made there, the race's first frame is flip 5707 and the
  race-start fade waits two vblanks from 5708 to 5764 in both runs. The race clock starts at flip 6010 with Original
  and 6175 with 60 fps, 10.11 and 8.74 s after flip 5707: the route's Cross hold at flip 5900 comes 2.29 s sooner at
  60 fps, and with the hold moved to flip 6037 (where 5900 falls at 30 fps) the clock starts 10.04 s after 5707, as
  Single Race's does (above).
- A swept Time Trial of Vineta K (`tools/framerate_check.sh --race`, task 072's run): 29.98 flips a race-clock second
  with Original and 59.95 with 60 fps; the game clock (`DAT_08a8c3dc`) 0.9994 and 1.0001 s a virtual second; the
  standing start 42.1, 80.5, 124.2 and 174.4 km/h in the half seconds about 0.5, 1.0, 1.5 and 2.0 s of race clock
  with Original and 39.3, 77.5, 121.1 and 168.2 with 60 fps (2.8 to 6.2 km/h lower, each within the check's 5% or
  10 km/h; the first speed pad is at about 2.2 s); laps of 77.1, 69.8 and 65.2 s with 68 contacts against 65.5, 58.7 and 59.7 s with 44 (the follower reads
  its steering every 10 flips, twice as often at 60: its doing, not the game's speed).

## E8: the display rate (task 089)
D-022, as task 089's review amended it (2026-10-14): the Esc menu's Display rate row (Video tab, Game section, after
Texture detail; `game.display_rate`, `PURE_DISPLAY_RATE`; patch 0019-game-option-rows), Display by default, runs the
race's vblank at the display's refresh. Patch 0030-vblank-period makes the kernel's vblank period a runtime value
(`Kernel::set_vblank_period_us`, default `kVBlankPeriodUs`, 16683 us; a change applies from the next vblank, which
stays where it was due, and the count of vblanks stands), read by the tick, `last_vblank_us()`, the media HLE's frame
grid, vblank duration, hcount and vblank flag, and frame interpolation's game frame and rate (passed on at each flip);
the Metal shell asks for each picture one period after its frame's vblank. In E6's `sceGeDrawSync` wrap, before E4 and
E6, `src/profile/enhancements.cpp` sets the period to `round(1e6 / (rate x (1 - margin)))` (the rate clamped to
240 Hz; the margin 0.005 since task 091, below) when the row is
Display, the display's refresh (the window shell's `display_refresh()`, or the test switch `PURE_DISPLAY_HZ=N`) is
above 60.5 Hz and the race backend lives, and to the PSP's otherwise. "The race backend lives" is E4's gate:
`DAT_08a8c5f4` (0x08A8C5F4, stored by the backend's constructor in the race load, zeroed by its destructor) and the
frame object (`*0x08A8E960`) both in user RAM; not the lock byte `+0x116c`, which is 0 in the 30-fps modes at Original
and while the save dialog runs. So Single Race and Tournament run at the display's rate, Time Trial, Free Play and Zone
at it with the 30 fps modes row at 60 fps and at half of it at Original (two vblanks of the display's period: 60 on a
120 Hz display), and the frontend and the save dialog keep the PSP's cadence. One line a change, not a flip: `[pure]
display rate: off` (Original, or no display above 60.5 Hz), `[pure] display rate: 120 Hz display, the game at 119.40 Hz
in a race (margin 0.005), the PSP's 59.94 Hz outside one` (Display, outside a race: at start) and `[pure] display rate:
120 Hz display, the game at 119.40 Hz (margin 0.005, 8375 us a vblank)` (the race load: after flip 5700 on the Time
Trial route); until task 091 they read `120 Hz in a race, ...` and `120 Hz (8333 us a vblank)`. The game's speed is
unchanged because its frame timer integrates measured dt ("The game's clock in a race", below). The figures in the
bullets below are task 089's, at the exact display rate (8333 us); the margin's are in "The margin (task 091)".
- Why the frontend keeps the PSP's rate: task 089 first ran the period at the display's everywhere and compared shots
  at the same flip and at the same virtual time in both lanes of the main-menu route (out/e8probe/ on the Mac). Time
  drives the boot cards (SCEA, Studio Liverpool), the language screen's build-in, the flashing after the profile
  save's confirm (roughly) and the menus' typed help line: they match at the same virtual time. Frames drive the
  screens' build-in and build-out transitions: identical at the same flip at both rates, so twice as fast at 120. For
  example MAIN MENU's after the profile save, flips 4315 to 4341, is 0.90 s at 59.94 Hz and 0.45 s at 120. The frame
  count the timer keeps at `DAT_08a8c3d8` has two references in the corpus (its load and store in `FUN_08804390`) and
  is not passed on, so no one field slows the transitions; the review chose the race-only period instead.
- The race-start fade needs no hook: its two-vblank stretch doubles in flips and keeps its time. 1.902 s in 57 flips
  at 59.94; at 120, 1.883 s in 113 flips with the race-only period (the switch lands in the load, flips before the
  fade), 1.900 s in 114 with the period everywhere. FxScreen re-arms the countdown on every frame of a fade that dt
  times, so the countdown never halves it.
- On the Time Trial route (`tools/display_rate_check.sh`): the frontend's flips 4000 to 5000 have a median of 33.37 ms
  and 29.84 flips a virtual second in both lanes; the race's (race clock 1 to 6 s) 16.68 ms and 59.96 flips a
  race-clock second at 59.94, 8.33 ms and 120.00 at 120.
- A swept Time Trial of Vineta K (`tools/display_rate_check.sh --race`, three runs a lane in task 089, two of them with
  the period everywhere): 59.95 to 59.96 against 119.67 to 120.02 flips a race-clock second. The game clock
  (`DAT_08a8c3dc`) advances 1.0001 s a virtual second at 60 and 0.9962 at 120 (a guess, not checked: the float sum near
  1000 s rounds each 8.3 ms step down). The standing start is the same to 1.5 s (39.3, 77.5 and 121.1 km/h at 0.5, 1.0
  and 1.5 s against 38.9 to 39.2, 76.9 to 77.0 and 120.1 to 120.8). The first speed pad is not: its boost starts at
  2.152 s and 1266.83 m of track at 60, 2.144 s and 1266.32 m at 90 (one cell with `PURE_DISPLAY_HZ=90`), and 2.057 to
  2.067 s and 1262.20 to 1262.62 m at 120, on the same lateral line (z -96.8): 0.1 s and 4.6 m early at 120, the same
  in every run, and not a fixed frame-count lag (that would put 90 at about 2.10 s); not traced further. The 2.0 s bin
  then reads 168.2 km/h at 60 against 183.9 to 189.0 at 120. Mean laps of 61.97, 61.70 and 59.73 s at 60 against 58.70,
  57.03 and 58.70 at 120 (-5.3%, -7.6% and -1.7%), with 13.3 to 16.0 contacts a lap in both: the follower reads its
  steering every 10 flips, twice as often at 120, and its laps differ by 9% from run to run at one rate (lap 1: 60.5 and
  65.9 s). So the check bounds the flips, the game clock, the start to 1.5 s and the contacts, and reports the 2.0 s
  bin, the pad and the laps.
- In the window, on this Mac's 120 Hz display (`PURE_DISPLAY_RATE=1 tools/stutter_check.sh`, its budget doubled):
  PASS, 10 of 195 seconds with a frame over 25 ms, nine of them the sweep's results-panel shots every 30 flips after
  the race (165 to 199 ms each) and one in the race (25.9 ms, render). The `[perf]` lines of the race: 120.0 flips a
  second, frame avg 8.3 ms, max 9.5 ms at the median second and 13.2 at the 90th percentile, guest 1.4 and render
  6.9 ms. The Metal shell's `frame_rate_now` counts the last second's presents: 120.
- The Vulkan renderer's Frame rate row follows `game_rate()`: in a race at 120 it offers the game's own "120" and
  "Match display 120 Hz", nothing between (help: "Frames between the game's 120 a second"); outside a race, at the PSP's
  rate, its usual rates.
- Open: `kIdleVBlankLimit` (the kernel's deadlock report after 18000 vblanks with no thread to run) still counts
  vblanks, so in a race at 120 it comes after 2.5 minutes instead of 5; `sceDisplayGetFramePerSec` still answers 59.94
  (this game does not import it). Both are left as they are (scheduler code; no caller here).

### The margin (task 091)
Erik heard the sound stutter in a race on Vulkan at Display (2026-10-14). At a game rate equal to the display's refresh,
vsync becomes the clock that paces the game. The kernel holds the game to real time (`Kernel::pace_to_real_time`:
behind by less than 100 ms, it runs without sleeping to catch up), but a game at exactly the display's rate cannot
present faster than the display, so a frame that misses its refresh is 8.3 ms lost for good. The sound is made on the
game's clock, so it falls behind the device. Once it is a quarter of the sink's prebuffer late, the sink jumps the
stalled producer forward (patch 0024-audio-resync-counter's `resyncs=`), and each jump is a click. At the PSP's rate a
120 Hz display takes up to 120 presents a second, so the game has room to catch up. A margin gives it that room at the
display's rate: the race's vblank runs at the display's refresh times (1 - margin), so it catches up `margin` seconds a
second after a miss (5 ms a second at 0.005, about 1.7 s to win back one missed refresh). The cost is one repeated
refresh every 1 / (rate x margin) seconds (1.7 s at 0.005), the same picture shown twice. Since task 091
`src/profile/enhancements.cpp` uses `kDisplayMargin = 0.005`, and the test switch `PURE_DISPLAY_MARGIN=F` overrides it
(0 is the exact display rate).
- **The diagnosis** (the planning session, out/e8audio/ on the Mac). The race route with sound, `PURE_PERF=log`,
  `PURE_TRACE_AUDIO=1` and the stall trace, about 75 s of race in the window at 120 Hz:

  | Lane | Resyncs | Seconds under 99% | Submits blocked over 8 ms |
  |---|---|---|---|
  | Vulkan, Display | 13 | 8 | 21 |
  | Metal, Display (internal scale 1) | 33 | 17 | 0 |
  | Vulkan, `PURE_DISPLAY_HZ=119.4` | 1 | 0 | 0 |
  | Metal, `PURE_DISPLAY_HZ=119.4` | 1 | 0 | 0 |
  | Vulkan, Original | 1 | 0 | 1 |

  Vulkan's misses cost more than Metal's. Its swapchain has 2 images under FIFO, and MoltenVK blocks `vkQueueSubmit`
  11 to 35 ms for a drawable. Task 091 then found that the last three lanes were run with the window off screen: their
  unpaced menus presented 1300 to 2900 times a second, where vsync holds a window on screen to 120. So their clean
  result measured nothing, and the sweep below replaces them.
- **A window off screen measures nothing.** A window on screen presents at most the display's refresh a second when
  unpaced. A window that is fully covered, or on another Space, presents without vsync (hundreds a second), and a race
  in it never misses a refresh. In task 091's first runs, a browser window covered the game's 960x572 window (100%, from
  start to end; tools/winwatch.m lists the windows in front of it). macOS 15 does not bring a window launched from a
  terminal to the front over the active app, and an activation request from another process was ignored.
  `tools/display_rate_check.sh --audio` therefore judges the window from its unpaced presents: the probe refuses (exit 2)
  when the unpaced boot presents more than 1.5 times the refresh, and the run FAILs as "not on screen" when its unpaced
  race load does. It also runs under `caffeinate -d -u`, since a display asleep holds no vsync.
- **The measurement** (`tools/display_rate_check.sh --audio [--shell vulkan] --margin F`, task 091, 2026-10-15; this
  Mac's 120 Hz display, internal scale Auto (4 on Metal, 1920x1088; 2 on Vulkan, 960x544), the shipped Video defaults,
  tools/winwatch.m beside every run, the window uncovered in all of them). The bound is the review's call: at most 1
  resync (the race load's, as at the PSP's rate) and no second under 95% speed, a freeze-sized loss. The seconds under
  99% (one or two missed refreshes) are slips the margin's catch-up and the sink's lead absorb, and are reported.
  Since task 500 (2026-10-19) a channel restart (a jump over a second of audio, `resynced=` far past the late limit:
  the rig's race has one at its 8th second in every run) is printed apart as a restart and not bounded.

  | Margin | Shell | Runs | Resyncs | Seconds under 95% | Seconds under 99% | Result |
  |---|---|---|---|---|---|---|
  | 0 | Vulkan | 1 | 9 | 0 | 6 | FAIL |
  | 0.0025 | Vulkan | 2 | 4, 5 | 0, 0 | 5, 5 | FAIL, FAIL |
  | 0.0025 | Metal | 2 | 1, 1 | 0, 0 | 1, 0 | PASS, PASS |
  | 0.005 | Vulkan | 2 | 1, 1 | 0, 0 | 2, 3 | PASS, PASS |
  | 0.005 | Metal | 2 | 1, 1 | 0, 0 | 4, 2 | PASS, PASS |

  So 0.005 is the smallest of the brief's margins (0.005, 0.0025, 0.001) at which every run on both shells passes.
  0.001 was not run, since a smaller margin cannot pass where 0.0025 failed. Metal at margin 0 was also measured once,
  with the window off screen at the race load but on screen in the race: 105 resyncs, 61 seconds under 99% and two 1 s
  stalls from the window being covered and uncovered. The guard voids that run, but its race fails the same way as the
  diagnosis's. Why Metal holds the sound at 0.0025 and Vulkan does not is a guess, not traced: Vulkan's misses cost
  more (the diagnosis's submits blocked 11 to 35 ms with two swapchain images), so 2.5 ms a second may not win the time
  back before the sink jumps. The presents a second (medians) are 119.4 to 119.9 at 0.005 on both shells.
- **What the margin moves elsewhere.** On the Time Trial route at `PURE_DISPLAY_HZ=120` (`tools/display_rate_check.sh`),
  the race makes 119.41 flips a race-clock second at a median of 8.38 ms (the check centres its bound on 120 x (1 -
  margin), plus or minus 3), and the race-start fade lasts 1.89 s in 113 flips. In the swept Vineta K Time
  Trial (`--race`, one cell a lane at 0.005):
  - 59.95 against 119.41 flips a race-clock second.
  - The game clock 1.0001 and 1.0011 s a virtual second.
  - The start: 39.3/77.5/121.1 against 38.9/77.2/120.6 km/h.
  - Contacts: 15.3 and 13.0 a lap.
  - Reported, not bounded: the mean lap 58.60 against 58.27 s (-0.57%), the 2.0 s bin 168.2 against 176.5 km/h, and
    the first speed pad 0.050 s and 2.53 m early (at the exact rate, 0.085 to 0.1 s and 4.2 to 4.6 m).
- **Open.** The swapchain's image count and the presents themselves, which hold the game thread on a missed refresh,
  are a renderer question this task leaves alone (vendor/). The rig's 100 Hz display: below.
  The Vulkan Frame rate row's offer at a game rate of 119.4 is unchecked: `game_rate()` reads 119.52 there, and the
  governor interpolates only above the game's rate plus 0.5, so 120 adds nothing.

### On the rig's 100 Hz display
The rig (RTX 3080, an i5-8600K, a 100 Hz display) runs the race at Display at 100 Hz, 99.50 Hz with the margin
(10050 us a vblank). Moved here by task 092 from docs/windows.md's rig checklist and docs/status.md's E8 notes.
- **The storms** (task 091-display-rate-storms, 2026-10-14):
  Measured 2026-10-14 (task 091-display-rate-storms, before the margin): on this rig (RTX 3080, its CPU)
  the 100 Hz race does not fit 10 ms, storms or not. A race frame costs about 11.7 ms of host work whatever the
  rate (game 3.3, sceDisplay's host work 2.1, render 4.3, fence 1.6 ms), so the race holds 85 fps and runs at
  85% speed, with the effect storms dipping to 76 to 80%. Original (60, with 6 ms to spare a frame) is the
  smooth setting on this machine. A clean Display rate at 100 Hz needs about 2.5 ms a frame more headroom
  (25%: the mean overrun plus the storms' 0.7 ms), and more at 120 Hz. The margin's 10050 us vblank widens the
  budget by only 0.05 ms, so these figures stand with it.
- **The sound**: The rig's 100 Hz run (2026-10-15, e4f1fb7 plus the probe's CR fix): `--audio --shell vulkan` FAIL, 4 resyncs at
  the margin 0.005 and 3 at margin 0, at the same audio seconds both times (the race load, then about 4 and 9 s
  into the race; clean after). Speed held: medians 99.5 (100.0) presents and game flips a second, no second under
  95%. So the rig's skips are not the margin's mechanism (no time lost to misses) but an early-race settling: the
  sink's lead falls from about 7400 frames in the menus to 1000 to 3000 at the race start. The sink's tolerance of a
  late producer (task 081's fork) is the candidate. Task 098 (2026-10-19, patch 0031-audio-sink-late-writes, D-023)
  makes the sink keep a late producer's content and rebuild the lead by slowing the device 1% for about 4.6 s;
  the rig's runs (task 500, 2026-10-19) PASS the probe on a quiet machine once channel restarts are counted apart,
  and show the dip two ways (docs/tasks/500-rig-batch.md, reading 1; `PURE_AUDIO_SNAP=1` restores the old rule).
  Task 501 (the same day) arms the recovery from a 2048-frame lead instead of 512, so the race load's landing starts
  it while a lead is left: on the rig the lead's minimum over the race's first ten seconds reads 1091 to 1707 frames
  across the runs, no silence after the load's second, and the dip at race second 4 passes under an already-armed
  ratio (docs/tasks/501-audio-sink-early-arming.md, Result). Erik's played race (2026-10-20, marked with patch
  0032-trace-marks) then showed the late rule's hole: a two-second dip to 90% at the race start left a deficit under
  the 2048-frame stall floor, and the device played 1.4 s of silence after the dip, so task 503 lowered the floor
  to 256 frames (a dip of a few milliseconds keeps its content, anything larger is one click), and measured that
  the played race itself keeps real time: speed median 100%, 7 of 167 seconds under 95% (the start, two
  effects-heavy stretches, the Esc menu's resume), so the storms route's 85 to 90% is the harness's live-file
  steering. The race load itself snaps the producers it stopped
  once or twice when they resume (one or two `resyncs=` in the load's second, by how the load's stalls fall), so
  since task 501 the probe counts the load's snaps (the `[audio]` lines before `[pure] paced from frame`) apart and
  bounds the paced race at none. Also notable: this route held full speed at 100 Hz where task
  091-display-rate-storms' stutter_check route measured 85%, and 90% again on 2026-10-19 (task 501: median 90%,
  148 of 215 seconds under 95%, frame avg 11.2 ms); the leading candidate is the sweep's live-file steering, which
  costs the rig 15 to 25 ms of render on every tenth flip (tools/stutter_check.sh's header, task 077: 150 of that
  run's 165 frames over 25 ms were live-file flips), a cost a player's gamepad does not have; the second difference
  is the weapons the follower picks up. What settles it is a played race at Display with `PURE_PERF=log`
  (`PURE_TRACE_AUDIO=1` with it, read by `tools/audio_hiccups.py`): speed near 100 says the harness, under 95 says
  the game. Erik's ear on the staged build (2026-10-15, before tasks 098 and 501): "betterish", but more audio hiccups than the
  Mac build. The probe needed a fix to run on Windows at all: its Python prints `yes\r\n`, `read` kept the
  `\r`, and every run refused as "not on screen" (tools/display_rate_check.sh, one line).

### The shield effect (task 107)
GitHub issue 2 (2026-10-22, a 120 Hz Mac): at Display a Shield's shell did not show after the pickup, and after the
first contact it showed for the rest of the race, on every ship; Original behaved.
- **The cause.** The Shield (Backend/Weapons/Shield.cpp) is a LinkObj that `LinkObj_h__0892425c` makes when a ship
  raises its shield (constructor `FUN_08946054`, kept at the ship's +0x9fc; the ship's earlier one is killed). Its
  update `FUN_08946918(dt, this)`, slot +0x24 of the vtable 0x08AC2ACC that the walker `FUN_08893284` calls once a
  frame, eases in whole 60 Hz frames of the frame's dt:
  `n = (int)(dt / 0.016666668)`, then n steps of `colour += 0.15 * (target - colour)` (+0x118..+0x124 towards
  +0x108..+0x114) and of `scale += 0.2 * (target scale - scale)` (+0x130), the shells' colour with a pulse of
  `sin(clock * 15)`, `clock += dt` (+0x15c), and `if (dying && colour.a <= 0.1)` it marks itself dead and returns 0.
  The constructor's alpha is 0 and its target's 1; a contact (`FUN_08947030`, from the ship's updates
  `FUN_08926ae4` and `FUN_0892935c`) sets the colour to the flash colour (alpha 1) and the scale to 1.1 outright; the
  end (`FUN_08947080`, from `FUN_089243ec`, about 5 s after the pickup) sets the target to 0, the target scale to
  1.2 and the dying flag. At 119.40 Hz a frame's dt is 7.4 to 9.4 ms (the port's clock moves in 1 ms steps, "The
  game's clock in a race" below), so n is 0 on every frame: no build-up, a contact's flash stays, and the colour never
  fades to the delete test. With Flashes at Original a full-screen flash's two-vblank frames (16.75 ms) give n = 1,
  which is how a stuck effect sometimes ended after 11 to 55 s in the headless runs; with Smooth (the default) none do.
  At Original the port's 15.683 ms frames take no step either (a third of them): the effect eases at about 38 steps a
  second where the PSP's 16.68 ms frames give 60 (its rise and fade 0.37 to 0.47 s against 0.25). Left as it is:
  Original runs the generated code.
- **The fix** (`src/profile/shield_step.cpp`). While the race's vblank runs faster than the PSP's (E8's period under
  16683 us), `FUN_08946918` is overridden (registered once, at the first such frame, from E8's hook in the GE sync;
  `[pure] shield step: FUN_08946918 overridden, ...`): each call adds its real dt to the effect's carry, takes the
  whole 60 Hz frames out of it as the call's n, and hands the generated body a dt that gives n (the real dt when it
  already does, else n + 0.5 frames). The body's clock then holds the handed dt, so at the effect's next call, before
  its body runs, the clock is put back to what the generated code would hold (the last call's clock plus its real dt,
  bit for bit), so the pulse reads the real clock. Not after the body returns: the body can leave through the
  runtime's outer loop at a call it cannot chain, and after a 0 return the object is dead. At the PSP's rate (the row
  put back to Original in a race) the override hands the real dt; with the row at Original from the start, or a
  display at 60 Hz, nothing is registered. `PURE_SHIELD_STEP=0` keeps the generated code at Display
  (`[pure] shield step: off ...`). `PURE_TRACE_SHIELD=1` prints every ship's live Shield once a flip from guest
  memory alone (docs/developing.md).
- **Measured** (headless, Vineta K, the sweep's follower; task 107, 2026-10-23): at Original 8 effects in a race,
  all AI, each built up (alpha to 90% of its target in 0.37 to 0.47 s), ended by its delete test, and lived 5.22 to
  5.42 s (the end called at about 4.99 s of it). At 120 with the fix 16: rise 0.250 to 0.268 s, fade 0.226 to
  0.243 s, life 5.225 to 5.244 s, all deleted on time. At 120 with `PURE_SHIELD_STEP=0` 9: the 5 with no contact never
  built up (invisible, deleted on time at alpha 0), the 4 with one lived 11.3, 11.4, 37.7 and 55.2 s.
  `tools/shield_check.sh` runs both lanes (docs/verification.md), with `--no-damage`: PASS on 2026-10-23, 5 effects
  at Original (life 5.340 to 5.439 s, median 5.371; rise and fade medians 0.384 s) and 10 at 120 (life 5.225 to
  5.227 s; rise 0.250 to 0.252 s, fade 0.226 to 0.235 s), 190 and 193 s of wall time.
- **The census** (functions of the corpus that build a frame-sized constant, 1/60, 1/30, 60.0 or 30.0, and convert a
  float to an integer within 60 lines; out/107/census.py on the Mac, over config/function_map.csv). Ten more have the
  shield's shape, `for (i = 0; i < (int)(dt / 0.016666668); i++)` easing a value, so they stall at Display too; not
  fixed here (the next brief's), placed by their neighbours in config/function_labels.csv and by what their decompile
  touches:

  | function | loops | what it eases (from the decompile) |
  |---|---|---|
  | `FUN_08858ad0` | 2 | an effect with two models (+0x184, +0x188) and a delete test, before Disruptor.cpp |
  | `FUN_0885a010`, `FUN_0885a5bc`, `FUN_0885aad4` | 1 each | DisruptorFx.cpp effects: a model's colour, then their delete test |
  | `FUN_0885ae9c` | 1, per element | DisruptorFx.cpp: a list of parts, each eased, then the delete test |
  | `FUN_0886b274`, `FUN_0886bc6c` | 1 each | the ships' engine flares (EngineFlare_Importer.cpp; the second calls the first) |
  | `FUN_089379f8` | 4 | after FxLensflare.cpp, before FxWeather.cpp: four values (it also calls `FUN_088da928`, the function the shield's pulse calls) |
  | `FUN_08945850`, `FUN_08945a80` | 1 each | the `~UNDERWATER` and `~WIND` sound emitters' level (the second deletes itself when done) |

  The widened search's other hits are not steps: `FUN_0881dd18` and `FUN_0887d9e8` divide a time by 60.0 into
  minutes (a clock's text), and `FUN_0886e4f8` picks one of 16 frames from the backend's clock (+0x44) times 30 (time,
  not dt). `sceDisplayGetVcount` is called by the end-of-frame routine `FUN_0886511c`, `FUN_08865f7c` beside it and
  the loading screen (`LoadingScreen_cpp__088822dc`): the pacing this section describes, no effect. Not looked at: a
  step by `dt * 60` or `dt / (1/60)` held in a register from elsewhere (a constant built more than 24 lines before
  its use or loaded from memory), a frame counter compared for equality, and anything the 60-line window misses.

## The race rate fallback (task 507)
GitHub issue 1 (an i7-6600U with HD 520, two ROG Ally owners) and the rig's UHD 630 (task 506): on a host that
cannot finish a race frame by its vblank the race runs in slow motion, sound included. The kernel's pacer
(`Kernel::pace_to_real_time`) drops any debt over 100 ms, so every frame missed is game time lost, and under FIFO a
frame that misses its refresh waits for the next one. The race integrates measured dt ("The game's clock in a
race", below), so a lower vblank rate keeps it at real time with fewer frames. GitHub issue 4 (a display above
120 Hz at Display asking for more frames than the host can make) is most likely the same case from above.
- **The rule** (`src/profile/rate_fallback.cpp`, called from E6's `sceGeDrawSync` wrap after E8, E4 and E6). In a
  race (E8's gate: the race backend lives), each new measured second (`perf::last_second()`, which headless runs
  fill too: the flip closes a frame whatever the shell) is read once. A second is not counted when it is the race's
  first two (the load's end), the one after a step, or one not held to real time (`Kernel::real_time_of` empty:
  unpaced, Unthrottled, a load running fast), since its speed then measures no host, nor one whose longest frame
  took over 100 ms (a stall: a pipeline compile at the first race, a host hiccup; not a rate). Two seconds in a row
  under 95% speed (emulated over real time: the pacer's loss itself, whatever the cause, CPU, GPU or a refresh
  missed) step the period down; from the display's rate the bar is 85% over three seconds, so a host a little short
  of 100 or 120 Hz (the rig's RTX 3080 at 100 Hz: 93% in a race's busiest seconds) keeps the rate the player chose
  while one at 65 to 80% (issue 1's Allys at 120) steps to 59.94. Five in a row at full speed whose frame cost (the
  frame's time less the pacer's sleep, so the GPU's fence and present waits count; stage 3 below says why not the
  busy time) fits 75% of the next rate up's frame step it back up; the step back to the display's rate reads the
  busy time against the whole display frame instead, since at that rate every present lands on its own vblank and
  the wait at 59.94 Hz under FIFO is free time there. The step up asks for more room and a longer stretch than the
  step down: that is the hysteresis. Every step up is a probe: one that fails (the step down again within 10 s)
  doubles the wait before the next, from 15 s up to 300. A host held down with no room probes the rate up after
  60 s (doubling too), and only when the mean cost of the held seconds less half a display vblank (a present's
  expected wait for one, which the higher rate might not pay) would fit. The pacer's dropped debt would be the more direct signal, but the kernel
  does not expose it, and the speed reads the same loss a second at a time.
- **The steps.** The display's rate (E8's Display: 100 or 120 Hz here, up to the clamp of 240) to the PSP's 59.94 Hz
  in one step, then 59.94 to 29.97 Hz (two of the PSP's vblanks, 33366 us); at Original 59.94 to 29.97. Nothing
  makes the game's frame longer than 29.97 Hz's: a race at 30 fps by its own lock (`+0x116c` 0, the 30-fps modes at
  Original) steps only from the display's rate to 59.94 (a game frame of two vblanks, 29.97 fps), and a level below
  that floor goes back up to it if the lock turns 0 mid-race. No step between 240 and 59.94: unmeasured (no tested
  machine has such a display). 29.97 Hz is the game's own 30-fps cadence, so the census's whole-60-Hz-frame steps
  (`n = (int)(dt / 0.016666668)`, task 107) take n of 1 or 2 as in the game's 30-fps modes, and the shield override
  needs nothing: at 59.94 and 29.97 Hz the race is not faster than the PSP's, so `shield_step.cpp` hands the real dt
  (registered earlier at Display) or is not registered (Original). At the race's end the period goes back to E8's.
- **Lines.** `[pure] race rate: 59.94 Hz -> 29.97 Hz (speed 60% over 2 s) t=T` and `[pure] race rate: 29.97 Hz ->
  59.94 Hz (cost 6.9 ms a frame over 5 s) t=T` (or `(a probe after 60 s at a mean cost of 16.6 ms a frame)`), only
  in a race. `PURE_RATE_FALLBACK=0` turns it off (`[pure] race
  rate fallback: off (PURE_RATE_FALLBACK=0)`); `PURE_TRACE_RATE=1` prints each measured second it reads, and the test
  switch `PURE_TEST_FRAME_COST_MS=N[:FLIP]` makes the guest thread busy-wait N ms at each race flip (until flip
  FLIP), a slow host (docs/developing.md).
- **The check**, `tools/rate_fallback_check.sh` (four Single Race cells of Vineta K, headless, the shield check's
  follower, paced from flip 5650, before the race load): figures in task 507's Result
  (docs/tasks/507-race-rate-fallback.md). In the first runs (Windows, the null backend) the 22 ms cost dropped the
  race to 60 to 78% speed and the fallback stepped to 29.97 Hz before the race clock started, after which the race
  ran at 99 to 101% a second with 4 ms a frame of pacing to spare; with the cost ended, the step back up came after
  the five seconds with room (busy 6.9 ms a frame).
- **The sound.** A step changes the game's frame rate, not its clock, so the sink should see nothing. Headless with
  `--sound` on Windows the sink snaps its producers about ten times a second through the whole run (the unpaced
  menus, the race at 59.94 and 29.97 Hz, before and after the cost), so the check counts a step's resyncs over that
  median. The window check on the rig settles it by ear.
- **Frame interpolation** (read from vendor/portablekit/host/gpu, not run). `pacing::game_rate()` follows the vblank
  period, so at 29.97 Hz it reads 30.0 and the Frame rate row offers the game's "30" and the rates above it. The
  governor rebuilds its ladder only when the wanted rate changes by more than 0.5 Hz (vulkan_renderer.cpp), and Match
  display's wanted rate is the display's whatever the game's, so after a step the ladder built at the race's start
  stays: at Match display the governor keeps presenting at the display's rate and interpolates the fallen race up
  to it, which should hide the step's lower frame rate, at the blending's cost on a host that was already slow.
- **Stage 2: 29.97 Hz by the lock byte.** No sound path here had run under a vblank longer than 16.7 ms, so the step
  to 29.97 Hz now keeps the PSP's period and holds the frame object's lock byte `+0x116c` at 0 (two vblanks a frame,
  the game's own 30-fps cadence), after E4's store of 1 at the same GE sync, and puts the byte back at the step up or
  the race's end, with the flash countdown `+0x117c` back to 0 when the held frames ran it negative (step 5
  decrements it in every locked frame, from 0 too, and a countdown that is not 0 locks the frame as the byte does:
  without that the race stayed at 30 fps after the step up, the off lane of 2026-11-10; a flash's positive count is
  left to finish). E6's Smooth then changes nothing at that rate, as in the 30-fps modes at Original. The period step
  (33366 us) stays behind `PURE_RATE_FALLBACK=period` for the comparison. The three sound lanes
  (`tools/rate_fallback_check.sh --sound`, 2026-11-09, Windows headless) did not settle it. The no-cost baseline
  itself snapped about 10 times a second for 38 s from the race's start (audio seconds 197 to 234). The lock-byte
  lane did so from its step down to 18 s after its step up (199 to 258), and the period lane not at once. The figures
  are in task 507's "Result, stage 2".
- **Stage 3: the window runs on the rig (2026-11-10, the planning session).** The UHD 630 at 2x fullscreen
  (3440x1440 at 100 Hz, FIFO), sound on, the lock-byte step, `PURE_GPU=integrated` (out/507verify/ear_lock*.log,
  not committed). Held at 29.97 Hz the race is right: speed 100%, GPU 7 to 12 ms a frame, the sound clean (no
  resync, no late write). At 59.94 Hz this GPU gets 48 fps (a 20 ms frame: its work plus the present's wait under
  FIFO at 100 Hz), speed 60 to 81%, 5 to 12 resyncs and 40 to 58 late writes a second. The first run flapped: the
  step up read the busy time (9 to 12 ms, under the 12.5 ms of room), stepped up, missed for two seconds, stepped
  down, eight times in 80 s, three seconds of stutter each (Erik: choppy, stuttering, inconsistent speeds). The
  frame's cost (its time less the pacer's sleep) read 19 to 25 ms there and says 60 does not fit: the step up reads
  it now. The probe that keeps a host from sticking at 30 fired once at 61 s while its gate took one second's cost
  less a whole vblank (21.7 less 10: under the room); on the mean of the held seconds less half a vblank (16.6 ms)
  it does not, and the fourth run held 143 s at speed 0.997 or better with one resync at the step and no late
  write. The headless check's off lane found the other defect of stage 2 the same day: after the step up the race
  stayed at 30 fps for the rest of the race, because every locked frame decrements the flash countdown `+0x117c`
  (from 0 too) and a countdown that is not 0 locks the frame as the byte does; the release stores 0 to a negative
  countdown. Open: a 60 Hz display (the probe's case: the present's wait at 30 fps is free time at 60) is unmeasured,
  the Mac's display or the rig's set to 60 Hz; the period variant was not compared by ear (the lock-byte step is
  clean at 30, so the question is moot unless the 60 Hz case says otherwise). The release's own log then showed the
  other side: on the RTX 3080 at Display (100 Hz) the first race's first two seconds (93% with a 113 ms frame, 67%
  with the render thread warming up at 9.4 ms) stepped a host that holds 100 Hz to 59.94 for the whole race, and
  the way back (cost 7.5 ms at most, where the frame at 59.94 under FIFO at 100 Hz carries a present's wait) never
  came: a locked 60 fps on the strongest host we have. Hence the stall seconds left out, the 85% over three seconds
  from the display's rate, the busy-time step back to it and the doubling wait after a failed step up; the run
  after it held 99.49 Hz at speed 1.000 (12 race seconds, busy 7.3 ms, the first second a stall and skipped).
- **What it leaves.** A host that cannot hold 29.97 Hz slows as before (the game's dt clamp is 0.067 s: a lower rate
  would change the race). Frame skipping (PortableKit's open PR 44) stays the tool for that host. A display above
  120 Hz at Display (issue 4) steps straight to 59.94, unmeasured.

## Frame structure (from `out/frame.txt`)
- `FUN_088ed190` is the GE init: `sceGeEdramGetAddr`, `sceKernelCreateEventFlag`, `sceGeSetCallback` (one callback
  set with signal/finish handlers that set the event flag), then an initial `sceGeListEnQueue` + `sceGeListSync`.
  This is the sceGu library pattern; the game links a sceGu-like layer, not raw GE commands scattered in game code.
- `FUN_088ed284` is the per-frame `sceGeListEnQueue` (display list start, stall address, callback id, args).
- `FUN_088eda8c` is `sceGuSync`-like: `sceGeListSync` then `sceGeDrawSync` with the mode arguments it receives.
- `FUN_088ef5a8` sets mode and frame buffer at init (`sceDisplaySetMode` + `sceDisplaySetFrameBuf`); `FUN_088ef650`
  and `FUN_088ef6b8` are the two swap variants (`sceDisplaySetFrameBuf` with different sync modes). The end-of-frame
  routine calls `FUN_088ef6b8`.
For the runtime this means: GE callbacks must be delivered as guest interrupts that set an event flag (Yakumo does
this), `sceGeListSync`/`sceGeDrawSync` must block until the list is done on the virtual clock, and
`sceDisplaySetFrameBuf` with the "next vblank" mode must take effect at the next vblank, not immediately.

## The game's clock in a race (task 046, 2026-10-07)
- **The frame timer.** `FUN_08804390`, once a frame: `dt = (low word of sceKernelGetSystemTimeWide - the last one) *
  scale`, clamped to 0..0.067 s (two flags at `DAT_08a8e964`/`DAT_08a8e965` force 1/30 or 1/60 instead; neither is
  set in a race); `FUN_08893284` hands it to every object, which sums it into its own clock (the frontend root's
  +0x44 is the one the race seed is taken from, docs/fidelity.md difference 13). The game's physics, camera and
  timers integrate this dt.
- **The port's frame times move in 1 ms steps.** The kernel's virtual clock advances by `kStarvationQuantumUs`
  (1000 us) every 20000 dispatches of the outer loop, so a frame measures 15683, 16683 or 17683 us at 60 fps (32366
  to 34366 us at 30 fps) where PPSSPP measures the vblank plus the frame's emulated CPU time (15957 to 17201 us in a
  Vineta K race second). Averaged over a second both are the vblank rate; frame by frame the game integrates
  different steps, which is all that parts the player's path from PPSSPP's on Karbonis (difference 14) and part of
  why the AI ships differ (difference 13). The test switch `PURE_TEST_RACE_CLOCK` (`src/profile/test_hooks.cpp`)
  replays PPSSPP's frame times for the scorecard.
- **The busy-time charge (task 051's finding).** The framework's kernel adds a thread's wall time to the virtual
  clock when it runs over 100 ms without a wait (`Kernel::charge_busy_time`, up to 250 ms), so on a loaded machine a
  headless run can take a step of 100 ms or more that a run on an idle one does not, and from there race another
  race. `PURE_NO_BUSY_CLOCK=1` (the framework's switch) turns the charge off; the shared runner (`tools/purelib`,
  task 050) sets it for every headless run of the tools, and a player's game keeps the charge.
- **The race load's length does not reach the race.** The race's two seeds are drawn at the TEAM SELECTION confirm,
  before the load; the load draws the same 2566 random numbers on both sides whether it takes 5 flips (the port) or
  34 (PPSSPP), the frame timer is not called while it runs, and the first frame after it is capped at 0.067 s on
  both. With the race clock pinned the port's shorter load (D-011) leaves the random sequence PPSSPP's for 20 s.
