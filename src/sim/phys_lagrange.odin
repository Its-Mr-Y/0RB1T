package sim

import "core:math"

// =========================================================================
// LAGRANGE POINTS (L1-L5), HALO-ORBIT RELAYS & TROJAN STABILITY ZONES
// =========================================================================

@(private="file")
ROUTH_MU_CRIT :: 0.03852

Lagrange_State :: struct {
    point:                 Lagrange_ID,
    primary:               Body_ID,
    secondary:             Body_ID,
    pos_helio_km:          Vec3,
    vel_helio_kms:         Vec3,
    hill_radius_km:        f64,
    stationkeeping_dv_ms_yr: f64,
    naturally_stable:      bool,
}

@(private="file")
is_valid_lagrange_pair :: proc(primary, secondary: Body_ID) -> bool {
    if primary == secondary || secondary == .Sun {
        return false
    }
    if SOLAR_BODIES[secondary].parent != primary {
        return false
    }
    if body_mu(primary) <= 0.0 || body_mu(secondary) <= 0.0 {
        return false
    }
    return true
}

// Evaluates Euler's quintic force-balance polynomial P(gamma) and its derivative P'(gamma)
// for the collinear Lagrange points L1, L2, and L3 in the Circular Restricted 3-Body Problem.
@(private="file")
eval_euler_quintic :: proc(g, mu: f64, point: Lagrange_ID) -> (f, fp: f64) {
    switch point {
    case .L1:
        // gamma^5 - (3 - mu)*gamma^4 + (3 - 2*mu)*gamma^3 - mu*gamma^2 + 2*mu*gamma - mu = 0
        c4 := -(3.0 - mu)
        c3 := 3.0 - 2.0 * mu
        c2 := -mu
        c1 := 2.0 * mu
        c0 := -mu
        f  = ((((g + c4) * g + c3) * g + c2) * g + c1) * g + c0
        fp = (((5.0 * g + 4.0 * c4) * g + 3.0 * c3) * g + 2.0 * c2) * g + c1
    case .L2:
        // gamma^5 + (3 - mu)*gamma^4 + (3 - 2*mu)*gamma^3 - mu*gamma^2 - 2*mu*gamma - mu = 0
        c4 := 3.0 - mu
        c3 := 3.0 - 2.0 * mu
        c2 := -mu
        c1 := -2.0 * mu
        c0 := -mu
        f  = ((((g + c4) * g + c3) * g + c2) * g + c1) * g + c0
        fp = (((5.0 * g + 4.0 * c4) * g + 3.0 * c3) * g + 2.0 * c2) * g + c1
    case .L3:
        // gamma^5 + (2 + mu)*gamma^4 + (1 + 2*mu)*gamma^3 - (1 - mu)*gamma^2 - 2*(1 - mu)*gamma - (1 - mu) = 0
        om := 1.0 - mu
        c4 := 2.0 + mu
        c3 := 1.0 + 2.0 * mu
        c2 := -om
        c1 := -2.0 * om
        c0 := -om
        f  = ((((g + c4) * g + c3) * g + c2) * g + c1) * g + c0
        fp = (((5.0 * g + 4.0 * c4) * g + 3.0 * c3) * g + 2.0 * c2) * g + c1
    case .None, .L4, .L5:
        return 0.0, 1.0
    }
    return f, fp
}

// Bracketed Newton-Raphson solver on Euler's quintic (converges to < 1e-13 across all Solar System mass ratios).
@(private="file")
solve_collinear_gamma :: proc(mu: f64, point: Lagrange_ID) -> f64 {
    lo := 0.0
    hi := 1.0
    g: f64
    switch point {
    case .L1, .L2:
        g = clamp(math.pow(mu / 3.0, 1.0 / 3.0), 1e-6, 0.99)
    case .L3:
        g = clamp(1.0 - (7.0 / 12.0) * mu, 1e-6, 0.999999)
    case .None, .L4, .L5:
        return 0.0
    }

    for _ in 0..<64 {
        f, fp := eval_euler_quintic(g, mu, point)
        if f == 0.0 {
            break
        }
        if f < 0.0 {
            if g > lo { lo = g }
        } else {
            if g < hi { hi = g }
        }

        next_g: f64
        if math.abs(fp) > 1e-30 {
            next_g = g - f / fp
        } else {
            next_g = 0.5 * (lo + hi)
        }
        if next_g <= lo || next_g >= hi {
            next_g = 0.5 * (lo + hi)
        }
        if math.abs(next_g - g) <= 1e-13 * max(g, 1e-12) {
            g = next_g
            break
        }
        g = next_g
    }
    return g
}

@(private="file")
estimate_stationkeeping_dv_ms_yr :: proc(point: Lagrange_ID, mass_ratio, ecc: f64, naturally_stable: bool) -> f64 {
    switch point {
    case .L1:
        return clamp(18.0 + 250.0 * ecc + 400.0 * mass_ratio, 15.0, 58.0)
    case .L2:
        return clamp(21.0 + 250.0 * ecc + 450.0 * mass_ratio, 15.0, 60.0)
    case .L3:
        return clamp(48.0 + 80.0 * ecc + 150.0 * mass_ratio, 45.0, 60.0)
    case .L4, .L5:
        return naturally_stable ? 0.0 : 120.0
    case .None:
        return 0.0
    }
    return 0.0
}

// Hill sphere radius: r_H = a * (mu_2 / (3 * mu_1))^(1/3).
compute_hill_radius_km :: proc(primary, secondary: Body_ID) -> f64 {
    if !is_valid_lagrange_pair(primary, secondary) {
        return 0.0
    }
    mu_1 := body_mu(primary)
    mu_2 := body_mu(secondary)
    a := SOLAR_BODIES[secondary].orbit.a_km
    if a <= 0.0 {
        return 0.0
    }
    return a * math.pow(mu_2 / (3.0 * mu_1), 1.0 / 3.0)
}

// Computes exact 3D heliocentric position, velocity, Hill radius, and stability metrics
// for any Lagrange point (L1-L5) of a primary-secondary system at timestamp `now_s`.
compute_lagrange_state :: proc(primary, secondary: Body_ID, point: Lagrange_ID, now_s: i64) -> (Lagrange_State, bool) {
    if point == .None || !is_valid_lagrange_pair(primary, secondary) {
        return {}, false
    }

    mu_1 := body_mu(primary)
    mu_2 := body_mu(secondary)
    mass_ratio := mu_2 / (mu_1 + mu_2)

    p1, v1 := body_heliocentric_state(primary, now_s)
    p2, v2 := body_heliocentric_state(secondary, now_s)
    r_vec := v3_sub(p2, p1)
    v_vec := v3_sub(v2, v1)
    R := v3_len(r_vec)
    if R < 1e-6 {
        return {}, false
    }

    r_hat := v3_scale(r_vec, 1.0 / R)
    h_vec := v3_cross(r_vec, v_vec)
    h_mag := v3_len(h_vec)
    h_hat := h_mag > 1e-12 ? v3_scale(h_vec, 1.0 / h_mag) : Vec3{0, 0, 1}
    t_hat := v3_norm(v3_cross(h_hat, r_hat))

    r_rel: Vec3
    v_rel: Vec3
    naturally_stable := false

    switch point {
    case .L1:
        gamma := solve_collinear_gamma(mass_ratio, .L1)
        k := 1.0 - gamma
        r_rel = v3_scale(r_hat, k * R)
        v_rel = v3_scale(v_vec, k)
    case .L2:
        gamma := solve_collinear_gamma(mass_ratio, .L2)
        k := 1.0 + gamma
        r_rel = v3_scale(r_hat, k * R)
        v_rel = v3_scale(v_vec, k)
    case .L3:
        gamma := solve_collinear_gamma(mass_ratio, .L3)
        k := -gamma
        r_rel = v3_scale(r_hat, k * R)
        v_rel = v3_scale(v_vec, k)
    case .L4, .L5:
        sign := point == .L4 ? 1.0 : -1.0
        cos60 :: 0.5
        sin60 := sign * (math.sqrt(3.0) * 0.5)
        r_prime := v3_add(v3_scale(r_hat, cos60), v3_scale(t_hat, sin60))
        t_prime := v3_add(v3_scale(r_hat, -sin60), v3_scale(t_hat, cos60))
        r_rel = v3_scale(r_prime, R)
        vr := v3_dot(v_vec, r_hat)
        vt := v3_dot(v_vec, t_hat)
        vh := v3_dot(v_vec, h_hat)
        v_rel = v3_add(v3_add(v3_scale(r_prime, vr), v3_scale(t_prime, vt)), v3_scale(h_hat, vh))
        naturally_stable = mass_ratio < ROUTH_MU_CRIT
    case .None:
        return {}, false
    }

    hill_r := compute_hill_radius_km(primary, secondary)
    sk_dv := estimate_stationkeeping_dv_ms_yr(point, mass_ratio, SOLAR_BODIES[secondary].orbit.e, naturally_stable)

    return Lagrange_State{
        point                   = point,
        primary                 = primary,
        secondary               = secondary,
        pos_helio_km            = v3_add(p1, r_rel),
        vel_helio_kms           = v3_add(v1, v_rel),
        hill_radius_km          = hill_r,
        stationkeeping_dv_ms_yr = sk_dv,
        naturally_stable        = naturally_stable,
    }, true
}

// Returns a co-orbital Kepler approximation locked to L4/L5 (±60° mean anomaly offset)
// or a halo/collinear proxy orbit around `primary`.
lagrange_object_orbit :: proc(primary, secondary: Body_ID, point: Lagrange_ID, now_s: i64) -> Kepler_Elements {
    if point == .None || !is_valid_lagrange_pair(primary, secondary) {
        return {}
    }

    mu_1 := body_mu(primary)
    mu_2 := body_mu(secondary)
    mass_ratio := mu_2 / (mu_1 + mu_2)

    sec := SOLAR_BODIES[secondary]
    el := sec.orbit
    m_now := kepler_mean_anomaly_at(sec.orbit, now_s)
    el.epoch_s = now_s

    switch point {
    case .L1:
        gamma := solve_collinear_gamma(mass_ratio, .L1)
        el.a_km = sec.orbit.a_km * (1.0 - gamma)
        el.m0_rad = m_now
    case .L2:
        gamma := solve_collinear_gamma(mass_ratio, .L2)
        el.a_km = sec.orbit.a_km * (1.0 + gamma)
        el.m0_rad = m_now
    case .L3:
        gamma := solve_collinear_gamma(mass_ratio, .L3)
        el.a_km = sec.orbit.a_km * gamma
        el.m0_rad = wrap_two_pi(m_now + math.PI)
    case .L4:
        el.m0_rad = wrap_two_pi(m_now + math.PI / 3.0)
    case .L5:
        el.m0_rad = wrap_two_pi(m_now - math.PI / 3.0)
    case .None:
        return {}
    }
    return el
}

// Resolves any Space_Object's true heliocentric state, using exact CR3BP Lagrange tracking
// when `obj.lagrange_point != .None` and Keplerian propagation otherwise.
resolve_object_heliocentric_pos :: proc(obj: Space_Object, now_s: i64) -> (Vec3, Vec3) {
    if obj.lagrange_point != .None {
        if st, ok := compute_lagrange_state(obj.lagrange_primary, obj.lagrange_secondary, obj.lagrange_point, now_s); ok {
            return st.pos_helio_km, st.vel_helio_kms
        }
    }
    return kepler_heliocentric_state(obj.orbit, now_s)
}

// Returns true for relays placed at Sun-Earth L4/L5 (solar-conjunction deep-space bridge)
// or Earth-Moon L2 (far-side lunar relay).
is_l4_l5_conjunction_bridge :: proc(relay_point: Lagrange_ID, relay_primary, relay_secondary: Body_ID) -> bool {
    if relay_primary == .Sun && relay_secondary == .Earth && (relay_point == .L4 || relay_point == .L5) {
        return true
    }
    if relay_primary == .Earth && relay_secondary == .Moon && relay_point == .L2 {
        return true
    }
    return false
}
