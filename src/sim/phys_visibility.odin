package sim

import "core:math"

// =========================================================================
// TRUE OPTICAL MAGNITUDE, SOLAR PHASE ANGLE, GLARE EXCLUSION & 1/R^4 RADAR
// =========================================================================

SOLAR_GLARE_ELONG_MIN_DEG   :: 18.0
RADAR_DETECTION_THRESH_DB   :: 10.0
RADAR_CALIBRATION_CONST     :: 1.0e15 // Calibrated to 34m/70m DSN X-band planetary radar physics

@(private="file")
LN10 :: 2.30258509299404568402

@(private="file")
log10_safe :: proc(x: f64) -> f64 {
    return math.ln(max(x, 1e-300)) / LN10
}

Visibility_Channel :: enum {
    Blocked,
    Optical_Ground,
    Radar_Ground,
    Local_Probe_Sensor,
    Active_Transponder,
}

Observation_Visibility :: struct {
    observable:             bool,
    channel:                Visibility_Channel,
    apparent_mag:           f64,
    phase_angle_deg:        f64,
    solar_elongation_deg:   f64,
    radar_snr_db:           f64,
    sigma_reduction_factor: f64,
    reason:                 string,
}

// Exact 3D vector angles between Sun ({0,0,0}), observer, and target.
// - elong_deg: Sun-Observer-Target angle (< 18 deg => optical blinded by solar glare).
// - phase_deg: Sun-Target-Observer angle (0 deg = full opposition, 180 deg = backlit crescent).
compute_solar_phase_and_elongation :: proc(obs_helio_km, tgt_helio_km: Vec3) -> (phase_deg, elong_deg: f64) {
    obs_to_sun := Vec3{-obs_helio_km.x, -obs_helio_km.y, -obs_helio_km.z}
    obs_to_tgt := v3_sub(tgt_helio_km, obs_helio_km)
    tgt_to_sun := Vec3{-tgt_helio_km.x, -tgt_helio_km.y, -tgt_helio_km.z}
    tgt_to_obs := v3_sub(obs_helio_km, tgt_helio_km)

    len_os := v3_len(obs_to_sun)
    len_ot := v3_len(obs_to_tgt)
    len_ts := v3_len(tgt_to_sun)
    len_to := v3_len(tgt_to_obs)

    if len_os < 1e-9 || len_ot < 1e-9 {
        elong_deg = 180.0
    } else {
        cos_e := clamp(v3_dot(obs_to_sun, obs_to_tgt) / (len_os * len_ot), -1.0, 1.0)
        elong_deg = math.acos(cos_e) * RAD2DEG
    }

    if len_ts < 1e-9 || len_to < 1e-9 {
        phase_deg = 0.0
    } else {
        cos_p := clamp(v3_dot(tgt_to_sun, tgt_to_obs) / (len_ts * len_to), -1.0, 1.0)
        phase_deg = math.acos(cos_p) * RAD2DEG
    }

    return phase_deg, elong_deg
}

// Bowell (1989) H-G asteroid photometry formula:
//   H = 5 * log10(1329 / (D_km * sqrt(albedo)))
//   V = H + 5 * log10(r_sun_au * delta_obs_au) - 2.5 * log10(phi(phase))
compute_apparent_magnitude :: proc(radius_m, albedo: f64, r_sun_au, delta_obs_au, phase_deg: f64) -> f64 {
    r_m := max(radius_m, 1e-3)
    d_km := (2.0 * r_m) / 1000.0
    pv := clamp(albedo, 1e-4, 1.0)
    r_au := max(r_sun_au, 1e-6)
    delta_au := max(delta_obs_au, 1e-9)

    H := 5.0 * log10_safe(1329.0 / (d_km * math.sqrt(pv)))

    alpha_deg := clamp(phase_deg, 0.0, 179.9)
    alpha_rad := alpha_deg * DEG2RAD
    tan_half := math.tan(0.5 * alpha_rad)

    phi1 := tan_half <= 0.0 ? 1.0 : math.exp(-3.33 * math.pow(tan_half, 0.63))
    phi2 := tan_half <= 0.0 ? 1.0 : math.exp(-1.87 * math.pow(tan_half, 1.22))
    G :: 0.15
    phi := max((1.0 - G) * phi1 + G * phi2, 1e-12)

    return H + 5.0 * log10_safe(r_au * delta_au) - 2.5 * log10_safe(phi)
}

// Real radar range equation: SNR proportional to (dish_m^4 * sigma_rcs) / range_km^4.
compute_radar_snr_db :: proc(radius_m, range_km, dish_m: f64) -> f64 {
    if radius_m <= 0.0 || dish_m <= 0.0 {
        return -200.0
    }
    r_km := max(range_km, 0.001)
    sigma_rcs := math.PI * radius_m * radius_m
    dish_4 := dish_m * dish_m * dish_m * dish_m
    range_4 := r_km * r_km * r_km * r_km
    snr_linear := RADAR_CALIBRATION_CONST * (dish_4 * sigma_rcs) / range_4
    return max(10.0 * log10_safe(snr_linear), -200.0)
}

@(private="file")
best_agency_dish_m :: proc(ag: ^Agency) -> f64 {
    if ag == nil { return 0.0 }
    best := 0.0
    for gs in ag.ground_stations {
        if gs.dish_m > best {
            best = gs.dish_m
        }
    }
    if ag.deep_dishes_built > 0 && best < 70.0 {
        best = 70.0
    }
    return best
}

@(private="file")
has_active_transponder :: proc(ag: ^Agency, obj: Space_Object) -> bool {
    if obj.kind != .Space_Station && obj.kind != .Player_Probe && obj.kind != .Artificial_Satellite {
        return false
    }
    if obj.in_safe_mode || obj.health_pct <= 10.0 {
        return false
    }
    if ag != nil && len(ag.id) > 0 && obj.owner_agency == ag.id {
        return true
    }
    if obj.is_relay || len(obj.transponder_sig) > 0 {
        return true
    }
    return false
}

@(private="file")
find_observing_local_probe :: proc(
    u: ^Universe,
    ag: ^Agency,
    tgt_id: u64,
    tgt_pos_km: Vec3,
    radius_m, albedo, r_sun_au: f64,
    now_s: i64,
) -> (found: bool, min_dist_km: f64) {
    if u == nil || ag == nil || len(ag.id) == 0 {
        return false, 0.0
    }

    min_dist_km = 1e18
    for p in u.objects {
        if !p.alive || p.id == tgt_id || p.owner_agency != ag.id { continue }
        if p.kind != .Player_Probe && p.kind != .Space_Station { continue }
        if p.in_safe_mode || p.rad_fault { continue }

        has_opt  := .Optical_Imager in p.instruments
        has_rad  := .Synthetic_Radar in p.instruments
        has_spec := .Mass_Spectrometer in p.instruments
        if !has_opt && !has_rad && !has_spec { continue }

        p_pos_km, _ := kepler_heliocentric_state(p.orbit, now_s)
        dist_km := v3_dist(p_pos_km, tgt_pos_km)

        sensor_ok := false
        if has_spec && dist_km <= 250_000.0 {
            sensor_ok = true
        }
        if !sensor_ok && has_rad && dist_km <= 1_000_000.0 {
            // Onboard Synthetic Aperture Radar uses a ~3m spacecraft antenna obeying the physical 1/R^4 radar equation.
            if compute_radar_snr_db(radius_m, dist_km, 3.0) >= RADAR_DETECTION_THRESH_DB {
                sensor_ok = true
            }
        }
        if !sensor_ok && has_opt && dist_km <= 5_000_000.0 {
            p_phase, p_elong := compute_solar_phase_and_elongation(p_pos_km, tgt_pos_km)
            p_delta_au := max(dist_km / AU_KM, 1e-9)
            p_mag := compute_apparent_magnitude(radius_m, albedo, r_sun_au, p_delta_au, p_phase)
            if p_elong >= SOLAR_GLARE_ELONG_MIN_DEG && p_mag <= 18.0 {
                sensor_ok = true
            }
        }

        if sensor_ok {
            found = true
            if dist_km < min_dist_km {
                min_dist_km = dist_km
            }
        }
    }
    return found, min_dist_km
}

@(private="file")
ground_optical_mag_limit :: proc(ag: ^Agency) -> f64 {
    if ag == nil { return 19.0 }
    spec_staff := max(0, ag.staff[.Spectroscopy])
    deep_dishes := max(0, ag.deep_dishes_built)
    return min(25.5, 19.0 + f64(spec_staff) * 0.8 + f64(deep_dishes) * 1.2)
}

evaluate_observation_visibility :: proc(u: ^Universe, ag: ^Agency, obj: Space_Object, now_s: i64) -> Observation_Visibility {
    earth_pos_km, _ := body_heliocentric_state(.Earth, now_s)
    tgt_pos_km, _   := kepler_heliocentric_state(obj.orbit, now_s)

    r_sun_au := max(v3_len(tgt_pos_km) / AU_KM, 1e-4)
    range_earth_km := v3_dist(earth_pos_km, tgt_pos_km)
    delta_earth_au := max(range_earth_km / AU_KM, 1e-9)

    phase_deg, elong_deg := compute_solar_phase_and_elongation(earth_pos_km, tgt_pos_km)
    radius_eff := obj.radius_m > 0.0 ? obj.radius_m : 1.0
    albedo_eff := obj.albedo > 0.0 ? obj.albedo : 0.15
    app_mag := compute_apparent_magnitude(radius_eff, albedo_eff, r_sun_au, delta_earth_au, phase_deg)

    dish_m := best_agency_dish_m(ag)
    radar_snr := dish_m > 0.0 ? compute_radar_snr_db(radius_eff, range_earth_km, dish_m) : -200.0

    if !obj.alive {
        return Observation_Visibility{
            observable             = false,
            channel                = .Blocked,
            apparent_mag           = app_mag,
            phase_angle_deg        = phase_deg,
            solar_elongation_deg   = elong_deg,
            radar_snr_db           = radar_snr,
            sigma_reduction_factor = 1.0,
            reason                 = "Target object is no longer intact.",
        }
    }

    // 1. Active RF transponder (owned/public stations & satellites with transponder).
    if has_active_transponder(ag, obj) {
        is_owned := ag != nil && len(ag.id) > 0 && obj.owner_agency == ag.id
        return Observation_Visibility{
            observable             = true,
            channel                = .Active_Transponder,
            apparent_mag           = app_mag,
            phase_angle_deg        = phase_deg,
            solar_elongation_deg   = elong_deg,
            radar_snr_db           = radar_snr,
            sigma_reduction_factor = is_owned ? 0.15 : 0.20,
            reason                 = "Active RF transponder lock established.",
        }
    }

    // 2. Nearby agency probe carrying Optical_Imager / Synthetic_Radar / Mass_Spectrometer.
    if probe_ok, probe_dist_km := find_observing_local_probe(u, ag, obj.id, tgt_pos_km, radius_eff, albedo_eff, r_sun_au, now_s); probe_ok {
        dist_norm := clamp(probe_dist_km / 1_000_000.0, 0.0, 1.0)
        sigma_fac := clamp(0.15 + 0.15 * dist_norm, 0.15, 0.65)
        return Observation_Visibility{
            observable             = true,
            channel                = .Local_Probe_Sensor,
            apparent_mag           = app_mag,
            phase_angle_deg        = phase_deg,
            solar_elongation_deg   = elong_deg,
            radar_snr_db           = radar_snr,
            sigma_reduction_factor = sigma_fac,
            reason                 = "In-situ local probe sensor lock acquired.",
        }
    }

    // 3. Ground radar (1/R^4 using best agency Ground_Station.dish_m).
    if dish_m > 0.0 && radar_snr >= RADAR_DETECTION_THRESH_DB {
        snr_margin := radar_snr - RADAR_DETECTION_THRESH_DB
        sigma_fac := clamp(0.60 - 0.01125 * snr_margin, 0.15, 0.65)
        return Observation_Visibility{
            observable             = true,
            channel                = .Radar_Ground,
            apparent_mag           = app_mag,
            phase_angle_deg        = phase_deg,
            solar_elongation_deg   = elong_deg,
            radar_snr_db           = radar_snr,
            sigma_reduction_factor = sigma_fac,
            reason                 = "Ground radar echo above detection threshold.",
        }
    }

    // 4. Ground optical telescope (solar glare >= 18 deg, apparent magnitude <= limit).
    if elong_deg < SOLAR_GLARE_ELONG_MIN_DEG {
        return Observation_Visibility{
            observable             = false,
            channel                = .Blocked,
            apparent_mag           = app_mag,
            phase_angle_deg        = phase_deg,
            solar_elongation_deg   = elong_deg,
            radar_snr_db           = radar_snr,
            sigma_reduction_factor = 1.0,
            reason                 = "Optical blinded by solar glare (< 18 deg) and radar SNR below threshold.",
        }
    }

    opt_limit := ground_optical_mag_limit(ag)
    if app_mag <= opt_limit {
        mag_margin := opt_limit - app_mag
        sigma_fac := clamp(0.65 - 0.06 * mag_margin, 0.20, 0.65)
        return Observation_Visibility{
            observable             = true,
            channel                = .Optical_Ground,
            apparent_mag           = app_mag,
            phase_angle_deg        = phase_deg,
            solar_elongation_deg   = elong_deg,
            radar_snr_db           = radar_snr,
            sigma_reduction_factor = sigma_fac,
            reason                 = "Ground optical telescope detection acquired.",
        }
    }

    return Observation_Visibility{
        observable             = false,
        channel                = .Blocked,
        apparent_mag           = app_mag,
        phase_angle_deg        = phase_deg,
        solar_elongation_deg   = elong_deg,
        radar_snr_db           = radar_snr,
        sigma_reduction_factor = 1.0,
        reason                 = "Target too faint for optical telescopes and radar SNR below threshold.",
    }
}
