// The race rate fallback (task 507, GitHub issues 1 and 4; docs/timing.md "The race rate fallback (task 507)"). On a
// host that cannot finish the race's frames in time the kernel's pacer drops the debt (Kernel::pace_to_real_time:
// more than 100 ms behind, it starts again from the moment), so every frame missed is game time lost: the race and its
// sound run in slow motion. The race integrates measured dt (docs/timing.md, "The game's clock in a race"), so a
// lower vblank rate keeps it at real time with fewer frames. In a race (E8's gate, the race backend lives), when the
// measured seconds (perf::last_second()) say the game runs under kDownSpeed of real time for kDownSeconds in a row,
// the race's vblank period steps down: from the display's rate (E8's Display) to the PSP's 59.94 Hz, from 59.94 Hz to
// 29.97 Hz (two of the PSP's vblanks); and when the host's busy time a frame (guest plus render, or the GPU's if
// longer) fits kUpRoom of the next rate up's frame for kUpSeconds in a row, it steps back up. Nothing below a game
// frame of 29.97 Hz: a race at 30 fps by the game's own lock (+0x116c 0, two vblanks a frame) steps only from the
// display's rate to the PSP's. Outside a race the period is E8's. PURE_RATE_FALLBACK=0 turns it off;
// PURE_TRACE_RATE=1 prints the measured seconds it reads in a race.
#pragma once

#include "psprecomp/guest_memory.hpp"

#include <cstdint>

namespace portablekit::rate_fallback {

// From the end-of-frame routine's GE sync (enhancements.cpp), after E8, E4 and E6: `race` whether the race backend
// lives, `lock` the address of the frame object's lock byte +0x116c (0 when there is none; 0 there means the game's
// frame waits two vblanks), `countdown` the address of the flash countdown +0x117c (0 when there is none; a frame
// is locked while it is not 0 too, and a locked frame decrements it even from 0), `full_period` E8's period (the
// display's in a race at Display, the PSP's otherwise). Sets the kernel's vblank period when the fallback's differs
// from the kernel's, prints a line a step, and while stepped to 29.97 Hz holds the lock byte at 0 with the PSP's
// period (stage 2: the game's own 30-fps cadence; the period of 33366 us under PURE_RATE_FALLBACK=period), putting
// the byte back at the step up or the race's end, and the countdown the held frames ran negative back to 0.
// `display_period` is the display's refresh period in us (0 when unknown): a host held down probes the rate up only
// when its frame's cost less one such period would fit it (a present that waits for a vblank is cost the higher
// rate might not pay; anything more is not worth the probe's stutter).
void frame(psprecomp::GuestMemory &mem, bool race, std::uint32_t lock, std::uint32_t countdown,
           std::uint64_t full_period, std::uint64_t display_period);

} // namespace portablekit::rate_fallback
