package host

import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"

Clock_Mode :: enum {
    Wall,
    Fixed,
}

Clock :: struct {
    mode:       Clock_Mode,
    fixed_unix: i64,
}

wall_clock :: proc() -> Clock {
    return Clock{mode = .Wall}
}

fixed_clock :: proc(unix: i64) -> Clock {
    return Clock{mode = .Fixed, fixed_unix = unix}
}

read_clock :: proc(c: Clock) -> i64 {
    switch c.mode {
    case .Wall:
        return i64(time.time_to_unix(time.now()))
    case .Fixed:
        return c.fixed_unix
    }
    return 0
}

// Reads TELEMETRY_CLOCK env var if set; otherwise returns the system wall clock.
env_or_wall_clock :: proc() -> (Clock, bool) {
    raw, found := os.lookup_env("TELEMETRY_CLOCK", context.temp_allocator)
    if !found || len(strings.trim_space(raw)) == 0 {
        return wall_clock(), true
    }
    v, ok := strconv.parse_i64_of_base(strings.trim_space(raw), 10)
    if !ok || v < 0 {
        return wall_clock(), false
    }
    return fixed_clock(v), true
}
