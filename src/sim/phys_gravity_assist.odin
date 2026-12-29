package sim

import "core:math"

Oberth_Result :: struct {
    burn_dv_ms:           f64,
    v_inf_before_kms:     f64,
    v_inf_after_kms:      f64,
    effective_dv_gain_ms: f64,
    oberth_multiplier:    f64,
}

Gravity_Assist_Plan :: struct {
    flyby_body:              Body_ID,
    periapsis_alt_km:        f64,
    safe_periapsis:          bool,
    v_inf_kms:               f64,
    turn_angle_rad:          f64,
    heliocentric_dv_gain_ms: f64,
    powered_dv_ms:           f64,
    out_vel_helio_kms:       Vec3,
    out_orbit:               Kepler_Elements,
}

Slingshot_Route :: struct {
    origin, assist_body, dest: Body_ID,
    direct_dv_ms:              f64,
    assisted_dv_ms:            f64,
    dv_saved_ms:               f64,
    extra_days:                f64,
    recommended:               bool,
}

// Vis-viva Oberth burn at periapsis altitude `periapsis_alt_km` around `body`.
// Burning deep inside a gravity well converts propellant impulse into greater
// hyperbolic excess velocity gain than the same delta-v executed in deep space.
compute_oberth_burn :: proc(body: Body_ID, periapsis_alt_km, v_inf_in_kms, burn_dv_ms: f64) -> Oberth_Result {
    b := SOLAR_BODIES[body]
    mu := b.mu_km3_s2
    r_p := max(b.radius_km + max(periapsis_alt_km, 0.0), 1.0)
    v_inf_in := max(v_inf_in_kms, 0.0)
    burn_dv_kms := burn_dv_ms / 1000.0

    if mu <= 0.0 {
        v_inf_out := max(0.0, v_inf_in + burn_dv_kms)
        gain_ms := (v_inf_out - v_inf_in) * 1000.0
        mult := math.abs(burn_dv_ms) > 1e-9 ? gain_ms / burn_dv_ms : 1.0
        return Oberth_Result{
            burn_dv_ms           = burn_dv_ms,
            v_inf_before_kms     = v_inf_in,
            v_inf_after_kms      = v_inf_out,
            effective_dv_gain_ms = gain_ms,
            oberth_multiplier    = mult,
        }
    }

    two_mu_over_rp := 2.0 * mu / r_p
    v_p := math.sqrt(v_inf_in * v_inf_in + two_mu_over_rp)
    v_p2 := max(0.0, v_p + burn_dv_kms)
    v_inf_out := math.sqrt(max(0.0, v_p2 * v_p2 - two_mu_over_rp))

    gain_ms := (v_inf_out - v_inf_in) * 1000.0
    mult := 1.0
    if math.abs(burn_dv_ms) > 1e-9 {
        mult = gain_ms / burn_dv_ms
    }

    return Oberth_Result{
        burn_dv_ms           = burn_dv_ms,
        v_inf_before_kms     = v_inf_in,
        v_inf_after_kms      = v_inf_out,
        effective_dv_gain_ms = gain_ms,
        oberth_multiplier    = mult,
    }
}

// Plans a patched-conic hyperbolic gravity assist (optionally powered via Oberth burn
// at periapsis) around `flyby_body` at encounter timestamp `enc_s`.
plan_gravity_assist :: proc(
    flyby_body: Body_ID,
    in_pos_helio_km, in_vel_helio_kms: Vec3,
    enc_s: i64,
    periapsis_alt_km: f64,
    prograde_boost := true,
    powered_dv_ms := 0.0,
) -> Gravity_Assist_Plan {
    b := SOLAR_BODIES[flyby_body]
    mu := b.mu_km3_s2
    body_pos, body_vel := body_heliocentric_state(flyby_body, enc_s)

    safe_periapsis := (periapsis_alt_km > b.atmo_top_km) && (b.radius_km + periapsis_alt_km > b.radius_km)
    r_p := max(b.radius_km + max(periapsis_alt_km, 0.0), 1.0)

    v_inf_in_vec := v3_sub(in_vel_helio_kms, body_vel)
    v_inf_in := v3_len(v_inf_in_vec)

    v_inf_out := v_inf_in
    if math.abs(powered_dv_ms) > 1e-9 {
        ob := compute_oberth_burn(flyby_body, periapsis_alt_km, v_inf_in, powered_dv_ms)
        v_inf_out = ob.v_inf_after_kms
    }

    turn_angle_rad := 0.0
    if mu > 0.0 && v_inf_in > 1e-9 {
        e_in := 1.0 + (r_p * v_inf_in * v_inf_in) / mu
        half_in := math.asin(clamp(1.0 / max(e_in, 1.0), -1.0, 1.0))
        if math.abs(powered_dv_ms) > 1e-9 && v_inf_out > 1e-9 {
            e_out := 1.0 + (r_p * v_inf_out * v_inf_out) / mu
            half_out := math.asin(clamp(1.0 / max(e_out, 1.0), -1.0, 1.0))
            turn_angle_rad = half_in + half_out
        } else {
            turn_angle_rad = 2.0 * half_in
        }
    }

    out_vel := in_vel_helio_kms
    if v_inf_in > 1e-9 {
        u_in := v3_scale(v_inf_in_vec, 1.0 / v_inf_in)
        b_hat := v3_len(body_vel) > 1e-9 ? v3_norm(body_vel) : v3_norm(in_vel_helio_kms)
        target_hat := prograde_boost ? b_hat : v3_scale(b_hat, -1.0)

        cos_theta := clamp(v3_dot(u_in, target_hat), -1.0, 1.0)
        theta := math.acos(cos_theta)
        rot_angle := min(turn_angle_rad, theta)

        axis := v3_cross(u_in, target_hat)
        if v3_len(axis) < 1e-9 {
            orb_normal := v3_cross(body_pos, body_vel)
            if v3_len(orb_normal) < 1e-9 {
                orb_normal = Vec3{0, 0, 1}
            }
            axis = v3_cross(orb_normal, u_in)
            if v3_len(axis) < 1e-9 {
                axis = Vec3{0, 0, 1}
            } else {
                axis = v3_norm(orb_normal)
            }
        } else {
            axis = v3_norm(axis)
        }

        u_out := rotate_unit_around_axis(u_in, axis, rot_angle)
        out_vel = v3_add(body_vel, v3_scale(u_out, v_inf_out))
    } else if v_inf_out > 1e-9 {
        b_hat := v3_len(body_vel) > 1e-9 ? v3_norm(body_vel) : Vec3{0, 1, 0}
        target_hat := prograde_boost ? b_hat : v3_scale(b_hat, -1.0)
        out_vel = v3_add(body_vel, v3_scale(target_hat, v_inf_out))
    }

    dv_gain_ms := (v3_len(out_vel) - v3_len(in_vel_helio_kms)) * 1000.0
    out_orbit := state_to_kepler(.Sun, in_pos_helio_km, out_vel, enc_s)

    return Gravity_Assist_Plan{
        flyby_body              = flyby_body,
        periapsis_alt_km        = periapsis_alt_km,
        safe_periapsis          = safe_periapsis,
        v_inf_kms               = v_inf_in,
        turn_angle_rad          = turn_angle_rad,
        heliocentric_dv_gain_ms = dv_gain_ms,
        powered_dv_ms           = powered_dv_ms,
        out_vel_helio_kms       = out_vel,
        out_orbit               = out_orbit,
    }
}

// Evaluates a patched-conic gravity-assist corridor `origin -> assist_body -> dest`
// against a direct Hohmann transfer, computing required delta-v, savings, and extra transit days.
evaluate_slingshot_route :: proc(origin, assist_body, dest: Body_ID) -> Slingshot_Route {
    if origin == assist_body || assist_body == dest || origin == dest {
        return Slingshot_Route{origin = origin, assist_body = assist_body, dest = dest}
    }

    // Special case: launch-moon slingshot (e.g., Earth -> Moon -> Mars/Ceres).
    if SOLAR_BODIES[assist_body].parent == origin && SOLAR_BODIES[origin].parent == .Sun && SOLAR_BODIES[dest].parent == .Sun {
        return evaluate_launch_moon_slingshot(origin, assist_body, dest)
    }

    // Special case: arrival-moon capture assist (e.g., Earth -> Ganymede -> Jupiter, Earth -> Titan -> Saturn).
    if SOLAR_BODIES[assist_body].parent == dest && SOLAR_BODIES[origin].parent == .Sun && SOLAR_BODIES[dest].parent == .Sun {
        return evaluate_arrival_moon_slingshot(origin, assist_body, dest)
    }

    p_orig := SOLAR_BODIES[origin].parent
    p_asst := SOLAR_BODIES[assist_body].parent
    p_dest := SOLAR_BODIES[dest].parent

    if p_orig == p_asst && p_asst == p_dest && origin != .Sun && assist_body != .Sun && dest != .Sun {
        return evaluate_same_parent_slingshot(
            p_orig,
            origin, SOLAR_BODIES[origin].orbit.a_km,
            assist_body, SOLAR_BODIES[assist_body].orbit.a_km,
            dest, SOLAR_BODIES[dest].orbit.a_km,
        )
    }

    // Fallback: resolve top-level Sun-orbiting hosts for cross-system combinations.
    h_orig := top_sun_host(origin)
    h_asst := top_sun_host(assist_body)
    h_dest := top_sun_host(dest)
    if h_orig == h_asst || h_asst == h_dest || h_orig == h_dest {
        return Slingshot_Route{origin = origin, assist_body = assist_body, dest = dest}
    }
    res := evaluate_same_parent_slingshot(
        .Sun,
        h_orig, SOLAR_BODIES[h_orig].orbit.a_km,
        h_asst, SOLAR_BODIES[h_asst].orbit.a_km,
        h_dest, SOLAR_BODIES[h_dest].orbit.a_km,
    )
    res.origin = origin
    res.assist_body = assist_body
    res.dest = dest
    return res
}

@(private="file")
rotate_unit_around_axis :: proc(v, axis: Vec3, angle_rad: f64) -> Vec3 {
    c := math.cos(angle_rad)
    s := math.sin(angle_rad)
    k_dot_v := v3_dot(axis, v)
    return v3_add(
        v3_add(v3_scale(v, c), v3_scale(v3_cross(axis, v), s)),
        v3_scale(axis, k_dot_v * (1.0 - c)),
    )
}

@(private="file")
top_sun_host :: proc(id: Body_ID) -> Body_ID {
    cur := id
    for _ in 0..<4 {
        b := SOLAR_BODIES[cur]
        if b.parent == .Sun || cur == .Sun {
            return cur
        }
        cur = b.parent
    }
    return cur
}

@(private="file")
safe_flyby_alt_km :: proc(body: Body_ID) -> f64 {
    b := SOLAR_BODIES[body]
    return max(b.atmo_top_km + 200.0, b.radius_km * 0.15)
}

@(private="file")
oberth_burn_for_v_inf :: proc(body: Body_ID, alt_km, v_inf_in_kms, v_inf_target_kms: f64) -> f64 {
    b := SOLAR_BODIES[body]
    mu := b.mu_km3_s2
    r_p := max(b.radius_km + max(alt_km, 0.0), 1.0)
    if mu <= 0.0 {
        return max(0.0, (v_inf_target_kms - v_inf_in_kms) * 1000.0)
    }
    two_mu_over_rp := 2.0 * mu / r_p
    v_p_in := math.sqrt(v_inf_in_kms * v_inf_in_kms + two_mu_over_rp)
    v_p_target := math.sqrt(v_inf_target_kms * v_inf_target_kms + two_mu_over_rp)
    return max(0.0, (v_p_target - v_p_in) * 1000.0)
}

@(private="file")
evaluate_same_parent_slingshot :: proc(
    parent: Body_ID,
    origin: Body_ID, r1: f64,
    assist_body: Body_ID, r2: f64,
    dest: Body_ID, r3: f64,
) -> Slingshot_Route {
    mu_p := body_mu(parent)
    if mu_p <= 0.0 || r1 <= 0.0 || r2 <= 0.0 || r3 <= 0.0 {
        return Slingshot_Route{origin = origin, assist_body = assist_body, dest = dest}
    }

    h_direct := plan_hohmann_transfer(parent, r1, r3)
    h_leg1 := plan_hohmann_transfer(parent, r1, r2)
    h_leg2 := plan_hohmann_transfer(parent, r2, r3)

    v_assist_circ := math.sqrt(mu_p / r2)
    v_arr_12 := math.sqrt(mu_p * (2.0 / r2 - 1.0 / h_leg1.transfer_a_km))
    v_dep_23 := math.sqrt(mu_p * (2.0 / r2 - 1.0 / h_leg2.transfer_a_km))

    v_inf_in := math.abs(v_arr_12 - v_assist_circ)
    v_inf_needed := math.abs(v_dep_23 - v_assist_circ)

    safe_alt := safe_flyby_alt_km(assist_body)
    b_asst := SOLAR_BODIES[assist_body]
    r_p := b_asst.radius_km + safe_alt
    turn_angle := 0.0
    if b_asst.mu_km3_s2 > 0.0 && v_inf_in > 1e-9 {
        e_hyp := 1.0 + (r_p * v_inf_in * v_inf_in) / b_asst.mu_km3_s2
        turn_angle = 2.0 * math.asin(clamp(1.0 / max(e_hyp, 1.0), -1.0, 1.0))
    }

    // Check whether an unpowered gravity assist at `safe_alt` can rotate v_inf_in
    // into the desired outward/inward leg2 velocity without an Oberth burn.
    prograde_boost := r3 > r2
    dv_assist_ms := 0.0

    if prograde_boost {
        // Incoming v_inf relative to assist body: negative if arriving from inner orbit (r1 < r2),
        // positive if arriving from outer orbit (r1 > r2).
        max_helio_speed: f64
        if r1 < r2 {
            // Arriving slower than assist body -> rotate from -t_hat toward +t_hat by turn_angle.
            cos_out := -math.cos(turn_angle)
            max_helio_speed = math.sqrt(
                v_assist_circ * v_assist_circ + v_inf_in * v_inf_in + 2.0 * v_assist_circ * v_inf_in * cos_out,
            )
        } else {
            // Already arriving faster than assist body.
            max_helio_speed = v_arr_12
        }
        if max_helio_speed < v_dep_23 {
            dv_assist_ms = oberth_burn_for_v_inf(assist_body, safe_alt, v_inf_in, v_inf_needed)
        }
    } else {
        // Braking assist (r3 < r2) to drop periapsis inward.
        min_helio_speed: f64
        if r1 > r2 {
            // Arriving faster than assist body -> rotate from +t_hat toward -t_hat by turn_angle.
            cos_out := math.cos(turn_angle)
            min_helio_speed = math.sqrt(
                max(0.0, v_assist_circ * v_assist_circ + v_inf_in * v_inf_in + 2.0 * v_assist_circ * v_inf_in * cos_out),
            )
        } else {
            min_helio_speed = v_arr_12
        }
        if min_helio_speed > v_dep_23 {
            dv_assist_ms = oberth_burn_for_v_inf(assist_body, safe_alt, v_inf_in, v_inf_needed)
        }
    }

    assisted_dv_ms := h_leg1.dv1_ms + dv_assist_ms + h_leg2.dv2_ms
    dv_saved_ms := h_direct.total_dv_ms - assisted_dv_ms
    extra_days := (h_leg1.transfer_time_s + h_leg2.transfer_time_s - h_direct.transfer_time_s) / DAY_S

    return Slingshot_Route{
        origin         = origin,
        assist_body    = assist_body,
        dest           = dest,
        direct_dv_ms   = h_direct.total_dv_ms,
        assisted_dv_ms = assisted_dv_ms,
        dv_saved_ms    = dv_saved_ms,
        extra_days     = extra_days,
        recommended    = dv_saved_ms > 50.0,
    }
}

@(private="file")
evaluate_launch_moon_slingshot :: proc(origin, moon, dest: Body_ID) -> Slingshot_Route {
    b_orig := SOLAR_BODIES[origin]
    b_moon := SOLAR_BODIES[moon]
    mu_orig := b_orig.mu_km3_s2
    mu_moon := b_moon.mu_km3_s2

    r_park := b_orig.radius_km + 250.0
    r_moon := b_moon.orbit.a_km

    h_direct := plan_hohmann_transfer(.Sun, b_orig.orbit.a_km, SOLAR_BODIES[dest].orbit.a_km)
    v_inf_dest := h_direct.dv1_ms / 1000.0

    v_park := math.sqrt(mu_orig / r_park)
    v_p_direct := math.sqrt(v_inf_dest * v_inf_dest + 2.0 * mu_orig / r_park)
    dv_dep_direct := (v_p_direct - v_park) * 1000.0
    direct_dv_ms := dv_dep_direct + h_direct.dv2_ms

    h_to_moon := plan_hohmann_transfer(origin, r_park, r_moon)
    v_moon := math.sqrt(mu_orig / r_moon)
    v_arr_moon := math.sqrt(mu_orig * (2.0 / r_moon - 1.0 / h_to_moon.transfer_a_km))
    v_inf_moon := math.abs(v_moon - v_arr_moon)

    r_pm := b_moon.radius_km + max(b_moon.atmo_top_km + 100.0, 100.0)
    turn_m := 0.0
    if mu_moon > 0.0 && v_inf_moon > 1e-9 {
        e_m := 1.0 + (r_pm * v_inf_moon * v_inf_moon) / mu_moon
        turn_m = 2.0 * math.asin(clamp(1.0 / max(e_m, 1.0), -1.0, 1.0))
    }

    // Moon flyby deflects v_inf_moon toward prograde orbital motion around origin.
    v_out_sq := v_moon * v_moon + v_inf_moon * v_inf_moon - 2.0 * v_moon * v_inf_moon * math.cos(turn_m)
    v_esc_moon_sq := 2.0 * mu_orig / r_moon
    v_inf_free_sq := max(0.0, v_out_sq - v_esc_moon_sq)

    v_p_after_moon := math.sqrt(v_inf_free_sq + 2.0 * mu_orig / r_park)
    dv_kick_ms := max(0.0, (v_p_direct - v_p_after_moon) * 1000.0)

    assisted_dv_ms := h_to_moon.dv1_ms + dv_kick_ms + h_direct.dv2_ms
    dv_saved_ms := direct_dv_ms - assisted_dv_ms
    extra_days := (2.0 * h_to_moon.transfer_time_s) / DAY_S

    return Slingshot_Route{
        origin         = origin,
        assist_body    = moon,
        dest           = dest,
        direct_dv_ms   = direct_dv_ms,
        assisted_dv_ms = assisted_dv_ms,
        dv_saved_ms    = dv_saved_ms,
        extra_days     = extra_days,
        recommended    = dv_saved_ms > 50.0,
    }
}

@(private="file")
evaluate_arrival_moon_slingshot :: proc(origin, moon, dest: Body_ID) -> Slingshot_Route {
    b_dest := SOLAR_BODIES[dest]
    b_moon := SOLAR_BODIES[moon]
    mu_dest := b_dest.mu_km3_s2
    mu_moon := b_moon.mu_km3_s2

    r_park := b_dest.radius_km + max(b_dest.atmo_top_km + 500.0, 500.0)
    r_moon := b_moon.orbit.a_km

    h_direct := plan_hohmann_transfer(.Sun, SOLAR_BODIES[origin].orbit.a_km, b_dest.orbit.a_km)
    v_inf_arr := h_direct.dv2_ms / 1000.0

    v_park := math.sqrt(mu_dest / r_park)
    v_p_arr := math.sqrt(v_inf_arr * v_inf_arr + 2.0 * mu_dest / r_park)
    dv_cap_direct := (v_p_arr - v_park) * 1000.0
    direct_dv_ms := h_direct.dv1_ms + dv_cap_direct

    v_moon := math.sqrt(mu_dest / r_moon)
    v_arr_at_moon := math.sqrt(v_inf_arr * v_inf_arr + 2.0 * mu_dest / r_moon)
    v_inf_moon := math.abs(v_arr_at_moon - v_moon)

    r_pm := b_moon.radius_km + max(b_moon.atmo_top_km + 150.0, 150.0)
    turn_m := 0.0
    if mu_moon > 0.0 && v_inf_moon > 1e-9 {
        e_m := 1.0 + (r_pm * v_inf_moon * v_inf_moon) / mu_moon
        turn_m = 2.0 * math.asin(clamp(1.0 / max(e_m, 1.0), -1.0, 1.0))
    }

    // Braking flyby at destination moon lowers dest-relative speed before capture burn.
    v_out_sq := max(0.0, v_moon * v_moon + v_inf_moon * v_inf_moon + 2.0 * v_moon * v_inf_moon * math.cos(turn_m))
    v_esc_moon_sq := 2.0 * mu_dest / r_moon
    v_inf_after_sq := max(0.0, v_out_sq - v_esc_moon_sq)
    v_p_assisted := math.sqrt(v_inf_after_sq + 2.0 * mu_dest / r_park)
    dv_cap_assisted := max(0.0, (v_p_assisted - v_park) * 1000.0)

    assisted_dv_ms := h_direct.dv1_ms + dv_cap_assisted
    dv_saved_ms := direct_dv_ms - assisted_dv_ms
    h_moon_to_park := plan_hohmann_transfer(dest, r_moon, r_park)
    extra_days := h_moon_to_park.transfer_time_s / DAY_S

    return Slingshot_Route{
        origin         = origin,
        assist_body    = moon,
        dest           = dest,
        direct_dv_ms   = direct_dv_ms,
        assisted_dv_ms = assisted_dv_ms,
        dv_saved_ms    = dv_saved_ms,
        extra_days     = extra_days,
        recommended    = dv_saved_ms > 50.0,
    }
}
