package telemetry

import "core:math"
import "core:testing"
import "sim"

@(private="file")
is_finite_f64 :: proc(x: f64) -> bool {
    return !math.is_nan(x) && !math.is_inf(x, 0)
}

@(test)
aerobraking_airless_body_returns_no_atmosphere :: proc(t: ^testing.T) {
    testing.expect_value(t, sim.atmosphere_density_kg_m3(.Moon, 20.0), 0.0)
    testing.expect_value(t, sim.atmosphere_density_kg_m3(.Mercury, 10.0), 0.0)
    testing.expect_value(t, sim.atmosphere_density_kg_m3(.Ceres, 5.0), 0.0)

    moon_mu := sim.body_mu(.Moon)
    moon_r := sim.SOLAR_BODIES[.Moon].radius_km
    a_hyp := -moon_mu / (1.2 * 1.2)
    moon_orb := sim.Kepler_Elements{
        parent  = .Moon,
        a_km    = a_hyp,
        e       = 1.0 + (moon_r + 20.0) / math.abs(a_hyp),
        i_rad   = 5.0 * sim.DEG2RAD,
        epoch_s = sim.SOLAR_EPOCH,
    }

    res := sim.simulate_aeropass(.Moon, moon_orb, 20.0, 1_200.0, 6.0, 2.0, 40.0, sim.SOLAR_EPOCH)
    testing.expect_value(t, res.outcome, sim.Aero_Outcome.No_Atmosphere)
    testing.expect(t, res.survived)
    testing.expect_value(t, res.dv_shed_ms, 0.0)

    plan_moon := sim.plan_aerobraking_corridor(.Moon, 1.5, 1_200.0, 6.0, 40.0)
    testing.expect(t, !plan_moon.viable)

    plan_merc := sim.plan_aerobraking_corridor(.Mercury, 3.0, 1_200.0, 6.0, 40.0)
    testing.expect(t, !plan_merc.viable)

    plan_ceres := sim.plan_aerobraking_corridor(.Ceres, 2.0, 1_200.0, 6.0, 40.0)
    testing.expect(t, !plan_ceres.viable)
}

@(test)
aerobraking_mars_hyperbolic_aerocapture :: proc(t: ^testing.T) {
    mars_mu := sim.body_mu(.Mars)
    mars_r := sim.SOLAR_BODIES[.Mars].radius_km
    v_inf_kms := 2.6
    peri_alt_km := 50.0
    a_hyp := -mars_mu / (v_inf_kms * v_inf_kms)
    mars_orb := sim.Kepler_Elements{
        parent  = .Mars,
        a_km    = a_hyp,
        e       = 1.0 + (mars_r + peri_alt_km) / math.abs(a_hyp),
        i_rad   = 25.0 * sim.DEG2RAD,
        epoch_s = sim.SOLAR_EPOCH,
    }

    res := sim.simulate_aeropass(.Mars, mars_orb, peri_alt_km, 1_500.0, 6.0, 2.0, 80.0, sim.SOLAR_EPOCH)
    testing.expect_value(t, res.outcome, sim.Aero_Outcome.Aerocaptured)
    testing.expect(t, res.captured)
    testing.expect(t, res.survived)
    testing.expect(t, res.new_orbit.e < 1.0)
    testing.expect(t, res.dv_shed_ms > 500.0)
    testing.expect(t, res.peak_heat_w_cm2 > 0.0)
    testing.expect(t, res.peak_g_load > 0.0)
    testing.expect(t, res.shield_ablated_kg > 0.0 && res.shield_ablated_kg < 80.0)
    testing.expect(t, is_finite_f64(res.new_orbit.a_km) && is_finite_f64(res.new_orbit.e))
}

@(test)
aerobraking_mars_high_altitude_skip_out :: proc(t: ^testing.T) {
    mars_mu := sim.body_mu(.Mars)
    mars_r := sim.SOLAR_BODIES[.Mars].radius_km
    v_inf_kms := 2.6
    peri_alt_km := 200.0
    a_hyp := -mars_mu / (v_inf_kms * v_inf_kms)
    mars_orb := sim.Kepler_Elements{
        parent  = .Mars,
        a_km    = a_hyp,
        e       = 1.0 + (mars_r + peri_alt_km) / math.abs(a_hyp),
        i_rad   = 10.0 * sim.DEG2RAD,
        epoch_s = sim.SOLAR_EPOCH,
    }

    res := sim.simulate_aeropass(.Mars, mars_orb, peri_alt_km, 1_500.0, 6.0, 2.0, 80.0, sim.SOLAR_EPOCH)
    testing.expect_value(t, res.outcome, sim.Aero_Outcome.Skip_Out)
    testing.expect(t, !res.captured)
    testing.expect(t, res.survived)
    testing.expect(t, res.new_orbit.e >= 1.0)
}

@(test)
aerobraking_deep_unshielded_burnup :: proc(t: ^testing.T) {
    // Earth entry at 15 km altitude at ~9.0 km/s with zero heat shield.
    earth_r := sim.SOLAR_BODIES[.Earth].radius_km
    r_p_earth := earth_r + 15.0
    earth_orb := sim.Kepler_Elements{
        parent  = .Earth,
        a_km    = 9_092.0,
        e       = 1.0 - r_p_earth / 9_092.0,
        i_rad   = 28.5 * sim.DEG2RAD,
        epoch_s = sim.SOLAR_EPOCH,
    }
    res_earth := sim.simulate_aeropass(.Earth, earth_orb, 15.0, 1_500.0, 6.0, 2.0, 0.0, sim.SOLAR_EPOCH)
    testing.expect_value(t, res_earth.outcome, sim.Aero_Outcome.Thermal_Failure_Burnup)
    testing.expect(t, !res_earth.survived)
    testing.expect(t, !res_earth.captured)
    testing.expect(t, res_earth.peak_heat_w_cm2 > 100.0)

    // Mars entry at 15 km altitude at ~9.0 km/s with zero heat shield.
    mars_mu := sim.body_mu(.Mars)
    mars_r := sim.SOLAR_BODIES[.Mars].radius_km
    a_hyp_mars := -mars_mu / (7.5 * 7.5)
    mars_orb := sim.Kepler_Elements{
        parent  = .Mars,
        a_km    = a_hyp_mars,
        e       = 1.0 + (mars_r + 15.0) / math.abs(a_hyp_mars),
        i_rad   = 15.0 * sim.DEG2RAD,
        epoch_s = sim.SOLAR_EPOCH,
    }
    res_mars := sim.simulate_aeropass(.Mars, mars_orb, 15.0, 1_500.0, 6.0, 2.0, 0.0, sim.SOLAR_EPOCH)
    testing.expect_value(t, res_mars.outcome, sim.Aero_Outcome.Thermal_Failure_Burnup)
    testing.expect(t, !res_mars.survived)
    testing.expect(t, !res_mars.captured)
    testing.expect(t, res_mars.peak_heat_w_cm2 > 100.0)
}

@(test)
aerobraking_titan_and_venus_corridors_viable :: proc(t: ^testing.T) {
    plan_titan := sim.plan_aerobraking_corridor(.Titan, 3.0, 1_500.0, 6.0, 60.0)
    testing.expect(t, plan_titan.viable)
    testing.expect_value(t, plan_titan.body, sim.Body_ID.Titan)
    testing.expect(t, plan_titan.estimated_passes >= 1)
    testing.expect(t, is_finite_f64(plan_titan.recommended_peri_alt_km) && plan_titan.recommended_peri_alt_km > 0.0)
    testing.expect(t, is_finite_f64(plan_titan.total_dv_saved_ms) && plan_titan.total_dv_saved_ms > 0.0)
    testing.expect(t, is_finite_f64(plan_titan.required_shield_kg) && plan_titan.required_shield_kg >= 0.0)

    titan_mu := sim.body_mu(.Titan)
    titan_r := sim.SOLAR_BODIES[.Titan].radius_km
    a_titan := -titan_mu / (3.0 * 3.0)
    titan_orb := sim.Kepler_Elements{
        parent  = .Titan,
        a_km    = a_titan,
        e       = 1.0 + (titan_r + plan_titan.recommended_peri_alt_km) / math.abs(a_titan),
        i_rad   = 15.0 * sim.DEG2RAD,
        epoch_s = sim.SOLAR_EPOCH,
    }
    res_titan := sim.simulate_aeropass(.Titan, titan_orb, plan_titan.recommended_peri_alt_km, 1_500.0, 6.0, 2.0, 60.0, sim.SOLAR_EPOCH)
    testing.expect_value(t, res_titan.outcome, sim.Aero_Outcome.Aerocaptured)
    testing.expect(t, res_titan.survived && res_titan.captured)
    testing.expect(t, res_titan.new_orbit.e < 1.0)

    plan_venus := sim.plan_aerobraking_corridor(.Venus, 4.0, 1_500.0, 6.0, 100.0)
    testing.expect(t, plan_venus.viable)
    testing.expect_value(t, plan_venus.body, sim.Body_ID.Venus)
    testing.expect(t, plan_venus.estimated_passes >= 1)
    testing.expect(t, is_finite_f64(plan_venus.recommended_peri_alt_km) && plan_venus.recommended_peri_alt_km > 0.0)
    testing.expect(t, is_finite_f64(plan_venus.total_dv_saved_ms) && plan_venus.total_dv_saved_ms > 0.0)
    testing.expect(t, is_finite_f64(plan_venus.required_shield_kg) && plan_venus.required_shield_kg >= 0.0)

    venus_mu := sim.body_mu(.Venus)
    venus_r := sim.SOLAR_BODIES[.Venus].radius_km
    a_venus := -venus_mu / (4.0 * 4.0)
    venus_orb := sim.Kepler_Elements{
        parent  = .Venus,
        a_km    = a_venus,
        e       = 1.0 + (venus_r + plan_venus.recommended_peri_alt_km) / math.abs(a_venus),
        i_rad   = 15.0 * sim.DEG2RAD,
        epoch_s = sim.SOLAR_EPOCH,
    }
    res_venus := sim.simulate_aeropass(.Venus, venus_orb, plan_venus.recommended_peri_alt_km, 1_500.0, 6.0, 2.0, 100.0, sim.SOLAR_EPOCH)
    testing.expect_value(t, res_venus.outcome, sim.Aero_Outcome.Aerocaptured)
    testing.expect(t, res_venus.survived && res_venus.captured)
    testing.expect(t, res_venus.new_orbit.e < 1.0)
}

@(test)
aerobraking_elliptical_and_drag_multiplier :: proc(t: ^testing.T) {
    mars_r := sim.SOLAR_BODIES[.Mars].radius_km
    peri_alt := 110.0
    r_p := mars_r + peri_alt
    a_ell := 8_000.0
    ell_orb := sim.Kepler_Elements{
        parent  = .Mars,
        a_km    = a_ell,
        e       = 1.0 - r_p / a_ell,
        i_rad   = 45.0 * sim.DEG2RAD,
        epoch_s = sim.SOLAR_EPOCH,
    }

    res_quiet := sim.simulate_aeropass(.Mars, ell_orb, peri_alt, 1_200.0, 6.0, 2.0, 0.0, sim.SOLAR_EPOCH, 1.0)
    testing.expect_value(t, res_quiet.outcome, sim.Aero_Outcome.Aerobraked)
    testing.expect(t, res_quiet.survived && res_quiet.captured)
    testing.expect(t, res_quiet.dv_shed_ms > 0.0)
    testing.expect(t, res_quiet.new_orbit.a_km < a_ell)

    rho_q := sim.atmosphere_density_kg_m3(.Mars, peri_alt, 1.0)
    rho_s := sim.atmosphere_density_kg_m3(.Mars, peri_alt, 2.5)
    testing.expect(t, math.abs(rho_s - 2.5 * rho_q) < 1e-12)

    res_storm := sim.simulate_aeropass(.Mars, ell_orb, peri_alt, 1_200.0, 6.0, 2.0, 0.0, sim.SOLAR_EPOCH, 2.5)
    testing.expect(t, res_storm.survived)
    testing.expect(t, res_storm.dv_shed_ms > res_quiet.dv_shed_ms)
}
