package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
space_weather_solar_cycle_and_180_day_cme_schedule :: proc(t: ^testing.T) {
    // 1. Verify smooth 11-year Schwabe solar cycle spans ~75 (min) to ~210 (max).
    min_f107: f64 = 1e9
    max_f107: f64 = -1e9
    cycle_days := 11 * 365 + 3
    for d := 0; d <= cycle_days; d += 30 {
        f := sim.solar_cycle_f107(sim.SOLAR_EPOCH + i64(d) * i64(sim.DAY_S))
        testing.expect(t, !math.is_nan(f) && !math.is_inf(f, 0))
        if f < min_f107 { min_f107 = f }
        if f > max_f107 { max_f107 = f }
    }
    testing.expect(t, min_f107 >= 74.9 && min_f107 <= 78.0)
    testing.expect(t, max_f107 >= 207.0 && max_f107 <= 210.1)

    // 2. Step 180 days across 6-hour intervals and verify CME storms trigger and recover cleanly.
    seed :: u64(0x50ACE_009)
    w := sim.default_space_weather(sim.SOLAR_EPOCH)
    step_s :: i64(6 * 3600)
    total_steps :: 180 * 4

    storms_started := 0
    saw_active_peak := false
    saw_quiet_recovery := false
    prev_storm_end_s := i64(0)

    for i := 0; i < total_steps; i += 1 {
        t0 := sim.SOLAR_EPOCH + i64(i) * step_s
        t1 := t0 + step_s
        started, summary := sim.advance_space_weather(&w, seed, t0, t1)

        if started {
            storms_started += 1
            testing.expect(t, len(summary) > 0)
        }
        if w.storm_active {
            testing.expect(t, w.drag_multiplier > 2.0)
            testing.expect(t, w.kp_index >= 6.0)
            testing.expect(t, w.rf_attenuation_db >= 4.0)
            saw_active_peak = true
            prev_storm_end_s = w.storm_end_s
        } else if saw_active_peak && t1 >= prev_storm_end_s {
            testing.expect(t, w.drag_multiplier == 1.0)
            testing.expect(t, w.kp_index == 2.0)
            testing.expect(t, w.rf_attenuation_db == 0.0)
            testing.expect(t, w.f107_sfu >= 74.9 && w.f107_sfu <= 210.1)
            saw_quiet_recovery = true
        }
    }

    testing.expect(t, storms_started >= 1)
    testing.expect(t, saw_active_peak)
    testing.expect(t, saw_quiet_recovery)

    // 3. Verify explicit transition past storm_end_s clears an active storm cleanly.
    w2 := sim.default_space_weather(sim.SOLAR_EPOCH)
    t_cur := sim.SOLAR_EPOCH
    for !w2.storm_active && t_cur < sim.SOLAR_EPOCH + 180 * i64(sim.DAY_S) {
        sim.advance_space_weather(&w2, seed, t_cur, t_cur + step_s)
        t_cur += step_s
    }
    testing.expect(t, w2.storm_active)
    end_s := w2.storm_end_s
    sim.advance_space_weather(&w2, seed, t_cur, end_s + 60)
    testing.expect(t, !w2.storm_active)
    testing.expect(t, w2.drag_multiplier == 1.0)
    testing.expect(t, w2.kp_index == 2.0)
    testing.expect(t, w2.rf_attenuation_db == 0.0)
}

@(test)
space_weather_leo_350km_vs_800km_and_cme_storm_drag :: proc(t: ^testing.T) {
    earth_r := sim.SOLAR_BODIES[.Earth].radius_km

    debris_350 := sim.Space_Object{
        id      = 1,
        kind    = .Space_Debris,
        orbit   = sim.Kepler_Elements{.Earth, earth_r + 350.0, 0.004, 51.6 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH},
        mass_kg = 15.0,
        area_m2 = 0.6,
        cd      = 2.2,
        alive   = true,
    }
    sat_800 := sim.Space_Object{
        id      = 2,
        kind    = .Artificial_Satellite,
        orbit   = sim.Kepler_Elements{.Earth, earth_r + 800.0, 0.004, 98.6 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH},
        mass_kg = 400.0,
        area_m2 = 3.5,
        cd      = 2.2,
        alive   = true,
    }

    // Quiet 10-day decay: 350 km debris decays orders of magnitude faster than 800 km satellite.
    res_350 := sim.apply_atmospheric_drag(&debris_350, 10.0 * sim.DAY_S, 1.0)
    res_800 := sim.apply_atmospheric_drag(&sat_800, 10.0 * sim.DAY_S, 1.0)

    testing.expect(t, res_350.da_km < 0.0)
    testing.expect(t, res_800.da_km < 0.0)
    testing.expect(t, res_350.de <= 0.0)
    testing.expect(t, math.abs(res_350.da_km) > math.abs(res_800.da_km) * 100.0)

    // Quiet vs 4x CME storm at 350 km over 3 days.
    debris_quiet := sim.Space_Object{
        id      = 3,
        kind    = .Space_Debris,
        orbit   = sim.Kepler_Elements{.Earth, earth_r + 350.0, 0.002, 51.6 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH},
        mass_kg = 15.0,
        area_m2 = 0.6,
        cd      = 2.2,
        alive   = true,
    }
    debris_storm := debris_quiet
    debris_storm.id = 4

    q_res := sim.apply_atmospheric_drag(&debris_quiet, 3.0 * sim.DAY_S, 1.0)
    s_res := sim.apply_atmospheric_drag(&debris_storm, 3.0 * sim.DAY_S, 4.0)

    testing.expect(t, q_res.da_km < 0.0)
    testing.expect(t, s_res.da_km < 0.0)
    testing.expect(t, math.abs(s_res.da_km) > math.abs(q_res.da_km) * 3.0)

    // Lifetime comparison: 350 km << 800 km, and 4x storm < quiet.
    life_350_quiet := sim.estimate_orbital_lifetime_days(
        sim.Kepler_Elements{.Earth, earth_r + 350.0, 0.002, 0.9, 0, 0, 0, sim.SOLAR_EPOCH},
        15.0, 0.6, 2.2, 1.0,
    )
    life_350_storm := sim.estimate_orbital_lifetime_days(
        sim.Kepler_Elements{.Earth, earth_r + 350.0, 0.002, 0.9, 0, 0, 0, sim.SOLAR_EPOCH},
        15.0, 0.6, 2.2, 4.0,
    )
    life_800_quiet := sim.estimate_orbital_lifetime_days(
        sim.Kepler_Elements{.Earth, earth_r + 800.0, 0.002, 1.7, 0, 0, 0, sim.SOLAR_EPOCH},
        400.0, 3.5, 2.2, 1.0,
    )
    testing.expect(t, life_350_storm < life_350_quiet)
    testing.expect(t, life_350_quiet * 100.0 < life_800_quiet)
}

@(test)
space_weather_ballistic_area_to_mass_debris_vs_station :: proc(t: ^testing.T) {
    earth_r := sim.SOLAR_BODIES[.Earth].radius_km
    orbit_400 := sim.Kepler_Elements{.Earth, earth_r + 400.0, 0.005, 51.6 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}

    light_debris := sim.Space_Object{
        id       = 10,
        kind     = .Space_Debris,
        orbit    = orbit_400,
        mass_kg  = 2.0,
        radius_m = 0.6, // fallback area = pi * 0.6^2 = 1.13 m^2, fallback cd = 2.2 -> A/m = 0.565 m^2/kg
        alive    = true,
    }
    heavy_station := sim.Space_Object{
        id       = 11,
        kind     = .Space_Station,
        orbit    = orbit_400,
        mass_kg  = 420_000.0,
        radius_m = 55.0,
        area_m2  = 1_500.0, // A/m = 0.00357 m^2/kg
        cd       = 2.2,
        alive    = true,
    }

    res_frag := sim.apply_atmospheric_drag(&light_debris, 10.0 * sim.DAY_S, 1.0)
    res_stn := sim.apply_atmospheric_drag(&heavy_station, 10.0 * sim.DAY_S, 1.0)

    testing.expect(t, res_frag.da_km < 0.0)
    testing.expect(t, res_stn.da_km < 0.0)
    testing.expect(t, math.abs(res_frag.da_km) > math.abs(res_stn.da_km) * 50.0)
    testing.expect(t, res_stn.reboost_dv_needed_ms > 0.0)
    testing.expect(t, !res_stn.reentered)

    life_frag := sim.estimate_orbital_lifetime_days(orbit_400, 2.0, 1.13, 2.2, 1.0)
    life_stn := sim.estimate_orbital_lifetime_days(orbit_400, 420_000.0, 1_500.0, 2.2, 1.0)
    testing.expect(t, life_frag * 50.0 < life_stn)
}

@(test)
space_weather_very_low_orbit_reentry_and_numerical_safety :: proc(t: ^testing.T) {
    earth_r := sim.SOLAR_BODIES[.Earth].radius_km

    // Sub-160 km Earth LEO decaying step-by-step until reentry with zero NaNs/Infs.
    low_sat := sim.Space_Object{
        id       = 20,
        kind     = .Artificial_Satellite,
        orbit    = sim.Kepler_Elements{.Earth, earth_r + 152.0, 0.002, 28.5 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH},
        mass_kg  = 250.0,
        radius_m = 1.4,
        alive    = true,
    }

    reentered := false
    final_res: sim.Drag_Decay_Result
    for _ in 0..<20 {
        res := sim.apply_atmospheric_drag(&low_sat, 1.0 * sim.DAY_S, 1.0)
        testing.expect(t, !math.is_nan(res.da_km) && !math.is_inf(res.da_km, 0))
        testing.expect(t, !math.is_nan(res.de) && !math.is_inf(res.de, 0))
        testing.expect(t, !math.is_nan(res.reboost_dv_needed_ms) && !math.is_inf(res.reboost_dv_needed_ms, 0))
        testing.expect(t, !math.is_nan(res.new_peri_alt_km) && !math.is_inf(res.new_peri_alt_km, 0))
        testing.expect(t, !math.is_nan(low_sat.orbit.a_km) && !math.is_inf(low_sat.orbit.a_km, 0))
        testing.expect(t, !math.is_nan(low_sat.orbit.e) && !math.is_inf(low_sat.orbit.e, 0))
        if res.reentered {
            reentered = true
            final_res = res
            break
        }
    }
    testing.expect(t, reentered)
    testing.expect(t, !low_sat.alive)
    testing.expect(t, final_res.new_peri_alt_km <= 135.0)

    // Large single-step reentry at <160 km also completes cleanly with zero NaNs/Infs.
    low_sat_jump := sim.Space_Object{
        id       = 21,
        kind     = .Space_Debris,
        orbit    = sim.Kepler_Elements{.Earth, earth_r + 148.0, 0.001, 28.5 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH},
        mass_kg  = 50.0,
        radius_m = 1.0,
        alive    = true,
    }
    jump_res := sim.apply_atmospheric_drag(&low_sat_jump, 30.0 * sim.DAY_S, 2.0)
    testing.expect(t, jump_res.reentered)
    testing.expect(t, !low_sat_jump.alive)
    testing.expect(t, !math.is_nan(jump_res.da_km) && !math.is_inf(jump_res.da_km, 0))
    testing.expect(t, !math.is_nan(jump_res.reboost_dv_needed_ms) && !math.is_inf(jump_res.reboost_dv_needed_ms, 0))
    testing.expect(t, !math.is_nan(jump_res.new_peri_alt_km) && !math.is_inf(jump_res.new_peri_alt_km, 0))

    // Mars low orbit reentry (~80 km threshold) and airless Moon (no drag).
    mars_r := sim.SOLAR_BODIES[.Mars].radius_km
    mars_orbiter := sim.Space_Object{
        id      = 22,
        kind    = .Player_Probe,
        orbit   = sim.Kepler_Elements{.Mars, mars_r + 92.0, 0.001, 0.5, 0, 0, 0, sim.SOLAR_EPOCH},
        mass_kg = 120.0,
        area_m2 = 4.0,
        cd      = 2.2,
        alive   = true,
    }
    mars_res := sim.apply_atmospheric_drag(&mars_orbiter, 10.0 * sim.DAY_S, 1.0)
    testing.expect(t, mars_res.reentered)
    testing.expect(t, mars_res.new_peri_alt_km <= 80.0)

    moon_r := sim.SOLAR_BODIES[.Moon].radius_km
    lunar_orbiter := sim.Space_Object{
        id      = 23,
        kind    = .Player_Probe,
        orbit   = sim.Kepler_Elements{.Moon, moon_r + 50.0, 0.001, 0.5, 0, 0, 0, sim.SOLAR_EPOCH},
        mass_kg = 120.0,
        area_m2 = 4.0,
        cd      = 2.2,
        alive   = true,
    }
    moon_res := sim.apply_atmospheric_drag(&lunar_orbiter, 30.0 * sim.DAY_S, 4.0)
    testing.expect(t, !moon_res.reentered)
    testing.expect(t, moon_res.da_km == 0.0)
}
