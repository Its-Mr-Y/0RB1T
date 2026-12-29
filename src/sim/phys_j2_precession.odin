package sim

import "core:math"

J2_Rates :: struct {
    d_lan_rad_s:    f64, // Nodal precession rate (rad/s)
    d_argp_rad_s:   f64, // Apsidal precession rate (rad/s)
    d_m_rad_s:      f64, // Mean motion J2 secular correction (rad/s)
    d_lan_deg_day:  f64, // Nodal precession rate (deg/day)
    d_argp_deg_day: f64, // Apsidal precession rate (deg/day)
}

J2_Phasing_Plan :: struct {
    target_dlan_deg:           f64,
    direct_plane_change_dv_ms: f64,
    phasing_alt_km:            f64,
    phasing_transfer_dv_ms:    f64,
    wait_days:                 f64,
    dv_saved_ms:               f64,
    viable:                    bool,
}

@(private="file")
j2_is_finite :: proc(x: f64) -> bool {
    return !math.is_nan(x) && !math.is_inf(x, 0)
}

@(private="file")
j2_wrap_two_pi_safe :: proc(rad: f64) -> f64 {
    if !j2_is_finite(rad) { return 0.0 }
    r := wrap_two_pi(rad)
    if !j2_is_finite(r) || r < 0.0 || r >= 2.0 * math.PI {
        return 0.0
    }
    return r
}

@(private="file")
j2_advance_angle :: proc(angle_rad, rate_rad_s, dt_s: f64) -> f64 {
    base := j2_wrap_two_pi_safe(angle_rad)
    if !j2_is_finite(rate_rad_s) || !j2_is_finite(dt_s) || rate_rad_s == 0.0 || dt_s == 0.0 {
        return base
    }
    two_pi := 2.0 * math.PI
    period_s := two_pi / math.abs(rate_rad_s)
    delta: f64
    if j2_is_finite(period_s) && period_s > 0.0 {
        dt_rem := math.mod(dt_s, period_s)
        delta = rate_rad_s * dt_rem
    } else {
        delta = rate_rad_s * dt_s
    }
    if !j2_is_finite(delta) {
        return base
    }
    return j2_wrap_two_pi_safe(base + delta)
}

// Computes first-order secular J2 perturbation rates for an elliptical orbit.
compute_j2_rates :: proc(el: Kepler_Elements) -> J2_Rates {
    if !j2_is_finite(el.a_km) || !j2_is_finite(el.e) || !j2_is_finite(el.i_rad) {
        return {}
    }
    if el.a_km <= 0.0 || el.e < 0.0 || el.e >= 0.99 {
        return {}
    }

    body := SOLAR_BODIES[el.parent]
    R := body.radius_km
    mu := body.mu_km3_s2
    j2 := body.j2
    if j2 <= 0.0 || mu <= 0.0 || R <= 0.0 {
        return {}
    }

    one_minus_e2 := 1.0 - el.e * el.e
    p := el.a_km * one_minus_e2
    if !j2_is_finite(p) || p <= R {
        return {}
    }

    n := math.sqrt(mu / (el.a_km * el.a_km * el.a_km))
    if !j2_is_finite(n) || n <= 0.0 {
        return {}
    }

    r_over_p := R / p
    r_over_p2 := r_over_p * r_over_p
    cos_i := math.cos(el.i_rad)
    cos2_i := cos_i * cos_i

    factor := 0.75 * n * j2 * r_over_p2
    d_lan := -2.0 * factor * cos_i
    d_argp := factor * (5.0 * cos2_i - 1.0)
    d_m := factor * math.sqrt(one_minus_e2) * (3.0 * cos2_i - 1.0)

    return J2_Rates{
        d_lan_rad_s    = d_lan,
        d_argp_rad_s   = d_argp,
        d_m_rad_s      = d_m,
        d_lan_deg_day  = d_lan * RAD2DEG * DAY_S,
        d_argp_deg_day = d_argp * RAD2DEG * DAY_S,
    }
}

// Advances lan_rad and argp_rad under secular J2 precession, wrapped to [0, 2π).
apply_j2_precession :: proc(el: ^Kepler_Elements, dt_s: f64) {
    if el == nil { return }
    if !j2_is_finite(dt_s) || dt_s == 0.0 {
        el.lan_rad = j2_wrap_two_pi_safe(el.lan_rad)
        el.argp_rad = j2_wrap_two_pi_safe(el.argp_rad)
        return
    }
    rates := compute_j2_rates(el^)
    el.lan_rad = j2_advance_angle(el.lan_rad, rates.d_lan_rad_s, dt_s)
    el.argp_rad = j2_advance_angle(el.argp_rad, rates.d_argp_rad_s, dt_s)
}

// Solves exact Sun-Synchronous Orbit inclination for a Sun-orbiting planet (e.g. Earth, Mars).
compute_sso_inclination_rad :: proc(body: Body_ID, a_km, e: f64) -> (inc_rad: f64, ok: bool) {
    EARTH_TROPICAL_YEAR_S :: 365.2422 * DAY_S

    if !j2_is_finite(a_km) || !j2_is_finite(e) {
        return 0.0, false
    }
    if a_km <= 0.0 || e < 0.0 || e >= 0.99 {
        return 0.0, false
    }

    b := SOLAR_BODIES[body]
    if b.id == .Sun || b.parent != .Sun || b.j2 <= 0.0 || b.mu_km3_s2 <= 0.0 || b.radius_km <= 0.0 {
        return 0.0, false
    }

    one_minus_e2 := 1.0 - e * e
    p := a_km * one_minus_e2
    r_peri := a_km * (1.0 - e)
    if !j2_is_finite(p) || p <= b.radius_km || r_peri <= b.radius_km {
        return 0.0, false
    }

    target_omega_dot: f64
    if body == .Earth {
        target_omega_dot = (2.0 * math.PI) / EARTH_TROPICAL_YEAR_S
    } else {
        orbit_period_s := kepler_period_s(b.orbit)
        if !j2_is_finite(orbit_period_s) || orbit_period_s <= 0.0 {
            return 0.0, false
        }
        target_omega_dot = (2.0 * math.PI) / orbit_period_s
    }

    n := math.sqrt(b.mu_km3_s2 / (a_km * a_km * a_km))
    r_over_p := b.radius_km / p
    coeff := 1.5 * n * b.j2 * r_over_p * r_over_p
    if !j2_is_finite(coeff) || coeff <= 0.0 {
        return 0.0, false
    }

    cos_i := -target_omega_dot / coeff
    if !j2_is_finite(cos_i) || cos_i < -1.0 || cos_i > 1.0 {
        return 0.0, false
    }

    return math.acos(cos_i), true
}

// Compares direct LAN plane-change delta-v against Hohmann phasing to an offset altitude
// where differential J2 nodal drift aligns the orbital planes.
plan_j2_phasing_wait :: proc(el: Kepler_Elements, target_lan_rad: f64, parking_alt_offset_km := -150.0) -> J2_Phasing_Plan {
    if !j2_is_finite(el.a_km) || !j2_is_finite(el.e) || !j2_is_finite(el.i_rad) ||
       !j2_is_finite(el.lan_rad) || !j2_is_finite(target_lan_rad) || !j2_is_finite(parking_alt_offset_km) {
        return {}
    }
    if el.a_km <= 0.0 || el.e < 0.0 || el.e >= 0.99 {
        return {}
    }

    body := SOLAR_BODIES[el.parent]
    if body.radius_km <= 0.0 || body.mu_km3_s2 <= 0.0 || body.j2 <= 0.0 {
        return {}
    }
    if el.a_km * (1.0 - el.e * el.e) <= body.radius_km {
        return {}
    }

    lan0 := j2_wrap_two_pi_safe(el.lan_rad)
    lan1 := j2_wrap_two_pi_safe(target_lan_rad)
    diff := j2_wrap_two_pi_safe(lan1 - lan0)
    if diff > math.PI {
        diff = 2.0 * math.PI - diff
    }
    target_dlan_deg := diff * RAD2DEG

    v_km_s := math.sqrt(body.mu_km3_s2 / el.a_km)
    sin_half_theta := clamp(math.abs(math.sin(el.i_rad)) * math.sin(0.5 * diff), 0.0, 1.0)
    direct_dv_ms := 2.0 * (v_km_s * 1000.0) * sin_half_theta

    a_park := el.a_km + parking_alt_offset_km
    phasing_alt_km := a_park - body.radius_km
    p_park := a_park * (1.0 - el.e * el.e)
    if !j2_is_finite(a_park) || a_park <= body.radius_km ||
       a_park * (1.0 - el.e) <= body.radius_km || p_park <= body.radius_km {
        return J2_Phasing_Plan{
            target_dlan_deg           = target_dlan_deg,
            direct_plane_change_dv_ms = direct_dv_ms,
            phasing_alt_km            = phasing_alt_km,
            viable                    = false,
        }
    }

    rates0 := compute_j2_rates(el)
    el_park := el
    el_park.a_km = a_park
    rates_park := compute_j2_rates(el_park)

    delta_dlan_deg_day := math.abs(rates_park.d_lan_deg_day - rates0.d_lan_deg_day)
    hohmann := plan_hohmann_transfer(el.parent, el.a_km, a_park)
    phasing_transfer_dv_ms := 2.0 * hohmann.total_dv_ms

    if delta_dlan_deg_day <= 1e-9 {
        return J2_Phasing_Plan{
            target_dlan_deg           = target_dlan_deg,
            direct_plane_change_dv_ms = direct_dv_ms,
            phasing_alt_km            = phasing_alt_km,
            phasing_transfer_dv_ms    = phasing_transfer_dv_ms,
            viable                    = false,
        }
    }

    wait_days := target_dlan_deg / delta_dlan_deg_day
    dv_saved_ms := direct_dv_ms - phasing_transfer_dv_ms
    viable := j2_is_finite(wait_days) && j2_is_finite(dv_saved_ms) && target_dlan_deg > 1e-6 && dv_saved_ms > 0.0

    return J2_Phasing_Plan{
        target_dlan_deg           = target_dlan_deg,
        direct_plane_change_dv_ms = direct_dv_ms,
        phasing_alt_km            = phasing_alt_km,
        phasing_transfer_dv_ms    = phasing_transfer_dv_ms,
        wait_days                 = wait_days,
        dv_saved_ms               = dv_saved_ms,
        viable                    = viable,
    }
}
