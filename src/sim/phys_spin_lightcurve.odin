package sim

import "core:math"

// =========================================================================
// SPINNING, TUMBLING, CENTRIFUGAL ANCHORING LIMITS & OPTICAL LIGHTCURVES
// =========================================================================

SPIN_BARRIER_S      :: 7_920.0 // 2.2-hour cohesionless rubble-pile spin barrier (s)
LIGHTCURVE_SAMPLES  :: 64

@(private="file")
GRAV_CONST_SI       :: 6.67430e-11 // m^3 / (kg * s^2)
@(private="file")
TUG_REF_MASS_KG     :: 1_200.0     // Reference servicing tug dry/wet mass (kg)
@(private="file")
TUG_RCS_ARM_M       :: 1.5         // Effective RCS thruster moment arm (m)

Spin_State_Info :: struct {
    period_s:              f64,
    omega_rad_s:           f64,
    equator_centrifugal_g: f64,
    surface_gravity_g:     f64,
    equator_shedding:      bool,
    pole_anchor_safe:      bool,
    is_fast_rotator:       bool,
    is_tumbling:           bool,
    detumble_dv_ms:        f64,
}

Lightcurve_Profile :: struct {
    flux:              [LIGHTCURVE_SAMPLES]f64,
    span_s:            f64,
    amplitude_mag:     f64,
    detected_period_s: f64,
    is_tumbling_beat:  bool,
}

// Deterministic planetary/spacecraft spin initialization based on object class, size, and spectral type.
default_object_spin :: proc(obj_id: u64, kind: Object_Kind, radius_m: f64, spectral: Spectral_Class) -> (spin_period_s: f64, tumbling: bool) {
    rng := spin_rng_for_id(obj_id)

    switch kind {
    case .Artificial_Satellite, .Space_Station, .Player_Probe:
        return 0.0, false

    case .Derelict_Spacecraft:
        return rng_range(&rng, 20.0, 300.0), true

    case .Space_Debris:
        return rng_range(&rng, 4.0, 120.0), true

    case .Asteroid:
        if radius_m > 150.0 {
            // Rubble-pile asteroids (>150 m) obey the 2.2-hour cohesionless spin barrier.
            return rng_range(&rng, SPIN_BARRIER_S, 64_800.0), false
        }
        // Small monolithic bodies (<150 m) possess tensile strength and can spin in minutes.
        if spectral == .M_Metallic || spectral == .S_Silicaceous {
            return rng_range(&rng, 90.0, 1_200.0), false
        }
        return rng_range(&rng, 240.0, 2_400.0), false

    case .Comet:
        if radius_m > 150.0 {
            return rng_range(&rng, 14_400.0, 129_600.0), false
        }
        return rng_range(&rng, 600.0, 7_200.0), false

    case .Natural_Moon:
        return rng_range(&rng, 27_000.0, 250_000.0), false

    case .Unidentified_Object:
        if spectral == .A_Artificial_Alloy && radius_m < 25.0 {
            return rng_range(&rng, 15.0, 240.0), true
        }
        if radius_m > 150.0 {
            return rng_range(&rng, SPIN_BARRIER_S, 64_800.0), false
        }
        return rng_range(&rng, 120.0, 1_800.0), false
    }

    return 0.0, false
}

// Evaluates angular rate, equatorial centrifugal g vs surface gravity g, anchoring safety, and detumble dv.
analyze_object_spin :: proc(obj: Space_Object) -> Spin_State_Info {
    period := math.abs(obj.spin_period_s)
    if math.is_nan(period) || math.is_inf(period, 0) || period <= 0.0 {
        period = 0.0
    }

    eff_period := period
    if obj.is_tumbling && eff_period <= 0.0 {
        eff_period = 120.0
    }

    omega := eff_period > 0.0 ? (2.0 * math.PI / eff_period) : 0.0

    r := obj.radius_m
    m := obj.mass_kg

    g_surf_ms2 := (r > 0.0 && m > 0.0) ? (GRAV_CONST_SI * m / (r * r)) : 0.0
    a_cent_ms2 := (r > 0.0 && omega > 0.0) ? (omega * omega * r) : 0.0

    surface_g := g_surf_ms2 / G0_M_S2
    centrifugal_g := a_cent_ms2 / G0_M_S2

    eq_shedding := a_cent_ms2 > g_surf_ms2 && a_cent_ms2 > 0.0
    pole_safe := !obj.is_tumbling && g_surf_ms2 > 0.0
    fast_rot := eff_period > 0.0 && eff_period < SPIN_BARRIER_S

    detumble_dv := 0.0
    if omega > 0.0 || obj.is_tumbling {
        // Solid-sphere moment of inertia I ≈ 0.4 * m * r^2
        r_eff := max(r, 0.5)
        m_eff := max(m, 10.0)
        inertia := 0.4 * m_eff * r_eff * r_eff
        ang_mom := inertia * omega
        dv_rcs := ang_mom / (TUG_REF_MASS_KG * TUG_RCS_ARM_M)
        dv_sync := omega * r_eff
        detumble_dv = dv_rcs + dv_sync
        if obj.is_tumbling && detumble_dv < 1.0 {
            detumble_dv = 1.0
        }
    }

    return Spin_State_Info{
        period_s              = period,
        omega_rad_s           = omega,
        equator_centrifugal_g = centrifugal_g,
        surface_gravity_g     = surface_g,
        equator_shedding      = eq_shedding,
        pole_anchor_safe      = pole_safe,
        is_fast_rotator       = fast_rot,
        is_tumbling           = obj.is_tumbling,
        detumble_dv_ms        = detumble_dv,
    }
}

// Synthesizes a 64-sample optical/radar lightcurve for the SPECTRA forensics panel.
generate_lightcurve :: proc(obj: Space_Object, start_s: i64, span_s := 14_400.0) -> Lightcurve_Profile {
    eff_span := span_s > 0.0 ? span_s : 14_400.0
    info := analyze_object_spin(obj)

    base_flux := clamp(0.45 + obj.albedo, 0.25, 1.25)
    rng := spin_rng_for_id(obj.id ~ 0x243f6a8885a308d3)
    phi0 := rng_range(&rng, 0.0, 2.0 * math.PI)
    phi1 := rng_range(&rng, 0.0, 2.0 * math.PI)
    phi2 := rng_range(&rng, 0.0, 2.0 * math.PI)

    profile := Lightcurve_Profile{
        span_s           = eff_span,
        is_tumbling_beat = obj.is_tumbling,
    }

    // Stabilized attitude (zero spin & non-tumbling): flat steady return.
    if info.omega_rad_s <= 0.0 && !obj.is_tumbling {
        for i in 0..<LIGHTCURVE_SAMPLES {
            profile.flux[i] = base_flux
        }
        profile.amplitude_mag = 0.0
        profile.detected_period_s = 0.0
        return profile
    }

    eff_period := info.period_s > 0.0 ? info.period_s : 120.0
    omega1 := 2.0 * math.PI / eff_period
    // Non-commensurate golden-ratio nutation beat frequency when tumbling.
    omega2 := omega1 * 1.61803398875

    is_artificial := obj.kind == .Derelict_Spacecraft ||
        obj.kind == .Artificial_Satellite ||
        obj.kind == .Space_Debris ||
        obj.kind == .Space_Station ||
        obj.kind == .Player_Probe ||
        obj.spectral == .A_Artificial_Alloy

    for i in 0..<LIGHTCURVE_SAMPLES {
        t_offset := (f64(i) / f64(LIGHTCURVE_SAMPLES - 1)) * eff_span
        t := f64(start_s) + t_offset

        sample_flux := base_flux
        if obj.is_tumbling || is_artificial {
            // Tumbling spacecraft / debris: diffuse body modulation + specular solar-panel glints + nutation beat.
            p1 := omega1 * t + phi0
            p2 := omega2 * t + phi1
            diffuse := 0.24 * math.cos(2.0 * p1) + 0.16 * math.sin(p1 + phi2)
            glint_env := math.pow(math.abs(math.cos(p1)), 6.0)
            glint := 0.65 * glint_env
            beat := obj.is_tumbling ? (0.28 * math.cos(p2) + 0.18 * glint_env * math.cos(p2)) : 0.0
            sample_flux = base_flux * max(0.08, 0.85 + diffuse + glint + beat)
        } else {
            // Elongated asteroid / comet / natural body: double-peaked rotational lightcurve.
            p := omega1 * t + phi0
            double_peak := 0.34 * math.cos(2.0 * p)
            asymmetry := 0.09 * math.cos(p + phi1) + 0.04 * math.cos(3.0 * p + phi2)
            sample_flux = base_flux * max(0.08, 1.0 + double_peak + asymmetry)
        }
        profile.flux[i] = sample_flux
    }

    min_f := profile.flux[0]
    max_f := profile.flux[0]
    for f in profile.flux {
        if f < min_f { min_f = f }
        if f > max_f { max_f = f }
    }

    if min_f > 0.0 && max_f > min_f {
        profile.amplitude_mag = 2.5 * (math.ln(max_f / min_f) / math.ln(10.0))
    } else {
        profile.amplitude_mag = 0.0
    }
    profile.detected_period_s = eff_period

    return profile
}

// Enforces detumble and spin-pole anchoring safety before docking, servicing, salvage, or mining.
can_dock_or_mine_spin :: proc(obj: Space_Object, at_spin_pole := false) -> (ok: bool, reason: string) {
    if !obj.alive {
        return false, "Target object is no longer intact."
    }

    info := analyze_object_spin(obj)
    if info.is_tumbling {
        return false, "Target is tumbling; detumble required before docking, servicing, or salvage."
    }

    if info.equator_shedding {
        if at_spin_pole && info.pole_anchor_safe {
            return true, "Spin-pole anchoring safe (zero centrifugal shedding)."
        }
        if obj.kind == .Asteroid || obj.kind == .Comet || obj.kind == .Natural_Moon {
            return false, "Equatorial centrifugal force exceeds surface gravity; must anchor at spin pole."
        }
        return false, "Target is spinning too rapidly for radial docking; detumble or dock at spin axis."
    }

    return true, "Spin state nominal for docking and surface operations."
}

// Consumes detumble delta-v from `tug` to arrest `target` rotation and tumbling.
detumble_object :: proc(tug, target: ^Space_Object, now_s: i64) -> (ok: bool, dv_used_ms: f64, msg: string) {
    _ = now_s
    if tug == nil || target == nil {
        return false, 0.0, "Invalid tug or target reference."
    }
    if !tug.alive {
        return false, 0.0, "Servicing tug is offline."
    }
    if !target.alive {
        return false, 0.0, "Target object is no longer intact."
    }

    info := analyze_object_spin(target^)
    if !info.is_tumbling && info.period_s <= 0.0 {
        return true, 0.0, "Target is already attitude-stabilized."
    }

    dv_need := info.detumble_dv_ms
    if dv_need <= 0.0 {
        dv_need = 1.0
    }

    if tug.dv_budget_ms < dv_need {
        return false, 0.0, "Insufficient tug delta-v budget for detumble burn."
    }

    tug.dv_budget_ms -= dv_need
    target.is_tumbling = false
    target.spin_period_s = 0.0

    return true, dv_need, "Target detumbled and attitude-stabilized."
}

@(private="file")
spin_rng_for_id :: proc(obj_id: u64) -> Rng {
    s := obj_id ~ 0x9e3779b97f4a7c15
    if s == 0 { s = 0x54454c454d455452 }
    r := Rng{state = s}
    _ = rng_next(&r)
    return r
}
