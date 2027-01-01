package orbit

import "core:math"
import "core:testing"
import "sim"

@(test)
autonomy_low_battery_safe_mode_and_recovery :: proc(t: ^testing.T) {
    weather := sim.default_space_weather(sim.SOLAR_EPOCH)
    now := sim.SOLAR_EPOCH + 3_600

    // When .Auto_Low_Power_Safe_Mode is NOT armed, low battery must NOT enter safe mode.
    unarmed := sim.Space_Object{
        id             = 101,
        kind           = .Player_Probe,
        orbit          = {.Earth, 7_100.0, 0.002, 51.6 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH},
        battery_wh     = 10.0,
        battery_cap_wh = 100.0,
        autonomy_cfg   = sim.default_autonomy_config(),
        autonomy_rules = {},
        alive          = true,
    }
    d_unarmed := sim.evaluate_probe_autonomy(&unarmed, nil, weather, now)
    testing.expect_value(t, d_unarmed.action, sim.Autonomy_Action_Kind.None)
    testing.expect(t, !d_unarmed.triggered)
    testing.expect(t, !unarmed.in_safe_mode)

    // Arm .Auto_Low_Power_Safe_Mode -> 15% battery (< 25%) triggers .Enter_Safe_Mode.
    probe := unarmed
    probe.autonomy_rules = {.Auto_Low_Power_Safe_Mode}
    probe.battery_wh = 15.0
    d_enter := sim.evaluate_probe_autonomy(&probe, nil, weather, now)
    testing.expect_value(t, d_enter.action, sim.Autonomy_Action_Kind.Enter_Safe_Mode)
    testing.expect(t, d_enter.triggered)
    testing.expect(t, probe.in_safe_mode)

    // Partial recharge (55% <= 70%) stays in safe mode without re-triggering.
    probe.battery_wh = 55.0
    d_hold := sim.evaluate_probe_autonomy(&probe, nil, weather, now + 600)
    testing.expect_value(t, d_hold.action, sim.Autonomy_Action_Kind.None)
    testing.expect(t, probe.in_safe_mode)

    // Full recharge (82% > 70%) with no rad_fault recovers cleanly via .Exit_Safe_Mode.
    probe.battery_wh = 82.0
    d_exit := sim.evaluate_probe_autonomy(&probe, nil, weather, now + 1_200)
    testing.expect_value(t, d_exit.action, sim.Autonomy_Action_Kind.Exit_Safe_Mode)
    testing.expect(t, d_exit.triggered)
    testing.expect(t, !probe.in_safe_mode)
}

@(test)
autonomy_conjunction_evasion_respects_pc_threshold :: proc(t: ^testing.T) {
    weather := sim.default_space_weather(sim.SOLAR_EPOCH)
    now := sim.SOLAR_EPOCH + 1_800

    probe := sim.Space_Object{
        id             = 202,
        kind           = .Player_Probe,
        orbit          = {.Earth, 7_050.0, 0.001, 51.6 * sim.DEG2RAD, 0.2, 0.3, 0.4, sim.SOLAR_EPOCH},
        dv_budget_ms   = 400.0,
        autonomy_cfg   = sim.default_autonomy_config(), // conjunction_pc_thresh = 1e-4, max_evasion_dv_ms = 25.0
        autonomy_rules = {.Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode},
        alive          = true,
    }

    // Low-Pc warning below 1e-4 threshold must NOT waste fuel or alter orbit.
    low_pc := []sim.Conjunction_Warning{
        {obj_a = probe.id, obj_b = 9999, tca_s = now + 900, miss_km = 3.2, rel_v_kms = 11.4, pc = 2.0e-5, sigma_km = 1.5},
    }
    a_before := probe.orbit.a_km
    dv_before := probe.dv_budget_ms
    d_low := sim.evaluate_probe_autonomy(&probe, low_pc, weather, now)
    testing.expect_value(t, d_low.action, sim.Autonomy_Action_Kind.None)
    testing.expect(t, !d_low.triggered)
    testing.expect_value(t, d_low.dv_spent_ms, 0.0)
    testing.expect_value(t, probe.dv_budget_ms, dv_before)
    testing.expect_value(t, probe.orbit.a_km, a_before)

    // High-Pc warning (>= 1e-4) triggers .Evade_Conjunction, spends delta-v, and alters orbit via state_to_kepler.
    high_pc := []sim.Conjunction_Warning{
        {obj_a = probe.id, obj_b = 9999, tca_s = now + 900, miss_km = 0.8, rel_v_kms = 13.8, pc = 3.5e-3, sigma_km = 0.4},
    }
    d_high := sim.evaluate_probe_autonomy(&probe, high_pc, weather, now)
    testing.expect_value(t, d_high.action, sim.Autonomy_Action_Kind.Evade_Conjunction)
    testing.expect(t, d_high.triggered)
    testing.expect(t, d_high.dv_spent_ms > 0.0 && d_high.dv_spent_ms <= probe.autonomy_cfg.max_evasion_dv_ms)
    testing.expect(t, math.abs((dv_before - probe.dv_budget_ms) - d_high.dv_spent_ms) < 1e-6)
    testing.expect(t, math.abs(probe.orbit.a_km - a_before) > 1.0)
}

@(test)
autonomy_low_altitude_station_reboost :: proc(t: ^testing.T) {
    weather := sim.default_space_weather(sim.SOLAR_EPOCH)
    weather.storm_active = true
    weather.drag_multiplier = 4.2
    now := sim.SOLAR_EPOCH + 7_200

    earth_r := sim.SOLAR_BODIES[.Earth].radius_km
    stn := sim.Space_Object{
        id           = 303,
        kind         = .Space_Station,
        orbit        = {.Earth, earth_r + 335.0, 0.002, 51.6 * sim.DEG2RAD, 0.1, 0.0, 0.5, sim.SOLAR_EPOCH},
        mass_kg      = 320_000.0,
        dv_budget_ms = 180.0,
        autonomy_cfg = sim.default_autonomy_config(), // auto_reboost_alt_km = 360.0
        alive        = true,
    }

    old_peri_alt := sim.kepler_periapsis_km(stn.orbit) - earth_r
    testing.expect(t, old_peri_alt < 350.0)

    d := sim.evaluate_probe_autonomy(&stn, nil, weather, now)
    testing.expect_value(t, d.action, sim.Autonomy_Action_Kind.Station_Reboost)
    testing.expect(t, d.triggered)
    testing.expect(t, d.dv_spent_ms > 0.0)
    testing.expect(t, stn.dv_budget_ms < 180.0)

    new_peri_alt := sim.kepler_periapsis_km(stn.orbit) - earth_r
    testing.expect(t, new_peri_alt > stn.autonomy_cfg.auto_reboost_alt_km)

    // Subsequent pass at safe altitude must not burn more propellant.
    dv_after := stn.dv_budget_ms
    d_next := sim.evaluate_probe_autonomy(&stn, nil, weather, now + 600)
    testing.expect_value(t, d_next.action, sim.Autonomy_Action_Kind.None)
    testing.expect_value(t, stn.dv_budget_ms, dv_after)
}

@(test)
forecast_offline_risks_flags_capture_deficit_and_jupiter_solar :: proc(t: ^testing.T) {
    u := sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    es := sim.emergent_init()
    defer sim.emergent_destroy(&es)

    // Arm safe-mode on existing station so baseline is clean except our test hazards.
    stn, ok_s := sim.universe_find_by_designation(&u, "STN-ORBITAL-1")
    testing.expect(t, ok_s)
    stn.autonomy_rules = {.Auto_Low_Power_Safe_Mode}

    // Hazard 1: Probe with an active transfer capture delta-v deficit.
    wren := spawn_test_probe(&u, "POS-ALPHA", "WREN-01", .Earth, 6_980.0, u.now_s)
    wren_id := wren.id
    wren.autonomy_rules = {.Auto_Low_Power_Safe_Mode, .Auto_Evade_Conjunction}
    wren.dv_budget_ms = 2_000.0
    _, ok_tr, _ := sim.schedule_probe_transfer(
        &u, &es, "POS-ALPHA", wren_id, .Mars, 0, u.now_s,
        20 * 86_400, 1_100.0, 900.0,
        {.Auto_Capture_Burn},
    )
    testing.expect(t, ok_tr)
    // Drain propellant mid-flight below the 900 m/s capture burn requirement.
    wren.dv_budget_ms = 140.0

    // Hazard 2: Solar-array craft placed at Jupiter (~5.2 AU, inside Jovian radiation belt).
    prospector := spawn_test_probe(&u, "POS-ALPHA", "PROSPECTOR-1", .Jupiter, 720_000.0, u.now_s)
    prospector_id := prospector.id
    prospector.power_source = .Solar_Array
    prospector.rad_hardening = 0.0
    prospector.autonomy_rules = {.Auto_Low_Power_Safe_Mode}
    prospector.orbit = sim.Kepler_Elements{.Jupiter, 720_000.0, 0.01, 2.0 * sim.DEG2RAD, 0.0, 0.0, 0.0, u.now_s}

    report := sim.forecast_offline_risks(&u, &es, "POS-ALPHA", 24.0)
    testing.expect(t, !report.safe_to_commit)
    testing.expect(t, report.max_severity >= sim.Risk_Severity.Warning)
    testing.expect(t, report.count >= 2)

    saw_capture_risk := false
    saw_jupiter_solar_risk := false
    for i in 0..<report.count {
        item := report.items[i]
        if item.object_id == wren_id && item.category == "CAPTURE_DV_SHORTFALL" && item.severity >= sim.Risk_Severity.Warning {
            saw_capture_risk = true
        }
        if item.object_id == prospector_id && item.category == "SOLAR_POWER_STARVATION" && item.severity >= sim.Risk_Severity.Warning {
            saw_jupiter_solar_risk = true
        }
    }
    testing.expect(t, saw_capture_risk)
    testing.expect(t, saw_jupiter_solar_risk)
}
