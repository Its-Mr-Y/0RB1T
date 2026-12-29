package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
propulsion_specs_and_effective_thrust :: proc(t: ^testing.T) {
    rcs := sim.propulsion_spec(.Hydrazine_RCS)
    biprop := sim.propulsion_spec(.Biprop_Hypergolic)
    ion := sim.propulsion_spec(.Hall_Ion_Drive)
    ntr := sim.propulsion_spec(.Nuclear_Thermal)

    testing.expect_value(t, rcs.isp_s, 230.0)
    testing.expect_value(t, rcs.max_thrust_n, 450.0)
    testing.expect(t, !rcs.is_electric && !rcs.is_cryogenic)

    testing.expect_value(t, biprop.isp_s, 320.0)
    testing.expect_value(t, biprop.max_thrust_n, 4_500.0)
    testing.expect(t, !biprop.is_electric && !biprop.is_cryogenic)

    testing.expect_value(t, ion.isp_s, 2_800.0)
    testing.expect_value(t, ion.max_thrust_n, 0.30)
    testing.expect_value(t, ion.power_req_w, 5_000.0)
    testing.expect(t, ion.is_electric && !ion.is_cryogenic)

    testing.expect_value(t, ntr.isp_s, 850.0)
    testing.expect_value(t, ntr.max_thrust_n, 65_000.0)
    testing.expect(t, !ntr.is_electric && ntr.is_cryogenic)

    // Electric thrust scales linearly up to power_req_w and clamps at max_thrust_n.
    testing.expect_value(t, sim.effective_thrust_n(.Hall_Ion_Drive, 0.0), 0.0)
    testing.expect(t, math.abs(sim.effective_thrust_n(.Hall_Ion_Drive, 2_500.0) - 0.15) < 1e-9)
    testing.expect(t, math.abs(sim.effective_thrust_n(.Hall_Ion_Drive, 5_000.0) - 0.30) < 1e-9)
    testing.expect(t, math.abs(sim.effective_thrust_n(.Hall_Ion_Drive, 20_000.0) - 0.30) < 1e-9)

    // Chemical and NTR engines deliver full thrust regardless of electrical power.
    testing.expect_value(t, sim.effective_thrust_n(.Hydrazine_RCS, 0.0), 450.0)
    testing.expect_value(t, sim.effective_thrust_n(.Biprop_Hypergolic, 0.0), 4_500.0)
    testing.expect_value(t, sim.effective_thrust_n(.Nuclear_Thermal, 0.0), 65_000.0)
}

@(test)
hall_ion_5000ms_takes_six_to_eight_months_and_saves_propellant :: proc(t: ^testing.T) {
    bp_ion := sim.compute_burn_profile(.Hall_Ion_Drive, 1_200.0, 800.0, 5_000.0, 5_000.0)
    testing.expect(t, bp_ion.viable)
    testing.expect(t, bp_ion.is_low_thrust)

    days := bp_ion.burn_duration_s / sim.DAY_S
    testing.expect(t, days >= 180.0 && days <= 250.0)

    // Same 1,200 kg craft with 800 kg dry mass cannot achieve 5,000 m/s on Biprop Hypergolic.
    bp_biprop_same_tank := sim.compute_burn_profile(.Biprop_Hypergolic, 1_200.0, 800.0, 5_000.0, 0.0)
    testing.expect(t, !bp_biprop_same_tank.viable)

    // Even ignoring dry mass limits, Hall Ion uses dramatically less propellant than Biprop.
    bp_biprop_unconstrained := sim.compute_burn_profile(.Biprop_Hypergolic, 1_200.0, 100.0, 5_000.0, 0.0)
    testing.expect(t, bp_biprop_unconstrained.viable)
    testing.expect(t, bp_ion.propellant_used_kg < 250.0)
    testing.expect(t, bp_biprop_unconstrained.propellant_used_kg > 900.0)
    testing.expect(t, bp_biprop_unconstrained.propellant_used_kg > 4.0 * bp_ion.propellant_used_kg)
}

@(test)
solar_vs_fission_hall_ion_at_jupiter :: proc(t: ^testing.T) {
    jupiter_au := sim.SOLAR_BODIES[.Jupiter].orbit.a_km / sim.AU_KM
    solar_power_jupiter_w := 5_000.0 / (jupiter_au * jupiter_au)

    f_solar := sim.effective_thrust_n(.Hall_Ion_Drive, solar_power_jupiter_w)
    f_fission := sim.effective_thrust_n(.Hall_Ion_Drive, 5_000.0)

    testing.expect(t, math.abs(f_fission - 0.30) < 1e-9)
    drop_ratio := f_fission / f_solar
    testing.expect(t, drop_ratio > 26.0 && drop_ratio < 28.5)

    // Verify full spiral transfer in Jovian orbit reflects ~27x throttle drop for Solar vs Fission.
    solar_plan := sim.plan_low_thrust_spiral(
        .Jupiter, 1_000_000.0, 671_034.0, 0.0,
        1_200.0, 800.0, .Hall_Ion_Drive, .Solar_Array, 5_000.0,
    )
    fission_plan := sim.plan_low_thrust_spiral(
        .Jupiter, 1_000_000.0, 671_034.0, 0.0,
        1_200.0, 800.0, .Hall_Ion_Drive, .Fission_Reactor, 5_000.0,
    )

    testing.expect(t, solar_plan.viable && fission_plan.viable)
    testing.expect(t, solar_plan.avg_solar_throttle > 0.03 && solar_plan.avg_solar_throttle < 0.045)
    testing.expect_value(t, fission_plan.avg_solar_throttle, 1.0)
    time_ratio := solar_plan.spiral_time_s / fission_plan.spiral_time_s
    testing.expect(t, time_ratio > 26.0 && time_ratio < 28.5)
}

@(test)
biprop_hypergolic_completes_burn_in_minutes :: proc(t: ^testing.T) {
    bp := sim.compute_burn_profile(.Biprop_Hypergolic, 1_200.0, 700.0, 1_000.0, 0.0)
    testing.expect(t, bp.viable)
    testing.expect(t, !bp.is_low_thrust)

    minutes := bp.burn_duration_s / 60.0
    testing.expect(t, minutes >= 1.0 && minutes <= 15.0)
    testing.expect(t, bp.burn_duration_s < 1_000.0)

    // Shorter orbital period increases finite-burn gravity/arc loss for the same thrust & mass.
    bp_tight_orbit := sim.compute_burn_profile(.Biprop_Hypergolic, 1_200.0, 700.0, 1_000.0, 0.0, 1_200.0)
    testing.expect(t, bp_tight_orbit.gravity_loss_factor > bp.gravity_loss_factor)
    testing.expect(t, bp_tight_orbit.dv_ms > bp.dv_ms)
}

@(test)
edelbaum_spiral_exceeds_hohmann_dv :: proc(t: ^testing.T) {
    // 1) Heliocentric Earth -> Mars coplanar spiral vs impulsive Hohmann.
    r_earth := 1.0000 * sim.AU_KM
    r_mars := 1.5237 * sim.AU_KM
    hohmann_mars := sim.plan_hohmann_transfer(.Sun, r_earth, r_mars)
    spiral_mars_solar := sim.plan_low_thrust_spiral(
        .Sun, r_earth, r_mars, 0.0,
        1_200.0, 700.0, .Hall_Ion_Drive, .Solar_Array, 5_000.0,
    )
    spiral_mars_nuclear := sim.plan_low_thrust_spiral(
        .Sun, r_earth, r_mars, 0.0,
        1_200.0, 700.0, .Hall_Ion_Drive, .Fission_Reactor, 5_000.0,
    )

    testing.expect(t, spiral_mars_solar.viable && spiral_mars_nuclear.viable)
    testing.expect(t, spiral_mars_solar.edelbaum_dv_ms > hohmann_mars.total_dv_ms)
    testing.expect(t, spiral_mars_solar.avg_solar_throttle > 0.40 && spiral_mars_solar.avg_solar_throttle < 0.90)
    testing.expect_value(t, spiral_mars_nuclear.avg_solar_throttle, 1.0)
    testing.expect(t, spiral_mars_solar.spiral_time_s > spiral_mars_nuclear.spiral_time_s)

    // 2) Earth LEO -> GEO coplanar and inclined spirals vs impulsive Hohmann.
    hohmann_geo := sim.plan_hohmann_transfer(.Earth, 6_800.0, 42_164.0)
    spiral_geo := sim.plan_low_thrust_spiral(
        .Earth, 6_800.0, 42_164.0, 0.0,
        1_200.0, 700.0, .Hall_Ion_Drive, .Solar_Array, 5_000.0,
    )
    spiral_geo_inc := sim.plan_low_thrust_spiral(
        .Earth, 6_800.0, 42_164.0, 28.5 * sim.DEG2RAD,
        1_200.0, 700.0, .Hall_Ion_Drive, .Solar_Array, 5_000.0,
    )

    testing.expect(t, spiral_geo.viable && spiral_geo_inc.viable)
    testing.expect(t, spiral_geo.edelbaum_dv_ms > hohmann_geo.total_dv_ms)
    testing.expect(t, spiral_geo_inc.edelbaum_dv_ms > spiral_geo.edelbaum_dv_ms)
}
