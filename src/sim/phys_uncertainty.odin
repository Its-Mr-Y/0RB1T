package sim

import "core:math"

Search_Arc :: struct {
    points_helio:   [9]Vec3,
    point_count:    int,
    arc_length_km:  f64,
    along_track_km: f64,
    cross_track_km: f64,
    is_lost_track:  bool,
}

@(private="file")
INIT_ALONG_RATIO :: 0.8944271909999159 // 2 / sqrt(5)

@(private="file")
INIT_CROSS_RATIO :: 0.4472135954999579 // 1 / sqrt(5)

@(private="file")
CROSS_GROWTH_RATIO :: 0.05

@(private="file")
LN10_CONST :: 2.302585092994046

@(private="file")
unc_is_finite :: proc(x: f64) -> bool {
    return !math.is_nan(x) && !math.is_inf(x, 0)
}

@(private="file")
unc_v3_is_finite :: proc(v: Vec3) -> bool {
    return unc_is_finite(v.x) && unc_is_finite(v.y) && unc_is_finite(v.z)
}

@(private="file")
unc_orbit_half_circumference_km :: proc(el: Kepler_Elements) -> f64 {
    abs_a := math.abs(el.a_km)
    if !unc_is_finite(abs_a) || abs_a <= 0.0 {
        return 1_000_000.0
    }
    if el.e < 1.0 && el.a_km > 0.0 {
        e := clamp(el.e, 0.0, 0.9999)
        b := abs_a * math.sqrt(max(0.0, 1.0 - e * e))
        // Ramanujan ellipse circumference / 2
        circ := math.PI * (3.0 * (abs_a + b) - math.sqrt(max(0.0, (3.0 * abs_a + b) * (abs_a + 3.0 * b))))
        if unc_is_finite(circ) && circ > 0.0 {
            return 0.5 * circ
        }
        return math.PI * abs_a
    }
    // Hyperbolic escape/flyby: cap at a finite heliocentric/local scale
    peri := kepler_periapsis_km(el)
    cap := clamp(max(abs_a * 2.0, peri * math.PI), 100_000.0, 20.0 * AU_KM)
    return cap
}

@(private="file")
unc_is_bounded_track :: proc(obj: Space_Object) -> bool {
    if obj.kind == .Natural_Moon {
        return true
    }
    if (obj.kind == .Player_Probe || obj.kind == .Space_Station) &&
       obj.alive && !obj.rad_fault && obj.health_pct > 20.0 && len(obj.owner_agency) > 0 {
        return true
    }
    return false
}

@(private="file")
unc_da_fraction :: proc(entry: Catalog_Entry) -> f64 {
    base_frac: f64
    switch entry.level {
    case .Undetected:         base_frac = 5.0e-4
    case .Unidentified_Track: base_frac = 2.5e-4
    case .Orbit_Determined:   base_frac = 8.0e-5
    case .Identified:         base_frac = 2.5e-5
    case .Spectral_Assayed:   base_frac = 1.0e-5
    }
    obs_factor := 1.0 / math.sqrt(f64(max(entry.observation_count, 1)))
    tri_factor := 1.0 / f64(1 + max(entry.triangulation_baselines, 0))
    return base_frac * clamp(obs_factor, 0.25, 1.0) * clamp(tri_factor, 0.35, 1.0)
}

@(private="file")
unc_drag_amplification :: proc(obj: Space_Object, drag_mult: f64, dt_s: f64) -> (mult: f64, quad_km: f64) {
    body := SOLAR_BODIES[obj.orbit.parent]
    if body.atmo_top_km <= 0.0 {
        return 1.0, 0.0
    }
    peri_alt_km := kepler_periapsis_km(obj.orbit) - body.radius_km
    eff_ceil_km := body.atmo_top_km * 2.2
    if !unc_is_finite(peri_alt_km) || peri_alt_km >= eff_ceil_km {
        return 1.0, 0.0
    }

    alt_clamped := max(0.0, peri_alt_km)
    scale_km := max(body.atmo_top_km * 0.45, 25.0)
    alt_factor := math.exp(-max(0.0, alt_clamped - 0.25 * body.atmo_top_km) / scale_km)

    ballistic := 1.0
    if obj.mass_kg > 0.0 && obj.area_m2 > 0.0 {
        cd := obj.cd > 0.1 ? obj.cd : 2.2
        ballistic = clamp((obj.area_m2 * cd) / obj.mass_kg * 50.0, 0.6, 4.0)
    } else if obj.kind == .Space_Debris || obj.is_tumbling {
        ballistic = 1.6
    }

    d_mult := unc_is_finite(drag_mult) ? clamp(drag_mult, 1.0, 20.0) : 1.0
    mult = 1.0 + alt_factor * ballistic * d_mult * 1.25

    dt_days := max(0.0, dt_s / DAY_S)
    quad_km = 1.8 * alt_factor * ballistic * d_mult * dt_days * dt_days
    return mult, quad_km
}

@(private="file")
unc_lost_track_threshold_km :: proc(el: Kepler_Elements) -> f64 {
    #partial switch el.parent {
    case .Sun:
        return 500_000.0
    case .Jupiter, .Saturn, .Uranus, .Neptune:
        return 50_000.0
    case .Earth, .Mars, .Venus, .Mercury:
        return 5_000.0
    case:
        return 2_000.0
    }
}

// Propagates secular astrodynamics orbital uncertainty (along-track & cross-track)
// since `entry.last_observed_s`, capping at half the orbital circumference.
propagate_catalog_uncertainty :: proc(entry: ^Catalog_Entry, obj: Space_Object, now_s: i64, drag_mult := 1.0) {
    if entry == nil || !obj.alive {
        return
    }

    if !unc_is_finite(entry.sigma_km) || entry.sigma_km < 0.0 {
        entry.sigma_km = 1.0
    }
    if !unc_is_finite(entry.along_track_sigma_km) || entry.along_track_sigma_km < 0.0 {
        entry.along_track_sigma_km = 0.0
    }
    if !unc_is_finite(entry.cross_track_sigma_km) || entry.cross_track_sigma_km < 0.0 {
        entry.cross_track_sigma_km = 0.0
    }

    // Initialize along-track and cross-track from scalar sigma_km if unset.
    if entry.along_track_sigma_km <= 0.0 && entry.cross_track_sigma_km <= 0.0 {
        s0 := max(0.0, entry.sigma_km)
        entry.along_track_sigma_km = s0 * INIT_ALONG_RATIO
        entry.cross_track_sigma_km = s0 * INIT_CROSS_RATIO
    } else if entry.along_track_sigma_km <= 0.0 {
        entry.along_track_sigma_km = entry.cross_track_sigma_km * 2.0
    } else if entry.cross_track_sigma_km <= 0.0 {
        entry.cross_track_sigma_km = entry.along_track_sigma_km * 0.5
    }

    half_circ := unc_orbit_half_circumference_km(obj.orbit)
    cross_cap := half_circ * 0.25

    if entry.last_observed_s <= 0 || now_s <= entry.last_observed_s {
        entry.along_track_sigma_km = min(entry.along_track_sigma_km, half_circ)
        entry.cross_track_sigma_km = min(entry.cross_track_sigma_km, cross_cap)
        entry.sigma_km = math.sqrt(
            entry.along_track_sigma_km * entry.along_track_sigma_km +
            entry.cross_track_sigma_km * entry.cross_track_sigma_km,
        )
        return
    }

    abs_a := math.abs(obj.orbit.a_km)
    mu := body_mu(obj.orbit.parent)
    if !unc_is_finite(abs_a) || abs_a < 1e-3 || mu <= 0.0 {
        return
    }

    dt := f64(now_s - entry.last_observed_s)
    dt_days := dt / DAY_S

    along_cap := half_circ
    c_cap := cross_cap
    along_growth: f64

    if unc_is_bounded_track(obj) {
        if obj.kind == .Natural_Moon {
            along_cap = min(2.0, half_circ)
            c_cap = min(1.0, cross_cap)
            along_growth = 0.015 * math.sqrt(dt_days)
        } else {
            along_cap = min(5.0, half_circ)
            c_cap = min(2.0, cross_cap)
            along_growth = 0.08 * math.sqrt(dt_days)
        }
    } else {
        n := math.sqrt(mu / (abs_a * abs_a * abs_a))
        da_km := max(unc_da_fraction(entry^) * abs_a, 0.05)

        ecc := clamp(obj.orbit.e, 0.0, 2.5)
        ecc_amp := 1.0 + 2.5 * ecc * ecc
        if obj.kind == .Comet {
            ecc_amp *= 1.6
        }

        drag_amp, drag_quad_km := unc_drag_amplification(obj, drag_mult, dt)
        // Secular mean-motion drift: ds = 1.5 * n * da * dt
        along_growth = (1.5 * n * da_km * dt) * ecc_amp * drag_amp + drag_quad_km
        if !unc_is_finite(along_growth) || along_growth < 0.0 {
            along_growth = half_circ
        }
    }

    cross_growth := CROSS_GROWTH_RATIO * along_growth

    // Recover epoch baseline (along_0, cross_0) so repeated propagation calls are step-invariant.
    denom :: 1.0 - 2.0 * CROSS_GROWTH_RATIO
    g_prev := max(0.0, (entry.along_track_sigma_km - 2.0 * entry.cross_track_sigma_km) / denom)
    along_0 := max(0.0, entry.along_track_sigma_km - g_prev)
    cross_0 := max(0.0, entry.cross_track_sigma_km - CROSS_GROWTH_RATIO * g_prev)

    new_along := min(along_cap, max(entry.along_track_sigma_km, along_0 + along_growth))
    new_cross := min(c_cap, max(entry.cross_track_sigma_km, cross_0 + cross_growth))

    if !unc_is_finite(new_along) { new_along = along_cap }
    if !unc_is_finite(new_cross) { new_cross = c_cap }

    entry.along_track_sigma_km = new_along
    entry.cross_track_sigma_km = new_cross
    entry.sigma_km = math.sqrt(new_along * new_along + new_cross * new_cross)
}

// Propagates catalog uncertainty for all entries in `u.knowledge` belonging to `agency_id`
// without any heap allocations.
propagate_all_uncertainties :: proc(u: ^Universe, agency_id: string, now_s: i64, drag_mult := 1.0) {
    if u == nil || len(agency_id) == 0 {
        return
    }
    prefix_len := len(agency_id)
    for key, &entry in u.knowledge {
        if len(key) <= prefix_len + 1 { continue }
        if key[:prefix_len] != agency_id || key[prefix_len] != ':' { continue }

        obj_ptr: ^Space_Object
        idx := int(entry.object_id) - 1
        if idx >= 0 && idx < len(u.objects) && u.objects[idx].id == entry.object_id {
            obj_ptr = &u.objects[idx]
        } else {
            found_ptr, ok := universe_find_object(u, entry.object_id)
            if ok {
                obj_ptr = found_ptr
            }
        }
        if obj_ptr == nil || !obj_ptr.alive {
            continue
        }
        propagate_catalog_uncertainty(&entry, obj_ptr^, now_s, drag_mult)
    }
}

// Samples a 9-point 3D heliocentric search arc centered at `now_s` spanning [-2σ .. +2σ]
// along `obj.orbit` for `TRACK` visualization and lost-track detection.
compute_search_arc :: proc(obj: Space_Object, entry: Catalog_Entry, now_s: i64) -> Search_Arc {
    arc: Search_Arc
    abs_a := math.abs(obj.orbit.a_km)
    mu := body_mu(obj.orbit.parent)
    if !unc_is_finite(abs_a) || abs_a < 1e-3 || mu <= 0.0 {
        return arc
    }

    along_km := entry.along_track_sigma_km
    if !unc_is_finite(along_km) || along_km <= 0.0 {
        s := unc_is_finite(entry.sigma_km) && entry.sigma_km > 0.0 ? entry.sigma_km : 0.0
        along_km = s * INIT_ALONG_RATIO
    }
    cross_km := entry.cross_track_sigma_km
    if !unc_is_finite(cross_km) || cross_km <= 0.0 {
        s := unc_is_finite(entry.sigma_km) && entry.sigma_km > 0.0 ? entry.sigma_km : 0.0
        cross_km = s * INIT_CROSS_RATIO
    }

    par_pos_now, _ := body_heliocentric_state(obj.orbit.parent, now_s)
    if !unc_v3_is_finite(par_pos_now) {
        par_pos_now = {}
    }

    _, rel_vel_now := kepler_to_state(obj.orbit, now_s)
    speed_kms := max(v3_len(rel_vel_now), 1e-3)
    if !unc_is_finite(speed_kms) {
        speed_kms = 1.0
    }

    sigma_t_s := along_km / speed_kms
    half_span_s := 2.0 * sigma_t_s
    period_s := kepler_period_s(obj.orbit)
    if period_s > 0.0 && unc_is_finite(period_s) {
        half_span_s = min(half_span_s, 0.49 * period_s)
    } else {
        half_span_s = min(half_span_s, 180.0 * DAY_S)
    }
    if !unc_is_finite(half_span_s) || half_span_s < 0.0 {
        half_span_s = 0.0
    }

    n := math.sqrt(mu / (abs_a * abs_a * abs_a))
    for i in 0..<9 {
        u := (f64(i) - 4.0) / 4.0
        dt_off := u * half_span_s
        el_pt := obj.orbit
        el_pt.m0_rad = obj.orbit.m0_rad + n * dt_off
        rel_p, _ := kepler_to_state(el_pt, now_s)
        pt := v3_add(par_pos_now, rel_p)
        if !unc_v3_is_finite(pt) {
            pt = par_pos_now
        }
        arc.points_helio[i] = pt
    }
    arc.point_count = 9

    total_len := 0.0
    for i in 0..<8 {
        seg := v3_dist(arc.points_helio[i], arc.points_helio[i + 1])
        if unc_is_finite(seg) && seg >= 0.0 {
            total_len += seg
        }
    }
    arc.arc_length_km = total_len
    arc.along_track_km = along_km
    arc.cross_track_km = cross_km
    arc.is_lost_track = along_km > unc_lost_track_threshold_km(obj.orbit)
    return arc
}

// Computes extra USD bounty for hunting down and reacquiring a stale or lost track.
reacquisition_bounty_usd :: proc(entry: Catalog_Entry) -> i64 {
    s_tot := unc_is_finite(entry.sigma_km) && entry.sigma_km > 0.0 ? entry.sigma_km : 0.0
    s_along := unc_is_finite(entry.along_track_sigma_km) && entry.along_track_sigma_km > 0.0 ? entry.along_track_sigma_km : 0.0
    eff_sigma := max(s_tot, s_along)
    if eff_sigma <= 2.0 {
        return 5_000
    }

    log10_sigma := math.ln(1.0 + eff_sigma) / LN10_CONST
    log_bonus := 35_000.0 * log10_sigma
    linear_bonus := min(350_000.0, eff_sigma * 15.0)
    lost_bonus := eff_sigma > 5_000.0 ? 50_000.0 : 0.0
    deep_lost_bonus := eff_sigma > 500_000.0 ? 150_000.0 : 0.0
    mult := entry.catalogued ? 1.15 : 1.0

    raw := (5_000.0 + log_bonus + linear_bonus + lost_bonus + deep_lost_bonus) * mult
    if !unc_is_finite(raw) {
        return 750_000
    }
    return clamp(i64(math.round(raw)), i64(5_000), i64(750_000))
}
