package telemetry

import "core:math"
import "core:testing"
import "sim"

@(test)
phys_logistics_ceres_vs_earth_haul :: proc(t: ^testing.T) {
	u := sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA")
	defer sim.universe_destroy(&u)

	ceres_stn, ok_c := sim.universe_find_by_designation(&u, "STN-CERES-REFIN")
	earth_stn, ok_e := sim.universe_find_by_designation(&u, "STN-ORBITAL-1")
	testing.expect(t, ok_c && ok_e)

	// Co-orbital Main Belt asteroid near Ceres (~0.002 rad ahead in phase)
	ceres_orbit := sim.SOLAR_BODIES[.Ceres].orbit
	belt_ast := sim.Space_Object{
		id               = 900_001,
		designation      = "AST-BELT-COORB",
		kind             = .Asteroid,
		true_kind        = .Asteroid,
		orbit            = sim.Kepler_Elements{
			parent   = .Sun,
			a_km     = ceres_orbit.a_km + 25_000.0,
			e        = ceres_orbit.e,
			i_rad    = ceres_orbit.i_rad,
			lan_rad  = ceres_orbit.lan_rad,
			argp_rad = ceres_orbit.argp_rad,
			m0_rad   = ceres_orbit.m0_rad + 0.0002,
			epoch_s  = sim.SOLAR_EPOCH,
		},
		assay            = sim.Material_Assay{platinum_ppm = 120.0, iron_pct = 40.0, water_ice_pct = 25.0},
		ore_remaining_kg = 500_000.0,
		alive            = true,
	}

	rig := sim.Space_Object{
		id                = 900_002,
		designation       = "RIG-ION-HAULER",
		kind              = .Player_Probe,
		true_kind         = .Player_Probe,
		orbit             = ceres_stn.orbit,
		propulsion        = .Hall_Ion_Drive,
		dry_mass_kg       = 2_000.0,
		propellant_kg     = 3_000.0,
		propellant_cap_kg = 3_000.0,
		mass_kg           = 5_000.0,
		cargo_cap_kg      = 4_000.0,
		dv_budget_ms      = sim.tsiolkovsky_dv_ms(2_800.0, 5_000.0, 2_000.0),
		alive             = true,
	}

	ceres_plan := sim.plan_physical_mining_haul(rig, belt_ast, ceres_stn^, sim.SOLAR_EPOCH)
	earth_plan := sim.plan_physical_mining_haul(rig, belt_ast, earth_stn^, sim.SOLAR_EPOCH)

	testing.expect(t, ceres_plan.viable)
	testing.expect(t, ceres_plan.roundtrip_s > 0 && earth_plan.roundtrip_s > 0)
	testing.expect(t, ceres_plan.roundtrip_s * 10 < earth_plan.roundtrip_s)
	testing.expect(t, ceres_plan.roundtrip_dv_ms * 5.0 < earth_plan.roundtrip_dv_ms)
	testing.expect(t, earth_plan.roundtrip_s > 60 * 86_400)
	testing.expect(t, ceres_plan.propellant_needed_kg > 0.0)
	testing.expect(t, ceres_plan.ice_kg_per_trip > 0.0 && ceres_plan.ore_kg_per_trip > 0.0)
	testing.expect(t, math.abs(ceres_plan.ice_kg_per_trip / (ceres_plan.ice_kg_per_trip + ceres_plan.ore_kg_per_trip) - 0.25) < 1e-6)

	// Under-fueled chemical probe cannot complete even the Ceres haul
	weak_probe := sim.Space_Object{
		id                = 900_003,
		kind              = .Player_Probe,
		propulsion        = .Hydrazine_RCS,
		dry_mass_kg       = 1_500.0,
		propellant_kg     = 40.0,
		propellant_cap_kg = 1_000.0,
		mass_kg           = 1_540.0,
		dv_budget_ms      = sim.tsiolkovsky_dv_ms(230.0, 1_540.0, 1_500.0),
		alive             = true,
	}
	weak_plan := sim.plan_physical_mining_haul(weak_probe, belt_ast, ceres_stn^, sim.SOLAR_EPOCH)
	testing.expect(t, !weak_plan.viable)

	// Captured Earth-orbit asteroid -> LEO station takes 1-4 days
	captured_ast := sim.Space_Object{
		id               = 900_004,
		kind             = .Asteroid,
		orbit            = sim.Kepler_Elements{.Earth, 12_000.0, 0.01, 28.5 * sim.DEG2RAD, 0.0, 0.0, 0.4, sim.SOLAR_EPOCH},
		assay            = sim.Material_Assay{platinum_ppm = 90.0, iron_pct = 50.0, water_ice_pct = 10.0},
		ore_remaining_kg = 80_000.0,
		alive            = true,
	}
	leo_plan := sim.plan_physical_mining_haul(rig, captured_ast, earth_stn^, sim.SOLAR_EPOCH)
	testing.expect(t, leo_plan.viable)
	testing.expect(t, leo_plan.roundtrip_s >= 86_400 && leo_plan.roundtrip_s <= 4 * 86_400)
}

@(test)
phys_isru_mass_conservation_and_gating :: proc(t: ^testing.T) {
	// Missing refinery -> 0 propellant produced
	no_ref := sim.Space_Object{
		orbit = sim.Kepler_Elements{.Ceres, 1_200.0, 0.001, 0.1, 0, 0, 0, sim.SOLAR_EPOCH},
		modules = sim.Station_Modules{
			refinery           = 0,
			solar_array        = 4,
			fuel_depot         = 1,
			water_ice_stock_kg = 2_000.0,
		},
	}
	r0 := sim.process_station_isru(&no_ref, 86_400.0)
	testing.expect(t, r0.ice_consumed_kg == 0.0 && r0.propellant_produced_kg == 0.0)
	testing.expect(t, no_ref.modules.water_ice_stock_kg == 2_000.0)

	// Zero ice stock -> 0 propellant produced
	no_ice := sim.Space_Object{
		orbit = sim.Kepler_Elements{.Ceres, 1_200.0, 0.001, 0.1, 0, 0, 0, sim.SOLAR_EPOCH},
		modules = sim.Station_Modules{
			refinery           = 2,
			solar_array        = 4,
			fuel_depot         = 1,
			water_ice_stock_kg = 0.0,
		},
	}
	r1 := sim.process_station_isru(&no_ice, 86_400.0)
	testing.expect(t, r1.ice_consumed_kg == 0.0 && r1.propellant_produced_kg == 0.0)

	// Active ISRU station strictly conserves mass (<= 1.0x ice consumed, ~0.85 yield)
	stn := sim.Space_Object{
		orbit   = sim.Kepler_Elements{.Earth, 6_791.0, 0.001, 0.5, 0, 0, 0, sim.SOLAR_EPOCH},
		mass_kg = 420_000.0,
		modules = sim.Station_Modules{
			refinery           = 1,
			solar_array        = 4,
			fuel_depot         = 1,
			water_ice_stock_kg = 2_000.0,
		},
	}
	r2 := sim.process_station_isru(&stn, 86_400.0)
	testing.expect(t, r2.ice_consumed_kg > 0.0)
	testing.expect(t, r2.propellant_produced_kg > 0.0)
	testing.expect(t, r2.propellant_produced_kg <= r2.ice_consumed_kg)
	testing.expect(t, math.abs(r2.propellant_produced_kg - r2.ice_consumed_kg * 0.85) < 1e-6)
	testing.expect(t, r2.power_used_kwh > 0.0)
	testing.expect(t, math.abs(r2.depot_level_kg - stn.modules.propellant_depot_kg) < 1e-9)
	testing.expect(t, math.abs(stn.modules.water_ice_stock_kg - (2_000.0 - r2.ice_consumed_kg)) < 1e-6)

	// Depot storage cap respected (1 fuel_depot module = 50,000 kg cap)
	stn.modules.propellant_depot_kg = 49_950.0
	stn.modules.water_ice_stock_kg = 1_000.0
	r3 := sim.process_station_isru(&stn, 10 * 86_400.0)
	testing.expect(t, r3.propellant_produced_kg <= 50.0 + 1e-6)
	testing.expect(t, stn.modules.propellant_depot_kg <= 50_000.0 + 1e-6)
	testing.expect(t, r3.propellant_produced_kg <= r3.ice_consumed_kg)
}

@(test)
phys_refuel_craft_proximity_tsiolkovsky_and_fees :: proc(t: ^testing.T) {
	leo_stn := sim.Space_Object{
		id           = 10,
		designation  = "STN-ORBITAL-1",
		kind         = .Space_Station,
		owner_agency = "BELT-SYNDICATE",
		orbit        = sim.Kepler_Elements{.Earth, 6_791.0, 0.001, 28.5 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH},
		modules      = sim.Station_Modules{fuel_depot = 1, propellant_depot_kg = 10_000.0},
		alive        = true,
	}

	// Reject cross-system refueling (Mars probe at Earth station)
	mars_probe := sim.Space_Object{
		id                = 11,
		kind              = .Player_Probe,
		owner_agency      = "POS-ALPHA",
		orbit             = sim.Kepler_Elements{.Mars, 6_200.0, 0.01, 28.5 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH},
		propulsion        = .Biprop_Hypergolic,
		dry_mass_kg       = 1_000.0,
		propellant_kg     = 100.0,
		propellant_cap_kg = 1_500.0,
		mass_kg           = 1_100.0,
		alive             = true,
	}
	res_mars := sim.refuel_craft_at_station(&mars_probe, &leo_stn, sim.SOLAR_EPOCH)
	testing.expect(t, !res_mars.ok)
	testing.expect(t, leo_stn.modules.propellant_depot_kg == 10_000.0)

	// Reject wrong orbital band around same parent (GEO probe at LEO station)
	geo_probe := mars_probe
	geo_probe.orbit = sim.Kepler_Elements{.Earth, 42_164.0, 0.001, 28.5 * sim.DEG2RAD, 0.0, 0.0, 0.0, sim.SOLAR_EPOCH}
	res_geo := sim.refuel_craft_at_station(&geo_probe, &leo_stn, sim.SOLAR_EPOCH)
	testing.expect(t, !res_geo.ok)
	testing.expect(t, leo_stn.modules.propellant_depot_kg == 10_000.0)

	// Valid LEO refueling from foreign agency transfers mass, updates dv via Tsiolkovsky, charges fee
	leo_probe := sim.Space_Object{
		id                = 12,
		designation       = "WREN-01",
		kind              = .Player_Probe,
		owner_agency      = "POS-ALPHA",
		orbit             = sim.Kepler_Elements{.Earth, 6_820.0, 0.002, 28.5 * sim.DEG2RAD, 0.0, 0.0, 0.2, sim.SOLAR_EPOCH},
		propulsion        = .Biprop_Hypergolic,
		dry_mass_kg       = 1_200.0,
		propellant_kg     = 200.0,
		propellant_cap_kg = 1_800.0,
		mass_kg           = 1_400.0,
		dv_budget_ms      = sim.tsiolkovsky_dv_ms(320.0, 1_400.0, 1_200.0),
		alive             = true,
	}
	dv_before := leo_probe.dv_budget_ms
	res_leo := sim.refuel_craft_at_station(&leo_probe, &leo_stn, sim.SOLAR_EPOCH)
	testing.expect(t, res_leo.ok)
	testing.expect(t, math.abs(res_leo.kg_transferred - 1_600.0) < 1e-6)
	testing.expect(t, math.abs(leo_probe.propellant_kg - 1_800.0) < 1e-6)
	testing.expect(t, math.abs(leo_probe.mass_kg - 3_000.0) < 1e-6)
	testing.expect(t, math.abs(leo_stn.modules.propellant_depot_kg - 8_400.0) < 1e-6)
	expected_dv := sim.tsiolkovsky_dv_ms(320.0, 3_000.0, 1_200.0)
	testing.expect(t, leo_probe.dv_budget_ms > dv_before)
	testing.expect(t, math.abs(leo_probe.dv_budget_ms - expected_dv) < 1e-6)
	testing.expect(t, math.abs(res_leo.dv_gained_ms - (expected_dv - dv_before)) < 1e-6)
	testing.expect(t, res_leo.cost_usd > 0)

	// Same-agency refueling is free
	own_probe := sim.Space_Object{
		id                = 13,
		kind              = .Player_Probe,
		owner_agency      = "BELT-SYNDICATE",
		orbit             = sim.Kepler_Elements{.Earth, 6_800.0, 0.001, 28.5 * sim.DEG2RAD, 0.0, 0.0, 0.1, sim.SOLAR_EPOCH},
		propulsion        = .Biprop_Hypergolic,
		dry_mass_kg       = 1_000.0,
		propellant_kg     = 0.0,
		propellant_cap_kg = 500.0,
		mass_kg           = 1_000.0,
		alive             = true,
	}
	res_own := sim.refuel_craft_at_station(&own_probe, &leo_stn, sim.SOLAR_EPOCH)
	testing.expect(t, res_own.ok)
	testing.expect(t, res_own.cost_usd == 0)
	testing.expect(t, math.abs(res_own.kg_transferred - 500.0) < 1e-6)
	testing.expect(t, math.abs(leo_stn.modules.propellant_depot_kg - 7_900.0) < 1e-6)
}
