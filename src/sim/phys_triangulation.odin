package sim

import "core:fmt"
import "core:math"

// =========================================================================
// COOPERATIVE MULTI-BASELINE ORBIT DETERMINATION & PARALLAX TRIANGULATION
// =========================================================================

Observer_Fix :: struct {
    agency_id:             string,
    observer_pos_helio_km: Vec3,
    observed_s:            i64,
    angular_err_rad:       f64,
}

Triangulation_Result :: struct {
    ok:                 bool,
    baseline_km:        f64,
    parallax_angle_deg: f64,
    gdop:               f64,
    combined_sigma_km:  f64,
    improvement_ratio:  f64,
    split_bonus_usd:    i64,
    contributors:       int,
}

@(private="file")
GDOP_MAX :: 1_000_000.0

@(private="file")
SIGMA_FLOOR_KM :: 0.001

@(private="file")
is_finite_f64 :: proc(v: f64) -> bool {
    return !math.is_nan(v) && !math.is_inf(v)
}

@(private="file")
is_finite_v3 :: proc(v: Vec3) -> bool {
    return is_finite_f64(v.x) && is_finite_f64(v.y) && is_finite_f64(v.z)
}

@(private="file")
count_distinct_agencies :: proc(fixes: []Observer_Fix) -> int {
    count := 0
    for i in 0..<len(fixes) {
        aid := fixes[i].agency_id
        if len(aid) == 0 { continue }
        seen := false
        for j in 0..<i {
            if fixes[j].agency_id == aid {
                seen = true
                break
            }
        }
        if !seen {
            count += 1
        }
    }
    return count
}

// Computes real 3D heliocentric position of an Earth ground station accounting for
// Earth's sidereal rotation (EARTH_SIDEREAL_DAY_S), longitude, latitude, and mean radius.
ground_station_helio_pos :: proc(gs: Ground_Station, now_s: i64) -> Vec3 {
    earth_pos, _ := body_heliocentric_state(.Earth, now_s)
    dt_s := f64(now_s - SOLAR_EPOCH)
    spin_rad := wrap_two_pi(2.0 * math.PI * (dt_s / EARTH_SIDEREAL_DAY_S))
    lon_rad := gs.longitude_deg * DEG2RAD + spin_rad
    lat_rad := clamp(gs.latitude_deg, -90.0, 90.0) * DEG2RAD
    r_earth := SOLAR_BODIES[.Earth].radius_km
    cos_lat := math.cos(lat_rad)
    local_offset := Vec3{
        r_earth * cos_lat * math.cos(lon_rad),
        r_earth * cos_lat * math.sin(lon_rad),
        r_earth * math.sin(lat_rad),
    }
    return v3_add(earth_pos, local_offset)
}

// Evaluates multi-baseline parallax geometry and GDOP-driven uncertainty collapse.
compute_triangulated_fix :: proc(fixes: []Observer_Fix, tgt_helio_km: Vec3, prior_sigma_km: f64) -> Triangulation_Result {
    safe_prior := is_finite_f64(prior_sigma_km) && prior_sigma_km > 0.0 ? prior_sigma_km : 0.0
    if len(fixes) < 2 || safe_prior <= 0.0 || !is_finite_v3(tgt_helio_km) {
        return Triangulation_Result{
            ok                = false,
            combined_sigma_km = safe_prior,
            improvement_ratio = 1.0,
        }
    }

    for f in fixes {
        if !is_finite_v3(f.observer_pos_helio_km) || !is_finite_f64(f.angular_err_rad) {
            return Triangulation_Result{
                ok                = false,
                combined_sigma_km = safe_prior,
                improvement_ratio = 1.0,
            }
        }
    }

    contributors := count_distinct_agencies(fixes)

    best_i := 0
    best_j := 1
    max_baseline_km := -1.0
    for i in 0..<len(fixes) {
        for j in (i + 1)..<len(fixes) {
            b := v3_dist(fixes[i].observer_pos_helio_km, fixes[j].observer_pos_helio_km)
            if b > max_baseline_km {
                max_baseline_km = b
                best_i = i
                best_j = j
            }
        }
    }

    obs_a := fixes[best_i].observer_pos_helio_km
    obs_b := fixes[best_j].observer_pos_helio_km
    vec_a := v3_sub(tgt_helio_km, obs_a)
    vec_b := v3_sub(tgt_helio_km, obs_b)
    r_a := v3_len(vec_a)
    r_b := v3_len(vec_b)
    if r_a < 1e-6 || r_b < 1e-6 {
        return Triangulation_Result{
            ok                = false,
            baseline_km       = max(0.0, max_baseline_km),
            combined_sigma_km = safe_prior,
            improvement_ratio = 1.0,
            contributors      = contributors,
        }
    }

    if max_baseline_km < 1e-3 {
        return Triangulation_Result{
            ok                 = true,
            baseline_km        = max(0.0, max_baseline_km),
            parallax_angle_deg = 0.0,
            gdop               = GDOP_MAX,
            combined_sigma_km  = safe_prior,
            improvement_ratio  = 1.0,
            split_bonus_usd    = 0,
            contributors       = contributors,
        }
    }

    dir_a := v3_scale(vec_a, 1.0 / r_a)
    dir_b := v3_scale(vec_b, 1.0 / r_b)
    cos_theta := clamp(v3_dot(dir_a, dir_b), -1.0, 1.0)
    theta_rad := math.acos(cos_theta)
    parallax_deg := theta_rad * RAD2DEG
    sin_theta := math.sin(theta_rad)
    gdop := clamp(1.0 / max(sin_theta, 1e-6), 1.0, GDOP_MAX)

    err_a := fixes[best_i].angular_err_rad > 0.0 ? fixes[best_i].angular_err_rad : 1e-6
    err_b := fixes[best_j].angular_err_rad > 0.0 ? fixes[best_j].angular_err_rad : 1e-6
    eff_err := max(math.sqrt(0.5 * (err_a * err_a + err_b * err_b)), 1e-9)

    r_avg := 0.5 * (r_a + r_b)
    sigma_astrom := r_avg * eff_err * gdop

    coop_weight := f64(max(contributors, 1))
    err_quality := clamp(1e-3 / eff_err, 0.0, 1.0)
    parallax_gain := 1.0 + (60.0 * coop_weight * err_quality) / gdop
    prior_collapsed := safe_prior / parallax_gain

    denom := math.sqrt(prior_collapsed * prior_collapsed + sigma_astrom * sigma_astrom)
    combined := denom > 0.0 ? (prior_collapsed * sigma_astrom) / denom : prior_collapsed
    combined_sigma := clamp(combined, min(SIGMA_FLOOR_KM, safe_prior), safe_prior)
    improvement := safe_prior / max(combined_sigma, 1e-9)

    split_bonus: i64 = 0
    if contributors >= 2 && max_baseline_km > 1.0 {
        log_base := clamp(math.log10(max_baseline_km), 0.0, 10.0)
        split_bonus = i64(25_000.0 + log_base * 10_000.0)
    }

    return Triangulation_Result{
        ok                 = true,
        baseline_km        = max_baseline_km,
        parallax_angle_deg = parallax_deg,
        gdop               = gdop,
        combined_sigma_km  = combined_sigma,
        improvement_ratio  = improvement,
        split_bonus_usd    = split_bonus,
        contributors       = contributors,
    }
}

@(private="file")
update_triangulated_catalog_entry :: proc(u: ^Universe, agency_id: string, obj_id: u64, res: Triangulation_Result, now_s: i64) {
    if len(agency_id) == 0 { return }
    cur := universe_get_knowledge(u, agency_id, obj_id)
    new_sigma := cur.sigma_km > 0.0 ? min(cur.sigma_km, res.combined_sigma_km) : res.combined_sigma_km

    cur.object_id = obj_id
    cur.sigma_km = new_sigma
    cur.along_track_sigma_km = max(1e-4, new_sigma * 0.85)
    cur.cross_track_sigma_km = max(1e-4, new_sigma * 0.52)
    cur.last_observed_s = now_s
    cur.observation_count += 1
    if res.baseline_km > 1.0 {
        cur.triangulation_baselines += 1
    }

    switch cur.level {
    case .Undetected:
        if new_sigma <= 1.5 {
            cur.level = .Identified
            cur.catalogued = true
        } else if new_sigma <= 25.0 {
            cur.level = .Orbit_Determined
            cur.catalogued = true
        } else {
            cur.level = .Unidentified_Track
        }
    case .Unidentified_Track:
        if new_sigma <= 1.5 {
            cur.level = .Identified
            cur.catalogued = true
        } else if new_sigma <= 25.0 {
            cur.level = .Orbit_Determined
            cur.catalogued = true
        }
    case .Orbit_Determined:
        if new_sigma <= 1.5 {
            cur.level = .Identified
            cur.catalogued = true
        }
    case .Identified, .Spectral_Assayed:
        cur.catalogued = true
    }

    cur.notes = "triangulated_lock"
    universe_set_knowledge(u, agency_id, cur)
}

// Applies a cooperative two-baseline triangulation lock to both agencies' catalog entries
// and records a .Triangulation_Lock event in the Universe log.
apply_cooperative_triangulation :: proc(
    u: ^Universe,
    agency_a, agency_b: string,
    obs_a_pos, obs_b_pos: Vec3,
    obj_id: u64,
    now_s: i64,
) -> Triangulation_Result {
    if u == nil { return Triangulation_Result{ok = false} }
    obj, found := universe_find_object(u, obj_id)
    if !found || !obj.alive {
        return Triangulation_Result{ok = false}
    }

    tgt_pos, _ := kepler_heliocentric_state(obj.orbit, now_s)
    entry_a := universe_get_knowledge(u, agency_a, obj_id)
    entry_b := universe_get_knowledge(u, agency_b, obj_id)

    prior_sigma := min(entry_a.sigma_km, entry_b.sigma_km)
    if !is_finite_f64(prior_sigma) || prior_sigma <= 0.0 {
        prior_sigma = 85.0
    }

    fixes := [2]Observer_Fix{
        {
            agency_id             = agency_a,
            observer_pos_helio_km = obs_a_pos,
            observed_s            = now_s,
            angular_err_rad       = 1e-6,
        },
        {
            agency_id             = agency_b,
            observer_pos_helio_km = obs_b_pos,
            observed_s            = now_s,
            angular_err_rad       = 1e-6,
        },
    }

    res := compute_triangulated_fix(fixes[:], tgt_pos, prior_sigma)
    if !res.ok {
        return res
    }

    update_triangulated_catalog_entry(u, agency_a, obj_id, res, now_s)
    if agency_b != agency_a {
        update_triangulated_catalog_entry(u, agency_b, obj_id, res, now_s)
    }

    if res.baseline_km > 1.0 {
        target_label := len(obj.unid_code) > 0 ? obj.unid_code : obj.designation
        universe_push_event(
            u,
            now_s,
            .Triangulation_Lock,
            agency_a,
            obj_id,
            fmt.tprintf("Cooperative triangulation lock on %s (sigma %.2f km)", target_label, res.combined_sigma_km),
            fmt.tprintf("%s + %s baseline %.0f km (parallax %.3f deg, GDOP %.2f, %.1fx collapse, +$%d split bonus).",
                agency_a, agency_b, res.baseline_km, res.parallax_angle_deg, res.gdop, res.improvement_ratio, res.split_bonus_usd),
        )
    }

    return res
}
