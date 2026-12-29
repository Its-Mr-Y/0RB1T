package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
phys_power_inverse_square_solar_flux :: proc(t: ^testing.T) {
    flux_earth := sim.solar_flux_at_pos(sim.Vec3{sim.AU_KM, 0, 0})
    testing.expect(t, math.abs(flux_earth - 1_361.0) < 1e-6)

    flux_mars := sim.solar_flux_at_pos(sim.Vec3{1.5237 * sim.AU_KM, 0, 0})
    testing.expect(t, math.abs(flux_mars - 586.2) < 1.0)

    flux_jupiter := sim.solar_flux_at_pos(sim.Vec3{5.2 * sim.AU_KM, 0, 0})
    ratio_jup := flux_jupiter / flux_earth
    testing.expect(t, flux_jupiter > 49.0 && flux_jupiter < 51.5)
    testing.expect(t, math.abs(ratio_jup - (1.0 / (5.2 * 5.2))) < 1e-6)

    flux_saturn := sim.solar_flux_at_pos(sim.Vec3{9.58 * sim.AU_KM, 0, 0})
    ratio_sat := flux_saturn / flux_earth
    testing.expect(t, flux_saturn > 14.3 && flux_saturn < 15.3)
    testing.expect(t, math.abs(ratio_sat - (1.0 / (9.58 * 9.58))) < 1e-6)

    // Clamped cleanly near Sun center / photosphere (no Inf/NaN).
    flux_center := sim.solar_flux_at_pos(sim.Vec3{0, 0, 0})
    testing.expect(t, !math.is_nan(flux_center) && !math.is_inf(flux_center, 0))
    testing.expect(t, flux_center > 1.0e7)
}

@(test)
phys_power_3d_eclipse_geometry :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    earth_pos, _ := sim.body_heliocentric_state(.Earth, now_s)
    anti_sun := sim.v3_norm(earth_pos)
    earth_r := sim.SOLAR_BODIES[.Earth].radius_km

    // Directly behind Earth on the anti-solar side -> in eclipse.
    behind_earth := sim.v3_add(earth_pos, sim.v3_scale(anti_sun, earth_r + 500.0))
    testing.expect(t, sim.is_in_planetary_eclipse_3d(behind_earth, .Earth, now_s))

    // Directly on the sunlit side toward the Sun -> not in eclipse.
    sunlit_side := sim.v3_sub(earth_pos, sim.v3_scale(anti_sun, earth_r + 500.0))
    testing.expect(t, !sim.is_in_planetary_eclipse_3d(sunlit_side, .Earth, now_s))

    // Far above Earth's north pole (outside cylinder radius) -> not in eclipse.
    north_pole := sim.v3_add(earth_pos, sim.Vec3{0, 0, earth_r + 3_000.0})
    testing.expect(t, !sim.is_in_planetary_eclipse_3d(north_pole, .Earth, now_s))

    // Heliocentric orbits with .Sun parent are never in planetary eclipse.
    testing.expect(t, !sim.is_in_planetary_eclipse_3d(behind_earth, .Sun, now_s))

    // Analytical orbit eclipse fraction check.
    testing.expect(t, sim.orbit_eclipse_fraction(sim.Kepler_Elements{parent = .Sun, a_km = sim.AU_KM}) == 0.0)
    leo_el := sim.Kepler_Elements{parent = .Earth, a_km = earth_r + 450.0, e = 0.001}
    expected_frac := math.asin(earth_r / leo_el.a_km) / math.PI
    testing.expect(t, math.abs(sim.orbit_eclipse_fraction(leo_el) - expected_frac) < 1e-9)
}

@(test)
phys_power_rtg_fission_vs_solar_array :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    earth_pos, _ := sim.body_heliocentric_state(.Earth, now_s)
    anti_sun := sim.v3_norm(earth_pos)
    r_leo := sim.SOLAR_BODIES[.Earth].radius_km + 400.0
    rel_pos := sim.v3_scale(anti_sun, r_leo)
    tangent := sim.v3_norm(sim.v3_cross(sim.Vec3{0, 0, 1}, rel_pos))
    v_circ := math.sqrt(sim.body_mu(.Earth) / r_leo)
    eclipse_orbit := sim.state_to_kepler(.Earth, rel_pos, sim.v3_scale(tangent, v_circ), now_s)

    solar_eclipse := sim.Space_Object{
        kind         = .Player_Probe,
        alive        = true,
        orbit        = eclipse_orbit,
        power_source = .Solar_Array,
        power_w      = 1_000.0,
        albedo       = 0.48,
    }
    st_solar_ecl := sim.evaluate_power_thermal(solar_eclipse, now_s)
    testing.expect(t, st_solar_ecl.in_eclipse)
    testing.expect(t, st_solar_ecl.generated_w == 0.0)

    rtg_eclipse := solar_eclipse
    rtg_eclipse.power_source = .RTG_Nuclear
    st_rtg_ecl := sim.evaluate_power_thermal(rtg_eclipse, now_s)
    testing.expect(t, st_rtg_ecl.in_eclipse)
    testing.expect(t, math.abs(st_rtg_ecl.generated_w - 1_000.0) < 1e-9)

    fission_eclipse := solar_eclipse
    fission_eclipse.power_source = .Fission_Reactor
    st_fis_ecl := sim.evaluate_power_thermal(fission_eclipse, now_s)
    testing.expect(t, st_fis_ecl.in_eclipse)
    testing.expect(t, math.abs(st_fis_ecl.generated_w - 1_000.0) < 1e-9)

    // At Jupiter (~5.2 AU): Solar_Array drops to ~1/27 while RTG/Fission hold full output.
    // Orbit around Jupiter over the pole (perpendicular to Sun vector) -> sunlit.
    jup_pos, _ := sim.body_heliocentric_state(.Jupiter, now_s)
    jup_r := sim.SOLAR_BODIES[.Jupiter].radius_km + 50_000.0
    jup_rel_p := sim.Vec3{0, 0, jup_r}
    jup_rel_v := sim.v3_scale(sim.v3_norm(jup_pos), math.sqrt(sim.body_mu(.Jupiter) / jup_r))
    jupiter_orbit := sim.state_to_kepler(.Jupiter, jup_rel_p, jup_rel_v, now_s)

    solar_jup := sim.Space_Object{
        kind         = .Player_Probe,
        alive        = true,
        orbit        = jupiter_orbit,
        power_source = .Solar_Array,
        power_w      = 1_000.0,
        albedo       = 0.48,
    }
    st_solar_jup := sim.evaluate_power_thermal(solar_jup, now_s)
    testing.expect(t, !st_solar_jup.in_eclipse)
    testing.expect(t, st_solar_jup.generated_w > 30.0 && st_solar_jup.generated_w < 45.0)

    rtg_jup := solar_jup
    rtg_jup.power_source = .RTG_Nuclear
    st_rtg_jup := sim.evaluate_power_thermal(rtg_jup, now_s)
    testing.expect(t, math.abs(st_rtg_jup.generated_w - 1_000.0) < 1e-9)
}

@(test)
phys_power_thermal_overheat_inside_mercury :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH

    // Nominal 1 AU sunlit probe does not overheat.
    craft_1au := sim.Space_Object{
        kind         = .Player_Probe,
        alive        = true,
        orbit        = sim.Kepler_Elements{parent = .Sun, a_km = sim.AU_KM, e = 0.0, epoch_s = now_s},
        power_source = .Solar_Array,
        power_w      = 600.0,
        albedo       = 0.48,
    }
    st_1au := sim.evaluate_power_thermal(craft_1au, now_s)
    testing.expect(t, !st_1au.thermal_overheat)
    testing.expect(t, st_1au.eq_temp_k > 220.0 && st_1au.eq_temp_k < 290.0)

    // Unshielded probe inside Mercury orbit (0.28 AU) flags thermal_overheat.
    craft_hot := craft_1au
    craft_hot.orbit.a_km = 0.28 * sim.AU_KM
    st_hot := sim.evaluate_power_thermal(craft_hot, now_s)
    testing.expect(t, st_hot.eq_temp_k > 430.0)
    testing.expect(t, st_hot.thermal_overheat)

    // Dedicated thermal shield / radiator capacity prevents overheat at 0.28 AU.
    craft_shielded := craft_hot
    craft_shielded.heat_shield_kg = 200.0
    st_shielded := sim.evaluate_power_thermal(craft_shielded, now_s)
    testing.expect(t, !st_shielded.thermal_overheat)
}

@(test)
phys_power_battery_eclipse_safe_mode_and_solar_recharge :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    earth_pos, _ := sim.body_heliocentric_state(.Earth, now_s)
    anti_sun := sim.v3_norm(earth_pos)
    r_leo := sim.SOLAR_BODIES[.Earth].radius_km + 400.0
    rel_pos := sim.v3_scale(anti_sun, r_leo)
    tangent := sim.v3_norm(sim.v3_cross(sim.Vec3{0, 0, 1}, rel_pos))
    v_circ := math.sqrt(sim.body_mu(.Earth) / r_leo)
    eclipse_orbit := sim.state_to_kepler(.Earth, rel_pos, sim.v3_scale(tangent, v_circ), now_s)

    probe := sim.Space_Object{
        id             = 101,
        designation    = "PROBE-BAT-1",
        kind           = .Player_Probe,
        alive          = true,
        orbit          = eclipse_orbit,
        power_source   = .Solar_Array,
        power_w        = 600.0,
        battery_wh     = 45.0,
        battery_cap_wh = 100.0,
        albedo         = 0.48,
        instruments    = {.Optical_Imager, .Synthetic_Radar},
        autonomy_rules = {.Auto_Low_Power_Safe_Mode},
        autonomy_cfg   = sim.default_autonomy_config(),
    }

    // Prolonged eclipse stepped in <=600 s ticks drains battery below 25% and triggers safe mode.
    triggered_safe := false
    t_cur := now_s - 400
    for _ in 0..<4 {
        entered, _ := sim.step_spacecraft_battery(&probe, 200.0, t_cur)
        if entered { triggered_safe = true }
        t_cur += 200
    }
    testing.expect(t, triggered_safe)
    testing.expect(t, probe.in_safe_mode)
    testing.expect(t, probe.battery_wh < 25.0)
    testing.expect(t, probe.alive)

    // Verify load dropped to minimal survival draw in safe mode.
    st_safe := sim.evaluate_power_thermal(probe, now_s)
    testing.expect(t, st_safe.load_w <= 20.0)

    // Step across multiple hours (dt_s > 600 s -> orbit-averaged sunlight) -> recharges back to cap.
    _, depleted := sim.step_spacecraft_battery(&probe, 7_200.0, now_s + 3_600)
    testing.expect(t, !depleted)
    testing.expect(t, math.abs(probe.battery_wh - probe.battery_cap_wh) < 1e-6)

    // Complete depletion (<= 0 Wh) enters recoverable dormant safe-mode without deleting the craft.
    dormant := probe
    dormant.in_safe_mode = false
    dormant.autonomy_rules = {}
    dormant.battery_wh = 5.0
    ent_dormant, dep_dormant := sim.step_spacecraft_battery(&dormant, 200.0, now_s)
    testing.expect(t, ent_dormant)
    testing.expect(t, dep_dormant)
    testing.expect(t, dormant.in_safe_mode)
    testing.expect(t, dormant.battery_wh == 0.0)
    testing.expect(t, dormant.alive)
}
