package telemetry

import "core:math"
import "core:testing"
import "sim"

@(private="file")
is_finite_test :: proc(x: f64) -> bool {
    return !math.is_nan(x) && !math.is_inf(x, 0)
}

@(test)
lambert_3d_roundtrip_accuracy :: proc(t: ^testing.T) {
    mu_sun := sim.body_mu(.Sun)

    // 1. Earth -> Mars elliptical transfer
    t0_em := sim.SOLAR_EPOCH + 225 * 86_400
    tof_em := f64(258 * 86_400)
    r1_em, _ := sim.body_heliocentric_state(.Earth, t0_em)
    r2_em, _ := sim.body_heliocentric_state(.Mars, t0_em + i64(tof_em))
    v1_em, v2_em, ok_em := sim.solve_lambert_3d(mu_sun, r1_em, r2_em, tof_em, true)
    testing.expect(t, ok_em)
    el_em := sim.state_to_kepler(.Sun, r1_em, v1_em, t0_em)
    p_em_arr, v_em_arr := sim.kepler_to_state(el_em, t0_em + i64(tof_em))
    testing.expect(t, sim.v3_dist(p_em_arr, r2_em) < 500.0)
    testing.expect(t, sim.v3_dist(v_em_arr, v2_em) < 1e-2)

    // 2. Earth -> Mars fast hyperbolic transfer (short TOF)
    tof_hyp := f64(95 * 86_400)
    r2_hyp, _ := sim.body_heliocentric_state(.Mars, t0_em + i64(tof_hyp))
    v1_hyp, v2_hyp, ok_hyp := sim.solve_lambert_3d(mu_sun, r1_em, r2_hyp, tof_hyp, true)
    testing.expect(t, ok_hyp)
    el_hyp := sim.state_to_kepler(.Sun, r1_em, v1_hyp, t0_em)
    p_hyp_arr, v_hyp_arr := sim.kepler_to_state(el_hyp, t0_em + i64(tof_hyp))
    testing.expect(t, sim.v3_dist(p_hyp_arr, r2_hyp) < 500.0)
    testing.expect(t, sim.v3_dist(v_hyp_arr, v2_hyp) < 1e-2)

    // 3. Earth -> Venus inward transfer
    t0_ev := sim.SOLAR_EPOCH + 60 * 86_400
    tof_ev := f64(146 * 86_400)
    r1_ev, _ := sim.body_heliocentric_state(.Earth, t0_ev)
    r2_ev, _ := sim.body_heliocentric_state(.Venus, t0_ev + i64(tof_ev))
    v1_ev, _, ok_ev := sim.solve_lambert_3d(mu_sun, r1_ev, r2_ev, tof_ev, true)
    testing.expect(t, ok_ev)
    el_ev := sim.state_to_kepler(.Sun, r1_ev, v1_ev, t0_ev)
    p_ev_arr, _ := sim.kepler_to_state(el_ev, t0_ev + i64(tof_ev))
    testing.expect(t, sim.v3_dist(p_ev_arr, r2_ev) < 500.0)

    // 4. Earth -> Jupiter long-range transfer
    t0_ej := sim.SOLAR_EPOCH
    tof_ej := f64(900 * 86_400)
    r1_ej, _ := sim.body_heliocentric_state(.Earth, t0_ej)
    r2_ej, _ := sim.body_heliocentric_state(.Jupiter, t0_ej + i64(tof_ej))
    v1_ej, _, ok_ej := sim.solve_lambert_3d(mu_sun, r1_ej, r2_ej, tof_ej, true)
    testing.expect(t, ok_ej)
    el_ej := sim.state_to_kepler(.Sun, r1_ej, v1_ej, t0_ej)
    p_ej_arr, _ := sim.kepler_to_state(el_ej, t0_ej + i64(tof_ej))
    testing.expect(t, sim.v3_dist(p_ej_arr, r2_ej) < 500.0)

    // 5. LEO -> GEO Earth-centered short-way & long-way transfers
    mu_earth := sim.body_mu(.Earth)
    r1_leo := sim.Vec3{6_678.0, 0.0, 0.0}
    r2_geo := sim.Vec3{-29_814.5, 29_814.5, 450.0}
    tof_lg := 18_500.0
    v1_lg_pro, _, ok_lg_pro := sim.solve_lambert_3d(mu_earth, r1_leo, r2_geo, tof_lg, true)
    testing.expect(t, ok_lg_pro)
    el_lg_pro := sim.state_to_kepler(.Earth, r1_leo, v1_lg_pro, sim.SOLAR_EPOCH)
    p_lg_pro, _ := sim.kepler_to_state(el_lg_pro, sim.SOLAR_EPOCH + i64(tof_lg))
    testing.expect(t, sim.v3_dist(p_lg_pro, r2_geo) < 1.0)

    v1_lg_ret, _, ok_lg_ret := sim.solve_lambert_3d(mu_earth, r1_leo, r2_geo, tof_lg, false)
    testing.expect(t, ok_lg_ret)
    el_lg_ret := sim.state_to_kepler(.Earth, r1_leo, v1_lg_ret, sim.SOLAR_EPOCH)
    p_lg_ret, _ := sim.kepler_to_state(el_lg_ret, sim.SOLAR_EPOCH + i64(tof_lg))
    testing.expect(t, sim.v3_dist(p_lg_ret, r2_geo) < 1.0)

    // 6. Degenerate / invalid inputs fail cleanly without NaNs/Infs
    bad_v1, bad_v2, bad_ok := sim.solve_lambert_3d(0.0, r1_leo, r2_geo, tof_lg, true)
    testing.expect(t, !bad_ok)
    testing.expect(t, is_finite_test(bad_v1.x) && is_finite_test(bad_v2.x))

    bad2_v1, bad2_v2, bad2_ok := sim.solve_lambert_3d(mu_earth, r1_leo, r2_geo, -10.0, true)
    testing.expect(t, !bad2_ok)
    testing.expect(t, is_finite_test(bad2_v1.x) && is_finite_test(bad2_v2.x))
}

@(test)
lambert_earth_mars_synodic_and_porkchop :: proc(t: ^testing.T) {
    syn_em := sim.synodic_period_days(.Earth, .Mars)
    testing.expect(t, math.abs(syn_em - 779.9) < 2.0)

    syn_ev := sim.synodic_period_days(.Earth, .Venus)
    testing.expect(t, math.abs(syn_ev - 583.9) < 2.0)

    syn_ej := sim.synodic_period_days(.Earth, .Jupiter)
    testing.expect(t, math.abs(syn_ej - 398.9) < 2.0)

    grid := sim.compute_porkchop_grid(.Earth, .Mars, sim.SOLAR_EPOCH)
    testing.expect(t, grid.best_sol.ok)
    testing.expect(t, is_finite_test(grid.best_dv_ms))
    testing.expect(t, grid.best_depart_s >= sim.SOLAR_EPOCH)
    testing.expect(t, grid.best_arrive_s > grid.best_depart_s)

    max_dv := 0.0
    min_dv: f64 = 1e12
    for row in 0..<sim.PORKCHOP_H {
        for col in 0..<sim.PORKCHOP_W {
            dv := grid.total_dv_ms[row][col]
            testing.expect(t, is_finite_test(dv))
            testing.expect(t, dv > 0.0)
            if dv > max_dv { max_dv = dv }
            if dv < min_dv { min_dv = dv }
        }
    }

    testing.expect(t, math.abs(min_dv - grid.best_dv_ms) < 1e-6)
    // Optimal synodic Earth->Mars launch window (300 km LEO to 500 km Mars orbit) is ~5.6-7.5 km/s,
    // significantly cheaper than worst-case off-window transfers (>15 km/s).
    testing.expect(t, grid.best_dv_ms > 4_000.0 && grid.best_dv_ms < 9_500.0)
    testing.expect(t, max_dv > grid.best_dv_ms * 1.8)

    // Verify best transfer orbit hits Mars at best_arrive_s.
    r_mars_arr, _ := sim.body_heliocentric_state(.Mars, grid.best_arrive_s)
    p_ship_arr, _ := sim.kepler_to_state(grid.best_sol.transfer_orbit, grid.best_arrive_s)
    testing.expect(t, sim.v3_dist(p_ship_arr, r_mars_arr) < 500.0)
}

@(test)
lambert_earth_jupiter_and_earth_moon :: proc(t: ^testing.T) {
    // Earth -> Jupiter interplanetary transfer
    dep_j := sim.SOLAR_EPOCH
    arr_j := sim.SOLAR_EPOCH + 950 * 86_400
    sol_j := sim.plan_lambert_transfer(.Earth, .Jupiter, dep_j, arr_j)
    testing.expect(t, sol_j.ok)
    testing.expect(t, is_finite_test(sol_j.dv_depart_ms) && is_finite_test(sol_j.dv_arrive_ms) && is_finite_test(sol_j.total_dv_ms))
    testing.expect(t, sol_j.dv_depart_ms > 4_000.0 && sol_j.dv_depart_ms < 25_000.0)
    testing.expect(t, sol_j.dv_arrive_ms > 10_000.0 && sol_j.dv_arrive_ms < 40_000.0)
    testing.expect(t, sol_j.total_dv_ms > 15_000.0 && sol_j.total_dv_ms < 60_000.0)
    testing.expect_value(t, sol_j.transfer_orbit.parent, sim.Body_ID.Sun)
    testing.expect(t, sol_j.transfer_orbit.e >= 0.0 && is_finite_test(sol_j.transfer_orbit.a_km))

    r_jup_arr, _ := sim.body_heliocentric_state(.Jupiter, arr_j)
    p_jup_ship, _ := sim.kepler_to_state(sol_j.transfer_orbit, arr_j)
    testing.expect(t, sim.v3_dist(p_jup_ship, r_jup_arr) < 500.0)

    // Earth -> Moon cislunar transfer (3.5 days)
    dep_m := sim.SOLAR_EPOCH
    arr_m := sim.SOLAR_EPOCH + 3 * 86_400 + 43_200
    sol_m := sim.plan_lambert_transfer(.Earth, .Moon, dep_m, arr_m)
    testing.expect(t, sol_m.ok)
    testing.expect(t, is_finite_test(sol_m.dv_depart_ms) && is_finite_test(sol_m.dv_arrive_ms) && is_finite_test(sol_m.total_dv_ms))
    testing.expect(t, sol_m.dv_depart_ms > 2_800.0 && sol_m.dv_depart_ms < 4_200.0)
    testing.expect(t, sol_m.dv_arrive_ms > 500.0 && sol_m.dv_arrive_ms < 2_000.0)
    testing.expect(t, sol_m.total_dv_ms > 3_500.0 && sol_m.total_dv_ms < 5_800.0)
    testing.expect_value(t, sol_m.transfer_orbit.parent, sim.Body_ID.Earth)
    testing.expect(t, sol_m.transfer_orbit.e > 0.8 && sol_m.transfer_orbit.e < 1.0)

    r_moon_arr, _ := sim.kepler_to_state(sim.SOLAR_BODIES[.Moon].orbit, arr_m)
    p_moon_ship, _ := sim.kepler_to_state(sol_m.transfer_orbit, arr_m)
    testing.expect(t, sim.v3_dist(p_moon_ship, r_moon_arr) < 100.0)
}
