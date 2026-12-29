package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
rf_earth_sidereal_rotation_and_24_7_coverage :: proc(t: ^testing.T) {
    t0 := sim.SOLAR_EPOCH
    gmst0 := sim.earth_gmst_rad(t0)
    gmst_half := sim.earth_gmst_rad(t0 + i64(math.round(0.5 * sim.EARTH_SIDEREAL_DAY_S)))
    gmst_full := sim.earth_gmst_rad(t0 + i64(math.round(sim.EARTH_SIDEREAL_DAY_S)))

    testing.expect(t, math.abs(gmst0) < 1e-9)
    testing.expect(t, math.abs(gmst_half - math.PI) < 1e-3)
    // Wrapped near 0 / 2*pi after one sidereal day
    testing.expect(t, gmst_full < 1e-3 || math.abs(gmst_full - 2.0 * math.PI) < 1e-3)

    // 1. Single equatorial ground station sees an equatorial GEO-altitude inertial target
    //    drop below horizon and rise back up over one sidereal day.
    single_gs := sim.Ground_Station{
        name          = "EQ-ALPHA",
        longitude_deg = 0.0,
        latitude_deg  = 0.0,
        dish_m        = 34.0,
    }
    saw_above := false
    saw_below := false
    saw_rise_again := false
    left_horizon := false

    steps := 48
    for i in 0..=steps {
        dt := i64(math.round(f64(i) / f64(steps) * sim.EARTH_SIDEREAL_DAY_S))
        now := t0 + dt
        earth_pos, _ := sim.body_heliocentric_state(.Earth, now)
        geo_target := sim.v3_add(earth_pos, {42_164.0, 0.0, 0.0})
        el := sim.ground_station_elevation_deg(single_gs, geo_target, now)
        if i == 0 && el >= 5.0 {
            saw_above = true
        }
        if el < 0.0 {
            saw_below = true
            left_horizon = true
        }
        if left_horizon && el >= 5.0 {
            saw_rise_again = true
        }
    }
    testing.expect(t, saw_above)
    testing.expect(t, saw_below)
    testing.expect(t, saw_rise_again)

    // Also verify a single station sees an equatorial LEO spacecraft rise and drop over a sidereal day.
    leo_orbit := sim.Kepler_Elements{
        parent   = .Earth,
        a_km     = 7_000.0,
        e        = 0.001,
        i_rad    = 0.0,
        lan_rad  = 0.0,
        argp_rad = 0.0,
        m0_rad   = 0.0,
        epoch_s  = t0,
    }
    leo_above := false
    leo_below := false
    for step in 0..<288 {
        now := t0 + i64(step) * 300
        leo_pos, _ := sim.kepler_heliocentric_state(leo_orbit, now)
        el := sim.ground_station_elevation_deg(single_gs, leo_pos, now)
        if el >= 5.0 { leo_above = true }
        if el < 0.0  { leo_below = true }
    }
    testing.expect(t, leo_above && leo_below)

    // 2. Three equatorial stations spaced 120 deg apart provide continuous 24/7 coverage.
    ag := sim.agency_init("DSN-NET", "Deep Space Network", 100_000_000)
    defer sim.agency_destroy(&ag)
    ag.ground_stations[0].longitude_deg = 0.0
    ag.ground_stations[0].latitude_deg = 0.0
    ok1, _ := sim.agency_build_deep_dish(&ag, "DSN-120", 120.0)
    ok2, _ := sim.agency_build_deep_dish(&ag, "DSN-240", 240.0)
    testing.expect(t, ok1 && ok2)

    u := sim.Universe{
        seed        = 1,
        epoch_s     = t0,
        now_s       = t0,
        next_obj_id = 1,
        objects     = make([dynamic]sim.Space_Object),
        knowledge   = make(map[string]sim.Catalog_Entry),
        events      = make([dynamic]sim.Emergent_Event),
    }
    defer sim.universe_destroy(&u)

    all_connected := true
    for i in 0..=96 {
        dt := i64(math.round(f64(i) / 96.0 * sim.EARTH_SIDEREAL_DAY_S))
        now := t0 + dt
        earth_pos, _ := sim.body_heliocentric_state(.Earth, now)
        geo_target := sim.v3_add(earth_pos, {42_164.0, 0.0, 0.0})
        res := sim.find_best_comm_route(&u, &ag, geo_target, .Earth, now)
        if !res.connected {
            all_connected = false
            break
        }
    }
    testing.expect(t, all_connected)
}

@(test)
rf_solar_conjunction_and_l4_relay_bridge :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    ag := sim.agency_init("POS-ALPHA", "Precision Orbital Systems", 100_000_000)
    defer sim.agency_destroy(&ag)
    ag.ground_stations[0].longitude_deg = 0.0
    ag.ground_stations[0].latitude_deg = 0.0
    _, _ = sim.agency_build_deep_dish(&ag, "DSN-120", 120.0)
    _, _ = sim.agency_build_deep_dish(&ag, "DSN-240", 240.0)

    u := sim.Universe{
        seed        = 2,
        epoch_s     = now_s,
        now_s       = now_s,
        next_obj_id = 1,
        objects     = make([dynamic]sim.Space_Object),
        knowledge   = make(map[string]sim.Catalog_Entry),
        events      = make([dynamic]sim.Emergent_Event),
    }
    defer sim.universe_destroy(&u)

    earth_pos, earth_vel := sim.body_heliocentric_state(.Earth, now_s)
    e_hat := sim.v3_norm(earth_pos)
    // Target placed directly opposite the Sun at 1.52 AU (Mars solar conjunction).
    target_pos := sim.v3_scale(e_hat, -1.52 * sim.AU_KM)

    testing.expect(t, sim.is_line_occulted_by_body(earth_pos, target_pos, .Sun, now_s))

    res_blocked := sim.find_best_comm_route(&u, &ag, target_pos, .Mars, now_s)
    testing.expect(t, !res_blocked.connected)
    testing.expect(t, res_blocked.solar_conjunction)
    testing.expect_value(t, res_blocked.occulted_by, sim.Body_ID.Sun)

    // Place a relay at Sun-Earth L4 (~60 deg ahead of Earth along Earth's orbit).
    angle := 60.0 * sim.DEG2RAD
    c := math.cos(angle)
    s := math.sin(angle)
    l4_pos := sim.Vec3{earth_pos.x * c - earth_pos.y * s, earth_pos.x * s + earth_pos.y * c, earth_pos.z}
    l4_vel := sim.Vec3{earth_vel.x * c - earth_vel.y * s, earth_vel.x * s + earth_vel.y * c, earth_vel.z}
    l4_orbit := sim.state_to_kepler(.Sun, l4_pos, l4_vel, now_s)
    relay_id := sim.deploy_player_relay(&u, "COOP-SOLAR", "L4-BRIDGE-1", l4_orbit, 25.0, now_s)

    res_relay := sim.find_best_comm_route(&u, &ag, target_pos, .Mars, now_s)
    testing.expect(t, res_relay.connected)
    testing.expect(t, res_relay.via_relay)
    testing.expect_value(t, res_relay.relay_id, relay_id)
    testing.expect(t, res_relay.total_light_time_s >= res_relay.direct_light_time_s)
    testing.expect(t, res_relay.total_light_time_s > res_relay.direct_light_time_s)
    testing.expect(t, res_relay.data_rate_kbps > 0.0)
    testing.expect(t, res_relay.toll_usd_per_mb > 0.0)
}

@(test)
rf_inverse_square_link_budget_and_dish_scaling :: proc(t: ^testing.T) {
    d1 := 1.0 * sim.AU_KM
    d2 := 2.0 * sim.AU_KM

    kbps1, snr1 := sim.compute_rf_data_rate_kbps(d1, 25.0, 2.0, 34.0, 0.0)
    kbps2, snr2 := sim.compute_rf_data_rate_kbps(d2, 25.0, 2.0, 34.0, 0.0)

    testing.expect(t, kbps1 > 0.0 && kbps2 > 0.0)
    // Doubling distance cuts SNR by ~6.02 dB and drops data rate by 4x.
    testing.expect(t, math.abs((snr1 - snr2) - 6.0205999) < 0.05)
    testing.expect(t, math.abs((kbps1 / kbps2) - 4.0) < 0.01)

    // 70m DSN dish vastly outperforms 34m dish by (70/34)^2 (~4.24x, +6.27 dB).
    kbps34, snr34 := sim.compute_rf_data_rate_kbps(1.5 * sim.AU_KM, 20.0, 1.5, 34.0, 0.0)
    kbps70, snr70 := sim.compute_rf_data_rate_kbps(1.5 * sim.AU_KM, 20.0, 1.5, 70.0, 0.0)
    expected_ratio := (70.0 / 34.0) * (70.0 / 34.0)
    testing.expect(t, kbps70 > kbps34 * 4.0)
    testing.expect(t, math.abs((kbps70 / kbps34) - expected_ratio) < 0.01)
    testing.expect(t, snr70 > snr34 + 6.0)

    // Space weather attenuation reduces SNR by storm_atten_db and scales rate down.
    kbps_storm, snr_storm := sim.compute_rf_data_rate_kbps(1.5 * sim.AU_KM, 20.0, 1.5, 70.0, 6.0)
    testing.expect(t, math.abs((snr70 - snr_storm) - 6.0) < 0.01)
    testing.expect(t, kbps_storm < kbps70 * 0.3)
}

@(test)
rf_planetary_occultation_and_realistic_dsn_discount :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    u := sim.universe_seed(2026, now_s, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    ag := sim.agency_init("POS-ALPHA", "Meridian Orbital", 100_000_000)
    defer sim.agency_destroy(&ag)
    ag.ground_stations[0].longitude_deg = 0.0
    ag.ground_stations[0].latitude_deg = 0.0
    _, _ = sim.agency_build_deep_dish(&ag, "DSN-120", 120.0)
    _, _ = sim.agency_build_deep_dish(&ag, "DSN-240", 240.0)

    // Seeded universe has Jupiter relays, which must NOT blindly discount a Saturn target!
    sat_pos, _ := sim.body_heliocentric_state(.Saturn, now_s)
    sat_target := sim.v3_add(sat_pos, {150_000.0, 0.0, 0.0})
    sat_res := sim.find_best_comm_route(&u, &ag, sat_target, .Saturn, now_s)
    testing.expect(t, sat_res.connected)
    testing.expect_value(t, sat_res.dsn_ops_discount_pct, 0.0)

    // Place a target directly behind Mars relative to Earth -> planetary occultation!
    earth_pos, _ := sim.body_heliocentric_state(.Earth, now_s)
    mars_pos, mars_vel := sim.body_heliocentric_state(.Mars, now_s)
    e_to_m := sim.v3_norm(sim.v3_sub(mars_pos, earth_pos))
    occulted_target := sim.v3_add(mars_pos, sim.v3_scale(e_to_m, 6_000.0))

    testing.expect(t, sim.is_line_occulted_by_body(earth_pos, occulted_target, .Mars, now_s))

    // Remove existing relays for an isolated Mars occultation baseline
    for &obj in u.objects {
        obj.is_relay = false
    }

    occ_res := sim.find_best_comm_route(&u, &ag, occulted_target, .Mars, now_s)
    testing.expect(t, !occ_res.connected)
    testing.expect(t, !occ_res.solar_conjunction)
    testing.expect_value(t, occ_res.occulted_by, sim.Body_ID.Mars)

    // Deploy an off-axis high Mars relay perpendicular to Earth-Mars line -> bridges occultation!
    perp := sim.v3_norm(sim.v3_cross(e_to_m, sim.Vec3{0.0, 0.0, 1.0}))
    rel_pos := sim.v3_add(mars_pos, sim.v3_scale(perp, 25_000.0))
    rel_vel := sim.v3_add(mars_vel, sim.v3_scale(e_to_m, 1.3))
    mars_relay_id := sim.deploy_player_relay(
        &u, "POS-ALPHA", "MARS-ORBIT-RELAY",
        sim.state_to_kepler(.Mars, sim.v3_sub(rel_pos, mars_pos), sim.v3_sub(rel_vel, mars_vel), now_s),
        22.0, now_s,
    )

    bridged_res := sim.find_best_comm_route(&u, &ag, occulted_target, .Mars, now_s)
    testing.expect(t, bridged_res.connected)
    testing.expect(t, bridged_res.via_relay)
    testing.expect_value(t, bridged_res.relay_id, mars_relay_id)
    testing.expect(t, bridged_res.total_light_time_s >= bridged_res.direct_light_time_s)
    testing.expect(t, bridged_res.dsn_ops_discount_pct > 0.0)
    testing.expect_value(t, bridged_res.toll_usd_per_mb, 0.0) // Own agency relay has zero toll
}
