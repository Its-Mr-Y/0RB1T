package sim

import "core:fmt"
import "core:math"

// =========================================================================
// SPACE WEATHER, SOLAR STORMS (CMEs) & CONTINUOUS ATMOSPHERIC DRAG DECAY
// =========================================================================

SCHWABE_CYCLE_S :: 11.0 * 365.25 * DAY_S

Drag_Decay_Result :: struct {
    da_km:                f64,
    de:                   f64,
    reentered:            bool,
    reboost_dv_needed_ms: f64,
    new_peri_alt_km:      f64,
    integration_capped:   bool,
}

// Smooth 11-year Schwabe solar cycle modulating baseline F10.7 solar flux
// between ~75 sfu (solar minimum) and ~210 sfu (solar maximum).
solar_cycle_f107 :: proc(now_s: i64) -> f64 {
    phase := (2.0 * math.PI * f64(now_s - SOLAR_EPOCH)) / SCHWABE_CYCLE_S + 0.4
    return 142.5 + 67.5 * math.sin(phase)
}

// Deterministic CME storm scheduler (~every 25-55 days during active cycle, lasting 24-72 hours).
// Updates f107_sfu, kp_index, drag_multiplier, and rf_attenuation_db on `w`.
// Returns static or temp-allocated summary string (zero heap leaks).
advance_space_weather :: proc(w: ^Space_Weather_State, seed: u64, start_s, target_s: i64) -> (new_storm_started: bool, storm_summary: string) {
    if w == nil {
        return false, ""
    }
    if target_s < start_s {
        if !w.storm_active {
            w.f107_sfu = solar_cycle_f107(target_s)
            w.kp_index = 2.0
            w.storm_severity = 0.0
            w.drag_multiplier = 1.0
            w.rf_attenuation_db = 0.0
        }
        return false, ""
    }

    was_active := w.storm_active

    if w.storm_active && target_s >= w.storm_end_s {
        w.storm_active = false
        w.storm_severity = 0.0
    }

    if w.next_storm_check_s <= 0 {
        u0 := sw_unit_f64(seed ~ u64(start_s), 1)
        w.next_storm_check_s = start_s + i64((15.0 + 20.0 * u0) * DAY_S)
    }

    // Fast-forward over multi-decade jumps while preserving deterministic schedule cadence.
    max_window_s := i64(200.0 * 365.25 * DAY_S)
    if target_s - w.next_storm_check_s > max_window_s {
        skip_cycles := (target_s - w.next_storm_check_s - max_window_s) / i64(40.0 * DAY_S)
        w.next_storm_check_s += skip_cycles * i64(40.0 * DAY_S)
        w.storm_active = false
        w.storm_severity = 0.0
    }

    last_storm_sev := w.storm_severity
    last_storm_dur_h := 0.0
    last_storm_start_s := i64(0)

    for _ in 0..<4096 {
        if w.next_storm_check_s > target_s {
            break
        }
        check_s := w.next_storm_check_s
        base_f107_at_check := solar_cycle_f107(check_s)
        cycle_norm := clamp((base_f107_at_check - 75.0) / (210.0 - 75.0), 0.0, 1.0)

        u_dur  := sw_unit_f64(seed ~ u64(check_s), 101)
        u_sev  := sw_unit_f64(seed ~ u64(check_s), 202)
        u_next := sw_unit_f64(seed ~ u64(check_s), 303)

        // CME duration: 24..72 hours.
        dur_h := 24.0 + 48.0 * u_dur
        dur_s := i64(dur_h * 3600.0)
        storm_end := check_s + dur_s

        // Storm severity in [0.25, 1.0], weighted higher near solar maximum.
        sev := clamp(0.25 + (0.50 + 0.25 * cycle_norm) * u_sev, 0.25, 1.0)

        // Next CME check in 25..55 days (faster cadence at solar maximum).
        max_gap_days := 55.0 - 15.0 * cycle_norm
        gap_days := 25.0 + (max_gap_days - 25.0) * u_next
        w.next_storm_check_s = check_s + i64(gap_days * DAY_S)

        if check_s >= start_s || !was_active {
            new_storm_started = true
            last_storm_sev = sev
            last_storm_dur_h = dur_h
            last_storm_start_s = check_s
        }

        w.storm_end_s = storm_end
        if target_s < storm_end {
            w.storm_active = true
            w.storm_severity = sev
            break
        } else {
            w.storm_active = false
            w.storm_severity = 0.0
        }
    }

    base_f107 := solar_cycle_f107(target_s)
    if w.storm_active {
        sev := clamp(w.storm_severity, 0.0, 1.0)
        w.f107_sfu = clamp(base_f107 + 35.0 + 45.0 * sev, 100.0, 260.0)
        w.kp_index = 7.0 + 2.0 * sev
        w.drag_multiplier = 2.5 + 3.0 * sev
        w.rf_attenuation_db = 4.0 + 7.0 * sev
    } else {
        w.f107_sfu = base_f107
        w.kp_index = 2.0
        w.storm_severity = 0.0
        w.drag_multiplier = 1.0
        w.rf_attenuation_db = 0.0
    }

    if new_storm_started {
        if w.storm_active {
            storm_summary = fmt.tprintf(
                "CME storm active: Kp %.1f, F10.7 %.0f sfu, drag %.2fx, RF -%.1f dB (%.0fh)",
                w.kp_index, w.f107_sfu, w.drag_multiplier, w.rf_attenuation_db, last_storm_dur_h,
            )
        } else {
            kp_peak := 7.0 + 2.0 * last_storm_sev
            drag_peak := 2.5 + 3.0 * last_storm_sev
            storm_summary = fmt.tprintf(
                "CME storm passed (+%d s): peak Kp %.1f, drag %.2fx (%.0fh)",
                last_storm_start_s - start_s, kp_peak, drag_peak, last_storm_dur_h,
            )
        }
    } else {
        storm_summary = ""
    }

    return new_storm_started, storm_summary
}

// Continuous analytical orbital drag decay for objects orbiting bodies with atmospheres.
// Shrinks semi-major axis a_km, circularizes eccentricity e, computes reboost delta-v,
// and marks reentered = true when periapsis drops below fatal atmosphere threshold.
apply_atmospheric_drag :: proc(obj: ^Space_Object, dt_s: f64, drag_mult: f64) -> Drag_Decay_Result {
    if obj == nil {
        return Drag_Decay_Result{}
    }
    body := SOLAR_BODIES[obj.orbit.parent]
    r_body := body.radius_km

    if obj.orbit.e >= 1.0 || obj.orbit.a_km <= 0.0 || math.is_nan(obj.orbit.a_km) || math.is_inf(obj.orbit.a_km, 0) {
        peri_alt := kepler_periapsis_km(obj.orbit) - r_body
        if math.is_nan(peri_alt) || math.is_inf(peri_alt, 0) {
            peri_alt = 0.0
        }
        return Drag_Decay_Result{new_peri_alt_km = peri_alt}
    }

    initial_peri_alt := obj.orbit.a_km * (1.0 - obj.orbit.e) - r_body
    if !obj.alive || dt_s <= 0.0 || body.atmo_top_km <= 0.0 || body.mu_km3_s2 <= 0.0 {
        return Drag_Decay_Result{new_peri_alt_km = initial_peri_alt}
    }

    fatal_alt_km := sw_fatal_reentry_alt_km(body.id, body.atmo_top_km)
    if initial_peri_alt <= fatal_alt_km {
        obj.alive = false
        return Drag_Decay_Result{
            reentered       = true,
            new_peri_alt_km = initial_peri_alt,
        }
    }

    if initial_peri_alt >= body.atmo_top_km || drag_mult <= 0.0 {
        return Drag_Decay_Result{new_peri_alt_km = initial_peri_alt}
    }

    cd := obj.cd > 0.0 ? obj.cd : 2.2
    r_m := obj.radius_m > 0.0 ? obj.radius_m : 1.0
    area_m2 := obj.area_m2 > 0.0 ? obj.area_m2 : (math.PI * r_m * r_m)
    mass_kg := obj.mass_kg > 0.0 ? obj.mass_kg : 100.0
    ballistic_b := (cd * area_m2) / mass_kg

    a0 := obj.orbit.a_km
    e0 := clamp(obj.orbit.e, 0.0, 0.999999)
    a := a0
    e := e0
    reentered := false

    remaining_s := dt_s
    max_steps :: 512
    for _ in 0..<max_steps {
        if remaining_s <= 0.0 {
            break
        }
        hp_km := a * (1.0 - e) - r_body
        if hp_km <= fatal_alt_km {
            reentered = true
            break
        }
        if hp_km >= body.atmo_top_km {
            break
        }

        da_dt_km_s, de_dt_s := sw_orbit_avg_drag_rates(
            body.id, r_body, body.mu_km3_s2, body.atmo_top_km, a, e, ballistic_b, drag_mult,
        )
        if da_dt_km_s >= 0.0 || math.is_nan(da_dt_km_s) || math.is_inf(da_dt_km_s, 0) {
            break
        }

        // Bound each numerical step for stability; the step-count cap below
        // prevents pathological frame durations from monopolizing a tick.
        dt_sub := min(remaining_s, DAY_S)
        max_da_km := 2.0
        if -da_dt_km_s * dt_sub > max_da_km {
            dt_sub = max_da_km / (-da_dt_km_s)
        }
        if de_dt_s < 0.0 && -de_dt_s * dt_sub > 0.02 {
            dt_sub = min(dt_sub, 0.02 / (-de_dt_s))
        }
        if dt_sub < 1e-6 && remaining_s >= 1e-6 {
            dt_sub = 1e-6
        }

        a_next := a + da_dt_km_s * dt_sub
        e_next := clamp(e + de_dt_s * dt_sub, 0.0, 0.999999)

        if a_next <= r_body + fatal_alt_km {
            a = r_body + fatal_alt_km
            e = 0.0
            reentered = true
            break
        }

        a = a_next
        e = e_next
        remaining_s -= dt_sub

        if a * (1.0 - e) - r_body <= fatal_alt_km {
            reentered = true
            break
        }
    }

    capped := remaining_s > 0.0 && !reentered && a * (1.0 - e) - r_body < body.atmo_top_km
    obj.orbit.a_km = a
    obj.orbit.e = e
    if reentered {
        obj.alive = false
    }

    da_km := a - a0
    de := e - e0
    new_peri_alt_km := a * (1.0 - e) - r_body

    reboost_dv_ms := 0.0
    if da_km < 0.0 {
        r_low := max(a, r_body + 1.0)
        plan := plan_hohmann_transfer(obj.orbit.parent, r_low, a0)
        if !math.is_nan(plan.total_dv_ms) && !math.is_inf(plan.total_dv_ms, 0) {
            reboost_dv_ms = plan.total_dv_ms
        }
    }

    return Drag_Decay_Result{
        da_km                = da_km,
        de                   = de,
        reentered            = reentered,
        reboost_dv_needed_ms = reboost_dv_ms,
        new_peri_alt_km      = new_peri_alt_km,
        integration_capped   = capped,
    }
}

// Estimates remaining orbital lifetime (in days) until atmospheric reentry.
estimate_orbital_lifetime_days :: proc(orbit: Kepler_Elements, mass_kg, area_m2, cd, drag_mult: f64) -> f64 {
    if orbit.e >= 1.0 || orbit.a_km <= 0.0 || math.is_nan(orbit.a_km) || math.is_inf(orbit.a_km, 0) {
        return 1e9
    }
    body := SOLAR_BODIES[orbit.parent]
    if body.atmo_top_km <= 0.0 || body.mu_km3_s2 <= 0.0 || drag_mult <= 0.0 {
        return 1e9
    }

    r_body := body.radius_km
    fatal_alt_km := sw_fatal_reentry_alt_km(body.id, body.atmo_top_km)
    hp0 := orbit.a_km * (1.0 - orbit.e) - r_body
    if hp0 <= fatal_alt_km {
        return 0.0
    }
    if hp0 >= body.atmo_top_km {
        return 1e9
    }

    c_d := cd > 0.0 ? cd : 2.2
    area := area_m2 > 0.0 ? area_m2 : 1.0
    mass := mass_kg > 0.0 ? mass_kg : 100.0
    ballistic_b := (c_d * area) / mass

    a := orbit.a_km
    e := clamp(orbit.e, 0.0, 0.999999)
    total_s := 0.0

    max_steps :: 512
    steps := 0
    for steps < max_steps {
        steps += 1
        hp_km := a * (1.0 - e) - r_body
        if hp_km <= fatal_alt_km {
            break
        }
        if hp_km >= body.atmo_top_km {
            return 1e9
        }

        da_dt_km_s, de_dt_s := sw_orbit_avg_drag_rates(
            body.id, r_body, body.mu_km3_s2, body.atmo_top_km, a, e, ballistic_b, drag_mult,
        )
        if da_dt_km_s >= 0.0 || -da_dt_km_s < 1e-30 || math.is_nan(da_dt_km_s) || math.is_inf(da_dt_km_s, 0) {
            return 1e9
        }

        _, scale_km := sw_body_atmo_density_and_scale(body.id, hp_km, drag_mult)
        da_step_km := clamp(0.25 * scale_km, 1.0, 15.0)
        if e > 0.02 {
            da_step_km = max(da_step_km, 0.05 * max(hp_km - fatal_alt_km, 1.0))
        }
        if hp_km - fatal_alt_km < da_step_km {
            da_step_km = max(hp_km - fatal_alt_km, 0.25)
        }

        dt_step_s := da_step_km / (-da_dt_km_s)
        if de_dt_s < 0.0 && -de_dt_s * dt_step_s > 0.05 {
            dt_step_s = 0.05 / (-de_dt_s)
        }

        total_s += dt_step_s
        if total_s / DAY_S >= 1e9 {
            return 1e9
        }

        a_next := a + da_dt_km_s * dt_step_s
        e_next := clamp(e + de_dt_s * dt_step_s, 0.0, 0.999999)
        if a_next <= r_body + fatal_alt_km {
            break
        }
        a = a_next
        e = e_next
    }

    // A capped estimate is unknown, not a completed lifetime. Report the
    // established no-finite-estimate sentinel rather than a short partial sum.
    if steps >= max_steps && a * (1.0 - e) - r_body > fatal_alt_km {
        return 1e9
    }
    days := total_s / DAY_S
    if math.is_nan(days) || math.is_inf(days, 0) {
        return 1e9
    }
    return clamp(days, 0.0, 1e9)
}

@(private="file")
sw_mix64 :: proc(x: u64) -> u64 {
    z := x + 0x9e3779b97f4a7c15
    z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
    z = (z ~ (z >> 27)) * 0x94d049bb133111eb
    return z ~ (z >> 31)
}

@(private="file")
sw_unit_f64 :: proc(seed: u64, salt: u64) -> f64 {
    h := sw_mix64(seed ~ (salt * 0x9e3779b97f4a7c15))
    return f64(h >> 11) * (1.0 / f64(u64(1) << 53))
}

@(private="file")
sw_fatal_reentry_alt_km :: proc(body_id: Body_ID, atmo_top_km: f64) -> f64 {
    #partial switch body_id {
    case .Earth: return 135.0
    case .Mars:  return 80.0
    case .Venus: return 120.0
    case .Titan: return 160.0
    }
    return clamp(atmo_top_km * 0.15, 50.0, 140.0)
}

// Piecewise exponential US76 / NRLMSISE-00-inspired Earth thermosphere (0..1000 km).
// Uses realistic thermospheric scale heights (40-85 km above 200 km) rather than
// sea-level 8.5 km scale height.
@(private="file")
sw_earth_atmo_density_and_scale :: proc(alt_km: f64) -> (rho_kg_m3, scale_km: f64) {
    if alt_km > 1_000.0 {
        return 0.0, 85.0
    }
    h := max(alt_km, 0.0)
    if h < 100.0 {
        return 1.225 * math.exp(-h / 6.95), 6.95
    } else if h < 150.0 {
        return 5.297e-7 * math.exp(-(h - 100.0) / 9.0), 9.0
    } else if h < 200.0 {
        return 2.07e-9 * math.exp(-(h - 150.0) / 24.5), 24.5
    } else if h < 300.0 {
        return 2.79e-10 * math.exp(-(h - 200.0) / 40.5), 40.5
    } else if h < 450.0 {
        return 2.42e-11 * math.exp(-(h - 300.0) / 53.5), 53.5
    } else if h < 650.0 {
        return 1.47e-12 * math.exp(-(h - 450.0) / 65.0), 65.0
    }
    return 6.77e-14 * math.exp(-(h - 650.0) / 85.0), 85.0
}

@(private="file")
sw_body_atmo_density_and_scale :: proc(body_id: Body_ID, alt_km, drag_mult: f64) -> (rho_kg_m3, scale_km: f64) {
    if drag_mult <= 0.0 {
        return 0.0, 10.0
    }
    body := SOLAR_BODIES[body_id]
    if body.atmo_top_km <= 0.0 || alt_km > body.atmo_top_km {
        return 0.0, max(body.atmo_scale_km, 10.0)
    }

    if body_id == .Earth {
        rho, h_scale := sw_earth_atmo_density_and_scale(alt_km)
        return rho * drag_mult, h_scale
    }

    h := max(alt_km, 0.0)
    if body_id == .Mars {
        rho: f64
        h_scale: f64
        if h < 80.0 {
            h_scale = 11.1
            rho = 0.020 * math.exp(-h / 11.1)
        } else if h < 140.0 {
            h_scale = 14.0
            rho = 1.48e-5 * math.exp(-(h - 80.0) / 14.0)
        } else {
            h_scale = 22.0
            rho = 2.04e-7 * math.exp(-(h - 140.0) / 22.0)
        }
        return rho * drag_mult, h_scale
    }

    // General two-layer atmosphere for Venus, Titan, and gas giants.
    h_base := max(body.atmo_scale_km, 1.0)
    h_split := 0.4 * body.atmo_top_km
    if h < h_split {
        return body.atmo_rho0_kg_m3 * math.exp(-h / h_base) * drag_mult, h_base
    }
    rho_split := body.atmo_rho0_kg_m3 * math.exp(-h_split / h_base)
    h_upper := h_base * 2.5
    return rho_split * math.exp(-(h - h_split) / h_upper) * drag_mult, h_upper
}

// Orbit-averaged Gauss variational rates <da/dt> and <de/dt> using weighted
// eccentric-anomaly quadrature (with periapsis clustering E = pi*u^2).
@(private="file")
sw_orbit_avg_drag_rates :: proc(
    body_id: Body_ID,
    r_body_km, mu_km3_s2, atmo_top_km: f64,
    a_km, e, ballistic_b, drag_mult: f64,
) -> (da_dt_km_s, de_dt_s: f64) {
    if a_km <= 0.0 || mu_km3_s2 <= 0.0 || ballistic_b <= 0.0 || drag_mult <= 0.0 {
        return 0.0, 0.0
    }
    mu_m3_s2 := mu_km3_s2 * 1e9
    a_m := a_km * 1000.0
    sqrt_mu_a := math.sqrt(mu_m3_s2 * a_m)

    if e <= 1e-5 {
        alt_km := a_km - r_body_km
        if alt_km > atmo_top_km {
            return 0.0, 0.0
        }
        rho, _ := sw_body_atmo_density_and_scale(body_id, alt_km, drag_mult)
        return (-rho * ballistic_b * sqrt_mu_a) / 1000.0, 0.0
    }

    N :: 16
    sum_a := 0.0
    sum_e := 0.0
    for k in 0..<N {
        u := (f64(k) + 0.5) / f64(N)
        w := (2.0 * u) / f64(N)
        E := math.PI * u * u
        cosE := math.cos(E)
        r_km := a_km * (1.0 - e * cosE)
        alt_km := r_km - r_body_km
        if alt_km > atmo_top_km {
            continue
        }
        rho, _ := sw_body_atmo_density_and_scale(body_id, alt_km, drag_mult)
        if rho <= 0.0 {
            continue
        }
        one_plus := max(1.0 + e * cosE, 1e-9)
        one_minus := max(1.0 - e * cosE, 1e-9)
        ratio := one_plus / one_minus
        sqrt_ratio := math.sqrt(ratio)
        sum_a += w * rho * ratio * sqrt_ratio
        sum_e += w * rho * cosE * sqrt_ratio
    }

    sqrt_mu_over_a := math.sqrt(mu_m3_s2 / a_m)
    da_dt_km_s = (-ballistic_b * sqrt_mu_a * sum_a) / 1000.0
    de_dt_s = -ballistic_b * (1.0 - e * e) * sqrt_mu_over_a * sum_e
    return da_dt_km_s, de_dt_s
}
