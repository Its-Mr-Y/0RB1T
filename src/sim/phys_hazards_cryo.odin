package sim

import "core:math"

// =========================================================================
// RADIATION BELTS (EARTH VAN ALLEN & JOVIAN TORUS) & CRYOGENIC BOIL-OFF
// =========================================================================

@(private="file")
RAD_BACKGROUND_KRAD_DAY :: 0.0005

@(private="file")
RAD_DEFAULT_FAULT_KRAD :: 100.0

@(private="file")
RAD_MIN_HEALTH_PCT :: 25.0

@(private="file")
BASE_CRYO_BOILOFF_PCT_DAY :: 0.45

Radiation_Sample :: struct {
    body:                Body_ID,
    r_radii:             f64,
    unshielded_krad_day: f64,
    shielded_krad_day:   f64,
    in_belt:             bool,
    severe:              bool,
}

Boiloff_Result :: struct {
    kg_lost:          f64,
    dv_lost_ms:       f64,
    rate_pct_per_day: f64,
    empty:            bool,
}

@(private="file")
smoothstep :: proc(edge0, edge1, x: f64) -> f64 {
    if edge1 <= edge0 { return x >= edge1 ? 1.0 : 0.0 }
    t := clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)
}

@(private="file")
propulsion_isp_s :: proc(prop: Propulsion_Type) -> f64 {
    switch prop {
    case .Hydrazine_RCS:     return 230.0
    case .Biprop_Hypergolic: return 320.0
    case .Hall_Ion_Drive:    return 2800.0
    case .Nuclear_Thermal:   return 850.0
    }
    return 320.0
}

// Evaluates dipole L-shell radiation belt dose rate at timestamp `now_s`.
sample_radiation_belt :: proc(orbit: Kepler_Elements, rad_hardening: f64, now_s: i64) -> Radiation_Sample {
    b := SOLAR_BODIES[orbit.parent]
    pos_km, _ := kepler_to_state(orbit, now_s)
    r_km := v3_len(pos_km)
    if r_km <= 0.0 {
        r_km = max(kepler_periapsis_km(orbit), b.radius_km)
    }
    r_radii := b.radius_km > 0.0 ? r_km / b.radius_km : 0.0

    sin_lat := r_km > 1e-6 ? clamp(pos_km.z / r_km, -1.0, 1.0) : 0.0
    cos2_lat := clamp(1.0 - sin_lat * sin_lat, 0.0, 1.0)

    unshielded := RAD_BACKGROUND_KRAD_DAY
    in_belt := false

    if b.rad_peak_krad_day > 0.0 && b.rad_outer_r > b.rad_inner_r {
        if orbit.parent == .Earth {
            // Dual-peak Van Allen profile:
            // - Safe low LEO (< 1.15 Re) and GEO (> 6.6 Re) remain at low background.
            // - Inner proton belt peaks ~1.5-2.5 Re; outer electron belt peaks ~3.5-5.5 Re.
            if r_radii >= 1.15 && r_radii <= 6.6 {
                inner_dx := (r_radii - 2.0) / 0.42
                inner_bell := 0.88 * math.exp(-0.5 * inner_dx * inner_dx)

                outer_dx := (r_radii - 4.5) / 0.85
                outer_bell := 1.00 * math.exp(-0.5 * outer_dx * outer_dx)

                edge := smoothstep(1.15, 1.35, r_radii) * (1.0 - smoothstep(6.20, 6.60, r_radii))
                lat_factor := 0.30 + 0.70 * cos2_lat
                belt_dose := b.rad_peak_krad_day * max(inner_bell, outer_bell * 0.95 + inner_bell * 0.20) * edge * lat_factor
                unshielded += belt_dose
                in_belt = r_radii >= b.rad_inner_r && r_radii <= b.rad_outer_r
            } else if r_radii > 6.6 {
                // Outer magnetospheric electron tail background above GEO
                unshielded = 0.002
            }
        } else if orbit.parent == .Jupiter {
            // Jovian Io/Europa radiation torus peaking ~5-10 Rj (28 krad/day unshielded).
            if r_radii >= b.rad_inner_r && r_radii <= b.rad_outer_r {
                center := 7.2
                sigma := r_radii < center ? 2.4 : 4.2
                dx := (r_radii - center) / sigma
                core := math.exp(-0.5 * dx * dx)
                edge := smoothstep(b.rad_inner_r, b.rad_inner_r + 0.5, r_radii) * (1.0 - smoothstep(b.rad_outer_r - 1.5, b.rad_outer_r, r_radii))
                lat_factor := 0.25 + 0.75 * cos2_lat * cos2_lat
                unshielded += b.rad_peak_krad_day * core * edge * lat_factor
                in_belt = true
            }
        } else {
            // General dipole belt (e.g. Saturn)
            if r_radii >= b.rad_inner_r && r_radii <= b.rad_outer_r {
                center := 0.5 * (b.rad_inner_r + b.rad_outer_r)
                sigma := max(0.25 * (b.rad_outer_r - b.rad_inner_r), 0.25)
                dx := (r_radii - center) / sigma
                core := math.exp(-0.5 * dx * dx)
                edge := smoothstep(b.rad_inner_r, b.rad_inner_r + 0.3, r_radii) * (1.0 - smoothstep(b.rad_outer_r - 0.5, b.rad_outer_r, r_radii))
                lat_factor := 0.30 + 0.70 * cos2_lat
                unshielded += b.rad_peak_krad_day * core * edge * lat_factor
                in_belt = true
            }
        }
    }

    h := clamp(rad_hardening, 0.0, 0.90)
    shielded := unshielded * (1.0 - h)
    severe := shielded >= 1.0

    return Radiation_Sample{
        body                = orbit.parent,
        r_radii             = r_radii,
        unshielded_krad_day = unshielded,
        shielded_krad_day   = shielded,
        in_belt             = in_belt,
        severe              = severe,
    }
}

@(private="file")
orbit_avg_shielded_krad_day :: proc(orbit: Kepler_Elements, rad_hardening: f64, dt_s: f64, now_s: i64) -> f64 {
    if dt_s <= 3600.0 {
        return sample_radiation_belt(orbit, rad_hardening, now_s).shielded_krad_day
    }

    period := kepler_period_s(orbit)
    n_samples :: 48
    span := period > 0.0 && orbit.e < 1.0 ? period : dt_s

    sum := 0.0
    for k in 0..<n_samples {
        frac := (f64(k) + 0.5) / f64(n_samples)
        t_s := now_s + i64(math.round(frac * span))
        sum += sample_radiation_belt(orbit, rad_hardening, t_s).shielded_krad_day
    }
    return sum / f64(n_samples)
}

// Accumulates radiation dose over `dt_s` and enforces recoverable-first fault policy.
apply_radiation_exposure :: proc(obj: ^Space_Object, dt_s: f64, now_s: i64) -> (dose_added_krad: f64, triggered_fault: bool) {
    if obj == nil || !obj.alive || dt_s <= 0.0 || math.is_nan(dt_s) || math.is_inf(dt_s, 0) {
        return 0.0, false
    }

    rate_krad_day := orbit_avg_shielded_krad_day(obj.orbit, obj.rad_hardening, dt_s, now_s)
    dose_added_krad = rate_krad_day * (dt_s / DAY_S)
    obj.rad_dose_krad += dose_added_krad

    thresh_krad := obj.autonomy_cfg.max_rad_dose_krad > 0.0 ? obj.autonomy_cfg.max_rad_dose_krad : RAD_DEFAULT_FAULT_KRAD
    if obj.rad_dose_krad >= thresh_krad {
        was_fault := obj.rad_fault
        obj.rad_fault = true
        obj.in_safe_mode = true
        if !was_fault {
            triggered_fault = true
        }
        if obj.health_pct > RAD_MIN_HEALTH_PCT {
            dmg := max(triggered_fault ? 12.0 : 0.0, dose_added_krad * 0.25)
            obj.health_pct = max(RAD_MIN_HEALTH_PCT, obj.health_pct - dmg)
        }
    }

    return dose_added_krad, triggered_fault
}

// Applies solar-flux-scaled cryogenic propellant boil-off and updates remaining delta-v.
apply_cryo_boiloff :: proc(obj: ^Space_Object, dt_s: f64, now_s: i64) -> Boiloff_Result {
    if obj == nil || !obj.alive || dt_s <= 0.0 || math.is_nan(dt_s) || math.is_inf(dt_s, 0) {
        return Boiloff_Result{empty = (obj != nil && obj.propellant_kg <= 0.0)}
    }
    if obj.propellant_kg <= 0.0 {
        return Boiloff_Result{empty = true}
    }
    is_cryo := obj.cryo_propellant || obj.propulsion == .Nuclear_Thermal
    if !is_cryo {
        return Boiloff_Result{}
    }

    helio_pos, _ := kepler_heliocentric_state(obj.orbit, now_s)
    r_sun_km := v3_len(helio_pos)
    if r_sun_km < SOLAR_BODIES[.Sun].radius_km {
        r_sun_km = SOLAR_BODIES[.Sun].radius_km
    }
    r_au := r_sun_km / AU_KM
    flux := SOLAR_FLUX_1AU_W_M2 / (r_au * r_au)

    rate_pct_per_day := BASE_CRYO_BOILOFF_PCT_DAY * math.sqrt(flux / SOLAR_FLUX_1AU_W_M2)
    days := dt_s / DAY_S
    frac_per_day := rate_pct_per_day / 100.0

    old_prop := obj.propellant_kg
    new_prop := old_prop * math.exp(-frac_per_day * days)
    if new_prop < 1e-4 {
        new_prop = 0.0
    }
    kg_lost := max(0.0, old_prop - new_prop)
    obj.propellant_kg = new_prop

    dry_kg := obj.dry_mass_kg
    if dry_kg <= 0.0 {
        if obj.mass_kg > old_prop {
            dry_kg = obj.mass_kg - old_prop
        } else {
            dry_kg = max(500.0, obj.mass_kg)
        }
    }

    isp := propulsion_isp_s(obj.propulsion)
    old_dv := tsiolkovsky_dv_ms(isp, dry_kg + old_prop, dry_kg)
    new_dv := tsiolkovsky_dv_ms(isp, dry_kg + new_prop, dry_kg)
    dv_lost := max(0.0, old_dv - new_dv)

    obj.dv_budget_ms = new_dv
    if obj.mass_kg > 0.0 || obj.dry_mass_kg > 0.0 {
        obj.mass_kg = dry_kg + new_prop
    }

    return Boiloff_Result{
        kg_lost          = kg_lost,
        dv_lost_ms       = dv_lost,
        rate_pct_per_day = rate_pct_per_day,
        empty            = new_prop <= 0.0,
    }
}
