package sim

import "core:math"

// =========================================================================
// 3D UNIVERSAL VARIABLE LAMBERT SOLVER & SYNODIC PORKCHOP PLANNER
// =========================================================================

PORKCHOP_W :: 12
PORKCHOP_H :: 10

Lambert_Solution :: struct {
    ok:             bool,
    v1_kms:         Vec3,
    v2_kms:         Vec3,
    dv_depart_ms:   f64,
    dv_arrive_ms:   f64,
    total_dv_ms:    f64,
    tof_s:          f64,
    transfer_orbit: Kepler_Elements,
    prograde:       bool,
}

Porkchop_Grid :: struct {
    origin:         Body_ID,
    dest:           Body_ID,
    depart_start_s: i64,
    depart_step_s:  i64,
    tof_min_s:      i64,
    tof_step_s:     i64,
    total_dv_ms:    [PORKCHOP_H][PORKCHOP_W]f64,
    best_depart_s:  i64,
    best_arrive_s:  i64,
    best_dv_ms:     f64,
    best_sol:       Lambert_Solution,
}

@(private="file")
Z_MAX_BOUND :: 4.0 * math.PI * math.PI - 1e-6

@(private="file")
Z_MIN_BOUND :: -2500.0

@(private="file")
PORKCHOP_INVALID_DV_MS :: 999_999.0

@(private="file")
is_finite_f64 :: proc(x: f64) -> bool {
    return !math.is_nan(x) && !math.is_inf(x, 0)
}

@(private="file")
v3_is_finite :: proc(v: Vec3) -> bool {
    return is_finite_f64(v.x) && is_finite_f64(v.y) && is_finite_f64(v.z)
}

// Stumpff functions C(z) and S(z) with half-angle formulation and Taylor series near z = 0
// to prevent catastrophic cancellation and overflow across elliptical, parabolic, and hyperbolic regimes.
@(private="file")
stumpff_c_s :: proc(z: f64) -> (c, s: f64) {
    if z > 1e-4 {
        rt := math.sqrt(z)
        sh := math.sin(0.5 * rt)
        c = (2.0 * sh * sh) / z
        s = (rt - math.sin(rt)) / (rt * rt * rt)
        return c, s
    }
    if z < -1e-4 {
        rt := math.sqrt(-z)
        if rt > 300.0 {
            rt = 300.0
        }
        shh := math.sinh(0.5 * rt)
        c = (2.0 * shh * shh) / (-z)
        s = (math.sinh(rt) - rt) / (rt * rt * rt)
        return c, s
    }
    z2 := z * z
    z3 := z2 * z
    z4 := z2 * z2
    c = 0.5 - z / 24.0 + z2 / 720.0 - z3 / 40320.0 + z4 / 3628800.0
    s = (1.0 / 6.0) - z / 120.0 + z2 / 5040.0 - z3 / 362880.0 + z4 / 39916800.0
    return c, s
}

@(private="file")
lambert_eval_y_t :: proc(r1, r2, A, sqrt_mu, z: f64) -> (y, x, t, c, s: f64, valid: bool) {
    c, s = stumpff_c_s(z)
    if !is_finite_f64(c) || !is_finite_f64(s) || c <= 1e-18 {
        return 0, 0, 0, c, s, false
    }
    y = r1 + r2 + A * (z * s - 1.0) / math.sqrt(c)
    if !is_finite_f64(y) || y <= 0.0 {
        return y, 0, 0, c, s, false
    }
    x = math.sqrt(y / c)
    t = (x * x * x * s + A * math.sqrt(y)) / sqrt_mu
    if !is_finite_f64(x) || !is_finite_f64(t) {
        return y, x, t, c, s, false
    }
    return y, x, t, c, s, true
}

@(private="file")
lambert_eval_dtdz :: proc(A, sqrt_mu, z, y, x, c, s: f64) -> f64 {
    if math.abs(z) <= 1e-4 {
        rt2 := math.SQRT_TWO
        term1 := (rt2 / 40.0) * y * math.sqrt(y)
        term2 := (A / 8.0) * (math.sqrt(y) + A * math.sqrt(0.5 / y))
        return (term1 + term2) / sqrt_mu
    }
    term1 := (x * x * x) * ((1.0 / (2.0 * z)) * (c - (3.0 * s) / (2.0 * c)) + (3.0 * s * s) / (4.0 * c))
    term2 := (A / 8.0) * ((3.0 * s / c) * math.sqrt(y) + A * math.sqrt(c / y))
    return (term1 + term2) / sqrt_mu
}

// 3D Universal Variable (Bate-Mueller-White) Lambert solver with safeguarded Newton + bisection fallback.
solve_lambert_3d :: proc(mu: f64, r1_km, r2_km: Vec3, tof_s: f64, prograde := true) -> (v1_kms, v2_kms: Vec3, ok: bool) {
    if !is_finite_f64(mu) || !is_finite_f64(tof_s) || !v3_is_finite(r1_km) || !v3_is_finite(r2_km) {
        return {}, {}, false
    }
    if mu <= 0.0 || tof_s <= 0.0 {
        return {}, {}, false
    }

    r1 := v3_len(r1_km)
    r2 := v3_len(r2_km)
    if r1 < 1e-6 || r2 < 1e-6 {
        return {}, {}, false
    }
    if v3_dist(r1_km, r2_km) < 1e-6 * max(r1, r2) {
        return {}, {}, false
    }

    cos_dnu := clamp(v3_dot(r1_km, r2_km) / (r1 * r2), -1.0, 1.0)
    cross_z := r1_km.x * r2_km.y - r1_km.y * r2_km.x
    dm: f64
    if prograde {
        dm = cross_z >= 0.0 ? 1.0 : -1.0
    } else {
        dm = cross_z < 0.0 ? 1.0 : -1.0
    }

    one_plus_cos := max(0.0, 1.0 + cos_dnu)
    A := dm * math.sqrt(r1 * r2 * one_plus_cos)
    if !is_finite_f64(A) || math.abs(A) < 1e-8 * math.sqrt(r1 * r2) {
        return {}, {}, false
    }

    sqrt_mu := math.sqrt(mu)

    // Establish a guaranteed bracket [z_lo, z_hi] with y > 0 and t(z_lo) <= tof_s <= t(z_hi).
    z_hi := Z_MAX_BOUND
    _, _, t_hi, _, _, valid_hi := lambert_eval_y_t(r1, r2, A, sqrt_mu, z_hi)
    if !valid_hi || t_hi < tof_s {
        // Try nudging closer to 4*pi^2 if tof_s is extremely long.
        z_hi = 4.0 * math.PI * math.PI - 1e-8
        _, _, t_hi, _, _, valid_hi = lambert_eval_y_t(r1, r2, A, sqrt_mu, z_hi)
        if !valid_hi || t_hi < tof_s {
            return {}, {}, false
        }
    }

    z_lo := 0.0
    _, _, t_zero, _, _, valid_zero := lambert_eval_y_t(r1, r2, A, sqrt_mu, z_lo)
    if !valid_zero {
        return {}, {}, false
    }

    if t_zero > tof_s {
        // Hyperbolic regime (z < 0): step downward to bracket tof_s.
        z_pos := 0.0
        z_try := -0.5
        found_bracket := false
        for _ in 0..<24 {
            if z_try < Z_MIN_BOUND {
                z_try = Z_MIN_BOUND
            }
            y_try, _, t_try, _, _, valid_try := lambert_eval_y_t(r1, r2, A, sqrt_mu, z_try)
            if valid_try {
                if t_try <= tof_s {
                    z_lo = z_try
                    z_hi = z_pos
                    found_bracket = true
                    break
                }
                z_pos = z_try
                if z_try <= Z_MIN_BOUND {
                    break
                }
                z_try *= 4.0
            } else {
                // Crossed y(z) = 0 boundary (happens for A > 0); bisect between z_try and z_pos.
                z_bad := z_try
                z_good := z_pos
                for _ in 0..<60 {
                    z_mid := 0.5 * (z_bad + z_good)
                    y_mid, _, t_mid, _, _, valid_mid := lambert_eval_y_t(r1, r2, A, sqrt_mu, z_mid)
                    if valid_mid && y_mid > 0.0 {
                        if t_mid <= tof_s {
                            z_lo = z_mid
                            z_hi = z_good
                            found_bracket = true
                            break
                        }
                        z_good = z_mid
                    } else {
                        z_bad = z_mid
                    }
                    if math.abs(z_good - z_bad) <= 1e-13 * max(1.0, math.abs(z_good)) {
                        break
                    }
                }
                break
            }
        }
        if !found_bracket {
            return {}, {}, false
        }
    }

    // Initial guess inside [z_lo, z_hi].
    z := 0.5 * (z_lo + z_hi)
    if z_lo == 0.0 && z_hi > 10.0 {
        z = min(9.8696, 0.5 * z_hi)
    }

    tof_tol := 1e-8 * tof_s
    y_final: f64
    converged := false

    for _ in 0..<96 {
        y, x, t, c, s, valid := lambert_eval_y_t(r1, r2, A, sqrt_mu, z)
        if !valid {
            z = 0.5 * (z_lo + z_hi)
            continue
        }
        err := t - tof_s
        y_final = y
        if math.abs(err) <= tof_tol || math.abs(z_hi - z_lo) <= 1e-13 * max(1.0, math.abs(z)) {
            converged = true
            break
        }

        if err < 0.0 {
            if z > z_lo { z_lo = z }
        } else {
            if z < z_hi { z_hi = z }
        }

        dtdz := lambert_eval_dtdz(A, sqrt_mu, z, y, x, c, s)
        z_next := 0.5 * (z_lo + z_hi)
        if is_finite_f64(dtdz) && dtdz > 1e-18 {
            z_cand := z - err / dtdz
            if is_finite_f64(z_cand) && z_cand > z_lo && z_cand < z_hi {
                z_next = z_cand
            }
        }
        z = z_next
    }

    if !converged {
        y, _, t, _, _, valid := lambert_eval_y_t(r1, r2, A, sqrt_mu, 0.5 * (z_lo + z_hi))
        if !valid || math.abs(t - tof_s) > 1e-3 * tof_s {
            return {}, {}, false
        }
        y_final = y
    }

    if !is_finite_f64(y_final) || y_final <= 0.0 {
        return {}, {}, false
    }

    f := 1.0 - y_final / r1
    g := A * math.sqrt(y_final / mu)
    g_dot := 1.0 - y_final / r2
    if !is_finite_f64(f) || !is_finite_f64(g) || !is_finite_f64(g_dot) || math.abs(g) < 1e-12 {
        return {}, {}, false
    }

    v1_kms = v3_scale(v3_sub(r2_km, v3_scale(r1_km, f)), 1.0 / g)
    v2_kms = v3_scale(v3_sub(v3_scale(r2_km, g_dot), r1_km), 1.0 / g)
    if !v3_is_finite(v1_kms) || !v3_is_finite(v2_kms) {
        return {}, {}, false
    }
    return v1_kms, v2_kms, true
}

@(private="file")
oberth_dv_ms :: proc(v_inf_kms, mu_body, r_peri_km: f64) -> f64 {
    if mu_body <= 0.0 || r_peri_km <= 0.0 {
        return v_inf_kms * 1000.0
    }
    v_circ := math.sqrt(mu_body / r_peri_km)
    v_hyp := math.sqrt(v_inf_kms * v_inf_kms + 2.0 * mu_body / r_peri_km)
    return math.abs(v_hyp - v_circ) * 1000.0
}

@(private="file")
plan_heliocentric_lambert :: proc(
    origin, dest: Body_ID,
    depart_s, arrive_s: i64,
    parking_alt_km, capture_alt_km: f64,
) -> Lambert_Solution {
    tof_s := f64(arrive_s - depart_s)
    r1, v_orig := body_heliocentric_state(origin, depart_s)
    r2, v_dest := body_heliocentric_state(dest, arrive_s)
    mu_sun := body_mu(.Sun)

    r_park := SOLAR_BODIES[origin].radius_km + max(0.0, parking_alt_km)
    r_cap := SOLAR_BODIES[dest].radius_km + max(0.0, capture_alt_km)
    mu_orig := body_mu(origin)
    mu_dest := body_mu(dest)

    best := Lambert_Solution{}
    for pro in ([2]bool{true, false}) {
        v1, v2, ok := solve_lambert_3d(mu_sun, r1, r2, tof_s, pro)
        if !ok { continue }
        v_inf_dep := v3_dist(v1, v_orig)
        v_inf_arr := v3_dist(v2, v_dest)
        dv_dep := oberth_dv_ms(v_inf_dep, mu_orig, r_park)
        dv_arr := oberth_dv_ms(v_inf_arr, mu_dest, r_cap)
        total_dv := dv_dep + dv_arr
        if !is_finite_f64(total_dv) { continue }
        if !best.ok || total_dv < best.total_dv_ms {
            best = Lambert_Solution{
                ok             = true,
                v1_kms         = v1,
                v2_kms         = v2,
                dv_depart_ms   = dv_dep,
                dv_arrive_ms   = dv_arr,
                total_dv_ms    = total_dv,
                tof_s          = tof_s,
                transfer_orbit = state_to_kepler(.Sun, r1, v1, depart_s),
                prograde       = pro,
            }
        }
    }
    return best
}

@(private="file")
plan_planet_to_moon_lambert :: proc(
    planet, moon: Body_ID,
    depart_s, arrive_s: i64,
    parking_alt_km, capture_alt_km: f64,
) -> Lambert_Solution {
    tof_s := f64(arrive_s - depart_s)
    r_moon, v_moon := kepler_to_state(SOLAR_BODIES[moon].orbit, arrive_s)
    mu_planet := body_mu(planet)
    mu_moon := body_mu(moon)

    r_park := SOLAR_BODIES[planet].radius_km + max(0.0, parking_alt_km)
    r_cap := SOLAR_BODIES[moon].radius_km + max(0.0, capture_alt_km)
    min_safe_peri := SOLAR_BODIES[planet].radius_km + 80.0
    v_park_speed := math.sqrt(mu_planet / r_park)

    u2 := v3_norm(r_moon)
    h_moon := v3_norm(v3_cross(r_moon, v_moon))
    t2 := v3_norm(v3_cross(h_moon, u2))

    // Sweep candidate departure phase angles on the parking orbit (avoiding exact 180 deg singularity)
    // to find the lowest-dv tangential trans-lunar/trans-moon injection trajectory.
    angles_deg := [12]f64{105.0, 125.0, 140.0, 152.0, 160.0, 166.0, 171.0, 175.0, 177.5, 184.0, 192.0, 205.0}

    best_safe := Lambert_Solution{}
    best_any := Lambert_Solution{}

    for deg in angles_deg {
        ang := deg * DEG2RAD
        u1 := v3_sub(v3_scale(u2, math.cos(ang)), v3_scale(t2, math.sin(ang)))
        r1 := v3_scale(u1, r_park)
        v1, v2, ok := solve_lambert_3d(mu_planet, r1, r_moon, tof_s, true)
        if !ok { continue }

        h_trans := v3_norm(v3_cross(r1, v1))
        v_park_dir := v3_norm(v3_cross(h_trans, r1))
        v_park := v3_scale(v_park_dir, v_park_speed)

        dv_dep := v3_dist(v1, v_park) * 1000.0
        v_inf_arr := v3_dist(v2, v_moon)
        dv_arr := oberth_dv_ms(v_inf_arr, mu_moon, r_cap)
        total_dv := dv_dep + dv_arr
        if !is_finite_f64(total_dv) { continue }

        el := state_to_kepler(planet, r1, v1, depart_s)
        sol := Lambert_Solution{
            ok             = true,
            v1_kms         = v1,
            v2_kms         = v2,
            dv_depart_ms   = dv_dep,
            dv_arrive_ms   = dv_arr,
            total_dv_ms    = total_dv,
            tof_s          = tof_s,
            transfer_orbit = el,
            prograde       = true,
        }
        if !best_any.ok || total_dv < best_any.total_dv_ms {
            best_any = sol
        }
        if kepler_periapsis_km(el) >= min_safe_peri {
            if !best_safe.ok || total_dv < best_safe.total_dv_ms {
                best_safe = sol
            }
        }
    }

    if best_safe.ok {
        return best_safe
    }
    return best_any
}

@(private="file")
plan_moon_to_planet_lambert :: proc(
    moon, planet: Body_ID,
    depart_s, arrive_s: i64,
    parking_alt_km, capture_alt_km: f64,
) -> Lambert_Solution {
    tof_s := f64(arrive_s - depart_s)
    r_moon, v_moon := kepler_to_state(SOLAR_BODIES[moon].orbit, depart_s)
    mu_planet := body_mu(planet)
    mu_moon := body_mu(moon)

    r_park := SOLAR_BODIES[moon].radius_km + max(0.0, parking_alt_km)
    r_cap := SOLAR_BODIES[planet].radius_km + max(0.0, capture_alt_km)
    min_safe_peri := SOLAR_BODIES[planet].radius_km + 80.0
    v_cap_speed := math.sqrt(mu_planet / r_cap)

    u1 := v3_norm(r_moon)
    h_moon := v3_norm(v3_cross(r_moon, v_moon))
    t1 := v3_norm(v3_cross(h_moon, u1))

    angles_deg := [12]f64{105.0, 125.0, 140.0, 152.0, 160.0, 166.0, 171.0, 175.0, 177.5, 184.0, 192.0, 205.0}

    best_safe := Lambert_Solution{}
    best_any := Lambert_Solution{}

    for deg in angles_deg {
        ang := deg * DEG2RAD
        u2 := v3_add(v3_scale(u1, math.cos(ang)), v3_scale(t1, math.sin(ang)))
        r2 := v3_scale(u2, r_cap)
        v1, v2, ok := solve_lambert_3d(mu_planet, r_moon, r2, tof_s, true)
        if !ok { continue }

        v_inf_dep := v3_dist(v1, v_moon)
        dv_dep := oberth_dv_ms(v_inf_dep, mu_moon, r_park)

        h_trans := v3_norm(v3_cross(r2, v2))
        v_cap_dir := v3_norm(v3_cross(h_trans, r2))
        v_cap := v3_scale(v_cap_dir, v_cap_speed)
        dv_arr := v3_dist(v2, v_cap) * 1000.0
        total_dv := dv_dep + dv_arr
        if !is_finite_f64(total_dv) { continue }

        el := state_to_kepler(planet, r_moon, v1, depart_s)
        sol := Lambert_Solution{
            ok             = true,
            v1_kms         = v1,
            v2_kms         = v2,
            dv_depart_ms   = dv_dep,
            dv_arrive_ms   = dv_arr,
            total_dv_ms    = total_dv,
            tof_s          = tof_s,
            transfer_orbit = el,
            prograde       = true,
        }
        if !best_any.ok || total_dv < best_any.total_dv_ms {
            best_any = sol
        }
        if kepler_periapsis_km(el) >= min_safe_peri {
            if !best_safe.ok || total_dv < best_safe.total_dv_ms {
                best_safe = sol
            }
        }
    }

    if best_safe.ok {
        return best_safe
    }
    return best_any
}

@(private="file")
plan_same_parent_lambert :: proc(
    origin, dest: Body_ID,
    depart_s, arrive_s: i64,
    parking_alt_km, capture_alt_km: f64,
) -> Lambert_Solution {
    parent := SOLAR_BODIES[origin].parent
    if parent == .Sun {
        return plan_heliocentric_lambert(origin, dest, depart_s, arrive_s, parking_alt_km, capture_alt_km)
    }

    tof_s := f64(arrive_s - depart_s)
    r1, v_orig := kepler_to_state(SOLAR_BODIES[origin].orbit, depart_s)
    r2, v_dest := kepler_to_state(SOLAR_BODIES[dest].orbit, arrive_s)
    mu_parent := body_mu(parent)

    r_park := SOLAR_BODIES[origin].radius_km + max(0.0, parking_alt_km)
    r_cap := SOLAR_BODIES[dest].radius_km + max(0.0, capture_alt_km)
    mu_orig := body_mu(origin)
    mu_dest := body_mu(dest)

    best := Lambert_Solution{}
    for pro in ([2]bool{true, false}) {
        v1, v2, ok := solve_lambert_3d(mu_parent, r1, r2, tof_s, pro)
        if !ok { continue }
        dv_dep := oberth_dv_ms(v3_dist(v1, v_orig), mu_orig, r_park)
        dv_arr := oberth_dv_ms(v3_dist(v2, v_dest), mu_dest, r_cap)
        total_dv := dv_dep + dv_arr
        if !is_finite_f64(total_dv) { continue }
        if !best.ok || total_dv < best.total_dv_ms {
            best = Lambert_Solution{
                ok             = true,
                v1_kms         = v1,
                v2_kms         = v2,
                dv_depart_ms   = dv_dep,
                dv_arrive_ms   = dv_arr,
                total_dv_ms    = total_dv,
                tof_s          = tof_s,
                transfer_orbit = state_to_kepler(parent, r1, v1, depart_s),
                prograde       = pro,
            }
        }
    }
    return best
}

// Plans a 3D Lambert transfer between two Solar System bodies from parking orbit at `origin`
// to capture orbit at `dest`, handling both heliocentric transfers and planet-moon transfers.
plan_lambert_transfer :: proc(
    origin, dest: Body_ID,
    depart_s, arrive_s: i64,
    parking_alt_km := 300.0,
    capture_alt_km := 500.0,
) -> Lambert_Solution {
    if origin == dest || arrive_s <= depart_s || origin == .Sun || dest == .Sun {
        return Lambert_Solution{ok = false}
    }

    if SOLAR_BODIES[dest].parent == origin {
        return plan_planet_to_moon_lambert(origin, dest, depart_s, arrive_s, parking_alt_km, capture_alt_km)
    }
    if SOLAR_BODIES[origin].parent == dest {
        return plan_moon_to_planet_lambert(origin, dest, depart_s, arrive_s, parking_alt_km, capture_alt_km)
    }
    if SOLAR_BODIES[origin].parent == SOLAR_BODIES[dest].parent {
        return plan_same_parent_lambert(origin, dest, depart_s, arrive_s, parking_alt_km, capture_alt_km)
    }
    return plan_heliocentric_lambert(origin, dest, depart_s, arrive_s, parking_alt_km, capture_alt_km)
}

@(private="file")
nominal_hohmann_tof_s :: proc(origin, dest: Body_ID) -> f64 {
    if SOLAR_BODIES[dest].parent == origin {
        r1 := SOLAR_BODIES[origin].radius_km + 300.0
        r2 := SOLAR_BODIES[dest].orbit.a_km
        return plan_hohmann_transfer(origin, r1, r2).transfer_time_s
    }
    if SOLAR_BODIES[origin].parent == dest {
        r1 := SOLAR_BODIES[origin].orbit.a_km
        r2 := SOLAR_BODIES[dest].radius_km + 500.0
        return plan_hohmann_transfer(dest, r1, r2).transfer_time_s
    }
    if SOLAR_BODIES[origin].parent == SOLAR_BODIES[dest].parent && SOLAR_BODIES[origin].parent != .Sun {
        parent := SOLAR_BODIES[origin].parent
        return plan_hohmann_transfer(parent, SOLAR_BODIES[origin].orbit.a_km, SOLAR_BODIES[dest].orbit.a_km).transfer_time_s
    }

    // Heliocentric nominal radius for planets or moons.
    b1 := origin
    for SOLAR_BODIES[b1].parent != .Sun && b1 != .Sun {
        b1 = SOLAR_BODIES[b1].parent
    }
    b2 := dest
    for SOLAR_BODIES[b2].parent != .Sun && b2 != .Sun {
        b2 = SOLAR_BODIES[b2].parent
    }
    return plan_hohmann_transfer(.Sun, SOLAR_BODIES[b1].orbit.a_km, SOLAR_BODIES[b2].orbit.a_km).transfer_time_s
}

// Evaluates a departure-date x time-of-flight porkchop grid and finds the minimum-dv synodic window.
compute_porkchop_grid :: proc(
    origin, dest: Body_ID,
    window_start_s: i64,
    search_days := 780.0,
) -> Porkchop_Grid {
    grid := Porkchop_Grid{
        origin         = origin,
        dest           = dest,
        depart_start_s = window_start_s,
        best_dv_ms     = PORKCHOP_INVALID_DV_MS,
    }

    for row in 0..<PORKCHOP_H {
        for col in 0..<PORKCHOP_W {
            grid.total_dv_ms[row][col] = PORKCHOP_INVALID_DV_MS
        }
    }

    if origin == dest || origin == .Sun || dest == .Sun || !is_finite_f64(search_days) || search_days <= 0.0 {
        return grid
    }

    tof_nom := nominal_hohmann_tof_s(origin, dest)
    if !is_finite_f64(tof_nom) || tof_nom <= 0.0 {
        return grid
    }

    tof_min_f := 0.55 * tof_nom
    tof_max_f := 1.45 * tof_nom
    if SOLAR_BODIES[dest].parent == origin || SOLAR_BODIES[origin].parent == dest {
        tof_min_f = 0.45 * tof_nom
        tof_max_f = 1.35 * tof_nom
    }

    grid.depart_step_s = max(i64(1), i64(math.round((search_days * DAY_S) / f64(PORKCHOP_W - 1))))
    grid.tof_min_s = max(i64(3600), i64(math.round(tof_min_f)))
    tof_max_s := max(grid.tof_min_s + i64(PORKCHOP_H - 1), i64(math.round(tof_max_f)))
    grid.tof_step_s = max(i64(1), (tof_max_s - grid.tof_min_s) / i64(PORKCHOP_H - 1))

    for row in 0..<PORKCHOP_H {
        tof_s := grid.tof_min_s + i64(row) * grid.tof_step_s
        for col in 0..<PORKCHOP_W {
            depart_s := grid.depart_start_s + i64(col) * grid.depart_step_s
            arrive_s := depart_s + tof_s
            sol := plan_lambert_transfer(origin, dest, depart_s, arrive_s)
            if !sol.ok {
                // Small 60 s perturbation resolves exact 180-degree collinear degeneracies cleanly.
                sol = plan_lambert_transfer(origin, dest, depart_s + 60, arrive_s + 60)
            }
            if sol.ok && is_finite_f64(sol.total_dv_ms) {
                grid.total_dv_ms[row][col] = sol.total_dv_ms
                if !grid.best_sol.ok || sol.total_dv_ms < grid.best_dv_ms {
                    grid.best_dv_ms = sol.total_dv_ms
                    grid.best_depart_s = depart_s
                    grid.best_arrive_s = arrive_s
                    grid.best_sol = sol
                }
            } else {
                grid.total_dv_ms[row][col] = PORKCHOP_INVALID_DV_MS
            }
        }
    }

    return grid
}

// Synodic period in days between two bodies orbiting the same primary.
synodic_period_days :: proc(b1, b2: Body_ID) -> f64 {
    if b1 == b2 || b1 == .Sun || b2 == .Sun {
        return 0.0
    }
    t1 := kepler_period_s(SOLAR_BODIES[b1].orbit)
    t2 := kepler_period_s(SOLAR_BODIES[b2].orbit)
    if t1 <= 0.0 || t2 <= 0.0 {
        return 0.0
    }
    diff := math.abs(t1 - t2)
    if diff < 1e-6 {
        return 0.0
    }
    t_syn_s := (t1 * t2) / diff
    return t_syn_s / DAY_S
}
