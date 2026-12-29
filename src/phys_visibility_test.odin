package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
visibility_solar_glare_blocks_optical_view :: proc(t: ^testing.T) {
    // 1. Direct 3D vector geometry verification.
    phase_opp, elong_opp := sim.compute_solar_phase_and_elongation({sim.AU_KM, 0.0, 0.0}, {2.0 * sim.AU_KM, 0.0, 0.0})
    testing.expect(t, math.abs(phase_opp - 0.0) < 1e-6)
    testing.expect(t, math.abs(elong_opp - 180.0) < 1e-6)

    phase_behind, elong_behind := sim.compute_solar_phase_and_elongation({sim.AU_KM, 0.0, 0.0}, {-1.5 * sim.AU_KM, 0.0, 0.0})
    testing.expect(t, math.abs(phase_behind - 0.0) < 1e-6)
    testing.expect(t, math.abs(elong_behind - 0.0) < 1e-6)

    phase_inf, elong_inf := sim.compute_solar_phase_and_elongation({sim.AU_KM, 0.0, 0.0}, {0.5 * sim.AU_KM, 0.0, 0.0})
    testing.expect(t, math.abs(phase_inf - 180.0) < 1e-6)
    testing.expect(t, math.abs(elong_inf - 0.0) < 1e-6)

    // 2. End-to-end visibility check: bright asteroid behind the Sun is blinded by < 18 deg glare.
    u := sim.universe_seed(42, sim.SOLAR_EPOCH, "POS-VIS")
    defer sim.universe_destroy(&u)
    ag := sim.agency_init("POS-VIS", "Visibility Lab", 50_000_000)
    defer sim.agency_destroy(&ag)

    now_s := sim.SOLAR_EPOCH
    earth_pos, _ := sim.body_heliocentric_state(.Earth, now_s)

    ast_glare_pos := sim.v3_scale(earth_pos, -1.5)
    r_glare := sim.v3_len(ast_glare_pos)
    v_glare := math.sqrt(sim.body_mu(.Sun) / r_glare)
    dir_glare := sim.v3_norm(sim.v3_cross(sim.Vec3{0.0, 0.0, 1.0}, ast_glare_pos))
    ast := sim.Space_Object{
        id        = 990_001,
        kind      = .Asteroid,
        true_kind = .Asteroid,
        orbit     = sim.state_to_kepler(.Sun, ast_glare_pos, sim.v3_scale(dir_glare, v_glare), now_s),
        radius_m  = 5_000.0,
        albedo    = 0.25,
        alive     = true,
    }

    vis_glare := sim.evaluate_observation_visibility(&u, &ag, ast, now_s)
    testing.expect(t, vis_glare.solar_elongation_deg < 18.0)
    testing.expect(t, !vis_glare.observable)
    testing.expect(t, vis_glare.channel == .Blocked)

    // Same asteroid moved to opposition (elongation ~ 180 deg) becomes optically observable.
    ast_opp_pos := sim.v3_scale(earth_pos, 1.5)
    r_opp := sim.v3_len(ast_opp_pos)
    v_opp := math.sqrt(sim.body_mu(.Sun) / r_opp)
    dir_opp := sim.v3_norm(sim.v3_cross(sim.Vec3{0.0, 0.0, 1.0}, ast_opp_pos))
    ast.orbit = sim.state_to_kepler(.Sun, ast_opp_pos, sim.v3_scale(dir_opp, v_opp), now_s)

    vis_opp := sim.evaluate_observation_visibility(&u, &ag, ast, now_s)
    testing.expect(t, vis_opp.observable)
    testing.expect(t, vis_opp.channel == .Optical_Ground)
    testing.expect(t, vis_opp.solar_elongation_deg >= 18.0)
    testing.expect(t, vis_opp.sigma_reduction_factor >= 0.15 && vis_opp.sigma_reduction_factor <= 0.65)
}

@(test)
visibility_bowell_apparent_magnitude_physics :: proc(t: ^testing.T) {
    // Larger heliocentric and observer distance yields fainter (larger) magnitude.
    mag_near := sim.compute_apparent_magnitude(500.0, 0.15, 1.0, 0.2, 10.0)
    mag_far  := sim.compute_apparent_magnitude(500.0, 0.15, 2.5, 1.5, 10.0)
    testing.expect(t, mag_far > mag_near + 5.0)

    // High phase angle (150 deg backlit crescent) is much fainter than 10 deg near-opposition.
    mag_p10  := sim.compute_apparent_magnitude(500.0, 0.15, 1.5, 0.8, 10.0)
    mag_p150 := sim.compute_apparent_magnitude(500.0, 0.15, 1.5, 0.8, 150.0)
    testing.expect(t, mag_p150 > mag_p10 + 5.0)

    // Larger radius and higher albedo both make the object brighter (smaller magnitude).
    mag_small  := sim.compute_apparent_magnitude(100.0, 0.15, 1.5, 0.8, 20.0)
    mag_large  := sim.compute_apparent_magnitude(1_000.0, 0.15, 1.5, 0.8, 20.0)
    testing.expect(t, mag_large < mag_small - 4.0)

    mag_dark   := sim.compute_apparent_magnitude(500.0, 0.04, 1.5, 0.8, 20.0)
    mag_bright := sim.compute_apparent_magnitude(500.0, 0.50, 1.5, 0.8, 20.0)
    testing.expect(t, mag_bright < mag_dark - 2.0)
}

@(test)
visibility_radar_inverse_r4_falloff :: proc(t: ^testing.T) {
    // 10x range increase -> exact 40 dB SNR drop (1 / R^4 law).
    snr_10k  := sim.compute_radar_snr_db(5.0, 10_000.0, 34.0)
    snr_100k := sim.compute_radar_snr_db(5.0, 100_000.0, 34.0)
    testing.expect(t, math.abs((snr_10k - snr_100k) - 40.0) < 1e-6)

    // Sharp in LEO, plunges below detection threshold at cislunar range for small target on 34m dish.
    snr_leo := sim.compute_radar_snr_db(2.0, 800.0, 34.0)
    testing.expect(t, snr_leo > 60.0)

    snr_cislunar_34 := sim.compute_radar_snr_db(3.5, 384_400.0, 34.0)
    testing.expect(t, snr_cislunar_34 < sim.RADAR_DETECTION_THRESH_DB)
}

@(test)
visibility_70m_dsn_dish_and_local_probe_bypass :: proc(t: ^testing.T) {
    // 1. 70m DSN dish gains ~12.55 dB over 34m dish and detects farther/smaller cislunar targets.
    snr_34 := sim.compute_radar_snr_db(3.5, 384_400.0, 34.0)
    snr_70 := sim.compute_radar_snr_db(3.5, 384_400.0, 70.0)
    testing.expect(t, snr_70 > snr_34 + 12.0)
    testing.expect(t, snr_34 < sim.RADAR_DETECTION_THRESH_DB)
    testing.expect(t, snr_70 >= sim.RADAR_DETECTION_THRESH_DB)

    u := sim.universe_seed(99, sim.SOLAR_EPOCH, "POS-DSN")
    defer sim.universe_destroy(&u)
    ag := sim.agency_init("POS-DSN", "DSN Ops", 50_000_000)
    defer sim.agency_destroy(&ag)

    now_s := sim.SOLAR_EPOCH
    earth_pos, _ := sim.body_heliocentric_state(.Earth, now_s)
    sunward := sim.v3_norm(sim.v3_scale(earth_pos, -1.0))

    // Place small cislunar debris sunward of Earth (optical blinded by glare) at 384,400 km.
    cis_pos := sim.v3_add(earth_pos, sim.v3_scale(sunward, 384_400.0))
    cis_dir := sim.v3_norm(sim.v3_cross(sim.Vec3{0.0, 0.0, 1.0}, cis_pos))
    cis_v   := math.sqrt(sim.body_mu(.Sun) / sim.v3_len(cis_pos))
    cis_deb := sim.Space_Object{
        id        = 990_002,
        kind      = .Space_Debris,
        true_kind = .Space_Debris,
        orbit     = sim.state_to_kepler(.Sun, cis_pos, sim.v3_scale(cis_dir, cis_v), now_s),
        radius_m  = 3.5,
        albedo    = 0.05,
        alive     = true,
    }

    vis_34 := sim.evaluate_observation_visibility(&u, &ag, cis_deb, now_s)
    testing.expect(t, !vis_34.observable)
    testing.expect(t, vis_34.channel == .Blocked)

    ok_dsn, _ := sim.agency_build_deep_dish(&ag, "DSS-14-70M", -116.9)
    testing.expect(t, ok_dsn)

    vis_70 := sim.evaluate_observation_visibility(&u, &ag, cis_deb, now_s)
    testing.expect(t, vis_70.observable)
    testing.expect(t, vis_70.channel == .Radar_Ground)
    testing.expect(t, vis_70.sigma_reduction_factor >= 0.15 && vis_70.sigma_reduction_factor <= 0.65)

    // 2. Local probe near an asteroid behind the Sun observes it even when Earth is in solar glare.
    ast_pos := sim.v3_scale(earth_pos, -1.5)
    ast_dir := sim.v3_norm(sim.v3_cross(sim.Vec3{0.0, 0.0, 1.0}, ast_pos))
    ast_v   := math.sqrt(sim.body_mu(.Sun) / sim.v3_len(ast_pos))
    ast := sim.Space_Object{
        id        = 990_003,
        kind      = .Asteroid,
        true_kind = .Asteroid,
        orbit     = sim.state_to_kepler(.Sun, ast_pos, sim.v3_scale(ast_dir, ast_v), now_s),
        radius_m  = 1_200.0,
        albedo    = 0.18,
        alive     = true,
    }

    vis_blocked := sim.evaluate_observation_visibility(&u, &ag, ast, now_s)
    testing.expect(t, !vis_blocked.observable)
    testing.expect(t, vis_blocked.solar_elongation_deg < 18.0)

    // Deploy an agency probe 50,000 km sunward of the asteroid with Optical_Imager + Mass_Spectrometer.
    to_sun_from_ast := sim.v3_norm(sim.v3_scale(ast_pos, -1.0))
    probe_pos := sim.v3_add(ast_pos, sim.v3_scale(to_sun_from_ast, 50_000.0))
    probe_dir := sim.v3_norm(sim.v3_cross(sim.Vec3{0.0, 0.0, 1.0}, probe_pos))
    probe_v   := math.sqrt(sim.body_mu(.Sun) / sim.v3_len(probe_pos))
    probe_orbit := sim.state_to_kepler(.Sun, probe_pos, sim.v3_scale(probe_dir, probe_v), now_s)

    probe_id := sim.deploy_player_relay(&u, ag.id, "SCOUT-SOLAR", probe_orbit, 10.0, now_s)
    probe, ok_p := sim.universe_find_object(&u, probe_id)
    testing.expect(t, ok_p)
    probe.instruments = {.Optical_Imager, .Mass_Spectrometer}

    vis_probe := sim.evaluate_observation_visibility(&u, &ag, ast, now_s)
    testing.expect(t, vis_probe.observable)
    testing.expect(t, vis_probe.channel == .Local_Probe_Sensor)
    testing.expect(t, vis_probe.solar_elongation_deg < 18.0)
    testing.expect(t, vis_probe.sigma_reduction_factor >= 0.15 && vis_probe.sigma_reduction_factor <= 0.65)
}

@(test)
visibility_active_transponder_and_optical_boost :: proc(t: ^testing.T) {
    u := sim.universe_seed(7, sim.SOLAR_EPOCH, "POS-XPDR")
    defer sim.universe_destroy(&u)
    ag := sim.agency_init("POS-XPDR", "Transponder Lab", 50_000_000)
    defer sim.agency_destroy(&ag)

    now_s := sim.SOLAR_EPOCH
    stn, ok_stn := sim.universe_find_by_designation(&u, "STN-ORBITAL-1")
    testing.expect(t, ok_stn)
    vis_stn := sim.evaluate_observation_visibility(&u, &ag, stn^, now_s)
    testing.expect(t, vis_stn.observable)
    testing.expect(t, vis_stn.channel == .Active_Transponder)
    testing.expect(t, vis_stn.sigma_reduction_factor >= 0.15 && vis_stn.sigma_reduction_factor <= 0.65)

    // Verify Spectroscopy staff boosts ground optical magnitude limit for faint opposition targets.
    earth_pos, _ := sim.body_heliocentric_state(.Earth, now_s)
    faint_pos := sim.v3_scale(earth_pos, 2.0) // r = 2 AU, delta = 1 AU, opposition (phase = 0 deg)
    faint_dir := sim.v3_norm(sim.v3_cross(sim.Vec3{0.0, 0.0, 1.0}, faint_pos))
    faint_v   := math.sqrt(sim.body_mu(.Sun) / sim.v3_len(faint_pos))
    // radius_m = 420, albedo = 0.10 -> H = 5*log10(1329 / (0.84 * sqrt(0.10))) = 18.50; V ~= 20.02
    // Initial agency limit = 19.0 + 1*0.8 = 19.80 -> blocked! After hiring 1 more Spectroscopy staff -> 20.60 -> observable!
    faint_ast := sim.Space_Object{
        id        = 990_004,
        kind      = .Asteroid,
        true_kind = .Asteroid,
        orbit     = sim.state_to_kepler(.Sun, faint_pos, sim.v3_scale(faint_dir, faint_v), now_s),
        radius_m  = 420.0,
        albedo    = 0.10,
        alive     = true,
    }

    vis_before := sim.evaluate_observation_visibility(&u, &ag, faint_ast, now_s)
    testing.expect(t, !vis_before.observable)

    hired := sim.agency_hire_staff(&ag, .Spectroscopy)
    testing.expect(t, hired)

    vis_after := sim.evaluate_observation_visibility(&u, &ag, faint_ast, now_s)
    testing.expect(t, vis_after.observable)
    testing.expect(t, vis_after.channel == .Optical_Ground)
}
