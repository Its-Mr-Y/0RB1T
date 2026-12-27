package sim

import "core:fmt"
import "core:math"

Desk_Mode :: enum {
    Rehearsal,
    Live,
}

Desk_Telemetry_Snapshot :: struct {
    orbit:            int,
    sensor:           Instrument,
    sent:             int,
    pass_second:      int,
    pass:             Pass,
    confirmed_second: int,
    predicted_second: int,
    confirmed_x:      f64,
    confirmed_y:      f64,
    predicted_x:      f64,
    predicted_y:      f64,
    is_uncertain:     bool,
    uncertainty_note: string,
    camera_strips:    int,
    radio_segments:   int,
}

Desk_State :: struct {
    mode:                   Desk_Mode,
    selected_sensor:        Instrument,
    send_second:            int,
    rehearsal_active:       bool,
    rehearsal_sensor:       Instrument,
    rehearsal_sent:         int,
    rehearsal_time:         f64,
    rehearsal_speed:        f64,
    rehearsal_camera_done:  bool,
    rehearsal_radio_done:   bool,
    pulse_align_offset:     int,
    north_notch_marked:     bool,
    status_note:            string,
    has_live_flight:        bool,
    live_record:            Flight_Record,
    live_save_path:         string,
}

desk_init :: proc(save_path := SAVE_FILE) -> Desk_State {
    st := Desk_State{
        mode               = .Rehearsal,
        selected_sensor    = .Camera,
        send_second        = 60,
        rehearsal_speed    = 1.0,
        pulse_align_offset = -6,
        status_note        = "Preview an order, then Transmit in Rehearsal or switch to Live Flight.",
        live_save_path     = save_path,
    }
    if rec, err := load_flight_record(save_path); err == .None {
        st.has_live_flight = true
        st.live_record = rec
        st.north_notch_marked = rec.atlas_north_notch
    }
    return st
}

desk_destroy :: proc(st: ^Desk_State) {
    if st.has_live_flight {
        destroy_flight_record(&st.live_record)
        st.has_live_flight = false
    }
}

desk_set_send_second :: proc(st: ^Desk_State, sec: int) {
    st.send_second = clamp(sec, 0, MAX_SEND)
}

// Fast-forward is strictly isolated to rehearsals. Live mode always runs 1:1 with mission clock.
desk_set_speed :: proc(st: ^Desk_State, speed: f64) -> bool {
    if st.mode == .Live {
        st.status_note = "Fast-forward is disabled in Live Flight mode (1:1 mission clock only)."
        return false
    }
    st.rehearsal_speed = clamp(speed, 0.0, 20.0)
    return true
}

desk_step :: proc(st: ^Desk_State, dt_seconds: f64) {
    if st.mode != .Rehearsal || !st.rehearsal_active || st.rehearsal_speed <= 0 {
        return
    }
    st.rehearsal_time = min(360.0, st.rehearsal_time + dt_seconds * st.rehearsal_speed)
    p := observe(st.rehearsal_sensor, st.rehearsal_sent, int(st.rehearsal_time))
    if p.phase == .Delivered {
        if st.rehearsal_sensor == .Camera { st.rehearsal_camera_done = true }
        if st.rehearsal_sensor == .Radio  { st.rehearsal_radio_done  = true }
    }
    if st.rehearsal_time >= 360.0 {
        st.rehearsal_speed = 0.0
    }
}

desk_recover_order :: proc(st: ^Desk_State) -> string {
    fc := forecast(st.selected_sensor, st.send_second)
    switch fc.result {
    case .Reserve:
        st.selected_sensor = st.rehearsal_camera_done && !st.rehearsal_radio_done ? .Radio : .Camera
        st.status_note = "Recovered: switched off Burst to protect the 20 Wh reserve."
    case .Missed:
        st.send_second = LATEST_SEND
        st.status_note = "Recovered: pulled send time back to 87 s (latest uplink before 90 s blackout)."
    case .Viable:
        st.status_note = "Selected order is already viable. Ready to transmit."
    }
    return st.status_note
}

desk_transmit :: proc(st: ^Desk_State, now_unix: i64) -> bool {
    fc := forecast(st.selected_sensor, st.send_second)
    if st.mode == .Rehearsal {
        st.rehearsal_active = true
        st.rehearsal_sensor = st.selected_sensor
        st.rehearsal_sent   = st.send_second
        st.rehearsal_time   = f64(st.send_second)
        if fc.result == .Viable {
            if st.rehearsal_speed <= 0 { st.rehearsal_speed = 5.0 }
            st.status_note = "Rehearsal order transmitted. Watch contact, blackout uncertainty, and strip arrival."
            return true
        }
        st.rehearsal_speed = 0.0
        if fc.result == .Missed {
            st.status_note = "Rehearsal missed contact at 90 s. Press Recover [R] to snap to 87 s."
        } else {
            st.status_note = "Rehearsal refused (below 20 Wh reserve). Press Recover [R] to choose Camera or Radio."
        }
        return false
    }

    // Live mode: launch if no save exists, else schedule next-orbit override.
    if !st.has_live_flight {
        if st.selected_sensor == .Burst {
            st.status_note = "Cannot launch with Burst (exceeds energy reserve). Choose Camera or Radio."
            return false
        }
        if err := create_launch_record_v1(st.live_save_path, now_unix, st.selected_sensor); err != .None {
            st.status_note = "Could not create wren.flight in current directory."
            return false
        }
        if rec, lerr := load_flight_record(st.live_save_path); lerr == .None {
            st.live_record = rec
            st.has_live_flight = true
            st.status_note = "Live Wren-01 launched. Schedule next orbit or return after 6 minutes."
            return true
        }
        return false
    }

    if now_unix < st.live_record.epoch {
        st.status_note = "Mission clock is before launch epoch."
        return false
    }
    cur_orb, _ := orbit_at_age(int(now_unix - st.live_record.epoch))
    _, plan_err := plan_orbit_override(&st.live_record, now_unix, cur_orb + 1, st.selected_sensor, st.send_second)
    if plan_err != .None {
        st.status_note = "Live plan rejected; existing wren.flight schedule unchanged. Use Recover [R]."
        return false
    }
    if serr := save_flight_record_atomic(st.live_save_path, &st.live_record); serr != .None {
        st.status_note = "Failed to save wren.flight atomically."
        return false
    }
    st.status_note = "Saved next-orbit override to wren.flight. Following orbit returns to auto schedule."
    return true
}

desk_shift_alignment :: proc(st: ^Desk_State, delta: int) {
    st.pulse_align_offset = clamp(st.pulse_align_offset + delta, -12, 12)
}

desk_snapshot :: proc(st: ^Desk_State, now_unix: i64) -> Desk_Telemetry_Snapshot {
    snap: Desk_Telemetry_Snapshot
    if st.mode == .Rehearsal {
        snap.orbit = 1
        snap.sensor = st.rehearsal_active ? st.rehearsal_sensor : st.selected_sensor
        snap.sent   = st.rehearsal_active ? st.rehearsal_sent   : st.send_second
        snap.pass_second = st.rehearsal_active ? int(st.rehearsal_time) : 0
        if st.rehearsal_active {
            snap.pass = observe(snap.sensor, snap.sent, snap.pass_second)
        } else {
            snap.pass = Pass{phase = .Waiting, charge = INITIAL_CHARGE, complete = HEADER_TIME + instrument_size(snap.sensor), size = instrument_size(snap.sensor)}
        }

        if st.rehearsal_camera_done {
            snap.camera_strips = 12
        } else if st.rehearsal_active && snap.sensor == .Camera {
            snap.camera_strips = clamp(snap.pass.received, 0, 12)
        }
        if st.rehearsal_radio_done {
            snap.radio_segments = 4
        } else if st.rehearsal_active && snap.sensor == .Radio {
            snap.radio_segments = clamp(snap.pass.received, 0, 4)
        }
    } else if st.has_live_flight && now_unix >= st.live_record.epoch {
        age := int(now_unix - st.live_record.epoch)
        summary := evaluate_flight(st.live_record.first, st.live_record.overrides[:], age)
        snap.orbit = summary.orbit
        snap.sensor = summary.current.sensor
        snap.sent = summary.current.sent
        snap.pass_second = summary.elapsed
        snap.pass = summary.current_pass
        if summary.delivered_camera > 0 {
            snap.camera_strips = 12
        } else if snap.sensor == .Camera {
            snap.camera_strips = clamp(snap.pass.received, 0, 12)
        }
        if summary.delivered_radio > 0 {
            snap.radio_segments = 4
        } else if snap.sensor == .Radio {
            snap.radio_segments = clamp(snap.pass.received, 0, 4)
        }
    } else {
        snap.orbit = 1
        snap.sensor = st.selected_sensor
        snap.sent = st.send_second
        snap.pass = Pass{phase = .Waiting, charge = INITIAL_CHARGE, size = instrument_size(snap.sensor), complete = HEADER_TIME + instrument_size(snap.sensor)}
    }

    // Separate solid last-confirmed marker from dashed predicted marker.
    snap.predicted_second = snap.pass_second
    #partial switch snap.pass.phase {
    case .Waiting, .Missed, .Reserve:
        snap.confirmed_second = snap.pass_second
        snap.is_uncertain = false
        if snap.pass.phase == .Missed {
            snap.uncertainty_note = "Uplink missed 90 s blackout. No capture scheduled."
        } else if snap.pass.phase == .Reserve {
            snap.uncertainty_note = "Order refused to protect 20 Wh reserve."
        } else {
            snap.uncertainty_note = "In direct contact before uplink."
        }
    case .Transit:
        snap.confirmed_second = snap.sent
        snap.is_uncertain = true
        snap.uncertainty_note = "Command in 2 s light-time transit. Awaiting probe acknowledgment."
    case .Armed:
        snap.confirmed_second = snap.pass_second
        snap.is_uncertain = false
        snap.uncertainty_note = "Acknowledgment received. Instrument armed for 03:00 behind Vesper."
    case .Blackout:
        // Last confirmed moment was either pre-blackout contact (< 90) or sent if ack fell in blackout.
        if snap.sent + ACK_DELAY < BLACKOUT_START {
            snap.confirmed_second = BLACKOUT_START - 1
            snap.uncertainty_note = "BLACKOUT: No carrier. Capture planned 03:00 -- outcome unconfirmed until 05:32 header."
        } else {
            snap.confirmed_second = snap.sent
            snap.uncertainty_note = "BLACKOUT: Late send (ack held). Both arming and capture unconfirmed until 05:32 header."
        }
        snap.is_uncertain = true
    case .Contact:
        snap.confirmed_second = snap.sent + ACK_DELAY < BLACKOUT_START ? BLACKOUT_START - 1 : snap.sent
        snap.is_uncertain = true
        snap.uncertainty_note = "Carrier reacquired at 05:30. Waiting for packet header at 05:32 to confirm capture."
    case .Receiving:
        snap.confirmed_second = snap.pass_second
        snap.is_uncertain = false
        snap.uncertainty_note = "Capture confirmed by header. Streaming strips at 1 MiB/s."
    case .Delivered:
        snap.confirmed_second = snap.pass_second
        snap.is_uncertain = false
        snap.uncertainty_note = "Full observation delivered and verified at Lumen station."
    }

    // Map 0..360 s pass window onto orbital angle (using real orbital position for Live, scaled visual orbit + real km).
    snap.confirmed_x, snap.confirmed_y = position(f64(snap.confirmed_second))
    snap.predicted_x, snap.predicted_y = position(f64(snap.predicted_second))
    return snap
}

desk_try_mark_north_notch :: proc(st: ^Desk_State, now_unix: i64) -> (ok: bool, msg: string) {
    snap := desk_snapshot(st, now_unix)
    if snap.camera_strips < 12 || snap.radio_segments < 4 {
        st.status_note = "Need complete Frame 43 (12/12 strips) AND Channel 7 (4/4 segments) before marking atlas."
        return false, st.status_note
    }
    if math.abs(st.pulse_align_offset) > 1 {
        if st.pulse_align_offset < 0 {
            st.status_note = "Pulse peaks sit left of the North Notch glint. Shift trace RIGHT [D] to align."
        } else {
            st.status_note = "Pulse peaks sit right of the North Notch glint. Shift trace LEFT [A] to align."
        }
        return false, st.status_note
    }
    st.north_notch_marked = true
    if st.mode == .Live && st.has_live_flight {
        st.live_record.atlas_north_notch = true
        _ = save_flight_record_atomic(st.live_save_path, &st.live_record)
    }
    st.status_note = "ATLAS CONFIRMED: North Notch pinned -- Frame 43 glint and 17 s beacon coincide."
    return true, st.status_note
}

desk_morning_report :: proc(st: ^Desk_State, now_unix: i64) -> Morning_Report {
    if st.mode == .Live && st.has_live_flight {
        if now_unix >= st.live_record.epoch && (st.live_record.last_clock == 0 || now_unix >= st.live_record.last_clock) {
            _, _ = sync_journal(&st.live_record, now_unix)
        }
        return build_morning_report(st.live_record)
    }
    // Synthesize rehearsal morning report strictly from completed rehearsal observations.
    has_cam := st.rehearsal_camera_done
    has_rad := st.rehearsal_radio_done
    switch {
    case !has_cam && !has_rad:
        return Morning_Report{
            headline    = "Awaiting first confirmed delivery",
            finding     = "No packets have completed downlink yet. Forecast only until header arrives.",
            next_action = "Preview Camera or Radio before 87 s, then Transmit to complete Pass 1.",
        }
    case has_cam && !has_rad:
        return Morning_Report{
            headline    = "Frame 43 recovered from blackout",
            finding     = "A bright point sits directly above the North Notch ridge during occultation.",
            next_action = "Select Radio [2] and run a complementary pass to check for an active pulse.",
            has_camera  = true,
            total_count = 1,
        }
    case !has_cam && has_rad:
        return Morning_Report{
            headline    = "Channel 7 repeating pulse logged",
            finding     = "A transmitter pulses every 17 seconds while Wren-01 passes behind Vesper.",
            next_action = "Select Camera [1] and run a complementary pass to image the ridge.",
            has_radio   = true,
            total_count = 1,
        }
    case !st.north_notch_marked:
        return Morning_Report{
            headline    = "Complementary passes ready for alignment",
            finding     = "Both Frame 43 (12 strips) and Channel 7 (17 s pulse) have arrived.",
            next_action = "Align the pulse peak with the ridge glint [A/D] and click Mark North Notch [M].",
            has_camera  = true,
            has_radio   = true,
            total_count = 2,
        }
    case:
        return Morning_Report{
            headline    = "North Notch marked on Vesper atlas",
            finding     = fmt.tprintf("Visual glint and 17 s beacon aligned (offset %d) and logged.", st.pulse_align_offset),
            next_action = "Switch to Live Flight or continue to Flight 3 (Low Sun) in the expedition.",
            has_camera  = true,
            has_radio   = true,
            total_count = 2,
        }
    }
}
