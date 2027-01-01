package orbit

import "core:math"
import "core:testing"
import "sim"

@(test)
phys_transfer_nominal_capture_exact_phase :: proc(t: ^testing.T) {
    defer free_all(context.temp_allocator)
    u := sim.universe_seed(42, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)

    probe_init := spawn_test_probe(&u, "POS-ALPHA", "PROSPECTOR-1", .Sun, 2.38 * sim.AU_KM, sim.SOLAR_EPOCH)
    probe_id := probe_init.id
    probe, ok_p := sim.universe_find_object(&u, probe_id)
    ast, ok_a := sim.universe_find_by_designation(&u, "AST-0001")
    testing.expect(t, ok_p && ok_a)

    depart_s := sim.SOLAR_EPOCH
    arrive_s := sim.SOLAR_EPOCH + 140 * i64(sim.DAY_S)
    probe.dv_budget_ms = 2_400.0
    start_dv := probe.dv_budget_ms

    tr := sim.Active_Transfer{
        id              = 1,
        probe_id        = probe.id,
        agency_id       = "POS-ALPHA",
        origin_body     = .Sun,
        dest_body       = .Sun,
        dest_object_id  = ast.id,
        depart_s        = depart_s,
        arrive_s        = arrive_s,
        dv_depart_ms    = 900.0,
        dv_capture_ms   = 650.0,
        rules           = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival},
        burn_error_frac = 0.004,
    }

    res := sim.resolve_transfer_arrival(&u, probe, &tr, arrive_s)
    testing.expect_value(t, res.outcome, sim.Transfer_Arrival_Outcome.Captured)
    testing.expect(t, !res.needs_rescue)
    testing.expect(t, probe.alive)
    testing.expect(t, !probe.in_safe_mode)
    testing.expect(t, math.abs(res.dv_spent_ms - 650.0) < 1e-6)
    testing.expect(t, math.abs(probe.dv_budget_ms - (start_dv - 650.0)) < 1e-6)

    // Verify probe arrived at target's propagated arrival phase, NOT stale m0_rad!
    p_probe, _ := sim.kepler_heliocentric_state(probe.orbit, arrive_s)
    p_tgt_arrive, _ := sim.kepler_heliocentric_state(ast.orbit, arrive_s)
    p_tgt_epoch, _ := sim.kepler_heliocentric_state(ast.orbit, depart_s)
    dist_at_arrival := sim.v3_dist(p_probe, p_tgt_arrive)
    tgt_motion_km := sim.v3_dist(p_tgt_arrive, p_tgt_epoch)

    testing.expect(t, tgt_motion_km > 10_000_000.0)
    testing.expect(t, dist_at_arrival < 15_000.0)
    testing.expect(t, dist_at_arrival < tgt_motion_km * 0.005)
}

@(test)
phys_transfer_insufficient_dv_and_intentional_flyby :: proc(t: ^testing.T) {
    defer free_all(context.temp_allocator)
    u := sim.universe_seed(77, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)

    p1_id := spawn_test_probe(&u, "POS-ALPHA", "PROSPECTOR-1", .Sun, 2.38 * sim.AU_KM, sim.SOLAR_EPOCH).id
    p2_id := spawn_test_probe(&u, "POS-ALPHA", "WREN-01", .Earth, 6_980.0, sim.SOLAR_EPOCH).id
    probe, ok_p := sim.universe_find_object(&u, p1_id)
    wren, ok_w := sim.universe_find_object(&u, p2_id)
    testing.expect(t, ok_p && ok_w)

    arrive_s := sim.SOLAR_EPOCH + 180 * i64(sim.DAY_S)

    // Case 1: Insufficient DV -> Missed_Insufficient_DV in recoverable solar drift
    probe.dv_budget_ms = 120.0
    tr_short := sim.Active_Transfer{
        id              = 10,
        probe_id        = probe.id,
        agency_id       = "POS-ALPHA",
        origin_body     = .Earth,
        dest_body       = .Mars,
        depart_s        = sim.SOLAR_EPOCH,
        arrive_s        = arrive_s,
        dv_depart_ms    = 3_600.0,
        dv_capture_ms   = 1_800.0,
        rules           = {.Auto_Capture_Burn},
        burn_error_frac = 0.005,
    }
    res_short := sim.resolve_transfer_arrival(&u, probe, &tr_short, arrive_s)
    testing.expect_value(t, res_short.outcome, sim.Transfer_Arrival_Outcome.Missed_Insufficient_DV)
    testing.expect(t, res_short.needs_rescue)
    testing.expect(t, tr_short.missed_capture)
    testing.expect(t, probe.alive)
    testing.expect(t, probe.in_safe_mode)
    testing.expect_value(t, probe.orbit.parent, sim.Body_ID.Sun)
    testing.expect(t, probe.orbit.e < 1.0 && probe.orbit.a_km > 0.0)
    testing.expect(t, res_short.miss_distance_km > 1_000.0)

    // Case 2: Disabled Auto_Capture_Burn -> Flyby_Intentional in recoverable solar drift
    wren.dv_budget_ms = 2_500.0
    tr_flyby := sim.Active_Transfer{
        id              = 11,
        probe_id        = wren.id,
        agency_id       = "POS-ALPHA",
        origin_body     = .Earth,
        dest_body       = .Jupiter,
        depart_s        = sim.SOLAR_EPOCH,
        arrive_s        = arrive_s,
        dv_depart_ms    = 6_000.0,
        dv_capture_ms   = 2_100.0,
        rules           = {},
        burn_error_frac = 0.004,
    }
    res_flyby := sim.resolve_transfer_arrival(&u, wren, &tr_flyby, arrive_s)
    testing.expect_value(t, res_flyby.outcome, sim.Transfer_Arrival_Outcome.Flyby_Intentional)
    testing.expect(t, !res_flyby.needs_rescue)
    testing.expect(t, wren.alive)
    testing.expect(t, wren.in_safe_mode)
    testing.expect(t, res_flyby.dv_spent_ms == 0.0)
    testing.expect_value(t, wren.orbit.parent, sim.Body_ID.Sun)
    testing.expect(t, wren.orbit.e < 1.0 && wren.orbit.a_km > 0.0)
}

@(test)
phys_transfer_execution_error_and_mcc_recovery :: proc(t: ^testing.T) {
    defer free_all(context.temp_allocator)
    u := sim.universe_seed(314, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)

    p1_id := spawn_test_probe(&u, "POS-ALPHA", "PROSPECTOR-1", .Sun, 2.38 * sim.AU_KM, sim.SOLAR_EPOCH).id
    p2_id := spawn_test_probe(&u, "POS-ALPHA", "WREN-01", .Earth, 6_980.0, sim.SOLAR_EPOCH).id
    probe, ok_p := sim.universe_find_object(&u, p1_id)
    wren, ok_w := sim.universe_find_object(&u, p2_id)
    testing.expect(t, ok_p && ok_w)

    // Determinism and Flight_Dynamics staff reduction on burn execution error
    err_no_staff := sim.compute_burn_execution_error(314, probe.id, sim.SOLAR_EPOCH, 0)
    err_no_staff_2 := sim.compute_burn_execution_error(314, probe.id, sim.SOLAR_EPOCH, 0)
    err_skilled := sim.compute_burn_execution_error(314, probe.id, sim.SOLAR_EPOCH, 6)
    testing.expect(t, math.abs(err_no_staff - err_no_staff_2) < 1e-12)
    testing.expect(t, err_no_staff >= 0.002 && err_no_staff <= 0.030)
    testing.expect(t, err_skilled < err_no_staff)

    arrive_s := sim.SOLAR_EPOCH + 200 * i64(sim.DAY_S)

    // Uncorrected >1.8% error causes Missed_Execution_Error even when capture DV is available
    probe.dv_budget_ms = 4_000.0
    tr_err := sim.Active_Transfer{
        id              = 20,
        probe_id        = probe.id,
        agency_id       = "POS-ALPHA",
        origin_body     = .Earth,
        dest_body       = .Mars,
        depart_s        = sim.SOLAR_EPOCH,
        arrive_s        = arrive_s,
        dv_depart_ms    = 3_600.0,
        dv_capture_ms   = 1_600.0,
        rules           = {.Auto_Capture_Burn},
        burn_error_frac = 0.025,
    }
    mcc_dv := sim.estimate_mcc_dv_ms(tr_err)
    testing.expect(t, mcc_dv > 5.0)

    res_miss := sim.resolve_transfer_arrival(&u, probe, &tr_err, arrive_s)
    testing.expect_value(t, res_miss.outcome, sim.Transfer_Arrival_Outcome.Missed_Execution_Error)
    testing.expect(t, res_miss.needs_rescue)
    testing.expect(t, tr_err.missed_capture)
    testing.expect(t, probe.alive)
    testing.expect(t, probe.in_safe_mode)
    testing.expect(t, math.abs(probe.dv_budget_ms - 4_000.0) < 1e-6)

    // Applying MCC (burn_error_frac *= 0.15) brings error below 1.8% and restores capture!
    wren.dv_budget_ms = 4_000.0
    tr_mcc := sim.Active_Transfer{
        id              = 21,
        probe_id        = wren.id,
        agency_id       = "POS-ALPHA",
        origin_body     = .Earth,
        dest_body       = .Mars,
        depart_s        = sim.SOLAR_EPOCH,
        arrive_s        = arrive_s,
        dv_depart_ms    = 3_600.0,
        dv_capture_ms   = 1_600.0,
        rules           = {.Auto_Capture_Burn},
        burn_error_frac = 0.025,
    }
    tr_mcc.burn_error_frac *= 0.15
    testing.expect(t, sim.estimate_mcc_dv_ms(tr_mcc) < mcc_dv)

    res_cap := sim.resolve_transfer_arrival(&u, wren, &tr_mcc, arrive_s)
    testing.expect_value(t, res_cap.outcome, sim.Transfer_Arrival_Outcome.Captured)
    testing.expect(t, !res_cap.needs_rescue)
    testing.expect(t, !wren.in_safe_mode)
    testing.expect_value(t, wren.orbit.parent, sim.Body_ID.Mars)
    testing.expect(t, math.abs(wren.dv_budget_ms - 2_400.0) < 1e-6)
}

@(test)
phys_transfer_continuous_orbits_and_rescue_contract :: proc(t: ^testing.T) {
    defer free_all(context.temp_allocator)

    // 1. Interplanetary Earth -> Mars continuous transfer around .Sun
    depart_s := sim.SOLAR_EPOCH
    arrive_mars_s := depart_s + 220 * i64(sim.DAY_S)
    orb_mars, ok_mars := sim.build_continuous_transfer_orbit(.Earth, .Mars, depart_s, arrive_mars_s)
    testing.expect(t, ok_mars)
    testing.expect_value(t, orb_mars.parent, sim.Body_ID.Sun)
    p_dep, _ := sim.kepler_to_state(orb_mars, depart_s)
    p_arr, _ := sim.kepler_to_state(orb_mars, arrive_mars_s)
    e_pos, _ := sim.body_heliocentric_state(.Earth, depart_s)
    m_pos, _ := sim.body_heliocentric_state(.Mars, arrive_mars_s)
    testing.expect(t, sim.v3_dist(p_dep, e_pos) < 1_000.0)
    testing.expect(t, sim.v3_dist(p_arr, m_pos) < 10_000.0)

    // 2. Cislunar Earth -> Moon continuous transfer around .Earth
    arrive_moon_s := depart_s + 4 * i64(sim.DAY_S)
    orb_moon, ok_moon := sim.build_continuous_transfer_orbit(.Earth, .Moon, depart_s, arrive_moon_s)
    testing.expect(t, ok_moon)
    testing.expect_value(t, orb_moon.parent, sim.Body_ID.Earth)

    // Invalid time window rejected
    _, ok_bad := sim.build_continuous_transfer_orbit(.Earth, .Mars, depart_s, depart_s)
    testing.expect(t, !ok_bad)

    // 3. Rescue contract spawning and clean memory teardown via agency_destroy
    u := sim.universe_seed(123, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    ag := sim.agency_init("POS-ALPHA", "Meridian Orbital", 12_000_000)
    defer sim.agency_destroy(&ag)

    probe := spawn_test_probe(&u, "POS-ALPHA", "WREN-01", .Earth, 6_980.0, sim.SOLAR_EPOCH)

    // Healthy probe does not spawn a rescue contract
    testing.expect(t, !sim.spawn_rescue_contract(&ag, probe^, sim.SOLAR_EPOCH))

    // Missed capture triggers safe mode -> spawns .Rescue_Recovery contract
    probe.dv_budget_ms = 50.0
    tr := sim.Active_Transfer{
        id            = 99,
        probe_id      = probe.id,
        agency_id     = "POS-ALPHA",
        origin_body   = .Earth,
        dest_body     = .Mars,
        depart_s      = depart_s,
        arrive_s      = arrive_mars_s,
        dv_depart_ms  = 3_500.0,
        dv_capture_ms = 1_500.0,
        rules         = {.Auto_Capture_Burn},
    }
    res := sim.resolve_transfer_arrival(&u, probe, &tr, arrive_mars_s)
    testing.expect(t, res.needs_rescue)
    testing.expect(t, sim.spawn_rescue_contract(&ag, probe^, arrive_mars_s))
    // Duplicate rescue contract for same probe is rejected
    testing.expect(t, !sim.spawn_rescue_contract(&ag, probe^, arrive_mars_s))

    found_rescue := false
    for c in ag.contracts {
        if c.category == .Rescue_Recovery && c.target_id == probe.id {
            found_rescue = true
            testing.expect(t, c.reward_usd > 0)
            testing.expect(t, len(c.title) > 0 && len(c.brief) > 0 && len(c.client) > 0)
        }
    }
    testing.expect(t, found_rescue)
}
