package sim

import "core:math"

// =========================================================================
// IDEA #7: INVERSE-SQUARE SOLAR FLUX, 3D ECLIPSES, POWER & THERMAL/BATTERY
// =========================================================================

Power_Thermal_State :: struct {
    solar_flux_w_m2:  f64,
    in_eclipse:       bool,
    generated_w:      f64,
    load_w:           f64,
    net_w:            f64,
    eq_temp_k:        f64,
    thermal_overheat: bool,
    eclipse_fraction: f64,
}

// Inverse-square solar irradiance (W/m^2) at heliocentric position `helio_pos_km`.
// Clamped at the solar photosphere radius to avoid singularities near {0, 0, 0}.
solar_flux_at_pos :: proc(helio_pos_km: Vec3) -> f64 {
    r_km := max(v3_len(helio_pos_km), SOLAR_BODIES[.Sun].radius_km)
    r_au := r_km / AU_KM
    return SOLAR_FLUX_1AU_W_M2 / (r_au * r_au)
}

// Exact 3D cylindrical shadow test behind `parent` relative to the Sun at {0, 0, 0}.
// Returns true when `parent != .Sun` and the object lies on the anti-solar side of
// `parent` within perpendicular distance < SOLAR_BODIES[parent].radius_km.
is_in_planetary_eclipse_3d :: proc(obj_helio_km: Vec3, parent: Body_ID, now_s: i64) -> bool {
    if parent == .Sun { return false }
    body_r_km := SOLAR_BODIES[parent].radius_km
    if body_r_km <= 0.0 { return false }

    body_pos, _ := body_heliocentric_state(parent, now_s)
    body_dist := v3_len(body_pos)
    if body_dist < 1e-6 { return false }

    anti_sun_hat := v3_scale(body_pos, 1.0 / body_dist)
    rel := v3_sub(obj_helio_km, body_pos)
    along := v3_dot(rel, anti_sun_hat)
    if along <= 0.0 { return false }

    perp_vec := v3_sub(rel, v3_scale(anti_sun_hat, along))
    return v3_len(perp_vec) < body_r_km
}

// Analytical worst-case/average eclipse fraction of a bound orbit around a planet/moon.
// Returns asin(R / a) / pi in [0, 0.5], or 0 for heliocentric / unbound orbits.
orbit_eclipse_fraction :: proc(el: Kepler_Elements) -> f64 {
    if el.parent == .Sun || el.e >= 1.0 || el.a_km <= 0.0 { return 0.0 }
    body_r_km := SOLAR_BODIES[el.parent].radius_km
    if body_r_km <= 0.0 { return 0.0 }
    ratio := clamp(body_r_km / el.a_km, 0.0, 1.0)
    return math.asin(ratio) / math.PI
}

@(private="file")
is_powered_craft :: proc(obj: Space_Object) -> bool {
    if obj.power_w > 0.0 || obj.battery_cap_wh > 0.0 || obj.battery_wh > 0.0 {
        return true
    }
    switch obj.kind {
    case .Artificial_Satellite, .Player_Probe, .Space_Station:
        return true
    case .Derelict_Spacecraft:
        return obj.derelict_state == .Repurposed
    case .Asteroid, .Comet, .Space_Debris, .Unidentified_Object, .Natural_Moon:
        return false
    }
    return false
}

@(private="file")
effective_nominal_power_w :: proc(obj: Space_Object) -> f64 {
    if !is_powered_craft(obj) { return 0.0 }
    if obj.power_w > 0.0 { return obj.power_w }
    if obj.kind == .Space_Station {
        return 1_200.0 + f64(max(0, obj.modules.solar_array)) * 1_500.0
    }
    switch obj.power_source {
    case .Solar_Array:     return 600.0
    case .RTG_Nuclear:     return 400.0
    case .Fission_Reactor: return 5_000.0
    }
    return 600.0
}

@(private="file")
compute_load_w :: proc(obj: Space_Object, safe_mode: bool) -> f64 {
    if !is_powered_craft(obj) { return 0.0 }
    if safe_mode {
        return obj.kind == .Space_Station ? 50.0 : 15.0
    }

    base := obj.kind == .Space_Station ? 180.0 : 45.0
    inst := 0.0
    if .Optical_Imager    in obj.instruments { inst += 35.0 }
    if .Synthetic_Radar   in obj.instruments { inst += 180.0 }
    if .Mass_Spectrometer in obj.instruments { inst += 45.0 }
    if .Mining_Drill      in obj.instruments { inst += 240.0 }
    if .Servicing_Arm     in obj.instruments { inst += 90.0 }
    if .Sample_Capsule    in obj.instruments { inst += 15.0 }
    if .Deep_Relay_Dish   in obj.instruments {
        inst += 120.0
    } else if obj.is_relay {
        inst += 80.0
    }
    if obj.kind == .Space_Station {
        inst += f64(max(0, obj.modules.hab)) * 120.0
        inst += f64(max(0, obj.modules.comms_hub)) * 80.0
        inst += f64(max(0, obj.modules.lab)) * 150.0
        inst += f64(max(0, obj.modules.refinery)) * 220.0
        inst += f64(max(0, obj.modules.shipyard)) * 250.0
    }
    return base + inst
}

// Evaluates instantaneous solar flux, 3D eclipse state, power generation, load,
// and Stefan-Boltzmann radiative equilibrium temperature for `obj` at `now_s`.
evaluate_power_thermal :: proc(obj: Space_Object, now_s: i64) -> Power_Thermal_State {
    helio_pos, _ := kepler_heliocentric_state(obj.orbit, now_s)
    flux := solar_flux_at_pos(helio_pos)
    in_eclipse := is_in_planetary_eclipse_3d(helio_pos, obj.orbit.parent, now_s)
    ecl_frac := orbit_eclipse_fraction(obj.orbit)

    nominal_w := effective_nominal_power_w(obj)
    generated_w := 0.0
    if nominal_w > 0.0 {
        switch obj.power_source {
        case .Solar_Array:
            if !in_eclipse {
                generated_w = nominal_w * (flux / SOLAR_FLUX_1AU_W_M2)
            }
        case .RTG_Nuclear, .Fission_Reactor:
            generated_w = nominal_w
        }
    }

    load_w := compute_load_w(obj, obj.in_safe_mode)
    net_w := generated_w - load_w

    albedo := obj.albedo > 0.0 ? clamp(obj.albedo, 0.0, 0.98) : 0.35
    alpha := clamp(1.0 - albedo, 0.05, 0.98)
    eps := obj.area_m2 > 0.0 ? clamp(0.82 + 0.002 * obj.area_m2, 0.82, 0.95) : 0.85

    eff_flux := in_eclipse ? 0.0 : flux
    eq_temp_k := 2.7
    if eff_flux > 0.0 {
        t4 := (alpha * eff_flux) / (4.0 * eps * STEFAN_BOLTZMANN)
        eq_temp_k = max(2.7, math.pow(t4, 0.25))
    }

    radiator_bonus_k := min(180.0, max(0.0, obj.heat_shield_kg) * 0.75)
    if obj.area_m2 > 25.0 {
        radiator_bonus_k += min(60.0, (obj.area_m2 - 25.0) * 1.0)
    }
    max_safe_temp_k := 373.15 + radiator_bonus_k
    thermal_overheat := eq_temp_k > max_safe_temp_k

    return Power_Thermal_State{
        solar_flux_w_m2  = flux,
        in_eclipse       = in_eclipse,
        generated_w      = generated_w,
        load_w           = load_w,
        net_w            = net_w,
        eq_temp_k        = eq_temp_k,
        thermal_overheat = thermal_overheat,
        eclipse_fraction = ecl_frac,
    }
}

// Integrates spacecraft battery Wh over `dt_s`. Uses orbit-averaged sunlight fraction
// when `dt_s > 600` s so long offline jumps do not falsely sample a single eclipse instant.
// Enforces recoverable-first low-power safe mode and dormant depletion without deletion.
step_spacecraft_battery :: proc(obj: ^Space_Object, dt_s: f64, now_s: i64) -> (entered_safe_mode: bool, depleted: bool) {
    if obj == nil || !obj.alive || dt_s <= 0.0 || math.is_nan(dt_s) || math.is_inf(dt_s, 0) { return false, false }
    if !is_powered_craft(obj^) { return false, false }
    if obj.battery_cap_wh <= 0.0 && obj.battery_wh <= 0.0 { return false, false }

    cap := obj.battery_cap_wh > 0.0 ? obj.battery_cap_wh : obj.battery_wh
    st := evaluate_power_thermal(obj^, now_s)

    gen_w := st.generated_w
    if dt_s > 600.0 && obj.power_source == .Solar_Array {
        nominal_w := effective_nominal_power_w(obj^)
        sunlight_frac := clamp(1.0 - st.eclipse_fraction, 0.0, 1.0)
        gen_w = nominal_w * (st.solar_flux_w_m2 / SOLAR_FLUX_1AU_W_M2) * sunlight_frac
    }

    reserve_pct := obj.autonomy_cfg.min_battery_reserve_pct > 0.0 ? clamp(obj.autonomy_cfg.min_battery_reserve_pct, 1.0, 95.0) : 25.0
    reserve_wh := cap * (reserve_pct / 100.0)
    auto_safe := .Auto_Low_Power_Safe_Mode in obj.autonomy_rules

    remaining_s := dt_s
    if !obj.in_safe_mode && auto_safe {
        load_norm := compute_load_w(obj^, false)
        net_norm := gen_w - load_norm
        if obj.battery_wh <= reserve_wh {
            obj.in_safe_mode = true
            entered_safe_mode = true
        } else if net_norm < 0.0 {
            t_cross_s := ((obj.battery_wh - reserve_wh) / (-net_norm)) * 3600.0
            if t_cross_s < remaining_s {
                obj.battery_wh = reserve_wh
                remaining_s -= t_cross_s
                obj.in_safe_mode = true
                entered_safe_mode = true
            }
        }
    }

    active_load := compute_load_w(obj^, obj.in_safe_mode)
    net_w := gen_w - active_load
    obj.battery_wh += net_w * (remaining_s / 3600.0)

    if obj.battery_wh <= 0.0 {
        obj.battery_wh = 0.0
        depleted = true
        if !obj.in_safe_mode {
            obj.in_safe_mode = true
            entered_safe_mode = true
        }
    } else if obj.battery_wh > cap {
        obj.battery_wh = cap
    }

    return entered_safe_mode, depleted
}
