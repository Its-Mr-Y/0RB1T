package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
phase1_kepler_roundtrip_elliptical_and_hyperbolic :: proc(t: ^testing.T) {
    cases := []sim.Kepler_Elements{
        // LEO circular-ish
        {.Earth, 7_120.0, 0.002, 51.6 * sim.DEG2RAD, 0.4, 1.1, 0.7, sim.SOLAR_EPOCH},
        // GEO near-equatorial
        {.Earth, 42_164.0, 0.0005, 0.05 * sim.DEG2RAD, 0.1, 0.2, 2.3, sim.SOLAR_EPOCH},
        // High-eccentricity heliocentric comet
        {.Sun, 6.4 * sim.AU_KM, 0.86, 28.0 * sim.DEG2RAD, 1.7, 2.2, 0.35, sim.SOLAR_EPOCH},
        // Hyperbolic Earth escape / flyby trajectory (a < 0, e > 1)
        {.Earth, -18_000.0, 1.45, 19.0 * sim.DEG2RAD, 0.8, 0.5, 0.25, sim.SOLAR_EPOCH},
    }
    for el in cases {
        t_eval := sim.SOLAR_EPOCH + 18_400
        pos, vel := sim.kepler_to_state(el, t_eval)
        recovered := sim.state_to_kepler(el.parent, pos, vel, t_eval)
        pos2, vel2 := sim.kepler_to_state(recovered, t_eval)
        testing.expect(t, sim.v3_dist(pos, pos2) < 1e-3)
        testing.expect(t, sim.v3_dist(vel, vel2) < 1e-5)
    }
}

@(test)
phase1_solar_system_1500_plus_objects_and_all_9_classes :: proc(t: ^testing.T) {
    u := sim.universe_seed(42, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)

    testing.expect(t, len(u.objects) >= 1500)

    counts: [sim.Object_Kind]int
    for obj in u.objects {
        counts[obj.kind] += 1
    }
    for k in sim.Object_Kind {
        testing.expect(t, counts[k] > 0)
    }

    // Fog-of-knowledge check: an undiscovered UNID object NEVER reveals its true designation!
    unid_idx := -1
    for obj, idx in u.objects {
        if obj.kind == .Unidentified_Object {
            unid_idx = idx
            break
        }
    }
    testing.expect(t, unid_idx >= 0)
    unid_obj := u.objects[unid_idx]
    vis_before := sim.universe_visible_name(&u, "POS-ALPHA", unid_obj)
    testing.expect_value(t, vis_before, unid_obj.unid_code)

    // Observe twice to fit trajectory, then classify!
    r1 := sim.act_observe_object(&u, "POS-ALPHA", unid_obj.id, sim.SOLAR_EPOCH + 300)
    testing.expect(t, r1.ok)
    r2 := sim.act_observe_object(&u, "POS-ALPHA", unid_obj.id, sim.SOLAR_EPOCH + 600)
    testing.expect(t, r2.ok)
    rc := sim.act_classify_unidentified(&u, "POS-ALPHA", unid_obj.id, sim.SOLAR_EPOCH + 900)
    testing.expect(t, rc.ok)
    testing.expect(t, u.objects[unid_idx].kind != .Unidentified_Object)
    testing.expect_value(t, sim.universe_visible_name(&u, "POS-ALPHA", u.objects[unid_idx]), u.objects[unid_idx].designation)
}

@(test)
phase1_all_9_object_interaction_verbs :: proc(t: ^testing.T) {
    u := sim.universe_seed(99, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    now := sim.SOLAR_EPOCH + 1_200

    // 1. Satellite service
    sat, ok_sat := sim.universe_find_by_designation(&u, "SAT-0001")
    testing.expect(t, ok_sat)
    sat.health_pct = 45.0
    testing.expect(t, sim.act_service_satellite(&u, "POS-ALPHA", sat.id, now).ok)
    testing.expect(t, sat.health_pct == 100.0)

    // 2. Asteroid survey, mine & orbital redirect
    ast, ok_ast := sim.universe_find_by_designation(&u, "16-Psyche-B")
    testing.expect(t, ok_ast)
    old_a := ast.orbit.a_km
    testing.expect(t, sim.act_survey_asteroid(&u, "POS-ALPHA", ast.id, now).ok)
    testing.expect(t, sim.act_mine_asteroid(&u, "POS-ALPHA", ast.id, 12.0, now).ok)
    testing.expect(t, ast.mined_ore_kg > 1_000.0)
    testing.expect(t, sim.act_redirect_asteroid(&u, "POS-ALPHA", ast.id, 25.0, now).ok)
    testing.expect(t, math.abs(ast.orbit.a_km - old_a) > 100.0)

    // 3. Comet encounter prediction & sample collection
    comet_id: u64
    for obj in u.objects {
        if obj.kind == .Comet { comet_id = obj.id; break }
    }
    peri, dt_peri, ok_p := sim.act_predict_comet_encounter(&u, comet_id, now)
    testing.expect(t, ok_p && peri > 0 && dt_peri >= 0)
    testing.expect(t, sim.act_collect_comet_sample(&u, "POS-ALPHA", comet_id, now).ok)

    // 4. Space debris salvage
    deb_id: u64
    for obj in u.objects {
        if obj.kind == .Space_Debris { deb_id = obj.id; break }
    }
    testing.expect(t, sim.act_salvage_debris(&u, "POS-ALPHA", deb_id, now).ok)
    deb_ptr, _ := sim.universe_find_object(&u, deb_id)
    testing.expect(t, !deb_ptr.alive)

    // 5. Derelict investigate & repurpose into active owned relay
    der_id: u64
    for obj in u.objects {
        if obj.kind == .Derelict_Spacecraft { der_id = obj.id; break }
    }
    testing.expect(t, sim.act_investigate_derelict(&u, "POS-ALPHA", der_id, now).ok)
    testing.expect(t, sim.act_repurpose_derelict(&u, "POS-ALPHA", der_id, now).ok)
    der_ptr, _ := sim.universe_find_object(&u, der_id)
    testing.expect_value(t, der_ptr.kind, sim.Object_Kind.Player_Probe)
    testing.expect_value(t, der_ptr.owner_agency, "POS-ALPHA")
    testing.expect(t, der_ptr.is_relay)

    // 6. Space station construct, supply & expand
    stn_id, cres := sim.act_construct_station(&u, "POS-ALPHA", "STN-NEW-HUB",
        sim.Kepler_Elements{.Earth, 7_000.0, 0.001, 28.5 * sim.DEG2RAD, 0, 0, 0, now}, now)
    testing.expect(t, cres.ok)
    testing.expect(t, sim.act_supply_and_expand_station(&u, "POS-ALPHA", stn_id, "refinery", now).ok)
    stn_ptr, _ := sim.universe_find_object(&u, stn_id)
    testing.expect_value(t, stn_ptr.modules.refinery, 1)

    // 7. Other player's probe communicate & cooperate (with real light-time)
    rival_id: u64
    for obj in u.objects {
        if obj.kind == .Player_Probe && obj.owner_agency != "POS-ALPHA" { rival_id = obj.id; break }
    }
    comm := sim.act_communicate_and_cooperate(&u, "POS-ALPHA", rival_id, now)
    testing.expect(t, comm.ok && comm.light_time_s > 0.0)

    // 8. Natural moon mapping & infrastructure
    moon_ptr, ok_m := sim.universe_find_by_designation(&u, "Europa")
    testing.expect(t, ok_m)
    testing.expect(t, sim.act_explore_and_build_moon(&u, "POS-ALPHA", moon_ptr.id, true, now).ok)
    testing.expect_value(t, moon_ptr.infra_outposts, 1)
    testing.expect(t, moon_ptr.surface_mapped_pct >= 25.0)
}
