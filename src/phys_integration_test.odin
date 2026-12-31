package orbit

import "core:math"
import "core:testing"
import "host"
import "sim"

// End-to-end integration test exercising all 20 physics & gameplay systems wired together
// through universe_seed, universe_advance, agency operations, RF routing, and SQLite persistence.
@(test)
phys_integration_all_20_systems_end_to_end :: proc(t: ^testing.T) {
    db_path := "test_0rb1t_phys_integration.db"
    cleanup_db(db_path)
    defer cleanup_db(db_path)

    u := sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    es := sim.emergent_init()
    defer sim.emergent_destroy(&es)
    ag := sim.agency_init("POS-ALPHA", "Meridian Orbital Dynamics", 40_000_000)
    defer sim.agency_destroy(&ag)

    // 1. Seeded Lagrange relays (SE-L4, SE-L5, EM-L2), Jupiter Trojans & spinning small bodies
    has_l4, has_l5, has_em_l2, has_trojan, has_tumbling_der := false, false, false, false, false
    for obj in u.objects {
        if obj.designation == "RELAY-SE-L4" && obj.lagrange_point == .L4 { has_l4 = true }
        if obj.designation == "RELAY-SE-L5" && obj.lagrange_point == .L5 { has_l5 = true }
        if obj.designation == "RELAY-EM-L2" && obj.lagrange_point == .L2 { has_em_l2 = true }
        if obj.kind == .Asteroid && (obj.lagrange_point == .L4 || obj.lagrange_point == .L5) { has_trojan = true }
        if obj.kind == .Derelict_Spacecraft && obj.is_tumbling { has_tumbling_der = true }
    }
    testing.expect(t, has_l4 && has_l5 && has_em_l2)
    testing.expect(t, has_trojan)
    testing.expect(t, has_tumbling_der)

    // 2. Layered mission tiers & first-week contract arc (capped at 6 open contracts)
    sim.agency_refresh_contracts(&u, &ag)
    testing.expect_value(t, len(ag.contracts), 6)
    fast_contracts := 0
    for c in ag.contracts {
        if c.tier == .LEO_Hours || c.tier == .Cislunar_Days { fast_contracts += 1 }
    }
    testing.expect(t, fast_contracts >= 2)

    // 3. Strict 1:1 multiplayer clock guard vs solo sandbox vs rehearsal scrubbing
    testing.expect(t, !sim.validate_clock_step(.Multiplayer_Realtime, 3600).allowed)
    testing.expect(t, sim.validate_clock_step(.Solo_Sandbox, 3600).allowed)
    testing.expect(t, !sim.validate_clock_step(.Solo_Sandbox, -3600).allowed)
    testing.expect(t, sim.validate_clock_step(.Rehearsal_Preview, -3600).allowed)

    // 4. Launch an RTG + TPS + Rad-hardened spacecraft & verify DSN ops relay savings (not rocket steel discount)
    bp := sim.Spacecraft_Blueprint{
        name           = "INTEGRATION-MARS-1",
        bus            = .DeepSpace_Bus,
        propulsion     = .Biprop_Hypergolic,
        power_source   = .RTG_Nuclear,
        heat_shield_kg = 350.0,
        rad_hardening  = 0.80,
        propellant_kg  = 9_500.0,
        instruments    = {.Optical_Imager, .Mass_Spectrometer, .Deep_Relay_Dish, .Servicing_Arm},
        launcher       = .Heavy_Interplanetary,
        autonomy       = {.Auto_Capture_Burn, .Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode},
    }
    m_before := sim.evaluate_blueprint(&u, ag.id, bp, .Mars)
    _ = sim.deploy_player_relay(&u, "COOP-MARS", "MARS-BRIDGE-1",
        sim.Kepler_Elements{.Mars, 20_400.0, 0.01, 5.0 * sim.DEG2RAD, 0, 0, 0, u.now_s}, 35.0, u.now_s)
    m_after := sim.evaluate_blueprint(&u, ag.id, bp, .Mars)
    testing.expect(t, m_after.dsn_ops_savings_usd > m_before.dsn_ops_savings_usd)
    testing.expect(t, m_after.final_cost_usd < m_before.final_cost_usd)
    testing.expect(t, m_after.thrust_n > 1_000.0 && m_after.power_1au_w > 500.0)

    pid, _, ok_l, _ := sim.agency_launch_spacecraft(&u, &ag, bp, .Mars, u.now_s)
    testing.expect(t, ok_l)

    // 5. Continuous Lambert transfer + aerocapture arrival at Mars (non-instantaneous!)
    ap := sim.plan_aerobraking_corridor(.Mars, 2.8, m_after.wet_mass_kg, 22.0, 350.0)
    testing.expect(t, ap.viable)
    tr_id, ok_tr, _ := sim.schedule_probe_transfer(
        &u, &es, ag.id, pid, .Mars, 0, u.now_s, 140 * 86400, 3_600.0, 1_900.0,
        {.Auto_Capture_Burn, .Auto_Low_Power_Safe_Mode}, true, ap.recommended_peri_alt_km,
    )
    testing.expect(t, ok_tr && tr_id > 0)

    // Verify craft is now on a heliocentric continuous transfer orbit mid-flight (NOT sitting in LEO!)
    prb_mid, ok_pm := sim.universe_find_object(&u, pid)
    testing.expect(t, ok_pm)
    testing.expect_value(t, prb_mid.orbit.parent, sim.Body_ID.Sun)

    // 6. Track J2 nodal precession & growing along-track orbit uncertainty on an LEO satellite
    sat, ok_sat := sim.universe_find_by_designation(&u, "SAT-0001")
    testing.expect(t, ok_sat)
    sat_id := sat.id
    lan_before := sat.orbit.lan_rad
    sim.universe_set_knowledge(&u, ag.id, sim.Catalog_Entry{
        object_id = sat_id, level = .Orbit_Determined, sigma_km = 2.0,
        last_observed_s = u.now_s, observation_count = 1, catalogued = true,
    })

    // Seed water ice into STN-ORBITAL-1 so ISRU electrolysis produces real depot propellant during advance
    stn, ok_stn := sim.universe_find_by_designation(&u, "STN-ORBITAL-1")
    testing.expect(t, ok_stn)
    stn_id := stn.id
    stn.modules.refinery = 1
    stn.modules.water_ice_stock_kg = 2_000.0
    depot_before := stn.modules.propellant_depot_kg

    // Advance 10 days: verify J2 nodal drift, growing sigma, ISRU propellant production, and space weather progression
    sim.universe_advance(&u, &es, u.now_s + 10 * 86400, ag.id)
    sat_after, _ := sim.universe_find_object(&u, sat_id)
    testing.expect(t, math.abs(sat_after.orbit.lan_rad - lan_before) > 0.01)

    know_after := sim.universe_get_knowledge(&u, ag.id, sat_id)
    testing.expect(t, know_after.along_track_sigma_km > 2.0)

    stn_after, _ := sim.universe_find_object(&u, stn_id)
    testing.expect(t, stn_after.modules.propellant_depot_kg > depot_before)
    testing.expect(t, es.isru_propellant_kg > 0.0)

    // 7. Cooperative multi-baseline triangulation collapses the drifted sigma!
    obs_a := sim.ground_station_helio_pos(ag.ground_stations[0], u.now_s)
    obs_b := sim.ground_station_helio_pos(sim.Ground_Station{name = "CANBERRA", latitude_deg = -35.4, longitude_deg = 149.0, dish_m = 34.0}, u.now_s)
    tri := sim.apply_cooperative_triangulation(&u, ag.id, "COOP-DSN", obs_a, obs_b, sat_id, u.now_s)
    testing.expect(t, tri.ok && tri.combined_sigma_km < know_after.sigma_km)

    // 8. RF routing obeys speed of light (total_light_time_s >= direct_light_time_s)
    prb_pos, _ := sim.resolve_object_heliocentric_pos(prb_mid^, u.now_s)
    rf_rt := sim.find_best_comm_route(&u, &ag, prb_pos, prb_mid.orbit.parent, u.now_s, es.weather.rf_attenuation_db)
    testing.expect(t, rf_rt.total_light_time_s >= rf_rt.direct_light_time_s - 1e-6)

    // 9. Advance past Mars arrival (day 145): verify aerocapture succeeded at Mars!
    sim.universe_advance(&u, &es, sim.SOLAR_EPOCH + 145 * 86400, ag.id)
    prb_arr, _ := sim.universe_find_object(&u, pid)
    testing.expect(t, prb_arr.alive)
    testing.expect_value(t, prb_arr.orbit.parent, sim.Body_ID.Mars)
    testing.expect(t, es.aerobrakes_done >= 1)

    // 10. Strict physical presence: Saturn has no craft -> rejected; Earth LEO allows commercial tug
    saturn_tgt := sim.Space_Object{id = 999_001, kind = .Asteroid, orbit = sim.Kepler_Elements{.Saturn, 350_000.0, 0.01, 0.1, 0, 0, 0, u.now_s}, alive = true}
    leo_tgt := sim.Space_Object{id = 999_002, kind = .Space_Debris, orbit = sim.Kepler_Elements{.Earth, 7_100.0, 0.001, 0.9, 0, 0, 0, u.now_s}, alive = true}
    testing.expect(t, !sim.check_physical_operation_access(&u, ag.id, saturn_tgt, u.now_s).allowed)
    testing.expect(t, sim.check_physical_operation_access(&u, ag.id, leo_tgt, u.now_s).allowed)

    // 11. SQLite WAL save with all extended physics columns succeeds cleanly
    st, serr := host.store_open(db_path)
    testing.expect_value(t, serr, host.Store_Error.None)
    defer host.store_close(st)
    testing.expect_value(t, host.universe_store_save(st, &u, &ag), host.Store_Error.None)
    ocnt, ecnt := host.universe_store_counts(st)
    testing.expect_value(t, ocnt, len(u.objects))
    testing.expect_value(t, ecnt, len(u.events))
}
