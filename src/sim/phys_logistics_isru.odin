package sim

import "core:fmt"
import "core:math"

@(private="file")
ISRU_RECOVERY_EFFICIENCY :: 0.85 // ~0.85 kg usable LH2/LOX propellant per 1.0 kg raw water ice

@(private="file")
ISRU_KWH_PER_KG_ICE :: 6.5 // Melting, electrolysis & cryogenic liquefaction energy per kg water ice

@(private="file")
REFINERY_ICE_CAP_KG_S :: 18.0 / 3600.0 // Max 18 kg/hr raw ice throughput per refinery module

@(private="file")
SOLAR_MODULE_KW_1AU :: 40.0 // 40 kW per station solar_array module at 1 AU

@(private="file")
DEPOT_CAP_PER_MODULE_KG :: 50_000.0 // 50 metric tons propellant storage per fuel_depot module

@(private="file")
DEPOT_FUEL_PRICE_USD_PER_KG :: 180.0 // Commercial propellant tariff for foreign-agency refueling

Haul_Route_Plan :: struct {
	roundtrip_s:          i64,
	roundtrip_dv_ms:      f64,
	propellant_needed_kg: f64,
	max_cargo_kg:         f64,
	ore_kg_per_trip:      f64,
	ice_kg_per_trip:      f64,
	net_value_usd:        i64,
	viable:               bool,
	note:                 string,
}

ISRU_Process_Result :: struct {
	ice_consumed_kg:        f64,
	propellant_produced_kg: f64,
	power_used_kwh:         f64,
	depot_level_kg:         f64,
}

Refuel_Result :: struct {
	ok:             bool,
	kg_transferred: f64,
	dv_gained_ms:   f64,
	cost_usd:       i64,
	summary:        string,
}

// Plans a physically realistic asteroid-to-station mining haul route at `now_s`.
// Computes real orbital transfer duration and delta-v, accounts for loaded outbound
// vs. empty return mass via the Tsiolkovsky rocket equation, and splits yield into
// metallic ore and water ice for orbital ISRU propellant production.
plan_physical_mining_haul :: proc(probe, asteroid, station: Space_Object, now_s: i64) -> Haul_Route_Plan {
	one_way_s, one_way_dv_ms, ok_route := compute_leg_transfer(asteroid, station, now_s)
	if !ok_route || one_way_s <= 0.0 || math.is_nan(one_way_dv_ms) || math.is_inf(one_way_dv_ms, 0) {
		return Haul_Route_Plan{
			viable = false,
			note   = "Invalid or unbound orbital trajectory for haul route.",
		}
	}

	dwell_s := one_way_s < 14.0 * DAY_S ? 24.0 * 3600.0 : 48.0 * 3600.0
	roundtrip_s := i64(math.round(2.0 * one_way_s + dwell_s))
	roundtrip_dv_ms := 2.0 * one_way_dv_ms

	dry_kg, prop_kg, avail_dv_ms, isp_s, cargo_cap := probe_mass_and_prop_profile(probe)
	ve := isp_s * G0_M_S2
	if dry_kg <= 0.0 || ve <= 0.0 {
		return Haul_Route_Plan{
			roundtrip_s     = roundtrip_s,
			roundtrip_dv_ms = roundtrip_dv_ms,
			viable          = false,
			note            = "Probe lacks valid dry mass or propulsion parameters.",
		}
	}

	// Tsiolkovsky rocket equation for loaded outbound (asteroid -> station) + empty return (station -> asteroid):
	// prop_empty  = dry_kg * (exp(dv_leg / ve) - 1)
	// prop_loaded = (dry_kg + cargo + prop_empty) * (exp(dv_leg / ve) - 1)
	// prop_total  = dry_kg * (exp(roundtrip_dv / ve) - 1) + cargo * (exp(dv_leg / ve) - 1)
	dv_leg := one_way_dv_ms
	exp_rt := math.exp(min(roundtrip_dv_ms / ve, 40.0))
	exp_leg := math.exp(min(dv_leg / ve, 20.0))
	k_leg := exp_leg - 1.0
	prop_empty_trip := dry_kg * (exp_rt - 1.0)

	if avail_dv_ms + 1e-6 < roundtrip_dv_ms || prop_kg <= 0.0 || prop_kg + 1e-6 < prop_empty_trip {
		return Haul_Route_Plan{
			roundtrip_s          = roundtrip_s,
			roundtrip_dv_ms      = roundtrip_dv_ms,
			propellant_needed_kg = prop_empty_trip,
			viable               = false,
			note                 = "Insufficient delta-v or propellant for round-trip haul.",
		}
	}

	if asteroid.ore_remaining_kg <= 0.5 {
		return Haul_Route_Plan{
			roundtrip_s          = roundtrip_s,
			roundtrip_dv_ms      = roundtrip_dv_ms,
			propellant_needed_kg = prop_empty_trip,
			viable               = false,
			note                 = "Target asteroid ore vein is depleted.",
		}
	}

	max_cargo_by_prop := k_leg > 1e-12 ? max(0.0, (prop_kg - prop_empty_trip) / k_leg) : cargo_cap
	max_cargo_kg := min(cargo_cap, max_cargo_by_prop)
	delivered_kg := min(max_cargo_kg, max(0.0, asteroid.ore_remaining_kg))

	if delivered_kg < 1.0 {
		return Haul_Route_Plan{
			roundtrip_s          = roundtrip_s,
			roundtrip_dv_ms      = roundtrip_dv_ms,
			propellant_needed_kg = prop_empty_trip,
			max_cargo_kg         = max_cargo_kg,
			viable               = false,
			note                 = "Propellant margin too small to haul viable cargo mass.",
		}
	}

	prop_needed := prop_empty_trip + delivered_kg * k_leg
	ice_frac := clamp(asteroid.assay.water_ice_pct / 100.0, 0.0, 1.0)
	ice_kg := delivered_kg * ice_frac
	ore_kg := delivered_kg * (1.0 - ice_frac)

	ref_mult := station.modules.refinery > 0 ? 1.25 : 1.0
	ore_val := ore_kg * (14.0 + asteroid.assay.platinum_ppm * 1.2 + asteroid.assay.iron_pct * 0.25) * ref_mult
	ice_val := ice_kg * 180.0
	prop_cost := prop_needed * 120.0
	ops_cost := (f64(roundtrip_s) / DAY_S) * 500.0
	net_val := i64(math.round(ore_val + ice_val - prop_cost - ops_cost))

	return Haul_Route_Plan{
		roundtrip_s          = roundtrip_s,
		roundtrip_dv_ms      = roundtrip_dv_ms,
		propellant_needed_kg = prop_needed,
		max_cargo_kg         = max_cargo_kg,
		ore_kg_per_trip      = ore_kg,
		ice_kg_per_trip      = ice_kg,
		net_value_usd        = net_val,
		viable               = true,
		note                 = "Viable physical mining haul route.",
	}
}

// Processes raw water ice stored on `station` into LH2/LOX propellant via electrolysis.
// Strictly conserves mass (~0.85 kg propellant per 1.0 kg raw water ice) and caps at fuel_depot capacity.
process_station_isru :: proc(station: ^Space_Object, dt_s: f64) -> ISRU_Process_Result {
	if station == nil {
		return ISRU_Process_Result{}
	}
	if dt_s <= 0.0 || station.modules.refinery <= 0 || station.modules.water_ice_stock_kg <= 0.0 || station.modules.fuel_depot <= 0 {
		return ISRU_Process_Result{
			depot_level_kg = station.modules.propellant_depot_kg,
		}
	}

	depot_cap_kg := f64(station.modules.fuel_depot) * DEPOT_CAP_PER_MODULE_KG
	free_depot_kg := max(0.0, depot_cap_kg - station.modules.propellant_depot_kg)
	if free_depot_kg <= 0.0 {
		return ISRU_Process_Result{
			depot_level_kg = station.modules.propellant_depot_kg,
		}
	}

	power_kw := station_isru_power_kw(station^)
	if power_kw <= 0.0 {
		return ISRU_Process_Result{
			depot_level_kg = station.modules.propellant_depot_kg,
		}
	}

	refinery_rate_kg_s := f64(station.modules.refinery) * REFINERY_ICE_CAP_KG_S
	power_rate_kg_s := power_kw / (ISRU_KWH_PER_KG_ICE * 3600.0)
	ice_rate_kg_s := min(refinery_rate_kg_s, power_rate_kg_s)

	max_ice_by_rate := ice_rate_kg_s * dt_s
	max_ice_by_depot := free_depot_kg / ISRU_RECOVERY_EFFICIENCY
	ice_consumed := clamp(min(station.modules.water_ice_stock_kg, min(max_ice_by_rate, max_ice_by_depot)), 0.0, station.modules.water_ice_stock_kg)
	prop_produced := min(ice_consumed, min(free_depot_kg, ice_consumed * ISRU_RECOVERY_EFFICIENCY))
	power_used_kwh := ice_consumed * ISRU_KWH_PER_KG_ICE

	station.modules.water_ice_stock_kg = max(0.0, station.modules.water_ice_stock_kg - ice_consumed)
	station.modules.propellant_depot_kg += prop_produced
	if station.mass_kg > ice_consumed {
		station.mass_kg -= (ice_consumed - prop_produced)
	}

	return ISRU_Process_Result{
		ice_consumed_kg        = ice_consumed,
		propellant_produced_kg = prop_produced,
		power_used_kwh         = power_used_kwh,
		depot_level_kg         = station.modules.propellant_depot_kg,
	}
}

// Refuels `probe` from `station`'s orbital propellant depot if both share the same parent body
// and orbital band. Transfers real mass and updates `probe.dv_budget_ms` via `tsiolkovsky_dv_ms`.
refuel_craft_at_station :: proc(probe, station: ^Space_Object, now_s: i64) -> Refuel_Result {
	if probe == nil || station == nil {
		return Refuel_Result{ok = false, summary = "Invalid probe or station."}
	}
	if probe.orbit.a_km <= 0.0 || station.orbit.a_km <= 0.0 || probe.orbit.e >= 1.0 || station.orbit.e >= 1.0 {
		return Refuel_Result{ok = false, summary = "Refueling requires bound elliptical orbits."}
	}
	if probe.orbit.parent != station.orbit.parent {
		return Refuel_Result{ok = false, summary = "Craft and station do not orbit the same parent body."}
	}

	rel_a_diff := math.abs(probe.orbit.a_km - station.orbit.a_km) / max(probe.orbit.a_km, station.orbit.a_km)
	if rel_a_diff > 0.20 {
		return Refuel_Result{ok = false, summary = "Craft orbital altitude is outside station refueling band."}
	}
	if orbital_plane_angle(probe.orbit, station.orbit) > 25.0 * DEG2RAD {
		return Refuel_Result{ok = false, summary = "Craft orbital plane inclination differs too far from station."}
	}
	if probe.orbit.parent == .Sun {
		p_prb, _ := kepler_heliocentric_state(probe.orbit, now_s)
		p_stn, _ := kepler_heliocentric_state(station.orbit, now_s)
		if v3_dist(p_prb, p_stn) > 0.10 * AU_KM {
			return Refuel_Result{ok = false, summary = "Craft is too far from heliocentric station for refueling."}
		}
	}

	if station.modules.propellant_depot_kg <= 1e-6 {
		return Refuel_Result{ok = false, summary = "Station propellant depot is empty."}
	}

	isp_s := propulsion_spec(probe.propulsion).isp_s
	if isp_s <= 0.0 {
		isp_s = 320.0
	}
	ve := isp_s * G0_M_S2

	dry_kg := probe.dry_mass_kg
	if dry_kg <= 0.0 {
		if probe.propellant_kg > 0.0 && probe.mass_kg > probe.propellant_kg {
			dry_kg = probe.mass_kg - probe.propellant_kg
		} else if probe.mass_kg > 0.0 {
			dry_kg = probe.dv_budget_ms > 0.0 ? probe.mass_kg * math.exp(-probe.dv_budget_ms / ve) : probe.mass_kg
			probe.propellant_kg = max(0.0, probe.mass_kg - dry_kg)
		} else {
			return Refuel_Result{ok = false, summary = "Probe has invalid dry mass."}
		}
		probe.dry_mass_kg = dry_kg
	}

	cap_kg := probe.propellant_cap_kg
	if cap_kg <= 0.0 {
		cap_kg = max(probe.propellant_kg, dry_kg * 1.5)
	}
	needed_kg := max(0.0, cap_kg - probe.propellant_kg)
	if needed_kg <= 1e-6 {
		return Refuel_Result{ok = false, summary = "Probe propellant tanks are already full."}
	}

	xfer := min(needed_kg, station.modules.propellant_depot_kg)
	if xfer <= 1e-6 {
		return Refuel_Result{ok = false, summary = "Insufficient depot propellant."}
	}

	dry_eff := dry_kg + max(0.0, probe.cargo_ore_kg) + max(0.0, probe.cargo_ice_kg)
	dv_before := tsiolkovsky_dv_ms(isp_s, dry_eff + probe.propellant_kg, dry_eff)

	station.modules.propellant_depot_kg -= xfer
	probe.propellant_kg += xfer
	wet_after := dry_eff + probe.propellant_kg
	probe.mass_kg = wet_after
	dv_after := tsiolkovsky_dv_ms(isp_s, wet_after, dry_eff)
	probe.dv_budget_ms = dv_after
	dv_gained := max(0.0, dv_after - dv_before)

	same_agency := probe.owner_agency == station.owner_agency
	cost_usd := same_agency ? i64(0) : i64(math.round(xfer * DEPOT_FUEL_PRICE_USD_PER_KG))

	return Refuel_Result{
		ok             = true,
		kg_transferred = xfer,
		dv_gained_ms   = dv_gained,
		cost_usd       = cost_usd,
		summary        = fmt.tprintf("Refueled %.1f kg at %s (+%.0f m/s dv, fee $%d).", xfer, station.designation, dv_gained, cost_usd),
	}
}

@(private="file")
heliocentric_root_body :: proc(id: Body_ID) -> Body_ID {
	if id == .Sun {
		return .Sun
	}
	cur := id
	for _ in 0..<8 {
		b := SOLAR_BODIES[cur]
		if b.parent == .Sun || b.parent == cur {
			return cur
		}
		cur = b.parent
	}
	return id
}

@(private="file")
heliocentric_au_for_body :: proc(id: Body_ID) -> f64 {
	root := heliocentric_root_body(id)
	if root == .Sun {
		return 1.0
	}
	return max(0.1, SOLAR_BODIES[root].orbit.a_km / AU_KM)
}

@(private="file")
station_isru_power_kw :: proc(station: Space_Object) -> f64 {
	r_au := station.orbit.parent == .Sun ? max(0.1, station.orbit.a_km / AU_KM) : heliocentric_au_for_body(station.orbit.parent)
	solar_kw := f64(max(0, station.modules.solar_array)) * SOLAR_MODULE_KW_1AU / (r_au * r_au)

	base_kw := max(0.0, station.power_w) / 1000.0
	#partial switch station.power_source {
	case .Fission_Reactor:
		base_kw = max(base_kw, 120.0)
	case .RTG_Nuclear:
		base_kw = max(base_kw, 12.0)
	}
	return solar_kw + base_kw
}

@(private="file")
orbital_plane_angle :: proc(a, b: Kepler_Elements) -> f64 {
	na := Vec3{
		math.sin(a.i_rad) * math.sin(a.lan_rad),
		-math.sin(a.i_rad) * math.cos(a.lan_rad),
		math.cos(a.i_rad),
	}
	nb := Vec3{
		math.sin(b.i_rad) * math.sin(b.lan_rad),
		-math.sin(b.i_rad) * math.cos(b.lan_rad),
		math.cos(b.i_rad),
	}
	return math.acos(clamp(v3_dot(na, nb), -1.0, 1.0))
}

@(private="file")
angle_between_v3 :: proc(a, b: Vec3) -> f64 {
	return math.acos(clamp(v3_dot(v3_norm(a), v3_norm(b)), -1.0, 1.0))
}

@(private="file")
wrap_pi_signed :: proc(rad: f64) -> f64 {
	r := wrap_two_pi(rad)
	if r > math.PI {
		r -= 2.0 * math.PI
	}
	return r
}

@(private="file")
body_escape_capture_dv_ms :: proc(orb: Kepler_Elements, v_inf_kms: f64) -> f64 {
	if orb.parent == .Sun {
		return 0.0
	}
	b := SOLAR_BODIES[orb.parent]
	if b.parent == .Sun {
		mu := body_mu(orb.parent)
		r_park := max(b.radius_km + 50.0, orb.a_km)
		v_circ := math.sqrt(mu / r_park)
		v_esc := math.sqrt(2.0 * mu / r_park)
		return max(0.0, (math.sqrt(v_inf_kms * v_inf_kms + v_esc * v_esc) - v_circ) * 1000.0)
	}

	// Orbiting a moon: escape moon first, then escape parent planet from moon's orbital radius.
	mu_m := body_mu(orb.parent)
	r_park_m := max(b.radius_km + 20.0, orb.a_km)
	v_circ_m := math.sqrt(mu_m / r_park_m)
	v_esc_m := math.sqrt(2.0 * mu_m / r_park_m)
	dv_moon_ms := max(0.0, (math.sqrt(0.65 * 0.65 + v_esc_m * v_esc_m) - v_circ_m) * 1000.0)

	planet := b.parent
	mu_p := body_mu(planet)
	r_moon := max(SOLAR_BODIES[planet].radius_km + 100.0, b.orbit.a_km)
	v_circ_p := math.sqrt(mu_p / r_moon)
	v_esc_p := math.sqrt(2.0 * mu_p / r_moon)
	dv_planet_ms := max(0.0, (math.sqrt(v_inf_kms * v_inf_kms + v_esc_p * v_esc_p) - v_circ_p) * 1000.0)

	return dv_moon_ms + dv_planet_ms
}

@(private="file")
compute_leg_transfer :: proc(a, b: Space_Object, now_s: i64) -> (one_way_s: f64, one_way_dv_ms: f64, ok: bool) {
	if a.orbit.a_km <= 0.0 || b.orbit.a_km <= 0.0 || a.orbit.e >= 1.0 || b.orbit.e >= 1.0 {
		return 0.0, 0.0, false
	}

	// 1. Same planetary / lunar / dwarf-planet parent body
	if a.orbit.parent == b.orbit.parent && a.orbit.parent != .Sun {
		parent := a.orbit.parent
		mu := body_mu(parent)
		r_min := SOLAR_BODIES[parent].radius_km + 50.0
		r1 := max(r_min, a.orbit.a_km)
		r2 := max(r_min, b.orbit.a_km)
		hoh := plan_hohmann_transfer(parent, r1, r2)
		di := orbital_plane_angle(a.orbit, b.orbit)
		v_outer := math.sqrt(mu / max(r1, r2)) * 1000.0
		dv_plane := 2.0 * v_outer * math.sin(0.5 * di)
		dv_prox := 20.0

		if math.abs(r1 - r2) / max(r1, r2) < 0.02 {
			pa, _ := kepler_to_state(a.orbit, now_s)
			pb, _ := kepler_to_state(b.orbit, now_s)
			theta := angle_between_v3(pa, pb)
			period := kepler_period_s(a.orbit)
			tof := max(1800.0, 0.5 * period * max(0.15, theta / math.PI))
			dv_phase := 15.0 + 40.0 * (theta / math.PI)
			return tof, hoh.total_dv_ms + dv_plane + dv_prox + dv_phase, true
		}

		return max(1800.0, hoh.transfer_time_s), hoh.total_dv_ms + dv_plane + dv_prox, true
	}

	root_a := heliocentric_root_body(a.orbit.parent)
	root_b := heliocentric_root_body(b.orbit.parent)

	// 2. Same planetary system, different levels (e.g. Moon orbit <-> Earth orbit)
	if root_a == root_b && root_a != .Sun {
		planet := root_a
		r_a := a.orbit.parent == planet ? max(SOLAR_BODIES[planet].radius_km + 50.0, a.orbit.a_km) : SOLAR_BODIES[a.orbit.parent].orbit.a_km
		r_b := b.orbit.parent == planet ? max(SOLAR_BODIES[planet].radius_km + 50.0, b.orbit.a_km) : SOLAR_BODIES[b.orbit.parent].orbit.a_km

		dv_esc_a := 0.0
		if a.orbit.parent != planet {
			mu_m := body_mu(a.orbit.parent)
			rp := max(SOLAR_BODIES[a.orbit.parent].radius_km + 20.0, a.orbit.a_km)
			dv_esc_a = max(0.0, (math.sqrt(0.65 * 0.65 + 2.0 * mu_m / rp) - math.sqrt(mu_m / rp)) * 1000.0)
		}
		dv_esc_b := 0.0
		if b.orbit.parent != planet {
			mu_m := body_mu(b.orbit.parent)
			rp := max(SOLAR_BODIES[b.orbit.parent].radius_km + 20.0, b.orbit.a_km)
			dv_esc_b = max(0.0, (math.sqrt(0.65 * 0.65 + 2.0 * mu_m / rp) - math.sqrt(mu_m / rp)) * 1000.0)
		}

		hoh := plan_hohmann_transfer(planet, r_a, r_b)
		tof := max(3600.0, hoh.transfer_time_s + (dv_esc_a > 0.0 ? 7200.0 : 0.0) + (dv_esc_b > 0.0 ? 7200.0 : 0.0))
		return tof, hoh.total_dv_ms + dv_esc_a + dv_esc_b + 25.0, true
	}

	// 3. Heliocentric transfer (Main Belt <-> Ceres, Main Belt <-> Earth, NEA <-> Earth, etc.)
	ast_p, _ := kepler_heliocentric_state(a.orbit, now_s)
	stn_p, _ := kepler_heliocentric_state(b.orbit, now_s)
	d_helio_km := v3_dist(ast_p, stn_p)

	r1 := root_a == .Sun ? max(0.1 * AU_KM, a.orbit.a_km) : SOLAR_BODIES[root_a].orbit.a_km
	r2 := root_b == .Sun ? max(0.1 * AU_KM, b.orbit.a_km) : SOLAR_BODIES[root_b].orbit.a_km
	el1 := root_a == .Sun ? a.orbit : SOLAR_BODIES[root_a].orbit
	el2 := root_b == .Sun ? b.orbit : SOLAR_BODIES[root_b].orbit

	hoh_sun := plan_hohmann_transfer(.Sun, r1, r2)
	di_helio := orbital_plane_angle(el1, el2)
	v_outer_kms := math.sqrt(body_mu(.Sun) / max(r1, r2))
	dv_plane_ms := 2.0 * v_outer_kms * math.sin(0.5 * di_helio) * 1000.0

	r_avg := 0.5 * (r1 + r2)
	r_ratio := math.abs(r2 - r1) / max(r1, r2)

	v_inf_1_kms, v_inf_2_kms, tof_helio_s, dv_helio_ms: f64

	if r_ratio < 0.25 {
		// Co-belt / local neighborhood transfer (e.g., Ceres <-> nearby Main Belt asteroid)
		sep_frac := clamp(d_helio_km / (2.0 * r_avg), 0.0, 1.0)
		v_trans_kms := clamp(0.15 + 3.8 * math.sqrt(sep_frac), 0.15, 3.8)
		tof_chord := d_helio_km / v_trans_kms
		tof_helio_s = clamp(tof_chord, 3600.0, max(3600.0, hoh_sun.transfer_time_s))

		v_excess_kms := clamp(v_trans_kms * 0.65, 0.05, 2.2)
		v_inf_1_kms = root_a == .Sun ? 0.0 : (hoh_sun.dv1_ms / 1000.0 + v_excess_kms * 0.5)
		v_inf_2_kms = root_b == .Sun ? 0.0 : (hoh_sun.dv2_ms / 1000.0 + v_excess_kms * 0.5)

		dv_a_burn := root_a == .Sun ? (hoh_sun.dv1_ms + v_excess_kms * 1000.0) : 0.0
		dv_b_burn := root_b == .Sun ? (hoh_sun.dv2_ms + v_excess_kms * 1000.0) : 0.0
		dv_helio_ms = dv_a_burn + dv_b_burn + dv_plane_ms
	} else {
		// Cross-system interplanetary Hohmann transfer + synodic alignment check at `now_s`
		theta_1 := math.atan2(ast_p.y, ast_p.x)
		theta_2 := math.atan2(stn_p.y, stn_p.x)
		n2 := math.sqrt(body_mu(.Sun) / (r2 * r2 * r2))
		phi_ideal := wrap_two_pi(math.PI - n2 * hoh_sun.transfer_time_s)
		phi_now := wrap_two_pi(theta_2 - theta_1)
		dphi := math.abs(wrap_pi_signed(phi_now - phi_ideal))
		synodic_dv_mult := 1.0 + 0.20 * (dphi / math.PI)

		tof_helio_s = hoh_sun.transfer_time_s
		v_inf_1_kms = (hoh_sun.dv1_ms / 1000.0) * synodic_dv_mult
		v_inf_2_kms = (hoh_sun.dv2_ms / 1000.0) * synodic_dv_mult

		dv_a_burn := root_a == .Sun ? v_inf_1_kms * 1000.0 : 0.0
		dv_b_burn := root_b == .Sun ? v_inf_2_kms * 1000.0 : 0.0
		dv_helio_ms = dv_a_burn + dv_b_burn + dv_plane_ms
	}

	dv_grav_a := body_escape_capture_dv_ms(a.orbit, v_inf_1_kms)
	dv_grav_b := body_escape_capture_dv_ms(b.orbit, v_inf_2_kms)

	return tof_helio_s, dv_helio_ms + dv_grav_a + dv_grav_b + 25.0, true
}

@(private="file")
probe_mass_and_prop_profile :: proc(probe: Space_Object) -> (dry_kg, prop_kg, avail_dv_ms, isp_s, cargo_cap: f64) {
	isp_s = propulsion_spec(probe.propulsion).isp_s
	if isp_s <= 0.0 {
		isp_s = 320.0
	}
	ve := isp_s * G0_M_S2

	if probe.dry_mass_kg > 0.0 {
		dry_kg = probe.dry_mass_kg
		prop_kg = max(0.0, probe.propellant_kg)
		calc_dv := tsiolkovsky_dv_ms(isp_s, dry_kg + prop_kg, dry_kg)
		avail_dv_ms = probe.dv_budget_ms > 0.0 ? min(probe.dv_budget_ms, calc_dv) : calc_dv
	} else if probe.propellant_kg > 0.0 {
		prop_kg = probe.propellant_kg
		dry_kg = max(100.0, probe.mass_kg - prop_kg)
		calc_dv := tsiolkovsky_dv_ms(isp_s, dry_kg + prop_kg, dry_kg)
		avail_dv_ms = probe.dv_budget_ms > 0.0 ? min(probe.dv_budget_ms, calc_dv) : calc_dv
	} else {
		wet_kg := max(100.0, probe.mass_kg)
		avail_dv_ms = max(0.0, probe.dv_budget_ms)
		dry_kg = avail_dv_ms > 0.0 ? wet_kg * math.exp(-avail_dv_ms / ve) : wet_kg
		prop_kg = max(0.0, wet_kg - dry_kg)
	}

	cargo_cap = probe.cargo_cap_kg > 0.0 ? probe.cargo_cap_kg : clamp(dry_kg * 1.5, 500.0, 5_000.0)
	return
}
