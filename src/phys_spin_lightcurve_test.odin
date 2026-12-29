package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
spin_rubble_pile_barrier_and_monolithic_pole_anchoring :: proc(t: ^testing.T) {
    // 1. Large rubble-pile asteroid (radius = 1000 m) must obey the 2.2-hour (7920 s) spin barrier.
    for id in u64(1)..=25 {
        p_large, tumb_large := sim.default_object_spin(id, .Asteroid, 1_000.0, .C_Carbonaceous)
        testing.expect(t, p_large >= sim.SPIN_BARRIER_S)
        testing.expect(t, !tumb_large)
    }

    p_rubble, tumb_rubble := sim.default_object_spin(101, .Asteroid, 1_000.0, .C_Carbonaceous)
    // Realistic carbonaceous rubble-pile mass (rho = 2200 kg/m^3)
    rubble_mass := (4.0 / 3.0) * math.PI * 1_000.0 * 1_000.0 * 1_000.0 * 2_200.0
    rubble_ast := sim.Space_Object{
        id            = 101,
        designation   = "AST-RUBBLE-1000",
        kind          = .Asteroid,
        mass_kg       = rubble_mass,
        radius_m      = 1_000.0,
        albedo        = 0.06,
        spectral      = .C_Carbonaceous,
        spin_period_s = p_rubble,
        is_tumbling   = tumb_rubble,
        alive         = true,
    }
    rubble_info := sim.analyze_object_spin(rubble_ast)
    testing.expect(t, rubble_info.period_s >= sim.SPIN_BARRIER_S)
    testing.expect(t, !rubble_info.equator_shedding)
    testing.expect(t, rubble_info.pole_anchor_safe)
    testing.expect(t, !rubble_info.is_fast_rotator)
    testing.expect(t, rubble_info.surface_gravity_g > rubble_info.equator_centrifugal_g)

    ok_eq_rubble, _ := sim.can_dock_or_mine_spin(rubble_ast, false)
    testing.expect(t, ok_eq_rubble)

    // 2. Small 40 m monolithic metallic/silicate rock spins wildly fast (< 7920 s) and sheds at equator.
    p_mono, tumb_mono := sim.default_object_spin(202, .Asteroid, 40.0, .M_Metallic)
    testing.expect(t, p_mono > 0.0 && p_mono < sim.SPIN_BARRIER_S)
    testing.expect(t, !tumb_mono)

    mono_mass := (4.0 / 3.0) * math.PI * 40.0 * 40.0 * 40.0 * 3_500.0
    mono_rock := sim.Space_Object{
        id            = 202,
        designation   = "AST-MONO-40",
        kind          = .Asteroid,
        mass_kg       = mono_mass,
        radius_m      = 40.0,
        albedo        = 0.22,
        spectral      = .M_Metallic,
        spin_period_s = p_mono,
        is_tumbling   = tumb_mono,
        alive         = true,
    }
    mono_info := sim.analyze_object_spin(mono_rock)
    testing.expect(t, mono_info.is_fast_rotator)
    testing.expect(t, mono_info.equator_shedding)
    testing.expect(t, mono_info.pole_anchor_safe)
    testing.expect(t, mono_info.equator_centrifugal_g > mono_info.surface_gravity_g)

    // Equatorial mining is blocked, whereas spin-pole anchoring is safe and allowed.
    ok_eq_mono, _ := sim.can_dock_or_mine_spin(mono_rock, false)
    testing.expect(t, !ok_eq_mono)
    ok_pole_mono, _ := sim.can_dock_or_mine_spin(mono_rock, true)
    testing.expect(t, ok_pole_mono)
}

@(test)
spin_tumbling_derelict_blocks_docking_until_detumbled :: proc(t: ^testing.T) {
    // Active satellite/station defaults are stabilized; derelict spacecraft defaults tumble (20..300 s).
    p_sat, tumb_sat := sim.default_object_spin(1, .Artificial_Satellite, 4.0, .A_Artificial_Alloy)
    testing.expect_value(t, p_sat, 0.0)
    testing.expect(t, !tumb_sat)

    p_stn, tumb_stn := sim.default_object_spin(2, .Space_Station, 55.0, .A_Artificial_Alloy)
    testing.expect_value(t, p_stn, 0.0)
    testing.expect(t, !tumb_stn)

    p_der, tumb_der := sim.default_object_spin(303, .Derelict_Spacecraft, 6.0, .A_Artificial_Alloy)
    testing.expect(t, p_der >= 20.0 && p_der <= 300.0)
    testing.expect(t, tumb_der)

    derelict := sim.Space_Object{
        id            = 303,
        designation   = "DER-POS-303",
        kind          = .Derelict_Spacecraft,
        mass_kg       = 2_400.0,
        radius_m      = 6.0,
        albedo        = 0.42,
        spectral      = .A_Artificial_Alloy,
        spin_period_s = p_der,
        is_tumbling   = tumb_der,
        alive         = true,
    }

    // Tumbling blocks docking both equatorially and at the pole.
    ok_before_eq, _ := sim.can_dock_or_mine_spin(derelict, false)
    ok_before_pole, _ := sim.can_dock_or_mine_spin(derelict, true)
    testing.expect(t, !ok_before_eq)
    testing.expect(t, !ok_before_pole)

    info := sim.analyze_object_spin(derelict)
    testing.expect(t, info.is_tumbling)
    testing.expect(t, info.detumble_dv_ms > 0.0)

    // Tug without enough delta-v fails safely without altering state.
    broke_tug := sim.Space_Object{
        id           = 900,
        designation  = "TUG-LOWDV",
        kind         = .Player_Probe,
        mass_kg      = 1_200.0,
        radius_m     = 2.5,
        dv_budget_ms = 0.05,
        alive        = true,
    }
    ok_fail, dv_fail, _ := sim.detumble_object(&broke_tug, &derelict, sim.SOLAR_EPOCH)
    testing.expect(t, !ok_fail)
    testing.expect_value(t, dv_fail, 0.0)
    testing.expect(t, derelict.is_tumbling)

    // Nominal servicing tug arrests the tumble and spends detumble_dv_ms.
    start_dv := info.detumble_dv_ms + 250.0
    tug := sim.Space_Object{
        id           = 901,
        designation  = "TUG-SERV-01",
        kind         = .Player_Probe,
        mass_kg      = 1_200.0,
        radius_m     = 2.5,
        dv_budget_ms = start_dv,
        alive        = true,
    }
    ok_detumble, dv_used, _ := sim.detumble_object(&tug, &derelict, sim.SOLAR_EPOCH + 600)
    testing.expect(t, ok_detumble)
    testing.expect(t, dv_used > 0.0)
    testing.expect(t, math.abs(dv_used - info.detumble_dv_ms) < 1e-9)
    testing.expect(t, math.abs(tug.dv_budget_ms - (start_dv - dv_used)) < 1e-9)
    testing.expect(t, !derelict.is_tumbling)
    testing.expect_value(t, derelict.spin_period_s, 0.0)

    // Docking now succeeds!
    ok_after, _ := sim.can_dock_or_mine_spin(derelict, false)
    testing.expect(t, ok_after)
}

@(test)
spin_lightcurve_forensics_curves :: proc(t: ^testing.T) {
    // 1. Stabilized satellite -> flat steady flux (amplitude_mag < 0.01).
    sat := sim.Space_Object{
        id            = 401,
        designation   = "SAT-STABLE",
        kind          = .Artificial_Satellite,
        mass_kg       = 1_500.0,
        radius_m      = 3.0,
        albedo        = 0.35,
        spectral      = .A_Artificial_Alloy,
        spin_period_s = 0.0,
        is_tumbling   = false,
        alive         = true,
    }
    lc_sat := sim.generate_lightcurve(sat, sim.SOLAR_EPOCH)
    testing.expect(t, lc_sat.amplitude_mag < 0.01)
    testing.expect_value(t, lc_sat.detected_period_s, 0.0)
    testing.expect(t, !lc_sat.is_tumbling_beat)
    for i in 1..<sim.LIGHTCURVE_SAMPLES {
        testing.expect(t, math.abs(lc_sat.flux[i] - lc_sat.flux[0]) < 1e-6)
    }

    // 2. Spinning asteroid -> oscillating double-peaked non-constant flux.
    ast := sim.Space_Object{
        id            = 402,
        designation   = "AST-SPIN",
        kind          = .Asteroid,
        mass_kg       = 4.0e11,
        radius_m      = 350.0,
        albedo        = 0.18,
        spectral      = .S_Silicaceous,
        spin_period_s = 10_800.0,
        is_tumbling   = false,
        alive         = true,
    }
    lc_ast := sim.generate_lightcurve(ast, sim.SOLAR_EPOCH)
    testing.expect(t, lc_ast.amplitude_mag > 0.05)
    testing.expect(t, lc_ast.detected_period_s > 0.0)
    testing.expect(t, !lc_ast.is_tumbling_beat)
    ast_min, ast_max := lc_ast.flux[0], lc_ast.flux[0]
    for f in lc_ast.flux {
        testing.expect(t, f > 0.0)
        if f < ast_min { ast_min = f }
        if f > ast_max { ast_max = f }
    }
    testing.expect(t, ast_max > ast_min)

    // 3. Tumbling derelict -> oscillating flux with solar-panel glints and nutation beat.
    der := sim.Space_Object{
        id            = 403,
        designation   = "DER-TUMBLE",
        kind          = .Derelict_Spacecraft,
        mass_kg       = 3_200.0,
        radius_m      = 7.0,
        albedo        = 0.42,
        spectral      = .A_Artificial_Alloy,
        spin_period_s = 75.0,
        is_tumbling   = true,
        alive         = true,
    }
    lc_der := sim.generate_lightcurve(der, sim.SOLAR_EPOCH)
    testing.expect(t, lc_der.amplitude_mag > 0.1)
    testing.expect(t, lc_der.detected_period_s > 0.0)
    testing.expect(t, lc_der.is_tumbling_beat)
    der_min, der_max := lc_der.flux[0], lc_der.flux[0]
    for f in lc_der.flux {
        testing.expect(t, f > 0.0)
        if f < der_min { der_min = f }
        if f > der_max { der_max = f }
    }
    testing.expect(t, der_max > der_min)
}
