package sim

// =========================================================================
// SHARED REAL-PHYSICS CONTRACTS FOR ALL 20 0RB1T SIMULATION MODULES
// =========================================================================

SOLAR_FLUX_1AU_W_M2 :: 1_361.0
STEFAN_BOLTZMANN    :: 5.670374419e-8
EARTH_SIDEREAL_DAY_S :: 86_164.0905

Power_Source :: enum {
    Solar_Array,
    RTG_Nuclear,
    Fission_Reactor,
}

Lagrange_ID :: enum {
    None,
    L1,
    L2,
    L3,
    L4,
    L5,
}

Sim_Clock_Policy :: enum {
    Solo_Sandbox,
    Multiplayer_Realtime,
    Rehearsal_Preview,
}

Mission_Tier :: enum {
    LEO_Hours,
    Cislunar_Days,
    NEA_Weeks,
    Interplanetary_Months,
    Outer_System_Years,
}

// Configurable flight-director autonomy thresholds for foreseeable offline operation.
Autonomy_Config :: struct {
    min_battery_reserve_pct: f64, // Default 25% -> shed instruments / enter safe mode
    conjunction_pc_thresh:   f64, // Default 1e-4 -> auto-evade if Pc exceeds threshold
    auto_reboost_alt_km:     f64, // Default 360 km -> station auto-reboost if fueled
    max_rad_dose_krad:       f64, // Default 80 krad -> enter safe mode before fry
    abort_on_capture_short:  bool,// Default true -> abort into safe heliocentric standby
    max_evasion_dv_ms:       f64, // Default 25 m/s cap per auto-evasion
}

default_autonomy_config :: proc() -> Autonomy_Config {
    return Autonomy_Config{
        min_battery_reserve_pct = 25.0,
        conjunction_pc_thresh   = 1e-4,
        auto_reboost_alt_km     = 360.0,
        max_rad_dose_krad       = 80.0,
        abort_on_capture_short  = true,
        max_evasion_dv_ms       = 25.0,
    }
}

// Per-altitude-shell micro-debris (<10 cm) flux band (NASA ORDEM-inspired bounded Kessler model).
Shell_Flux_Band :: struct {
    alt_min_km:     f64,
    alt_max_km:     f64,
    flux_per_m2_yr: f64, // Impactor flux per m^2 per year
    fragment_mass_kg: f64,
}

Space_Weather_State :: struct {
    f107_sfu:          f64,  // Solar 10.7 cm radio flux (70 quiet .. 260 storm)
    kp_index:          f64,  // Geomagnetic Kp index (0..9)
    storm_active:      bool,
    storm_end_s:       i64,
    storm_severity:    f64,  // 0..1
    drag_multiplier:   f64,  // 1.0 quiet .. 6.0 severe CME
    rf_attenuation_db: f64,  // 0 dB quiet .. 12 dB storm
    next_storm_check_s: i64,
}

default_space_weather :: proc(epoch_s: i64) -> Space_Weather_State {
    return Space_Weather_State{
        f107_sfu           = 115.0,
        kp_index           = 2.0,
        drag_multiplier    = 1.0,
        rf_attenuation_db  = 0.0,
        next_storm_check_s = epoch_s + 7 * 86400,
    }
}

default_micro_debris_bands :: proc() -> [8]Shell_Flux_Band {
    return [8]Shell_Flux_Band{
        {alt_min_km = 200.0,   alt_max_km = 450.0,   flux_per_m2_yr = 1.2e-4},
        {alt_min_km = 450.0,   alt_max_km = 700.0,   flux_per_m2_yr = 4.5e-4},
        {alt_min_km = 700.0,   alt_max_km = 950.0,   flux_per_m2_yr = 8.2e-4},
        {alt_min_km = 950.0,   alt_max_km = 1_400.0, flux_per_m2_yr = 3.8e-4},
        {alt_min_km = 1_400.0, alt_max_km = 2_500.0, flux_per_m2_yr = 1.4e-4},
        {alt_min_km = 2_500.0, alt_max_km = 18_000.0, flux_per_m2_yr = 3.0e-5},
        {alt_min_km = 18_000.0, alt_max_km = 34_000.0, flux_per_m2_yr = 1.5e-5},
        {alt_min_km = 34_000.0, alt_max_km = 40_000.0, flux_per_m2_yr = 9.0e-5},
    }
}

// Compute mean anomaly of any elliptical/hyperbolic Kepler orbit at timestamp `at_s`.
kepler_mean_anomaly_at :: proc(el: Kepler_Elements, at_s: i64) -> f64 {
    mu := body_mu(el.parent)
    abs_a := abs(el.a_km)
    if abs_a < 1e-6 || mu <= 0.0 { return el.m0_rad }
    n := sqrt_safe(mu / (abs_a * abs_a * abs_a))
    M := el.m0_rad + n * f64(at_s - el.epoch_s)
    if el.e < 1.0 {
        return wrap_two_pi(M)
    }
    return M
}

@(private="file")
sqrt_safe :: proc(x: f64) -> f64 {
    if x <= 0.0 { return 0.0 }
    // Newton sqrt without extra import; or simply use core:math in callers.
    r := x
    if r > 1.0 { r = x * 0.5 } else { r = 1.0 }
    for _ in 0..<40 {
        nr := 0.5 * (r + x / r)
        if abs(nr - r) <= 1e-15 * r { return nr }
        r = nr
    }
    return r
}
