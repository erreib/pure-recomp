// The race rate fallback (rate_fallback.hpp says what and why; docs/timing.md "The race rate fallback (task 507)").
#include "rate_fallback.hpp"

#include "../helpers.hpp"
#include "kernel/kernel.hpp"
#include "perf/frame_stats.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <iomanip>
#include <iostream>
#include <optional>
#include <sstream>
#include <string>

namespace portablekit::rate_fallback {
namespace {

// The decision's signal is the measured second's speed (emulated time over real time): the pacer holds a host that
// keeps up at 100%, and turns every frame a slow host misses into lost game time, so the speed reads the loss
// directly whatever its cause (the CPU, the GPU, a refresh missed under FIFO). The pacer's dropped debt says the same
// thing a tenth of a second at a time, but the kernel keeps it to itself (vendor/ is not changed here).
constexpr double kDownSpeed = 0.95;  // a second under this is a second the host missed the race's rate
constexpr int kDownSeconds = 2;      // in a row, to step down
// From the display's rate the bar is lower and longer: a host a little short of 100 or 120 Hz (the rig's RTX 3080
// at 100 Hz runs the race at 93%) keeps the rate the player chose, while one at 65 to 80% (issue 1's Allys at 120)
// steps to 59.94. The sound on such a host is the open question of docs/timing.md.
constexpr double kDisplayDownSpeed = 0.85;
constexpr int kDisplayDownSeconds = 3;
// A second whose longest frame took this long holds a stall (a pipeline compile at the first race, a host hiccup),
// not a rate the host cannot hold: it is not counted either way. The first race's first two seconds on the rig's
// RTX 3080 read 93% with a 113 ms frame and 67% with the render thread warming up, and stepped a host that holds
// 100 Hz to 59.94 for the whole race (2026-11-10).
constexpr double kStallMs = 100.0;
// The step back up asks for more: the host's busy time a frame within this share of the next rate up's frame, for
// this many measured seconds in a row, at full speed. The difference is the hysteresis.
constexpr double kUpRoom = 0.75;
constexpr int kUpSeconds = 5;
// The step up reads the frame's cost: its time less the pacer's sleep, so the GPU's fence and present waits count
// (on the rig's UHD 630 at 2x fullscreen under FIFO on a 100 Hz display, 2026-11-10, busy read 9 to 12 ms while a
// frame at 59.94 Hz took 20 ms, 48 fps: the step up by busy flapped every 9 s with three seconds of sound stutter
// each). A present that waits for a vblank the higher rate would not wait for can read as cost too, so a host held
// down with no room probes the rate up after kProbeSeconds at it, and doubles the wait after a probe that fails
// (the step down again within kProbeFailSeconds), up to kProbeMaxSeconds. The probe is made only when the mean cost
// of the held seconds less half a display vblank (a present's expected wait for one) would fit the rate up: on the
// UHD 630 above the cost read 19 to 25 ms against a 100 Hz vblank of 10, so about 16.6 ms would still miss 59.94 Hz,
// and the probe (three seconds of stutter a time) is not made; a 60 Hz display at 5 ms of work reads 5 and probes.
// The step back to the display's rate reads the busy time against the whole display frame instead: at that rate
// every present lands on its own vblank, so the wait at 59.94 Hz under FIFO is free time there. Every step up is a
// probe in the same sense: one that fails doubles the wait before the next, from kFirstRetrySeconds.
constexpr int kProbeSeconds = 60, kProbeMaxSeconds = 300, kProbeFailSeconds = 10, kFirstRetrySeconds = 15;
// The measured seconds skipped after the race backend appears (the load's end and the countdown's start) and after
// a step (a second that straddles it measures neither rate).
constexpr std::uint64_t kSkipAtRace = 2u, kSkipAtStep = 1u;
constexpr std::uint64_t kHalfPeriodUs = 2u * kVBlankPeriodUs;  // 29.97 Hz: two of the PSP's vblanks

enum class Level { Full, Psp, Half };

struct State {
    bool race = false;
    Level level = Level::Full;
    std::uint64_t seen = 0u;        // the last summary read (Summary::second)
    std::uint64_t skip_until = 0u;  // summaries up to this one are not counted
    int low = 0, room = 0;          // consecutive seconds under kDownSpeed, and with room for the rate up
    double low_speed = 0.0, room_busy = 0.0;
    int held = 0;                   // seconds at a lowered rate with no room, towards a probe
    double held_cost = 0.0;         // their cost, summed
    int probe_after = kProbeSeconds, probe_age = -1;  // the next probe's wait; seconds since a step up (-1: none)
    int since_down = 0, min_hold = 0;  // counted seconds since the step down; the least before another step up
    int retry = kFirstRetrySeconds;    // the wait after a step up that failed, doubled each time
};

[[nodiscard]] bool enabled() {
    static const bool on = [] {
        const bool v = pure::env_on("RATE_FALLBACK", true);
        if (!v) std::cout << "[pure] race rate fallback: off (PURE_RATE_FALLBACK=0)\n";
        return v;
    }();
    return on;
}

// PURE_RATE_FALLBACK=period: the step to 29.97 Hz by the vblank period (33366 us) instead of the lock byte, kept for
// the comparison of stage 2 only (its sound: docs/timing.md "The race rate fallback (task 507)").
[[nodiscard]] bool by_period() {
    static const bool on = [] {
        const char *v = env("RATE_FALLBACK");
        const bool p = v != nullptr && std::string(v) == "period";
        if (p) std::cout << "[pure] race rate fallback: 29.97 Hz by the vblank period (PURE_RATE_FALLBACK=period)\n";
        return p;
    }();
    return on;
}

[[nodiscard]] bool tracing() {
    static const bool on = pure::env_on("TRACE_RATE");
    return on;
}

// The period of a level: Full is E8's (the display's or the PSP's), Psp the PSP's, Half two of the PSP's.
[[nodiscard]] std::uint64_t period_of(Level level, std::uint64_t full) {
    switch (level) {
    case Level::Full: return full;
    case Level::Psp: return kVBlankPeriodUs;
    case Level::Half: return kHalfPeriodUs;
    }
    return full;
}

// The next level down, or the same when there is none: Psp only below a display's rate faster than the PSP's, and
// nothing that makes the game's frame longer than two of the PSP's vblanks (the floor of 29.97 Hz).
[[nodiscard]] Level down(Level level, std::uint64_t full, bool two_vblanks) {
    const std::uint64_t floor = two_vblanks ? kVBlankPeriodUs : kHalfPeriodUs;
    Level next = level;
    if (level == Level::Full) next = full < kVBlankPeriodUs ? Level::Psp : Level::Half;
    else if (level == Level::Psp) next = Level::Half;
    const std::uint64_t period = period_of(next, full);
    return period <= floor && period > period_of(level, full) ? next : level;
}

[[nodiscard]] Level up(Level level, std::uint64_t full) {
    if (level == Level::Half) return full < kVBlankPeriodUs ? Level::Psp : Level::Full;
    return Level::Full;
}

[[nodiscard]] std::string hz(std::uint64_t period) {
    std::ostringstream s;
    s << std::fixed << std::setprecision(2) << 1e6 / static_cast<double>(period) << " Hz";
    return s.str();
}

void step(State &s, Level to, std::uint64_t full, const std::string &why) {
    std::cout << "[pure] race rate: " << hz(period_of(s.level, full)) << " -> " << hz(period_of(to, full)) << " ("
              << why << ") t=" << kernel().now_us() << "\n";
    s.level = to;
    s.low = s.room = s.held = s.since_down = 0;
    s.low_speed = s.room_busy = s.held_cost = 0.0;
    s.skip_until = s.seen + kSkipAtStep;
}

// A new measured second in a race: counts it towards a step down or up.
void measure(State &s, const perf::Summary &m, bool two_vblanks, std::uint64_t full, std::uint64_t display_period) {
    const double cpu = m.guest_ms + m.render_ms;
    const double busy = m.gpu_valid ? std::max(cpu, m.gpu_avg_ms) : cpu;
    const double cost = std::max(busy, m.frame_avg_ms - m.pacing_ms);
    if (tracing()) {
        static const auto start = std::chrono::steady_clock::now();
        const double real_ms =
            std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
        std::cout << "[pure] race rate second " << m.second << ": speed " << std::fixed << std::setprecision(3)
                  << m.speed << " game " << std::setprecision(2) << m.game_fps << " busy " << busy << " ms (guest "
                  << m.guest_ms << " render " << m.render_ms << " gpu " << (m.gpu_valid ? m.gpu_avg_ms : -1.0)
                  << ") cost " << cost << " ms wait " << m.wait_ms << " pacing " << m.pacing_ms << ", "
                  << hz(kernel().vblank_period_us()) << (m.second <= s.skip_until ? ", skipped" : "")
                  << (m.frame_max_ms > kStallMs ? ", stall" : "")
                  << " real_ms=" << std::llround(real_ms) << " t=" << kernel().now_us() << std::defaultfloat
                  << std::setprecision(6) << "\n";
    }
    if (m.second <= s.skip_until) return;
    if (m.frame_max_ms > kStallMs) return;  // a stall, not a rate
    if (s.probe_age >= 0) ++s.probe_age;
    if (s.level != Level::Full) ++s.since_down;
    const bool at_display = s.level == Level::Full && full < kVBlankPeriodUs;
    const double down_speed = at_display ? kDisplayDownSpeed : kDownSpeed;
    const int down_seconds = at_display ? kDisplayDownSeconds : kDownSeconds;
    if (m.speed < down_speed) {
        s.room = 0;
        s.room_busy = 0.0;
        s.low_speed += m.speed;
        if (++s.low >= down_seconds) {
            const Level to = down(s.level, full, two_vblanks);
            if (to != s.level) {
                std::ostringstream why;
                why << "speed " << std::lround(100.0 * s.low_speed / s.low) << "% over " << s.low << " s";
                if (s.probe_age >= 0 && s.probe_age <= kProbeFailSeconds) {  // the step up failed: wait longer
                    s.min_hold = s.retry;
                    s.retry = std::min(2 * s.retry, kProbeMaxSeconds);
                    s.probe_after = std::min(2 * s.probe_after, kProbeMaxSeconds);
                    why << ", the step up failed: the next in " << s.min_hold << " s at least";
                }
                s.probe_age = -1;
                step(s, to, full, why.str());
            }
        }
        return;
    }
    s.low = 0;
    s.low_speed = 0.0;
    if (s.level == Level::Full) {
        if (s.probe_age > kProbeFailSeconds) {  // the step up held: the next waits the usual time
            s.probe_after = kProbeSeconds;
            s.retry = kFirstRetrySeconds;
            s.min_hold = 0;
            s.probe_age = -1;
        }
        return;
    }
    const Level to = up(s.level, full);
    const bool to_display = to == Level::Full && full < kVBlankPeriodUs;
    const double budget_ms = static_cast<double>(period_of(to, full)) * (two_vblanks ? 2.0 : 1.0) / 1000.0;
    const double room_ms = to_display ? budget_ms : kUpRoom * budget_ms;
    const double load = to_display ? busy : cost;
    if (load > room_ms) {
        s.room = 0;
        s.room_busy = 0.0;
        s.held_cost += cost;
        const double mean = s.held_cost / ++s.held;
        const bool worth = mean - static_cast<double>(display_period) / 2000.0 <= room_ms;
        if (s.held >= s.probe_after && s.since_down >= s.min_hold && worth) {
            std::ostringstream why;
            why << "a probe after " << s.held << " s at a mean cost of " << std::fixed << std::setprecision(1) << mean
                << " ms a frame";
            step(s, to, full, why.str());
            s.probe_age = 0;
        }
        return;
    }
    s.held = 0;
    s.held_cost = 0.0;
    s.room_busy += load;
    if (++s.room >= kUpSeconds && s.since_down >= s.min_hold) {
        std::ostringstream why;
        why << (to_display ? "busy " : "cost ") << std::fixed << std::setprecision(1) << s.room_busy / s.room
            << " ms a frame over " << s.room << " s";
        step(s, to, full, why.str());
        s.probe_age = 0;
    }
}

} // namespace

void frame(psprecomp::GuestMemory &mem, bool race, std::uint32_t lock, std::uint32_t countdown,
           std::uint64_t full_period, std::uint64_t display_period) {
    static State s;
    // The lock byte while the step to 29.97 Hz holds it (stage 2): the value it had before, put back at the step up
    // or the race's end. E4 stores 1 before this call every frame (60 fps), so a held 0 read back here is ours.
    static std::optional<std::uint8_t> held;
    const auto release = [&] {
        if (held && lock != 0u) {
            mem.store8(lock, *held);
            // A locked frame (step 5 of the end-of-frame routine, docs/timing.md) decrements the flash countdown
            // +0x117c even from 0, so the held frames ran it negative, and a countdown that is not 0 locks the frame
            // as the byte does: without this the race stayed at 30 fps after the step up (2026-11-10, the off lane of
            // tools/rate_fallback_check.sh). A flash's own count, positive, is left to finish.
            if (countdown != 0u && static_cast<std::int32_t>(mem.load32(countdown)) < 0) mem.store32(countdown, 0u);
        }
        held.reset();
    };
    if (!race || !enabled()) {
        if (s.race) {  // the race ended: E8's period again (display_rate sets it only when its own state changes)
            s = State{};
            release();
            kernel().set_vblank_period_us(full_period);
        }
        return;
    }
    const bool two_vblanks = !held && lock != 0u && mem.load8(lock) == 0u;
    const perf::Summary &m = perf::last_second();
    if (!s.race) {
        s.race = true;
        s.seen = m.second;
        s.skip_until = m.second + kSkipAtRace;
    }
    // Only a second held to real time throughout measures the host: unpaced (a headless run before PURE_PACED_FROM,
    // the Game speed setting's Unthrottled) the clock jumps to the next event, and a load running fast
    // (kernel/fast_loading.hpp) runs ahead of it; real_time_of() is empty in both. Such a second, and the one that
    // straddles its end, is not counted.
    if (!kernel().real_time_of(kernel().now_us())) {
        s.skip_until = std::max(s.skip_until, s.seen + 1u);
        s.low = s.room = 0;
        s.low_speed = s.room_busy = 0.0;
    }
    // A race at 30 fps by the game's own lock is not halved again: a level under the floor goes back up to it.
    if (s.level == Level::Half && two_vblanks) step(s, Level::Psp, full_period, "the game's own 30 fps");
    if (m.valid && m.second != s.seen) {
        s.seen = m.second;
        measure(s, m, two_vblanks, full_period, display_period);
    }
    // 29.97 Hz by the lock byte (the default): the PSP's vblank, two of them a frame, as the game's own 30-fps modes
    // run; by the period (PURE_RATE_FALLBACK=period, for the comparison): one vblank of twice the PSP's period.
    const bool by_lock = s.level == Level::Half && !by_period() && lock != 0u;
    if (by_lock) {
        if (!held) held = mem.load8(lock);
        mem.store8(lock, 0u);
    } else if (held) {
        release();
    }
    const std::uint64_t period = by_lock ? kVBlankPeriodUs : period_of(s.level, full_period);
    if (kernel().vblank_period_us() != period) kernel().set_vblank_period_us(period);
}

} // namespace portablekit::rate_fallback
