package sim

import "core:math"

Instrument :: enum { Camera, Radio, Burst }
Phase :: enum { Waiting, Transit, Armed, Blackout, Contact, Receiving, Delivered, Missed, Reserve }
Order_Result :: enum { Viable, Missed, Reserve }

INITIAL_CHARGE :: 68
RESERVE_CHARGE :: 20
UPLINK_DELAY   :: 2
ACK_DELAY      :: 4
BLACKOUT_START :: 90
CAPTURE_TIME   :: 180
BLACKOUT_END   :: 330
HEADER_TIME    :: 332
LATEST_SEND    :: BLACKOUT_START - UPLINK_DELAY - 1
MAX_SEND       :: 100

Pass :: struct {
    phase: Phase,
    charge, complete, received, size: int,
}

Forecast :: struct {
    sensor:           Instrument,
    sent:             int,
    result:           Order_Result,
    arrival:          int,
    ack:              int,
    ack_pending:      bool,
    cost:             int,
    projected_charge: int,
    would_leave:      int,
    reserve_deficit:  int,
    latest_send:      int,
    capture:          int,
    header:           int,
    complete:         int,
    size:             int,
}

Orbit_Override :: struct {
    orbit:  int,
    sensor: Instrument,
    sent:   int,
}

Orbit_Order :: struct {
    orbit:      int,
    sensor:     Instrument,
    sent:       int,
    overridden: bool,
}

Flight :: struct {
    orbit, elapsed, reports: int,
    sensor: Instrument,
}

Flight_Summary :: struct {
    orbit:                  int,
    elapsed:                int,
    next_pass_in:           int,
    current:                Orbit_Order,
    current_pass:           Pass,
    next_orbit:             Orbit_Order,
    following_orbit:        Orbit_Order,
    reports:                int,
    delivered_camera:       int,
    delivered_radio:        int,
    prior_delivered_camera: int,
    prior_delivered_radio:  int,
}

instrument_name :: proc(sensor: Instrument) -> string {
    switch sensor {
    case .Camera: return "camera"
    case .Radio:  return "radio"
    case .Burst:  return "burst"
    }
    return "unknown"
}

parse_instrument :: proc(name: string) -> (Instrument, bool) {
    switch name {
    case "camera": return .Camera, true
    case "radio":  return .Radio, true
    case "burst":  return .Burst, true
    }
    return .Camera, false
}

alternate_instrument :: proc(sensor: Instrument) -> Instrument {
    return sensor == .Camera ? .Radio : .Camera
}

instrument_cost :: proc(sensor: Instrument) -> int {
    switch sensor {
    case .Camera: return 32
    case .Radio:  return 12
    case .Burst:  return 54
    }
    return 0
}

instrument_size :: proc(sensor: Instrument) -> int {
    switch sensor {
    case .Radio:  return 4
    case .Camera: return 12
    case .Burst:  return 12
    }
    return 0
}

order_result :: proc(sensor: Instrument, sent: int) -> Order_Result {
    if INITIAL_CHARGE - instrument_cost(sensor) < RESERVE_CHARGE {
        return .Reserve
    }
    if sent + UPLINK_DELAY >= BLACKOUT_START {
        return .Missed
    }
    return .Viable
}

period :: proc() -> f64 {
    r :: 1840.0
    return 2 * math.PI * math.sqrt(r*r*r / 4900.0)
}

position :: proc(seconds: f64) -> (x, y: f64) {
    theta := 2 * math.PI * seconds / period()
    return 1840 * math.cos(theta), 1840 * math.sin(theta)
}

// Derive every orbit boundary directly from the launch epoch to prevent drift.
orbit_start :: proc(orbit: int) -> int {
    if orbit <= 1 { return 0 }
    return int(math.ceil(f64(orbit - 1) * period()))
}

orbit_at_age :: proc(age: int) -> (orbit: int, elapsed: int) {
    if age <= 0 { return 1, 0 }
    n := int(f64(age) / period())
    for n > 0 && age < orbit_start(n + 1) {
        n -= 1
    }
    for age >= orbit_start(n + 2) {
        n += 1
    }
    return n + 1, age - orbit_start(n + 1)
}

scheduled_order :: proc(first: Instrument, orbit: int, overrides: []Orbit_Override) -> Orbit_Order {
    base := (orbit - 1) % 2 == 0 ? first : alternate_instrument(first)
    for ov in overrides {
        if ov.orbit == orbit {
            return Orbit_Order{orbit = orbit, sensor = ov.sensor, sent = ov.sent, overridden = true}
        }
    }
    return Orbit_Order{orbit = orbit, sensor = base, sent = 0, overridden = false}
}

// Predict timing, energy and rejection for one order without disclosing outcomes.
forecast :: proc(sensor: Instrument, sent: int) -> Forecast {
    cost := instrument_cost(sensor)
    would_leave := INITIAL_CHARGE - cost
    result := order_result(sensor, sent)
    f := Forecast{
        sensor           = sensor,
        sent             = sent,
        result           = result,
        cost             = cost,
        projected_charge = INITIAL_CHARGE,
        would_leave      = would_leave,
        reserve_deficit  = max(0, RESERVE_CHARGE - would_leave),
        latest_send      = LATEST_SEND,
    }
    switch result {
    case .Reserve:
        return f
    case .Missed:
        f.arrival = sent + UPLINK_DELAY
        return f
    case .Viable:
        size := instrument_size(sensor)
        f.arrival = sent + UPLINK_DELAY
        f.ack_pending = sent + ACK_DELAY >= BLACKOUT_START
        if !f.ack_pending {
            f.ack = sent + ACK_DELAY
        }
        f.projected_charge = would_leave
        f.capture = CAPTURE_TIME
        f.header = HEADER_TIME
        f.size = size
        f.complete = HEADER_TIME + size
        return f
    }
    return f
}

// Only report what could have reached the station by this second.
observe :: proc(sensor: Instrument, sent, now: int) -> Pass {
    size := instrument_size(sensor)
    p := Pass{charge = INITIAL_CHARGE, size = size, complete = HEADER_TIME + size}
    if now < sent {
        p.phase = .Waiting
        return p
    }
    switch order_result(sensor, sent) {
    case .Reserve:
        p.phase = .Reserve
        return p
    case .Missed:
        p.phase = .Missed
        return p
    case .Viable:
    }
    switch {
    case now < BLACKOUT_START:
        p.phase = now < sent + ACK_DELAY ? .Transit : .Armed
    case now < BLACKOUT_END:
        p.phase = .Blackout
    case now < HEADER_TIME:
        p.phase = .Contact
    case:
        p.charge -= instrument_cost(sensor)
        p.received = min(now - HEADER_TIME, size)
        p.phase = p.received == size ? .Delivered : .Receiving
    }
    return p
}

// Reconstruct delivered reports and current pass without assuming every orbit succeeded.
evaluate_flight :: proc(first: Instrument, overrides: []Orbit_Override, age: int) -> Flight_Summary {
    orbit, elapsed := orbit_at_age(age)
    summary := Flight_Summary{
        orbit           = orbit,
        elapsed         = elapsed,
        next_pass_in    = orbit_start(orbit + 1) - age,
        current         = scheduled_order(first, orbit, overrides),
        next_orbit      = scheduled_order(first, orbit + 1, overrides),
        following_orbit = scheduled_order(first, orbit + 2, overrides),
    }
    for k in 1..=orbit {
        ord := scheduled_order(first, k, overrides)
        pass_elapsed := k < orbit ? orbit_start(k + 1) - orbit_start(k) : elapsed
        p := observe(ord.sensor, ord.sent, pass_elapsed)
        if k == orbit {
            summary.current_pass = p
        }
        if p.phase == .Delivered {
            summary.reports += 1
            if ord.sensor == .Camera {
                summary.delivered_camera += 1
                if k < orbit { summary.prior_delivered_camera += 1 }
            }
            if ord.sensor == .Radio {
                summary.delivered_radio += 1
                if k < orbit { summary.prior_delivered_radio += 1 }
            }
        }
    }
    return summary
}

// Each pass starts with a recharged instrument budget. Derive the current
// pass from launch time so a closed console never has to replay every second.
flight :: proc(first: Instrument, age: int) -> Flight {
    s := evaluate_flight(first, nil, age)
    return Flight{
        orbit   = s.orbit,
        elapsed = s.elapsed,
        reports = s.reports,
        sensor  = s.current.sensor,
    }
}
