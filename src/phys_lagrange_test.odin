package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
lagrange_sun_earth_l1_l2_distances_and_directions :: proc(t: ^testing.T) {
    now := sim.SOLAR_EPOCH
    earth_pos, _ := sim.body_heliocentric_state(.Earth, now)
    earth_r := sim.v3_len(earth_pos)
    earth_hat := sim.v3_norm(earth_pos)

    l1, ok1 := sim.compute_lagrange_state(.Sun, .Earth, .L1, now)
    l2, ok2 := sim.compute_lagrange_state(.Sun, .Earth, .L2, now)
    l3, ok3 := sim.compute_lagrange_state(.Sun, .Earth, .L3, now)
    testing.expect(t, ok1 && ok2 && ok3)

    d_l1 := sim.v3_dist(l1.pos_helio_km, earth_pos)
    d_l2 := sim.v3_dist(l2.pos_helio_km, earth_pos)

    // Sun-Earth L1 and L2 sit ~1.48-1.52 million km (~0.01 AU) from Earth.
    testing.expect(t, d_l1 >= 1_480_000.0 && d_l1 <= 1_520_000.0)
    testing.expect(t, d_l2 >= 1_480_000.0 && d_l2 <= 1_520_000.0)

    // L1 is strictly sunward of Earth; L2 is strictly anti-sunward of Earth.
    testing.expect(t, sim.v3_len(l1.pos_helio_km) < earth_r)
    testing.expect(t, sim.v3_len(l2.pos_helio_km) > earth_r)
    testing.expect(t, sim.v3_dot(sim.v3_sub(l1.pos_helio_km, earth_pos), earth_hat) < 0.0)
    testing.expect(t, sim.v3_dot(sim.v3_sub(l2.pos_helio_km, earth_pos), earth_hat) > 0.0)
    testing.expect(t, sim.v3_dot(sim.v3_norm(l1.pos_helio_km), earth_hat) > 0.999999)
    testing.expect(t, sim.v3_dot(sim.v3_norm(l2.pos_helio_km), earth_hat) > 0.999999)

    // Verify CR3BP force-balance residual < 1e-9 for L1, L2, and L3.
    mu := sim.body_mu(.Earth) / (sim.body_mu(.Sun) + sim.body_mu(.Earth))
    g1 := d_l1 / earth_r
    x1 := 1.0 - mu - g1
    f1 := x1 - (1.0 - mu) / ((x1 + mu) * (x1 + mu)) + mu / (g1 * g1)
    testing.expect(t, math.abs(f1) < 1e-9)

    g2 := d_l2 / earth_r
    x2 := 1.0 - mu + g2
    f2 := x2 - (1.0 - mu) / ((x2 + mu) * (x2 + mu)) - mu / (g2 * g2)
    testing.expect(t, math.abs(f2) < 1e-9)

    g3 := sim.v3_len(l3.pos_helio_km) / earth_r
    x3 := -mu - g3
    f3 := x3 + (1.0 - mu) / (g3 * g3) + mu / ((1.0 + g3) * (1.0 + g3))
    testing.expect(t, math.abs(f3) < 1e-9)

    // Collinear points are unstable saddles with realistic halo/stationkeeping costs.
    testing.expect(t, !l1.naturally_stable && !l2.naturally_stable && !l3.naturally_stable)
    testing.expect(t, l1.stationkeeping_dv_ms_yr >= 15.0 && l1.stationkeeping_dv_ms_yr <= 60.0)
    testing.expect(t, l2.stationkeeping_dv_ms_yr >= 15.0 && l2.stationkeeping_dv_ms_yr <= 60.0)
    testing.expect(t, l3.stationkeeping_dv_ms_yr >= 45.0 && l3.stationkeeping_dv_ms_yr <= 60.0)
}

@(test)
lagrange_earth_moon_l2_farside_relay :: proc(t: ^testing.T) {
    now := sim.SOLAR_EPOCH
    earth_pos, _ := sim.body_heliocentric_state(.Earth, now)
    moon_pos, _ := sim.body_heliocentric_state(.Moon, now)

    l2, ok := sim.compute_lagrange_state(.Earth, .Moon, .L2, now)
    testing.expect(t, ok)

    dist_behind_luna := sim.v3_dist(l2.pos_helio_km, moon_pos)
    testing.expect(t, dist_behind_luna >= 60_000.0 && dist_behind_luna <= 65_000.0)

    em_hat := sim.v3_norm(sim.v3_sub(moon_pos, earth_pos))
    ml2_hat := sim.v3_norm(sim.v3_sub(l2.pos_helio_km, moon_pos))
    testing.expect(t, sim.v3_dot(ml2_hat, em_hat) > 0.999999)

    hill_em := sim.compute_hill_radius_km(.Earth, .Moon)
    testing.expect(t, hill_em > 60_000.0 && hill_em < 63_000.0)
    testing.expect(t, sim.is_l4_l5_conjunction_bridge(.L2, .Earth, .Moon))
}

@(test)
lagrange_sun_earth_l4_l5_equilateral_and_routh_stability :: proc(t: ^testing.T) {
    epochs := []i64{
        sim.SOLAR_EPOCH,
        sim.SOLAR_EPOCH + 90 * 86_400,
        sim.SOLAR_EPOCH + 180 * 86_400,
    }

    for now in epochs {
        earth_pos, earth_vel := sim.body_heliocentric_state(.Earth, now)
        d_se := sim.v3_len(earth_pos)

        l4, ok4 := sim.compute_lagrange_state(.Sun, .Earth, .L4, now)
        l5, ok5 := sim.compute_lagrange_state(.Sun, .Earth, .L5, now)
        testing.expect(t, ok4 && ok5)

        d_sl4 := sim.v3_len(l4.pos_helio_km)
        d_el4 := sim.v3_dist(l4.pos_helio_km, earth_pos)
        d_sl5 := sim.v3_len(l5.pos_helio_km)
        d_el5 := sim.v3_dist(l5.pos_helio_km, earth_pos)

        // Exact equilateral triangles within < 0.5% tolerance.
        testing.expect(t, math.abs(d_sl4 - d_se) / d_se < 0.005)
        testing.expect(t, math.abs(d_el4 - d_se) / d_se < 0.005)
        testing.expect(t, math.abs(d_sl4 - d_el4) / d_se < 0.005)

        testing.expect(t, math.abs(d_sl5 - d_se) / d_se < 0.005)
        testing.expect(t, math.abs(d_el5 - d_se) / d_se < 0.005)
        testing.expect(t, math.abs(d_sl5 - d_el5) / d_se < 0.005)

        // L4 is +60 deg ahead of Earth along velocity; L5 is -60 deg behind Earth.
        testing.expect(t, sim.v3_dot(l4.pos_helio_km, earth_vel) > 0.0)
        testing.expect(t, sim.v3_dot(l5.pos_helio_km, earth_vel) < 0.0)

        // Passes Routh stability criterion (mu < 0.03852) with ~0 m/s/yr stationkeeping.
        testing.expect(t, l4.naturally_stable && l5.naturally_stable)
        testing.expect(t, l4.stationkeeping_dv_ms_yr == 0.0)
        testing.expect(t, l5.stationkeeping_dv_ms_yr == 0.0)
    }

    testing.expect(t, sim.is_l4_l5_conjunction_bridge(.L4, .Sun, .Earth))
    testing.expect(t, sim.is_l4_l5_conjunction_bridge(.L5, .Sun, .Earth))
    testing.expect(t, !sim.is_l4_l5_conjunction_bridge(.L1, .Sun, .Earth))
    testing.expect(t, !sim.is_l4_l5_conjunction_bridge(.L2, .Sun, .Earth))
    testing.expect(t, !sim.is_l4_l5_conjunction_bridge(.L3, .Sun, .Earth))
    testing.expect(t, !sim.is_l4_l5_conjunction_bridge(.None, .Sun, .Earth))
}

@(test)
lagrange_sun_jupiter_trojans_and_object_resolution :: proc(t: ^testing.T) {
    now := sim.SOLAR_EPOCH
    jup_pos, jup_vel := sim.body_heliocentric_state(.Jupiter, now)
    jup_hat := sim.v3_norm(jup_pos)

    // Hill radii check across major Solar System hierarchies.
    hill_se := sim.compute_hill_radius_km(.Sun, .Earth)
    hill_sj := sim.compute_hill_radius_km(.Sun, .Jupiter)
    testing.expect(t, hill_se > 1_450_000.0 && hill_se < 1_550_000.0)
    testing.expect(t, hill_sj > 50_000_000.0 && hill_sj < 56_000_000.0)

    l4, ok4 := sim.compute_lagrange_state(.Sun, .Jupiter, .L4, now)
    l5, ok5 := sim.compute_lagrange_state(.Sun, .Jupiter, .L5, now)
    testing.expect(t, ok4 && ok5)
    testing.expect(t, l4.naturally_stable && l5.naturally_stable)
    testing.expect(t, l4.stationkeeping_dv_ms_yr == 0.0)
    testing.expect(t, l5.stationkeeping_dv_ms_yr == 0.0)

    // Exact +/-60 deg angular separation from Jupiter at ~5.2 AU.
    cos_l4 := sim.v3_dot(sim.v3_norm(l4.pos_helio_km), jup_hat)
    cos_l5 := sim.v3_dot(sim.v3_norm(l5.pos_helio_km), jup_hat)
    testing.expect(t, math.abs(cos_l4 - 0.5) < 1e-9)
    testing.expect(t, math.abs(cos_l5 - 0.5) < 1e-9)
    testing.expect(t, sim.v3_dot(l4.pos_helio_km, jup_vel) > 0.0)
    testing.expect(t, sim.v3_dot(l5.pos_helio_km, jup_vel) < 0.0)

    l4_au := sim.v3_len(l4.pos_helio_km) / sim.AU_KM
    l5_au := sim.v3_len(l5.pos_helio_km) / sim.AU_KM
    testing.expect(t, l4_au > 4.9 && l4_au < 5.5)
    testing.expect(t, l5_au > 4.9 && l5_au < 5.5)

    // Co-orbital Trojan Kepler orbits stay locked at +/-60 deg mean anomaly at ~5.2 AU.
    orb_l4 := sim.lagrange_object_orbit(.Sun, .Jupiter, .L4, now)
    orb_l5 := sim.lagrange_object_orbit(.Sun, .Jupiter, .L5, now)
    testing.expect(t, orb_l4.parent == .Sun && orb_l5.parent == .Sun)
    testing.expect(t, math.abs(orb_l4.a_km / sim.AU_KM - 5.2044) < 1e-4)
    testing.expect(t, math.abs(orb_l5.a_km / sim.AU_KM - 5.2044) < 1e-4)

    t_future := now + 365 * 86_400
    m_jup := sim.kepler_mean_anomaly_at(sim.SOLAR_BODIES[.Jupiter].orbit, t_future)
    m_l4  := sim.kepler_mean_anomaly_at(orb_l4, t_future)
    m_l5  := sim.kepler_mean_anomaly_at(orb_l5, t_future)
    testing.expect(t, math.abs(sim.wrap_two_pi(m_l4 - m_jup) - math.PI / 3.0) < 1e-9)
    testing.expect(t, math.abs(sim.wrap_two_pi(m_jup - m_l5) - math.PI / 3.0) < 1e-9)
    testing.expect(t, !sim.is_l4_l5_conjunction_bridge(.L4, .Sun, .Jupiter))

    // resolve_object_heliocentric_pos uses exact Lagrange tracking when lagrange_point != .None,
    // and falls back to kepler_heliocentric_state otherwise.
    relay := sim.Space_Object{
        lagrange_point     = .L4,
        lagrange_primary   = .Sun,
        lagrange_secondary = .Earth,
        orbit              = sim.lagrange_object_orbit(.Sun, .Earth, .L4, now),
    }
    se_l4, ok_se4 := sim.compute_lagrange_state(.Sun, .Earth, .L4, now)
    testing.expect(t, ok_se4)
    rp, rv := sim.resolve_object_heliocentric_pos(relay, now)
    testing.expect(t, sim.v3_dist(rp, se_l4.pos_helio_km) < 1e-9)
    testing.expect(t, sim.v3_dist(rv, se_l4.vel_helio_kms) < 1e-12)

    mars_probe := sim.Space_Object{
        lagrange_point = .None,
        orbit          = sim.SOLAR_BODIES[.Mars].orbit,
    }
    mp_expected, mv_expected := sim.kepler_heliocentric_state(mars_probe.orbit, now)
    mp, mv := sim.resolve_object_heliocentric_pos(mars_probe, now)
    testing.expect(t, sim.v3_dist(mp, mp_expected) < 1e-9)
    testing.expect(t, sim.v3_dist(mv, mv_expected) < 1e-12)
}
