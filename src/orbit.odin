package telemetry

import "core:math"

Instrument :: enum { Camera, Radio, Burst }
Phase :: enum { Waiting, Transit, Armed, Blackout, Contact, Receiving, Delivered, Missed, Reserve }

Pass :: struct {
    phase: Phase,
    charge, complete, received, size: int,
}

period :: proc() -> f64 {
    r :: 1840.0
    return 2 * math.PI * math.sqrt(r*r*r / 4900.0)
}

position :: proc(seconds: f64) -> (x, y: f64) {
    theta := 2 * math.PI * seconds / period()
    return 1840 * math.cos(theta), 1840 * math.sin(theta)
}

// Only report what could have reached the station by this second.
observe :: proc(sensor: Instrument, sent, now: int) -> Pass {
    size := sensor == .Radio ? 4 : 12
    p := Pass{charge = 68, size = size, complete = 332 + size}
    switch {
    case now < sent: p.phase = .Waiting
    case sensor == .Burst: p.phase = .Reserve
    case sent + 2 >= 90: p.phase = .Missed
    case now < 90:
        p.phase = now < sent + 4 ? .Transit : .Armed
    case now < 330: p.phase = .Blackout
    case now < 332: p.phase = .Contact
    case:
        p.charge -= sensor == .Radio ? 12 : 32
        p.received = min(now - 332, size)
        p.phase = p.received == size ? .Delivered : .Receiving
    }
    return p
}

Flight :: struct {
    orbit, elapsed, reports: int,
    sensor: Instrument,
}

// Each pass starts with a recharged instrument budget. Derive the current
// pass from launch time so a closed console never has to replay every second.
flight :: proc(first: Instrument, age: int) -> Flight {
    n := int(f64(age) / period())
    offset := age - int(math.ceil(f64(n) * period()))
    sensor := first
    if n % 2 == 1 {
        sensor = first == .Camera ? .Radio : .Camera
    }
    return {n+1, offset, n + int(observe(sensor, 0, offset).phase == .Delivered), sensor}
}
