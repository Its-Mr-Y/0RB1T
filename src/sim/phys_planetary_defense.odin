package sim

import "core:fmt"
import "core:math"

// =========================================================================
// MOMENTUM-CONSERVING PLANETARY DEFENSE CAMPAIGNS
// Kinetic Impactor (DART-calibrated ejecta beta), Gravity Tractor, Threat Scale
// =========================================================================

@(private="file")
G_GRAV_SI :: 6.67430e-11
@(private="file")
TROPICAL_YEAR_S :: 365.25 * DAY_S
@(private="file")
GRAVITY_TRACTOR_PLUME_CANT :: 1.15 // ~30 deg canted ion exhaust to clear asteroid surface

Deflection_Method :: enum {
    Kinetic_Impactor,
    Gravity_Tractor,
    Ion_Beam_Shepherd,
}

Deflection_Result :: struct {
    ok:                   bool,
    method:               Deflection_Method,
    beta_ejecta:          f64,
    dv_applied_ms:        f64,
    period_change_s:      f64,
    miss_shift_km_per_yr: f64,
    impactor_consumed:    bool,
    summary:              string,
}

Threat_Assessment :: struct {
    asteroid_id:      u64,
    moid_earth_km:    f64,
    hazard_rating:    int, // 0..10 Torino-inspired scale
    lead_time_days:   f64,
    impactors_needed: int,
}

// DART-calibrated momentum enhancement factor (beta = 1 + p_ejecta / p_impactor).
ejecta_momentum_beta :: proc(spec: Spectral_Class) -> f64 {
    switch spec {
    case .I_Icy_Cometary:     return 4.2 // Volatile outgassing + sublimation recoil
    case .S_Silicaceous:      return 3.6 // Rubble-pile silicate (DART/Dimorphos ~3.61)
    case .C_Carbonaceous:     return 3.2 // Porous carbonaceous rubble pile
    case .X_Anomalous:        return 2.4
    case .Unknown:            return 2.0
    case .M_Metallic:         return 1.5 // Solid iron-nickel, minimal ejecta cone
    case .A_Artificial_Alloy: return 1.2
    }
    return 2.0
}

// Exact conservation of linear momentum: dv = beta * (m_imp * v_rel) / (M_ast + m_imp).
compute_kinetic_impactor_dv :: proc(
    impactor_mass_kg, rel_v_kms, asteroid_mass_kg: f64,
    spec: Spectral_Class,
) -> (dv_ms: f64, beta: f64) {
    beta = ejecta_momentum_beta(spec)
    if impactor_mass_kg <= 0.0 || rel_v_kms <= 0.0 || asteroid_mass_kg <= 0.0 {
        return 0.0, beta
    }
    v_rel_ms := rel_v_kms * 1_000.0
    dv_ms = beta * (impactor_mass_kg * v_rel_ms) / (asteroid_mass_kg + impactor_mass_kg)
    return dv_ms, beta
}

// Executes a hypervelocity kinetic impactor strike using an alive agency-owned spacecraft.
apply_kinetic_deflection :: proc(
    u: ^Universe,
    agency_id: string,
    impactor_id, asteroid_id: u64,
    rel_v_kms: f64,
    now_s: i64,
) -> Deflection_Result {
    if u == nil {
        return Deflection_Result{ok = false, method = .Kinetic_Impactor, summary = "Invalid universe state."}
    }
    if impactor_id == asteroid_id {
        return Deflection_Result{ok = false, method = .Kinetic_Impactor, summary = "Impactor and target cannot be the same object."}
    }
    if rel_v_kms <= 0.0 {
        return Deflection_Result{ok = false, method = .Kinetic_Impactor, summary = "Relative impact velocity must be positive."}
    }

    impactor, ok_imp := universe_find_object(u, impactor_id)
    if !ok_imp || !impactor.alive {
        return Deflection_Result{ok = false, method = .Kinetic_Impactor, summary = "Impactor spacecraft is missing or destroyed."}
    }
    if impactor.owner_agency != agency_id {
        return Deflection_Result{ok = false, method = .Kinetic_Impactor, summary = "Impactor spacecraft is not owned by this agency."}
    }
    if impactor.kind != .Player_Probe && impactor.kind != .Artificial_Satellite && impactor.kind != .Space_Station {
        return Deflection_Result{ok = false, method = .Kinetic_Impactor, summary = "Impactor must be an active spacecraft."}
    }
    if impactor.mass_kg <= 0.0 {
        return Deflection_Result{ok = false, method = .Kinetic_Impactor, summary = "Impactor mass must be positive."}
    }

    asteroid, ok_ast := universe_find_object(u, asteroid_id)
    if !ok_ast || !asteroid.alive {
        return Deflection_Result{ok = false, method = .Kinetic_Impactor, summary = "Target asteroid is missing or destroyed."}
    }
    is_small_body := asteroid.kind == .Asteroid || asteroid.kind == .Comet ||
        (asteroid.kind == .Unidentified_Object && (asteroid.true_kind == .Asteroid || asteroid.true_kind == .Comet))
    if !is_small_body || asteroid.mass_kg <= 0.0 {
        return Deflection_Result{ok = false, method = .Kinetic_Impactor, summary = "Target must be an intact asteroid or comet."}
    }

    dv_ms, beta := compute_kinetic_impactor_dv(impactor.mass_kg, rel_v_kms, asteroid.mass_kg, asteroid.spectral)
    if dv_ms <= 0.0 {
        return Deflection_Result{ok = false, method = .Kinetic_Impactor, beta_ejecta = beta, summary = "Zero momentum transfer."}
    }

    // Consume impactor on hypervelocity strike.
    impactor.alive = false
    impactor.health_pct = 0.0

    // Apply exact along-track momentum-conserving delta-v to asteroid orbit via state_to_kepler.
    old_period_s := kepler_period_s(asteroid.orbit)
    pos_km, vel_kms := kepler_to_state(asteroid.orbit, now_s)
    v_dir := v3_norm(vel_kms)
    new_vel_kms := v3_add(vel_kms, v3_scale(v_dir, dv_ms / 1_000.0))
    asteroid.orbit = state_to_kepler(asteroid.orbit.parent, pos_km, new_vel_kms, now_s)
    new_period_s := kepler_period_s(asteroid.orbit)

    period_change_s, miss_shift_km_per_yr := compute_secular_shift(asteroid.orbit, old_period_s, new_period_s, dv_ms)

    headline := fmt.tprintf("Kinetic impactor %s struck %s", impactor.designation, asteroid.designation)
    detail := fmt.tprintf("beta=%.2f, dv=%.3f mm/s, period shift=%+.2f s, miss=%.1f km/yr.",
        beta, dv_ms * 1_000.0, period_change_s, miss_shift_km_per_yr)
    universe_push_event(u, now_s, .Planetary_Defense, agency_id, asteroid.id, headline, detail)

    return Deflection_Result{
        ok                   = true,
        method               = .Kinetic_Impactor,
        beta_ejecta          = beta,
        dv_applied_ms        = dv_ms,
        period_change_s      = period_change_s,
        miss_shift_km_per_yr = miss_shift_km_per_yr,
        impactor_consumed    = true,
        summary              = fmt.tprintf("Kinetic strike %s -> %s: beta=%.2f, dv=%.3f mm/s, dT=%+.2f s (%.1f km/yr).",
            impactor.designation, asteroid.designation, beta, dv_ms * 1_000.0, period_change_s, miss_shift_km_per_yr),
    }
}

// Continuous gentle gravitational tug without destroying the tractor probe.
apply_gravity_tractor_step :: proc(probe, asteroid: ^Space_Object, dt_s: f64, now_s: i64) -> Deflection_Result {
    if probe == nil || asteroid == nil || !probe.alive || !asteroid.alive {
        return Deflection_Result{ok = false, method = .Gravity_Tractor, summary = "Tractor probe and asteroid must both be alive."}
    }
    if dt_s <= 0.0 || probe.mass_kg <= 0.0 || asteroid.mass_kg <= 0.0 {
        return Deflection_Result{ok = false, method = .Gravity_Tractor, summary = "Invalid timestep or object mass."}
    }

    d_hover := max(50.0, 2.5 * asteroid.radius_m)

    spec := propulsion_spec(probe.propulsion)
    isp := spec.isp_s > 0.0 ? spec.isp_s : 2_800.0
    ve := isp * G0_M_S2

    if probe.dv_budget_ms <= 0.0 && probe.propellant_kg > 0.0 {
        dry := probe.dry_mass_kg > 0.0 ? probe.dry_mass_kg : max(1.0, probe.mass_kg - probe.propellant_kg)
        probe.dv_budget_ms = tsiolkovsky_dv_ms(isp, probe.mass_kg, dry)
    }
    if probe.dv_budget_ms <= 1e-9 {
        return Deflection_Result{ok = false, method = .Gravity_Tractor, summary = "Gravity tractor probe has exhausted station-keeping delta-v."}
    }

    // Station-keeping hover acceleration countering asteroid gravity (+ plume cant loss).
    a_probe_ms2 := (G_GRAV_SI * asteroid.mass_kg / (d_hover * d_hover)) * GRAVITY_TRACTOR_PLUME_CANT
    dv_probe_req := a_probe_ms2 * dt_s
    frac := dv_probe_req > 0.0 ? min(1.0, probe.dv_budget_ms / dv_probe_req) : 1.0
    eff_dt := dt_s * frac
    dv_probe_used := dv_probe_req * frac

    // Deduct station-keeping delta-v and propellant while keeping tractor probe intact.
    probe.dv_budget_ms = max(0.0, probe.dv_budget_ms - dv_probe_used)
    if probe.propellant_kg > 0.0 && ve > 0.0 {
        m_prop_used := probe.mass_kg * (1.0 - math.exp(-dv_probe_used / ve))
        m_prop_used = min(m_prop_used, probe.propellant_kg)
        probe.propellant_kg -= m_prop_used
        min_mass := probe.dry_mass_kg > 0.0 ? probe.dry_mass_kg : 1.0
        probe.mass_kg = max(min_mass, probe.mass_kg - m_prop_used)
    }

    // Gravitational tug imparted to asteroid: a = G * m_probe / d_hover^2.
    a_ast_ms2 := G_GRAV_SI * probe.mass_kg / (d_hover * d_hover)
    dv_ast_ms := a_ast_ms2 * eff_dt

    old_period_s := kepler_period_s(asteroid.orbit)
    pos_km, vel_kms := kepler_to_state(asteroid.orbit, now_s)
    v_dir := v3_norm(vel_kms)
    new_vel_kms := v3_add(vel_kms, v3_scale(v_dir, dv_ast_ms / 1_000.0))
    asteroid.orbit = state_to_kepler(asteroid.orbit.parent, pos_km, new_vel_kms, now_s)
    new_period_s := kepler_period_s(asteroid.orbit)

    period_change_s, miss_shift_km_per_yr := compute_secular_shift(asteroid.orbit, old_period_s, new_period_s, dv_ast_ms)

    return Deflection_Result{
        ok                   = true,
        method               = .Gravity_Tractor,
        beta_ejecta          = 1.0,
        dv_applied_ms        = dv_ast_ms,
        period_change_s      = period_change_s,
        miss_shift_km_per_yr = miss_shift_km_per_yr,
        impactor_consumed    = false,
        summary              = fmt.tprintf("Gravity tractor %s hovered at %.1f m for %.1f d: dv=%.4f mm/s, probe dv left %.1f m/s.",
            probe.designation, d_hover, eff_dt / DAY_S, dv_ast_ms * 1_000.0, probe.dv_budget_ms),
    }
}

// Evaluates Earth Minimum Orbit Intersection Distance (MOID), Torino-inspired hazard rating (0..10),
// next close-approach lead time, and estimated DART-class impactors required for safe deflection.
assess_earth_impact_hazard :: proc(ast: Space_Object, now_s: i64) -> Threat_Assessment {
    if !ast.alive {
        return Threat_Assessment{asteroid_id = ast.id}
    }

    r_earth_km := SOLAR_BODIES[.Earth].radius_km
    moid_km := compute_earth_moid_km(ast.orbit)
    lead_days := estimate_earth_lead_time_days(ast.orbit, now_s)

    PHA_MOID_KM :: 7_500_000.0 // 0.05 AU standard PHA boundary
    LD_KM :: 384_400.0

    rating := 0
    if moid_km <= PHA_MOID_KM {
        if moid_km <= r_earth_km * 1.2 {
            if ast.radius_m < 10.0 {
                rating = 1
            } else if ast.radius_m < 100.0 {
                rating = 8
            } else if ast.radius_m < 500.0 {
                rating = 9
            } else {
                rating = 10
            }
        } else if moid_km <= 25_000.0 {
            if ast.radius_m < 10.0 {
                rating = 1
            } else if ast.radius_m < 50.0 {
                rating = 5
            } else if ast.radius_m < 250.0 {
                rating = 6
            } else {
                rating = 7
            }
        } else if moid_km <= 100_000.0 {
            if ast.radius_m < 10.0 {
                rating = 0
            } else if ast.radius_m < 50.0 {
                rating = 3
            } else if ast.radius_m < 250.0 {
                rating = 4
            } else {
                rating = 5
            }
        } else if moid_km <= 2.0 * LD_KM {
            if ast.radius_m >= 150.0 {
                rating = 3
            } else if ast.radius_m >= 20.0 {
                rating = 2
            } else {
                rating = 0
            }
        } else {
            rating = ast.radius_m >= 20.0 ? 1 : 0
        }
    }

    impactors_needed := 0
    if rating > 0 {
        safe_clearance_km := 2.5 * r_earth_km
        req_shift_km := moid_km < safe_clearance_km ? (safe_clearance_km - moid_km) : r_earth_km
        eff_lead_s := max(lead_days, 30.0) * DAY_S
        dv_req_ms := (req_shift_km * 1_000.0) / (3.0 * eff_lead_s)

        REF_IMPACTOR_MASS_KG :: 600.0
        REF_REL_V_KMS :: 6.5
        dv_per_imp, _ := compute_kinetic_impactor_dv(REF_IMPACTOR_MASS_KG, REF_REL_V_KMS, max(ast.mass_kg, 1.0), ast.spectral)
        if dv_per_imp > 0.0 {
            impactors_needed = max(1, int(math.ceil(dv_req_ms / dv_per_imp)))
        } else {
            impactors_needed = 1
        }
    }

    return Threat_Assessment{
        asteroid_id      = ast.id,
        moid_earth_km    = moid_km,
        hazard_rating    = rating,
        lead_time_days   = lead_days,
        impactors_needed = impactors_needed,
    }
}

@(private="file")
compute_secular_shift :: proc(orbit: Kepler_Elements, old_period_s, new_period_s, dv_ms: f64) -> (period_change_s, miss_shift_km_per_yr: f64) {
    if old_period_s > 0.0 && new_period_s > 0.0 && orbit.a_km > 0.0 {
        period_change_s = new_period_s - old_period_s
        n_old := (2.0 * math.PI) / old_period_s
        n_new := (2.0 * math.PI) / new_period_s
        miss_shift_km_per_yr = orbit.a_km * math.abs(n_new - n_old) * TROPICAL_YEAR_S
    } else {
        period_change_s = 0.0
        miss_shift_km_per_yr = 3.0 * (math.abs(dv_ms) / 1_000.0) * TROPICAL_YEAR_S
    }
    return period_change_s, miss_shift_km_per_yr
}

@(private="file")
kepler_position_at_nu :: proc(el: Kepler_Elements, nu_rad: f64) -> Vec3 {
    p: f64
    if el.e < 1.0 {
        p = el.a_km * (1.0 - el.e * el.e)
    } else {
        p = math.abs(el.a_km) * (el.e * el.e - 1.0)
    }
    denom := 1.0 + el.e * math.cos(nu_rad)
    if denom <= 1e-9 { denom = 1e-9 }
    r := p / denom
    x_pf := r * math.cos(nu_rad)
    y_pf := r * math.sin(nu_rad)

    cO := math.cos(el.lan_rad)
    sO := math.sin(el.lan_rad)
    cw := math.cos(el.argp_rad)
    sw := math.sin(el.argp_rad)
    ci := math.cos(el.i_rad)
    si := math.sin(el.i_rad)

    P := Vec3{cO*cw - sO*sw*ci, sO*cw + cO*sw*ci, sw*si}
    Q := Vec3{-cO*sw - sO*cw*ci, -sO*sw + cO*cw*ci, cw*si}
    return v3_add(v3_scale(P, x_pf), v3_scale(Q, y_pf))
}

@(private="file")
closest_dist_to_earth_orbit :: proc(p_ast: Vec3) -> f64 {
    earth_el := SOLAR_BODIES[.Earth].orbit
    nu_center := math.atan2(p_ast.y, p_ast.x) - earth_el.argp_rad
    lo := nu_center - 0.15
    hi := nu_center + 0.15
    PHI :: 0.6180339887498949
    for _ in 0..<18 {
        m1 := hi - PHI * (hi - lo)
        m2 := lo + PHI * (hi - lo)
        d1 := v3_dist(p_ast, kepler_position_at_nu(earth_el, m1))
        d2 := v3_dist(p_ast, kepler_position_at_nu(earth_el, m2))
        if d1 < d2 {
            hi = m2
        } else {
            lo = m1
        }
    }
    return v3_dist(p_ast, kepler_position_at_nu(earth_el, 0.5 * (lo + hi)))
}

@(private="file")
compute_earth_moid_km :: proc(el: Kepler_Elements) -> f64 {
    if el.parent == .Earth {
        return max(0.0, kepler_periapsis_km(el))
    }
    if el.parent != .Sun {
        par_el := SOLAR_BODIES[el.parent].orbit
        if par_el.parent == .Sun {
            return compute_earth_moid_km(par_el)
        }
        return AU_KM
    }

    nu_min := 0.0
    nu_max := 2.0 * math.PI
    if el.e >= 1.0 {
        nu_lim := math.acos(-1.0 / el.e) - 0.02
        nu_min = -nu_lim
        nu_max = nu_lim
    }

    N_SAMPLES :: 120
    best_nu := nu_min
    best_d := math.inf_f64(1)
    step := (nu_max - nu_min) / f64(N_SAMPLES)
    for i in 0..<N_SAMPLES {
        nu := nu_min + (f64(i) + 0.5) * step
        d := closest_dist_to_earth_orbit(kepler_position_at_nu(el, nu))
        if d < best_d {
            best_d = d
            best_nu = nu
        }
    }

    // Refine minimum along asteroid true anomaly.
    half_win := step
    for _ in 0..<20 {
        d_left := closest_dist_to_earth_orbit(kepler_position_at_nu(el, best_nu - half_win))
        d_right := closest_dist_to_earth_orbit(kepler_position_at_nu(el, best_nu + half_win))
        if d_left < best_d {
            best_d = d_left
            best_nu -= half_win
        } else if d_right < best_d {
            best_d = d_right
            best_nu += half_win
        }
        half_win *= 0.5
    }
    return max(0.0, best_d)
}

@(private="file")
estimate_earth_lead_time_days :: proc(el: Kepler_Elements, now_s: i64) -> f64 {
    if el.parent == .Earth {
        p := kepler_period_s(el)
        if p <= 0.0 { return 1.0 }
        n := (2.0 * math.PI) / p
        M := wrap_two_pi(el.m0_rad + n * f64(now_s - el.epoch_s))
        return max(0.0, ((2.0 * math.PI - M) / n) / DAY_S)
    }
    if el.parent != .Sun {
        return 365.25
    }

    period_s := kepler_period_s(el)
    horizon_s := clamp(period_s > 0.0 ? period_s * 1.5 : 2.0 * TROPICAL_YEAR_S, TROPICAL_YEAR_S, 6.0 * TROPICAL_YEAR_S)
    N_STEPS :: 96
    dt := horizon_s / f64(N_STEPS)

    best_idx := 0
    best_d := math.inf_f64(1)
    for i in 0..=N_STEPS {
        t := now_s + i64(f64(i) * dt)
        pa, _ := kepler_to_state(el, t)
        pe, _ := body_heliocentric_state(.Earth, t)
        d := v3_dist(pa, pe)
        if d < best_d {
            best_d = d
            best_idx = i
        }
    }

    lo_s := f64(now_s) + f64(max(0, best_idx - 1)) * dt
    hi_s := f64(now_s) + f64(min(N_STEPS, best_idx + 1)) * dt
    PHI :: 0.6180339887498949
    for _ in 0..<16 {
        m1 := hi_s - PHI * (hi_s - lo_s)
        m2 := lo_s + PHI * (hi_s - lo_s)
        t1 := i64(m1)
        t2 := i64(m2)
        pa1, _ := kepler_to_state(el, t1)
        pe1, _ := body_heliocentric_state(.Earth, t1)
        pa2, _ := kepler_to_state(el, t2)
        pe2, _ := body_heliocentric_state(.Earth, t2)
        if v3_dist(pa1, pe1) < v3_dist(pa2, pe2) {
            hi_s = m2
        } else {
            lo_s = m1
        }
    }
    t_ca := 0.5 * (lo_s + hi_s)
    return max(0.0, (t_ca - f64(now_s)) / DAY_S)
}
