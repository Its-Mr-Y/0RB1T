package sim

import "core:math"

VESPER_MU        :: 4900.0
VESPER_SURFACE_R :: 1450.0
BASE_ORBIT_R     :: 1840.0

Window_Model :: enum {
    Scripted,
    Geometric,
}

Orbit_Geometry :: struct {
    radius_km:                 f64,
    period_s:                  f64,
    station_angle_deg:         f64,
    sun_angle_deg:             f64,
    occultation_half_deg:      f64,
    blackout_start_s:          f64,
    blackout_end_s:            f64,
    blackout_duration_s:       f64,
    eclipse_start_s:           f64,
    eclipse_end_s:             f64,
    sunlight_duration_s:       f64,
    sun_elevation_notch_deg:   f64,
}

Energy_Projection :: struct {
    start_wh:         f64,
    solar_gain_wh:    f64,
    avionics_draw_wh: f64,
    instrument_wh:    f64,
    end_wh:           f64,
    min_wh:           f64,
    respects_reserve: bool,
}

period_for_radius :: proc(r_km: f64) -> f64 {
    return 2.0 * math.PI * math.sqrt(r_km * r_km * r_km / VESPER_MU)
}

position_for_radius :: proc(r_km, seconds: f64) -> (x, y: f64) {
    p := period_for_radius(r_km)
    theta := 2.0 * math.PI * seconds / p
    return r_km * math.cos(theta), r_km * math.sin(theta)
}

wrap_deg :: proc(deg: f64) -> f64 {
    d := math.mod(deg, 360.0)
    if d < 0 { d += 360.0 }
    return d
}

// Cylindrical ray-sphere occultation check: true if probe (px, py) lies in Vesper's shadow
// relative to a distant line-of-sight vector at `viewer_angle_deg`.
is_occulted :: proc(px, py, viewer_angle_deg: f64, body_r := VESPER_SURFACE_R) -> bool {
    rad := viewer_angle_deg * (math.PI / 180.0)
    dx := math.cos(rad)
    dy := math.sin(rad)
    proj := px * dx + py * dy
    if proj >= 0.0 {
        return false
    }
    perp := math.abs(px * dy - py * dx)
    return perp < body_r
}

is_in_radio_contact :: proc(r_km, seconds, station_angle_deg: f64) -> bool {
    px, py := position_for_radius(r_km, seconds)
    return !is_occulted(px, py, station_angle_deg, VESPER_SURFACE_R)
}

is_in_sunlight :: proc(r_km, seconds, sun_angle_deg: f64) -> bool {
    px, py := position_for_radius(r_km, seconds)
    return !is_occulted(px, py, sun_angle_deg, VESPER_SURFACE_R)
}

// Analytically derives radio blackout and solar eclipse intervals independently from orbital geometry.
compute_orbit_geometry :: proc(r_km, station_angle_deg, sun_angle_deg: f64) -> Orbit_Geometry {
    p := period_for_radius(r_km)
    ratio := clamp(VESPER_SURFACE_R / r_km, 0.0, 0.9999)
    half_rad := math.asin(ratio)
    half_deg := half_rad * (180.0 / math.PI)
    dur_s := p * (2.0 * half_deg / 360.0)

    // Anti-station center lies 180 deg opposite the station line-of-sight.
    blk_center_deg := wrap_deg(station_angle_deg + 180.0)
    blk_start_deg  := wrap_deg(blk_center_deg - half_deg)
    blk_end_deg    := wrap_deg(blk_center_deg + half_deg)

    // Anti-sun (eclipse) center lies 180 deg opposite the Sun vector.
    ecl_center_deg := wrap_deg(sun_angle_deg + 180.0)
    ecl_start_deg  := wrap_deg(ecl_center_deg - half_deg)
    ecl_end_deg    := wrap_deg(ecl_center_deg + half_deg)

    // North Notch surface normal sits at 180 deg (far side of Vesper relative to Lumen at 0 deg).
    // Solar elevation = 90 - angle between surface normal (180 deg) and sun_angle_deg.
    diff := math.abs(wrap_deg(sun_angle_deg - 180.0))
    if diff > 180.0 { diff = 360.0 - diff }
    sun_elev := 90.0 - diff

    return Orbit_Geometry{
        radius_km               = r_km,
        period_s                = p,
        station_angle_deg       = wrap_deg(station_angle_deg),
        sun_angle_deg           = wrap_deg(sun_angle_deg),
        occultation_half_deg    = half_deg,
        blackout_start_s        = p * (blk_start_deg / 360.0),
        blackout_end_s          = p * (blk_end_deg / 360.0),
        blackout_duration_s     = dur_s,
        eclipse_start_s         = p * (ecl_start_deg / 360.0),
        eclipse_end_s           = p * (ecl_end_deg / 360.0),
        sunlight_duration_s     = p - dur_s,
        sun_elevation_notch_deg = sun_elev,
    }
}

// True when North Notch receives grazing Low Sun lighting (5..20 deg elevation) revealing long shadows.
is_low_sun_lighting :: proc(geom: Orbit_Geometry) -> bool {
    return geom.sun_elevation_notch_deg >= 5.0 && geom.sun_elevation_notch_deg <= 20.0
}

// Continuous solar charging + avionics + instrument draw across one orbit (60-second steps).
project_orbit_energy :: proc(geom: Orbit_Geometry, start_charge_wh: f64, sensor: Instrument) -> Energy_Projection {
    SOLAR_WH_PER_MIN    :: 0.85
    AVIONICS_WH_PER_MIN :: 0.20

    charge := clamp(start_charge_wh, 0.0, f64(INITIAL_CHARGE))
    min_wh := charge
    total_solar := 0.0
    total_avionics := 0.0
    inst_cost := f64(instrument_cost(sensor))
    inst_applied := false

    step_s :: 60.0
    t := 0.0
    for t < geom.period_s {
        dt_min := min(step_s, geom.period_s - t) / 60.0
        if is_in_sunlight(geom.radius_km, t, geom.sun_angle_deg) {
            gain := SOLAR_WH_PER_MIN * dt_min
            total_solar += gain
            charge = min(f64(INITIAL_CHARGE), charge + gain)
        }
        draw := AVIONICS_WH_PER_MIN * dt_min
        total_avionics += draw
        charge -= draw
        if !inst_applied && t >= geom.period_s * 0.5 {
            charge -= inst_cost
            inst_applied = true
        }
        if charge < min_wh { min_wh = charge }
        t += step_s
    }

    return Energy_Projection{
        start_wh         = start_charge_wh,
        solar_gain_wh    = total_solar,
        avionics_draw_wh = total_avionics,
        instrument_wh    = inst_cost,
        end_wh           = charge,
        min_wh           = min_wh,
        respects_reserve = min_wh >= f64(RESERVE_CHARGE),
    }
}
