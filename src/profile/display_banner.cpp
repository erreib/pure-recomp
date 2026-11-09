// The banner's display line (task 510): `[pure] display: WxH at R Hz, fullscreen|window WxH, scale S (target WxH)`,
// once, at the first flip whose shell has a window (the window does not exist yet when pure_main.cpp prints the
// `[pure] host:` line), from SDL's own calls on the shell's window. The GPU and the present mode are in the renderer's
// `[render] device` line and the `[perf]` line; this adds what they miss. Headless, `[pure] display: none (no window)`
// once at the first flip.
#include "settings/settings.hpp"
#if defined(PORTABLEKIT_HAS_RENDERER)
#include "shell/shell.hpp"
#include "ui/layer.hpp"

#include <SDL3/SDL.h>
#endif

#include <cstdint>
#include <iostream>
#include <sstream>

namespace portablekit {

void print_display_banner() {
    static bool printed = false;
    if (printed) return;
    printed = true;
#if defined(PORTABLEKIT_HAS_RENDERER)
    SDL_Window *window = ui::Layer::get().attached() ? ui::Layer::get().shell().window() : nullptr;
    if (window != nullptr) {
        std::ostringstream line;
        line << "[pure] display: ";
        const SDL_DisplayMode *mode = SDL_GetCurrentDisplayMode(SDL_GetDisplayForWindow(window));
        if (mode != nullptr)
            line << mode->w << "x" << mode->h << " at " << mode->refresh_rate << " Hz, ";
        else
            line << "unknown mode, ";
        int w = 0, h = 0;
        SDL_GetWindowSizeInPixels(window, &w, &h);
        line << ((SDL_GetWindowFlags(window) & SDL_WINDOW_FULLSCREEN) != 0u ? "fullscreen " : "window ") << w << "x"
             << h;
        const std::uint32_t scale = settings::current().internal_scale;
        if (scale != 0u)
            line << ", scale " << scale << " (target " << 480u * scale << "x" << 272u * scale << ")";
        else
            line << ", scale the window's (target " << w << "x" << h << ")";
        std::cout << line.str() << std::endl;
        return;
    }
#endif
    std::cout << "[pure] display: none (no window)" << std::endl;
}

} // namespace portablekit
