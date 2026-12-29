package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
phys_timescales_classify_mission_tiers :: proc(t: ^testing.T) {
    leo_el := sim.Kepler_Elements{.Earth, 6_850.0, 0.002, 51.6 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    geo_el := sim.Kepler_Elements{.Earth, 42_164.0, 0.0005, 0.1 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    high_earth_el := sim.Kepler_Elements{.Earth, 185_000.0, 0.04, 14.0 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    luna_el := sim.Kepler_Elements{.Moon, 2_600.0, 0.01, 28.0 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    nea_el := sim.Kepler_Elements{.Sun, 1.18 * sim.AU_KM, 0.22, 5.0 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    mars_el := sim.Kepler_Elements{.Mars, 6_200.0, 0.01, 25.0 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    belt_el := sim.Kepler_Elements{.Sun, 2.65 * sim.AU_KM, 0.08, 9.0 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    jupiter_el := sim.Kepler_Elements{.Jupiter, 690_000.0, 0.005, 1.5 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
    trojan_el := sim.Kepler_Elements{.Sun, 5.20 * sim.AU_KM, 0.05, 12.0 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}

    testing.expect_value(t, sim.classify_mission_tier(leo_el), sim.Mission_Tier.LEO_Hours)
    testing.expect_value(t, sim.classify_mission_tier(geo_el), sim.Mission_Tier.LEO_Hours)
    testing.expect_value(t, sim.classify_mission_tier(high_earth_el), sim.Mission_Tier.Cislunar_Days)
    testing.expect_value(t, sim.classify_mission_tier(luna_el), sim.Mission_Tier.Cislunar_Days)
    testing.expect_value(t, sim.classify_mission_tier(nea_el), sim.Mission_Tier.NEA_Weeks)
    testing.expect_value(t, sim.classify_mission_tier(mars_el), sim.Mission_Tier.Interplanetary_Months)
    testing.expect_value(t, sim.classify_mission_tier(belt_el), sim.Mission_Tier.Interplanetary_Months)
    testing.expect_value(t, sim.classify_mission_tier(jupiter_el), sim.Mission_Tier.Outer_System_Years)
    testing.expect_value(t, sim.classify_mission_tier(trojan_el), sim.Mission_Tier.Outer_System_Years)

    prev_hours := 0.0
    for tier in sim.Mission_Tier {
        testing.expect(t, len(sim.mission_tier_label(tier)) > 0)
        h := sim.typical_mission_hours(tier)
        testing.expect(t, h > prev_hours)
        prev_hours = h
    }
}

@(test)
phys_timescales_clock_policy_guards :: proc(t: ^testing.T) {
    step_12h := i64(12 * 3600)

    mp_fwd := sim.validate_clock_step(.Multiplayer_Realtime, step_12h)
    testing.expect(t, !mp_fwd.allowed)
    testing.expect_value(t, mp_fwd.effective_step_s, i64(0))
    testing.expect(t, len(mp_fwd.reason) > 0)

    mp_back := sim.validate_clock_step(.Multiplayer_Realtime, -step_12h)
    testing.expect(t, !mp_back.allowed)
    testing.expect_value(t, mp_back.effective_step_s, i64(0))

    solo_fwd := sim.validate_clock_step(.Solo_Sandbox, step_12h)
    testing.expect(t, solo_fwd.allowed)
    testing.expect_value(t, solo_fwd.effective_step_s, step_12h)

    solo_back := sim.validate_clock_step(.Solo_Sandbox, -step_12h)
    testing.expect(t, !solo_back.allowed)
    testing.expect_value(t, solo_back.effective_step_s, i64(0))

    reh_fwd := sim.validate_clock_step(.Rehearsal_Preview, step_12h)
    testing.expect(t, reh_fwd.allowed)
    testing.expect_value(t, reh_fwd.effective_step_s, step_12h)

    reh_back := sim.validate_clock_step(.Rehearsal_Preview, -step_12h)
    testing.expect(t, reh_back.allowed)
    testing.expect_value(t, reh_back.effective_step_s, -step_12h)
}

@(test)
phys_timescales_strict_physical_presence_and_leo_tug :: proc(t: ^testing.T) {
    u := sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)

    ag := sim.agency_init("NEW-AGENCY", "New Frontier Orbital", 50_000_000)
    defer sim.agency_destroy(&ag)

    now_s := sim.SOLAR_EPOCH

    // 1. Earth LEO target without local craft -> allowed via commercial LEO tug
    leo_target := sim.Space_Object{
        id    = 90_001,
        kind  = .Space_Debris,
        orbit = sim.Kepler_Elements{.Earth, 7_150.0, 0.002, 51.6 * sim.DEG2RAD, 0.0, 0.0, 0.0, now_s},
        alive = true,
    }
    leo_chk := sim.check_physical_operation_access(&u, ag.id, leo_target, now_s)
    testing.expect(t, leo_chk.allowed)
    testing.expect(t, leo_chk.via_leo_tug)
    testing.expect(t, leo_chk.tug_fee_usd > 0)
    testing.expect_value(t, leo_chk.craft_id, u64(0))

    // 2. Launch a craft into LEO (6,820 km); verify GEO target is STILL rejected (no tug beyond LEO!)
    bp := sim.Spacecraft_Blueprint{
        name          = "BELT-MINER-1",
        bus           = .Mining_Rig_Bus,
        propulsion    = .Hall_Ion_Drive,
        propellant_kg = 1_800.0,
        instruments   = {.Optical_Imager, .Mining_Drill, .Mass_Spectrometer},
        launcher      = .Medium_GTO_Rocket,
    }
    probe_id, _, ok_launch, _ := sim.agency_launch_spacecraft(&u, &ag, bp, .Sun, now_s)
    testing.expect(t, ok_launch)

    geo_target := sim.Space_Object{
        id    = 90_002,
        kind  = .Artificial_Satellite,
        orbit = sim.Kepler_Elements{.Earth, 42_164.0, 0.0004, 0.1 * sim.DEG2RAD, 0.0, 0.0, 0.0, now_s},
        alive = true,
    }
    geo_chk := sim.check_physical_operation_access(&u, ag.id, geo_target, now_s)
    testing.expect(t, !geo_chk.allowed)
    testing.expect(t, !geo_chk.via_leo_tug)
    testing.expect_value(t, geo_chk.tug_fee_usd, i64(0))

    // 3. Mars target with no local craft -> rejected (NO magic contractor dispatch)
    mars_target := sim.Space_Object{
        id    = 90_003,
        kind  = .Artificial_Satellite,
        orbit = sim.Kepler_Elements{.Mars, 6_200.0, 0.01, 24.0 * sim.DEG2RAD, 0.0, 0.0, 0.0, now_s},
        alive = true,
    }
    mars_chk := sim.check_physical_operation_access(&u, ag.id, mars_target, now_s)
    testing.expect(t, !mars_chk.allowed)
    testing.expect(t, !mars_chk.via_leo_tug)
    testing.expect_value(t, mars_chk.tug_fee_usd, i64(0))

    // 4. Main Belt asteroid with no local craft nearby -> rejected
    belt_target := sim.Space_Object{
        id    = 90_004,
        kind  = .Asteroid,
        orbit = sim.Kepler_Elements{.Sun, 2.75 * sim.AU_KM, 0.06, 8.0 * sim.DEG2RAD, 0.4, 0.2, 1.1, now_s},
        alive = true,
    }
    belt_chk_far := sim.check_physical_operation_access(&u, ag.id, belt_target, now_s)
    testing.expect(t, !belt_chk_far.allowed)
    testing.expect(t, !belt_chk_far.via_leo_tug)

    // Place owned probe on the opposite side of the Sun in the same shell -> still rejected!
    probe, ok_probe := sim.universe_find_object(&u, probe_id)
    testing.expect(t, ok_probe)
    probe.instruments = bp.instruments
    probe.orbit = belt_target.orbit
    probe.orbit.m0_rad = belt_target.orbit.m0_rad + math.PI
    opp_chk := sim.check_physical_operation_access(&u, ag.id, belt_target, now_s)
    testing.expect(t, !opp_chk.allowed)

    // 5. Position owned probe nearby the Main Belt asteroid -> allowed with zero tug fee!
    probe.orbit = belt_target.orbit
    probe.orbit.a_km += 250.0
    probe.orbit.m0_rad = belt_target.orbit.m0_rad + 0.001
    belt_chk_near := sim.check_physical_operation_access(&u, ag.id, belt_target, now_s, .Mining_Drill, true)
    testing.expect(t, belt_chk_near.allowed)
    testing.expect(t, !belt_chk_near.via_leo_tug)
    testing.expect_value(t, belt_chk_near.tug_fee_usd, i64(0))
    testing.expect_value(t, belt_chk_near.craft_id, probe_id)

    // Instrument mismatch rejects even when nearby; safe mode also rejects
    no_arm := sim.check_physical_operation_access(&u, ag.id, belt_target, now_s, .Servicing_Arm, true)
    testing.expect(t, !no_arm.allowed)

    probe.in_safe_mode = true
    safe_chk := sim.check_physical_operation_access(&u, ag.id, belt_target, now_s)
    testing.expect(t, !safe_chk.allowed)
}

@(test)
phys_timescales_first_week_mission_arc_zero_leaks :: proc(t: ^testing.T) {
    u := sim.universe_seed(77, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)

    ag := sim.agency_init("POS-ALPHA", "Meridian Orbital", 12_000_000)
    defer sim.agency_destroy(&ag)

    added := sim.ensure_first_week_mission_arc(&u, &ag)
    testing.expect(t, added >= 3)
    testing.expect(t, len(ag.contracts) >= 4)

    fast_cnt := 0
    has_leo := false
    has_cislunar := false
    has_nea := false
    has_interplanetary := false

    for c in ag.contracts {
        testing.expect(t, len(c.client) > 0)
        testing.expect(t, len(c.title) > 0)
        testing.expect(t, len(c.brief) > 0)
        testing.expect(t, c.reward_usd > 0)

        switch c.tier {
        case .LEO_Hours:
            fast_cnt += 1
            has_leo = true
        case .Cislunar_Days:
            fast_cnt += 1
            has_cislunar = true
        case .NEA_Weeks:
            has_nea = true
        case .Interplanetary_Months:
            has_interplanetary = true
        case .Outer_System_Years:
        }
    }

    testing.expect(t, fast_cnt >= 2)
    testing.expect(t, has_leo)
    testing.expect(t, has_cislunar)
    testing.expect(t, has_nea)
    testing.expect(t, has_interplanetary)

    // Idempotent on subsequent calls
    added_again := sim.ensure_first_week_mission_arc(&u, &ag)
    testing.expect_value(t, added_again, 0)
}
