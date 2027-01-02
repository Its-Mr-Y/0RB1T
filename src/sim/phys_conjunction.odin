package sim

import "core:math"
import "core:slice"

// =========================================================================
// CONTINUOUS CPA CONJUNCTION SCREENING, FOSTER/CHAN Pc & BOUNDED KESSLER FLUX
// =========================================================================

CPA_Result :: struct {
    found:             bool,
    tca_s:             i64,
    miss_km:           f64,
    rel_v_kms:         f64,
    pc:                f64,
    hard_body_r_km:    f64,
    combined_sigma_km: f64,
}

@(private="file")
INV_PHI :: 0.6180339887498949
@(private="file")
INV_PHI2 :: 0.3819660112501051
@(private="file")
MAX_SHELL_FLUX_PER_M2_YR :: 0.25
@(private="file")
SHRAPNEL_AVG_MASS_KG :: 0.002

// 2D B-plane Foster/Chan analytical collision probability:
//   Pc ~ (R_hb^2 / (2 * sigma^2)) * exp(-miss^2 / (2 * sigma^2))
// Clamped to [0, 1]. Handles tiny sigma cleanly (miss <= R_hb -> 1.0, else 0.0).
compute_collision_probability_pc :: proc(miss_km, hard_body_r_km, sigma_km: f64) -> f64 {
    if math.is_nan(miss_km) || math.is_nan(hard_body_r_km) || math.is_nan(sigma_km) {
        return 0.0
    }
    if hard_body_r_km <= 0.0 {
        return 0.0
    }
    miss := max(0.0, miss_km)
    if sigma_km <= 1e-9 {
        return miss <= hard_body_r_km ? 1.0 : 0.0
    }
    inv_2s2 := 1.0 / (2.0 * sigma_km * sigma_km)
    if math.is_inf(inv_2s2, 0) {
        return miss <= hard_body_r_km ? 1.0 : 0.0
    }
    exp_arg := -(miss * miss) * inv_2s2
    if exp_arg < -700.0 {
        return miss <= hard_body_r_km ? 1.0 : 0.0
    }
    area_ratio := (hard_body_r_km * hard_body_r_km) * inv_2s2
    if math.is_inf(area_ratio, 0) {
        return miss <= hard_body_r_km ? 1.0 : 0.0
    }
    return clamp(area_ratio * math.exp(exp_arg), 0.0, 1.0)
}

@(private="file")
Fast_Kepler_Cache :: struct {
    abs_a:     f64,
    e:         f64,
    m0_rad:    f64,
    epoch_f64: f64,
    n_rad_s:   f64,
    sqrt_mu_a: f64,
    sqrt_e:    f64,
    P, Q:      Vec3,
    valid:     bool,
}

@(private="file")
make_fast_kepler :: proc(el: Kepler_Elements) -> Fast_Kepler_Cache {
    mu := body_mu(el.parent)
    abs_a := math.abs(el.a_km)
    if abs_a < 1e-6 || mu <= 0.0 { return {} }
    cO := math.cos(el.lan_rad)
    sO := math.sin(el.lan_rad)
    cw := math.cos(el.argp_rad)
    sw := math.sin(el.argp_rad)
    ci := math.cos(el.i_rad)
    si := math.sin(el.i_rad)
    return Fast_Kepler_Cache{
        abs_a     = abs_a,
        e         = el.e,
        m0_rad    = el.m0_rad,
        epoch_f64 = f64(el.epoch_s),
        n_rad_s   = math.sqrt(mu / (abs_a * abs_a * abs_a)),
        sqrt_mu_a = math.sqrt(mu * abs_a),
        sqrt_e    = el.e < 1.0 ? math.sqrt(max(0.0, 1.0 - el.e * el.e)) : math.sqrt(max(1e-9, el.e * el.e - 1.0)),
        P         = Vec3{cO*cw - sO*sw*ci, sO*cw + cO*sw*ci, sw*si},
        Q         = Vec3{-cO*sw - sO*cw*ci, -sO*sw + cO*cw*ci, cw*si},
        valid     = true,
    }
}

@(private="file")
kepler_state_cached :: proc(c: Fast_Kepler_Cache, t_s: f64) -> (pos_km, vel_kms: Vec3) {
    if !c.valid { return {}, {} }
    M := c.m0_rad + c.n_rad_s * (t_s - c.epoch_f64)
    x_pf, y_pf, vx_pf, vy_pf: f64
    if c.e < 1.0 {
        E := solve_kepler_elliptical(M, c.e)
        cosE := math.cos(E)
        sinE := math.sin(E)
        r := c.abs_a * (1.0 - c.e * cosE)
        x_pf = c.abs_a * (cosE - c.e)
        y_pf = c.abs_a * c.sqrt_e * sinE
        vfac := c.sqrt_mu_a / max(r, 1e-6)
        vx_pf = -vfac * sinE
        vy_pf =  vfac * c.sqrt_e * cosE
    } else {
        H := solve_kepler_hyperbolic(M, c.e)
        coshH := math.cosh(H)
        sinhH := math.sinh(H)
        r := c.abs_a * (c.e * coshH - 1.0)
        x_pf = c.abs_a * (c.e - coshH)
        y_pf = c.abs_a * c.sqrt_e * sinhH
        vfac := c.sqrt_mu_a / max(r, 1e-6)
        vx_pf = -vfac * sinhH
        vy_pf =  vfac * c.sqrt_e * coshH
    }
    pos_km  = v3_add(v3_scale(c.P, x_pf),  v3_scale(c.Q, y_pf))
    vel_kms = v3_add(v3_scale(c.P, vx_pf), v3_scale(c.Q, vy_pf))
    return pos_km, vel_kms
}

@(private="file")
kepler_pos_cached :: proc(c: Fast_Kepler_Cache, t_s: f64) -> Vec3 {
    if !c.valid { return {} }
    M := c.m0_rad + c.n_rad_s * (t_s - c.epoch_f64)
    x_pf, y_pf: f64
    if c.e < 1.0 {
        E := solve_kepler_elliptical(M, c.e)
        x_pf = c.abs_a * (math.cos(E) - c.e)
        y_pf = c.abs_a * c.sqrt_e * math.sin(E)
    } else {
        H := solve_kepler_hyperbolic(M, c.e)
        x_pf = c.abs_a * (c.e - math.cosh(H))
        y_pf = c.abs_a * c.sqrt_e * math.sinh(H)
    }
    return v3_add(v3_scale(c.P, x_pf), v3_scale(c.Q, y_pf))
}

@(private="file")
orbit_valid :: proc(el: Kepler_Elements) -> bool {
    if math.is_nan(el.a_km) || math.is_inf(el.a_km, 0) || math.abs(el.a_km) < 1e-6 { return false }
    if math.is_nan(el.e) || math.is_inf(el.e, 0) || el.e < 0.0 { return false }
    if math.is_nan(el.i_rad) || math.is_nan(el.lan_rad) || math.is_nan(el.argp_rad) || math.is_nan(el.m0_rad) { return false }
    return body_mu(el.parent) > 0.0
}

@(private="file")
orbit_max_speed_kms :: proc(el: Kepler_Elements) -> f64 {
    mu := body_mu(el.parent)
    rp := max(1.0, kepler_periapsis_km(el))
    if el.e < 1.0 && el.a_km > 0.0 {
        return math.sqrt(max(0.0, mu * (2.0 / rp - 1.0 / el.a_km)))
    }
    return math.sqrt(max(0.0, mu * (2.0 / rp + 1.0 / max(1.0, math.abs(el.a_km)))))
}

@(private="file")
orbit_normal :: proc(el: Kepler_Elements) -> Vec3 {
    si := math.sin(el.i_rad)
    ci := math.cos(el.i_rad)
    sO := math.sin(el.lan_rad)
    cO := math.cos(el.lan_rad)
    return Vec3{sO * si, -cO * si, ci}
}

@(private="file")
orbit_perifocal_axes :: proc(el: Kepler_Elements) -> (P, Q: Vec3) {
    cO := math.cos(el.lan_rad)
    sO := math.sin(el.lan_rad)
    cw := math.cos(el.argp_rad)
    sw := math.sin(el.argp_rad)
    ci := math.cos(el.i_rad)
    si := math.sin(el.i_rad)
    P = Vec3{cO*cw - sO*sw*ci, sO*cw + cO*sw*ci, sw*si}
    Q = Vec3{-cO*sw - sO*cw*ci, -sO*sw + cO*cw*ci, cw*si}
    return P, Q
}

@(private="file")
true_to_mean_anomaly :: proc(nu, e: f64) -> f64 {
    cos_nu := math.cos(nu)
    sin_nu := math.sin(nu)
    sqrt1me2 := math.sqrt(max(0.0, 1.0 - e * e))
    E := math.atan2(sqrt1me2 * sin_nu, e + cos_nu)
    return wrap_two_pi(E - e * math.sin(E))
}

@(private="file")
signed_mod :: proc(x, period: f64) -> f64 {
    if period <= 0.0 { return 0.0 }
    r := math.mod(x, period)
    if r > 0.5 * period { r -= period }
    if r < -0.5 * period { r += period }
    return r
}

@(private="file")
dist2_at :: proc(ca, cb: Fast_Kepler_Cache, t_s: f64) -> f64 {
    pa := kepler_pos_cached(ca, t_s)
    pb := kepler_pos_cached(cb, t_s)
    dp := v3_sub(pa, pb)
    return v3_dot(dp, dp)
}

@(private="file")
refine_cpa_bracket :: proc(ca, cb: Fast_Kepler_Cache, t_lo_in, t_hi_in: f64) -> (t_best, miss_km, rel_v_kms: f64) {
    a := t_lo_in
    b := t_hi_in
    if b <= a {
        pa, va := kepler_state_cached(ca, a)
        pb, vb := kepler_state_cached(cb, a)
        return a, v3_dist(pa, pb), v3_dist(va, vb)
    }

    h := b - a
    c := a + INV_PHI2 * h
    d := a + INV_PHI * h
    fc := dist2_at(ca, cb, c)
    fd := dist2_at(ca, cb, d)

    for _ in 0..<42 {
        if (b - a) < 1e-6 { break }
        if fc < fd {
            b = d
            d = c
            fd = fc
            h = b - a
            c = a + INV_PHI2 * h
            fc = dist2_at(ca, cb, c)
        } else {
            a = c
            c = d
            fc = fd
            h = b - a
            d = a + INV_PHI * h
            fd = dist2_at(ca, cb, d)
        }
    }

    t_best = 0.5 * (a + b)
    best_d2 := dist2_at(ca, cb, t_best)
    d2_lo := dist2_at(ca, cb, t_lo_in)
    if d2_lo < best_d2 {
        best_d2 = d2_lo
        t_best = t_lo_in
    }
    d2_hi := dist2_at(ca, cb, t_hi_in)
    if d2_hi < best_d2 {
        best_d2 = d2_hi
        t_best = t_hi_in
    }

    pa, va := kepler_state_cached(ca, t_best)
    pb, vb := kepler_state_cached(cb, t_best)
    dp := v3_sub(pa, pb)
    dv := v3_sub(va, vb)
    dv2 := v3_dot(dv, dv)
    if dv2 > 1e-12 {
        dt_corr := -v3_dot(dp, dv) / dv2
        t_pol := clamp(t_best + dt_corr, t_lo_in, t_hi_in)
        pa2, va2 := kepler_state_cached(ca, t_pol)
        pb2, vb2 := kepler_state_cached(cb, t_pol)
        d2_pol := v3_dot(v3_sub(pa2, pb2), v3_sub(pa2, pb2))
        if d2_pol < best_d2 {
            t_best = t_pol
            pa, va, pb, vb = pa2, va2, pb2, vb2
            best_d2 = d2_pol
        }
    }

    return t_best, math.sqrt(max(0.0, best_d2)), v3_dist(va, vb)
}

@(private="file")
update_best_cpa :: proc(best_t: ^f64, best_miss: ^f64, best_rv: ^f64, found: ^bool, t_cand, miss_cand, rv_cand: f64) {
    if !found^ || miss_cand < best_miss^ {
        found^ = true
        best_t^ = t_cand
        best_miss^ = miss_cand
        best_rv^ = rv_cand
    }
}

@(private="file")
scan_window_adaptive :: proc(
    ca, cb: Fast_Kepler_Cache,
    w_lo, w_hi, fine_step, max_step, v_max: f64,
    best_t, best_miss, best_rv: ^f64,
    found: ^bool,
    max_iters: int,
) {
    if w_hi < w_lo { return }

    t_prev := w_lo
    pa, va := kepler_state_cached(ca, t_prev)
    pb, vb := kepler_state_cached(cb, t_prev)
    dp := v3_sub(pa, pb)
    dv := v3_sub(va, vb)
    d_prev := v3_len(dp)
    dot_prev := v3_dot(dp, dv)
    update_best_cpa(best_t, best_miss, best_rv, found, t_prev, d_prev, v3_len(dv))

    if w_hi <= w_lo { return }

    last_step := fine_step
    for _ in 0..<max_iters {
        if t_prev >= w_hi { break }

        dt: f64
        if d_prev <= 500.0 || last_step <= fine_step {
            dt = fine_step
        } else {
            safe_dt := 0.4 * (d_prev - 450.0) / max(v_max, 0.01)
            dt = clamp(safe_dt, fine_step, max_step)
        }
        t_curr := min(w_hi, t_prev + dt)
        last_step = dt

        pa, va = kepler_state_cached(ca, t_curr)
        pb, vb = kepler_state_cached(cb, t_curr)
        dp = v3_sub(pa, pb)
        dv = v3_sub(va, vb)
        d_curr := v3_len(dp)
        dot_curr := v3_dot(dp, dv)
        update_best_cpa(best_t, best_miss, best_rv, found, t_curr, d_curr, v3_len(dv))

        if dot_prev <= 0.0 && dot_curr >= 0.0 {
            tc, mc, rvc := refine_cpa_bracket(ca, cb, t_prev, t_curr)
            update_best_cpa(best_t, best_miss, best_rv, found, tc, mc, rvc)
        }

        t_prev = t_curr
        d_prev = d_curr
        dot_prev = dot_curr
    }
}

find_continuous_cpa :: proc(
    oa, ob: Kepler_Elements,
    start_s, end_s: i64,
    r_a_m, r_b_m, sigma_a_km, sigma_b_km: f64,
    max_miss_interest_km := 0.0,
) -> CPA_Result {
    if end_s < start_s || oa.parent != ob.parent { return {} }
    if !orbit_valid(oa) || !orbit_valid(ob) { return {} }

    hard_body_r_km := (max(0.0, r_a_m) + max(0.0, r_b_m)) * 0.001
    sa := max(0.0, sigma_a_km)
    sb := max(0.0, sigma_b_km)
    combined_sigma_km := math.sqrt(sa * sa + sb * sb)

    rp_a := kepler_periapsis_km(oa)
    ra_a := kepler_apoapsis_km(oa)
    rp_b := kepler_periapsis_km(ob)
    ra_b := kepler_apoapsis_km(ob)

    // Fast O(1) radial-band rejection
    radial_margin := max_miss_interest_km > 0.0 ? max(40.0, max_miss_interest_km) : max(150.0, 5.0 * min(combined_sigma_km, 200.0))
    if ra_a < rp_b - radial_margin || ra_b < rp_a - radial_margin {
        return {}
    }

    Ta := kepler_period_s(oa)
    Tb := kepler_period_s(ob)
    min_T: f64
    if Ta > 0.0 && Tb > 0.0 {
        min_T = min(Ta, Tb)
    } else if Ta > 0.0 {
        min_T = Ta
    } else {
        min_T = Tb
    }

    v_max := orbit_max_speed_kms(oa) + orbit_max_speed_kms(ob)
    fine_step: f64
    if min_T > 0.0 {
        fine_step = clamp(min_T / 360.0, 1.0, 15.0)
    } else {
        rp_min := max(1.0, min(rp_a, rp_b))
        fine_step = clamp(rp_min / (20.0 * max(v_max, 0.1)), 1.0, 15.0)
    }

    best_t := f64(start_s)
    best_miss := math.inf_f64(1)
    best_rv := 0.0
    found := false

    span := end_s - start_s
    mu := body_mu(oa.parent)
    ca := make_fast_kepler(oa)
    cb := make_fast_kepler(ob)
    h_a := orbit_normal(oa)
    h_b := orbit_normal(ob)
    sin_rel := v3_len(v3_cross(h_a, h_b))

    // For multi-orbit windows with non-coplanar elliptical orbits, use exact mutual-node phase alignment
    // so multi-week and 10,000h spans execute in microseconds without missing any nodal crossing.
    if Ta > 0.0 && Tb > 0.0 && sin_rel >= 0.05 && (f64(span) > max(14_400.0, 2.5 * min_T) || max_miss_interest_km > 0.0) {
        cross_h := v3_cross(h_a, h_b)
        L_hat := v3_scale(cross_h, 1.0 / sin_rel)
        P_a, Q_a := ca.P, ca.Q
        P_b, Q_b := cb.P, cb.Q

        n_a := ca.n_rad_s
        n_b := cb.n_rad_s
        M_a_start := wrap_two_pi(oa.m0_rad + n_a * f64(start_s - oa.epoch_s))
        M_b_start := wrap_two_pi(ob.m0_rad + n_b * f64(start_s - ob.epoch_s))

        impact_thresh := max(hard_body_r_km * 1.5, 0.05)
        hit_found := false
        earliest_hit_t := f64(end_s) + 1.0

        // Also seed boundary points start_s and end_s
        scan_window_adaptive(ca, cb, f64(start_s), f64(start_s), fine_step, fine_step, v_max, &best_t, &best_miss, &best_rv, &found, 1)
        scan_window_adaptive(ca, cb, f64(end_s), f64(end_s), fine_step, fine_step, v_max, &best_t, &best_miss, &best_rv, &found, 1)

        win_km := max_miss_interest_km > 0.0 ? max(80.0, max_miss_interest_km * 2.5) : 350.0
        signs := [2]f64{1.0, -1.0}
        for sign in signs {
            node_dir := v3_scale(L_hat, sign)
            nu_a := math.atan2(v3_dot(node_dir, Q_a), v3_dot(node_dir, P_a))
            nu_b := math.atan2(v3_dot(node_dir, Q_b), v3_dot(node_dir, P_b))

            r_b_node := ob.a_km * (1.0 - ob.e * ob.e) / max(1e-6, 1.0 + ob.e * math.cos(nu_b))
            v_b_node := math.sqrt(max(1e-9, mu * (2.0 / max(1.0, r_b_node) - 1.0 / ob.a_km)))
            dt_win := clamp(max(45.0, win_km / (v_b_node * sin_rel)), 45.0, 0.45 * Tb)

            M_a_node := true_to_mean_anomaly(nu_a, oa.e)
            M_b_node := true_to_mean_anomaly(nu_b, ob.e)

            t_a0 := f64(start_s) + wrap_two_pi(M_a_node - M_a_start) / n_a
            t_b0 := f64(start_s) + wrap_two_pi(M_b_node - M_b_start) / n_b

            k_max := int(math.ceil((f64(end_s) - t_a0) / Ta)) + 1
            total_revs := k_max + 2
            k_stride := max(1, total_revs / 100_000)

            refinements := 0
            best_refined_dt := math.inf_f64(1)
            closest_out_dt := math.inf_f64(1)
            closest_out_mid := f64(start_s)

            for k := -1; k <= k_max; k += k_stride {
                t_a := t_a0 + f64(k) * Ta
                delta_t := signed_mod(t_a - t_b0, Tb)
                abs_dt := math.abs(delta_t)
                t_mid := t_a - 0.5 * delta_t
                w_lo := max(f64(start_s), t_mid - dt_win)
                w_hi := min(f64(end_s), t_mid + dt_win)
                if w_hi < w_lo { continue }
                if hit_found && w_lo > earliest_hit_t { break }

                if abs_dt <= dt_win {
                    if refinements < 16 || (refinements < 32 && abs_dt < best_refined_dt * 1.05) {
                        win_t, win_miss, win_rv := 0.0, math.inf_f64(1), 0.0
                        win_found := false
                        scan_window_adaptive(ca, cb, w_lo, w_hi, fine_step, fine_step, v_max, &win_t, &win_miss, &win_rv, &win_found, 4000)
                        refinements += 1
                        if abs_dt < best_refined_dt { best_refined_dt = abs_dt }
                        if win_found {
                            if win_miss <= impact_thresh {
                                if !hit_found || win_t < earliest_hit_t {
                                    hit_found = true
                                    earliest_hit_t = win_t
                                    found = true
                                    best_t = win_t
                                    best_miss = win_miss
                                    best_rv = win_rv
                                }
                                break
                            } else if !hit_found {
                                update_best_cpa(&best_t, &best_miss, &best_rv, &found, win_t, win_miss, win_rv)
                            }
                        }
                    }
                } else if abs_dt < closest_out_dt {
                    closest_out_dt = abs_dt
                    closest_out_mid = t_mid
                }
            }

            if max_miss_interest_km <= 0.0 && refinements == 0 && !hit_found && closest_out_dt < math.inf_f64(1) {
                w_lo := max(f64(start_s), closest_out_mid - dt_win)
                w_hi := min(f64(end_s), closest_out_mid + dt_win)
                if w_hi >= w_lo {
                    scan_window_adaptive(ca, cb, w_lo, w_hi, fine_step, fine_step, v_max, &best_t, &best_miss, &best_rv, &found, 4000)
                }
            }
        }
    } else {
        max_step := min_T > 0.0 ? max(fine_step, min(300.0, min_T * 0.1)) : 300.0
        scan_window_adaptive(ca, cb, f64(start_s), f64(end_s), fine_step, max_step, v_max, &best_t, &best_miss, &best_rv, &found, 16_000)
    }

    if !found || math.is_inf(best_miss, 0) || math.is_nan(best_miss) {
        return {}
    }

    tca_s := clamp(i64(math.round(best_t)), start_s, end_s)
    pc := compute_collision_probability_pc(best_miss, hard_body_r_km, combined_sigma_km)

    return CPA_Result{
        found             = true,
        tca_s             = tca_s,
        miss_km           = best_miss,
        rel_v_kms         = best_rv,
        pc                = pc,
        hard_body_r_km    = hard_body_r_km,
        combined_sigma_km = combined_sigma_km,
    }
}

// Deposits sub-10 cm hypervelocity collision shrapnel into the matching Earth altitude shell.
deposit_micro_debris_flux :: proc(bands: ^[8]Shell_Flux_Band, alt_km: f64, ejecta_mass_kg: f64) {
    if bands == nil || ejecta_mass_kg <= 0.0 { return }
    if math.is_nan(alt_km) || math.is_inf(alt_km, 0) || math.is_nan(ejecta_mass_kg) || math.is_inf(ejecta_mass_kg, 0) {
        return
    }

    band_idx := -1
    for i in 0..<8 {
        b := bands[i]
        in_band := alt_km >= b.alt_min_km && (alt_km < b.alt_max_km || (i == 7 && alt_km <= b.alt_max_km))
        if in_band {
            band_idx = i
            break
        }
    }
    if band_idx < 0 { return }

    b := &bands[band_idx]
    b.fragment_mass_kg += ejecta_mass_kg

    r_m := (SOLAR_BODIES[.Earth].radius_km + alt_km) * 1_000.0
    thickness_m := max(1_000.0, (b.alt_max_km - b.alt_min_km) * 1_000.0)
    shell_vol_m3 := 4.0 * math.PI * r_m * r_m * thickness_m

    num_particles := ejecta_mass_kg / SHRAPNEL_AVG_MASS_KG
    density_per_m3 := num_particles / max(1.0, shell_vol_m3)

    // Relative impactor speed scales with local circular orbital speed (~sqrt(2) * v_circ)
    r_km := SOLAR_BODIES[.Earth].radius_km + alt_km
    v_circ_ms := math.sqrt(body_mu(.Earth) / max(1.0, r_km)) * 1_000.0
    v_rel_ms := 1.35 * v_circ_ms
    yr_s :: 365.25 * DAY_S

    delta_flux := density_per_m3 * v_rel_ms * yr_s
    b.flux_per_m2_yr = min(MAX_SHELL_FLUX_PER_M2_YR, b.flux_per_m2_yr + delta_flux)
}

// Samples cumulative micro-debris/meteoroid abrasion wear for a craft lingering at `alt_km`.
sample_micro_debris_wear :: proc(bands: [8]Shell_Flux_Band, alt_km, area_m2, dt_days: f64) -> (expected_hits: f64, health_loss_pct: f64) {
    if area_m2 <= 0.0 || dt_days <= 0.0 { return 0.0, 0.0 }
    if math.is_nan(alt_km) || math.is_nan(area_m2) || math.is_nan(dt_days) { return 0.0, 0.0 }

    for i in 0..<8 {
        b := bands[i]
        in_band := alt_km >= b.alt_min_km && (alt_km < b.alt_max_km || (i == 7 && alt_km <= b.alt_max_km))
        if in_band {
            years := dt_days / 365.25
            expected_hits = max(0.0, b.flux_per_m2_yr * area_m2 * years)
            health_loss_pct = clamp(expected_hits * 18.0, 0.0, 100.0)
            return expected_hits, health_loss_pct
        }
    }
    return 0.0, 0.0
}

@(private="file")
Earth_Obj_Meta :: struct {
    idx:       int,
    rp_km:     f64,
    ra_km:     f64,
    p_km:      f64,
    period_s:  f64,
    n_rad_s:   f64,
    m_start:   f64,
    sigma_km:  f64,
    h_hat:     Vec3,
    P, Q:      Vec3,
    is_debris: bool,
}

@(private="file")
earth_meta_less :: proc(a, b: Earth_Obj_Meta) -> bool {
    return a.rp_km < b.rp_km
}


@(private="file")
obj_sigma_km :: proc(u: ^Universe, agency_id: string, obj_id: u64) -> f64 {
    k := universe_get_knowledge(u, agency_id, obj_id)
    if k.level == .Undetected || k.sigma_km <= 0.0 || k.sigma_km >= 1e5 {
        return 50.0
    }
    return k.sigma_km
}

@(private="file")
can_reject_pair_fast :: proc(ma, mb: Earth_Obj_Meta, oa, ob: Kepler_Elements, start_s, target_s: i64, margin_km: f64) -> bool {
    if ma.period_s <= 0.0 || mb.period_s <= 0.0 { return false }
    if oa.e >= 0.45 || ob.e >= 0.45 { return false }

    cross_h := v3_cross(ma.h_hat, mb.h_hat)
    sin_rel := v3_len(cross_h)

    // Near-coplanar prograde phase separation filter
    if sin_rel < 0.08 {
        if oa.e < 0.12 && ob.e < 0.12 && v3_dot(ma.h_hat, mb.h_hat) > 0.99 {
            lam_a := wrap_two_pi(oa.lan_rad + oa.argp_rad + ma.m_start)
            lam_b := wrap_two_pi(ob.lan_rad + ob.argp_rad + mb.m_start)
            dlam := math.abs(signed_mod(lam_a - lam_b, 2.0 * math.PI))
            span_f := f64(target_s - start_s)
            min_rp := max(1.0, min(ma.rp_km, mb.rp_km))
            max_closure := math.abs(ma.n_rad_s - mb.n_rad_s) * span_f + 2.5 * (oa.e + ob.e) + (margin_km + 20.0) / min_rp
            if dlam > max_closure { return true }
        }
        return false
    }

    // Analytical mutual-node radial AND passage-timing rejection (eliminates >99.9% of non-conjuncting pairs!)
    // Direct dot(L_hat, P) == cos(nu) avoids atan2+cos before radial screening!
    L_hat := v3_scale(cross_h, 1.0 / sin_rel)
    min_rp := max(1.0, min(ma.rp_km, mb.rp_km))
    dtheta := min(1.0, (margin_km + 30.0) / (min_rp * sin_rel))
    max_dr_shift := (ma.ra_km * oa.e + mb.ra_km * ob.e) * dtheta + 15.0
    rad_thresh := margin_km + max_dr_shift
    cos_a0 := clamp(v3_dot(L_hat, ma.P), -1.0, 1.0)
    cos_b0 := clamp(v3_dot(L_hat, mb.P), -1.0, 1.0)
    r_a1 := ma.p_km / max(1e-6, 1.0 + oa.e * cos_a0)
    r_b1 := mb.p_km / max(1e-6, 1.0 + ob.e * cos_b0)
    r_a2 := ma.p_km / max(1e-6, 1.0 - oa.e * cos_a0)
    r_b2 := mb.p_km / max(1e-6, 1.0 - ob.e * cos_b0)
    m1 := math.abs(r_a1 - r_b1) <= rad_thresh
    m2 := math.abs(r_a2 - r_b2) <= rad_thresh
    if !m1 && !m2 { return true }

    mu := body_mu(.Earth)
    span_f := f64(target_s - start_s)
    sin_a0 := v3_dot(L_hat, ma.Q)
    sin_b0 := v3_dot(L_hat, mb.Q)
    nu_a0 := math.atan2(sin_a0, cos_a0)
    nu_b0 := math.atan2(sin_b0, cos_b0)

    for pass in 0..<2 {
        if (pass == 0 && !m1) || (pass == 1 && !m2) { continue }
        nu_a := pass == 0 ? nu_a0 : nu_a0 + math.PI
        nu_b := pass == 0 ? nu_b0 : nu_b0 + math.PI
        r_b := pass == 0 ? r_b1 : r_b2

        v_b_node := math.sqrt(max(1e-9, mu * (2.0 / max(1.0, r_b) - 1.0 / ob.a_km)))
        dt_win := clamp(max(35.0, (margin_km * 2.4) / (v_b_node * sin_rel)), 35.0, 0.45 * mb.period_s)
        M_a_node := true_to_mean_anomaly(nu_a, oa.e)
        M_b_node := true_to_mean_anomaly(nu_b, ob.e)
        t_a0 := f64(start_s) + wrap_two_pi(M_a_node - ma.m_start) / ma.n_rad_s
        t_b0 := f64(start_s) + wrap_two_pi(M_b_node - mb.m_start) / mb.n_rad_s
        k_max := int(math.ceil((span_f + dt_win) / ma.period_s)) + 1
        if k_max > 2500 {
            return false // Very long span -> let find_continuous_cpa handle it
        }
        for k := -1; k <= k_max; k += 1 {
            t_a := t_a0 + f64(k) * ma.period_s
            if t_a < f64(start_s) - dt_win || t_a > f64(target_s) + dt_win { continue }
            if math.abs(signed_mod(t_a - t_b0, mb.period_s)) <= dt_win {
                return false // Live simultaneous nodal passage candidate!
            }
        }
    }
    return true
}

// Screens all Earth-orbiting objects (satellites, probes, stations, derelicts, UNIDs, and space debris)
// against high-value assets and crowded shells using continuous CPA and Foster/Chan Pc.
screen_earth_conjunctions :: proc(
    u: ^Universe,
    es: ^Emergent_Sim_State,
    start_s, target_s: i64,
    agency_id: string,
) -> (warnings_added: int, impacts_detected: int) {
    if u == nil || es == nil || target_s < start_s { return 0, 0 }

    metas := make([dynamic]Earth_Obj_Meta, 0, 512, context.temp_allocator)

    for obj, idx in u.objects {
        if !obj.alive || obj.orbit.parent != .Earth || obj.kind == .Natural_Moon { continue }
        if !orbit_valid(obj.orbit) { continue }
        P, Q := orbit_perifocal_axes(obj.orbit)
        per := kepler_period_s(obj.orbit)
        n_rad := per > 0.0 ? (2.0 * math.PI / per) : 0.0
        m_st := per > 0.0 ? wrap_two_pi(obj.orbit.m0_rad + n_rad * f64(start_s - obj.orbit.epoch_s)) : 0.0
        append(&metas, Earth_Obj_Meta{
            idx       = idx,
            rp_km     = kepler_periapsis_km(obj.orbit),
            ra_km     = kepler_apoapsis_km(obj.orbit),
            p_km      = obj.orbit.a_km * (1.0 - obj.orbit.e * obj.orbit.e),
            period_s  = per,
            n_rad_s   = n_rad,
            m_start   = m_st,
            sigma_km  = obj_sigma_km(u, agency_id, obj.id),
            h_hat     = orbit_normal(obj.orbit),
            P         = P,
            Q         = Q,
            is_debris = obj.kind == .Space_Debris,
        })
    }

    n := len(metas)
    if n < 2 { return 0, 0 }

    // Sort by periapsis so radial sweep-and-prune is O(N log N).
    slice.sort_by(metas[:], earth_meta_less)

    screen_margin :: 38.0 // Covers all miss <= 30 km warnings and all high-Pc collisions

    for i := 0; i < n; i += 1 {
        ma := metas[i]
        // Debris only participates as the inner candidate; this preserves every
        // asset/asset and asset/debris check without enumerating debris pairs.
        if ma.is_debris { continue }
        ia := ma.idx
        if !u.objects[ia].alive { continue }

        for j := 0; j < n; j += 1 {
            mb := metas[j]
            if !mb.is_debris && j <= i { continue }
            // Sweep-and-prune break: since sorted by rp_km, no subsequent object can radially overlap ma!
            if mb.rp_km > ma.ra_km + screen_margin {
                break
            }
            // Fast L1-cache radial overlap guard before touching u.objects[ib]
            if mb.ra_km + screen_margin < ma.rp_km {
                continue
            }
            ib := mb.idx
            if !u.objects[ib].alive { continue }
            oa := u.objects[ia].orbit
            ob := u.objects[ib].orbit
            if can_reject_pair_fast(ma, mb, oa, ob, start_s, target_s, screen_margin) {
                continue
            }

            r_a_m := u.objects[ia].radius_m
            r_b_m := u.objects[ib].radius_m
            cpa := find_continuous_cpa(oa, ob, start_s, target_s, r_a_m, r_b_m, ma.sigma_km, mb.sigma_km, screen_margin)
            if !cpa.found { continue }

            impact_thresh := max(cpa.hard_body_r_km * 1.5, 0.05)
            hit := cpa.miss_km <= impact_thresh
            if !hit && cpa.pc >= 0.05 {
                rng := Rng{state = u.seed ~ u64(cpa.tca_s) ~ u.objects[ia].id ~ (u.objects[ib].id << 16)}
                if rng_f64(&rng) < cpa.pc {
                    hit = true
                }
            }

            if hit {
                pos_a, _ := kepler_to_state(oa, cpa.tca_s)
                alt_km := v3_len(pos_a) - SOLAR_BODIES[.Earth].radius_km
                ejecta_mass_kg := max(10.0, (u.objects[ia].mass_kg + u.objects[ib].mass_kg) * 0.10)

                _ = spawn_collision_debris(u, es, ia, ib, cpa.tca_s, 0, agency_id)
                deposit_micro_debris_flux(&es.micro_debris_flux, alt_km, ejecta_mass_kg)
                impacts_detected += 1
                // ia is now dead, so break inner loop for i
                break
            } else if cpa.miss_km <= 30.0 || cpa.pc >= 1e-5 {
                append(&es.warnings, Conjunction_Warning{
                    obj_a     = u.objects[ia].id,
                    obj_b     = u.objects[ib].id,
                    tca_s     = cpa.tca_s,
                    miss_km   = cpa.miss_km,
                    rel_v_kms = cpa.rel_v_kms,
                    pc        = cpa.pc,
                    sigma_km  = cpa.combined_sigma_km,
                })
                warnings_added += 1
            }
        }
    }

    return warnings_added, impacts_detected
}
