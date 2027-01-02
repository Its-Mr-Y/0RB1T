package sim

import "core:fmt"
import "core:math"
import "core:strings"

// =========================================================================
// SESSION JSON DISPATCH, SNAPSHOTS & DETERMINISTIC SAVE/LOAD (Pure Odin)
// Clean boundary between the authoritative Odin engine and any UI frontend.
// =========================================================================

body_id_key :: proc(b: Body_ID) -> string {
	switch b {
	case .Sun:       return "Sun"
	case .Mercury:   return "Mercury"
	case .Venus:     return "Venus"
	case .Earth:     return "Earth"
	case .Moon:      return "Moon"
	case .Mars:      return "Mars"
	case .Phobos:    return "Phobos"
	case .Deimos:    return "Deimos"
	case .Ceres:     return "Ceres"
	case .Jupiter:   return "Jupiter"
	case .Io:        return "Io"
	case .Europa:    return "Europa"
	case .Ganymede:  return "Ganymede"
	case .Callisto:  return "Callisto"
	case .Saturn:    return "Saturn"
	case .Titan:     return "Titan"
	case .Enceladus: return "Enceladus"
	case .Uranus:    return "Uranus"
	case .Neptune:   return "Neptune"
	}
	return "Earth"
}

body_id_from_key :: proc(s: string) -> (Body_ID, bool) {
	switch s {
	case "Sun":       return .Sun, true
	case "Mercury":   return .Mercury, true
	case "Venus":     return .Venus, true
	case "Earth":     return .Earth, true
	case "Moon", "Luna": return .Moon, true
	case "Mars":      return .Mars, true
	case "Phobos":    return .Phobos, true
	case "Deimos":    return .Deimos, true
	case "Ceres":     return .Ceres, true
	case "Jupiter":   return .Jupiter, true
	case "Io":        return .Io, true
	case "Europa":    return .Europa, true
	case "Ganymede":  return .Ganymede, true
	case "Callisto":  return .Callisto, true
	case "Saturn":    return .Saturn, true
	case "Titan":     return .Titan, true
	case "Enceladus": return .Enceladus, true
	case "Uranus":    return .Uranus, true
	case "Neptune":   return .Neptune, true
	}
	return .Earth, false
}

event_kind_tag :: proc(k: Emergent_Event_Kind) -> string {
	switch k {
	case .Satellite_Collision: return "COLLISION"
	case .Platinum_Discovery:  return "PLATINUM"
	case .Player_Relay_Online: return "RELAY"
	case .Gravity_Perturbation: return "GRAVITY"
	case .Deep_Space_Arrival:  return "ARRIVAL"
	case .Object_Discovered:   return "DISCOVERY"
	case .Object_Classified:   return "CLASSIFIED"
	case .Autonomous_Action:   return "AUTO"
	case .Contract_Completed:  return "CONTRACT"
	case .Station_Expanded:    return "STATION"
	case .Interstellar_Visitor: return "VISITOR"
	case .Conjunction_Alert:   return "CONJUNCTION"
	case .Command_Delivered:   return "SIGNAL"
	case .Financial_Report:    return "FINANCE"
	case .Solar_Storm:         return "STORM"
	case .Missed_Capture:      return "MISSED"
	case .Aerobraking_Event:   return "AERO"
	case .Radiation_Fault:     return "RAD"
	case .Propellant_Boiloff:  return "CRYO"
	case .Planetary_Defense:   return "DEFENSE"
	case .ISRU_Refuel:         return "ISRU"
	case .Relay_Blackout:      return "BLACKOUT"
	case .Detumble_Complete:   return "DETUMBLE"
	case .Triangulation_Lock:  return "TRIANG"
	}
	return "LOG"
}

contract_cat_tag :: proc(c: Contract_Category) -> string {
	switch c {
	case .Debris_Clearance:    return "DEB"
	case .Asteroid_Survey:     return "AST"
	case .Satellite_Servicing: return "SAT"
	case .Relay_Deployment:    return "REL"
	case .Comet_Sample:        return "COM"
	case .Moon_Mapping:        return "MOON"
	case .UNID_Classification: return "UNID"
	case .Rescue_Recovery:     return "RESCUE"
	case .Planetary_Defense:   return "DEFENSE"
	case .ISRU_Delivery:       return "ISRU"
	}
	return "AST"
}

bus_from_str :: proc(s: string) -> Bus_Class {
	switch s {
	case "MicroSat":    return .MicroSat_Bus
	case "Explorer":    return .Explorer_Bus
	case "DeepSpace":   return .DeepSpace_Bus
	case "MiningRig":   return .Mining_Rig_Bus
	case "StationCore": return .Station_Core_Bus
	}
	return .DeepSpace_Bus
}

prop_from_str :: proc(s: string) -> Propulsion_Type {
	switch s {
	case "Hydrazine": return .Hydrazine_RCS
	case "Biprop":    return .Biprop_Hypergolic
	case "HallIon":   return .Hall_Ion_Drive
	case "NTR":       return .Nuclear_Thermal
	}
	return .Hall_Ion_Drive
}

prop_to_str :: proc(p: Propulsion_Type) -> string {
	switch p {
	case .Hydrazine_RCS:     return "Hydrazine"
	case .Biprop_Hypergolic: return "Biprop"
	case .Hall_Ion_Drive:    return "HallIon"
	case .Nuclear_Thermal:   return "NTR"
	}
	return "Biprop"
}

power_from_str :: proc(s: string) -> Power_Source {
	switch s {
	case "Solar":   return .Solar_Array
	case "RTG":     return .RTG_Nuclear
	case "Fission": return .Fission_Reactor
	}
	return .Solar_Array
}

power_to_str :: proc(p: Power_Source) -> string {
	switch p {
	case .Solar_Array:     return "Solar"
	case .RTG_Nuclear:     return "RTG"
	case .Fission_Reactor: return "Fission"
	}
	return "Solar"
}

launcher_from_str :: proc(s: string) -> Launcher_Type {
	switch s {
	case "Small":  return .Small_LEO_Rocket
	case "Medium": return .Medium_GTO_Rocket
	case "Heavy":  return .Heavy_Interplanetary
	}
	return .Medium_GTO_Rocket
}

@(private="file")
parse_blueprint_from_json :: proc(body: string) -> (bp: Spacecraft_Blueprint, target_body: Body_ID) {
	name, _ := json_extract_string(body, "name")
	bus_s, _  := json_extract_string(body, "bus")
	prop_s, _ := json_extract_string(body, "prop")
	pwr_s, _  := json_extract_string(body, "powerSource")
	lnch_s, _ := json_extract_string(body, "launcher")
	tgt_s, _  := json_extract_string(body, "targetBody")
	prop_kg, has_pk := json_extract_f64(body, "propKg")
	if !has_pk { prop_kg = 400.0 }
	tps_kg, _ := json_extract_f64(body, "heatShieldKg")
	rad_h, has_rh := json_extract_f64(body, "radHardening")
	if !has_rh { rad_h = 0.25 }

	inst: Instrument_Loadout
	inst_s, has_inst_str := json_extract_string(body, "instruments")
	if has_inst_str {
		for tok in strings.split_iterator(&inst_s, ",") {
			switch strings.trim_space(tok) {
			case "Optical":    inst += {.Optical_Imager}
			case "Radar":      inst += {.Synthetic_Radar}
			case "MassSpec":   inst += {.Mass_Spectrometer}
			case "Drill":      inst += {.Mining_Drill}
			case "ServiceArm": inst += {.Servicing_Arm}
			case "SampleCap":  inst += {.Sample_Capsule}
			case "RelayDish":  inst += {.Deep_Relay_Dish}
			}
		}
	}
	if strings.contains(body, `"Optical"`)    { inst += {.Optical_Imager} }
	if strings.contains(body, `"Radar"`)      { inst += {.Synthetic_Radar} }
	if strings.contains(body, `"MassSpec"`)   { inst += {.Mass_Spectrometer} }
	if strings.contains(body, `"Drill"`)      { inst += {.Mining_Drill} }
	if strings.contains(body, `"ServiceArm"`) { inst += {.Servicing_Arm} }
	if strings.contains(body, `"SampleCap"`)  { inst += {.Sample_Capsule} }
	if strings.contains(body, `"RelayDish"`)  { inst += {.Deep_Relay_Dish} }

	tb, ok_tb := body_id_from_key(tgt_s)
	if !ok_tb { tb = .Earth }

	bp = Spacecraft_Blueprint{
		name           = name,
		bus            = bus_from_str(bus_s),
		propulsion     = prop_from_str(prop_s),
		propellant_kg  = clamp(prop_kg, 0.0, 20_000.0),
		instruments    = inst,
		launcher       = launcher_from_str(lnch_s),
		autonomy       = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode},
		power_source   = power_from_str(pwr_s),
		heat_shield_kg = clamp(tps_kg, 0.0, 1_200.0),
		rad_hardening  = clamp(rad_h, 0.0, 0.90),
		cryo_tank      = prop_from_str(prop_s) == .Nuclear_Thermal,
	}
	return bp, tb
}

// Emits the Solar System body constants once for UI labels, radii, and SOI display.
bodies_catalog_json :: proc(allocator := context.allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_byte(&b, '{')
	for id in Body_ID {
		sb := SOLAR_BODIES[id]
		if id != .Sun { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b,
			`"%s":{{"id":"%s","idx":%d,"name":"%s","parent":"%s","isMoon":%s,"mu":%.6f,"r":%.2f,"soi":%.1f,"j2":%.8f,"atmoTop":%.1f,"aKm":%.2f}}`,
			body_id_key(id), body_id_key(id), int(id), json_escape(sb.name), body_id_key(sb.parent),
			sb.is_moon ? "true" : "false", sb.mu_km3_s2, sb.radius_km, sb.soi_km, sb.j2, sb.atmo_top_km, sb.orbit.a_km)
	}
	strings.write_byte(&b, '}')
	return strings.to_string(b)
}

// Emits compact Real-World Sky catalog metadata (positions themselves come via zero-copy WASM Float64Array!).
session_realsky_catalog_json :: proc(s: ^Session, allocator := context.allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	fmt.sbprintf(&b, `{{"generatedUtc":"%s","generatedS":%d,"researchUrl":"%s","liveFetched":%s,"count":%d,"objects":[`,
		json_escape(s.realsky.generated_utc), s.realsky.generated_s, json_escape(s.realsky.research_url),
		s.realsky_live_loaded ? "true" : "false", len(s.realsky.objects))
	for o, i in s.realsky.objects {
		if i > 0 { strings.write_byte(&b, ',') }
		per_min := o.lagrange == "SE-L2" ? 180.0 * 1440.0 : (o.mean_motion_rev_day > 0 ? 1440.0 / o.mean_motion_rev_day : kepler_period_s(o.orbit) / 60.0)
		peri := kepler_periapsis_km(o.orbit)
		apo := kepler_apoapsis_km(o.orbit)
		fmt.sbprintf(&b,
			`{{"idx":%d,"id":"%s","name":"%s","category":"%s","parent":"%s","noradId":%d,"cospar":"%s","source":"%s","epochUtc":"%s","epochS":%d,"lagrange":"%s","caDate":"%s","caDistAu":%.5f,"vRelKms":%.2f,"hMag":%.2f,"pha":%s,"note":"%s","aKm":%.3f,"e":%.6f,"iDeg":%.3f,"periodMin":%.2f,"periKm":%.2f,"apoKm":%.2f}}`,
			i, json_escape(o.id), json_escape(o.name), json_escape(o.category), body_id_key(o.parent),
			o.norad_id, json_escape(o.cospar), json_escape(o.source), json_escape(o.epoch_utc), o.epoch_s,
			json_escape(o.lagrange), json_escape(o.ca_date), o.ca_dist_au, o.v_rel_kms, o.h_mag,
			o.pha ? "true" : "false", json_escape(o.note),
			o.orbit.a_km, o.orbit.e, o.orbit.i_rad * RAD2DEG, per_min, peri, math.is_inf(apo, 0) ? 0.0 : apo)
	}
	strings.write_string(&b, "]}")
	return strings.to_string(b)
}

// Emits the complete UI snapshot (all metadata, agency, cashflow, progress, contracts, ops, science, events, fleet).
// Hot 60fps positions are NEVER serialized here — the viewport reads them straight from WASM Float64Array buffers!
session_snapshot_json :: proc(s: ^Session, allocator := context.allocator) -> string {
	cf := session_daily_cashflow(s)
	pr := session_evaluate_progress(s)
	bon := session_staff_bonuses(s)
	next_eta, has_eta := session_next_op_eta(s)
	rel_jup_pct, rel_jup_prov := best_relay_discount_pct(&s.u, s.ag.id, .Jupiter)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	fmt.sbprintf(&b,
		`{{"version":"%s","versionNum":%d,"rev":%d,"seed":%d,"epoch":%d,"nowS":%d,"clockPolicy":"%v","nextOpEtaS":%d,"hasNextOp":%s,"triangulations":%d,"deflections":%d,`,
		ORBIT_VERSION, ORBIT_VERSION_NUM, s.state_rev, s.u.seed, s.u.epoch_s, s.u.now_s,
		s.clock_policy, has_eta ? next_eta : 0, has_eta ? "true" : "false", s.triangulations, s.deflections)

	// Weather
	fmt.sbprintf(&b,
		`"weather":{{"f107":%.1f,"kp":%.2f,"stormActive":%s,"dragMult":%.2f,"rfAttenDb":%.2f,"severity":%.2f}},`,
		s.es.weather.f107_sfu, s.es.weather.kp_index, s.es.weather.storm_active ? "true" : "false",
		s.es.weather.drag_multiplier, s.es.weather.rf_attenuation_db, s.es.weather.storm_severity)

	// Cashflow
	fmt.sbprintf(&b,
		`"cashflow":{{"probes":%d,"stations":%d,"refineries":%d,"relays":%d,"burnDaily":%d,"refineryDaily":%d,"tollDaily":%d,"incomeDaily":%d,"netDaily":%d}},`,
		cf.probes, cf.stations, cf.refineries, cf.relays, cf.burn_daily, cf.refinery_daily, cf.toll_daily, cf.income_daily, cf.net_daily)

	// Progress (ORBI 5-step arc)
	fmt.sbprintf(&b,
		`"progress":{{"rank":"%s","firstLaunchGrantUsed":%s,"firstSatName":"%s","milestones":{{"observe":%s,"research":%s,"contract":%s,"launchSat":%s,"profitable":%s}},"stats":{{"opsDone":%d,"scienceSoldCount":%d,"contractsClaimed":%d,"satsLaunched":%d}}}},`,
		json_escape(pr.rank), pr.first_launch_grant_used ? "true" : "false", json_escape(pr.first_sat_name),
		pr.milestones.observe ? "true" : "false", pr.milestones.research ? "true" : "false",
		pr.milestones.contract ? "true" : "false", pr.milestones.launch_sat ? "true" : "false",
		pr.milestones.profitable ? "true" : "false",
		pr.stats.ops_done, pr.stats.science_sold_count, pr.stats.contracts_claimed, pr.stats.sats_launched)

	// Agency
	fmt.sbprintf(&b,
		`"agency":{{"id":"%s","name":"%s","funds":%d,"dailyBurn":%d,"scienceSold":%d,"oreRevenue":%d,"passiveRevenue":%d,"relayTollRev":%d,"totalBurnPaid":%d,"deepDishes":%d,"shipyards":%d,"asteroidsCaptured":%d,"discoveries":%d,"isruPropKg":%.1f,"jupRelayPct":%.0f,"jupRelayProv":"%s","staff":{{"flight":%d,"comms":%d,"spectra":%d,"prop":%d,"autonomy":%d}},"bonuses":{{"opTimeMult":%.2f,"scanTimeMult":%.2f,"scienceMult":%.2f,"launchDvMult":%.2f,"mineYieldMult":%.2f}},"groundStations":[`,
		json_escape(s.ag.id), json_escape(s.ag.name), s.ag.funds_usd, s.ag.daily_burn_usd,
		s.ag.science_sold_usd, s.ag.ore_revenue_usd, s.ag.passive_revenue_usd, s.ag.relay_toll_revenue_usd,
		s.ag.total_burn_paid_usd, s.ag.deep_dishes_built, s.ag.shipyards_built, s.ag.asteroids_captured,
		s.ag.discoveries, s.es.isru_propellant_kg, rel_jup_pct, json_escape(rel_jup_prov),
		s.ag.staff[.Flight_Dynamics], s.ag.staff[.Deep_Space_Comms], s.ag.staff[.Spectroscopy],
		s.ag.staff[.Propulsion_Eng], s.ag.staff[.Autonomy_AI],
		bon.op_time_mult, bon.scan_time_mult, bon.science_mult, bon.launch_dv_mult, bon.mine_yield_mult)
	for gs, i in s.ag.ground_stations {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"name":"%s","lon":%.2f,"lat":%.2f,"dishM":%.1f,"rangeKm":%.0f}}`,
			json_escape(gs.name), gs.longitude_deg, gs.latitude_deg, gs.dish_m, gs.radar_range_km)
	}
	strings.write_string(&b, `],"contracts":[`)
	for c, i in s.ag.contracts {
		if i > 0 { strings.write_byte(&b, ',') }
		ready := !c.completed && contract_is_fulfilled(&s.u, &s.ag, c)
		fmt.sbprintf(&b,
			`{{"id":%d,"cat":"%s","tier":%d,"client":"%s","title":"%s","brief":"%s","targetId":%d,"reward":%d,"accepted":%s,"completed":%s,"fulfilled":%s}}`,
			c.id, contract_cat_tag(c.category), int(c.tier) + 1, json_escape(c.client),
			json_escape(c.title), json_escape(c.brief), c.target_id, c.reward_usd,
			c.accepted ? "true" : "false", c.completed ? "true" : "false", ready ? "true" : "false")
	}
	strings.write_string(&b, `]},`)

	// Active & recent operations
	strings.write_string(&b, `"operations":[`)
	for op, i in s.operations {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b,
			`{{"id":%d,"kind":"%s","mode":"%s","objId":%d,"objName":"%s","title":"%s","actorName":"%s","actorId":%d,"fee":%d,"startS":%d,"endS":%d,"durationS":%d,"estPayout":%d,"completed":%s}}`,
			op.id, op_kind_to_str(op.kind), op.mode == .Deep ? "deep" : "standard",
			op.obj_id, json_escape(op.obj_name), json_escape(op.title), json_escape(op.actor_name),
			op.actor_id, op.fee_usd, op.start_s, op.end_s, op.duration_s, op.est_payout,
			op.completed ? "true" : "false")
	}
	strings.write_string(&b, `],"lastOpResults":[`)
	for r, i in s.last_op_results {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b,
			`{{"id":%d,"kind":"%s","objId":%d,"objName":"%s","headline":"%s","detail":"%s","deltaUsd":%d,"unlockDossier":%s,"completedS":%d}}`,
			r.id, op_kind_to_str(r.kind), r.obj_id, json_escape(r.obj_name),
			json_escape(r.headline), json_escape(r.detail), r.delta_usd,
			r.unlock_dossier ? "true" : "false", r.completed_s)
	}
	strings.write_string(&b, `],"scienceQueue":[`)
	for p, i in s.science_queue {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"id":%d,"objId":%d,"name":"%s","spectral":"%s","amount":%d}}`,
			p.id, p.obj_id, json_escape(p.name), json_escape(p.spectral), p.amount_usd)
	}
	strings.write_string(&b, `],"decisions":[`)
	for d, i in s.decisions {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b,
			`{{"id":%d,"kind":"%s","objId":%d,"probeId":%d,"title":"%s","detail":"%s","primaryLabel":"%s","secondaryLabel":"%s","resolved":%s}}`,
			d.id, d.kind == .Conjunction ? "CONJUNCTION" : "VISITOR", d.obj_id, d.probe_id,
			json_escape(d.title), json_escape(d.detail), json_escape(d.primary_label),
			json_escape(d.secondary_label), d.resolved ? "true" : "false")
	}

	// Active transfers, queued commands, shuttle loops, conjunction warnings
	strings.write_string(&b, `],"transfers":[`)
	for tr, i in s.es.transfers {
		if i > 0 { strings.write_byte(&b, ',') }
		mcc := estimate_mcc_dv_ms(tr)
		fmt.sbprintf(&b,
			`{{"id":%d,"probeId":%d,"origin":"%s","dest":"%s","departS":%d,"arriveS":%d,"dv1":%.1f,"dv2":%.1f,"completed":%s,"aerocapture":%s,"mccDv":%.1f,"mccDone":%s,"missed":%s}}`,
			tr.id, tr.probe_id, body_id_key(tr.origin_body), body_id_key(tr.dest_body),
			tr.depart_s, tr.arrive_s, tr.dv_depart_ms, tr.dv_capture_ms,
			tr.completed ? "true" : "false", tr.target_aerocapture ? "true" : "false",
			mcc, tr.correction_queued ? "true" : "false", tr.missed_capture ? "true" : "false")
	}
	strings.write_string(&b, `],"cmdQueue":[`)
	for cmd, i in s.es.cmd_queue {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"id":%d,"probeId":%d,"kind":"%v","sentS":%d,"deliverAtS":%d,"lt":%.1f,"executed":%s}}`,
			cmd.id, cmd.probe_id, cmd.kind, cmd.sent_s, cmd.deliver_at_s, cmd.light_time_s, cmd.executed ? "true" : "false")
	}
	strings.write_string(&b, `],"shuttleLoops":[`)
	for sh, i in s.es.shuttle_loops {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"id":%d,"probeId":%d,"asteroidId":%d,"stationId":%d,"intervalS":%d,"kgPerTrip":%.0f,"totalKg":%.0f,"totalRev":%d,"active":%s}}`,
			sh.id, sh.probe_id, sh.asteroid_id, sh.station_id, sh.interval_s, sh.kg_per_trip, sh.total_hauled_kg, sh.total_revenue_usd, sh.active ? "true" : "false")
	}
	strings.write_string(&b, `],"warnings":[`)
	for w, i in s.es.warnings {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"a":%d,"b":%d,"tcaS":%d,"missKm":%.3f,"relV":%.2f,"pc":%.6f}}`,
			w.obj_a, w.obj_b, w.tca_s, w.miss_km, w.rel_v_kms, w.pc)
	}

	// Recent events (latest 100)
	strings.write_string(&b, `],"events":[`)
	ev_start := max(0, len(s.u.events) - 100)
	for i := ev_start; i < len(s.u.events); i += 1 {
		ev := s.u.events[i]
		if i > ev_start { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"seq":%d,"occurredS":%d,"kind":"%s","objId":%d,"headline":"%s","detail":"%s","historical":%s}}`,
			ev.seq, ev.occurred_s, event_kind_tag(ev.kind), ev.object_id,
			json_escape(ev.headline), json_escape(ev.detail), ev.seq <= s.historical_cutoff_seq ? "true" : "false")
	}

	// Compact object table (indexed 1:1 with the WASM flat position Float64Array!)
	strings.write_string(&b, `],"objects":[`)
	for o, i in s.u.objects {
		if i > 0 { strings.write_byte(&b, ',') }
		k := universe_get_knowledge(&s.u, s.ag.id, o.id)
		vis_name := universe_visible_name(&s.u, s.ag.id, o)
		lp_str := ""
		if o.lagrange_point != .None {
			lp_str = fmt.tprintf("%s-%s-%v", body_id_key(o.lagrange_primary), body_id_key(o.lagrange_secondary), o.lagrange_point)
		}
		fmt.sbprintf(&b,
			`{{"idx":%d,"id":%d,"vis":"%s","des":"%s","unid":"%s","kind":"%s","parent":"%s","a":%.2f,"e":%.5f,"i":%.4f,"rM":%.1f,"hp":%.0f,"own":"%s","rel":%s,"rDisc":%.0f,"dv":%.0f,"alive":%s,"lvl":%d,"sig":%.2f,"pt":%.1f,"h2o":%.1f,"fe":%.1f,"ree":%.1f,"salv":%d,"ore":%.0f,"spec":"%s","tumb":%s,"safe":%s,"radF":%s,"radD":%.1f,"bat":%.0f,"batCap":%.0f,"pwr":"%s","prop":"%s","tps":%.0f,"radH":%.2f,"map":%.0f,"out":%d,"samp":%s,"discBy":"%s","sciSold":%s,"lp":"%s","ref":%d,"sol":%d,"sup":%.0f,"dep":%.0f,"ice":%.0f,"yard":%d}}`,
			i, o.id, json_escape(vis_name), json_escape(o.designation), json_escape(o.unid_code),
			object_kind_label(o.kind), body_id_key(o.orbit.parent),
			o.orbit.a_km, o.orbit.e, o.orbit.i_rad, o.radius_m, o.health_pct,
			json_escape(o.owner_agency), o.is_relay ? "true" : "false", o.relay_fee_discount_pct,
			o.dv_budget_ms, o.alive ? "true" : "false", int(k.level), k.sigma_km,
			o.assay.platinum_ppm, o.assay.water_ice_pct, o.assay.iron_pct, o.assay.rare_earth_ppm, o.assay.salvage_value_usd,
			o.ore_remaining_kg, json_escape(spectral_label(o.spectral)),
			o.is_tumbling ? "true" : "false", o.in_safe_mode ? "true" : "false",
			o.rad_fault ? "true" : "false", o.rad_dose_krad, o.battery_wh, o.battery_cap_wh,
			power_to_str(o.power_source), prop_to_str(o.propulsion), o.heat_shield_kg, o.rad_hardening,
			o.surface_mapped_pct, o.infra_outposts, o.sample_collected ? "true" : "false",
			json_escape(o.discovered_by), s.science_claimed[o.id] ? "true" : "false",
			json_escape(lp_str), o.modules.refinery, o.modules.solar_array, o.modules.supply_pct,
			o.modules.propellant_depot_kg, o.modules.water_ice_stock_kg, o.modules.shipyard)
	}
	strings.write_string(&b, "]}")
	return strings.to_string(b)
}

// Rich per-object physics inspector (RF route, eclipse, spin, J2, visibility, valid operations & plans, dispatch info).
session_object_detail_json :: proc(s: ^Session, obj_id: u64, allocator := context.allocator) -> string {
	obj, found := session_find_object(s, obj_id)
	if !found { return strings.clone(`{"ok":false,"error":"not_found"}`, allocator) }

	now := s.u.now_s
	know := universe_get_knowledge(&s.u, s.ag.id, obj.id)
	o_pos, o_vel := resolve_object_heliocentric_pos(obj^, now)
	rel_p, rel_v := kepler_to_state(obj.orbit, now)
	e_pos, _ := body_heliocentric_state(.Earth, now)
	par := SOLAR_BODIES[obj.orbit.parent]
	alt_km := max(0.0, v3_len(rel_p) - par.radius_km)
	vel_kms := v3_len(rel_v)
	per_h := kepler_period_s(obj.orbit) / 3600.0
	lt := light_time_seconds(e_pos, o_pos)

	route := find_best_comm_route(&s.u, &s.ag, o_pos, obj.orbit.parent, now, s.es.weather.rf_attenuation_db)
	vis := evaluate_observation_visibility(&s.u, &s.ag, obj^, now)
	spin := analyze_object_spin(obj^)
	j2 := compute_j2_rates(obj.orbit)
	pt := evaluate_power_thermal(obj^, now)
	dp := session_dispatch_info(s, obj^)
	arc := compute_search_arc(obj^, know, now)

	// Valid operations for this target
	valid_ops := make([dynamic]Op_Kind, 0, 8, context.temp_allocator)
	if obj.alive {
		if obj.owner_agency == s.ag.id {
			if obj.kind == .Space_Station && obj.modules.supply_pct < 95.0 {
				append(&valid_ops, Op_Kind.Resupply)
			}
			if obj.kind == .Player_Probe && (obj.rad_fault || obj.in_safe_mode || obj.health_pct < 95.0) {
				append(&valid_ops, Op_Kind.Service)
			}
		} else {
			if spin.is_tumbling && (obj.kind == .Derelict_Spacecraft || obj.kind == .Asteroid) {
				append(&valid_ops, Op_Kind.Detumble)
			}
			if int(know.level) < 3 {
				append(&valid_ops, Op_Kind.Observe)
				append(&valid_ops, Op_Kind.Triangulate)
			}
			if obj.kind == .Unidentified_Object || int(know.level) < 4 || !s.science_claimed[obj.id] {
				append(&valid_ops, Op_Kind.Survey)
			}
			if obj.kind == .Artificial_Satellite && (obj.health_pct < 98.0 || obj.in_safe_mode || obj.rad_fault) { append(&valid_ops, Op_Kind.Service) }
			if obj.kind == .Asteroid {
				if !spin.is_tumbling { append(&valid_ops, Op_Kind.Mine) }
				append(&valid_ops, Op_Kind.Deflect)
			}
			if obj.kind == .Space_Debris { append(&valid_ops, Op_Kind.Salvage) }
			if obj.kind == .Comet && !obj.sample_collected { append(&valid_ops, Op_Kind.Sample) }
			if obj.kind == .Derelict_Spacecraft && !spin.is_tumbling { append(&valid_ops, Op_Kind.Repurpose) }
			if obj.kind == .Natural_Moon && obj.surface_mapped_pct < 100.0 { append(&valid_ops, Op_Kind.Map_Moon) }
			if len(valid_ops) == 0 { append(&valid_ops, Op_Kind.Observe) }
		}
	}

	b: strings.Builder
	strings.builder_init(&b, allocator)
	fmt.sbprintf(&b,
		`{{"ok":true,"id":%d,"altKm":%.2f,"velKmS":%.3f,"periodH":%.2f,"ltS":%.2f,"inEclipse":%s,"solarFlux":%.1f,"eqTempK":%.0f,"linkOk":%s,"viaRelay":%s,"relayId":%d,"dataRateKbps":%.1f,"solarConj":%s,"occultedBy":"%s","apparentMag":%.1f,"elongDeg":%.1f,"radarSnrDb":%.1f,"visChannel":"%v","spinPeriodS":%.1f,"isTumbling":%s,"detumbleDv":%.1f,"j2LanDegDay":%.3f,"j2ArgpDegDay":%.3f,"alongSigmaKm":%.2f,"crossSigmaKm":%.2f,"lostTrack":%s,"dispatchAllowed":%s,"dispatchFee":%d,"dispatchInReach":%s,"dispatchNote":"%s","validOps":[`,
		obj.id, alt_km, vel_kms, per_h, max(lt, route.total_light_time_s),
		pt.in_eclipse ? "true" : "false", pt.solar_flux_w_m2, pt.eq_temp_k,
		route.connected ? "true" : "false", route.via_relay ? "true" : "false", route.relay_id,
		route.data_rate_kbps, route.solar_conjunction ? "true" : "false", body_id_key(route.occulted_by),
		vis.apparent_mag, vis.solar_elongation_deg, vis.radar_snr_db, vis.channel,
		spin.period_s, spin.is_tumbling ? "true" : "false", spin.detumble_dv_ms,
		j2.d_lan_deg_day, j2.d_argp_deg_day, arc.along_track_km, arc.cross_track_km,
		arc.is_lost_track ? "true" : "false",
		dp.allowed ? "true" : "false", dp.fee_usd, dp.in_reach ? "true" : "false", json_escape(dp.note))

	for vk, idx in valid_ops {
		if idx > 0 { strings.write_byte(&b, ',') }
		p_std := session_plan_operation(s, vk, obj.id, .Standard)
		p_dp  := session_plan_operation(s, vk, obj.id, .Deep)
		fmt.sbprintf(&b,
			`{{"kind":"%s","title":"%s","ok":%s,"blocked":%s,"fee":%d,"durS":%d,"estPay":%d,"deepDurS":%d,"deepEstPay":%d,"canAfford":%s,"note":"%s","err":"%s"}}`,
			op_kind_to_str(vk), json_escape(p_std.title), p_std.ok ? "true" : "false",
			p_std.physical_blocked ? "true" : "false", p_std.fee_usd, p_std.duration_s, p_std.est_payout,
			p_dp.duration_s, p_dp.est_payout, p_std.can_afford ? "true" : "false",
			json_escape(p_std.note), json_escape(p_std.error_msg))
	}
	strings.write_string(&b, "]}")
	return strings.to_string(b)
}

// Trajectory planner query (real 3D Lambert porkchop + real gravity-assist slingshot + Sutton-Graves aerocapture corridor).
session_traject_plan_json :: proc(s: ^Session, dest_key: string, probe_id: u64, allocator := context.allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)

	tps_kg := 0.0
	mass_kg := 1_400.0
	area_m2 := 18.0
	if prb, ok_p := session_find_object(s, probe_id); ok_p && prb.alive {
		tps_kg = max(0.0, prb.heat_shield_kg)
		if prb.mass_kg > 50.0 { mass_kg = prb.mass_kg }
		if prb.area_m2 > 0.5 { area_m2 = prb.area_m2 }
	}

	if dest_key == "SLINGSHOT" {
		sl := evaluate_slingshot_route(.Earth, .Mars, .Jupiter)
		h_dir := plan_hohmann_transfer(.Sun, SOLAR_BODIES[.Earth].orbit.a_km, SOLAR_BODIES[.Jupiter].orbit.a_km)
		h_leg2 := plan_hohmann_transfer(.Sun, SOLAR_BODIES[.Mars].orbit.a_km, SOLAR_BODIES[.Jupiter].orbit.a_km)
		tof := h_dir.transfer_time_s + sl.extra_days * DAY_S
		sl_dv2 := min(sl.assisted_dv_ms, h_leg2.dv2_ms)
		sl_dv1 := max(0.0, sl.assisted_dv_ms - sl_dv2)
		fmt.sbprintf(&b,
			`{{"ok":true,"mode":"SLINGSHOT","dest":"Jupiter","parent":"Sun","r1":%.1f,"r2":%.1f,"dv1":%.1f,"dv2":%.1f,"totalDv":%.1f,"tofS":%.0f,"departS":%d,"arriveS":%d,"savedDv":%.1f,"isLambert":false,"supportsAero":false,"aeroViable":false,"aeroMinAlt":0,"aeroMaxAlt":0}}`,
			SOLAR_BODIES[.Earth].orbit.a_km, SOLAR_BODIES[.Jupiter].orbit.a_km, sl_dv1, sl_dv2, sl.assisted_dv_ms, tof, s.u.now_s, s.u.now_s + i64(tof), sl.dv_saved_ms)
		return strings.to_string(b)
	}

	dest, ok_d := body_id_from_key(dest_key)
	if !ok_d { dest = .Jupiter }
	is_local := dest == .Earth || dest == .Moon
	parent: Body_ID = is_local ? .Earth : .Sun
	r1 := is_local ? 6_820.0 : SOLAR_BODIES[.Earth].orbit.a_km
	r2 := dest == .Earth ? 42_164.0 : (dest == .Moon ? 384_400.0 : SOLAR_BODIES[dest].orbit.a_km)

	dv1, dv2, total_dv, tof_s: f64
	is_lambert := false
	if !is_local && dest != .Ceres {
		pk := compute_porkchop_grid(.Earth, dest, s.u.now_s)
		if pk.best_sol.ok {
			dv1 = pk.best_sol.dv_depart_ms
			dv2 = pk.best_sol.dv_arrive_ms
			total_dv = pk.best_sol.total_dv_ms
			tof_s = pk.best_sol.tof_s
			is_lambert = true
		}
	}
	if !is_lambert {
		h := plan_hohmann_transfer(parent, r1, r2)
		dv1 = h.dv1_ms
		dv2 = h.dv2_ms
		total_dv = h.total_dv_ms
		tof_s = h.transfer_time_s
	}

	supports_aero := SOLAR_BODIES[dest].atmo_top_km > 0.0 && dest != .Earth
	aero_min, aero_max := 0.0, 0.0
	aero_viable := false
	if supports_aero && tps_kg > 0.0 {
		ap := plan_aerobraking_corridor(dest, 3.2, mass_kg, area_m2, tps_kg)
		aero_viable = ap.viable
		if ap.viable {
			aero_min = max(25.0, ap.recommended_peri_alt_km - 12.0)
			aero_max = ap.recommended_peri_alt_km + 18.0
		}
	}

	fmt.sbprintf(&b,
		`{{"ok":true,"mode":"STANDARD","dest":"%s","parent":"%s","r1":%.1f,"r2":%.1f,"dv1":%.1f,"dv2":%.1f,"totalDv":%.1f,"tofS":%.0f,"departS":%d,"arriveS":%d,"savedDv":0,"isLambert":%s,"supportsAero":%s,"aeroViable":%s,"aeroMinAlt":%.1f,"aeroMaxAlt":%.1f}}`,
		body_id_key(dest), body_id_key(parent), r1, r2, dv1, dv2, total_dv, tof_s, s.u.now_s, s.u.now_s + i64(tof_s),
		is_lambert ? "true" : "false", supports_aero ? "true" : "false",
		aero_viable ? "true" : "false", aero_min, aero_max)
	return strings.to_string(b)
}

@(private="file")
instruments_to_u32 :: proc(inst: Instrument_Loadout) -> u32 {
	mask: u32 = 0
	for f in Instrument_Flag {
		if f in inst { mask |= (u32(1) << u32(f)) }
	}
	return mask
}

@(private="file")
instruments_from_u32 :: proc(mask: u32) -> Instrument_Loadout {
	inst: Instrument_Loadout
	for f in Instrument_Flag {
		if (mask & (u32(1) << u32(f))) != 0 { inst += {f} }
	}
	return inst
}

// Full-fidelity deterministic save JSON for localStorage & Proxmox cloud sync
// (schema 6, backwards-compatible; preserves agency state, launched fleet, station modules,
// active transfers, mining shuttle loops, science queue/claims, and in-flight operations).
session_export_save_json :: proc(s: ^Session, allocator := context.allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	fmt.sbprintf(&b,
		`{{"schema":6,"version":"%s","seed":%d,"epoch":%d,"nowS":%d,"historicalCutoff":%d,"agencyId":"%s","funds":%d,"dailyBurn":%d,"scienceSold":%d,"oreRevenue":%d,"passiveRevenue":%d,"relayTollRev":%d,"deepDishes":%d,"shipyards":%d,"asteroidsCaptured":%d,"discoveries":%d,"firstGrantUsed":%s,"firstSatName":"%s","opsDone":%d,"sciSoldCnt":%d,"ctrClaimed":%d,"satsLaunched":%d,"nextOpId":%d,"nextScienceId":%d,"nextDecisionId":%d,"nextObjId":%d,"nextTrId":%d,"nextShId":%d,"isruPropKg":%.2f,"triangulations":%d,"deflections":%d,"mObserve":%s,"mResearch":%s,"mContract":%s,"mLaunch":%s,"mProfitable":%s,"staffFlight":%d,"staffComms":%d,"staffSpectra":%d,"staffProp":%d,"staffAutonomy":%d`,
		ORBIT_VERSION, s.u.seed, s.u.epoch_s, s.u.now_s, s.historical_cutoff_seq,
		json_escape(s.ag.id), s.ag.funds_usd, s.ag.daily_burn_usd, s.ag.science_sold_usd,
		s.ag.ore_revenue_usd, s.ag.passive_revenue_usd, s.ag.relay_toll_revenue_usd,
		s.ag.deep_dishes_built, s.ag.shipyards_built, s.ag.asteroids_captured, s.ag.discoveries,
		s.progress.first_launch_grant_used ? "true" : "false", json_escape(s.progress.first_sat_name),
		s.progress.stats.ops_done, s.progress.stats.science_sold_count,
		s.progress.stats.contracts_claimed, s.progress.stats.sats_launched,
		s.next_op_id, s.next_science_id, s.next_decision_id,
		s.u.next_obj_id, s.es.next_transfer_id, s.es.next_shuttle_id,
		s.es.isru_propellant_kg, s.triangulations, s.deflections,
		s.progress.milestones.observe ? "true" : "false", s.progress.milestones.research ? "true" : "false",
		s.progress.milestones.contract ? "true" : "false", s.progress.milestones.launch_sat ? "true" : "false", s.progress.milestones.profitable ? "true" : "false",
		s.ag.staff[.Flight_Dynamics], s.ag.staff[.Deep_Space_Comms], s.ag.staff[.Spectroscopy],
		s.ag.staff[.Propulsion_Eng], s.ag.staff[.Autonomy_AI])

	// Owned fleet & stations (preserves all launched craft, repurposed derelicts, and station upgrades/supplies!)
	strings.write_string(&b, `,"ownedObjects":[`)
	ow_cnt := 0
	for o in s.u.objects {
		if !o.alive || o.owner_agency != s.ag.id { continue }
		if ow_cnt > 0 { strings.write_byte(&b, ',') }
		ow_cnt += 1
		fmt.sbprintf(&b,
			`{{"id":%d,"des":"%s","kind":%d,"par":"%s","a":%.4f,"e":%.6f,"i":%.6f,"lan":%.6f,"argp":%.6f,"m0":%.6f,"ep":%d,"mass":%.2f,"dry":%.2f,"propKg":%.2f,"propCap":%.2f,"cargoCap":%.2f,"rM":%.2f,"area":%.2f,"hp":%.2f,"rel":%s,"rDisc":%.2f,"rRng":%.1f,"rDish":%.2f,"rBw":%.1f,"rToll":%.2f,"dv":%.2f,"prop":%d,"pwr":%d,"pwrW":%.1f,"bat":%.2f,"batCap":%.2f,"tps":%.2f,"radH":%.3f,"radD":%.3f,"radF":%s,"safe":%s,"cryo":%s,"inst":%d,"ref":%d,"sol":%d,"hab":%d,"fdep":%d,"chub":%d,"lab":%d,"yard":%d,"sup":%.2f,"depKg":%.2f,"iceKg":%.2f,"oreKg":%.2f}}`,
			o.id, json_escape(o.designation), int(o.kind), body_id_key(o.orbit.parent),
			o.orbit.a_km, o.orbit.e, o.orbit.i_rad, o.orbit.lan_rad, o.orbit.argp_rad, o.orbit.m0_rad, o.orbit.epoch_s,
			o.mass_kg, o.dry_mass_kg, o.propellant_kg, o.propellant_cap_kg, o.cargo_cap_kg,
			o.radius_m, o.area_m2, o.health_pct, o.is_relay ? "true" : "false",
			o.relay_fee_discount_pct, o.relay_range_km, o.relay_dish_m, o.relay_bandwidth_kbps, o.relay_toll_usd_per_mb,
			o.dv_budget_ms, int(o.propulsion), int(o.power_source), o.power_w,
			o.battery_wh, o.battery_cap_wh, o.heat_shield_kg, o.rad_hardening, o.rad_dose_krad,
			o.rad_fault ? "true" : "false", o.in_safe_mode ? "true" : "false", o.cryo_propellant ? "true" : "false",
			instruments_to_u32(o.instruments),
			o.modules.refinery, o.modules.solar_array, o.modules.hab, o.modules.fuel_depot,
			o.modules.comms_hub, o.modules.lab, o.modules.shipyard, o.modules.supply_pct,
			o.modules.propellant_depot_kg, o.modules.water_ice_stock_kg, o.modules.ore_stock_kg)
	}

	// Active interplanetary transfers
	strings.write_string(&b, `],"transfers":[`)
	tr_cnt := 0
	for tr in s.es.transfers {
		if tr.completed { continue }
		if tr_cnt > 0 { strings.write_byte(&b, ',') }
		tr_cnt += 1
		fmt.sbprintf(&b,
			`{{"id":%d,"probeId":%d,"orig":"%s","dest":"%s","destObj":%d,"depS":%d,"arrS":%d,"dv1":%.2f,"dv2":%.2f,"err":%.6f,"corr":%s,"aero":%s,"periAlt":%.2f}}`,
			tr.id, tr.probe_id, body_id_key(tr.origin_body), body_id_key(tr.dest_body), tr.dest_object_id,
			tr.depart_s, tr.arrive_s, tr.dv_depart_ms, tr.dv_capture_ms, tr.burn_error_frac,
			tr.correction_queued ? "true" : "false", tr.target_aerocapture ? "true" : "false", tr.target_peri_alt_km)
	}

	// Active automated mining shuttle loops
	strings.write_string(&b, `],"shuttles":[`)
	sh_cnt := 0
	for sh in s.es.shuttle_loops {
		if !sh.active { continue }
		if sh_cnt > 0 { strings.write_byte(&b, ',') }
		sh_cnt += 1
		fmt.sbprintf(&b,
			`{{"id":%d,"probeId":%d,"astId":%d,"stnId":%d,"lastS":%d,"intS":%d,"kg":%.1f,"totKg":%.1f,"totRev":%d}}`,
			sh.id, sh.probe_id, sh.asteroid_id, sh.station_id, sh.last_haul_s, sh.interval_s,
			sh.kg_per_trip, sh.total_hauled_kg, sh.total_revenue_usd)
	}

	// Queued unsold science packages
	strings.write_string(&b, `],"scienceQueue":[`)
	for p, i in s.science_queue {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"id":%d,"objId":%d,"name":"%s","spec":"%s","amt":%d}}`,
			p.id, p.obj_id, json_escape(p.name), json_escape(p.spectral), p.amount_usd)
	}

	// Claimed science object IDs (prevents reload re-farming exploit)
	strings.write_string(&b, `],"scienceClaimed":[`)
	sc_cnt := 0
	for oid, claimed in s.science_claimed {
		if !claimed { continue }
		if sc_cnt >= 4096 { break }
		if sc_cnt > 0 { strings.write_byte(&b, ',') }
		sc_cnt += 1
		fmt.sbprintf(&b, `%d`, oid)
	}

	// Active timed operations
	strings.write_string(&b, `],"operations":[`)
	op_cnt := 0
	for op in s.operations {
		if op.completed { continue }
		if op_cnt > 0 { strings.write_byte(&b, ',') }
		op_cnt += 1
		fmt.sbprintf(&b,
			`{{"id":%d,"kind":"%s","mode":"%s","objId":%d,"objName":"%s","title":"%s","actorName":"%s","actorId":%d,"fee":%d,"startS":%d,"endS":%d,"durS":%d,"estPay":%d}}`,
			op.id, op_kind_to_str(op.kind), op.mode == .Deep ? "deep" : "standard",
			op.obj_id, json_escape(op.obj_name), json_escape(op.title), json_escape(op.actor_name),
			op.actor_id, op.fee_usd, op.start_s, op.end_s, op.duration_s, op.est_payout)
	}

	strings.write_string(&b, "]}")
	return strings.to_string(b)
}

session_import_save_json :: proc(s: ^Session, raw: string) -> bool {
	schema_i, ok_schema := json_extract_i64(raw, "schema")
	if !ok_schema || schema_i != 6 { return false }
	seed_i, ok_seed := json_extract_i64(raw, "seed")
	now_i, ok_now   := json_extract_i64(raw, "nowS")
	if !ok_seed || !ok_now || now_i <= 0 { return false }

	epoch_i, ok_ep := json_extract_i64(raw, "epoch")
	session_destroy(s)
	s^ = session_init(u64(max(i64(1), seed_i)), 0, ok_ep && epoch_i > 0 ? epoch_i : now_i)
	s.u.now_s = now_i

	if aid, ok_a := json_extract_string(raw, "agencyId"); ok_a && len(aid) > 0 {
		session_set_callsign(s, aid)
	}
	if v, ok := json_extract_i64(raw, "historicalCutoff"); ok  { s.historical_cutoff_seq = u64(max(i64(0), v)) }
	if v, ok := json_extract_i64(raw, "funds"); ok { s.ag.funds_usd = clamp(v, i64(0), i64(1_000_000_000_000)) }
	if v, ok := json_extract_i64(raw, "dailyBurn"); ok         { s.ag.daily_burn_usd = v }
	if v, ok := json_extract_i64(raw, "scienceSold"); ok       { s.ag.science_sold_usd = v }
	if v, ok := json_extract_i64(raw, "oreRevenue"); ok        { s.ag.ore_revenue_usd = v }
	if v, ok := json_extract_i64(raw, "passiveRevenue"); ok    { s.ag.passive_revenue_usd = v }
	if v, ok := json_extract_i64(raw, "relayTollRev"); ok      { s.ag.relay_toll_revenue_usd = v }
	if v, ok := json_extract_i64(raw, "deepDishes"); ok        { s.ag.deep_dishes_built = max(0, min(12, int(v))) }
	if v, ok := json_extract_i64(raw, "shipyards"); ok         { s.ag.shipyards_built = max(0, int(v)) }
	if v, ok := json_extract_i64(raw, "asteroidsCaptured"); ok { s.ag.asteroids_captured = max(0, int(v)) }
	if v, ok := json_extract_i64(raw, "discoveries"); ok       { s.ag.discoveries = max(0, int(v)) }
	if v, ok := json_extract_bool(raw, "firstGrantUsed"); ok   { s.progress.first_launch_grant_used = v }
	if fn, ok := json_extract_string(raw, "firstSatName"); ok && len(fn) > 0 {
		delete(s.progress.first_sat_name)
		s.progress.first_sat_name = strings.clone(fn)
	}
	if v, ok := json_extract_i64(raw, "opsDone"); ok        { s.progress.stats.ops_done = max(0, int(v)) }
	if v, ok := json_extract_i64(raw, "sciSoldCnt"); ok     { s.progress.stats.science_sold_count = max(0, int(v)) }
	if v, ok := json_extract_i64(raw, "ctrClaimed"); ok     { s.progress.stats.contracts_claimed = max(0, int(v)) }
	if v, ok := json_extract_i64(raw, "satsLaunched"); ok   { s.progress.stats.sats_launched = max(0, int(v)) }
	if v, ok := json_extract_i64(raw, "nextOpId"); ok       { s.next_op_id = u64(max(i64(1), v)) }
	if v, ok := json_extract_i64(raw, "nextScienceId"); ok  { s.next_science_id = u64(max(i64(1), v)) }
	if v, ok := json_extract_i64(raw, "nextDecisionId"); ok { s.next_decision_id = u64(max(i64(1), v)) }
	if v, ok := json_extract_i64(raw, "nextObjId"); ok      { s.u.next_obj_id = max(s.u.next_obj_id, u64(max(i64(1), v))) }
	if v, ok := json_extract_i64(raw, "nextTrId"); ok       { s.es.next_transfer_id = max(s.es.next_transfer_id, u64(max(i64(1), v))) }
	if v, ok := json_extract_i64(raw, "nextShId"); ok       { s.es.next_shuttle_id = max(s.es.next_shuttle_id, u64(max(i64(1), v))) }
	if v, ok := json_extract_f64(raw, "isruPropKg"); ok && !math.is_nan(v) && !math.is_inf(v, 0) { s.es.isru_propellant_kg = max(0.0, v) }
	if v, ok := json_extract_i64(raw, "triangulations"); ok { s.triangulations = max(0, int(v)) }
	if v, ok := json_extract_i64(raw, "deflections"); ok    { s.deflections = max(0, int(v)) }
	if v, ok := json_extract_bool(raw, "mObserve"); ok      { s.progress.milestones.observe = v }
	if v, ok := json_extract_bool(raw, "mResearch"); ok     { s.progress.milestones.research = v }
	if v, ok := json_extract_bool(raw, "mContract"); ok     { s.progress.milestones.contract = v }
	if v, ok := json_extract_bool(raw, "mLaunch"); ok       { s.progress.milestones.launch_sat = v }
	if v, ok := json_extract_bool(raw, "mProfitable"); ok   { s.progress.milestones.profitable = v }
	if v, ok := json_extract_i64(raw, "staffFlight"); ok    { s.ag.staff[.Flight_Dynamics] = clamp(int(v), 1, staff_role_cap(.Flight_Dynamics)) }
	if v, ok := json_extract_i64(raw, "staffComms"); ok     { s.ag.staff[.Deep_Space_Comms] = clamp(int(v), 1, staff_role_cap(.Deep_Space_Comms)) }
	if v, ok := json_extract_i64(raw, "staffSpectra"); ok   { s.ag.staff[.Spectroscopy] = clamp(int(v), 0, staff_role_cap(.Spectroscopy)) }
	if v, ok := json_extract_i64(raw, "staffProp"); ok      { s.ag.staff[.Propulsion_Eng] = clamp(int(v), 1, staff_role_cap(.Propulsion_Eng)) }
	if v, ok := json_extract_i64(raw, "staffAutonomy"); ok  { s.ag.staff[.Autonomy_AI] = clamp(int(v), 1, staff_role_cap(.Autonomy_AI)) }

	// Reconstruct commissioned 70m Deep Space Network ground dishes
	for d := 1; d <= s.ag.deep_dishes_built; d += 1 {
		lon := math.mod(-116.8 + f64(d) * 120.0 + 180.0, 360.0) - 180.0
		append(&s.ag.ground_stations, Ground_Station{
			name = fmt.aprintf("DSN-70M Station #%d", d), longitude_deg = lon, dish_m = 70.0, radar_range_km = 500_000_000.0,
		})
	}

	// Restore agency-owned fleet & stations (launched probes, repurposed derelicts, station refineries/supplies)
	if ow_arr, has_ow := json_extract_raw_object(raw, "ownedObjects", context.temp_allocator); has_ow {
		items := json_array_objects(ow_arr, context.temp_allocator)
		for it in items {
			oid_i, ok_id := json_extract_i64(it, "id")
			if !ok_id || oid_i <= 0 { continue }
			oid := u64(oid_i)
			des, _ := json_extract_string(it, "des")
			if len(des) == 0 { des = fmt.tprintf("CRAFT-%03d", oid) }
			kind_i, _ := json_extract_i64(it, "kind")
			kind := Object_Kind(clamp(int(kind_i), 0, len(Object_Kind) - 1))
			if kind != .Player_Probe && kind != .Space_Station { kind = .Player_Probe }
			par_s, _ := json_extract_string(it, "par")
			par, ok_par := body_id_from_key(par_s)
			if !ok_par { par = .Earth }

			a_km, _ := json_extract_f64(it, "a")
			ecc, _  := json_extract_f64(it, "e")
			inc, _  := json_extract_f64(it, "i")
			lan, _  := json_extract_f64(it, "lan")
			argp, _ := json_extract_f64(it, "argp")
			m0, _   := json_extract_f64(it, "m0")
			ep_i, ok_oep := json_extract_i64(it, "ep")
			if a_km == 0.0 || math.is_nan(a_km) || math.is_inf(a_km, 0) { a_km = 7_050.0 }
			if math.is_nan(ecc) || math.is_inf(ecc, 0) || ecc < 0.0 { ecc = 0.002 }
			orb := Kepler_Elements{par, a_km, ecc, inc, lan, argp, m0, ok_oep && ep_i > 0 ? ep_i : now_i}

			mass, _     := json_extract_f64(it, "mass")
			dry, _      := json_extract_f64(it, "dry")
			prop_kg, _  := json_extract_f64(it, "propKg")
			prop_cap, _ := json_extract_f64(it, "propCap")
			cargo, _    := json_extract_f64(it, "cargoCap")
			rad_m, _    := json_extract_f64(it, "rM")
			area, _     := json_extract_f64(it, "area")
			hp, ok_hp   := json_extract_f64(it, "hp")
			is_rel, _   := json_extract_bool(it, "rel")
			r_disc, _   := json_extract_f64(it, "rDisc")
			r_rng, _    := json_extract_f64(it, "rRng")
			r_dish, _   := json_extract_f64(it, "rDish")
			r_bw, _     := json_extract_f64(it, "rBw")
			r_toll, _   := json_extract_f64(it, "rToll")
			dv, _       := json_extract_f64(it, "dv")
			prop_i, _   := json_extract_i64(it, "prop")
			pwr_i, _    := json_extract_i64(it, "pwr")
			pwr_w, _    := json_extract_f64(it, "pwrW")
			bat, _      := json_extract_f64(it, "bat")
			bat_cap, _  := json_extract_f64(it, "batCap")
			tps, _      := json_extract_f64(it, "tps")
			rad_h, _    := json_extract_f64(it, "radH")
			rad_d, _    := json_extract_f64(it, "radD")
			rad_f, _    := json_extract_bool(it, "radF")
			safe_m, _   := json_extract_bool(it, "safe")
			cryo, _     := json_extract_bool(it, "cryo")
			inst_i, _   := json_extract_i64(it, "inst")
			m_ref, _    := json_extract_i64(it, "ref")
			m_sol, _    := json_extract_i64(it, "sol")
			m_hab, _    := json_extract_i64(it, "hab")
			m_fdep, _   := json_extract_i64(it, "fdep")
			m_chub, _   := json_extract_i64(it, "chub")
			m_lab, _    := json_extract_i64(it, "lab")
			m_yard, _   := json_extract_i64(it, "yard")
			m_sup, _    := json_extract_f64(it, "sup")
			m_dep, _    := json_extract_f64(it, "depKg")
			m_ice, _    := json_extract_f64(it, "iceKg")
			m_ore, _    := json_extract_f64(it, "oreKg")

			target_obj: ^Space_Object = nil
			if existing, ok_ex := universe_find_object(&s.u, oid); ok_ex {
				target_obj = existing
			} else if kind == .Space_Station {
				for &ex_o in s.u.objects {
					if ex_o.alive && ex_o.kind == .Space_Station && ex_o.owner_agency == s.ag.id && ex_o.designation == des {
						target_obj = &ex_o
						break
					}
				}
			}

			if target_obj != nil {
				delete(target_obj.designation)
				target_obj.designation = strings.clone(des)
				delete(target_obj.owner_agency)
				target_obj.owner_agency = strings.clone(s.ag.id)
				target_obj.kind = kind
				target_obj.true_kind = kind
				target_obj.orbit = orb
				if mass > 0 { target_obj.mass_kg = mass }
				if dry > 0 { target_obj.dry_mass_kg = dry }
				target_obj.propellant_kg = max(0.0, prop_kg)
				if prop_cap > 0 { target_obj.propellant_cap_kg = prop_cap }
				if cargo > 0 { target_obj.cargo_cap_kg = cargo }
				if rad_m > 0 { target_obj.radius_m = rad_m }
				if area > 0 { target_obj.area_m2 = area }
				target_obj.health_pct = ok_hp ? clamp(hp, 0.0, 100.0) : 100.0
				target_obj.is_relay = is_rel
				target_obj.relay_fee_discount_pct = r_disc
				if r_rng > 0 { target_obj.relay_range_km = r_rng }
				if r_dish > 0 { target_obj.relay_dish_m = r_dish }
				if r_bw > 0 { target_obj.relay_bandwidth_kbps = r_bw }
				target_obj.relay_toll_usd_per_mb = r_toll
				target_obj.dv_budget_ms = max(0.0, dv)
				target_obj.propulsion = Propulsion_Type(clamp(int(prop_i), 0, len(Propulsion_Type) - 1))
				target_obj.power_source = Power_Source(clamp(int(pwr_i), 0, len(Power_Source) - 1))
				if pwr_w > 0 { target_obj.power_w = pwr_w }
				target_obj.battery_wh = max(0.0, bat)
				if bat_cap > 0 { target_obj.battery_cap_wh = bat_cap }
				target_obj.heat_shield_kg = max(0.0, tps)
				target_obj.rad_hardening = clamp(rad_h, 0.0, 0.90)
				target_obj.rad_dose_krad = max(0.0, rad_d)
				target_obj.rad_fault = rad_f
				target_obj.in_safe_mode = safe_m
				target_obj.cryo_propellant = cryo
				target_obj.instruments = instruments_from_u32(u32(max(i64(0), inst_i)))
				target_obj.modules = Station_Modules{
					refinery = max(0, int(m_ref)), solar_array = max(0, int(m_sol)), hab = max(0, int(m_hab)),
					fuel_depot = max(0, int(m_fdep)), comms_hub = max(0, int(m_chub)), lab = max(0, int(m_lab)),
					shipyard = max(0, int(m_yard)), supply_pct = clamp(m_sup, 0.0, 100.0),
					propellant_depot_kg = max(0.0, m_dep), water_ice_stock_kg = max(0.0, m_ice), ore_stock_kg = max(0.0, m_ore),
				}
				target_obj.alive = true
			} else {
				s.u.next_obj_id = max(s.u.next_obj_id, oid + 1)
				new_obj := Space_Object{
					id                     = oid,
					designation            = strings.clone(des),
					unid_code              = fmt.aprintf("UNID-%04d", oid),
					kind                   = kind,
					true_kind              = kind,
					orbit                  = orb,
					mass_kg                = mass > 0 ? mass : 600.0,
					dry_mass_kg            = dry > 0 ? dry : 400.0,
					propellant_kg          = max(0.0, prop_kg),
					propellant_cap_kg      = prop_cap > 0 ? prop_cap : max(500.0, prop_kg),
					cargo_cap_kg           = cargo > 0 ? cargo : 500.0,
					radius_m               = rad_m > 0 ? rad_m : (kind == .Space_Station ? 24.0 : 4.2),
					area_m2                = area > 0 ? area : (kind == .Space_Station ? 450.0 : 12.0),
					cd                     = 2.2,
					albedo                 = 0.48,
					spectral               = .A_Artificial_Alloy,
					health_pct             = ok_hp ? clamp(hp, 0.0, 100.0) : 100.0,
					owner_agency           = strings.clone(s.ag.id),
					is_relay               = is_rel,
					relay_fee_discount_pct = r_disc,
					relay_range_km         = r_rng > 0 ? r_rng : (is_rel ? 1_000_000_000.0 : 500_000.0),
					relay_dish_m           = r_dish > 0 ? r_dish : (is_rel ? 6.5 : 1.5),
					relay_bandwidth_kbps   = r_bw > 0 ? r_bw : (is_rel ? 240.0 : 45.0),
					relay_toll_usd_per_mb  = r_toll,
					transponder_sig        = fmt.aprintf("POS-%s-%04d", s.ag.id, oid),
					dv_budget_ms           = max(0.0, dv),
					propulsion             = Propulsion_Type(clamp(int(prop_i), 0, len(Propulsion_Type) - 1)),
					power_source           = Power_Source(clamp(int(pwr_i), 0, len(Power_Source) - 1)),
					power_w                = pwr_w > 0 ? pwr_w : 5_000.0,
					battery_wh             = max(0.0, bat),
					battery_cap_wh         = bat_cap > 0 ? bat_cap : 500.0,
					heat_shield_kg         = max(0.0, tps),
					rad_hardening          = clamp(rad_h, 0.0, 0.90),
					rad_dose_krad          = max(0.0, rad_d),
					rad_fault              = rad_f,
					in_safe_mode           = safe_m,
					cryo_propellant        = cryo,
					instruments            = instruments_from_u32(u32(max(i64(0), inst_i))),
					autonomy_rules         = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode},
					autonomy_cfg           = default_autonomy_config(),
					modules                = Station_Modules{
						refinery = max(0, int(m_ref)), solar_array = max(0, int(m_sol)), hab = max(0, int(m_hab)),
						fuel_depot = max(0, int(m_fdep)), comms_hub = max(0, int(m_chub)), lab = max(0, int(m_lab)),
						shipyard = max(0, int(m_yard)), supply_pct = clamp(m_sup, 0.0, 100.0),
						propellant_depot_kg = max(0.0, m_dep), water_ice_stock_kg = max(0.0, m_ice), ore_stock_kg = max(0.0, m_ore),
					},
					alive = true,
				}
				append(&s.u.objects, new_obj)
				s.u.id_to_index[oid] = len(s.u.objects) - 1
				universe_set_knowledge(&s.u, s.ag.id, Catalog_Entry{
					object_id = oid, level = .Identified, sigma_km = 0.02, last_observed_s = now_i,
					observation_count = 1, catalogued = true, notes = "restored_from_save",
				})
			}
		}
	}

	// Restore active transfers
	if tr_arr, has_tr := json_extract_raw_object(raw, "transfers", context.temp_allocator); has_tr {
		for it in json_array_objects(tr_arr, context.temp_allocator) {
			tid_i, _ := json_extract_i64(it, "id")
			pid_i, _ := json_extract_i64(it, "probeId")
			if pid_i <= 0 { continue }
			orig_s, _ := json_extract_string(it, "orig")
			dest_s, _ := json_extract_string(it, "dest")
			orig_b, _ := body_id_from_key(orig_s)
			dest_b, _ := body_id_from_key(dest_s)
			dobj_i, _ := json_extract_i64(it, "destObj")
			dep_s, _  := json_extract_i64(it, "depS")
			arr_s, _  := json_extract_i64(it, "arrS")
			dv1, _    := json_extract_f64(it, "dv1")
			dv2, _    := json_extract_f64(it, "dv2")
			berr, _   := json_extract_f64(it, "err")
			corr, _   := json_extract_bool(it, "corr")
			aero, _   := json_extract_bool(it, "aero")
			palt, _   := json_extract_f64(it, "periAlt")
			tr_orb, ok_orb := build_continuous_transfer_orbit(orig_b, dest_b, dep_s, arr_s)
			tid := u64(max(i64(1), tid_i))
			s.es.next_transfer_id = max(s.es.next_transfer_id, tid + 1)
			append(&s.es.transfers, Active_Transfer{
				id = tid, probe_id = u64(pid_i), agency_id = strings.clone(s.ag.id),
				origin_body = orig_b, dest_body = dest_b, dest_object_id = u64(max(i64(0), dobj_i)),
				depart_s = dep_s, arrive_s = arr_s, dv_depart_ms = max(0.0, dv1), dv_capture_ms = max(0.0, dv2),
				rules = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Evade_Conjunction},
				transfer_orbit = tr_orb, use_transfer_orbit = ok_orb,
				burn_error_frac = berr, correction_queued = corr,
				target_aerocapture = aero, target_peri_alt_km = palt > 0 ? palt : 50.0,
			})
		}
	}

	// Restore active mining shuttle loops
	if sh_arr, has_sh := json_extract_raw_object(raw, "shuttles", context.temp_allocator); has_sh {
		for it in json_array_objects(sh_arr, context.temp_allocator) {
			lid_i, _ := json_extract_i64(it, "id")
			pid_i, _ := json_extract_i64(it, "probeId")
			aid_i, _ := json_extract_i64(it, "astId")
			sid_i, _ := json_extract_i64(it, "stnId")
			if pid_i <= 0 || aid_i <= 0 || sid_i <= 0 { continue }
			last_s, _ := json_extract_i64(it, "lastS")
			int_s, _  := json_extract_i64(it, "intS")
			kg, _     := json_extract_f64(it, "kg")
			tot_kg, _ := json_extract_f64(it, "totKg")
			tot_rv, _ := json_extract_i64(it, "totRev")
			lid := u64(max(i64(1), lid_i))
			s.es.next_shuttle_id = max(s.es.next_shuttle_id, lid + 1)
			append(&s.es.shuttle_loops, Mining_Shuttle_Loop{
				id = lid, probe_id = u64(pid_i), asteroid_id = u64(aid_i), station_id = u64(sid_i),
				agency_id = strings.clone(s.ag.id), last_haul_s = last_s > 0 ? last_s : now_i,
				interval_s = int_s > 0 ? int_s : 86_400, kg_per_trip = clamp(kg, 500.0, 8_000.0),
				total_hauled_kg = max(0.0, tot_kg), total_revenue_usd = max(i64(0), tot_rv), active = true,
			})
		}
	}

	// Restore queued science packages
	if sq_arr, has_sq := json_extract_raw_object(raw, "scienceQueue", context.temp_allocator); has_sq {
		for it in json_array_objects(sq_arr, context.temp_allocator) {
			pid_i, _ := json_extract_i64(it, "id")
			oid_i, _ := json_extract_i64(it, "objId")
			nm, _    := json_extract_string(it, "name")
			sp, _    := json_extract_string(it, "spec")
			amt, _   := json_extract_i64(it, "amt")
			if amt <= 0 { continue }
			pid := u64(max(i64(1), pid_i))
			s.next_science_id = max(s.next_science_id, pid + 1)
			append(&s.science_queue, Science_Package{
				id = pid, obj_id = u64(max(i64(0), oid_i)),
				name = strings.clone(nm), spectral = strings.clone(sp), amount_usd = amt,
			})
			s.ag.unsold_science_usd += amt
		}
	}

	// Restore claimed science object IDs
	if sc_arr, has_sc := json_extract_raw_object(raw, "scienceClaimed", context.temp_allocator); has_sc {
		for oid in json_array_u64s(sc_arr, context.temp_allocator) {
			if oid > 0 { s.science_claimed[oid] = true }
		}
	}

	// Restore active timed operations
	if op_arr, has_op := json_extract_raw_object(raw, "operations", context.temp_allocator); has_op {
		for it in json_array_objects(op_arr, context.temp_allocator) {
			opid_i, _ := json_extract_i64(it, "id")
			ks, _     := json_extract_string(it, "kind")
			k, ok_k   := op_kind_from_str(ks)
			if !ok_k { continue }
			ms, _     := json_extract_string(it, "mode")
			oid_i, _  := json_extract_i64(it, "objId")
			oname, _  := json_extract_string(it, "objName")
			title, _  := json_extract_string(it, "title")
			aname, _  := json_extract_string(it, "actorName")
			aid_i, _  := json_extract_i64(it, "actorId")
			fee, _    := json_extract_i64(it, "fee")
			st_s, _   := json_extract_i64(it, "startS")
			en_s, _   := json_extract_i64(it, "endS")
			du_s, _   := json_extract_i64(it, "durS")
			epay, _   := json_extract_i64(it, "estPay")
			opid := u64(max(i64(1), opid_i))
			s.next_op_id = max(s.next_op_id, opid + 1)
			append(&s.operations, Timed_Operation{
				id = opid, kind = k, mode = ms == "deep" ? .Deep : .Standard,
				obj_id = u64(max(i64(0), oid_i)), obj_name = strings.clone(oname),
				title = strings.clone(title), actor_name = strings.clone(aname),
				actor_id = u64(max(i64(0), aid_i)), fee_usd = max(i64(0), fee),
				start_s = st_s, end_s = en_s, duration_s = max(i64(1), du_s), est_payout = max(i64(0), epay),
			})
		}
	}

	session_rebuild_index(s)
	session_evaluate_progress(s)
	s.state_rev += 1
	return true
}

// Single clean command dispatcher callable from native Odin tests OR from JS via 0rb1t-core.wasm!
session_dispatch_json :: proc(s: ^Session, cmd_json: string, allocator := context.allocator) -> string {
	cmd, ok_c := json_extract_string(cmd_json, "cmd")
	if !ok_c { return strings.clone(`{"ok":false,"error":"missing_cmd"}`, allocator) }

	switch cmd {
	case "get_bodies":
		return bodies_catalog_json(allocator)
	case "get_dossiers":
		return dossiers_to_json(allocator)
	case "get_realsky_catalog":
		return session_realsky_catalog_json(s, allocator)
	case "get_snapshot":
		return session_snapshot_json(s, allocator)
	case "get_object_detail":
		oid, _ := json_extract_i64(cmd_json, "objId")
		return session_object_detail_json(s, u64(max(i64(0), oid)), allocator)
	case "export_save":
		return session_export_save_json(s, allocator)
	case "import_save":
		ok := session_import_save_json(s, cmd_json)
		if !ok { return strings.clone(`{"ok":false,"error":"Unsupported save schema version or invalid save fields."}`, allocator) }
		return fmt.aprintf(`{{"ok":true,"rev":%d}}`, s.state_rev, allocator = allocator)
	case "reset":
		seed_i, has_s := json_extract_i64(cmd_json, "seed")
		now_i, _ := json_extract_i64(cmd_json, "nowS")
		session_destroy(s)
		s^ = session_init(has_s && seed_i > 0 ? u64(seed_i) : 2026, 7, now_i)
		return fmt.aprintf(`{{"ok":true,"rev":%d}}`, s.state_rev, allocator = allocator)

	case "sync_realtime":
		now_s, ok_n := json_extract_i64(cmd_json, "nowS")
		if !ok_n || now_s <= 0 {
			return strings.clone(`{"ok":false,"msg":"Valid real-time nowS timestamp required."}`, allocator)
		}
		if now_s <= s.u.now_s {
			return fmt.aprintf(
				`{{"ok":true,"rev":%d,"nowS":%d,"elapsedS":0,"netFunds":0,"burn":0,"passive":0,"opsCompleted":0,"newEvents":0}}`,
				s.state_rev, s.u.now_s, allocator = allocator)
		}
		target_s := min(now_s, s.u.now_s + 90 * DAY_S)
		dig := session_advance(s, target_s)
		return fmt.aprintf(
			`{{"ok":true,"rev":%d,"nowS":%d,"elapsedS":%d,"netFunds":%d,"burn":%d,"passive":%d,"opsCompleted":%d,"newEvents":%d}}`,
			s.state_rev, s.u.now_s, dig.elapsed_s, dig.net_funds_usd, dig.burn_usd, dig.passive_usd, dig.ops_completed, dig.new_event_count,
			allocator = allocator)

	case "reanchor_realtime":
		now_s, ok_n := json_extract_i64(cmd_json, "nowS")
		if !ok_n || now_s <= 0 {
			return strings.clone(`{"ok":false,"msg":"Valid real-time nowS timestamp required."}`, allocator)
		}
		session_reanchor_realtime(s, now_s)
		return fmt.aprintf(`{{"ok":true,"rev":%d,"nowS":%d}}`, s.state_rev, s.u.now_s, allocator = allocator)

	case "advance":
		target_s, ok_t := json_extract_i64(cmd_json, "targetS")
		if !ok_t {
			dt_s, _ := json_extract_i64(cmd_json, "dtS")
			target_s = s.u.now_s + dt_s
		}
		chk := validate_clock_step(s.clock_policy, target_s - s.u.now_s)
		if !chk.allowed {
			return fmt.aprintf(`{{"ok":false,"msg":"%s"}}`, json_escape(chk.reason), allocator = allocator)
		}
		dig := session_advance(s, target_s)
		return fmt.aprintf(
			`{{"ok":true,"rev":%d,"nowS":%d,"elapsedS":%d,"netFunds":%d,"burn":%d,"passive":%d,"opsCompleted":%d,"newEvents":%d}}`,
			s.state_rev, s.u.now_s, dig.elapsed_s, dig.net_funds_usd, dig.burn_usd, dig.passive_usd, dig.ops_completed, dig.new_event_count,
			allocator = allocator)

	case "start_op":
		kind_s, _ := json_extract_string(cmd_json, "kind")
		mode_s, _ := json_extract_string(cmd_json, "mode")
		oid, _    := json_extract_i64(cmd_json, "objId")
		k, ok_k   := op_kind_from_str(kind_s)
		if !ok_k { return strings.clone(`{"ok":false,"msg":"Unsupported operation kind."}`, allocator) }
		mode: Op_Mode = mode_s == "deep" ? .Deep : .Standard
		op_id, ok, msg := session_start_operation(s, k, u64(max(i64(0), oid)), mode)
		return fmt.aprintf(`{{"ok":%s,"opId":%d,"rev":%d,"msg":"%s"}}`, ok ? "true" : "false", op_id, s.state_rev, json_escape(msg), allocator = allocator)

	case "sell_science":
		cnt, tot, ok, msg := session_sell_science(s)
		return fmt.aprintf(`{{"ok":%s,"count":%d,"total":%d,"rev":%d,"msg":"%s"}}`, ok ? "true" : "false", cnt, tot, s.state_rev, json_escape(msg), allocator = allocator)

	case "accept_contract":
		cid, _ := json_extract_i64(cmd_json, "contractId")
		for &c in s.ag.contracts {
			if c.id == u64(cid) && !c.completed {
				c.accepted = true
				s.state_rev += 1
				return fmt.aprintf(`{{"ok":true,"targetId":%d,"rev":%d,"msg":"Accepted #%d: %s"}}`, c.target_id, s.state_rev, c.id, json_escape(c.title), allocator = allocator)
			}
		}
		return strings.clone(`{"ok":false,"msg":"Contract not found."}`, allocator)

	case "claim_contract":
		cid, _ := json_extract_i64(cmd_json, "contractId")
		for c, idx in s.ag.contracts {
			if c.id == u64(cid) {
				ok, msg := agency_claim_contract(&s.u, &s.ag, idx, s.u.now_s)
				if ok {
					s.progress.stats.contracts_claimed += 1
					session_evaluate_progress(s)
					s.state_rev += 1
				}
				return fmt.aprintf(`{{"ok":%s,"rev":%d,"msg":"%s"}}`, ok ? "true" : "false", s.state_rev, json_escape(msg), allocator = allocator)
			}
		}
		return strings.clone(`{"ok":false,"msg":"Contract not found."}`, allocator)

	case "rotate_contracts":
		agency_refresh_contracts(&s.u, &s.ag)
		s.state_rev += 1
		return fmt.aprintf(`{{"ok":true,"rev":%d,"msg":"Refreshed agency contract board."}}`, s.state_rev, allocator = allocator)

	case "eval_blueprint":
		bp, tb := parse_blueprint_from_json(cmd_json)
		m, grant := session_eval_blueprint_with_grant(s, bp, tb)
		_, prov := best_relay_discount_pct(&s.u, s.ag.id, tb)
		return fmt.aprintf(
			`{{"ok":true,"dry":%.0f,"wet":%.0f,"isp":%.0f,"dv":%.0f,"thrustN":%.1f,"power1AuW":%.0f,"baseCost":%d,"dsnSavings":%d,"relayPct":%.0f,"relayProv":"%s","firstLaunchGrant":%d,"finalCost":%d,"maxCap":%.0f,"fits":%s}}`,
			m.dry_mass_kg, m.wet_mass_kg, m.isp_s, m.delta_v_ms, m.thrust_n, m.power_1au_w,
			m.base_cost_usd, m.dsn_ops_savings_usd, m.relay_discount_pct, json_escape(prov),
			grant, m.final_cost_usd, m.max_payload_kg, m.fits_launcher ? "true" : "false",
			allocator = allocator)

	case "deploy_blueprint":
		bp, tb := parse_blueprint_from_json(cmd_json)
		oid, ok, msg := session_deploy_blueprint(s, bp, tb)
		return fmt.aprintf(`{{"ok":%s,"objId":%d,"rev":%d,"msg":"%s"}}`, ok ? "true" : "false", oid, s.state_rev, json_escape(msg), allocator = allocator)

	case "traject_plan":
		dest_s, _ := json_extract_string(cmd_json, "dest")
		pid, _    := json_extract_i64(cmd_json, "probeId")
		return session_traject_plan_json(s, dest_s, u64(max(i64(0), pid)), allocator)

	case "queue_command":
		pid, _    := json_extract_i64(cmd_json, "probeId")
		ckind, _  := json_extract_string(cmd_json, "kind")
		dest_s, _ := json_extract_string(cmd_json, "destBody")
		tof, _    := json_extract_f64(cmd_json, "tof")
		dv1, _    := json_extract_f64(cmd_json, "dv1")
		dv2, _    := json_extract_f64(cmd_json, "dv2")
		aero, _   := json_extract_bool(cmd_json, "useAerocapture")
		dest_b, _ := body_id_from_key(dest_s)

		if ckind == "SAFE_RECOVER" {
			if prb, ok_p := session_find_object(s, u64(max(i64(0), pid))); ok_p && prb.alive {
				acfg := effective_autonomy_cfg(prb.autonomy_cfg)
				if acfg.max_rad_dose_krad > 0 && prb.rad_dose_krad >= acfg.max_rad_dose_krad { return strings.clone(`{"ok":false,"error":"Radiation dose remains above the safe recovery limit."}`, allocator) }
				if prb.battery_cap_wh > 0 && prb.battery_wh <= 0 { return strings.clone(`{"ok":false,"error":"Battery depleted; recovery requires available charge."}`, allocator) }
				prb.in_safe_mode = false
				prb.rad_fault = false
				if prb.battery_cap_wh > 0 { prb.battery_wh = max(prb.battery_wh, prb.battery_cap_wh * max(0.45, (acfg.min_battery_reserve_pct + 5.0) / 100.0)) }
				s.state_rev += 1
				return fmt.aprintf(`{{"ok":true,"rev":%d,"msg":"%s rebooted out of safe mode."}}`, s.state_rev, json_escape(prb.designation), allocator = allocator)
			}
			return strings.clone(`{"ok":false,"msg":"Probe not found."}`, allocator)
		}

		if ckind == "TRANSFER" && aero {
			peri_alt := 50.0
			if prb, ok_p := session_find_object(s, u64(max(i64(0), pid))); ok_p && prb.alive {
				area := prb.area_m2 > 0.0 ? prb.area_m2 : 18.0
				ap := plan_aerobraking_corridor(dest_b, 3.2, max(100.0, prb.mass_kg), area, prb.heat_shield_kg)
				if ap.viable && ap.recommended_peri_alt_km > 0.0 {
					peri_alt = ap.recommended_peri_alt_km
				}
			}
			tr_id, ok_t, msg := schedule_probe_transfer(&s.u, &s.es, s.ag.id, u64(max(i64(0), pid)), dest_b, 0, s.u.now_s, i64(max(600.0, tof)), dv1, dv2, {.Auto_Capture_Burn, .Auto_Evade_Conjunction}, true, peri_alt)
			if ok_t { s.state_rev += 1 }
			return fmt.aprintf(`{{"ok":%s,"transferId":%d,"rev":%d,"msg":"%s"}}`, ok_t ? "true" : "false", tr_id, s.state_rev, json_escape(msg), allocator = allocator)
		}

		valid_kind := ckind == "TRANSFER" || ckind == "MCC" || ckind == "EVADE" || ckind == "TOGGLE_RELAY"
		if !valid_kind { return strings.clone(`{"ok":false,"error":"Unknown command kind"}`, allocator) }
		k: Command_Kind = .Schedule_Transfer
		switch ckind {
		case "TRANSFER":     k = .Schedule_Transfer
		case "MCC":          k = .Midcourse_Correction
		case "EVADE":        k = .Evasion_Burn
		case "TOGGLE_RELAY": k = .Toggle_Relay
		}
		cid, route, _, msg := queue_probe_command_rf(&s.u, &s.es, &s.ag, u64(max(i64(0), pid)), k, 0, dest_b, dv1, dv2, i64(max(0.0, tof)), s.u.now_s)
		ok_q := cid > 0
		if ok_q { s.state_rev += 1 }
		return fmt.aprintf(`{{"ok":%s,"cmdId":%d,"lt":%.1f,"rev":%d,"msg":"%s"}}`, ok_q ? "true" : "false", cid, route.total_light_time_s, s.state_rev, json_escape(msg), allocator = allocator)

	case "add_solar":
		sid, _ := json_extract_i64(cmd_json, "stationId")
		ok, msg := agency_add_solar_array(&s.u, &s.ag, u64(max(i64(0), sid)), s.u.now_s)
		if ok { s.state_rev += 1 }
		return fmt.aprintf(`{{"ok":%s,"rev":%d,"msg":"%s"}}`, ok ? "true" : "false", s.state_rev, json_escape(msg), allocator = allocator)

	case "add_refinery":
		sid, _ := json_extract_i64(cmd_json, "stationId")
		ok, msg := agency_add_refinery(&s.u, &s.ag, u64(max(i64(0), sid)), s.u.now_s)
		if ok { session_evaluate_progress(s); s.state_rev += 1 }
		return fmt.aprintf(`{{"ok":%s,"rev":%d,"msg":"%s"}}`, ok ? "true" : "false", s.state_rev, json_escape(msg), allocator = allocator)

	case "build_dsn":
		n := s.ag.deep_dishes_built + 1
		lon := math.mod(-116.8 + f64(n) * 120.0 + 180.0, 360.0) - 180.0
		ok, msg := agency_build_deep_dish(&s.ag, fmt.tprintf("DSN-70M Station #%d", n), lon)
		if ok { s.state_rev += 1 }
		return fmt.aprintf(`{{"ok":%s,"rev":%d,"msg":"%s"}}`, ok ? "true" : "false", s.state_rev, json_escape(msg), allocator = allocator)

	case "hire_staff":
		r_s, _ := json_extract_string(cmd_json, "role")
		role: Staff_Role = .Flight_Dynamics
		switch r_s {
		case "flight":   role = .Flight_Dynamics
		case "comms":    role = .Deep_Space_Comms
		case "spectra":  role = .Spectroscopy
		case "prop":     role = .Propulsion_Eng
		case "autonomy": role = .Autonomy_AI
		}
		if s.ag.staff[role] >= staff_role_cap(role) {
			return strings.clone(`{"ok":false,"msg":"Staff role cap reached."}`, allocator)
		}
		ok := agency_hire_staff(&s.ag, role)
		if ok { s.state_rev += 1 }
		return fmt.aprintf(`{{"ok":%s,"rev":%d,"msg":"%s"}}`, ok ? "true" : "false", s.state_rev, ok ? "Specialist hired (-$250k)." : "Need $250k to hire specialist.", allocator = allocator)

	case "resolve_decision":
		did, _ := json_extract_i64(cmd_json, "decisionId")
		ch, _  := json_extract_string(cmd_json, "choice")
		ok, fid, app, msg := session_resolve_decision(s, u64(max(i64(0), did)), ch)
		return fmt.aprintf(`{{"ok":%s,"focusId":%d,"openApp":"%s","rev":%d,"msg":"%s"}}`, ok ? "true" : "false", fid, json_escape(app), s.state_rev, json_escape(msg), allocator = allocator)

	case "create_shuttle":
		pid, _ := json_extract_i64(cmd_json, "probeId")
		aid, _ := json_extract_i64(cmd_json, "asteroidId")
		sid, _ := json_extract_i64(cmd_json, "stationId")
		lid, ok, msg := create_mining_shuttle_loop(&s.u, &s.es, s.ag.id, u64(max(i64(0), pid)), u64(max(i64(0), aid)), u64(max(i64(0), sid)), s.u.now_s)
		if ok { s.state_rev += 1 }
		return fmt.aprintf(`{{"ok":%s,"loopId":%d,"rev":%d,"msg":"%s"}}`, ok ? "true" : "false", lid, s.state_rev, json_escape(msg), allocator = allocator)

	case "cancel_shuttle":
		lid, _ := json_extract_i64(cmd_json, "loopId")
		for &sh in s.es.shuttle_loops {
			if sh.id == u64(lid) {
				sh.active = false
				s.state_rev += 1
				return fmt.aprintf(`{{"ok":true,"rev":%d,"msg":"Halted shuttle loop #%d."}}`, s.state_rev, lid, allocator = allocator)
			}
		}
		return strings.clone(`{"ok":false,"msg":"Shuttle loop not found."}`, allocator)

	case "refuel_craft":
		pid, _ := json_extract_i64(cmd_json, "probeId")
		sid, _ := json_extract_i64(cmd_json, "stationId")
		prb, ok_p := session_find_object(s, u64(max(i64(0), pid)))
		stn, ok_s := session_find_object(s, u64(max(i64(0), sid)))
		if !ok_p || !ok_s { return strings.clone(`{"ok":false,"msg":"Probe or station not found."}`, allocator) }
		r := refuel_craft_at_station(prb, stn, s.u.now_s)
		if r.ok { s.state_rev += 1 }
		return fmt.aprintf(`{{"ok":%s,"rev":%d,"msg":"%s"}}`, r.ok ? "true" : "false", s.state_rev, json_escape(r.summary), allocator = allocator)

	case "set_callsign":
		cs, _ := json_extract_string(cmd_json, "callsign")
		session_set_callsign(s, cs)
		return fmt.aprintf(`{{"ok":true,"agencyId":"%s","rev":%d}}`, json_escape(s.ag.id), s.state_rev, allocator = allocator)

	case "set_clock_policy":
		// 0RB1T runs strictly on 1:1 live persistent time across all players; manual warp/sandbox is disabled.
		s.clock_policy = .Multiplayer_Realtime
		s.state_rev += 1
		return fmt.aprintf(`{{"ok":true,"policy":"Multiplayer_Realtime","rev":%d}}`, s.state_rev, allocator = allocator)

	case "load_realsky":
		cat, ok := realsky_parse_json(cmd_json)
		if ok {
			realsky_destroy(&s.realsky)
			s.realsky = cat
			s.realsky_live_loaded = true
			s.state_rev += 1
		}
		return fmt.aprintf(`{{"ok":%s,"count":%d,"rev":%d}}`, ok ? "true" : "false", len(s.realsky.objects), s.state_rev, allocator = allocator)

	case "lab_simulate":
		par_s, _  := json_extract_string(cmd_json, "parent")
		par, _    := body_id_from_key(par_s)
		alt, _    := json_extract_f64(cmd_json, "altKm")
		ecc, _    := json_extract_f64(cmd_json, "ecc")
		inc, _    := json_extract_f64(cmd_json, "incDeg")
		mass, _   := json_extract_f64(cmd_json, "massKg")
		area, _   := json_extract_f64(cmd_json, "areaM2")
		pwr_s, _  := json_extract_string(cmd_json, "powerSource")
		pwr_w, _  := json_extract_f64(cmd_json, "powerW")
		bat, _    := json_extract_f64(cmd_json, "batteryWh")
		rad_h, _  := json_extract_f64(cmd_json, "radHardening")
		tps, _    := json_extract_f64(cmd_json, "heatShieldKg")
		kp, _     := json_extract_f64(cmd_json, "kp")
		days, _   := json_extract_f64(cmd_json, "days")
		rep := session_lab_simulate(s, Lab_Sim_Config{
			parent = par, alt_km = alt > 0 ? alt : 420.0, ecc = ecc, inc_deg = inc,
			mass_kg = mass > 0 ? mass : 1200.0, area_m2 = area > 0 ? area : 18.0,
			power_source = power_from_str(pwr_s), power_1au_w = pwr_w > 0 ? pwr_w : 4200.0,
			battery_cap_wh = bat > 0 ? bat : 1200.0, rad_hardening = rad_h, heat_shield_kg = tps,
			kp_index = kp > 0 ? kp : 3.0, duration_days = days > 0 ? days : 30.0,
		})
		return fmt.aprintf(
			`{{"ok":true,"periodMin":%.2f,"j2LanDegDay":%.3f,"j2ArgpDegDay":%.3f,"dragMult":%.2f,"lifetimeDays":%.1f,"altLossKm":%.2f,"reentered":%s,"eclipseFrac":%.3f,"solarFlux":%.1f,"eqTempK":%.1f,"batteryMinPct":%.1f,"radKradDay":%.3f,"radTotalKrad":%.2f,"radFaultRisk":%s,"aeroMinAlt":%.1f,"aeroMaxAlt":%.1f,"aeroViable":%s}}`,
			rep.period_min, rep.j2_dlan_deg_day, rep.j2_dargp_deg_day, rep.drag_mult,
			min(999_999.0, rep.est_lifetime_days), rep.alt_loss_km, rep.reentered ? "true" : "false",
			rep.eclipse_fraction, rep.solar_flux_w_m2, rep.eq_temp_k, rep.battery_min_pct,
			rep.rad_krad_day, rep.rad_total_krad, rep.rad_fault_risk ? "true" : "false",
			rep.aero_corridor_min, rep.aero_corridor_max, rep.aero_viable ? "true" : "false",
			allocator = allocator)

	case "simulate_partner_relay":
		for ex in s.u.objects {
			if ex.alive && ex.owner_agency == "COOP-PARTNER" && ex.is_relay {
				return fmt.aprintf(`{{"ok":false,"objId":%d,"rev":%d,"msg":"Partner Jupiter relay %s is already online."}}`, ex.id, s.state_rev, json_escape(ex.designation), allocator = allocator)
			}
		}
		id := deploy_player_relay(&s.u, "COOP-PARTNER", fmt.tprintf("COOP-JOVE-REL-%d", s.u.next_obj_id),
			Kepler_Elements{.Jupiter, 920_000.0, 0.01, 0.03, 0, 0, 0, s.u.now_s}, 38.0, s.u.now_s)
		s.state_rev += 1
		return fmt.aprintf(`{{"ok":true,"objId":%d,"rev":%d,"msg":"Partner deployed public Jupiter relay (38%% DSN savings)."}}`, id, s.state_rev, allocator = allocator)
	}

	return strings.clone(`{"ok":false,"error":"unknown_cmd"}`, allocator)
}
