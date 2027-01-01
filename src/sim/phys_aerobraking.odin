package sim

import "core:math"

// =========================================================================
// AEROBRAKING & AEROCAPTURE ATMOSPHERIC ENTRY PHYSICS
// =========================================================================

Aero_Outcome :: enum {
    No_Atmosphere,
    Skip_Out,
    Aerobraked,
    Aerocaptured,
    Thermal_Failure_Burnup,
}

Aeropass_Result :: struct {
    outcome:           Aero_Outcome,
    dv_shed_ms:        f64,
    peak_heat_w_cm2:   f64,
    peak_g_load:       f64,
    shield_ablated_kg: f64,
    new_orbit:         Kepler_Elements,
    captured:          bool,
    survived:          bool,
}

Aerobrake_Plan :: struct {
    body:                    Body_ID,
    recommended_peri_alt_km: f64,
    estimated_passes:        int,
    total_dv_saved_ms:       f64,
    required_shield_kg:      f64,
    viable:                  bool,
}

@(private="file")
BASE_HULL_MAX_FLUX_W_CM2 :: 12.0
@(private="file")
FLUX_CAP_PER_SHIELD_KG   :: 50.0
@(private="file")
BASE_HULL_THERMAL_KG     :: 1.5
@(private="file")
TPS_ABLATION_HEAT_J_KG   :: 25_000_000.0
@(private="file")
HEAT_LOAD_AREA_FACTOR    :: 0.5
@(private="file")
CORRIDOR_DEFAULT_CD      :: 2.0

@(private="file")
aero_is_finite :: proc(x: f64) -> bool {
    return !math.is_nan(x) && !math.is_inf(x, 0)
}

@(private="file")
sutton_graves_k :: proc(body: Body_ID) -> f64 {
    #partial switch body {
    case .Mars, .Venus:
        return 1.896e-4 // CO2-dominated atmospheres
    case .Jupiter, .Saturn, .Uranus, .Neptune:
        return 0.650e-4 // H2/He gas giants
    case:
        return 1.7415e-4 // N2/O2 (Earth) and N2/CH4 (Titan)
    }
}

@(private="file")
aeropass_periapsis_speed_kms :: proc(body: Body_ID, orbit: Kepler_Elements, r_p_km: f64) -> f64 {
    mu := body_mu(body)
    if mu <= 0.0 || r_p_km <= 0.0 { return 0.0 }
    if aero_is_finite(orbit.a_km) && math.abs(orbit.a_km) > 1e-6 {
        if orbit.e >= 1.0 {
            v_inf_sq := mu / math.abs(orbit.a_km)
            return math.sqrt(2.0 * mu / r_p_km + v_inf_sq)
        }
        v_sq := mu * (2.0 / r_p_km - 1.0 / math.abs(orbit.a_km))
        if v_sq > 0.0 {
            return math.sqrt(v_sq)
        }
        return math.sqrt(mu / r_p_km)
    }
    return math.sqrt(2.0 * mu / r_p_km)
}

@(private="file")
build_post_aeropass_orbit :: proc(
    body: Body_ID,
    orbit: Kepler_Elements,
    r_p_km, v_new_kms: f64,
    now_s: i64,
) -> Kepler_Elements {
    i_rad    := aero_is_finite(orbit.i_rad)    ? orbit.i_rad    : 0.0
    lan_rad  := aero_is_finite(orbit.lan_rad)  ? orbit.lan_rad  : 0.0
    argp_rad := aero_is_finite(orbit.argp_rad) ? orbit.argp_rad : 0.0

    cO := math.cos(lan_rad)
    sO := math.sin(lan_rad)
    cw := math.cos(argp_rad)
    sw := math.sin(argp_rad)
    ci := math.cos(i_rad)
    si := math.sin(i_rad)

    P := Vec3{cO*cw - sO*sw*ci, sO*cw + cO*sw*ci, sw*si}
    Q := Vec3{-cO*sw - sO*cw*ci, -sO*sw + cO*cw*ci, cw*si}

    pos_km  := v3_scale(P, r_p_km)
    vel_kms := v3_scale(Q, max(v_new_kms, 1e-3))
    return state_to_kepler(body, pos_km, vel_kms, now_s)
}

@(private="file")
compute_raw_ablation_kg :: proc(peak_heat_w_cm2, area_m2, t_eff_s: f64) -> f64 {
    if peak_heat_w_cm2 <= 0.0 || area_m2 <= 0.0 || t_eff_s <= 0.0 { return 0.0 }
    q_w_m2 := peak_heat_w_cm2 * 10_000.0
    total_heat_j := HEAT_LOAD_AREA_FACTOR * q_w_m2 * area_m2 * t_eff_s
    return total_heat_j / TPS_ABLATION_HEAT_J_KG
}

// Exponential atmosphere density model (kg/m^3) with space-weather drag multiplier.
atmosphere_density_kg_m3 :: proc(body: Body_ID, alt_km: f64, drag_mult := 1.0) -> f64 {
    if !aero_is_finite(alt_km) || !aero_is_finite(drag_mult) || drag_mult <= 0.0 {
        return 0.0
    }
    b := SOLAR_BODIES[body]
    if b.atmo_top_km <= 0.0 || b.atmo_scale_km <= 0.0 || b.atmo_rho0_kg_m3 <= 0.0 {
        return 0.0
    }
    if alt_km > b.atmo_top_km {
        return 0.0
    }
    h_km := max(alt_km, 0.0)
    rho := b.atmo_rho0_kg_m3 * math.exp(-h_km / b.atmo_scale_km) * drag_mult
    if !aero_is_finite(rho) || rho < 0.0 {
        return 0.0
    }
    return rho
}

// Simulates a single atmospheric periapsis pass: ballistic drag impulse, Sutton-Graves
// convective stagnation heating, peak deceleration g-load, and TPS ablation.
simulate_aeropass :: proc(
    body: Body_ID,
    orbit: Kepler_Elements,
    peri_alt_km: f64,
    mass_kg, area_m2, cd, heat_shield_kg: f64,
    now_s: i64,
    drag_mult := 1.0,
) -> Aeropass_Result {
    b := SOLAR_BODIES[body]
    if b.atmo_top_km <= 0.0 || b.atmo_scale_km <= 0.0 || b.atmo_rho0_kg_m3 <= 0.0 ||
       b.mu_km3_s2 <= 0.0 || b.radius_km <= 0.0 {
        return Aeropass_Result{
            outcome   = .No_Atmosphere,
            new_orbit = orbit,
            captured  = orbit.e < 1.0,
            survived  = true,
        }
    }

    if !aero_is_finite(peri_alt_km) || !aero_is_finite(mass_kg) || !aero_is_finite(area_m2) ||
       !aero_is_finite(cd) || !aero_is_finite(heat_shield_kg) || !aero_is_finite(drag_mult) {
        return Aeropass_Result{
            outcome   = .Thermal_Failure_Burnup,
            new_orbit = orbit,
            captured  = false,
            survived  = false,
        }
    }

    m         := max(mass_kg, 1.0)
    area      := max(area_m2, 0.01)
    cd_eff    := max(cd, 0.05)
    shield_kg := max(heat_shield_kg, 0.0)
    d_mult    := max(drag_mult, 0.0)

    h_eval_km := max(peri_alt_km, 0.0)
    r_p_km    := b.radius_km + h_eval_km
    v_p_kms   := aeropass_periapsis_speed_kms(body, orbit, r_p_km)
    v_p_ms    := v_p_kms * 1000.0

    rho := atmosphere_density_kg_m3(body, h_eval_km, d_mult)
    if peri_alt_km > b.atmo_top_km || rho <= 0.0 {
        if orbit.e >= 1.0 {
            return Aeropass_Result{
                outcome   = .Skip_Out,
                new_orbit = orbit,
                captured  = false,
                survived  = true,
            }
        }
        return Aeropass_Result{
            outcome   = .Aerobraked,
            new_orbit = orbit,
            captured  = true,
            survived  = true,
        }
    }

    r_p_m := r_p_km * 1000.0
    h_m   := b.atmo_scale_km * 1000.0
    t_eff := math.sqrt(2.0 * math.PI * r_p_m * h_m) / max(v_p_ms, 1.0)

    // Ballistic drag impulse across the periapsis chord with exponential speed-loss saturation.
    dv_linear_ms := 0.5 * (cd_eff * area / m) * rho * v_p_ms * v_p_ms * t_eff
    b_dim        := dv_linear_ms / max(v_p_ms, 1.0)
    dv_shed_ms   := v_p_ms * (1.0 - math.exp(-b_dim))

    // Sutton-Graves convective stagnation heat flux (W/m^2 -> W/cm^2).
    k_sg            := sutton_graves_k(body)
    r_nose_m        := max(0.25, math.sqrt(area / math.PI))
    q_w_m2          := k_sg * math.sqrt(rho / r_nose_m) * v_p_ms * v_p_ms * v_p_ms
    peak_heat_w_cm2 := q_w_m2 / 10_000.0

    // Peak deceleration load in Earth g's.
    a_peak_ms2  := 0.5 * (cd_eff * area / m) * rho * v_p_ms * v_p_ms
    peak_g_load := a_peak_ms2 / G0_M_S2

    // Heat-shield ablation and thermal failure envelope.
    raw_ablated_kg    := compute_raw_ablation_kg(peak_heat_w_cm2, area, t_eff)
    shield_ablated_kg := min(raw_ablated_kg, shield_kg)

    max_flux_w_cm2      := BASE_HULL_MAX_FLUX_W_CM2 + FLUX_CAP_PER_SHIELD_KG * shield_kg
    max_ablation_cap_kg := shield_kg + BASE_HULL_THERMAL_KG
    burned_up := (peri_alt_km <= 0.0) ||
                 (peak_heat_w_cm2 > max_flux_w_cm2) ||
                 (raw_ablated_kg > max_ablation_cap_kg)

    v_new_ms  := max(v_p_ms - dv_shed_ms, 1.0)
    new_orbit := build_post_aeropass_orbit(body, orbit, r_p_km, v_new_ms / 1000.0, now_s)

    if burned_up {
        return Aeropass_Result{
            outcome           = .Thermal_Failure_Burnup,
            dv_shed_ms        = dv_shed_ms,
            peak_heat_w_cm2   = peak_heat_w_cm2,
            peak_g_load       = peak_g_load,
            shield_ablated_kg = shield_ablated_kg,
            new_orbit         = new_orbit,
            captured          = false,
            survived          = false,
        }
    }

    v_esc_ms := math.sqrt(2.0 * b.mu_km3_s2 / r_p_km) * 1000.0
    if orbit.e >= 1.0 {
        if v_new_ms < v_esc_ms && new_orbit.e < 1.0 {
            return Aeropass_Result{
                outcome           = .Aerocaptured,
                dv_shed_ms        = dv_shed_ms,
                peak_heat_w_cm2   = peak_heat_w_cm2,
                peak_g_load       = peak_g_load,
                shield_ablated_kg = shield_ablated_kg,
                new_orbit         = new_orbit,
                captured          = true,
                survived          = true,
            }
        }
        return Aeropass_Result{
            outcome           = .Skip_Out,
            dv_shed_ms        = dv_shed_ms,
            peak_heat_w_cm2   = peak_heat_w_cm2,
            peak_g_load       = peak_g_load,
            shield_ablated_kg = shield_ablated_kg,
            new_orbit         = new_orbit,
            captured          = false,
            survived          = true,
        }
    }

    return Aeropass_Result{
        outcome           = .Aerobraked,
        dv_shed_ms        = dv_shed_ms,
        peak_heat_w_cm2   = peak_heat_w_cm2,
        peak_g_load       = peak_g_load,
        shield_ablated_kg = shield_ablated_kg,
        new_orbit         = new_orbit,
        captured          = true,
        survived          = true,
    }
}

// Searches the atmospheric entry corridor for a safe, surviving aerocapture or
// aerobraking periapsis altitude. Returns viable = false for airless bodies.
plan_aerobraking_corridor :: proc(
    body: Body_ID,
    arrival_v_inf_kms: f64,
    mass_kg, area_m2, heat_shield_kg: f64,
) -> Aerobrake_Plan {
    b := SOLAR_BODIES[body]
    if b.atmo_top_km <= 0.0 || b.atmo_scale_km <= 0.0 || b.atmo_rho0_kg_m3 <= 0.0 ||
       b.mu_km3_s2 <= 0.0 || b.radius_km <= 0.0 {
        return Aerobrake_Plan{body = body, viable = false}
    }
    if !aero_is_finite(arrival_v_inf_kms) || arrival_v_inf_kms < 0.0 || arrival_v_inf_kms > 100.0 ||
       !aero_is_finite(mass_kg) || mass_kg <= 0.0 ||
       !aero_is_finite(area_m2) || area_m2 <= 0.0 ||
       !aero_is_finite(heat_shield_kg) || heat_shield_kg < 0.0 {
        return Aerobrake_Plan{body = body, viable = false}
    }

    alt_min := max(1.0, 0.25 * b.atmo_scale_km)
    alt_max := b.atmo_top_km - 0.5
    if alt_max <= alt_min {
        return Aerobrake_Plan{body = body, viable = false}
    }

    steps :: 400
    found_ideal := false
    found_fallback := false
    best_ideal_score := math.inf_f64(1)
    best_fallback_score := math.inf_f64(1)
    ideal_alt := 0.0
    fallback_alt := 0.0
    ideal_res: Aeropass_Result
    fallback_res: Aeropass_Result

    // Also track the lowest-heating drag capture altitude with virtual shielding
    // so we can report required_shield_kg even if the current shield is insufficient.
    found_virtual := false
    best_virtual_score := math.inf_f64(1)
    virtual_alt := 0.0
    virtual_res: Aeropass_Result

    for idx in 0..=steps {
        t := f64(idx) / f64(steps)
        alt := alt_min + t * (alt_max - alt_min)
        r_p := b.radius_km + alt

        arr_orbit: Kepler_Elements
        if arrival_v_inf_kms > 0.0 {
            a_hyp := -b.mu_km3_s2 / (arrival_v_inf_kms * arrival_v_inf_kms)
            e_hyp := 1.0 + r_p / math.abs(a_hyp)
            arr_orbit = Kepler_Elements{
                parent  = body,
                a_km    = a_hyp,
                e       = e_hyp,
                i_rad   = 15.0 * DEG2RAD,
                epoch_s = SOLAR_EPOCH,
            }
        } else {
            e_ell := 0.80
            arr_orbit = Kepler_Elements{
                parent  = body,
                a_km    = r_p / (1.0 - e_ell),
                e       = e_ell,
                i_rad   = 15.0 * DEG2RAD,
                epoch_s = SOLAR_EPOCH,
            }
        }

        res := simulate_aeropass(
            body, arr_orbit, alt,
            mass_kg, area_m2, CORRIDOR_DEFAULT_CD, heat_shield_kg,
            SOLAR_EPOCH, 1.0,
        )

        new_peri_alt := kepler_periapsis_km(res.new_orbit) - b.radius_km

        if arrival_v_inf_kms > 0.0 {
            if res.survived && res.outcome == .Aerocaptured {
                score := math.abs(res.new_orbit.e - 0.55) + 0.001 * res.peak_heat_w_cm2
                if new_peri_alt > 0.0 {
                    if !found_ideal || score < best_ideal_score {
                        found_ideal = true
                        best_ideal_score = score
                        ideal_alt = alt
                        ideal_res = res
                    }
                } else {
                    if !found_fallback || score < best_fallback_score {
                        found_fallback = true
                        best_fallback_score = score
                        fallback_alt = alt
                        fallback_res = res
                    }
                }
            } else {
                vres := simulate_aeropass(
                    body, arr_orbit, alt,
                    mass_kg, area_m2, CORRIDOR_DEFAULT_CD, 100_000.0,
                    SOLAR_EPOCH, 1.0,
                )
                if vres.survived && vres.outcome == .Aerocaptured {
                    v_peri_alt := kepler_periapsis_km(vres.new_orbit) - b.radius_km
                    vscore := math.abs(vres.new_orbit.e - 0.55) + 0.001 * vres.peak_heat_w_cm2
                    if v_peri_alt <= 0.0 { vscore += 10.0 }
                    if !found_virtual || vscore < best_virtual_score {
                        found_virtual = true
                        best_virtual_score = vscore
                        virtual_alt = alt
                        virtual_res = vres
                    }
                }
            }
        } else {
            // Elliptical multi-pass aerobraking search: gentle heating, positive dv shed.
            if res.survived && res.outcome == .Aerobraked && res.dv_shed_ms > 0.5 && new_peri_alt > 0.0 {
                max_flux := BASE_HULL_MAX_FLUX_W_CM2 + FLUX_CAP_PER_SHIELD_KG * heat_shield_kg
                if res.peak_heat_w_cm2 <= 0.5 * max_flux {
                    score := -res.dv_shed_ms + 5.0 * res.peak_heat_w_cm2
                    if !found_ideal || score < best_ideal_score {
                        found_ideal = true
                        best_ideal_score = score
                        ideal_alt = alt
                        ideal_res = res
                    }
                }
            }
        }
    }

    if !found_ideal && !found_fallback {
        req_kg := 0.0
        if found_virtual {
            r_p_m := (b.radius_km + virtual_alt) * 1000.0
            h_m   := b.atmo_scale_km * 1000.0
            v_p   := aeropass_periapsis_speed_kms(body, Kepler_Elements{
                parent = body,
                a_km   = -b.mu_km3_s2 / (arrival_v_inf_kms * arrival_v_inf_kms),
                e      = 1.5,
            }, b.radius_km + virtual_alt) * 1000.0
            t_eff := math.sqrt(2.0 * math.PI * r_p_m * h_m) / max(v_p, 1.0)
            raw_ab := compute_raw_ablation_kg(virtual_res.peak_heat_w_cm2, area_m2, t_eff)
            req_flux := max(0.0, (virtual_res.peak_heat_w_cm2 - BASE_HULL_MAX_FLUX_W_CM2) / FLUX_CAP_PER_SHIELD_KG) * 1.15
            req_kg = max(raw_ab * 1.25, req_flux)
        }
        return Aerobrake_Plan{
            body               = body,
            required_shield_kg = req_kg,
            viable             = false,
        }
    }

    chosen_alt := found_ideal ? ideal_alt : fallback_alt
    chosen_res := found_ideal ? ideal_res : fallback_res

    r_p_km := b.radius_km + chosen_alt
    r_p_m  := r_p_km * 1000.0
    h_m    := b.atmo_scale_km * 1000.0
    v_p_ms: f64
    if arrival_v_inf_kms > 0.0 {
        v_p_ms = math.sqrt(2.0 * b.mu_km3_s2 / r_p_km + arrival_v_inf_kms * arrival_v_inf_kms) * 1000.0
    } else {
        v_p_ms = math.sqrt(b.mu_km3_s2 * (2.0 / r_p_km - 1.0 / (r_p_km / 0.2))) * 1000.0
    }
    t_eff := math.sqrt(2.0 * math.PI * r_p_m * h_m) / max(v_p_ms, 1.0)
    raw_ablation := compute_raw_ablation_kg(chosen_res.peak_heat_w_cm2, area_m2, t_eff)
    req_from_flux := max(0.0, (chosen_res.peak_heat_w_cm2 - BASE_HULL_MAX_FLUX_W_CM2) / FLUX_CAP_PER_SHIELD_KG) * 1.15
    req_shield := max(raw_ablation * 1.25, req_from_flux)

    passes := 1
    dv_saved := chosen_res.dv_shed_ms
    if arrival_v_inf_kms <= 0.0 {
        v_circ_ms := math.sqrt(b.mu_km3_s2 / r_p_km) * 1000.0
        total_need := max(v_p_ms - v_circ_ms, chosen_res.dv_shed_ms)
        passes = max(1, int(math.ceil(total_need / max(chosen_res.dv_shed_ms, 1.0))))
        dv_saved = total_need
    }

    return Aerobrake_Plan{
        body                    = body,
        recommended_peri_alt_km = chosen_alt,
        estimated_passes        = passes,
        total_dv_saved_ms       = dv_saved,
        required_shield_kg      = req_shield,
        viable                  = true,
    }
}
