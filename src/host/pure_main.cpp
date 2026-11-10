// Our entry point (task 022). `PureNative --replay FILE ...` replays a GE backend recording (src/tools/ge_replay.cpp);
// anything else goes to the framework's main, which CMakeLists.txt compiles as portablekit_main (HOST_MAIN_NAME), so
// the game starts exactly as it did when that was main().
//
// On macOS the game runs on the Metal shell and the Metal GE backend unless the environment names others (D-008, task
// 028): PURE_SHELL and PURE_GE_BACKEND are set here only when unset, so an explicit value (also an empty one, which
// the framework reads as vulkan) always wins, and PURE_NO_RENDER keeps its meaning (the headless shell, whatever
// PURE_SHELL says). Under the Vulkan shell (PURE_SHELL vulkan or empty, PURE_NO_RENDER unset) the backend left unset
// is vulkan: that shell shows only the Vulkan backend's pictures (task 093), so PURE_SHELL=vulkan alone is the Vulkan
// path. A replay names its backends on its command line and is left alone.
// Since task 102 (D-025) the backend left unset is `models` on every platform, which wraps the one above: it draws
// the figures as models when the Video tab's Crowds and people row says so and hands every other call over unchanged
// (src/gpu/models_backend.cpp). The backend it wraps is PURE_GE_MODELS_INNER, set here when unset to what
// PURE_GE_BACKEND would have been: metal, or vulkan under the Vulkan shell, and vulkan elsewhere. A tool that names a
// backend (PURE_GE_BACKEND=metal, vulkan, null or record) runs without the wrapper.
// In a release build (PURE_MODELS 0, D-027) the backend left unset is the one the wrapper would wrap, metal or vulkan,
// as before task 102: the models features are not in a release.
//
// The log file (task 510): a program with no console or terminal to print to (the Windows release, windows subsystem,
// started from Explorer; the macOS app started from Finder, whose stdout is /dev/null) writes stdout and stderr to
// PureNative.log in the data folder (PURE_DATA_DIR, else SDL's preference folder with the profile's names, computed
// here the way host/install/user_data.cpp does it since the framework has not started yet), the previous run's kept as
// PureNative-previous.log, as PortableKit's Android app does (android_app.cpp, redirect_output). PURE_LOG_FILE=PATH
// forces the redirect to PATH in any build, PURE_LOG_FILE=0 turns it off. A redirected run sets PURE_PERF_LOG=1 when
// unset (patch 0037-perf-log-switch), so the per-second [perf] line is in the log with the overlay off. Every run then
// prints the `[pure] host:` banner: the version, the OS, the CPU and the memory.
#include "../tools/ge_replay.hpp"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <string>
#include <string_view>
#include <system_error>

#if defined(PORTABLEKIT_HAS_SDL)
#include <SDL3/SDL.h>
#endif
#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#if defined(_M_X64) || defined(__x86_64__)
#include <intrin.h>
#endif
#else
#include <sys/stat.h>
#include <sys/utsname.h>
#include <unistd.h>
#endif
#if defined(__APPLE__)
#include <sys/sysctl.h>
#endif

#ifndef PURE_VERSION
#define PURE_VERSION "unknown"  // CMakeLists.txt defines it for this file: the project's version
#endif

namespace {
// Sets `name` to `value` unless the environment already has it (an empty value counts as set).
void set_default(const char *name, const char *value) {
#if defined(_WIN32)
    if (std::getenv(name) == nullptr) _putenv_s(name, value);
#else
    setenv(name, value, 0);
#endif
}

std::filesystem::path utf8_path(const std::string &text) {
    return std::filesystem::path(std::u8string(text.begin(), text.end()));
}

// Whether stdout reaches nobody: no standard output handle (a windows-subsystem program started from Explorer), or
// /dev/null and not a terminal (an app started from Finder). A shell, a pipe or a tool's pty is never this.
bool output_is_lost() {
#if defined(_WIN32)
    const HANDLE out = GetStdHandle(STD_OUTPUT_HANDLE);
    return out == nullptr || out == INVALID_HANDLE_VALUE || _fileno(stdout) < 0;
#else
    if (isatty(STDOUT_FILENO)) return false;
    struct stat out{}, null{};
    if (fstat(STDOUT_FILENO, &out) != 0) return true;
    return stat("/dev/null", &null) == 0 && out.st_dev == null.st_dev && out.st_ino == null.st_ino;
#endif
}

// The data folder, as host/install/user_data.cpp finds it once the framework runs: PURE_DATA_DIR, else
// SDL_GetPrefPath with the profile's names (src/profile/pure_profile.cpp). Empty when neither is known.
std::filesystem::path data_directory() {
    if (const char *dir = std::getenv("PURE_DATA_DIR"); dir != nullptr && *dir != '\0') return utf8_path(dir);
#if defined(PORTABLEKIT_HAS_SDL)
    if (char *pref = SDL_GetPrefPath("pure-recomp", "PureNative"); pref != nullptr) {
        std::filesystem::path result = utf8_path(pref);
        SDL_free(pref);
        return result;
    }
#else
    // The locations SDL_GetPrefPath uses, as user_data.cpp has them for a build without SDL.
#if defined(_WIN32)
    if (const wchar_t *base = _wgetenv(L"APPDATA"); base != nullptr && *base != L'\0')
        return std::filesystem::path(base) / "pure-recomp" / "PureNative";
#elif defined(__APPLE__)
    if (const char *home = std::getenv("HOME"); home != nullptr && *home != '\0')
        return utf8_path(home) / "Library" / "Application Support" / "pure-recomp" / "PureNative";
#endif
#endif
    return {};
}

std::FILE *open_file(const std::filesystem::path &path, bool truncate, std::FILE *stream) {
#if defined(_WIN32)
    const wchar_t *mode = truncate ? L"w" : L"a";
    return stream != nullptr ? _wfreopen(path.c_str(), mode, stream) : _wfopen(path.c_str(), mode);
#else
    const char *mode = truncate ? "w" : "a";
    return stream != nullptr ? std::freopen(path.c_str(), mode, stream) : std::fopen(path.c_str(), mode);
#endif
}

// Sends stdout and stderr to the log file when PURE_LOG_FILE names one or nothing would see them; returns whether it
// did. The previous run's file is renamed to <stem>-previous<ext> first. Both streams append to the one file (made
// empty here), stdout line-buffered and stderr unbuffered, so a crash loses nothing.
bool redirect_output() {
    std::filesystem::path log;
    const char *named = std::getenv("PURE_LOG_FILE");
    if (named != nullptr && *named != '\0') {
        if (std::string_view(named) == "0") return false;
        log = utf8_path(named);
    } else {
        if (!output_is_lost()) return false;
        const std::filesystem::path dir = data_directory();
        if (dir.empty()) return false;
        log = dir / "PureNative.log";
    }
    std::error_code ec;
    if (log.has_parent_path()) std::filesystem::create_directories(log.parent_path(), ec);
    std::filesystem::path previous = log;
    previous.replace_filename(log.stem().u8string() + u8"-previous" + log.extension().u8string());
    std::filesystem::rename(log, previous, ec);
    std::FILE *fresh = open_file(log, true, nullptr);
    if (fresh == nullptr) return false;
    std::fclose(fresh);
    if (open_file(log, false, stdout) != nullptr) std::setvbuf(stdout, nullptr, _IOLBF, BUFSIZ);
    if (open_file(log, false, stderr) != nullptr) std::setvbuf(stderr, nullptr, _IONBF, 0);
    return true;
}

std::string trimmed(const char *text) {
    std::string s(text);
    while (!s.empty() && (s.back() == ' ' || s.back() == '\n')) s.pop_back();
    const auto first = s.find_first_not_of(' ');
    return first == std::string::npos ? std::string() : s.substr(first);
}

std::string os_name() {
#if defined(_WIN32)
    // RtlGetVersion reports the real version; GetVersionEx answers what the manifest declares.
    using RtlGetVersionFn = LONG(WINAPI *)(OSVERSIONINFOW *);
    OSVERSIONINFOW info{};
    info.dwOSVersionInfoSize = sizeof(info);
    if (HMODULE ntdll = GetModuleHandleW(L"ntdll.dll"); ntdll != nullptr) {
        if (auto get = reinterpret_cast<RtlGetVersionFn>(GetProcAddress(ntdll, "RtlGetVersion")); get != nullptr)
            get(&info);
    }
    return "Windows " + std::to_string(info.dwMajorVersion) + "." + std::to_string(info.dwMinorVersion) + "." +
           std::to_string(info.dwBuildNumber);
#elif defined(__APPLE__)
    char version[64] = {};
    std::size_t size = sizeof(version);
    if (sysctlbyname("kern.osproductversion", version, &size, nullptr, 0) == 0) return std::string("macOS ") + version;
    return "macOS";
#else
    struct utsname name{};
    if (uname(&name) == 0) return std::string(name.sysname) + " " + name.release;
    return "unknown OS";
#endif
}

std::string cpu_name() {
    std::string name;
#if defined(_WIN32) && (defined(_M_X64) || defined(__x86_64__))
    int regs[4] = {};
    __cpuid(regs, static_cast<int>(0x80000000u));
    if (static_cast<unsigned>(regs[0]) >= 0x80000004u) {
        char brand[49] = {};
        for (int i = 0; i < 3; ++i) {
            __cpuid(regs, static_cast<int>(0x80000002u + i));
            std::memcpy(brand + 16 * i, regs, sizeof(regs));
        }
        name = trimmed(brand);
    }
#elif defined(__APPLE__)
    char brand[128] = {};
    std::size_t size = sizeof(brand);
    if (sysctlbyname("machdep.cpu.brand_string", brand, &size, nullptr, 0) == 0) name = trimmed(brand);
#endif
#if defined(PORTABLEKIT_HAS_SDL)
    const std::string threads = std::to_string(SDL_GetNumLogicalCPUCores()) + " threads";
    name = name.empty() ? threads : name + " (" + threads + ")";
#endif
    return name.empty() ? std::string("unknown CPU") : name;
}

// `[pure] host: PureNative 0.2.0, Windows 10.0.19045, Intel(R) Core(TM) i5-8600K CPU @ 3.60GHz (6 threads), 16 GB`.
void print_host_banner() {
    std::string line = std::string("[pure] host: PureNative ") + PURE_VERSION + ", " + os_name() + ", " + cpu_name();
#if defined(PORTABLEKIT_HAS_SDL)
    char memory[32];
    std::snprintf(memory, sizeof(memory), ", %.0f GB", SDL_GetSystemRAM() / 1024.0);
    line += memory;
#endif
    std::printf("%s\n", line.c_str());
    std::fflush(stdout);
}
} // namespace

#ifndef PURE_MODELS
#define PURE_MODELS 1  // CMakeLists.txt defines it for this file: 0 in a release build (D-027)
#endif

int portablekit_main(int argc, char **argv);

int main(int argc, char **argv) {
    if (argc > 1 && std::string_view(argv[1]) == "--replay") return pure::replay::run(argc, argv);
    if (redirect_output()) set_default("PURE_PERF_LOG", "1");
    print_host_banner();
#if defined(__APPLE__)
    set_default("PURE_SHELL", "metal");
    const char *shell = std::getenv("PURE_SHELL");
    const bool vulkan_shell =
        std::getenv("PURE_NO_RENDER") == nullptr && (*shell == '\0' || std::string_view(shell) == "vulkan");
    const char *platform = vulkan_shell ? "vulkan" : "metal";
#else
    const char *platform = "vulkan";
#endif
#if PURE_MODELS
    set_default("PURE_GE_MODELS_INNER", platform);
    set_default("PURE_GE_BACKEND", "models");
#else
    set_default("PURE_GE_BACKEND", platform);
#endif
    return portablekit_main(argc, argv);
}
