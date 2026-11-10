// The enhancements: what the port offers beyond the PSP's game, each a player's option in the Esc menu
// (GameProfile::options, patch 0019-game-option-rows) and a hook of the profile's that reads it. E4 (D-017, task 072):
// the 30 fps modes row, game.sixty_fps, PURE_SIXTY_FPS. E6 (D-016, task 070): Flashes, game.smooth_flashes, PURE_SMOOTH_FLASHES.
// E7 (D-018, task 073): Text and sprites, game.sprite_upscale, PURE_SPRITE_UPSCALE, which the Metal backend reads itself.
// E5 (D-019, tasks 075 and 076): Texture detail, game.texture_detail, PURE_TEXTURE_DETAIL, which the Metal backend
// reads itself and the Vulkan renderer through GameProfile::texture_detail_option (patch 0020). E8 (D-022, task 089):
// Display rate, game.display_rate, PURE_DISPLAY_RATE (and the test switches PURE_DISPLAY_HZ and, task 091,
// PURE_DISPLAY_MARGIN), the kernel's vblank period a margin under the display's refresh (patch 0030-vblank-period).
// Every tool run has them off unless it names them (tools/purelib/port.py), so the checks measure the PSP's game;
// tools/framerate_check.sh is the check with E4 on, tools/flash_check.sh the one with E6 on, tools/sprite_check.sh
// the one with E7 on, tools/texture_check.sh the one with E5 on, tools/display_rate_check.sh the one with E8 on.
#pragma once

#include "hle/hle_common.hpp"
#include "profile.hpp"

#include <span>

namespace portablekit::enhancements {

// This game's options, for GameProfile::options.
[[nodiscard]] std::span<const GameOption> options();

// The hooks behind them: from the profile's register_extra_hle hook, once, after the framework's media calls are
// bound and before the test hooks (which PURE_TRACE_CALLS may wrap over them). Prints each option's start-up line.
void install(HleRegistrar &hle);

// Whether the race backend lives (E4's and E8's gate), for the test switch PURE_TEST_FRAME_COST_MS (task 507).
[[nodiscard]] bool race_running(const psprecomp::GuestMemory &m);

} // namespace portablekit::enhancements
