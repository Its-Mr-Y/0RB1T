package orbit

import "core:math"
import "core:testing"
import "sim"

@(test)
phys_conjunction_crossing_leo_cpa_no_tunneling :: proc(t: ^testing.T) {
    a_km :: 7_120.0
    e :: 0.001
    mu := sim.body_mu(.Earth)
    n := math.sqrt(mu / (a_km * a_km * a_km))

    // Case 1: Crossing at t = 0 (SOLAR_EPOCH) at ~15 km/s relative speed (i = 51.6 vs 128.4 deg)
    oa_t0 := sim.Kepler_Elements{.Earth, a_km, e, 51.6 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    ob_t0 := sim.Kepler_Elements{.Earth, a_km, e, 128.4 * sim.DEG2RAD, math.PI, math.PI, 0.0, sim.SOLAR_EPOCH}
    cpa_t0 := sim.find_continuous_cpa(oa_t0, ob_t0, sim.SOLAR_EPOCH, sim.SOLAR_EPOCH + 3600, 5.0, 5.0, 0.5, 0.5)
    testing.expect(t, cpa_t0.found)
    testing.expect(t, cpa_t0.tca_s == sim.SOLAR_EPOCH)
    testing.expect(t, cpa_t0.miss_km < 0.05)
    testing.expect(t, cpa_t0.rel_v_kms >= 10.0)
    testing.expect(t, cpa_t0.pc > 0.0)

    // Case 2: Crossing at t = SOLAR_EPOCH + 1800s over 1h window (ZERO tunneling!)
    m0_1800 := sim.wrap_two_pi(-n * 1800.0)
    oa_1800 := sim.Kepler_Elements{.Earth, a_km, e, 51.6 * sim.DEG2RAD, 0.0, 0.0, m0_1800, sim.SOLAR_EPOCH}
    ob_1800 := sim.Kepler_Elements{.Earth, a_km, e, 128.4 * sim.DEG2RAD, math.PI, math.PI, m0_1800, sim.SOLAR_EPOCH}
    cpa_1800 := sim.find_continuous_cpa(oa_1800, ob_1800, sim.SOLAR_EPOCH, sim.SOLAR_EPOCH + 3600, 5.0, 5.0, 0.5, 0.5)
    testing.expect(t, cpa_1800.found)
    testing.expect(t, math.abs(cpa_1800.tca_s - (sim.SOLAR_EPOCH + 1800)) <= 1)
    testing.expect(t, cpa_1800.miss_km < 0.05)
    testing.expect(t, cpa_1800.rel_v_kms >= 10.0)

    // Case 3: Sub-step crossing between 15s grid points (t = 1807.4s)
    m0_sub := sim.wrap_two_pi(-n * 1807.4)
    oa_sub := sim.Kepler_Elements{.Earth, a_km, e, 51.6 * sim.DEG2RAD, 0.0, 0.0, m0_sub, sim.SOLAR_EPOCH}
    ob_sub := sim.Kepler_Elements{.Earth, a_km, e, 128.4 * sim.DEG2RAD, math.PI, math.PI, m0_sub, sim.SOLAR_EPOCH}
    cpa_sub := sim.find_continuous_cpa(oa_sub, ob_sub, sim.SOLAR_EPOCH, sim.SOLAR_EPOCH + 3600, 5.0, 5.0, 0.5, 0.5)
    testing.expect(t, cpa_sub.found)
    testing.expect(t, math.abs(cpa_sub.tca_s - (sim.SOLAR_EPOCH + 1807)) <= 1)
    testing.expect(t, cpa_sub.miss_km < 0.05)
    testing.expect(t, cpa_sub.rel_v_kms >= 10.0)

    // Case 4: Multi-week span (14 days) via nodal phase alignment
    cpa_14d := sim.find_continuous_cpa(oa_1800, ob_1800, sim.SOLAR_EPOCH, sim.SOLAR_EPOCH + 14 * 86_400, 5.0, 5.0, 0.5, 0.5)
    testing.expect(t, cpa_14d.found)
    testing.expect(t, cpa_14d.miss_km < 0.05)
    testing.expect(t, math.abs(cpa_14d.tca_s - (sim.SOLAR_EPOCH + 1800)) <= 1)

    // Case 5: Fast radial-band rejection for disjoint shells (LEO vs GEO)
    ob_geo := sim.Kepler_Elements{.Earth, 42_164.0, 0.001, 0.1, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    cpa_geo := sim.find_continuous_cpa(oa_t0, ob_geo, sim.SOLAR_EPOCH, sim.SOLAR_EPOCH + 3600, 5.0, 5.0, 1.0, 1.0)
    testing.expect(t, !cpa_geo.found)
}

@(test)
phys_conjunction_pc_and_tracking_paradox :: proc(t: ^testing.T) {
    r_hb := 0.020 // 20 m combined hard-body radius

    // Close miss yields much higher Pc than far miss
    pc_close := sim.compute_collision_probability_pc(0.005, r_hb, 0.5)
    pc_far   := sim.compute_collision_probability_pc(5.0,   r_hb, 0.5)
    testing.expect(t, pc_close > 1e-4)
    testing.expect(t, pc_far < 1e-10)
    testing.expect(t, pc_close > pc_far * 1e6)

    // Astrodynamics paradox (false alarm cleared): miss = 3.0 km, sigma shrinks 10 km -> 0.2 km
    pc_coarse_fa  := sim.compute_collision_probability_pc(3.0, r_hb, 10.0)
    pc_refined_fa := sim.compute_collision_probability_pc(3.0, r_hb, 0.2)
    testing.expect(t, pc_coarse_fa > 0.0)
    testing.expect(t, pc_refined_fa < pc_coarse_fa * 1e-10)

    // Astrodynamics paradox (true collision escalation): miss = 0.005 km, sigma shrinks 10 km -> 0.04 km
    pc_coarse_hit  := sim.compute_collision_probability_pc(0.005, r_hb, 10.0)
    pc_refined_hit := sim.compute_collision_probability_pc(0.005, r_hb, 0.04)
    testing.expect(t, pc_refined_hit > 0.05)
    testing.expect(t, pc_refined_hit > pc_coarse_hit * 1000.0)

    // Tiny sigma boundary handling
    testing.expect(t, sim.compute_collision_probability_pc(0.01, r_hb, 1e-12) == 1.0)
    testing.expect(t, sim.compute_collision_probability_pc(0.05, r_hb, 1e-12) == 0.0)
}

@(test)
phys_conjunction_micro_debris_flux_and_wear :: proc(t: ^testing.T) {
    bands := sim.default_micro_debris_bands()
    snapshot := bands

    hits_750_before, loss_750_before := sim.sample_micro_debris_wear(bands, 750.0, 25.0, 60.0)
    hits_300_before, loss_300_before := sim.sample_micro_debris_wear(bands, 300.0, 25.0, 60.0)
    hits_geo_before, loss_geo_before := sim.sample_micro_debris_wear(bands, 35_786.0, 25.0, 60.0)

    sim.deposit_micro_debris_flux(&bands, 750.0, 2_500.0)

    // Band 2 (700..950 km) increased; all other altitude bins remain untouched
    testing.expect(t, bands[2].flux_per_m2_yr > snapshot[2].flux_per_m2_yr)
    testing.expect(t, bands[2].fragment_mass_kg >= 2_500.0)
    for i in 0..<8 {
        if i == 2 { continue }
        testing.expect(t, bands[i].flux_per_m2_yr == snapshot[i].flux_per_m2_yr)
        testing.expect(t, bands[i].fragment_mass_kg == snapshot[i].fragment_mass_kg)
    }

    hits_750_after, loss_750_after := sim.sample_micro_debris_wear(bands, 750.0, 25.0, 60.0)
    hits_300_after, loss_300_after := sim.sample_micro_debris_wear(bands, 300.0, 25.0, 60.0)
    hits_geo_after, loss_geo_after := sim.sample_micro_debris_wear(bands, 35_786.0, 25.0, 60.0)

    testing.expect(t, hits_750_after > hits_750_before)
    testing.expect(t, loss_750_after > loss_750_before)
    testing.expect(t, hits_300_after == hits_300_before && loss_300_after == loss_300_before)
    testing.expect(t, hits_geo_after == hits_geo_before && loss_geo_after == loss_geo_before)

    // Bounded Kessler flux check under extreme ejecta mass
    sim.deposit_micro_debris_flux(&bands, 750.0, 1e12)
    testing.expect(t, !math.is_nan(bands[2].flux_per_m2_yr) && !math.is_inf(bands[2].flux_per_m2_yr, 0))
    testing.expect(t, bands[2].flux_per_m2_yr <= 0.25)
}

@(test)
phys_conjunction_screen_earth_debris_and_assets :: proc(t: ^testing.T) {
    u := sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    es := sim.emergent_init()
    defer sim.emergent_destroy(&es)

    wren_ptr := spawn_test_probe(&u, "POS-ALPHA", "WREN-01", .Earth, 6_980.0, sim.SOLAR_EPOCH)
    wren_id := wren_ptr.id
    deb1, ok_d1 := sim.universe_find_by_designation(&u, "DEB-0001")
    sat1, ok_s1 := sim.universe_find_by_designation(&u, "SAT-0001")
    deb2, ok_d2 := sim.universe_find_by_designation(&u, "DEB-0002")
    wren, ok_w := sim.universe_find_object(&u, wren_id)
    testing.expect(t, ok_w && ok_d1 && ok_s1 && ok_d2)

    deb1_id := deb1.id
    sat1_id := sat1.id
    deb2_id := deb2.id

    // Put WREN-01 (probe) and DEB-0001 (debris) on an exact crossing collision at t = +1800s (alt ~749 km)
    mu := sim.body_mu(.Earth)
    a_hit :: 7_120.0
    n_hit := math.sqrt(mu / (a_hit * a_hit * a_hit))
    m0_hit := sim.wrap_two_pi(-n_hit * 1800.0)
    wren.orbit = sim.Kepler_Elements{.Earth, a_hit, 0.001, 51.6 * sim.DEG2RAD, 0.0, 0.0, m0_hit, sim.SOLAR_EPOCH}
    deb1.orbit = sim.Kepler_Elements{.Earth, a_hit, 0.001, 128.4 * sim.DEG2RAD, math.PI, math.PI, m0_hit, sim.SOLAR_EPOCH}
    deb1.mass_kg = 420.0

    // Put SAT-0001 and DEB-0002 on a ~2.5 km near-miss at t = +2400s (must warn, NOT instant-kill)
    a_sat :: 7_600.0
    a_deb :: 7_602.5
    n_sat := math.sqrt(mu / (a_sat * a_sat * a_sat))
    n_deb := math.sqrt(mu / (a_deb * a_deb * a_deb))
    sat1.orbit = sim.Kepler_Elements{.Earth, a_sat, 0.001, 51.6 * sim.DEG2RAD, 0.0, 0.0, sim.wrap_two_pi(-n_sat * 2400.0), sim.SOLAR_EPOCH}
    deb2.orbit = sim.Kepler_Elements{.Earth, a_deb, 0.001, 128.4 * sim.DEG2RAD, math.PI, math.PI, sim.wrap_two_pi(-n_deb * 2400.0), sim.SOLAR_EPOCH}

    flux_before := es.micro_debris_flux[2].flux_per_m2_yr
    warnings_added, impacts_detected := sim.screen_earth_conjunctions(&u, &es, sim.SOLAR_EPOCH, sim.SOLAR_EPOCH + 3600, "POS-ALPHA")

    testing.expect(t, impacts_detected >= 1)
    testing.expect(t, warnings_added >= 1)
    testing.expect(t, es.fragments_spawned >= 14)
    testing.expect(t, es.micro_debris_flux[2].flux_per_m2_yr > flux_before)

    wren_after, ok_wa := sim.universe_find_object(&u, wren_id)
    deb1_after, ok_da1 := sim.universe_find_object(&u, deb1_id)
    sat1_after, ok_sa1 := sim.universe_find_object(&u, sat1_id)
    deb2_after, ok_da2 := sim.universe_find_object(&u, deb2_id)
    testing.expect(t, ok_wa && ok_da1 && ok_sa1 && ok_da2)
    testing.expect(t, !wren_after.alive && !deb1_after.alive)
    testing.expect(t, sat1_after.alive && deb2_after.alive)

    found_near_miss_warn := false
    for w in es.warnings {
        if (w.obj_a == sat1_id && w.obj_b == deb2_id) || (w.obj_a == deb2_id && w.obj_b == sat1_id) {
            found_near_miss_warn = true
            testing.expect(t, w.miss_km > 1.5 && w.miss_km < 5.0)
            testing.expect(t, w.pc > 0.0)
            testing.expect(t, w.sigma_km > 0.0)
        }
    }
    testing.expect(t, found_near_miss_warn)
}
