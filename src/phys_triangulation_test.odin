package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
triangulation_spaced_earth_stations_collapse_leo_and_cislunar :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    earth_pos, _ := sim.body_heliocentric_state(.Earth, now_s)

    gs_west := sim.Ground_Station{
        name           = "POS-WEST",
        longitude_deg  = -60.0,
        latitude_deg   = 10.0,
        dish_m         = 34.0,
        radar_range_km = 500_000.0,
    }
    gs_east := sim.Ground_Station{
        name           = "POS-EAST",
        longitude_deg  = 60.0,
        latitude_deg   = 10.0,
        dish_m         = 34.0,
        radar_range_km = 500_000.0,
    }

    pos_west := sim.ground_station_helio_pos(gs_west, now_s)
    pos_east := sim.ground_station_helio_pos(gs_east, now_s)

    r_earth := sim.SOLAR_BODIES[.Earth].radius_km
    testing.expect(t, math.abs(sim.v3_dist(pos_west, earth_pos) - r_earth) < 1e-6)
    testing.expect(t, math.abs(sim.v3_dist(pos_east, earth_pos) - r_earth) < 1e-6)

    // Verify Earth sidereal rotation moves the station across the globe after half a sidereal day.
    half_sidereal_s := i64(math.round(f64(sim.EARTH_SIDEREAL_DAY_S) * 0.5))
    earth_pos_half, _ := sim.body_heliocentric_state(.Earth, now_s + half_sidereal_s)
    pos_west_half := sim.ground_station_helio_pos(gs_west, now_s + half_sidereal_s)
    off_0 := sim.v3_sub(pos_west, earth_pos)
    off_half := sim.v3_sub(pos_west_half, earth_pos_half)
    testing.expect(t, sim.v3_dist(off_0, off_half) > 12_000.0)

    baseline := sim.v3_dist(pos_west, pos_east)
    testing.expect(t, baseline > 10_000.0)

    prior_sigma_km := 85.0
    spaced_fixes := [2]sim.Observer_Fix{
        {agency_id = "AGENCY-A", observer_pos_helio_km = pos_west, observed_s = now_s, angular_err_rad = 1e-5},
        {agency_id = "AGENCY-B", observer_pos_helio_km = pos_east, observed_s = now_s, angular_err_rad = 1e-5},
    }
    colocated_fixes := [2]sim.Observer_Fix{
        {agency_id = "AGENCY-A", observer_pos_helio_km = pos_west, observed_s = now_s, angular_err_rad = 1e-5},
        {agency_id = "AGENCY-B", observer_pos_helio_km = pos_west, observed_s = now_s, angular_err_rad = 1e-5},
    }

    // LEO target (~700 km altitude above Earth's equator)
    leo_tgt := sim.v3_add(earth_pos, {0.0, 7_100.0, 0.0})
    res_leo_spaced := sim.compute_triangulated_fix(spaced_fixes[:], leo_tgt, prior_sigma_km)
    res_leo_coloc  := sim.compute_triangulated_fix(colocated_fixes[:], leo_tgt, prior_sigma_km)

    testing.expect(t, res_leo_spaced.ok)
    testing.expect(t, res_leo_spaced.baseline_km > 10_000.0)
    testing.expect(t, res_leo_spaced.parallax_angle_deg > 45.0)
    testing.expect(t, res_leo_spaced.gdop < 2.0)
    testing.expect(t, res_leo_spaced.combined_sigma_km < 1.0)
    testing.expect(t, res_leo_spaced.combined_sigma_km < res_leo_coloc.combined_sigma_km * 0.05)
    testing.expect(t, res_leo_spaced.improvement_ratio > 50.0)
    testing.expect(t, res_leo_spaced.split_bonus_usd > 0)
    testing.expect_value(t, res_leo_spaced.contributors, 2)
    testing.expect_value(t, res_leo_coloc.split_bonus_usd, i64(0))
    testing.expect(t, res_leo_coloc.improvement_ratio <= 1.0001)

    // Cislunar target (~384,400 km from Earth, broadside along +X to the -60° / +60° Y-axis station chord)
    cislunar_tgt := sim.v3_add(earth_pos, {384_400.0, 0.0, 0.0})
    res_cis_spaced := sim.compute_triangulated_fix(spaced_fixes[:], cislunar_tgt, prior_sigma_km)
    res_cis_coloc  := sim.compute_triangulated_fix(colocated_fixes[:], cislunar_tgt, prior_sigma_km)

    testing.expect(t, res_cis_spaced.ok)
    testing.expect(t, res_cis_spaced.baseline_km > 10_000.0)
    testing.expect(t, res_cis_spaced.parallax_angle_deg > 1.0)
    testing.expect(t, res_cis_spaced.combined_sigma_km < res_cis_coloc.combined_sigma_km * 0.35)
    testing.expect(t, res_cis_spaced.improvement_ratio > 3.0)
}

@(test)
triangulation_earth_plus_mars_probe_collapses_main_belt_unid :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    u := sim.universe_seed(42, now_s, "POS-ALPHA")
    defer sim.universe_destroy(&u)

    // Find a Mars-orbit probe from the seeded universe
    mars_probe: sim.Space_Object
    found_probe := false
    for obj in u.objects {
        if obj.alive && obj.kind == .Player_Probe && obj.orbit.parent == .Mars {
            mars_probe = obj
            found_probe = true
            break
        }
    }
    testing.expect(t, found_probe)
    mars_probe_pos, _ := sim.kepler_heliocentric_state(mars_probe.orbit, now_s)

    gs_west := sim.Ground_Station{
        name           = "POS-ALPHA-W",
        longitude_deg  = -60.0,
        latitude_deg   = 10.0,
        dish_m         = 70.0,
        radar_range_km = 500_000_000.0,
    }
    gs_east := sim.Ground_Station{
        name           = "POS-ALPHA-E",
        longitude_deg  = 60.0,
        latitude_deg   = 10.0,
        dish_m         = 70.0,
        radar_range_km = 500_000_000.0,
    }
    pos_earth_w := sim.ground_station_helio_pos(gs_west, now_s)
    pos_earth_e := sim.ground_station_helio_pos(gs_east, now_s)

    // Find a Main Belt UNID asteroid well off the Earth-Mars chord
    unid_pos: sim.Vec3
    found_unid := false
    for obj in u.objects {
        if obj.alive && obj.kind == .Unidentified_Object && obj.true_kind == .Asteroid &&
           obj.orbit.parent == .Sun && obj.orbit.a_km >= 2.1 * sim.AU_KM && obj.orbit.a_km <= 3.3 * sim.AU_KM {
            p, _ := sim.kepler_heliocentric_state(obj.orbit, now_s)
            if math.abs(p.y) > 0.5 * sim.AU_KM {
                unid_pos = p
                found_unid = true
                break
            }
        }
    }
    testing.expect(t, found_unid)

    prior_sigma_km := 85.0
    earth_only_fixes := [2]sim.Observer_Fix{
        {agency_id = "POS-ALPHA", observer_pos_helio_km = pos_earth_w, observed_s = now_s, angular_err_rad = 1e-6},
        {agency_id = "RELAY-NET", observer_pos_helio_km = pos_earth_e, observed_s = now_s, angular_err_rad = 1e-6},
    }
    earth_mars_fixes := [2]sim.Observer_Fix{
        {agency_id = "POS-ALPHA",             observer_pos_helio_km = pos_earth_w,    observed_s = now_s, angular_err_rad = 1e-6},
        {agency_id = mars_probe.owner_agency, observer_pos_helio_km = mars_probe_pos, observed_s = now_s, angular_err_rad = 1e-6},
    }

    res_earth := sim.compute_triangulated_fix(earth_only_fixes[:], unid_pos, prior_sigma_km)
    res_mars  := sim.compute_triangulated_fix(earth_mars_fixes[:], unid_pos, prior_sigma_km)

    testing.expect(t, res_earth.ok && res_mars.ok)
    testing.expect(t, res_mars.baseline_km > 50_000_000.0)
    testing.expect(t, res_mars.parallax_angle_deg > 10.0)
    testing.expect(t, res_mars.gdop < res_earth.gdop * 0.01)
    testing.expect(t, res_mars.combined_sigma_km < res_earth.combined_sigma_km * 0.1)
    testing.expect(t, res_mars.improvement_ratio > 20.0)
    testing.expect(t, res_mars.split_bonus_usd > 0)
}

@(test)
triangulation_apply_updates_both_agencies_and_emits_event :: proc(t: ^testing.T) {
    now_s := sim.SOLAR_EPOCH
    u := sim.universe_seed(42, now_s, "POS-ALPHA")
    defer sim.universe_destroy(&u)

    mars_probe: sim.Space_Object
    found_probe := false
    for obj in u.objects {
        if obj.alive && obj.kind == .Player_Probe && obj.orbit.parent == .Mars && obj.owner_agency != "POS-ALPHA" {
            mars_probe = obj
            found_probe = true
            break
        }
    }
    testing.expect(t, found_probe)

    unid_id: u64 = 0
    unid_pos: sim.Vec3
    for obj in u.objects {
        if obj.alive && obj.kind == .Unidentified_Object && obj.true_kind == .Asteroid &&
           obj.orbit.parent == .Sun && obj.orbit.a_km >= 2.1 * sim.AU_KM && obj.orbit.a_km <= 3.3 * sim.AU_KM {
            p, _ := sim.kepler_heliocentric_state(obj.orbit, now_s)
            if math.abs(p.y) > 0.5 * sim.AU_KM {
                unid_id = obj.id
                unid_pos = p
                break
            }
        }
    }
    testing.expect(t, unid_id != 0)

    gs := sim.Ground_Station{
        name           = "POS-ALPHA-MAIN",
        longitude_deg  = -116.8,
        latitude_deg   = 35.4,
        dish_m         = 70.0,
        radar_range_km = 500_000_000.0,
    }
    obs_a := sim.ground_station_helio_pos(gs, now_s)
    obs_b, _ := sim.kepler_heliocentric_state(mars_probe.orbit, now_s)

    agency_a := "POS-ALPHA"
    agency_b := mars_probe.owner_agency
    // Ensure agency_a starts with a coarse UNID track (85 km)
    sim.universe_set_knowledge(&u, agency_a, sim.Catalog_Entry{
        object_id         = unid_id,
        level             = .Unidentified_Track,
        sigma_km          = 85.0,
        last_observed_s   = now_s - 3600,
        observation_count = 1,
        notes             = "initial_unid",
    })

    events_before := len(u.events)
    res := sim.apply_cooperative_triangulation(&u, agency_a, agency_b, obs_a, obs_b, unid_id, now_s)

    testing.expect(t, res.ok)
    testing.expect(t, res.baseline_km > 50_000_000.0)
    testing.expect(t, res.combined_sigma_km < 5.0)
    testing.expect(t, res.split_bonus_usd > 0)
    testing.expect_value(t, res.contributors, 2)

    ka := sim.universe_get_knowledge(&u, agency_a, unid_id)
    kb := sim.universe_get_knowledge(&u, agency_b, unid_id)

    testing.expect(t, math.abs(ka.sigma_km - res.combined_sigma_km) < 1e-9)
    testing.expect(t, math.abs(kb.sigma_km - res.combined_sigma_km) < 1e-9)
    testing.expect(t, ka.along_track_sigma_km > 0.0 && ka.cross_track_sigma_km > 0.0)
    testing.expect(t, kb.along_track_sigma_km > 0.0 && kb.cross_track_sigma_km > 0.0)
    testing.expect_value(t, ka.triangulation_baselines, 1)
    testing.expect_value(t, kb.triangulation_baselines, 1)
    testing.expect(t, ka.level >= .Orbit_Determined && ka.catalogued)
    testing.expect(t, kb.level >= .Orbit_Determined && kb.catalogued)

    testing.expect_value(t, len(u.events), events_before + 1)
    ev := u.events[len(u.events) - 1]
    testing.expect_value(t, ev.kind, sim.Emergent_Event_Kind.Triangulation_Lock)
    testing.expect_value(t, ev.object_id, unid_id)
    testing.expect_value(t, ev.occurred_s, now_s)

    // Invalid / < 2 fixes check
    bad_res := sim.compute_triangulated_fix(nil, {}, 85.0)
    testing.expect(t, !bad_res.ok)

    // Single-agency cooperation yields zero cooperative split bonus
    single_fixes := [2]sim.Observer_Fix{
        {agency_id = "POS-ALPHA", observer_pos_helio_km = obs_a, observed_s = now_s, angular_err_rad = 1e-6},
        {agency_id = "POS-ALPHA", observer_pos_helio_km = obs_b, observed_s = now_s, angular_err_rad = 1e-6},
    }
    single_res := sim.compute_triangulated_fix(single_fixes[:], unid_pos, 85.0)
    testing.expect(t, single_res.ok)
    testing.expect_value(t, single_res.contributors, 1)
    testing.expect_value(t, single_res.split_bonus_usd, i64(0))
}
