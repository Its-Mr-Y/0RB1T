package sim

import "core:fmt"
import "core:math"

MANEUVER_MIN_DV_MS     :: 1.0
MANEUVER_MAX_DV_MS     :: 40.0
SAFE_MIN_RADIUS_KM     :: 1760.0
SAFE_MAX_RADIUS_KM     :: 2050.0
MANEUVER_WH_PER_MS     :: 0.8

Maneuver_Status :: enum {
    Viable,
    Out_Of_Bounds,
    Reserve_Violation,
    Altitude_Unsafe,
}

Maneuver_Forecast :: struct {
    status:                  Maneuver_Status,
    dv_ms:                   f64,
    before_radius_km:        f64,
    after_radius_km:         f64,
    before_period_s:         f64,
    after_period_s:          f64,
    phase_shift_per_orbit_s: f64,
    before_blackout_s:       f64,
    after_blackout_s:        f64,
    energy_cost_wh:          int,
    before_charge_wh:        int,
    projected_charge_wh:     int,
    reserve_deficit_wh:      int,
    recovery_dv_ms:          f64,
    recovery_note:           string,
}

// Forecasts one bounded orbital trim burn with before/after orbital geometry,
// 20 Wh reserve protection, altitude safety corridor, and an explicit recovery path.
forecast_maneuver :: proc(
    current_radius_km: f64,
    current_charge_wh: int,
    dv_ms: f64,
    station_angle_deg := 0.0,
    sun_angle_deg := 115.0,
) -> Maneuver_Forecast {
    before_geom := compute_orbit_geometry(current_radius_km, station_angle_deg, sun_angle_deg)
    abs_dv := math.abs(dv_ms)

    // Circular velocity v = sqrt(mu / r) km/s; first-order circular radius trim dr = 2 * r * (dv / v).
    v_km_s := math.sqrt(VESPER_MU / current_radius_km)
    dv_km_s := dv_ms / 1000.0
    after_r := current_radius_km + 2.0 * current_radius_km * (dv_km_s / v_km_s)
    cost_wh := int(math.ceil(abs_dv * MANEUVER_WH_PER_MS))
    would_leave := current_charge_wh - cost_wh

    mf := Maneuver_Forecast{
        dv_ms             = dv_ms,
        before_radius_km  = current_radius_km,
        after_radius_km   = current_radius_km,
        before_period_s   = before_geom.period_s,
        after_period_s    = before_geom.period_s,
        before_blackout_s = before_geom.blackout_duration_s,
        after_blackout_s  = before_geom.blackout_duration_s,
        energy_cost_wh    = cost_wh,
        before_charge_wh  = current_charge_wh,
        projected_charge_wh = current_charge_wh,
        reserve_deficit_wh  = max(0, RESERVE_CHARGE - would_leave),
    }

    if abs_dv < MANEUVER_MIN_DV_MS || abs_dv > MANEUVER_MAX_DV_MS {
        mf.status = .Out_Of_Bounds
        mf.recovery_dv_ms = clamp(dv_ms, -MANEUVER_MAX_DV_MS, MANEUVER_MAX_DV_MS)
        if math.abs(mf.recovery_dv_ms) < MANEUVER_MIN_DV_MS { mf.recovery_dv_ms = 10.0 }
        mf.recovery_note = "Burn outside bounded envelope (1..40 m/s). Trim delta-v within [-40, +40] m/s."
        return mf
    }

    if would_leave < RESERVE_CHARGE {
        mf.status = .Reserve_Violation
        avail := max(0, current_charge_wh - RESERVE_CHARGE)
        mf.recovery_dv_ms = math.floor(f64(avail) / MANEUVER_WH_PER_MS) * (dv_ms < 0 ? -1.0 : 1.0)
        mf.recovery_note = "Burn breaches 20 Wh reserve. Coast through sunlight to recharge or reduce delta-v."
        return mf
    }

    if after_r < SAFE_MIN_RADIUS_KM || after_r > SAFE_MAX_RADIUS_KM {
        mf.status = .Altitude_Unsafe
        // Suggest a safe return burn back toward BASE_ORBIT_R (1840 km).
        target_dr := BASE_ORBIT_R - current_radius_km
        mf.recovery_dv_ms = clamp((target_dr / (2.0 * current_radius_km)) * v_km_s * 1000.0, -MANEUVER_MAX_DV_MS, MANEUVER_MAX_DV_MS)
        mf.recovery_note = "Target radius leaves safe corridor (1760..2050 km). Reverse burn toward 1840 km baseline."
        return mf
    }

    after_geom := compute_orbit_geometry(after_r, station_angle_deg, sun_angle_deg)
    mf.status = .Viable
    mf.after_radius_km = after_r
    mf.after_period_s = after_geom.period_s
    mf.phase_shift_per_orbit_s = after_geom.period_s - before_geom.period_s
    mf.after_blackout_s = after_geom.blackout_duration_s
    mf.projected_charge_wh = would_leave
    mf.recovery_dv_ms = -dv_ms
    mf.recovery_note = fmt.tprintf("Viable trim. Recovery path: apply %+.1f m/s on a subsequent sunlight orbit to return to %.1f km.", -dv_ms, current_radius_km)
    return mf
}
