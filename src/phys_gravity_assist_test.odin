package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
test_oberth_effect_earth_and_jupiter :: proc(t: ^testing.T) {
    // Earth at 250 km periapsis with v_inf = 3.0 km/s, burn = 1000 m/s
    earth_low := sim.compute_oberth_burn(.Earth, 250.0, 3.0, 1_000.0)
    earth_high := sim.compute_oberth_burn(.Earth, 20_000.0, 3.0, 1_000.0)

    testing.expect(t, earth_low.oberth_multiplier > 1.5)
    testing.expect(t, earth_low.effective_dv_gain_ms > 1_000.0)
    testing.expect(t, earth_low.v_inf_after_kms > earth_low.v_inf_before_kms)
    testing.expect(t, earth_low.effective_dv_gain_ms > earth_high.effective_dv_gain_ms)
    testing.expect(t, earth_low.oberth_multiplier > earth_high.oberth_multiplier)

    // Jupiter at 10,000 km periapsis with v_inf = 5.6 km/s, burn = 1000 m/s
    jup_low := sim.compute_oberth_burn(.Jupiter, 10_000.0, 5.6, 1_000.0)
    jup_high := sim.compute_oberth_burn(.Jupiter, 250_000.0, 5.6, 1_000.0)

    testing.expect(t, jup_low.oberth_multiplier > 1.5)
    testing.expect(t, jup_low.effective_dv_gain_ms > jup_high.effective_dv_gain_ms)
    testing.expect(t, jup_low.oberth_multiplier > jup_high.oberth_multiplier)

    // Zero burn edge case remains finite and yields zero effective gain.
    zero_burn := sim.compute_oberth_burn(.Earth, 250.0, 3.0, 0.0)
    testing.expect(t, !math.is_nan(zero_burn.oberth_multiplier))
    testing.expect_value(t, zero_burn.effective_dv_gain_ms, 0.0)
}

@(test)
test_prograde_jupiter_and_venus_flyby :: proc(t: ^testing.T) {
    enc_s := sim.SOLAR_EPOCH

    // Jupiter prograde slingshot (arriving slower than Jupiter, e.g. from Earth transfer)
    j_pos, j_vel := sim.body_heliocentric_state(.Jupiter, enc_s)
    j_dir := sim.v3_norm(j_vel)
    in_pos_j := sim.v3_add(j_pos, sim.Vec3{150_000.0, 20_000.0, 0.0})
    in_vel_j := sim.v3_sub(j_vel, sim.v3_scale(j_dir, 5.6))

    plan_j := sim.plan_gravity_assist(.Jupiter, in_pos_j, in_vel_j, enc_s, 10_000.0, true)
    testing.expect(t, plan_j.safe_periapsis)
    testing.expect(t, plan_j.v_inf_kms > 5.0)
    testing.expect(t, plan_j.turn_angle_rad > 0.5)
    testing.expect(t, plan_j.heliocentric_dv_gain_ms > 500.0)
    testing.expect(t, sim.v3_len(plan_j.out_vel_helio_kms) > sim.v3_len(in_vel_j))

    // Valid out_orbit with no NaNs
    testing.expect_value(t, plan_j.out_orbit.parent, sim.Body_ID.Sun)
    testing.expect(t, !math.is_nan(plan_j.out_orbit.a_km))
    testing.expect(t, !math.is_nan(plan_j.out_orbit.e))
    testing.expect(t, !math.is_nan(plan_j.out_orbit.i_rad))
    testing.expect(t, !math.is_nan(plan_j.out_orbit.lan_rad))
    testing.expect(t, !math.is_nan(plan_j.out_orbit.argp_rad))
    testing.expect(t, !math.is_nan(plan_j.out_orbit.m0_rad))

    // Powered Oberth flyby beats passive flyby for heliocentric speed gain
    plan_j_powered := sim.plan_gravity_assist(.Jupiter, in_pos_j, in_vel_j, enc_s, 10_000.0, true, 500.0)
    testing.expect(t, plan_j_powered.heliocentric_dv_gain_ms > plan_j.heliocentric_dv_gain_ms)

    // Venus prograde slingshot (e.g. inbound crossing with lagging tangential velocity)
    v_pos, v_vel := sim.body_heliocentric_state(.Venus, enc_s)
    v_dir := sim.v3_norm(v_vel)
    in_pos_v := sim.v3_add(v_pos, sim.Vec3{25_000.0, 0.0, 0.0})
    in_vel_v := sim.v3_sub(v_vel, sim.v3_scale(v_dir, 4.5))

    plan_v := sim.plan_gravity_assist(.Venus, in_pos_v, in_vel_v, enc_s, 400.0, true)
    testing.expect(t, plan_v.safe_periapsis)
    testing.expect(t, plan_v.heliocentric_dv_gain_ms > 500.0)
    testing.expect(t, !math.is_nan(plan_v.out_orbit.a_km))
    testing.expect(t, !math.is_nan(plan_v.out_orbit.e))
}

@(test)
test_retrograde_braking_flyby_venus_to_mercury :: proc(t: ^testing.T) {
    enc_s := sim.SOLAR_EPOCH
    v_pos, v_vel := sim.body_heliocentric_state(.Venus, enc_s)
    v_dir := sim.v3_norm(v_vel)

    // Arriving from Earth faster than Venus -> braking gravity assist lowers heliocentric energy.
    in_pos := sim.v3_add(v_pos, sim.Vec3{20_000.0, 0.0, 0.0})
    in_vel := sim.v3_add(v_vel, sim.v3_scale(v_dir, 3.5))
    in_orbit := sim.state_to_kepler(.Sun, in_pos, in_vel, enc_s)

    plan := sim.plan_gravity_assist(.Venus, in_pos, in_vel, enc_s, 400.0, false)
    testing.expect(t, plan.safe_periapsis)
    testing.expect(t, plan.heliocentric_dv_gain_ms < -500.0)

    mu_sun := sim.body_mu(.Sun)
    r_km := sim.v3_len(in_pos)
    energy_in := 0.5 * sim.v3_dot(in_vel, in_vel) - mu_sun / r_km
    energy_out := 0.5 * sim.v3_dot(plan.out_vel_helio_kms, plan.out_vel_helio_kms) - mu_sun / r_km
    testing.expect(t, energy_out < energy_in)
    testing.expect(t, plan.out_orbit.a_km < in_orbit.a_km)
}

@(test)
test_unsafe_periapsis_flags_false :: proc(t: ^testing.T) {
    enc_s := sim.SOLAR_EPOCH

    j_pos, j_vel := sim.body_heliocentric_state(.Jupiter, enc_s)
    j_dir := sim.v3_norm(j_vel)
    in_vel_j := sim.v3_sub(j_vel, sim.v3_scale(j_dir, 5.0))

    // Jupiter atmo_top_km = 1,200 km -> 500 km periapsis is unsafe
    unsafe_jup := sim.plan_gravity_assist(.Jupiter, j_pos, in_vel_j, enc_s, 500.0, true)
    testing.expect(t, !unsafe_jup.safe_periapsis)

    // Venus atmo_top_km = 250 km -> 150 km periapsis is unsafe
    v_pos, v_vel := sim.body_heliocentric_state(.Venus, enc_s)
    unsafe_ven := sim.plan_gravity_assist(.Venus, v_pos, v_vel, enc_s, 150.0, true)
    testing.expect(t, !unsafe_ven.safe_periapsis)

    // Airless Moon with negative altitude (below surface) is unsafe
    m_pos, m_vel := sim.body_heliocentric_state(.Moon, enc_s)
    unsafe_moon := sim.plan_gravity_assist(.Moon, m_pos, m_vel, enc_s, -25.0, true)
    testing.expect(t, !unsafe_moon.safe_periapsis)
}

@(test)
test_evaluate_slingshot_routes :: proc(t: ^testing.T) {
    // Classic Voyager/Cassini corridor: Earth -> Jupiter -> Saturn
    ejs := sim.evaluate_slingshot_route(.Earth, .Jupiter, .Saturn)
    testing.expect_value(t, ejs.origin, sim.Body_ID.Earth)
    testing.expect_value(t, ejs.assist_body, sim.Body_ID.Jupiter)
    testing.expect_value(t, ejs.dest, sim.Body_ID.Saturn)
    testing.expect(t, ejs.recommended)
    testing.expect(t, ejs.assisted_dv_ms < ejs.direct_dv_ms)
    testing.expect(t, ejs.dv_saved_ms > 2_000.0)
    testing.expect(t, ejs.extra_days > 0.0)

    // Inner-planet powered Oberth assist corridors
    emj := sim.evaluate_slingshot_route(.Earth, .Mars, .Jupiter)
    testing.expect(t, emj.recommended)
    testing.expect(t, emj.dv_saved_ms > 1_000.0)

    evm := sim.evaluate_slingshot_route(.Earth, .Venus, .Mercury)
    testing.expect(t, evm.recommended)
    testing.expect(t, evm.dv_saved_ms > 1_000.0)

    // Lunar assist departure corridor
    emm := sim.evaluate_slingshot_route(.Earth, .Moon, .Mars)
    testing.expect(t, emm.recommended)
    testing.expect(t, emm.dv_saved_ms > 50.0)

    // Counter-productive detour should not be recommended
    bad := sim.evaluate_slingshot_route(.Earth, .Saturn, .Mars)
    testing.expect(t, !bad.recommended)
    testing.expect(t, bad.dv_saved_ms <= 0.0)
}
