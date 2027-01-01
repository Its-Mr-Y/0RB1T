package orbit

import "core:math"
import "core:testing"
import "sim"

@(test)
uncertainty_neglected_asteroid_along_beats_cross_and_monotonic :: proc(t: ^testing.T) {
    t0 := sim.SOLAR_EPOCH
    ast := sim.Space_Object{
        id          = 1001,
        designation = "AST-TEST-1",
        kind        = .Asteroid,
        true_kind   = .Asteroid,
        orbit       = sim.Kepler_Elements{.Sun, 1.35 * sim.AU_KM, 0.22, 6.0 * sim.DEG2RAD, 0.5, 1.1, 0.4, t0},
        mass_kg     = 1.5e11,
        alive       = true,
    }

    entry := sim.Catalog_Entry{
        object_id         = ast.id,
        level             = .Orbit_Determined,
        sigma_km          = 120.0,
        last_observed_s   = t0,
        observation_count = 2,
        catalogued        = true,
    }

    // Initialize at t0 without elapsed time
    sim.propagate_catalog_uncertainty(&entry, ast, t0)
    along_0 := entry.along_track_sigma_km
    cross_0 := entry.cross_track_sigma_km
    sigma_0 := entry.sigma_km
    testing.expect(t, along_0 > 0.0 && cross_0 > 0.0)
    testing.expect(t, math.abs(sigma_0 - 120.0) < 1e-6)

    // Monotonic progression at day 1, 10, 30
    sim.propagate_catalog_uncertainty(&entry, ast, t0 + 1 * i64(sim.DAY_S))
    sigma_1 := entry.sigma_km
    testing.expect(t, sigma_1 > sigma_0)

    sim.propagate_catalog_uncertainty(&entry, ast, t0 + 10 * i64(sim.DAY_S))
    sigma_10 := entry.sigma_km
    testing.expect(t, sigma_10 > sigma_1)

    sim.propagate_catalog_uncertainty(&entry, ast, t0 + 30 * i64(sim.DAY_S))
    sigma_30 := entry.sigma_km
    along_30 := entry.along_track_sigma_km
    cross_30 := entry.cross_track_sigma_km
    testing.expect(t, sigma_30 > sigma_10)

    along_growth := along_30 - along_0
    cross_growth := cross_30 - cross_0
    testing.expect(t, along_growth > cross_growth * 5.0)
    testing.expect(t, along_30 > cross_30)

    // Idempotent at same timestamp
    sim.propagate_catalog_uncertainty(&entry, ast, t0 + 30 * i64(sim.DAY_S))
    testing.expect(t, math.abs(entry.sigma_km - sigma_30) < 1e-6)

    // Extreme time does not overflow or produce NaN, and stays bounded by half orbit circumference
    sim.propagate_catalog_uncertainty(&entry, ast, t0 + 200_000 * i64(sim.DAY_S))
    testing.expect(t, !math.is_nan(entry.sigma_km) && !math.is_inf(entry.sigma_km, 0))
    testing.expect(t, entry.along_track_sigma_km <= math.PI * ast.orbit.a_km)
}

@(test)
uncertainty_storm_drag_accelerates_leo_debris :: proc(t: ^testing.T) {
    t0 := sim.SOLAR_EPOCH
    debris := sim.Space_Object{
        id          = 2002,
        designation = "DEB-LEO-STORM",
        kind        = .Space_Debris,
        true_kind   = .Space_Debris,
        orbit       = sim.Kepler_Elements{.Earth, 6_860.0, 0.008, 51.6 * sim.DEG2RAD, 0.2, 0.8, 1.2, t0},
        mass_kg     = 45.0,
        area_m2     = 1.8,
        cd          = 2.2,
        is_tumbling = true,
        alive       = true,
    }

    quiet := sim.Catalog_Entry{
        object_id         = debris.id,
        level             = .Identified,
        sigma_km          = 3.5,
        last_observed_s   = t0,
        observation_count = 2,
        catalogued        = true,
    }
    storm := quiet

    dt_14d := t0 + 14 * i64(sim.DAY_S)
    sim.propagate_catalog_uncertainty(&quiet, debris, dt_14d, 1.0)
    sim.propagate_catalog_uncertainty(&storm, debris, dt_14d, 4.5)

    testing.expect(t, storm.along_track_sigma_km > quiet.along_track_sigma_km * 1.8)
    testing.expect(t, storm.sigma_km > quiet.sigma_km * 1.8)
}

@(test)
uncertainty_search_arc_9_points_spread_and_lost_flag :: proc(t: ^testing.T) {
    t0 := sim.SOLAR_EPOCH
    now := t0 + 60 * i64(sim.DAY_S)

    // Heliocentric asteroid case
    ast := sim.Space_Object{
        id          = 3001,
        designation = "AST-ARC-1",
        kind        = .Asteroid,
        true_kind   = .Asteroid,
        orbit       = sim.Kepler_Elements{.Sun, 1.8 * sim.AU_KM, 0.18, 9.5 * sim.DEG2RAD, 1.0, 0.4, 0.9, t0},
        alive       = true,
    }

    tight_entry := sim.Catalog_Entry{
        object_id            = ast.id,
        level                = .Identified,
        sigma_km             = 500.0,
        along_track_sigma_km = 450.0,
        cross_track_sigma_km = 120.0,
        last_observed_s      = now,
    }
    wide_entry := sim.Catalog_Entry{
        object_id            = ast.id,
        level                = .Unidentified_Track,
        sigma_km             = 45_000.0,
        along_track_sigma_km = 44_000.0,
        cross_track_sigma_km = 2_200.0,
        last_observed_s      = t0,
    }
    lost_helio_entry := sim.Catalog_Entry{
        object_id            = ast.id,
        level                = .Unidentified_Track,
        sigma_km             = 620_000.0,
        along_track_sigma_km = 610_000.0,
        cross_track_sigma_km = 30_000.0,
        last_observed_s      = t0,
    }

    arc_tight := sim.compute_search_arc(ast, tight_entry, now)
    arc_wide := sim.compute_search_arc(ast, wide_entry, now)
    arc_lost := sim.compute_search_arc(ast, lost_helio_entry, now)

    testing.expect_value(t, arc_tight.point_count, 9)
    testing.expect_value(t, arc_wide.point_count, 9)
    testing.expect_value(t, arc_lost.point_count, 9)

    for i in 0..<9 {
        p := arc_wide.points_helio[i]
        testing.expect(t, !math.is_nan(p.x) && !math.is_inf(p.x, 0))
        testing.expect(t, !math.is_nan(p.y) && !math.is_inf(p.y, 0))
        testing.expect(t, !math.is_nan(p.z) && !math.is_inf(p.z, 0))
    }

    spread_tight := sim.v3_dist(arc_tight.points_helio[0], arc_tight.points_helio[8])
    spread_wide := sim.v3_dist(arc_wide.points_helio[0], arc_wide.points_helio[8])

    testing.expect(t, arc_wide.arc_length_km > arc_tight.arc_length_km * 10.0)
    testing.expect(t, spread_wide > spread_tight * 10.0)
    testing.expect(t, !arc_tight.is_lost_track)
    testing.expect(t, !arc_wide.is_lost_track)
    testing.expect(t, arc_lost.is_lost_track)

    // Earth-orbit lost-track threshold (> 5,000 km)
    earth_deb := sim.Space_Object{
        id    = 3002,
        kind  = .Space_Debris,
        orbit = sim.Kepler_Elements{.Earth, 7_400.0, 0.01, 28.5 * sim.DEG2RAD, 0.0, 0.0, 0.5, t0},
        alive = true,
    }
    earth_lost := sim.Catalog_Entry{
        object_id            = earth_deb.id,
        along_track_sigma_km = 6_500.0,
        cross_track_sigma_km = 300.0,
        sigma_km             = 6_506.9,
    }
    arc_earth := sim.compute_search_arc(earth_deb, earth_lost, now)
    testing.expect_value(t, arc_earth.point_count, 9)
    testing.expect(t, arc_earth.is_lost_track)
}

@(test)
uncertainty_reacquisition_bounty_scales_with_staleness :: proc(t: ^testing.T) {
    fresh := sim.Catalog_Entry{
        object_id            = 1,
        level                = .Identified,
        sigma_km             = 1.0,
        along_track_sigma_km = 0.9,
        cross_track_sigma_km = 0.4,
        catalogued           = true,
    }
    stale := sim.Catalog_Entry{
        object_id            = 2,
        level                = .Orbit_Determined,
        sigma_km             = 1_200.0,
        along_track_sigma_km = 1_190.0,
        cross_track_sigma_km = 150.0,
        catalogued           = true,
    }
    lost := sim.Catalog_Entry{
        object_id            = 3,
        level                = .Unidentified_Track,
        sigma_km             = 60_000.0,
        along_track_sigma_km = 59_500.0,
        cross_track_sigma_km = 3_000.0,
        catalogued           = true,
    }

    b_fresh := sim.reacquisition_bounty_usd(fresh)
    b_stale := sim.reacquisition_bounty_usd(stale)
    b_lost := sim.reacquisition_bounty_usd(lost)

    testing.expect(t, b_fresh >= 0)
    testing.expect(t, b_stale > b_fresh)
    testing.expect(t, b_lost > b_stale)
}

@(test)
uncertainty_moons_and_owned_craft_stay_tight_and_universe_propagate_clean :: proc(t: ^testing.T) {
    u := sim.universe_seed(77, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)

    probe_id := spawn_test_probe(&u, "POS-ALPHA", "WREN-01", .Earth, 6_980.0, sim.SOLAR_EPOCH).id

    now := sim.SOLAR_EPOCH + 180 * i64(sim.DAY_S)
    sim.propagate_all_uncertainties(&u, "POS-ALPHA", now, 1.5)

    moon_ptr, ok_m := sim.universe_find_by_designation(&u, "Europa")
    testing.expect(t, ok_m)
    moon_k := sim.universe_get_knowledge(&u, "POS-ALPHA", moon_ptr.id)
    testing.expect(t, moon_k.sigma_km <= 3.0)

    probe_ptr, ok_p := sim.universe_find_object(&u, probe_id)
    testing.expect(t, ok_p)
    probe_k := sim.universe_get_knowledge(&u, "POS-ALPHA", probe_ptr.id)
    testing.expect(t, probe_k.sigma_km <= 6.0)

    ast_ptr, ok_a := sim.universe_find_by_designation(&u, "AST-0001")
    testing.expect(t, ok_a)
    ast_k := sim.universe_get_knowledge(&u, "POS-ALPHA", ast_ptr.id)
    testing.expect(t, ast_k.along_track_sigma_km > 1_000.0)
    testing.expect(t, ast_k.along_track_sigma_km > ast_k.cross_track_sigma_km)
}
