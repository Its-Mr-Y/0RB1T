package sim

import "core:math"

// =========================================================================
// FINITE-BURN PROPULSION DYNAMICS, THRUST-TO-WEIGHT & LOW-THRUST ION SPIRALS
// =========================================================================

Engine_Spec :: struct {
    isp_s:        f64,
    max_thrust_n: f64,
    power_req_w:  f64,
    is_electric:  bool,
    is_cryogenic: bool,
    eng_mass_kg:  f64,
    eng_cost_usd: i64,
}

Burn_Profile :: struct {
    dv_ms:               f64,
    burn_duration_s:     f64,
    propellant_used_kg:  f64,
    initial_accel_ms2:   f64,
    gravity_loss_factor: f64,
    is_low_thrust:       bool,
    viable:              bool,
}

Spiral_Transfer_Plan :: struct {
    edelbaum_dv_ms:     f64,
    spiral_time_s:      f64,
    propellant_used_kg: f64,
    avg_solar_throttle: f64,
    viable:             bool,
}

propulsion_spec :: proc(p: Propulsion_Type) -> Engine_Spec {
    switch p {
    case .Hydrazine_RCS:
        return Engine_Spec{
            isp_s        = 230.0,
            max_thrust_n = 450.0,
            power_req_w  = 0.0,
            is_electric  = false,
            is_cryogenic = false,
            eng_mass_kg  = 45.0,
            eng_cost_usd = 180_000,
        }
    case .Biprop_Hypergolic:
        return Engine_Spec{
            isp_s        = 320.0,
            max_thrust_n = 4_500.0,
            power_req_w  = 0.0,
            is_electric  = false,
            is_cryogenic = false,
            eng_mass_kg  = 160.0,
            eng_cost_usd = 520_000,
        }
    case .Hall_Ion_Drive:
        return Engine_Spec{
            isp_s        = 2_800.0,
            max_thrust_n = 0.30,
            power_req_w  = 5_000.0,
            is_electric  = true,
            is_cryogenic = false,
            eng_mass_kg  = 210.0,
            eng_cost_usd = 1_100_000,
        }
    case .Nuclear_Thermal:
        return Engine_Spec{
            isp_s        = 850.0,
            max_thrust_n = 65_000.0,
            power_req_w  = 0.0,
            is_electric  = false,
            is_cryogenic = true,
            eng_mass_kg  = 780.0,
            eng_cost_usd = 2_600_000,
        }
    }
    return Engine_Spec{}
}

effective_thrust_n :: proc(p: Propulsion_Type, avail_power_w: f64) -> f64 {
    spec := propulsion_spec(p)
    if !spec.is_electric || spec.power_req_w <= 0.0 {
        return spec.max_thrust_n
    }
    throttle := clamp(avail_power_w / spec.power_req_w, 0.0, 1.0)
    return spec.max_thrust_n * throttle
}

compute_burn_profile :: proc(
    p: Propulsion_Type,
    wet_mass_kg, dry_mass_kg, target_dv_ms, avail_power_w: f64,
    orbital_period_s := 5400.0,
) -> Burn_Profile {
    spec := propulsion_spec(p)
    if wet_mass_kg <= 0.0 || dry_mass_kg <= 0.0 || wet_mass_kg < dry_mass_kg || target_dv_ms < 0.0 || spec.isp_s <= 0.0 {
        return Burn_Profile{viable = false}
    }

    f_eff := effective_thrust_n(p, avail_power_w)
    init_accel := f_eff / wet_mass_kg
    low_thrust := spec.is_electric || init_accel < 0.02

    if f_eff <= 0.0 {
        return Burn_Profile{
            dv_ms               = target_dv_ms,
            initial_accel_ms2   = 0.0,
            gravity_loss_factor = 1.0,
            is_low_thrust       = low_thrust,
            viable              = (target_dv_ms == 0.0),
        }
    }

    if target_dv_ms == 0.0 {
        return Burn_Profile{
            dv_ms               = 0.0,
            burn_duration_s     = 0.0,
            propellant_used_kg  = 0.0,
            initial_accel_ms2   = init_accel,
            gravity_loss_factor = 1.0,
            is_low_thrust       = low_thrust,
            viable              = true,
        }
    }

    ve := spec.isp_s * G0_M_S2
    m_prop_ideal := wet_mass_kg * (1.0 - math.exp(-target_dv_ms / ve))
    t_burn_ideal := (m_prop_ideal * ve) / f_eff

    loss_factor := compute_gravity_loss_factor(t_burn_ideal, orbital_period_s, spec.is_electric)
    dv_eff := target_dv_ms * loss_factor
    m_prop := wet_mass_kg * (1.0 - math.exp(-dv_eff / ve))
    t_burn := (m_prop * ve) / f_eff

    avail_prop := wet_mass_kg - dry_mass_kg
    viable := m_prop <= avail_prop + 1e-9

    return Burn_Profile{
        dv_ms               = dv_eff,
        burn_duration_s     = t_burn,
        propellant_used_kg  = m_prop,
        initial_accel_ms2   = init_accel,
        gravity_loss_factor = loss_factor,
        is_low_thrust       = low_thrust,
        viable              = viable,
    }
}

plan_low_thrust_spiral :: proc(
    parent: Body_ID,
    r1_km, r2_km, inc_change_rad: f64,
    wet_mass_kg, dry_mass_kg: f64,
    p: Propulsion_Type,
    power_source: Power_Source,
    nominal_power_w: f64,
) -> Spiral_Transfer_Plan {
    mu := body_mu(parent)
    if mu <= 0.0 || r1_km <= 0.0 || r2_km <= 0.0 || wet_mass_kg <= 0.0 || dry_mass_kg <= 0.0 || wet_mass_kg < dry_mass_kg {
        return Spiral_Transfer_Plan{viable = false}
    }

    spec := propulsion_spec(p)
    ve := spec.isp_s * G0_M_S2
    if ve <= 0.0 {
        return Spiral_Transfer_Plan{viable = false}
    }

    v1_ms := math.sqrt(mu / r1_km) * 1000.0
    v2_ms := math.sqrt(mu / r2_km) * 1000.0
    di := math.abs(inc_change_rad)
    dv_sq := v1_ms*v1_ms + v2_ms*v2_ms - 2.0*v1_ms*v2_ms*math.cos(0.5 * math.PI * di)
    edelbaum_dv_ms := math.sqrt(max(0.0, dv_sq))

    m_prop := wet_mass_kg * (1.0 - math.exp(-edelbaum_dv_ms / ve))
    avail_prop := wet_mass_kg - dry_mass_kg

    if power_source == .RTG_Nuclear || power_source == .Fission_Reactor {
        f_eff := effective_thrust_n(p, nominal_power_w)
        if f_eff <= 0.0 {
            return Spiral_Transfer_Plan{
                edelbaum_dv_ms     = edelbaum_dv_ms,
                propellant_used_kg = m_prop,
                avg_solar_throttle = 1.0,
                viable             = (edelbaum_dv_ms == 0.0),
            }
        }
        spiral_time_s := edelbaum_dv_ms > 0.0 ? (m_prop * ve) / f_eff : 0.0
        return Spiral_Transfer_Plan{
            edelbaum_dv_ms     = edelbaum_dv_ms,
            spiral_time_s      = spiral_time_s,
            propellant_used_kg = m_prop,
            avg_solar_throttle = 1.0,
            viable             = (m_prop <= avail_prop + 1e-9),
        }
    }

    // Solar-electric: account for 1/r^2 solar attenuation.
    if parent != .Sun {
        r_au := max(parent_heliocentric_au(parent), 1e-4)
        p_avail := nominal_power_w / (r_au * r_au)
        avg_throttle := spec.is_electric && spec.power_req_w > 0.0 ? clamp(p_avail / spec.power_req_w, 0.0, 1.0) : clamp(1.0 / (r_au * r_au), 0.0, 1.0)
        f_eff := effective_thrust_n(p, p_avail)
        if f_eff <= 0.0 {
            return Spiral_Transfer_Plan{
                edelbaum_dv_ms     = edelbaum_dv_ms,
                propellant_used_kg = m_prop,
                avg_solar_throttle = avg_throttle,
                viable             = (edelbaum_dv_ms == 0.0),
            }
        }
        spiral_time_s := edelbaum_dv_ms > 0.0 ? (m_prop * ve) / f_eff : 0.0
        return Spiral_Transfer_Plan{
            edelbaum_dv_ms     = edelbaum_dv_ms,
            spiral_time_s      = spiral_time_s,
            propellant_used_kg = m_prop,
            avg_solar_throttle = avg_throttle,
            viable             = (m_prop <= avail_prop + 1e-9),
        }
    }

    // Heliocentric solar-electric spiral: integrate 1/r^2 throttling across radial segments.
    STEPS :: 64
    dv_step := edelbaum_dv_ms / f64(STEPS)
    m_curr := wet_mass_kg
    total_time_s := 0.0
    throttle_sum := 0.0
    thrust_failed := false

    for i in 0..<STEPS {
        frac := (f64(i) + 0.5) / f64(STEPS)
        r_k_km := r1_km + frac * (r2_km - r1_km)
        r_au := max(r_k_km / AU_KM, 1e-4)
        p_k := nominal_power_w / (r_au * r_au)
        th_k := spec.is_electric && spec.power_req_w > 0.0 ? clamp(p_k / spec.power_req_w, 0.0, 1.0) : clamp(1.0 / (r_au * r_au), 0.0, 1.0)
        throttle_sum += th_k
        f_k := effective_thrust_n(p, p_k)
        m_next := m_curr * math.exp(-dv_step / ve)
        dm := m_curr - m_next
        m_curr = m_next
        if dv_step > 0.0 {
            if f_k <= 0.0 {
                thrust_failed = true
            } else {
                total_time_s += (dm * ve) / f_k
            }
        }
    }

    avg_throttle := throttle_sum / f64(STEPS)
    viable := !thrust_failed && (m_prop <= avail_prop + 1e-9)
    if edelbaum_dv_ms == 0.0 {
        total_time_s = 0.0
        viable = true
    }

    return Spiral_Transfer_Plan{
        edelbaum_dv_ms     = edelbaum_dv_ms,
        spiral_time_s      = total_time_s,
        propellant_used_kg = m_prop,
        avg_solar_throttle = avg_throttle,
        viable             = viable,
    }
}

@(private="file")
compute_gravity_loss_factor :: proc(t_burn_s, orbital_period_s: f64, is_electric: bool) -> f64 {
    if orbital_period_s <= 0.0 || t_burn_s <= 0.0 {
        return 1.0
    }
    frac := t_burn_s / orbital_period_s
    if is_electric {
        return 1.0 + 0.05 * (1.0 - math.exp(-2.0 * frac))
    }
    theta := 2.0 * math.PI * frac
    return 1.0 + 0.5 * math.tanh((theta * theta) / 12.0)
}

@(private="file")
parent_heliocentric_au :: proc(parent: Body_ID) -> f64 {
    if parent == .Sun { return 1.0 }
    cur := parent
    for _ in 0..<8 {
        b := SOLAR_BODIES[cur]
        if b.parent == .Sun {
            return b.orbit.a_km / AU_KM
        }
        cur = b.parent
    }
    return 1.0
}
