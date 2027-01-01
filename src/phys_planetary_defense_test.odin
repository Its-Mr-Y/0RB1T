package orbit

import "core:math"
import "core:testing"
import "sim"

@(test)
planetary_defense_dart_kinetic_impactor_and_conservation :: proc(t: ^testing.T) {
    defer free_all(context.temp_allocator)

    u := sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)

    now := sim.SOLAR_EPOCH + 86_400
    probe_init := spawn_test_probe(&u, "POS-ALPHA", "PROSPECTOR-1", .Sun, 2.38 * sim.AU_KM, now)
    probe_id := probe_init.id
    probe, ok_p := sim.universe_find_object(&u, probe_id)
    ast, ok_a := sim.universe_find_by_designation(&u, "AST-0001")
    testing.expect(t, ok_p && ok_a)

    // Configure DART-scale test scenario: 570 kg at 6.1 km/s into 4.3e9 kg S-type asteroid.
    probe.mass_kg = 570.0
    ast.mass_kg = 4.3e9
    ast.spectral = .S_Silicaceous
    ast.orbit = sim.Kepler_Elements{
        parent   = .Sun,
        a_km     = 1.05 * sim.AU_KM,
        e        = 0.12,
        i_rad    = 3.0 * sim.DEG2RAD,
        lan_rad  = 0.4,
        argp_rad = 1.1,
        m0_rad   = 0.2,
        epoch_s  = now,
    }
    old_period_s := sim.kepler_period_s(ast.orbit)

    dv_calc, beta_calc := sim.compute_kinetic_impactor_dv(570.0, 6.1, 4.3e9, .S_Silicaceous)
    testing.expect(t, math.abs(beta_calc - 3.6) < 0.01)
    testing.expect(t, dv_calc >= 0.001 && dv_calc <= 0.005) // ~2.91 mm/s, NOT 15 m/s!

    // Non-owner agency cannot expend another agency's spacecraft.
    unauth := sim.apply_kinetic_deflection(&u, "RIVAL-AGENCY", probe.id, ast.id, 6.1, now)
    testing.expect(t, !unauth.ok)
    testing.expect(t, probe.alive)

    // Authorized DART strike consumes impactor, shifts orbit via state_to_kepler, and emits event.
    res := sim.apply_kinetic_deflection(&u, "POS-ALPHA", probe.id, ast.id, 6.1, now)
    testing.expect(t, res.ok)
    testing.expect_value(t, res.method, sim.Deflection_Method.Kinetic_Impactor)
    testing.expect(t, res.beta_ejecta >= 3.0 && res.beta_ejecta <= 4.0)
    testing.expect(t, res.dv_applied_ms >= 0.001 && res.dv_applied_ms <= 0.005)
    testing.expect(t, res.impactor_consumed)
    testing.expect(t, !probe.alive)

    new_period_s := sim.kepler_period_s(ast.orbit)
    testing.expect(t, math.abs(res.period_change_s) > 1.0)
    testing.expect(t, math.abs((new_period_s - old_period_s) - res.period_change_s) < 1e-6)
    testing.expect(t, res.miss_shift_km_per_yr > 100.0)

    // Destroyed impactor cannot strike twice.
    repeat_res := sim.apply_kinetic_deflection(&u, "POS-ALPHA", probe.id, ast.id, 6.1, now + 60)
    testing.expect(t, !repeat_res.ok)

    has_pd_event := false
    for ev in u.events {
        if ev.kind == .Planetary_Defense && ev.object_id == ast.id {
            has_pd_event = true
            break
        }
    }
    testing.expect(t, has_pd_event)
}

@(test)
planetary_defense_mass_scaling_and_spectral_beta :: proc(t: ^testing.T) {
    // 100x heavier asteroid receives 1/100th the delta-v (strict linear momentum conservation).
    dv_light, beta_light := sim.compute_kinetic_impactor_dv(570.0, 6.1, 4.3e9, .S_Silicaceous)
    dv_heavy, beta_heavy := sim.compute_kinetic_impactor_dv(570.0, 6.1, 4.3e11, .S_Silicaceous)
    testing.expect(t, beta_light == beta_heavy)
    ratio := dv_heavy / dv_light
    testing.expect(t, math.abs(ratio - 0.01) < 1e-5)

    // Icy/rubble-pile bodies yield higher ejecta momentum beta than solid metallic bodies.
    beta_ice := sim.ejecta_momentum_beta(.I_Icy_Cometary)
    beta_s := sim.ejecta_momentum_beta(.S_Silicaceous)
    beta_c := sim.ejecta_momentum_beta(.C_Carbonaceous)
    beta_m := sim.ejecta_momentum_beta(.M_Metallic)

    testing.expect(t, beta_ice > beta_s)
    testing.expect(t, beta_s > beta_c)
    testing.expect(t, beta_c > beta_m)

    dv_icy, _ := sim.compute_kinetic_impactor_dv(600.0, 6.5, 1.0e10, .I_Icy_Cometary)
    dv_metal, _ := sim.compute_kinetic_impactor_dv(600.0, 6.5, 1.0e10, .M_Metallic)
    testing.expect(t, dv_icy > dv_metal * 2.0)
}

@(test)
planetary_defense_gravity_tractor_30_day_nudge :: proc(t: ^testing.T) {
    defer free_all(context.temp_allocator)

    now := sim.SOLAR_EPOCH + 10_000
    tractor := sim.Space_Object{
        id            = 9001,
        designation   = "TRACTOR-1",
        kind          = .Player_Probe,
        true_kind     = .Player_Probe,
        mass_kg       = 2_000.0,
        dry_mass_kg   = 1_500.0,
        propellant_kg = 500.0,
        propulsion    = .Hall_Ion_Drive,
        dv_budget_ms  = 2_500.0,
        alive         = true,
    }
    ast := sim.Space_Object{
        id          = 9002,
        designation = "NEA-TINY",
        kind        = .Asteroid,
        true_kind   = .Asteroid,
        mass_kg     = 5.0e8,
        radius_m    = 40.0,
        spectral    = .S_Silicaceous,
        orbit       = sim.Kepler_Elements{.Sun, 1.02 * sim.AU_KM, 0.08, 2.0 * sim.DEG2RAD, 0.1, 0.5, 1.0, now},
        alive       = true,
    }

    old_a := ast.orbit.a_km
    old_dv := tractor.dv_budget_ms
    old_prop := tractor.propellant_kg

    res := sim.apply_gravity_tractor_step(&tractor, &ast, 30.0 * sim.DAY_S, now)
    testing.expect(t, res.ok)
    testing.expect_value(t, res.method, sim.Deflection_Method.Gravity_Tractor)
    testing.expect(t, !res.impactor_consumed)
    testing.expect(t, tractor.alive)
    testing.expect(t, tractor.dv_budget_ms < old_dv)
    testing.expect(t, tractor.propellant_kg < old_prop)
    // Exact Newtonian gravity tractor: G * 2000 kg / (100 m)^2 * 30d ≈ 3.46e-5 m/s (~3.3 km/yr secular shift).
    testing.expect(t, res.dv_applied_ms > 1.0e-5 && res.dv_applied_ms < 1.0e-3)
    testing.expect(t, ast.orbit.a_km > old_a)
    testing.expect(t, res.period_change_s > 0.0)
    testing.expect(t, res.miss_shift_km_per_yr > 1.0)
}

@(test)
planetary_defense_earth_impact_hazard_assessment :: proc(t: ^testing.T) {
    now := sim.SOLAR_EPOCH + 86_400

    // Direct Earth-crossing 180m-radius NEA should score high on Torino scale and require impactors.
    earth_orbit := sim.SOLAR_BODIES[.Earth].orbit
    threat_ast := sim.Space_Object{
        id       = 9101,
        kind     = .Asteroid,
        mass_kg  = 2.0e10,
        radius_m = 180.0,
        spectral = .S_Silicaceous,
        orbit    = earth_orbit,
        alive    = true,
    }
    threat := sim.assess_earth_impact_hazard(threat_ast, now)
    testing.expect_value(t, threat.asteroid_id, u64(9101))
    testing.expect(t, threat.moid_earth_km < sim.SOLAR_BODIES[.Earth].radius_km)
    testing.expect(t, threat.hazard_rating >= 8 && threat.hazard_rating <= 10)
    testing.expect(t, threat.impactors_needed >= 1)

    // Distant Main Belt asteroid poses zero Earth impact hazard.
    safe_ast := sim.Space_Object{
        id       = 9102,
        kind     = .Asteroid,
        mass_kg  = 1.0e13,
        radius_m = 800.0,
        spectral = .C_Carbonaceous,
        orbit    = sim.Kepler_Elements{.Sun, 2.75 * sim.AU_KM, 0.06, 8.0 * sim.DEG2RAD, 0.5, 1.2, 0.3, now},
        alive    = true,
    }
    safe := sim.assess_earth_impact_hazard(safe_ast, now)
    testing.expect(t, safe.moid_earth_km > 100_000_000.0)
    testing.expect_value(t, safe.hazard_rating, 0)
    testing.expect_value(t, safe.impactors_needed, 0)
}
