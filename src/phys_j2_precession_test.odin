package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
j2_earth_iss_nodal_precession_and_differential_drift :: proc(t: ^testing.T) {
    el_400 := sim.Kepler_Elements{
        parent   = .Earth,
        a_km     = 6_371.0 + 400.0,
        e        = 0.0005,
        i_rad    = 51.6 * sim.DEG2RAD,
        lan_rad  = 0.4,
        argp_rad = 1.1,
        m0_rad   = 0.0,
        epoch_s  = sim.SOLAR_EPOCH,
    }
    r400 := sim.compute_j2_rates(el_400)
    testing.expect(t, r400.d_lan_deg_day <= -4.5 && r400.d_lan_deg_day >= -5.6)
    testing.expect(t, math.abs(r400.d_lan_deg_day - (-5.0)) < 0.25)
    testing.expect(t, !math.is_nan(r400.d_m_rad_s) && !math.is_inf(r400.d_m_rad_s, 0))
    testing.expect(t, r400.d_m_rad_s > 0.0)

    el_800 := el_400
    el_800.a_km = 6_371.0 + 800.0
    r800 := sim.compute_j2_rates(el_800)
    diff_deg_day := math.abs(r400.d_lan_deg_day - r800.d_lan_deg_day)
    testing.expect(t, diff_deg_day >= 0.8 && diff_deg_day <= 1.1)
}

@(test)
j2_sun_synchronous_orbit_earth_and_mars :: proc(t: ^testing.T) {
    inc_rad, ok := sim.compute_sso_inclination_rad(.Earth, 6_371.0 + 700.0, 0.001)
    testing.expect(t, ok)

    inc_deg := inc_rad * sim.RAD2DEG
    testing.expect(t, math.abs(inc_deg - 98.2) <= 0.4)

    sso_el := sim.Kepler_Elements{
        parent  = .Earth,
        a_km    = 6_371.0 + 700.0,
        e       = 0.001,
        i_rad   = inc_rad,
        epoch_s = sim.SOLAR_EPOCH,
    }
    rates := sim.compute_j2_rates(sso_el)
    testing.expect(t, math.abs(rates.d_lan_deg_day - 0.9856) < 0.005)

    // Mars SSO at 300 km altitude
    mars_inc_rad, ok_mars := sim.compute_sso_inclination_rad(.Mars, 3_389.5 + 300.0, 0.001)
    testing.expect(t, ok_mars)
    mars_inc_deg := mars_inc_rad * sim.RAD2DEG
    testing.expect(t, mars_inc_deg > 91.0 && mars_inc_deg < 95.0)

    // Impossible SSO cases should cleanly return ok == false
    _, ok_high := sim.compute_sso_inclination_rad(.Earth, 20_000.0, 0.001)
    testing.expect(t, !ok_high)
    _, ok_moon := sim.compute_sso_inclination_rad(.Moon, 1_900.0, 0.001)
    testing.expect(t, !ok_moon)
    _, ok_sun := sim.compute_sso_inclination_rad(.Sun, 1_000_000.0, 0.001)
    testing.expect(t, !ok_sun)
    _, ok_ecc := sim.compute_sso_inclination_rad(.Earth, 7_071.0, 0.995)
    testing.expect(t, !ok_ecc)
}

@(test)
j2_critical_inclination_molniya_apsidal_rate :: proc(t: ^testing.T) {
    crit_inc_rad := math.acos(math.sqrt(0.2)) // ~63.4349488 deg
    molniya := sim.Kepler_Elements{
        parent   = .Earth,
        a_km     = 26_554.0,
        e        = 0.72,
        i_rad    = crit_inc_rad,
        argp_rad = 270.0 * sim.DEG2RAD,
        epoch_s  = sim.SOLAR_EPOCH,
    }
    r_crit := sim.compute_j2_rates(molniya)
    testing.expect(t, math.abs(r_crit.d_argp_deg_day) < 1e-6)

    molniya_approx := molniya
    molniya_approx.i_rad = 63.43 * sim.DEG2RAD
    r_approx := sim.compute_j2_rates(molniya_approx)
    testing.expect(t, math.abs(r_approx.d_argp_deg_day) < 0.005)

    // Below critical inclination -> positive apsidal drift; above -> negative apsidal drift
    below := molniya
    below.i_rad = 51.6 * sim.DEG2RAD
    testing.expect(t, sim.compute_j2_rates(below).d_argp_deg_day > 0.0)

    above := molniya
    above.i_rad = 75.0 * sim.DEG2RAD
    testing.expect(t, sim.compute_j2_rates(above).d_argp_deg_day < 0.0)
}

@(test)
j2_phasing_wait_15deg_lan_savings_and_guards :: proc(t: ^testing.T) {
    el := sim.Kepler_Elements{
        parent   = .Earth,
        a_km     = 6_371.0 + 550.0,
        e        = 0.001,
        i_rad    = 51.6 * sim.DEG2RAD,
        lan_rad  = 0.5,
        argp_rad = 0.2,
        epoch_s  = sim.SOLAR_EPOCH,
    }

    plan := sim.plan_j2_phasing_wait(el, el.lan_rad - 15.0 * sim.DEG2RAD)
    testing.expect(t, plan.viable)
    testing.expect(t, math.abs(plan.target_dlan_deg - 15.0) < 1e-6)
    testing.expect(t, math.abs(plan.phasing_alt_km - 400.0) < 1e-6)
    testing.expect(t, plan.direct_plane_change_dv_ms > 1_200.0)
    testing.expect(t, plan.phasing_transfer_dv_ms > 0.0 && plan.phasing_transfer_dv_ms < 250.0)
    testing.expect(t, plan.dv_saved_ms > 1_000.0)
    testing.expect(t, plan.wait_days > 10.0 && plan.wait_days < 90.0)

    // Raising altitude by +150 km also yields large delta-v savings
    plan_up := sim.plan_j2_phasing_wait(el, el.lan_rad + 15.0 * sim.DEG2RAD, 150.0)
    testing.expect(t, plan_up.viable)
    testing.expect(t, math.abs(plan_up.phasing_alt_km - 700.0) < 1e-6)
    testing.expect(t, plan_up.dv_saved_ms > 1_000.0)

    // Polar orbit has zero nodal precession at all altitudes -> not viable
    polar := el
    polar.i_rad = 90.0 * sim.DEG2RAD
    testing.expect(t, !sim.plan_j2_phasing_wait(polar, polar.lan_rad + 15.0 * sim.DEG2RAD).viable)

    // Zero LAN offset -> not viable
    testing.expect(t, !sim.plan_j2_phasing_wait(el, el.lan_rad).viable)

    // Subsurface phasing altitude -> not viable
    testing.expect(t, !sim.plan_j2_phasing_wait(el, el.lan_rad - 15.0 * sim.DEG2RAD, -600.0).viable)
}

@(test)
j2_apply_precession_wrapping_and_guards :: proc(t: ^testing.T) {
    el := sim.Kepler_Elements{
        parent   = .Earth,
        a_km     = 6_371.0 + 400.0,
        e        = 0.01,
        i_rad    = 51.6 * sim.DEG2RAD,
        lan_rad  = 6.1,
        argp_rad = 0.2,
        epoch_s  = sim.SOLAR_EPOCH,
    }

    // Forward 30 days, backward 10 days, then huge offline span 1e12 s
    spans := []f64{30.0 * sim.DAY_S, -10.0 * sim.DAY_S, 1.0e12, 0.0, math.nan_f64(), math.inf_f64(1)}
    for dt in spans {
        sim.apply_j2_precession(&el, dt)
        testing.expect(t, !math.is_nan(el.lan_rad) && !math.is_inf(el.lan_rad, 0))
        testing.expect(t, !math.is_nan(el.argp_rad) && !math.is_inf(el.argp_rad, 0))
        testing.expect(t, el.lan_rad >= 0.0 && el.lan_rad < 2.0 * math.PI)
        testing.expect(t, el.argp_rad >= 0.0 && el.argp_rad < 2.0 * math.PI)
    }

    // Guard cases for compute_j2_rates
    high_e := el
    high_e.e = 0.99
    testing.expect_value(t, sim.compute_j2_rates(high_e), sim.J2_Rates{})

    subsurface_p := el
    subsurface_p.a_km = 6_400.0
    subsurface_p.e = 0.2 // p = 6400 * 0.96 = 6144 <= 6371
    testing.expect_value(t, sim.compute_j2_rates(subsurface_p), sim.J2_Rates{})

    no_j2 := el
    no_j2.parent = .Phobos
    no_j2.a_km = 30.0
    testing.expect_value(t, sim.compute_j2_rates(no_j2), sim.J2_Rates{})

    hyperbolic := el
    hyperbolic.a_km = -12_000.0
    hyperbolic.e = 1.4
    testing.expect_value(t, sim.compute_j2_rates(hyperbolic), sim.J2_Rates{})
}
