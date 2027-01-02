package sim

import "core:fmt"
import "core:math"
import "core:strings"

// =========================================================================
// CONTINUOUS TRANSFER TRAJECTORIES, BURN ERRORS, MCC & MISSED-CAPTURE RECOVERY
// =========================================================================

@(private="file")
BURN_ERROR_MISS_THRESHOLD :: 0.018 // >1.8% uncorrected burn error causes a flyby miss

Transfer_Arrival_Outcome :: enum {
    Captured,
    Flyby_Intentional,
    Missed_Insufficient_DV,
    Missed_Execution_Error,
    Aerocaptured,
    Burned_Up,
}

Transfer_Flight_Result :: struct {
    outcome:          Transfer_Arrival_Outcome,
    final_orbit:      Kepler_Elements,
    dv_spent_ms:      f64,
    miss_distance_km: f64,
    needs_rescue:     bool,
    // Allocated via `allocator` (defaults to `context.temp_allocator`) or static literal; no manual free needed for temp.
    summary:          string,
}

// Deterministic burn execution error fraction (0.2% .. 3.0% base, reduced by Flight_Dynamics staff).
compute_burn_execution_error :: proc(seed: u64, probe_id: u64, depart_s: i64, staff_flight_dyn: int) -> f64 {
    rng := Rng{
        state = (seed ~ 0x9E3779B97F4A7C15) ~ (probe_id * 0xBF58476D1CE4E5B9) ~ (u64(depart_s) * 0x94D049BB133111EB),
    }
    _ = rng_next(&rng)
    u := rng_f64(&rng)
    base_err := 0.002 + 0.028 * u
    staff := max(0, staff_flight_dyn)
    staff_factor := 1.0 / (1.0 + 0.22 * f64(staff))
    return clamp(base_err * staff_factor, 0.001, 0.030)
}

@(private="file")
transfer_parent_body :: proc(origin, dest: Body_ID) -> (parent: Body_ID, ok: bool) {
    if origin == .Sun && dest == .Sun { return .Sun, false }
    if origin == dest {
        if SOLAR_BODIES[origin].is_moon {
            return SOLAR_BODIES[origin].parent, true
        }
        return origin, true
    }
    if origin == .Sun || dest == .Sun {
        return .Sun, true
    }
    if SOLAR_BODIES[origin].is_moon && SOLAR_BODIES[origin].parent == dest {
        return dest, true
    }
    if SOLAR_BODIES[dest].is_moon && SOLAR_BODIES[dest].parent == origin {
        return origin, true
    }
    if SOLAR_BODIES[origin].is_moon && SOLAR_BODIES[dest].is_moon && SOLAR_BODIES[origin].parent == SOLAR_BODIES[dest].parent {
        return SOLAR_BODIES[origin].parent, true
    }
    return .Sun, true
}

@(private="file")
body_state_in_parent :: proc(body, parent: Body_ID, t_s: i64) -> (Vec3, Vec3) {
    if body == parent { return {}, {} }
    if parent == .Sun {
        return body_heliocentric_state(body, t_s)
    }
    return kepler_to_state(SOLAR_BODIES[body].orbit, t_s)
}

@(private="file")
stumpff_C :: proc(z: f64) -> f64 {
    if z > 1e-6 {
        sz := math.sqrt(z)
        return (1.0 - math.cos(sz)) / z
    } else if z < -1e-6 {
        sz := math.sqrt(-z)
        return (math.cosh(sz) - 1.0) / (-z)
    }
    return 0.5 - z / 24.0 + (z * z) / 720.0
}

@(private="file")
stumpff_S :: proc(z: f64) -> f64 {
    if z > 1e-6 {
        sz := math.sqrt(z)
        return (sz - math.sin(sz)) / (sz * sz * sz)
    } else if z < -1e-6 {
        sz := math.sqrt(-z)
        return (math.sinh(sz) - sz) / (sz * sz * sz)
    }
    return 1.0 / 6.0 - z / 120.0 + (z * z) / 5040.0
}

@(private="file")
lambert_tof_eval :: proc(z, r1, r2, A, mu: f64) -> (tof_z: f64, y_z: f64, ok: bool) {
    c := stumpff_C(z)
    s := stumpff_S(z)
    if c <= 1e-12 { return 0.0, 0.0, false }
    y := r1 + r2 + A * (z * s - 1.0) / math.sqrt(c)
    if y <= 0.0 || math.is_nan(y) || math.is_inf(y, 0) {
        return 0.0, y, false
    }
    x := math.sqrt(y / c)
    t_val := (x * x * x * s + A * math.sqrt(y)) / math.sqrt(mu)
    if math.is_nan(t_val) || math.is_inf(t_val, 0) {
        return 0.0, y, false
    }
    return t_val, y, true
}

@(private="file")
lambert_solve_single_rev :: proc(mu: f64, p1, p2: Vec3, tof_s: f64) -> (v1: Vec3, ok: bool) {
    r1 := v3_len(p1)
    r2 := v3_len(p2)
    if r1 < 1.0 || r2 < 1.0 || tof_s <= 0.0 || mu <= 0.0 { return {}, false }

    cos_dnu := clamp(v3_dot(p1, p2) / (r1 * r2), -1.0, 1.0)
    if 1.0 + cos_dnu < 1e-6 || 1.0 - cos_dnu < 1e-9 {
        return {}, false
    }

    cross_z := p1.x * p2.y - p1.y * p2.x
    sign_a := cross_z >= 0.0 ? 1.0 : -1.0
    A := sign_a * math.sqrt(max(0.0, r1 * r2 * (1.0 + cos_dnu)))
    if math.abs(A) < 1e-6 { return {}, false }

    z_hi := 4.0 * math.PI * math.PI - 1e-7
    z_lo := 0.0
    t_lo, _, ok_lo := lambert_tof_eval(z_lo, r1, r2, A, mu)
    if !ok_lo || t_lo > tof_s {
        step := 1.0
        for _ in 0..<48 {
            z_try := z_lo - step
            t_try, y_try, ok_try := lambert_tof_eval(z_try, r1, r2, A, mu)
            if !ok_try || y_try <= 0.0 {
                step *= 0.5
                if step < 1e-9 { break }
                continue
            }
            z_lo = z_try
            if t_try <= tof_s { break }
            step *= 2.0
        }
    }

    t_hi, _, ok_hi := lambert_tof_eval(z_hi, r1, r2, A, mu)
    if !ok_hi || t_hi < tof_s {
        z_hi = 4.0 * math.PI * math.PI - 1e-10
        t_hi, _, ok_hi = lambert_tof_eval(z_hi, r1, r2, A, mu)
        if !ok_hi || t_hi < tof_s { return {}, false }
    }

    z_sol := 0.5 * (z_lo + z_hi)
    for _ in 0..<72 {
        z_mid := 0.5 * (z_lo + z_hi)
        t_mid, _, ok_mid := lambert_tof_eval(z_mid, r1, r2, A, mu)
        if !ok_mid {
            z_lo = z_mid
            continue
        }
        if math.abs(t_mid - tof_s) <= 1e-6 * max(1.0, tof_s) {
            z_sol = z_mid
            break
        }
        if t_mid < tof_s {
            z_lo = z_mid
        } else {
            z_hi = z_mid
        }
        z_sol = z_mid
    }

    t_final, y_final, ok_final := lambert_tof_eval(z_sol, r1, r2, A, mu)
    if !ok_final || y_final <= 0.0 || math.abs(t_final - tof_s) > 0.05 * max(1.0, tof_s) {
        return {}, false
    }

    f := 1.0 - y_final / r1
    g := A * math.sqrt(y_final / mu)
    if math.abs(g) < 1e-12 { return {}, false }
    v1 = v3_scale(v3_sub(p2, v3_scale(p1, f)), 1.0 / g)
    return v1, true
}

@(private="file")
vis_viva_fallback_orbit :: proc(parent: Body_ID, p1, p2: Vec3, depart_s: i64) -> (Kepler_Elements, bool) {
    mu := body_mu(parent)
    r1 := v3_len(p1)
    r2 := v3_len(p2)
    if r1 < 1.0 || r2 < 1.0 || mu <= 0.0 { return {}, false }

    a_t := 0.5 * (r1 + r2)
    v1_mag := math.sqrt(max(1e-9, mu * (2.0 / r1 - 1.0 / a_t)))
    h_vec := v3_cross(p1, p2)
    h_hat := v3_len(h_vec) > 1e-6 ? v3_norm(h_vec) : Vec3{0, 0, 1}
    if h_hat.z < 0.0 { h_hat = v3_scale(h_hat, -1.0) }
    t_hat := v3_norm(v3_cross(h_hat, p1))
    if v3_len(t_hat) < 1e-6 { t_hat = Vec3{0, 1, 0} }
    v1 := v3_scale(t_hat, v1_mag)
    el := state_to_kepler(parent, p1, v1, depart_s)
    if math.abs(el.e - 1.0) < 1e-3 {
        el.e = 0.999
    }
    return el, true
}

// Builds a physical continuous transfer orbit around `.Sun` (interplanetary) or planet (e.g., `.Earth` for Moon/GEO)
// so a craft in transit propagates smoothly along a real conic trajectory from origin to destination.
build_continuous_transfer_orbit :: proc(origin, dest: Body_ID, depart_s, arrive_s: i64) -> (Kepler_Elements, bool) {
    if arrive_s <= depart_s { return {}, false }
    parent, ok_p := transfer_parent_body(origin, dest)
    if !ok_p { return {}, false }

    mu := body_mu(parent)
    if mu <= 0.0 { return {}, false }

    p1, p2: Vec3
    if origin == dest {
        r1 := SOLAR_BODIES[origin].is_moon ? SOLAR_BODIES[origin].orbit.a_km : SOLAR_BODIES[origin].radius_km + 350.0
        r2 := origin == .Earth ? 42_164.0 : r1 * 1.45
        if origin != .Earth && !SOLAR_BODIES[origin].is_moon {
            r2 = SOLAR_BODIES[origin].radius_km * 6.6
        }
        ang := 170.0 * DEG2RAD
        p1 = Vec3{r1, 0.0, 0.0}
        p2 = Vec3{r2 * math.cos(ang), r2 * math.sin(ang), 0.0}
    } else if origin == parent {
        d_pos, d_vel := body_state_in_parent(dest, parent, arrive_s)
        p2 = d_pos
        r_park := origin == .Sun ? 0.35 * AU_KM : SOLAR_BODIES[origin].radius_km + 350.0
        u2 := v3_norm(d_pos)
        h2 := v3_cross(d_pos, d_vel)
        h2_hat := v3_len(h2) > 1e-6 ? v3_norm(h2) : Vec3{0, 0, 1}
        t2 := v3_norm(v3_cross(h2_hat, u2))
        ang := 170.0 * DEG2RAD
        p1 = v3_scale(v3_add(v3_scale(u2, math.cos(ang)), v3_scale(t2, -math.sin(ang))), r_park)
    } else if dest == parent {
        o_pos, o_vel := body_state_in_parent(origin, parent, depart_s)
        p1 = o_pos
        r_park := dest == .Sun ? 0.35 * AU_KM : SOLAR_BODIES[dest].radius_km + 350.0
        u1 := v3_norm(o_pos)
        h1 := v3_cross(o_pos, o_vel)
        h1_hat := v3_len(h1) > 1e-6 ? v3_norm(h1) : Vec3{0, 0, 1}
        t1 := v3_norm(v3_cross(h1_hat, u1))
        ang := 170.0 * DEG2RAD
        p2 = v3_scale(v3_add(v3_scale(u1, math.cos(ang)), v3_scale(t1, math.sin(ang))), r_park)
    } else {
        p1, _ = body_state_in_parent(origin, parent, depart_s)
        p2, _ = body_state_in_parent(dest, parent, arrive_s)
    }

    tof_s := f64(arrive_s - depart_s)
    if v1, _, ok_l := solve_lambert_3d(mu, p1, p2, tof_s, true); ok_l {
        el := state_to_kepler(parent, p1, v1, depart_s)
        min_rp := SOLAR_BODIES[parent].radius_km * 1.04
        if math.abs(el.e - 1.0) >= 1e-3 && kepler_periapsis_km(el) > min_rp && el.e < 4.5 {
            return el, true
        }
    }
    if v1, ok_l2 := lambert_solve_single_rev(mu, p1, p2, tof_s); ok_l2 {
        el := state_to_kepler(parent, p1, v1, depart_s)
        min_rp := SOLAR_BODIES[parent].radius_km * 1.04
        if math.abs(el.e - 1.0) >= 1e-3 && kepler_periapsis_km(el) > min_rp && el.e < 4.5 {
            return el, true
        }
    }

    return vis_viva_fallback_orbit(parent, p1, p2, depart_s)
}

// Estimates the mid-course correction delta-v (m/s) needed to zero out burn execution error prior to arrival.
estimate_mcc_dv_ms :: proc(tr: Active_Transfer) -> f64 {
    err := math.abs(tr.burn_error_frac)
    if err <= 1e-6 { return 0.0 }
    ref_dv := tr.dv_depart_ms > 50.0 ? tr.dv_depart_ms : 2_000.0
    return clamp(ref_dv * err * 1.15, 1.0, 250.0)
}

@(private="file")
apply_missed_flyby_deflection :: proc(u: ^Universe, probe: ^Space_Object, tr: Active_Transfer, arrival_s: i64) -> f64 {
    err := math.abs(tr.burn_error_frac)
    err_scale := 1.0 + err * 45.0

    if tr.dest_object_id != 0 {
        if tgt, ok_t := universe_find_object(u, tr.dest_object_id); ok_t && tgt.alive {
            tgt_p, tgt_v := kepler_to_state(tgt.orbit, arrival_s)
            if tgt.orbit.parent == .Sun {
                base_off := max(45_000.0, SOLAR_BODIES[tr.dest_body].radius_km * 12.0) * err_scale
                miss_vec := Vec3{base_off, base_off * 0.35, 0.0}
                v_excess := Vec3{0.0, 1.8 + err * 12.0, 0.22}
                cand := state_to_kepler(.Sun, v3_add(tgt_p, miss_vec), v3_add(tgt_v, v_excess), arrival_s)
                if cand.e >= 0.95 || cand.a_km <= 0.0 {
                    cand = state_to_kepler(.Sun, v3_add(tgt_p, miss_vec), v3_add(tgt_v, Vec3{0.0, 1.1, 0.12}), arrival_s)
                }
                probe.orbit = cand
            } else {
                par := tgt.orbit.parent
                base_off := SOLAR_BODIES[par].radius_km * 2.4 * err_scale
                miss_vec := Vec3{base_off, base_off * 0.35, 0.0}
                cand := state_to_kepler(par, v3_add(tgt_p, miss_vec), v3_add(tgt_v, Vec3{0.0, 0.45, 0.04}), arrival_s)
                if cand.e >= 0.95 || cand.a_km <= 0.0 {
                    cand = Kepler_Elements{par, max(tgt.orbit.a_km * 1.45, SOLAR_BODIES[par].radius_km * 4.0), 0.38, tgt.orbit.i_rad, tgt.orbit.lan_rad, tgt.orbit.argp_rad, 0.1, arrival_s}
                }
                probe.orbit = cand
            }
            p_probe, _ := kepler_heliocentric_state(probe.orbit, arrival_s)
            p_tgt, _ := kepler_heliocentric_state(tgt.orbit, arrival_s)
            return v3_dist(p_probe, p_tgt)
        }
    }

    dest_b := tr.dest_body
    if dest_b != .Sun && SOLAR_BODIES[dest_b].parent == .Sun {
        dest_p, dest_v := body_heliocentric_state(dest_b, arrival_s)
        b_rad := SOLAR_BODIES[dest_b].radius_km
        offset := Vec3{b_rad * 12.0 * err_scale, b_rad * 4.0 * err_scale, 0.0}
        v_inf_in := Vec3{0.0, 2.2, 0.28}
        b_km := max(b_rad * 2.5, v3_len(offset))
        v_inf_mag := v3_len(v_inf_in)
        turn := clamp(2.0 * math.atan(body_mu(dest_b) / (b_km * v_inf_mag * v_inf_mag)), 0.04, 0.65)
        v_inf_out := Vec3{v_inf_mag * math.sin(turn), v_inf_mag * math.cos(turn), 0.28}
        cand := state_to_kepler(.Sun, v3_add(dest_p, offset), v3_add(dest_v, v_inf_out), arrival_s)
        if cand.e >= 0.95 || cand.a_km <= 0.0 {
            cand = state_to_kepler(.Sun, v3_add(dest_p, offset), v3_add(dest_v, Vec3{0.0, 1.2, 0.12}), arrival_s)
        }
        probe.orbit = cand
        p_probe, _ := kepler_heliocentric_state(probe.orbit, arrival_s)
        return v3_dist(p_probe, dest_p)
    }

    if dest_b == .Sun {
        sun_p := Vec3{0.65 * AU_KM * err_scale, 0.12 * AU_KM, 0.0}
        v_orb := math.sqrt(body_mu(.Sun) / v3_len(sun_p))
        probe.orbit = state_to_kepler(.Sun, sun_p, Vec3{-0.15 * v_orb, 1.08 * v_orb, 0.4}, arrival_s)
        return v3_len(sun_p)
    }

    // Earth / Moon / planetary moon flyby stays in recoverable eccentric orbit around parent body
    par := SOLAR_BODIES[dest_b].is_moon ? SOLAR_BODIES[dest_b].parent : Body_ID.Earth
    if dest_b == .Earth {
        probe.orbit = Kepler_Elements{.Earth, 48_000.0 + 12_000.0 * err_scale, 0.62, 12.0 * DEG2RAD, 0.3, 0.2, 0.0, arrival_s}
        p_rel, _ := kepler_to_state(probe.orbit, arrival_s)
        return v3_len(p_rel)
    }
    rel_p, rel_v := kepler_to_state(SOLAR_BODIES[dest_b].orbit, arrival_s)
    b_rad := SOLAR_BODIES[dest_b].radius_km
    offset := Vec3{b_rad * 8.0 * err_scale, b_rad * 3.0 * err_scale, 0.0}
    cand := state_to_kepler(par, v3_add(rel_p, offset), v3_add(rel_v, Vec3{0.0, 0.55, 0.05}), arrival_s)
    if cand.e >= 0.95 || cand.a_km <= 0.0 {
        cand = Kepler_Elements{par, max(SOLAR_BODIES[dest_b].orbit.a_km * 0.65, SOLAR_BODIES[par].radius_km * 4.0), 0.58, 10.0 * DEG2RAD, 0.2, 0.1, 0.0, arrival_s}
    }
    probe.orbit = cand
    p_rel, _ := kepler_to_state(probe.orbit, arrival_s)
    return v3_dist(p_rel, rel_p)
}

@(private="file")
safe_capture_radius_km :: proc(dest: Body_ID) -> f64 {
    if dest == .Sun { return 0.35 * AU_KM }
    b := SOLAR_BODIES[dest]
    if dest == .Earth {
        // Safe operational LEO below Earth's 1.15 Re inner Van Allen belt edge and above heavy drag.
        return b.radius_km + 750.0
    }
    if b.rad_peak_krad_day > 0.0 && b.rad_outer_r > 0.0 {
        // Park outside intense planetary radiation belts (e.g. 17.5 Rj at Jupiter, 11.5 Rs at Saturn).
        return b.radius_km * (b.rad_outer_r + 1.5)
    }
    return b.radius_km * 3.2
}

// Resolves transfer arrival at `tr.arrive_s` (propagating target phase dynamically, validating burn error and DV).
// Recoverable-first policy: never deletes craft on missed capture; transitions to recoverable drift + safe mode.
// `result.summary` is allocated with `allocator` (default `context.temp_allocator`).
resolve_transfer_arrival :: proc(
    u: ^Universe,
    probe: ^Space_Object,
    tr: ^Active_Transfer,
    now_s: i64,
    allocator := context.temp_allocator,
) -> Transfer_Flight_Result {
    if tr == nil || probe == nil || !probe.alive {
        return Transfer_Flight_Result{
            outcome = .Missed_Insufficient_DV,
            summary = fmt.aprintf("Probe unavailable at arrival.", allocator = allocator),
        }
    }

    tr.completed = true
    arrival_s := tr.arrive_s > 0 ? tr.arrive_s : now_s
    dest_name := SOLAR_BODIES[tr.dest_body].name

    // 1. Check uncorrected burn execution error (>1.8% causes real flyby miss even if capture DV was budgeted)
    if math.abs(tr.burn_error_frac) > BURN_ERROR_MISS_THRESHOLD {
        tr.missed_capture = true
        probe.in_safe_mode = true
        miss_km := apply_missed_flyby_deflection(u, probe, tr^, arrival_s)
        return Transfer_Flight_Result{
            outcome          = .Missed_Execution_Error,
            final_orbit      = probe.orbit,
            dv_spent_ms      = 0.0,
            miss_distance_km = miss_km,
            needs_rescue     = true,
            summary          = fmt.aprintf("%s missed %s by %.0f km due to %.2f%% uncorrected burn error; entered recoverable safe-mode drift.",
                probe.designation, dest_name, miss_km, math.abs(tr.burn_error_frac) * 100.0, allocator = allocator),
        }
    }

    // 2. Check intentional flyby (Auto_Capture_Burn disabled)
    if !(.Auto_Capture_Burn in tr.rules) {
        tr.missed_capture = false
        probe.in_safe_mode = true
        miss_km := apply_missed_flyby_deflection(u, probe, tr^, arrival_s)
        return Transfer_Flight_Result{
            outcome          = .Flyby_Intentional,
            final_orbit      = probe.orbit,
            dv_spent_ms      = 0.0,
            miss_distance_km = miss_km,
            needs_rescue     = false,
            summary          = fmt.aprintf("%s executed intentional flyby past %s (miss %.0f km) onto recoverable drift.",
                probe.designation, dest_name, miss_km, allocator = allocator),
        }
    }

    // 3. Check optional aerocapture hazard/savings
    if tr.target_aerocapture && SOLAR_BODIES[tr.dest_body].atmo_top_km > 0.0 {
        atmo_top := SOLAR_BODIES[tr.dest_body].atmo_top_km
        if tr.target_peri_alt_km > 0.0 && tr.target_peri_alt_km < atmo_top * 0.25 && probe.heat_shield_kg < 20.0 {
            tr.missed_capture = true
            probe.health_pct = min(probe.health_pct, 15.0)
            probe.in_safe_mode = true
            miss_km := apply_missed_flyby_deflection(u, probe, tr^, arrival_s)
            return Transfer_Flight_Result{
                outcome          = .Burned_Up,
                final_orbit      = probe.orbit,
                dv_spent_ms      = 0.0,
                miss_distance_km = miss_km,
                needs_rescue     = true,
                summary          = fmt.aprintf("%s suffered severe thermal overload during %s aeropass without heat shield; hull crippled in safe mode.",
                    probe.designation, dest_name, allocator = allocator),
            }
        }
        aero_dv := max(0.0, tr.dv_capture_ms * 0.35)
        if probe.dv_budget_ms >= aero_dv {
            probe.dv_budget_ms = max(0.0, probe.dv_budget_ms - aero_dv)
            probe.in_safe_mode = false
            dest_r := safe_capture_radius_km(tr.dest_body)
            probe.orbit = Kepler_Elements{tr.dest_body, dest_r, 0.14, 8.0 * DEG2RAD, 0.2, 0.0, 0.0, arrival_s}
            return Transfer_Flight_Result{
                outcome          = .Aerocaptured,
                final_orbit      = probe.orbit,
                dv_spent_ms      = aero_dv,
                miss_distance_km = 0.0,
                needs_rescue     = false,
                summary          = fmt.aprintf("%s aerocaptured at %s using %.0f m/s trim burn.",
                    probe.designation, dest_name, aero_dv, allocator = allocator),
            }
        }
    }

    // 4. Check capture delta-v budget
    if tr.dv_capture_ms > 0.0 && probe.dv_budget_ms < tr.dv_capture_ms {
        tr.missed_capture = true
        probe.in_safe_mode = true
        miss_km := apply_missed_flyby_deflection(u, probe, tr^, arrival_s)
        return Transfer_Flight_Result{
            outcome          = .Missed_Insufficient_DV,
            final_orbit      = probe.orbit,
            dv_spent_ms      = 0.0,
            miss_distance_km = miss_km,
            needs_rescue     = true,
            summary          = fmt.aprintf("%s missed %s capture (needed %.0f m/s, had %.0f m/s); entered recoverable safe-mode drift.",
                probe.designation, dest_name, tr.dv_capture_ms, probe.dv_budget_ms, allocator = allocator),
        }
    }

    // 5. Nominal capture: deduct capture DV and place probe in exact arrival phase!
    dv_spent := max(0.0, tr.dv_capture_ms)
    probe.dv_budget_ms = max(0.0, probe.dv_budget_ms - dv_spent)
    probe.in_safe_mode = false
    tr.missed_capture = false

    miss_km := 0.0
    if tr.dest_object_id != 0 {
        if tgt, ok_t := universe_find_object(u, tr.dest_object_id); ok_t && tgt.alive {
            m_arrive := kepler_mean_anomaly_at(tgt.orbit, arrival_s)
            probe.orbit = tgt.orbit
            probe.orbit.m0_rad = tgt.orbit.e < 1.0 ? wrap_two_pi(m_arrive + 1e-5) : (m_arrive + 1e-5)
            probe.orbit.epoch_s = arrival_s
            p_probe, _ := kepler_heliocentric_state(probe.orbit, arrival_s)
            p_tgt, _ := kepler_heliocentric_state(tgt.orbit, arrival_s)
            miss_km = v3_dist(p_probe, p_tgt)
        } else {
            dest_r := safe_capture_radius_km(tr.dest_body)
            probe.orbit = Kepler_Elements{tr.dest_body, dest_r, 0.04, 8.0 * DEG2RAD, 0.2, 0.0, 0.0, arrival_s}
        }
    } else {
        dest_r := safe_capture_radius_km(tr.dest_body)
        probe.orbit = Kepler_Elements{tr.dest_body, dest_r, 0.04, 8.0 * DEG2RAD, 0.2, 0.0, 0.0, arrival_s}
    }

    return Transfer_Flight_Result{
        outcome          = .Captured,
        final_orbit      = probe.orbit,
        dv_spent_ms      = dv_spent,
        miss_distance_km = miss_km,
        needs_rescue     = false,
        summary          = fmt.aprintf("%s captured at %s (spent %.0f m/s, remaining %.0f m/s).",
            probe.designation, dest_name, dv_spent, probe.dv_budget_ms, allocator = allocator),
    }
}

// Appends a `.Rescue_Recovery` contract for a probe in safe-mode / missed-capture / derelict state.
// Clones all strings with `context.allocator` so `agency_destroy` frees them cleanly with zero leaks.
spawn_rescue_contract :: proc(ag: ^Agency, probe: Space_Object, now_s: i64) -> bool {
    if ag == nil || !probe.alive { return false }
    if !probe.in_safe_mode && !probe.rad_fault && probe.kind != .Derelict_Spacecraft && probe.derelict_state == .None && probe.health_pct >= 75.0 {
        return false
    }
    for c in ag.contracts {
        if !c.completed && c.category == .Rescue_Recovery && c.target_id == probe.id {
            return false
        }
    }

    tier := Mission_Tier.Interplanetary_Months
    reward := i64(2_400_000)
    switch probe.orbit.parent {
    case .Earth:
        if probe.orbit.a_km < 12_000.0 {
            tier = .LEO_Hours
            reward = 650_000
        } else {
            tier = .Cislunar_Days
            reward = 1_250_000
        }
    case .Moon:
        tier = .Cislunar_Days
        reward = 1_250_000
    case .Jupiter, .Saturn, .Uranus, .Neptune:
        tier = .Outer_System_Years
        reward = 4_200_000
    case .Sun, .Mercury, .Venus, .Mars, .Phobos, .Deimos, .Ceres, .Io, .Europa, .Ganymede, .Callisto, .Titan, .Enceladus:
        tier = .Interplanetary_Months
        reward = 2_400_000
    }

    cid := ag.next_contract_id
    ag.next_contract_id += 1
    parent_name := SOLAR_BODIES[probe.orbit.parent].name
    append(&ag.contracts, Contract{
        id         = cid,
        category   = .Rescue_Recovery,
        tier       = tier,
        client     = strings.clone("Orbital Search & Rescue"),
        title      = fmt.aprintf("RESCUE %s", probe.designation),
        brief      = fmt.aprintf("Rendezvous with safe-mode craft %s orbiting %s (logged T+%d) and restore attitude/propellant.", probe.designation, parent_name, now_s),
        target_id  = probe.id,
        reward_usd = reward,
    })
    return true
}
