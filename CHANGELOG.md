# Changelog

## 0.3.0 (unreleased)

The HD texture pack on both platforms, the shield fixed at high refresh rates, and the Mac app on macOS 13 and 14.

- **The HD texture pack works.** 0.2.0 could not read the images in NR74W's HD texture pack (PPSSPP's ZIM format),
  so an imported pack changed nothing (#3), and the Mac version had no texture pack option at all. The port now
  reads ZIM as well as PNG, and the Mac draws packs as Windows does: Esc, Video, Import texture pack…, then the folder
  that holds `textures.ini`. The README's "The HD texture pack" section has the steps. A few screens keep the
  original art where the pack's download is missing files.
- **The shield at high refresh rates.** With Display rate on and a display above 60 Hz, a shield pickup often did
  not show, and a wall contact could leave the shield showing for the rest of the race, on every ship (#2). The
  effect now runs at the right speed at any refresh rate. Original was never affected.
- **macOS 13 and 14.** 0.1.0 and 0.2.0 quit at launch on macOS before 15. The app is now built for macOS 13.
- **Slow motion on slower machines** (#1). When a race cannot keep up with the display, it now lowers its frame
  rate, to 60 and then 30 fps, instead of running slow, and steps back up when the machine has room; the race keeps
  real time and the sound plays cleanly. `PURE_RATE_FALLBACK=0` turns it off. On an integrated GPU, Video,
  Resolution at 1x or 2x instead of Auto keeps the frame rate up.
- **A log for bug reports.** Opened from Finder or Explorer, the game writes `PureNative.log` to its data folder and
  keeps the previous run's as `PureNative-previous.log`: your machine, your display and the frame rate each second.
  Please attach it when you report a problem.
- **Hangs.** If the game stops drawing for five seconds, the log records what every game thread is waiting on, and
  the window's close button still works.
- **Windows 11 with Smart App Control on** blocks the program, which is not signed, with no option to run it, as it
  did 0.1.0 and 0.2.0. The README's "How to install" and the read-me in the zip say how to get past it.
- Not in this release, as before: ad hoc multiplayer and the in-game browser (shown as unavailable); download packs
  from the EU and JP editions; notarized or signed builds.

## 0.2.0 (2026-10-20)

The races at your display's refresh rate, and the sound that keeps up with it.

- **Display rate**, a new row at the end of the Video tab's game section, on by default: when the display runs
  above 60 Hz, Single Race and Tournament draw at its rate (120 frames a second on a 120 Hz display, 100 on a 100 Hz
  one), and Time Trial, Free Play and Zone too with the 30 fps modes row at 60 fps. The game's speed is unchanged;
  the race runs half a percent under the display's rate so that a missed refresh is won back without a hitch in the
  sound. The menus keep the PSP's pace. Original keeps the PSP's 60 everywhere, as before.
- **Performance** (the frame rate and frame times in the top-left corner, F3) now works on the Mac too, so you can
  see 120 against 60.
- **Sound at high refresh rates.** A sound channel that falls a few milliseconds behind keeps its content and
  regains its lead over the next seconds instead of skipping; the early-race skips heard on a 100 Hz display are
  gone. `PURE_AUDIO_SNAP=1` restores the previous behaviour for comparison.
- **Windows:** the Esc menu's folder buttons (the data folder, the download packs) open Explorer; before, Windows
  refused the address.
- The README is written for players; the developer reference moved to docs/.
- Not in this release, as in 0.1.0: ad hoc multiplayer and the in-game browser (shown as unavailable); download
  packs from the EU and JP editions; notarized or signed builds.

## 0.1.0 (2026-10-13, the first public release)

The whole single-player game on Apple Silicon Macs (Metal) and 64-bit Windows (Vulkan), from the player's own US
Greatest Hits disc image (UCUS-98612 v2.00).

- Every mode, class, league and circuit; profiles and saves in the PSP's own format, with import, export and
  backups; the movies, the music and the sound, including the SAS reverb.
- The US download packs installed from the Esc menu and loaded by the game itself (Gamma, Delta and Classic packs,
  the four bonus ships).
- Enhancements, each a menu row with the original behaviour one choice away: the picture at the display's
  resolution; the view at the window's shape (21:9 and wider, Aspect ratio: Fill); Time Trial, Free Play and Zone at
  60 fps; the full-screen flashes smoothed; texture detail at the internal resolution with anisotropic sampling;
  the menu art upscaled (off by default).
- Controls: keyboard (two layouts), PlayStation and Xbox gamepads as themselves, rebinding in the menu.
- Fidelity against the PSP: frame checks against PPSSPP captures on both renderers; the fourteen behaviour
  differences found by the audit fixed or explained (docs/fidelity.md).
- Not in this release: ad hoc multiplayer and the in-game browser (shown as unavailable); download packs from the
  EU and JP editions; notarized or signed builds.
