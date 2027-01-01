package sim

import "core:math"

@(private="file")
Ground_Station_Geometry :: struct { pos, zenith: Vec3 }

// =========================================================================
// TRUE 3D RF LINK GEOMETRY, EARTH SIDEREAL ROTATION, FRIIS LINK BUDGETS,
// SOLAR CONJUNCTION BLACKOUTS & 1-HOP RELAY ROUTING
// =========================================================================

@(private="file")
GROUND_MIN_ELEVATION_DEG :: 5.0

@(private="file")
SOLAR_CORONAL_BLACKOUT_R :: 3.5

@(private="file")
RF_WAVELENGTH_M :: C_KM_S * 1000.0 / 8.4e9 // X-band 8.4 GHz (~0.03569 m)

@(private="file")
RF_DISH_EFFICIENCY :: 0.60

@(private="file")
RF_SYSTEM_NOISE_TEMP_K :: 35.0

@(private="file")
RF_SYSTEM_LOSS_LINEAR :: 2.0 // ~3 dB implementation, pointing & coding loss

@(private="file")
RF_EB_N0_REQ_LINEAR :: 2.0 // ~3 dB LDPC/Turbo threshold

@(private="file")
RF_REF_BANDWIDTH_HZ :: 100.0

@(private="file")
BOLTZMANN_J_K :: 1.380649e-23

@(private="file")
DEFAULT_TARGET_TX_POWER_W :: 25.0

@(private="file")
DEFAULT_TARGET_TX_DISH_M :: 1.5

RF_Route_Result :: struct {
    connected:            bool,
    via_relay:            bool,
    relay_id:             u64,
    ground_station_idx:   int,
    total_light_time_s:   f64,
    direct_light_time_s:  f64,
    data_rate_kbps:       f64,
    snr_db:               f64,
    occulted_by:          Body_ID,
    solar_conjunction:    bool,
    toll_usd_per_mb:      f64,
    dsn_ops_discount_pct: f64,
}

// Earth's Greenwich Mean Sidereal Time rotation angle [0, 2*pi) using EARTH_SIDEREAL_DAY_S.
earth_gmst_rad :: proc(now_s: i64) -> f64 {
    dt := f64(now_s - SOLAR_EPOCH)
    phase := dt / EARTH_SIDEREAL_DAY_S
    return wrap_two_pi(phase * 2.0 * math.PI)
}

// Computes real elevation angle (degrees) of target_helio_km above the ground station's local horizon.
// A station requires >= 5 deg elevation mask to close a line-of-sight RF link.
ground_station_elevation_deg :: proc(gs: Ground_Station, target_helio_km: Vec3, now_s: i64) -> f64 {
    earth_pos, _ := body_heliocentric_state(.Earth, now_s)
    gs_helio, zenith := ground_station_helio_state(gs, earth_pos, now_s)
    to_target := v3_sub(target_helio_km, gs_helio)
    dist := v3_len(to_target)
    if dist < 1e-9 {
        return 90.0
    }
    sin_el := clamp(v3_dot(to_target, zenith) / dist, -1.0, 1.0)
    return math.asin(sin_el) * RAD2DEG
}

// Exact 3D line-segment vs. sphere occlusion check.
// For .Sun, uses coronal plasma blackout radius (~3.5 * R_sun * solar_coronal_mult).
is_line_occulted_by_body :: proc(p1_helio_km, p2_helio_km: Vec3, body: Body_ID, now_s: i64, solar_coronal_mult := 1.0) -> bool {
    center, _ := body_heliocentric_state(body, now_s)
    r_km := SOLAR_BODIES[body].radius_km
    if body == .Sun {
        r_km = max(r_km, r_km * SOLAR_CORONAL_BLACKOUT_R * solar_coronal_mult)
    }
    return is_segment_occulted_by_sphere(p1_helio_km, p2_helio_km, center, r_km - 1e-4)
}

// Friis inverse-square (1/r^2) X-band RF link budget scaling cleanly with
// tx_power_w, (tx_dish_m * rx_dish_m)^2, and space weather storm_atten_db.
compute_rf_data_rate_kbps :: proc(dist_km, tx_power_w, tx_dish_m, rx_dish_m, storm_atten_db: f64) -> (kbps: f64, snr_db: f64) {
    if tx_power_w <= 0.0 || tx_dish_m <= 0.0 || rx_dish_m <= 0.0 {
        return 0.0, -100.0
    }
    r_m := max(dist_km, 0.001) * 1000.0
    atten_db := max(0.0, storm_atten_db)
    atten_linear := math.pow(10.0, atten_db / 10.0)

    // Friis: P_rx = P_tx * eta^2 * (pi * d_tx / lambda)^2 * (pi * d_rx / lambda)^2 / (4 * pi * R / lambda)^2
    //             = P_tx * eta^2 * pi^2 * (d_tx * d_rx)^2 / (16 * lambda^2 * R^2)
    dish_prod := tx_dish_m * rx_dish_m
    num := tx_power_w * RF_DISH_EFFICIENCY * RF_DISH_EFFICIENCY * math.PI * math.PI * dish_prod * dish_prod
    den := 16.0 * RF_WAVELENGTH_M * RF_WAVELENGTH_M * r_m * r_m * atten_linear
    p_rx := num / den

    n0_eff := BOLTZMANN_J_K * RF_SYSTEM_NOISE_TEMP_K * RF_SYSTEM_LOSS_LINEAR
    c_over_n0 := p_rx / n0_eff
    snr_linear := c_over_n0 / RF_REF_BANDWIDTH_HZ
    if snr_linear <= 1e-30 {
        return 0.0, -300.0
    }
    snr_db = 10.0 * math.log10(snr_linear)
    kbps = c_over_n0 / (RF_EB_N0_REQ_LINEAR * 1000.0)
    return kbps, snr_db
}

// Evaluates all ground stations (with Earth sidereal rotation) for direct links and
// 1-hop relay routes through every alive is_relay object, enforcing triangle-inequality
// light-time, planetary occultation, solar conjunction blackout, bottleneck bandwidth,
// and geometrically reachable DSN ops discounts.
find_best_comm_route :: proc(
    u: ^Universe,
    ag: ^Agency,
    target_pos_helio: Vec3,
    target_parent: Body_ID,
    now_s: i64,
    storm_atten_db := 0.0,
) -> RF_Route_Result {
    bodies: [Body_ID]Vec3
    for b in Body_ID {
        pos, _ := body_heliocentric_state(b, now_s)
        bodies[b] = pos
    }
    earth_pos := bodies[.Earth]

    earth_occ, earth_occ_by, earth_solar_conj := check_segment_occlusion(earth_pos, target_pos_helio, &bodies)
    baseline_direct_lt := light_time_seconds(earth_pos, target_pos_helio)

    if ag == nil || len(ag.ground_stations) == 0 {
        return RF_Route_Result{
            connected           = false,
            ground_station_idx  = -1,
            total_light_time_s  = baseline_direct_lt,
            direct_light_time_s = baseline_direct_lt,
            snr_db              = -100.0,
            occulted_by         = earth_occ ? earth_occ_by : .Earth,
            solar_conjunction   = earth_solar_conj,
        }
    }

    gs_geometry := make([]Ground_Station_Geometry, len(ag.ground_stations))
    defer delete(gs_geometry)
    for gs, gs_idx in ag.ground_stations {
        gs_pos, gs_zenith := ground_station_helio_state(gs, earth_pos, now_s)
        gs_geometry[gs_idx] = Ground_Station_Geometry{gs_pos, gs_zenith}
    }
    gs0_pos := gs_geometry[0].pos
    fallback_direct_lt := light_time_seconds(gs0_pos, target_pos_helio)

    // 1. Evaluate direct links across every ground station.
    best_direct_ok := false
    best_direct_gs_idx := -1
    best_direct_rate := -1.0
    best_direct_snr := -100.0
    best_direct_lt := fallback_direct_lt

    any_gs_above_horizon := false
    direct_blocked_solar := earth_solar_conj
    direct_blocked_body := earth_occ ? earth_occ_by : Body_ID.Earth

    for gs, gs_idx in ag.ground_stations {
        gs_pos := gs_geometry[gs_idx].pos
        gs_zenith := gs_geometry[gs_idx].zenith
        el_deg := elevation_from_state(gs_pos, gs_zenith, target_pos_helio)
        if el_deg < GROUND_MIN_ELEVATION_DEG {
            continue
        }
        any_gs_above_horizon = true

        occ, occ_by, is_solar := check_segment_occlusion(gs_pos, target_pos_helio, &bodies)
        if occ {
            if is_solar {
                direct_blocked_solar = true
                direct_blocked_body = .Sun
            } else if !direct_blocked_solar {
                direct_blocked_body = occ_by
            }
            continue
        }

        dist_km := v3_dist(gs_pos, target_pos_helio)
        gs_dish := gs.dish_m > 0.0 ? gs.dish_m : 34.0
        rate, snr := compute_rf_data_rate_kbps(dist_km, DEFAULT_TARGET_TX_POWER_W, DEFAULT_TARGET_TX_DISH_M, gs_dish, storm_atten_db)
        if rate <= 0.0 {
            continue
        }
        lt := light_time_seconds(gs_pos, target_pos_helio)
        if !best_direct_ok || rate > best_direct_rate {
            best_direct_ok = true
            best_direct_gs_idx = gs_idx
            best_direct_rate = rate
            best_direct_snr = snr
            best_direct_lt = lt
        }
    }

    if !any_gs_above_horizon && !earth_occ {
        direct_blocked_body = .Earth
    }
    if best_direct_ok {
        direct_blocked_solar = false
    }

    // 2. Evaluate 1-hop routes through every alive is_relay object.
    best_relay_ok := false
    best_relay_id: u64 = 0
    best_relay_gs_idx := -1
    best_relay_rate := -1.0
    best_relay_snr := -100.0
    best_relay_lt := 0.0
    best_relay_direct_lt := fallback_direct_lt
    best_relay_toll := 0.0
    best_relay_discount := 0.0

    best_zone_discount := 0.0

    if u != nil {
        zone_radius_km := 2_000_000.0
        if target_parent != .Sun {
            zone_radius_km = max(SOLAR_BODIES[target_parent].soi_km, 2_000_000.0)
        }

        for obj in u.objects {
            if !obj.alive || !obj.is_relay || obj.in_safe_mode {
                continue
            }

            relay_pos, _ := kepler_heliocentric_state(obj.orbit, now_s)
            dist_relay_target := v3_dist(relay_pos, target_pos_helio)
            if obj.relay_range_km > 0.0 && dist_relay_target > obj.relay_range_km {
                continue
            }

            // Leg 2: Relay <-> Target (geometry & occultation independent of ground station)
            occ2, _, _ := check_segment_occlusion(relay_pos, target_pos_helio, &bodies)
            if occ2 {
                continue
            }

            relay_dish := relay_effective_dish_m(obj)
            relay_power := relay_effective_power_w(obj)
            rate2, snr2 := compute_rf_data_rate_kbps(dist_relay_target, DEFAULT_TARGET_TX_POWER_W, DEFAULT_TARGET_TX_DISH_M, relay_dish, 0.0)
            if rate2 <= 0.0 {
                continue
            }
            lt2 := light_time_seconds(relay_pos, target_pos_helio)

            in_target_zone := (target_parent != .Sun && obj.orbit.parent == target_parent) ||
                              (dist_relay_target <= zone_radius_km)

            for gs, gs_idx in ag.ground_stations {
                gs_pos := gs_geometry[gs_idx].pos
                gs_zenith := gs_geometry[gs_idx].zenith
                if elevation_from_state(gs_pos, gs_zenith, relay_pos) < GROUND_MIN_ELEVATION_DEG {
                    continue
                }

                dist_gs_relay := v3_dist(gs_pos, relay_pos)
                if obj.relay_range_km > 0.0 && dist_gs_relay > obj.relay_range_km {
                    continue
                }

                // Leg 1: Ground <-> Relay
                occ1, _, _ := check_segment_occlusion(gs_pos, relay_pos, &bodies)
                if occ1 {
                    continue
                }

                gs_dish := gs.dish_m > 0.0 ? gs.dish_m : 34.0
                rate1, snr1 := compute_rf_data_rate_kbps(dist_gs_relay, relay_power, relay_dish, gs_dish, storm_atten_db)
                if rate1 <= 0.0 {
                    continue
                }

                lt1 := light_time_seconds(gs_pos, relay_pos)
                direct_gs_lt := light_time_seconds(gs_pos, target_pos_helio)
                total_lt := max(direct_gs_lt, lt1 + lt2)

                bottleneck_rate := min(rate1, rate2)
                if obj.relay_bandwidth_kbps > 0.0 {
                    bottleneck_rate = min(bottleneck_rate, obj.relay_bandwidth_kbps)
                }
                bottleneck_snr := min(snr1, snr2)

                toll := relay_effective_toll(obj, ag.id)
                disc := relay_effective_discount_pct(obj, ag.id)

                if in_target_zone && disc > best_zone_discount {
                    best_zone_discount = disc
                }

                better := false
                if !best_relay_ok {
                    better = true
                } else if bottleneck_rate > best_relay_rate * (1.0 + 1e-9) {
                    better = true
                } else if math.abs(bottleneck_rate - best_relay_rate) <= best_relay_rate * 1e-9 {
                    if total_lt < best_relay_lt || (total_lt == best_relay_lt && toll < best_relay_toll) {
                        better = true
                    }
                }

                if better {
                    best_relay_ok = true
                    best_relay_id = obj.id
                    best_relay_gs_idx = gs_idx
                    best_relay_rate = bottleneck_rate
                    best_relay_snr = bottleneck_snr
                    best_relay_lt = total_lt
                    best_relay_direct_lt = direct_gs_lt
                    best_relay_toll = toll
                    best_relay_discount = disc
                }
            }
        }
    }

    if !best_direct_ok && !best_relay_ok {
        return RF_Route_Result{
            connected            = false,
            ground_station_idx   = -1,
            total_light_time_s   = fallback_direct_lt,
            direct_light_time_s  = fallback_direct_lt,
            snr_db               = -100.0,
            occulted_by          = direct_blocked_body,
            solar_conjunction    = direct_blocked_solar,
        }
    }

    // Prefer direct if connected and faster (or within 10% of relay);
    // use relay to bypass blackouts/occultations or substantially boost bandwidth.
    use_relay := false
    if !best_direct_ok {
        use_relay = true
    } else if best_relay_ok && best_relay_rate > best_direct_rate * 1.10 {
        use_relay = true
    }

    if use_relay {
        eff_discount := max(best_zone_discount, best_relay_discount)
        return RF_Route_Result{
            connected            = true,
            via_relay            = true,
            relay_id             = best_relay_id,
            ground_station_idx   = best_relay_gs_idx,
            total_light_time_s   = best_relay_lt,
            direct_light_time_s  = best_relay_direct_lt,
            data_rate_kbps       = best_relay_rate,
            snr_db               = best_relay_snr,
            occulted_by          = best_direct_ok ? Body_ID.Sun : direct_blocked_body,
            solar_conjunction    = direct_blocked_solar,
            toll_usd_per_mb      = best_relay_toll,
            dsn_ops_discount_pct = eff_discount,
        }
    }

    return RF_Route_Result{
        connected            = true,
        via_relay            = false,
        relay_id             = 0,
        ground_station_idx   = best_direct_gs_idx,
        total_light_time_s   = best_direct_lt,
        direct_light_time_s  = best_direct_lt,
        data_rate_kbps       = best_direct_rate,
        snr_db               = best_direct_snr,
        occulted_by          = .Sun,
        solar_conjunction    = false,
        toll_usd_per_mb      = 0.0,
        dsn_ops_discount_pct = best_zone_discount,
    }
}

@(private="file")
ground_station_helio_state :: proc(gs: Ground_Station, earth_pos: Vec3, now_s: i64) -> (pos_helio, zenith: Vec3) {
    gmst := earth_gmst_rad(now_s)
    lst := gmst + gs.longitude_deg * DEG2RAD
    lat := gs.latitude_deg * DEG2RAD
    cos_lat := math.cos(lat)
    zenith = Vec3{
        cos_lat * math.cos(lst),
        cos_lat * math.sin(lst),
        math.sin(lat),
    }
    pos_helio = v3_add(earth_pos, v3_scale(zenith, SOLAR_BODIES[.Earth].radius_km))
    return pos_helio, zenith
}

@(private="file")
elevation_from_state :: proc(gs_helio, zenith, target_helio_km: Vec3) -> f64 {
    to_target := v3_sub(target_helio_km, gs_helio)
    dist := v3_len(to_target)
    if dist < 1e-9 {
        return 90.0
    }
    sin_el := clamp(v3_dot(to_target, zenith) / dist, -1.0, 1.0)
    return math.asin(sin_el) * RAD2DEG
}

@(private="file")
is_segment_occulted_by_sphere :: proc(p1, p2, center: Vec3, radius_km: f64) -> bool {
    if radius_km <= 0.0 {
        return false
    }
    d := v3_sub(p2, p1)
    seg_len_sq := v3_dot(d, d)
    if seg_len_sq < 1e-12 {
        return v3_dist(p1, center) < radius_km
    }
    f := v3_sub(p1, center)
    t := clamp(-v3_dot(f, d) / seg_len_sq, 0.0, 1.0)
    closest := v3_add(p1, v3_scale(d, t))
    diff := v3_sub(closest, center)
    return v3_dot(diff, diff) < radius_km * radius_km
}

@(private="file")
check_segment_occlusion :: proc(
    p1, p2: Vec3,
    bodies: ^[Body_ID]Vec3,
    solar_coronal_mult := 1.0,
) -> (occulted: bool, by_body: Body_ID, solar_conj: bool) {
    sun_r := SOLAR_BODIES[.Sun].radius_km
    sun_eff_r := max(sun_r, sun_r * SOLAR_CORONAL_BLACKOUT_R * solar_coronal_mult)
    if is_segment_occulted_by_sphere(p1, p2, bodies[.Sun], sun_eff_r - 1e-4) {
        return true, .Sun, true
    }
    for b in Body_ID {
        if b == .Sun { continue }
        r_km := SOLAR_BODIES[b].radius_km - 1e-4
        if is_segment_occulted_by_sphere(p1, p2, bodies[b], r_km) {
            return true, b, false
        }
    }
    return false, .Sun, false
}

@(private="file")
relay_effective_dish_m :: proc(obj: Space_Object) -> f64 {
    if obj.relay_dish_m > 0.0 {
        return obj.relay_dish_m
    }
    if obj.kind == .Space_Station {
        return 6.0
    }
    if obj.kind == .Natural_Moon {
        return 3.0
    }
    return 4.0
}

@(private="file")
relay_effective_power_w :: proc(obj: Space_Object) -> f64 {
    if obj.power_w > 0.0 {
        return clamp(obj.power_w * 0.25, 20.0, 500.0)
    }
    if obj.kind == .Space_Station {
        return 200.0
    }
    return 80.0
}

@(private="file")
relay_effective_toll :: proc(obj: Space_Object, agency_id: string) -> f64 {
    if obj.owner_agency == agency_id {
        return 0.0
    }
    if obj.relay_toll_usd_per_mb > 0.0 {
        return obj.relay_toll_usd_per_mb
    }
    return 0.15
}

@(private="file")
relay_effective_discount_pct :: proc(obj: Space_Object, agency_id: string) -> f64 {
    eff := obj.relay_fee_discount_pct
    if eff > 0.0 && obj.owner_agency == agency_id {
        eff = min(45.0, eff + 8.0)
    }
    return clamp(eff, 0.0, 45.0)
}
