package telemetry

import "core:fmt"
import "core:math"
import "core:strings"
import "core:testing"
import "sim"

@(test)
v04_line_of_sight_and_independent_sunlight :: proc(t: ^testing.T) {
    // At station 0 deg and Sun 90 deg, radio blackout sits at ~180 deg while solar eclipse sits at ~270 deg.
    g := sim.compute_orbit_geometry(sim.BASE_ORBIT_R, 0.0, 90.0)
    testing.expect(t, math.abs(g.period_s - period()) < 0.001)

    // Probe directly behind Vesper from Lumen (t = T/2, angle 180 deg):
    // In RADIO BLACKOUT, yet simultaneously in FULL SUNLIGHT!
    t_behind_lumen := g.period_s * 0.5
    testing.expect(t, !sim.is_in_radio_contact(g.radius_km, t_behind_lumen, 0.0))
    testing.expect(t, sim.is_in_sunlight(g.radius_km, t_behind_lumen, 90.0))

    // Probe directly behind Vesper from Sun (t = 0.75 * T, angle 270 deg):
    // In DIRECT RADIO CONTACT with Lumen, yet simultaneously in SOLAR ECLIPSE!
    t_behind_sun := g.period_s * 0.75
    testing.expect(t, sim.is_in_radio_contact(g.radius_km, t_behind_sun, 0.0))
    testing.expect(t, !sim.is_in_sunlight(g.radius_km, t_behind_sun, 90.0))

    // Low Sun lighting check over North Notch (normal at 180 deg -> sun at 102 deg gives 12 deg elevation).
    g_low := sim.compute_orbit_geometry(sim.BASE_ORBIT_R, 0.0, 102.0)
    testing.expect(t, sim.is_low_sun_lighting(g_low))
    testing.expect(t, math.abs(g_low.sun_elevation_notch_deg - 12.0) < 0.01)

    // Energy projection with sunlight keeps Camera above reserve, while Burst still breaches reserve.
    en_cam := sim.project_orbit_energy(g_low, 68.0, .Camera)
    en_bst := sim.project_orbit_energy(g_low, 68.0, .Burst)
    testing.expect(t, en_cam.respects_reserve)
    testing.expect(t, !en_bst.respects_reserve)
}

@(test)
v04_bounded_maneuver_forecast_reserve_and_recovery :: proc(t: ^testing.T) {
    // Viable prograde trim (+20 m/s): raises orbit, lengthens period, shrinks blackout angular fraction, protects 20 Wh reserve.
    mf := sim.forecast_maneuver(sim.BASE_ORBIT_R, 68, 20.0)
    testing.expect_value(t, mf.status, sim.Maneuver_Status.Viable)
    testing.expect(t, mf.after_radius_km > mf.before_radius_km)
    testing.expect(t, mf.after_period_s > mf.before_period_s)
    testing.expect(t, (mf.after_blackout_s / mf.after_period_s) < (mf.before_blackout_s / mf.before_period_s))
    testing.expect(t, mf.projected_charge_wh >= RESERVE_CHARGE)
    testing.expect(t, math.abs(mf.recovery_dv_ms - (-20.0)) < 0.001)

    // Out of bounds (> 40 m/s) rejected with clamped recovery suggestion.
    mf_oob := sim.forecast_maneuver(sim.BASE_ORBIT_R, 68, 65.0)
    testing.expect_value(t, mf_oob.status, sim.Maneuver_Status.Out_Of_Bounds)
    testing.expect_value(t, mf_oob.after_radius_km, sim.BASE_ORBIT_R)

    // Reserve protection: 30 Wh battery cannot afford a 25 m/s burn (20 Wh cost -> 10 Wh < 20 Wh reserve).
    mf_res := sim.forecast_maneuver(sim.BASE_ORBIT_R, 30, 25.0)
    testing.expect_value(t, mf_res.status, sim.Maneuver_Status.Reserve_Violation)
    testing.expect_value(t, mf_res.projected_charge_wh, 30)
    testing.expect(t, mf_res.reserve_deficit_wh > 0)

    // Altitude corridor protection: starting near lower edge 1770 km, -35 m/s dips below 1760 km.
    mf_alt := sim.forecast_maneuver(1770.0, 68, -35.0)
    testing.expect_value(t, mf_alt.status, sim.Maneuver_Status.Altitude_Unsafe)
}

@(test)
v04_exit_demo_choir_ridge_coop_solo_and_relay_contention :: proc(t: ^testing.T) {
    // Part 1: Two invited operators on different schedules combine published bearings to locate Choir Ridge.
    db_coop := "test_v04_coop.db"
    cleanup_db(db_coop)
    defer cleanup_db(db_coop)

    epoch := i64(1760000000)
    sc, err := sim.store_open(db_coop)
    testing.expect_value(t, err, sim.Store_Error.None)
    defer sim.store_close(sc)

    // Operator A at 0 deg (starts Camera), Operator B at 80 deg offset (starts Radio 1 hour later).
    testing.expect_value(t, sim.store_create_station(sc, "op-alice", "Lumen North", epoch, .Camera, 1, 0.0), sim.Store_Error.None)
    testing.expect_value(t, sim.store_create_station(sc, "op-bob",   "Lumen East",  epoch + 3600, .Radio, 1, 80.0), sim.Store_Error.None)

    // Catch up both stations after their first passes deliver.
    _, _ = sim.store_catch_up(sc, "op-alice", epoch + 4000)
    _, _ = sim.store_catch_up(sc, "op-bob",   epoch + 4000)

    // Before publishing, private observations CANNOT triangulate Choir Ridge!
    before_pub := sim.store_triangulate_choir_ridge(sc)
    defer sim.destroy_choir_ridge_result(&before_pub)
    testing.expect(t, !before_pub.located)

    // Publish each operator's delivered observation (Alice cannot publish Bob's observation).
    obs_alice := fmt.tprintf("obs-op-alice-wren-01-%d-o001-camera", epoch)
    obs_bob   := fmt.tprintf("obs-op-bob-wren-01-%d-o001-radio", epoch + 3600)
    testing.expect_value(t, sim.store_publish_observation(sc, "op-alice", obs_bob, epoch + 4005), sim.Store_Error.Not_Found)
    testing.expect_value(t, sim.store_publish_observation(sc, "op-alice", obs_alice, epoch + 4005), sim.Store_Error.None)
    testing.expect_value(t, sim.store_publish_observation(sc, "op-bob", obs_bob, epoch + 4010), sim.Store_Error.None)

    coop_res := sim.store_triangulate_choir_ridge(sc)
    defer sim.destroy_choir_ridge_result(&coop_res)
    testing.expect(t, coop_res.located)
    testing.expect(t, !coop_res.solo_with_observatory)
    testing.expect(t, coop_res.separation_deg >= sim.CHOIR_RIDGE_MIN_SEP_DEG)
    testing.expect(t, (coop_res.contributor_a == "op-alice" && coop_res.contributor_b == "op-bob") ||
                      (coop_res.contributor_a == "op-bob" && coop_res.contributor_b == "op-alice"))

    // Part 2: Competing relay slot requests -> one booking + one useful alternative slot!
    slot_t := epoch + 7500
    b1, e1 := sim.store_book_relay_slot(sc, "relay-high-1", slot_t, "op-alice", "mirror-calibration.dat", "rk-rel-1", epoch + 4100)
    defer sim.destroy_relay_booking_result(&b1)
    testing.expect_value(t, e1, sim.Store_Error.None)
    testing.expect(t, b1.booked)
    testing.expect_value(t, b1.booked_slot, slot_t)

    b2, e2 := sim.store_book_relay_slot(sc, "relay-high-1", slot_t, "op-bob", "beacon-ephemeris.dat", "rk-rel-2", epoch + 4101)
    defer sim.destroy_relay_booking_result(&b2)
    testing.expect_value(t, e2, sim.Store_Error.None)
    testing.expect(t, !b2.booked)
    testing.expect_value(t, b2.owner_station_id, "op-alice")
    testing.expect_value(t, b2.alternative_slot, slot_t + sim.RELAY_SLOT_STEP_S)
    testing.expect(t, strings.contains(b2.message, "Nearest open alternative"))

    // Bob books the suggested alternative slot cleanly!
    b3, e3 := sim.store_book_relay_slot(sc, "relay-high-1", b2.alternative_slot, "op-bob", "beacon-ephemeris.dat", "rk-rel-3", epoch + 4102)
    defer sim.destroy_relay_booking_result(&b3)
    testing.expect_value(t, e3, sim.Store_Error.None)
    testing.expect(t, b3.booked)
    testing.expect_value(t, b3.booked_slot, slot_t + sim.RELAY_SLOT_STEP_S)

    // Part 3: Repeat Choir Ridge triangulation SOLO using the Lumen Observatory relay!
    db_solo := "test_v04_solo.db"
    cleanup_db(db_solo)
    defer cleanup_db(db_solo)
    ss, es := sim.store_open(db_solo)
    testing.expect_value(t, es, sim.Store_Error.None)
    defer sim.store_close(ss)

    testing.expect_value(t, sim.store_create_station(ss, "solo-op", "Lumen Solo", epoch, .Camera, 1, 15.0), sim.Store_Error.None)
    _, _ = sim.store_catch_up(ss, "solo-op", epoch + 400)
    obs_solo := fmt.tprintf("obs-solo-op-wren-01-%d-o001-camera", epoch)
    testing.expect_value(t, sim.store_publish_observation(ss, "solo-op", obs_solo, epoch + 405), sim.Store_Error.None)

    obs_relay_id, oerr := sim.store_request_observatory_bearing(ss, "solo-op", epoch + 410)
    defer delete(obs_relay_id)
    testing.expect_value(t, oerr, sim.Store_Error.None)

    solo_res := sim.store_triangulate_choir_ridge(ss)
    defer sim.destroy_choir_ridge_result(&solo_res)
    testing.expect(t, solo_res.located)
    testing.expect(t, solo_res.solo_with_observatory)
    testing.expect(t, solo_res.separation_deg >= sim.CHOIR_RIDGE_MIN_SEP_DEG)
}
