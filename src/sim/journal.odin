package sim

import "core:fmt"
import "core:slice"
import "core:strings"

Journal_Entry :: struct {
    id:           string,
    orbit:        int,
    sensor:       Instrument,
    sent_offset:  int,
    acquired_at:  i64,
    received_at:  i64,
    size_mib:     int,
    charge_after: int,
    finding_code: string,
}

Morning_Report :: struct {
    headline:    string,
    finding:     string,
    next_action: string,
    has_camera:  bool,
    has_radio:   bool,
    total_count: int,
}

observation_id :: proc(epoch: i64, orbit: int, sensor: Instrument, allocator := context.allocator) -> string {
    return fmt.aprintf("obs-%d-o%03d-%s", epoch, orbit, instrument_name(sensor), allocator = allocator)
}

default_finding_code :: proc(sensor: Instrument) -> string {
    switch sensor {
    case .Camera: return "frame-43"
    case .Radio:  return "pulse-17s"
    case .Burst:  return "none"
    }
    return "none"
}

journal_contains :: proc(entries: []Journal_Entry, id: string) -> bool {
    for e in entries {
        if e.id == id { return true }
    }
    return false
}

// Idempotently records every completed observation up to `now` in chronological order.
// Never records in-progress or undelivered passes, and refuses a backward clock step.
sync_journal :: proc(rec: ^Flight_Record, now: i64, allocator := context.allocator) -> (added: int, err: Save_Error) {
    if now < rec.epoch {
        return 0, .Clock_Before_Launch
    }
    if rec.last_clock > 0 && now < rec.last_clock {
        return 0, .Clock_Moved_Backward
    }

    age := int(now - rec.epoch)
    current_orbit, elapsed := orbit_at_age(age)

    for k in 1..=current_orbit {
        ord := scheduled_order(rec.first, k, rec.overrides[:])
        start_sec := orbit_start(k)
        pass_elapsed := k < current_orbit ? orbit_start(k + 1) - start_sec : elapsed
        p := observe(ord.sensor, ord.sent, pass_elapsed)
        if p.phase != .Delivered {
            continue
        }
        tmp_id := observation_id(rec.epoch, k, ord.sensor, context.temp_allocator)
        if journal_contains(rec.journal[:], tmp_id) {
            continue
        }
        owned_id := strings.clone(tmp_id, allocator)
        entry := Journal_Entry{
            id           = owned_id,
            orbit        = k,
            sensor       = ord.sensor,
            sent_offset  = ord.sent,
            acquired_at  = rec.epoch + i64(start_sec + CAPTURE_TIME),
            received_at  = rec.epoch + i64(start_sec + p.complete),
            size_mib     = p.size,
            charge_after = p.charge,
            finding_code = default_finding_code(ord.sensor),
        }
        append(&rec.journal, entry)
        added += 1
    }

    slice.sort_by(rec.journal[:], proc(a, b: Journal_Entry) -> bool {
        if a.orbit != b.orbit { return a.orbit < b.orbit }
        return a.received_at < b.received_at
    })
    rec.last_clock = now
    return added, .None
}

// Summarizes delivered journal entries with one finding and one useful next action.
build_morning_report :: proc(rec: Flight_Record) -> Morning_Report {
    r := Morning_Report{total_count = len(rec.journal)}
    for e in rec.journal {
        if e.sensor == .Camera { r.has_camera = true }
        if e.sensor == .Radio  { r.has_radio  = true }
    }
    switch {
    case r.total_count == 0:
        r.headline = "Awaiting first confirmed delivery"
        r.finding = "No packets have completed downlink yet. Last confirmed state remains pre-capture."
        r.next_action = "Preview an order before T+87 s or wait until T+05:44 for first delivery."
    case r.has_camera && !r.has_radio:
        r.headline = "Frame 43 recovered from Vesper blackout"
        r.finding = "A sharp bright return appears above the North Notch ridge during occultation."
        r.next_action = "Schedule a Radio pass on the next orbit to check whether the site transmits."
    case !r.has_camera && r.has_radio:
        r.headline = "Channel 7 repeating pulse logged"
        r.finding = "A steady pulse repeats every 17 seconds while Wren-01 passes behind Vesper."
        r.next_action = "Schedule a Camera pass on the next orbit to image the ridge at acquisition."
    case r.has_camera && r.has_radio && !rec.atlas_north_notch:
        r.headline = "Complementary camera and radio passes delivered"
        r.finding = "Frame 43 glint and the 17-second Channel 7 pulse both originate over North Notch."
        r.next_action = "Align the photograph with the pulse trace and mark North Notch on the atlas."
    case:
        r.headline = "North Notch pinned on Vesper atlas"
        r.finding = "Visual glint and 17-second beacon are aligned and verified in the station log."
        r.next_action = "Plan a Low Sun lighting pass or maneuver to inspect the ridge structure."
    }
    return r
}
