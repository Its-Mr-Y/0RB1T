package telemetry

import "core:fmt"
import "core:math"
import "core:os"
import "core:testing"
import "sim"

@(test)
t03_eight_hours_open_twice_no_duplicates :: proc(t: ^testing.T) {
    dir := "test_t03_eight_hours"
    _ = os.make_directory(dir)
    defer {
        _ = os.remove(fmt.tprintf("%s/wren.flight", dir))
        _ = os.remove(fmt.tprintf("%s/wren.flight.v1.bak", dir))
        _ = os.remove(fmt.tprintf("%s/wren.flight.tmp", dir))
        _ = os.remove(dir)
    }

    path := fmt.tprintf("%s/wren.flight", dir)
    epoch := i64(1700000000)
    eight_hours := epoch + 8 * 3600

    testing.expect_value(t, sim.create_launch_record_v1(path, epoch, .Radio), sim.Save_Error.None)

    // First open after 8 simulated hours: 5 completed orbits (Radio, Camera, Radio, Camera, Radio).
    rec1, err1 := sim.load_flight_record(path)
    testing.expect_value(t, err1, sim.Save_Error.None)
    defer sim.destroy_flight_record(&rec1)

    added1, sync_err1 := sim.sync_journal(&rec1, eight_hours)
    testing.expect_value(t, sync_err1, sim.Save_Error.None)
    testing.expect_value(t, added1, 5)
    testing.expect_value(t, len(rec1.journal), 5)
    testing.expect_value(t, sim.save_flight_record_atomic(path, &rec1), sim.Save_Error.None)

    // Verify each entry's orbit, instrument, acquisition time, and receipt time.
    expected_sensors := []Instrument{.Radio, .Camera, .Radio, .Camera, .Radio}
    for i in 0..<5 {
        e := rec1.journal[i]
        orb := i + 1
        base := epoch + i64(orbit_start(orb))
        size := instrument_size(expected_sensors[i])
        testing.expect_value(t, e.orbit, orb)
        testing.expect_value(t, e.sensor, expected_sensors[i])
        testing.expect_value(t, e.acquired_at, base + i64(CAPTURE_TIME))
        testing.expect_value(t, e.received_at, base + i64(HEADER_TIME + size))
        expected_id := sim.observation_id(epoch, orb, expected_sensors[i], context.temp_allocator)
        testing.expect_value(t, e.id, expected_id)
    }

    // Second open at the same time: zero duplicates added, identical entries.
    rec2, err2 := sim.load_flight_record(path)
    testing.expect_value(t, err2, sim.Save_Error.None)
    defer sim.destroy_flight_record(&rec2)

    added2, sync_err2 := sim.sync_journal(&rec2, eight_hours)
    testing.expect_value(t, sync_err2, sim.Save_Error.None)
    testing.expect_value(t, added2, 0)
    testing.expect_value(t, len(rec2.journal), 5)
    for i in 0..<5 {
        testing.expect_value(t, rec2.journal[i].id, rec1.journal[i].id)
        testing.expect_value(t, rec2.journal[i].received_at, rec1.journal[i].received_at)
    }
}

@(test)
v01_clock_backward_rollover_and_long_absence :: proc(t: ^testing.T) {
    epoch := i64(1700000000)

    // Fixture 1: Clock moving backward (before launch, and before last_clock).
    rec, err := sim.parse_flight_record("v1 1700000000 camera")
    testing.expect_value(t, err, sim.Save_Error.None)
    defer sim.destroy_flight_record(&rec)

    _, e_before := sim.sync_journal(&rec, epoch - 1)
    testing.expect_value(t, e_before, sim.Save_Error.Clock_Before_Launch)

    // Advance to Orbit 1 delivery (T+344 s)
    added, e_ok := sim.sync_journal(&rec, epoch + 344)
    testing.expect_value(t, e_ok, sim.Save_Error.None)
    testing.expect_value(t, added, 1)

    // Step clock backward by 10 s -> refused, existing journal intact!
    added_back, e_back := sim.sync_journal(&rec, epoch + 334)
    testing.expect_value(t, e_back, sim.Save_Error.Clock_Moved_Backward)
    testing.expect_value(t, added_back, 0)
    testing.expect_value(t, len(rec.journal), 1)
    testing.expect_value(t, rec.last_clock, epoch + 344)

    // Fixture 2: Exact orbit rollover boundaries across 100 orbits without drift.
    for orb in 1..=100 {
        start := orbit_start(orb)
        o, el := orbit_at_age(start)
        testing.expect_value(t, o, orb)
        testing.expect_value(t, el, 0)
        if orb > 1 {
            prev_o, prev_el := orbit_at_age(start - 1)
            testing.expect_value(t, prev_o, orb - 1)
            testing.expect(t, prev_el > 0)
        }
        expected_start := orb == 1 ? 0 : int(math.ceil(f64(orb - 1) * period()))
        testing.expect_value(t, start, expected_start)
    }

    // Fixture 3: Long absence (72 hours) matches incremental per-orbit catch-up identically.
    long_age := 72 * 3600
    rec_jump, _ := sim.parse_flight_record("v1 1700000000 camera")
    defer sim.destroy_flight_record(&rec_jump)
    _, ej := sim.sync_journal(&rec_jump, epoch + i64(long_age))
    testing.expect_value(t, ej, sim.Save_Error.None)

    rec_step, _ := sim.parse_flight_record("v1 1700000000 camera")
    defer sim.destroy_flight_record(&rec_step)
    for dt := 1800; dt <= long_age; dt += 1800 {
        _, es := sim.sync_journal(&rec_step, epoch + i64(dt))
        testing.expect_value(t, es, sim.Save_Error.None)
    }
    testing.expect_value(t, len(rec_jump.journal), len(rec_step.journal))
    testing.expect(t, len(rec_jump.journal) >= 36)
    for i in 0..<len(rec_jump.journal) {
        testing.expect_value(t, rec_jump.journal[i].id, rec_step.journal[i].id)
        testing.expect_value(t, rec_jump.journal[i].received_at, rec_step.journal[i].received_at)
    }
}

@(test)
v01_exit_demo_controlled_clock_replay :: proc(t: ^testing.T) {
    // Exit demo: launch Camera, override Orbit 2 to Radio at T+60 s, close console,
    // verify neither observation appears mid-blackout/mid-downlink, then return after
    // Orbit 2 delivery to find a photograph (344 s) and a recording (orbit2 + 336 s).
    epoch := i64(1750000000)

    run_scenario :: proc(epoch: i64, allocator := context.allocator) -> sim.Flight_Record {
        rec, _ := sim.parse_flight_record(fmt.tprintf("v1 %d camera", epoch), allocator)
        _, _ = sim.plan_orbit_override(&rec, epoch + 10, 2, .Radio, 60)

        // Mid-blackout Orbit 1 (T+180 s): 0 delivered
        _, _ = sim.sync_journal(&rec, epoch + 180, allocator)
        // Mid-downlink Orbit 1 (T+343 s, 11/12 MiB): still 0 delivered
        _, _ = sim.sync_journal(&rec, epoch + 343, allocator)
        // Orbit 1 complete (T+344 s): Camera delivered
        _, _ = sim.sync_journal(&rec, epoch + 344, allocator)
        // Orbit 2 mid-downlink (335 s, 3/4 MiB): still only 1 delivered
        o2 := i64(orbit_start(2))
        _, _ = sim.sync_journal(&rec, epoch + o2 + 335, allocator)
        // Orbit 2 complete (336 s): Radio delivered
        _, _ = sim.sync_journal(&rec, epoch + o2 + 336, allocator)
        return rec
    }

    run_a := run_scenario(epoch)
    defer sim.destroy_flight_record(&run_a)
    run_b := run_scenario(epoch)
    defer sim.destroy_flight_record(&run_b)

    testing.expect_value(t, len(run_a.journal), 2)
    testing.expect_value(t, run_a.journal[0].sensor, Instrument.Camera)
    testing.expect_value(t, run_a.journal[0].received_at, epoch + 344)
    testing.expect_value(t, run_a.journal[1].sensor, Instrument.Radio)
    testing.expect_value(t, run_a.journal[1].received_at, epoch + i64(orbit_start(2)) + 336)

    // Controlled-clock replay produces exact byte-for-byte serialized journal match.
    sa := sim.serialize_flight_record_v2(run_a)
    defer delete(sa)
    sb := sim.serialize_flight_record_v2(run_b)
    defer delete(sb)
    testing.expect_value(t, sa, sb)

    mr := sim.build_morning_report(run_a)
    testing.expect(t, mr.has_camera && mr.has_radio)
}
