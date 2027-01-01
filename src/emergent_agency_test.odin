package orbit

import "core:fmt"
import "core:math"
import "core:strings"
import "core:testing"
import "host"
import "sim"

@(test)
phase2_all_five_unscripted_emergent_stories :: proc(t: ^testing.T) {
    u := sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    es := sim.emergent_init()
    defer sim.emergent_destroy(&es)
    ag := sim.agency_init("POS-ALPHA", "Meridian Orbital Dynamics", 18_000_000)
    defer sim.agency_destroy(&ag)

    // --- Story 1: Physics-derived satellite collision & NASA breakup fragment scaling ---
    // Live universe seed is un-rigged; place two test satellites on crossing LEO planes to test breakup physics!
    sat_a, ok_sa := sim.universe_find_by_designation(&u, "SAT-0001")
    sat_b, ok_sb := sim.universe_find_by_designation(&u, "SAT-0002")
    testing.expect(t, ok_sa && ok_sb)
    sat_a.orbit = sim.Kepler_Elements{.Earth, 7_120.0, 0.001, 51.6 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    sat_b.orbit = sim.Kepler_Elements{.Earth, 7_120.0, 0.001, 128.4 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    sat_a.mass_kg = 2_400.0
    sat_b.mass_kg = 2_800.0

    before_objs := len(u.objects)
    sim.universe_advance(&u, &es, sim.SOLAR_EPOCH + 12 * 3600, "POS-ALPHA")
    testing.expect(t, es.collisions_triggered >= 1)
    testing.expect(t, es.fragments_spawned >= 48)
    testing.expect(t, len(u.objects) >= before_objs + es.fragments_spawned)

    has_col_ev := false
    for ev in u.events {
        if ev.kind == .Satellite_Collision && strings.contains(ev.headline, "debris fragments") {
            has_col_ev = true
            break
        }
    }
    testing.expect(t, has_col_ev)

    // --- Story 2: Mining probe surveys, mines, and runs an offline shuttle loop on a rich M-type asteroid ---
    rich_ast_id: u64 = 0
    for &o in u.objects {
        if o.alive && o.kind == .Asteroid && o.assay.platinum_ppm >= 100.0 {
            rich_ast_id = o.id
            break
        }
    }
    testing.expect(t, rich_ast_id != 0)
    prospector := spawn_test_probe(&u, "POS-ALPHA", "PROSPECTOR-1", .Sun, 2.38 * sim.AU_KM, u.now_s, 3_800.0, .Hall_Ion_Drive, {.Optical_Imager, .Mass_Spectrometer, .Mining_Drill})
    _, ok_tr_mine, _ := sim.schedule_probe_transfer(
        &u, &es, "POS-ALPHA", prospector.id, .Sun, rich_ast_id, u.now_s,
        2 * 86400, 350.0, 250.0,
        {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Mine_And_Flag_Platinum},
    )
    testing.expect(t, ok_tr_mine)
    sim.universe_advance(&u, &es, u.now_s + 3 * 86400, "POS-ALPHA")
    rich_ast, ok_ra := sim.universe_find_object(&u, rich_ast_id)
    testing.expect(t, ok_ra && rich_ast.mined_ore_kg > 1000.0)
    has_pt_ev := false
    for ev in u.events {
        if ev.kind == .Platinum_Discovery { has_pt_ev = true; break }
    }
    testing.expect(t, has_pt_ev)

    // Automated mining shuttle loop delivers recurring ore offline!
    stn_1, ok_stn := sim.universe_find_by_designation(&u, "STN-ORBITAL-1")
    testing.expect(t, ok_stn)
    _, ok_sh, _ := sim.create_mining_shuttle_loop(&u, &es, "POS-ALPHA", prospector.id, rich_ast_id, stn_1.id, u.now_s, 2_500.0)
    testing.expect(t, ok_sh)
    sim.universe_advance(&u, &es, u.now_s + 3 * 86400, "POS-ALPHA")
    testing.expect(t, es.shuttle_hauls_done >= 3)
    testing.expect(t, es.shuttle_revenue_usd > 0)

    // --- Story 3: Another player establishes a relay making our next mission substantially cheaper ---
    jupiter_bp := sim.Spacecraft_Blueprint{
        name          = "JOVE-CLIPPER-1",
        bus           = .DeepSpace_Bus,
        propulsion    = .Hall_Ion_Drive,
        propellant_kg = 2_400.0,
        instruments   = {.Optical_Imager, .Mass_Spectrometer, .Deep_Relay_Dish},
        launcher      = .Medium_GTO_Rocket,
        autonomy      = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Low_Power_Safe_Mode},
    }
    cost_before := sim.evaluate_blueprint(&u, "POS-ALPHA", jupiter_bp, .Jupiter).final_cost_usd
    _ = sim.deploy_player_relay(
        &u, "PLAYER-RIVAL-7", "COOP-JOVE-RELAY",
        sim.Kepler_Elements{.Jupiter, 950_000.0, 0.01, 2.0 * sim.DEG2RAD, 0, 0, 0, u.now_s},
        40.0, u.now_s,
    )
    cost_after := sim.evaluate_blueprint(&u, "POS-ALPHA", jupiter_bp, .Jupiter).final_cost_usd
    testing.expect(t, cost_after < cost_before)

    // --- Story 4: Harmless asteroid undergoes gravitational encounter near Earth ---
    nea, ok_nea := sim.universe_find_by_designation(&u, "AST-0001")
    testing.expect(t, ok_nea)
    nea_id := nea.id
    // Clear any earlier encounter cooldown on nea, place inside Earth's SOI, and verify deflection!
    delete_key(&es.perturbed_pairs, nea_id)
    e_pos, e_vel := sim.body_heliocentric_state(.Earth, u.now_s + 3600)
    nea.orbit = sim.state_to_kepler(.Sun, sim.v3_add(e_pos, {280_000.0, 40_000.0, 5_000.0}), sim.v3_add(e_vel, {-3.5, 4.2, 0.4}), u.now_s + 3600)
    old_a := nea.orbit.a_km
    old_e := nea.orbit.e
    sim.universe_advance(&u, &es, u.now_s + 6 * 3600, "POS-ALPHA")
    nea_after, ok_na := sim.universe_find_object(&u, nea_id)
    testing.expect(t, ok_na)
    testing.expect(t, es.perturbations_logged >= 1)
    testing.expect(t, math.abs(nea_after.orbit.a_km - old_a) > 10_000.0 || math.abs(nea_after.orbit.e - old_e) > 0.005)

    // --- Story 5: Launch spacecraft & advance 90 days (3 months offline) -> reaches Jupiter! ---
    probe_id, metrics, ok_l, _ := sim.agency_launch_spacecraft(&u, &ag, jupiter_bp, .Jupiter, u.now_s)
    testing.expect(t, ok_l)
    testing.expect(t, metrics.delta_v_ms > 10_000.0)
    _, ok_jup, _ := sim.schedule_probe_transfer(
        &u, &es, "POS-ALPHA", probe_id, .Jupiter, 0, u.now_s,
        90 * 86400, 6_200.0, 2_100.0,
        {.Auto_Capture_Burn, .Auto_Survey_On_Arrival},
    )
    testing.expect(t, ok_jup)
    sim.universe_advance(&u, &es, u.now_s + 91 * 86400, "POS-ALPHA")
    jove_craft, ok_jc := sim.universe_find_object(&u, probe_id)
    testing.expect(t, ok_jc)
    testing.expect_value(t, jove_craft.orbit.parent, sim.Body_ID.Jupiter)
    testing.expect(t, es.arrivals_logged >= 2)

    // Agency contracts, hiring, science sales & SQLite persistence of full Solar System!
    sim.agency_refresh_contracts(&u, &ag)
    testing.expect_value(t, len(ag.contracts), 6)
    testing.expect(t, sim.agency_hire_staff(&ag, .Spectroscopy))
    sim.agency_sell_science(&ag, 500_000)
    testing.expect_value(t, ag.science_sold_usd, i64(500_000))

    db_uni := "test_universe_persist.db"
    cleanup_db(db_uni)
    defer cleanup_db(db_uni)
    st_db, derr := host.store_open(db_uni)
    testing.expect_value(t, derr, host.Store_Error.None)
    defer host.store_close(st_db)
    testing.expect_value(t, host.universe_store_save(st_db, &u, &ag), host.Store_Error.None)
    ocnt, ecnt := host.universe_store_counts(st_db)
    testing.expect_value(t, ocnt, len(u.objects))
    testing.expect_value(t, ecnt, len(u.events))
}

@(test)
phase2_audit_hardening_nan_duplicate_and_flyby :: proc(t: ^testing.T) {
    u := sim.universe_seed(777, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    es := sim.emergent_init()
    defer sim.emergent_destroy(&es)

    wren := spawn_test_probe(&u, "POS-ALPHA", "WREN-01", .Earth, 6_980.0, u.now_s)
    // Reject negative and NaN delta-v (High severity Astra 6.3 audit fix)
    _, ok_neg, _ := sim.schedule_probe_transfer(&u, &es, "POS-ALPHA", wren.id, .Mars, 0, u.now_s, 86400, -500.0, 0.0)
    testing.expect(t, !ok_neg)
    _, ok_nan, _ := sim.schedule_probe_transfer(&u, &es, "POS-ALPHA", wren.id, .Mars, 0, u.now_s, 86400, math.nan_f64(), 0.0)
    testing.expect(t, !ok_nan)

    // Flyby without Auto_Capture_Burn succeeds even if capture burn alone would exceed budget
    _, ok_flyby, _ := sim.schedule_probe_transfer(&u, &es, "POS-ALPHA", wren.id, .Jupiter, 0, u.now_s, 90*86400, 3_200.0, 5_000.0, {})
    testing.expect(t, ok_flyby)

    // Duplicate active transfer on same probe is rejected cleanly
    _, ok_dup, _ := sim.schedule_probe_transfer(&u, &es, "POS-ALPHA", wren.id, .Mars, 0, u.now_s, 30*86400, 100.0, 100.0, {})
    testing.expect(t, !ok_dup)
}

@(test)
v2_version_and_economy_integrity :: proc(t: ^testing.T) {
    testing.expect(t, sim.ORBIT_VERSION_NUM >= 2)
    testing.expect_value(t, sim.ORBIT_VERSION, fmt.tprintf("v%d", sim.ORBIT_VERSION_NUM))

    u := sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    ag := sim.agency_init("POS-ALPHA", "Meridian Orbital Dynamics", 4_500_000)
    defer sim.agency_destroy(&ag)

    _, ok_empty, _ := sim.agency_broker_science(&ag)
    testing.expect(t, !ok_empty)
    queued := sim.agency_queue_science(&ag, 200_000)
    testing.expect(t, queued >= 200_000)
    sold, ok_sold, _ := sim.agency_broker_science(&ag)
    testing.expect(t, ok_sold && sold == queued)
    _, ok_second, _ := sim.agency_broker_science(&ag)
    testing.expect(t, !ok_second)

    stn, ok_s := sim.universe_find_by_designation(&u, "STN-ORBITAL-1")
    testing.expect(t, ok_s)
    stn.modules.solar_array = 1
    stn.modules.refinery = 0
    funds_before := ag.funds_usd
    ok_r1, _ := sim.agency_add_refinery(&u, &ag, stn.id, u.now_s)
    testing.expect(t, ok_r1)
    testing.expect_value(t, ag.funds_usd, funds_before - 1_500_000)
    ok_r2, _ := sim.agency_add_refinery(&u, &ag, stn.id, u.now_s)
    testing.expect(t, !ok_r2)
    ok_sol, _ := sim.agency_add_solar_array(&u, &ag, stn.id, u.now_s)
    testing.expect(t, ok_sol)
    ok_r3, _ := sim.agency_add_refinery(&u, &ag, stn.id, u.now_s)
    testing.expect(t, ok_r3)
}
