package telemetry

import "core:fmt"
import "core:os"
import "core:testing"
import "sim"

@(test)
t02_override_once_and_return_to_schedule :: proc(t: ^testing.T) {
    rec, err := sim.parse_flight_record("v1 1700000000 camera")
    testing.expect_value(t, err, sim.Save_Error.None)
    defer sim.destroy_flight_record(&rec)

    // In Orbit 1 (age = 100 s), override Orbit 2 (normally Radio) to Camera at send 60 s.
    fc, plan_err := sim.plan_orbit_override(&rec, 1700000100, 2, .Camera, 60)
    testing.expect_value(t, plan_err, sim.Save_Error.None)
    testing.expect_value(t, fc.result, Order_Result.Viable)
    testing.expect_value(t, len(rec.overrides), 1)

    // Serialize -> parse round-trip ("restart")
    text := sim.serialize_flight_record_v2(rec)
    defer delete(text)
    reloaded, rerr := sim.parse_flight_record(text)
    testing.expect_value(t, rerr, sim.Save_Error.None)
    defer sim.destroy_flight_record(&reloaded)

    o2 := orbit_start(2)
    o3 := orbit_start(3)
    o4 := orbit_start(4)

    // Orbit 2 runs the Camera override once, and ATLAS does NOT unlock without Radio.
    s2 := evaluate_flight(reloaded.first, reloaded.overrides[:], o2 + 344)
    testing.expect_value(t, s2.orbit, 2)
    testing.expect_value(t, s2.current.sensor, Instrument.Camera)
    testing.expect_value(t, s2.current.overridden, true)
    testing.expect_value(t, s2.current.sent, 60)
    testing.expect_value(t, s2.reports, 2)
    testing.expect_value(t, s2.delivered_camera, 2)
    testing.expect_value(t, s2.delivered_radio, 0)

    // Orbit 3 returns to original schedule (Camera for odd orbit when first=Camera),
    // and Orbit 4 is Radio (even orbit), unlocking both instruments once delivered.
    s3 := evaluate_flight(reloaded.first, reloaded.overrides[:], o3 + 10)
    testing.expect_value(t, s3.orbit, 3)
    testing.expect_value(t, s3.current.sensor, Instrument.Camera)
    testing.expect_value(t, s3.current.overridden, false)
    testing.expect_value(t, s3.next_orbit.sensor, Instrument.Radio)

    s4 := evaluate_flight(reloaded.first, reloaded.overrides[:], o4 + 336)
    testing.expect_value(t, s4.orbit, 4)
    testing.expect_value(t, s4.current.sensor, Instrument.Radio)
    testing.expect_value(t, s4.delivered_camera, 3)
    testing.expect_value(t, s4.delivered_radio, 1)
    testing.expect_value(t, s4.reports, 4)
}

@(test)
t02_rejected_edits_preserve_plan :: proc(t: ^testing.T) {
    rec, err := sim.parse_flight_record("v1 1700000000 radio")
    testing.expect_value(t, err, sim.Save_Error.None)
    defer sim.destroy_flight_record(&rec)

    // First set a valid override for Orbit 2.
    _, ok_err := sim.plan_orbit_override(&rec, 1700000050, 2, .Radio, 40)
    testing.expect_value(t, ok_err, sim.Save_Error.None)

    // Burst rejected (reserve)
    fc_burst, e1 := sim.plan_orbit_override(&rec, 1700000050, 2, .Burst, 40)
    testing.expect_value(t, e1, sim.Save_Error.Plan_Rejected_Reserve)
    testing.expect_value(t, fc_burst.result, Order_Result.Reserve)

    // Late send rejected (missed)
    fc_late, e2 := sim.plan_orbit_override(&rec, 1700000050, 2, .Camera, 88)
    testing.expect_value(t, e2, sim.Save_Error.Plan_Rejected_Missed)
    testing.expect_value(t, fc_late.result, Order_Result.Missed)

    // Current or past orbit rejected
    _, e3 := sim.plan_orbit_override(&rec, 1700000050, 1, .Camera, 10)
    testing.expect_value(t, e3, sim.Save_Error.Plan_Rejected_Orbit)

    // Out-of-range send rejected
    _, e4 := sim.plan_orbit_override(&rec, 1700000050, 2, .Camera, 101)
    testing.expect_value(t, e4, sim.Save_Error.Plan_Rejected_Send)

    // Original override stays intact
    testing.expect_value(t, len(rec.overrides), 1)
    testing.expect_value(t, rec.overrides[0].orbit, 2)
    testing.expect_value(t, rec.overrides[0].sensor, Instrument.Radio)
    testing.expect_value(t, rec.overrides[0].sent, 40)
}

@(test)
t02_missed_pass_does_not_inflate_reports_or_archive :: proc(t: ^testing.T) {
    // Even if an earlier orbit has a missed send (e.g., 88 s), reports & archive ignore it.
    overrides := []Orbit_Override{{orbit = 1, sensor = .Camera, sent = 88}}
    o2 := orbit_start(2)
    s := evaluate_flight(.Camera, overrides, o2 + 336)
    testing.expect_value(t, s.orbit, 2)
    testing.expect_value(t, s.reports, 1)
    testing.expect_value(t, s.delivered_camera, 0)
    testing.expect_value(t, s.delivered_radio, 1)
    testing.expect_value(t, s.prior_delivered_camera, 0)
    testing.expect_value(t, s.prior_delivered_radio, 0)
}

@(test)
t02_v1_migration_rollback_and_interrupted_write :: proc(t: ^testing.T) {
    dir := fmt.tprintf("test_t02_%d", 77123)
    _ = os.make_directory(dir)
    defer {
        _ = os.remove(fmt.tprintf("%s/wren.flight", dir))
        _ = os.remove(fmt.tprintf("%s/wren.flight.v1.bak", dir))
        _ = os.remove(fmt.tprintf("%s/wren.flight.tmp", dir))
        _ = os.remove(dir)
    }

    path := fmt.tprintf("%s/wren.flight", dir)
    bak  := fmt.tprintf("%s/wren.flight.v1.bak", dir)
    tmp  := fmt.tprintf("%s/wren.flight.tmp", dir)

    // Create v1 launch record
    testing.expect_value(t, sim.create_launch_record_v1(path, 1700000000, .Camera), sim.Save_Error.None)
    // Duplicate launch refuses overwrite
    testing.expect_value(t, sim.create_launch_record_v1(path, 1700000001, .Radio), sim.Save_Error.Already_Exists)

    // Simulate a stray interrupted .tmp file left behind before read
    testing.expect(t, os.write_entire_file(tmp, transmute([]byte)string("v2\ncorrupt-partial")) == nil)

    // Load v1 cleanly despite stray .tmp
    rec, load_err := sim.load_flight_record(path)
    testing.expect_value(t, load_err, sim.Save_Error.None)
    defer sim.destroy_flight_record(&rec)
    testing.expect_value(t, rec.version, 1)
    testing.expect_value(t, rec.first, Instrument.Camera)

    // Plan Orbit 2 override -> migrates v1 -> v2 atomically and preserves v1 backup
    _, plan_err := sim.plan_orbit_override(&rec, 1700000010, 2, .Camera, 70)
    testing.expect_value(t, plan_err, sim.Save_Error.None)
    testing.expect_value(t, sim.save_flight_record_atomic(path, &rec), sim.Save_Error.None)
    testing.expect(t, os.exists(bak))
    testing.expect(t, !os.exists(tmp))

    // Verify migrated v2 reloads cleanly
    reloaded, reload_err := sim.load_flight_record(path)
    testing.expect_value(t, reload_err, sim.Save_Error.None)
    defer sim.destroy_flight_record(&reloaded)
    testing.expect_value(t, reloaded.version, 2)
    testing.expect_value(t, reloaded.migrated_from_v1, true)
    testing.expect_value(t, len(reloaded.overrides), 1)
    testing.expect_value(t, reloaded.overrides[0].sent, 70)

    // Rollback to v1 backup and verify original bytes & state restored cleanly
    testing.expect_value(t, sim.rollback_v1_migration(path), sim.Save_Error.None)
    restored, res_err := sim.load_flight_record(path)
    testing.expect_value(t, res_err, sim.Save_Error.None)
    defer sim.destroy_flight_record(&restored)
    testing.expect_value(t, restored.version, 1)
    testing.expect_value(t, restored.epoch, i64(1700000000))
    testing.expect_value(t, restored.first, Instrument.Camera)
    testing.expect_value(t, len(restored.overrides), 0)
}
