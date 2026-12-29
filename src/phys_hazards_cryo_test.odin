package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
radiation_belts_jupiter_vs_earth_van_allen_and_mars :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH

    // Jupiter Europa-altitude orbit (~9.60 Rj)
    europa_orbit := sim.Kepler_Elements{
        parent  = .Jupiter,
        a_km    = 671_034.0,
        e       = 0.005,
        i_rad   = 0.47 * sim.DEG2RAD,
        epoch_s = now_s,
    }
    jup_sample := sim.sample_radiation_belt(europa_orbit, 0.0, now_s)
    testing.expect(t, jup_sample.body == .Jupiter)
    testing.expect(t, math.abs(jup_sample.r_radii - 9.60) < 0.15)
    testing.expect(t, jup_sample.in_belt)
    testing.expect(t, jup_sample.severe)
    testing.expect(t, jup_sample.unshielded_krad_day > 15.0)

    // Earth LEO (400 km altitude < 1.15 Re -> safe low background)
    earth_leo := sim.Kepler_Elements{
        parent  = .Earth,
        a_km    = sim.SOLAR_BODIES[.Earth].radius_km + 400.0,
        e       = 0.001,
        i_rad   = 51.6 * sim.DEG2RAD,
        epoch_s = now_s,
    }
    leo_sample := sim.sample_radiation_belt(earth_leo, 0.0, now_s)
    testing.expect(t, !leo_sample.in_belt)
    testing.expect(t, !leo_sample.severe)
    testing.expect(t, leo_sample.unshielded_krad_day < 0.01)

    // Earth Van Allen dual-peak structure (inner ~2.0 Re, slot ~2.9 Re, outer ~4.5 Re, GEO > 6.6 Re)
    re := sim.SOLAR_BODIES[.Earth].radius_km
    inner_sample := sim.sample_radiation_belt(sim.Kepler_Elements{parent = .Earth, a_km = 2.0 * re, epoch_s = now_s}, 0.0, now_s)
    slot_sample  := sim.sample_radiation_belt(sim.Kepler_Elements{parent = .Earth, a_km = 2.9 * re, epoch_s = now_s}, 0.0, now_s)
    outer_sample := sim.sample_radiation_belt(sim.Kepler_Elements{parent = .Earth, a_km = 4.5 * re, epoch_s = now_s}, 0.0, now_s)
    geo_sample   := sim.sample_radiation_belt(sim.Kepler_Elements{parent = .Earth, a_km = 42_164.0, epoch_s = now_s}, 0.0, now_s)

    testing.expect(t, inner_sample.in_belt && outer_sample.in_belt)
    testing.expect(t, inner_sample.unshielded_krad_day > slot_sample.unshielded_krad_day)
    testing.expect(t, outer_sample.unshielded_krad_day > slot_sample.unshielded_krad_day)
    testing.expect(t, !geo_sample.in_belt && geo_sample.unshielded_krad_day < 0.01)

    // Mars orbit (unmagnetized -> low background only)
    mars_orbit := sim.Kepler_Elements{
        parent  = .Mars,
        a_km    = sim.SOLAR_BODIES[.Mars].radius_km + 400.0,
        e       = 0.01,
        epoch_s = now_s,
    }
    mars_sample := sim.sample_radiation_belt(mars_orbit, 0.0, now_s)
    testing.expect(t, !mars_sample.in_belt)
    testing.expect(t, mars_sample.unshielded_krad_day < 0.01)

    // Europa-altitude Jovian radiation is vastly higher than Earth LEO or Mars orbit
    testing.expect(t, jup_sample.unshielded_krad_day > leo_sample.unshielded_krad_day * 1_000.0)
    testing.expect(t, jup_sample.unshielded_krad_day > mars_sample.unshielded_krad_day * 1_000.0)
}

@(test)
juno_high_eccentricity_vs_circular_io_orbit :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    rj := sim.SOLAR_BODIES[.Jupiter].radius_km

    // Circular Io-altitude orbit (~6.03 Rj, trapped continuously in peak torus)
    io_probe := sim.Space_Object{
        id         = 1,
        kind       = .Player_Probe,
        orbit      = sim.Kepler_Elements{parent = .Jupiter, a_km = 421_700.0, e = 0.004, i_rad = 0.05 * sim.DEG2RAD, epoch_s = now_s},
        health_pct = 100.0,
        alive      = true,
    }

    // High-eccentricity Juno-style polar orbit (rp ~1.06 Rj, ra ~110 Rj)
    rp := 1.06 * rj
    ra := 110.0 * rj
    juno_a := 0.5 * (rp + ra)
    juno_e := (ra - rp) / (ra + rp)
    juno_probe := sim.Space_Object{
        id         = 2,
        kind       = .Player_Probe,
        orbit      = sim.Kepler_Elements{parent = .Jupiter, a_km = juno_a, e = juno_e, i_rad = 90.0 * sim.DEG2RAD, epoch_s = now_s},
        health_pct = 100.0,
        alive      = true,
    }

    io_dose_day, _ := sim.apply_radiation_exposure(&io_probe, sim.DAY_S, now_s)
    juno_dose_day, _ := sim.apply_radiation_exposure(&juno_probe, sim.DAY_S, now_s)

    testing.expect(t, io_dose_day > 15.0)
    testing.expect(t, juno_dose_day > 0.0)
    testing.expect(t, juno_dose_day < io_dose_day * 0.15)
}

@(test)
radiation_hardening_cuts_dose_and_delays_fault :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    europa_orbit := sim.Kepler_Elements{
        parent  = .Jupiter,
        a_km    = 671_034.0,
        e       = 0.005,
        i_rad   = 0.47 * sim.DEG2RAD,
        epoch_s = now_s,
    }

    s_raw  := sim.sample_radiation_belt(europa_orbit, 0.0, now_s)
    s_hard := sim.sample_radiation_belt(europa_orbit, 0.85, now_s)
    testing.expect(t, math.abs(s_hard.shielded_krad_day - s_raw.unshielded_krad_day * 0.15) < 1e-6)

    probe_unhardened := sim.Space_Object{
        id            = 10,
        kind          = .Player_Probe,
        orbit         = europa_orbit,
        rad_hardening = 0.0,
        health_pct    = 100.0,
        alive         = true,
    }
    probe_hardened := sim.Space_Object{
        id            = 11,
        kind          = .Player_Probe,
        orbit         = europa_orbit,
        rad_hardening = 0.85,
        health_pct    = 100.0,
        alive         = true,
    }

    // Over 5 days at Europa, unshielded exceeds 100 krad while 0.85 hardened stays well below fault limit.
    dose_raw, fault_raw   := sim.apply_radiation_exposure(&probe_unhardened, 5.0 * sim.DAY_S, now_s)
    dose_hard, fault_hard := sim.apply_radiation_exposure(&probe_hardened, 5.0 * sim.DAY_S, now_s)

    testing.expect(t, dose_hard < dose_raw * 0.20)
    testing.expect(t, fault_raw && probe_unhardened.rad_fault)
    testing.expect(t, !fault_hard && !probe_hardened.rad_fault)
    testing.expect(t, !probe_hardened.in_safe_mode)

    // After 30 more days, hardened probe eventually hits fault limit too.
    _, fault_hard_later := sim.apply_radiation_exposure(&probe_hardened, 30.0 * sim.DAY_S, now_s + 5 * 86_400)
    testing.expect(t, fault_hard_later && probe_hardened.rad_fault)
}

@(test)
radiation_limit_triggers_recoverable_safe_mode_fault :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    probe := sim.Space_Object{
        id            = 20,
        kind          = .Player_Probe,
        orbit         = sim.Kepler_Elements{parent = .Jupiter, a_km = 421_700.0, e = 0.004, epoch_s = now_s},
        rad_hardening = 0.0,
        health_pct    = 100.0,
        autonomy_cfg  = sim.default_autonomy_config(), // 80 krad threshold
        alive         = true,
    }

    _, triggered := sim.apply_radiation_exposure(&probe, 5.0 * sim.DAY_S, now_s)
    testing.expect(t, triggered)
    testing.expect(t, probe.rad_fault)
    testing.expect(t, probe.in_safe_mode)
    testing.expect(t, probe.alive)
    testing.expect(t, probe.health_pct < 100.0)
    testing.expect(t, probe.health_pct >= 25.0)

    // Extreme additional exposure still respects recoverable-first 25% health floor.
    _, triggered_again := sim.apply_radiation_exposure(&probe, 100.0 * sim.DAY_S, now_s + 5 * 86_400)
    testing.expect(t, !triggered_again)
    testing.expect(t, probe.alive)
    testing.expect(t, probe.in_safe_mode)
    testing.expect(t, probe.health_pct >= 25.0)
}

@(test)
cryo_boiloff_flux_scaling_and_storable_hypergolic_zero :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    dt_s := 30.0 * sim.DAY_S

    dry_kg := 2_000.0
    prop_kg := 1_000.0

    // Cryogenic LH2 (Nuclear Thermal) at 0.7 AU (Venus)
    cryo_venus := sim.Space_Object{
        id              = 30,
        kind            = .Player_Probe,
        orbit           = sim.Kepler_Elements{parent = .Sun, a_km = 0.7 * sim.AU_KM, e = 0.0, epoch_s = now_s},
        propulsion      = .Nuclear_Thermal,
        cryo_propellant = true,
        dry_mass_kg     = dry_kg,
        propellant_kg   = prop_kg,
        mass_kg         = dry_kg + prop_kg,
        dv_budget_ms    = sim.tsiolkovsky_dv_ms(850.0, dry_kg + prop_kg, dry_kg),
        alive           = true,
    }

    // Cryogenic LH2 (Nuclear Thermal) at 5.2 AU (Jupiter)
    cryo_jupiter := sim.Space_Object{
        id              = 31,
        kind            = .Player_Probe,
        orbit           = sim.Kepler_Elements{parent = .Sun, a_km = 5.2 * sim.AU_KM, e = 0.0, epoch_s = now_s},
        propulsion      = .Nuclear_Thermal,
        cryo_propellant = true,
        dry_mass_kg     = dry_kg,
        propellant_kg   = prop_kg,
        mass_kg         = dry_kg + prop_kg,
        dv_budget_ms    = sim.tsiolkovsky_dv_ms(850.0, dry_kg + prop_kg, dry_kg),
        alive           = true,
    }

    // Storable Biprop Hypergolic (cryo_propellant = false) even at 0.7 AU loses 0 kg
    hyper_venus := sim.Space_Object{
        id              = 32,
        kind            = .Player_Probe,
        orbit           = sim.Kepler_Elements{parent = .Sun, a_km = 0.7 * sim.AU_KM, e = 0.0, epoch_s = now_s},
        propulsion      = .Biprop_Hypergolic,
        cryo_propellant = false,
        dry_mass_kg     = dry_kg,
        propellant_kg   = prop_kg,
        mass_kg         = dry_kg + prop_kg,
        dv_budget_ms    = sim.tsiolkovsky_dv_ms(320.0, dry_kg + prop_kg, dry_kg),
        alive           = true,
    }

    res_venus := sim.apply_cryo_boiloff(&cryo_venus, dt_s, now_s)
    res_jup   := sim.apply_cryo_boiloff(&cryo_jupiter, dt_s, now_s)
    res_hyper := sim.apply_cryo_boiloff(&hyper_venus, dt_s, now_s)

    testing.expect(t, res_venus.kg_lost > 0.0)
    testing.expect(t, res_jup.kg_lost > 0.0)
    testing.expect(t, res_venus.rate_pct_per_day > res_jup.rate_pct_per_day * 5.0)
    testing.expect(t, res_venus.kg_lost > res_jup.kg_lost * 5.0)
    testing.expect(t, res_venus.dv_lost_ms > 0.0)
    testing.expect(t, !res_venus.empty)

    expected_dv := sim.tsiolkovsky_dv_ms(850.0, dry_kg + cryo_venus.propellant_kg, dry_kg)
    testing.expect(t, math.abs(cryo_venus.dv_budget_ms - expected_dv) < 1e-6)
    testing.expect(t, math.abs(cryo_venus.mass_kg - (dry_kg + cryo_venus.propellant_kg)) < 1e-6)

    // Storable propellant loses zero mass and zero delta-v
    testing.expect(t, res_hyper.kg_lost == 0.0)
    testing.expect(t, res_hyper.dv_lost_ms == 0.0)
    testing.expect(t, res_hyper.rate_pct_per_day == 0.0)
    testing.expect(t, hyper_venus.propellant_kg == prop_kg)
}
