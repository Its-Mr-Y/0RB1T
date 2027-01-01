package orbit

import "core:fmt"
import "core:strings"
import "core:testing"
import "sim"

spawn_test_probe :: proc(
	u: ^sim.Universe,
	owner: string,
	name: string,
	parent: sim.Body_ID,
	a_km: f64,
	now_s: i64,
	dv_ms := 3_800.0,
	prop := sim.Propulsion_Type.Biprop_Hypergolic,
	instruments := sim.Instrument_Loadout{.Optical_Imager, .Synthetic_Radar, .Servicing_Arm},
) -> ^sim.Space_Object {
	id := u.next_obj_id
	u.next_obj_id += 1
	obj := sim.Space_Object{
		id                = id,
		designation       = strings.clone(name),
		unid_code         = fmt.aprintf("UNID-%04d", id),
		kind              = .Player_Probe,
		true_kind         = .Player_Probe,
		orbit             = sim.Kepler_Elements{parent, a_km, 0.02, 12.0 * sim.DEG2RAD, 0.4, 0.0, 0.6, now_s},
		mass_kg           = 1_250.0,
		dry_mass_kg       = 750.0,
		propellant_kg     = 500.0,
		propellant_cap_kg = 800.0,
		cargo_cap_kg      = 3_500.0,
		radius_m          = 3.5,
		albedo            = 0.45,
		spectral          = .A_Artificial_Alloy,
		health_pct        = 100.0,
		owner_agency      = strings.clone(owner),
		relay_range_km    = 250_000.0,
		relay_dish_m      = 1.8,
		relay_bandwidth_kbps = 40.0,
		transponder_sig   = fmt.aprintf("TEST-PING-%04d", id),
		dv_budget_ms      = dv_ms,
		propulsion        = prop,
		power_source      = .Solar_Array,
		power_w           = 2_400.0,
		battery_wh        = 420.0,
		battery_cap_wh    = 450.0,
		rad_hardening     = 0.35,
		area_m2           = 18.0,
		cd                = 2.2,
		instruments       = instruments,
		autonomy_rules    = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode},
		autonomy_cfg      = sim.default_autonomy_config(),
		alive             = true,
	}
	append(&u.objects, obj)
	u.id_to_index[obj.id] = len(u.objects) - 1
	sim.universe_set_knowledge(u, owner, sim.Catalog_Entry{
		object_id = id, level = .Identified, sigma_km = 0.05,
		last_observed_s = now_s, observation_count = 10, catalogued = true, notes = "test_probe",
	})
	return &u.objects[len(u.objects) - 1]
}

@(test)
test_zero_starter_ships_profanity_filter_and_spectral_assay_labels :: proc(t: ^testing.T) {
	s := sim.session_init(2026, 0, 1_798_600_000)
	defer sim.session_destroy(&s)

	// New agency starts with ZERO player ships/probes (only home station STN-ORBITAL-1).
	cf := sim.session_daily_cashflow(&s)
	testing.expect_value(t, cf.probes, 0)
	testing.expect_value(t, cf.stations, 1)
	for o in s.u.objects {
		if o.alive && o.owner_agency == s.ag.id {
			testing.expect(t, o.kind != .Player_Probe)
		}
	}

	// Astronomy & real spaceflight names must pass without false positives.
	clean_names := [?]string{
		"AURORA-1", "TITAN", "URANUS-ORB", "CASSINI-2", "SPICA", "ASSAY-1",
		"COCKPIT-LAB", "TORPEDO-7", "SEXTANT", "CUMULUS-1", "PHOBOS-SCOUT", "0RB1T-V7",
	}
	for nm in clean_names {
		_, ok_n, err_n := sim.validate_craft_designation(nm)
		testing.expectf(t, ok_n, "Expected clean spacecraft name '%s' to pass, got error: %s", nm, err_n)
	}

	// Profanity, slurs, leetspeak, spaced letters, and repeated chars must be blocked.
	bad_names := [?]string{
		"", "A", "FUCK-1", "F.U.C.K", "F U C K", "SH1T-SAT", "A55H0LE",
		"B1TCH", "CUNT", "N1GGER", "F4GGOT", "N4ZI-1", "D1CKHEAD",
		"FUUUUCK", "A S S", "C O C K", "P0RN-SAT", "STFU-1",
	}
	for bad in bad_names {
		_, ok_b, _ := sim.validate_craft_designation(bad)
		testing.expectf(t, !ok_b, "Expected invalid/profane name '%s' to be rejected", bad)
	}

	// deploy_blueprint rejects profane or empty satellite names without deducting funds.
	funds_start := s.ag.funds_usd
	r_bad := sim.session_dispatch_json(&s,
		`{"cmd":"deploy_blueprint","name":"SH1T-SAT","bus":"MicroSat","prop":"HallIon","propKg":200,"powerSource":"Solar","launcher":"Small","targetBody":"Earth","instruments":["Optical","RelayDish"]}`,
		context.temp_allocator)
	testing.expect(t, strings.contains(r_bad, `"ok":false`))
	testing.expect_value(t, s.ag.funds_usd, funds_start)
	testing.expect(t, !s.progress.milestones.launch_sat)

	r_empty := sim.session_dispatch_json(&s,
		`{"cmd":"deploy_blueprint","name":"","bus":"MicroSat","prop":"HallIon","propKg":200,"powerSource":"Solar","launcher":"Small","targetBody":"Earth","instruments":["Optical","RelayDish"]}`,
		context.temp_allocator)
	testing.expect(t, strings.contains(r_empty, `"ok":false`))
	testing.expect_value(t, s.ag.funds_usd, funds_start)

	// JSON \uXXXX escapes must decode properly so NUL/unicode-escaped profanity cannot bypass validation.
	r_uesc_nul := sim.session_dispatch_json(&s,
		`{"cmd":"deploy_blueprint","name":"SAT\u00001","bus":"MicroSat","prop":"HallIon","propKg":200,"powerSource":"Solar","launcher":"Small","targetBody":"Earth","instruments":["Optical","RelayDish"]}`,
		context.temp_allocator)
	testing.expect(t, strings.contains(r_uesc_nul, `"ok":false`))
	r_uesc_prof := sim.session_dispatch_json(&s,
		`{"cmd":"deploy_blueprint","name":"\u0066\u0075\u0063\u006b-1","bus":"MicroSat","prop":"HallIon","propKg":200,"powerSource":"Solar","launcher":"Small","targetBody":"Earth","instruments":["Optical","RelayDish"]}`,
		context.temp_allocator)
	testing.expect(t, strings.contains(r_uesc_prof, `"ok":false`))
	testing.expect_value(t, s.ag.funds_usd, funds_start)

	// Launching a cleanly named first satellite works before any contracts/missions and preserves RelayDish + Optical instruments!
	r_good := sim.session_dispatch_json(&s,
		`{"cmd":"deploy_blueprint","name":"AURORA-1","bus":"MicroSat","prop":"HallIon","propKg":200,"powerSource":"Solar","launcher":"Small","targetBody":"Earth","instruments":"Optical,RelayDish"}`,
		context.temp_allocator)
	testing.expect(t, strings.contains(r_good, `"ok":true`))
	testing.expect(t, s.progress.milestones.launch_sat)
	testing.expect_value(t, s.progress.first_sat_name, "AURORA-1")
	cf_after := sim.session_daily_cashflow(&s)
	testing.expect_value(t, cf_after.probes, 1)
	testing.expect_value(t, cf_after.relays, 2)
	testing.expect_value(t, cf_after.toll_daily, i64(44_000))

	// Spectral Assay title is visibly labeled on BOTH UNID and known objects!
	unid_id: u64 = 0
	der_id: u64 = 0
	for o in s.u.objects {
		if !o.alive || o.orbit.parent != .Earth { continue }
		if unid_id == 0 && o.kind == .Unidentified_Object { unid_id = o.id }
		if der_id == 0 && o.kind == .Derelict_Spacecraft { der_id = o.id }
	}
	testing.expect(t, unid_id > 0 && der_id > 0)
	p_unid := sim.session_plan_operation(&s, .Survey, unid_id, .Standard)
	p_der  := sim.session_plan_operation(&s, .Survey, der_id, .Standard)
	testing.expect(t, strings.contains(p_unid.title, "SPECTRAL ASSAY"))
	testing.expect(t, strings.contains(p_der.title, "SPECTRAL ASSAY"))
}

@(test)
v6_unified_session_ops_earned_hardware_lab_and_save_roundtrip :: proc(t: ^testing.T) {
	s := sim.session_init(2026, 30, 1_798_600_000)
	defer sim.session_destroy(&s)

	testing.expect_value(t, s.ag.funds_usd, sim.SESSION_STARTING_FUNDS_USD)
	testing.expect(t, len(s.u.objects) >= 1540)
	testing.expect(t, len(s.realsky.objects) >= 15)

	// 1. Curated dossiers emit valid untruncated JSON directly from Odin
	dos := sim.dossiers_to_json(context.temp_allocator)
	testing.expect(t, strings.contains(dos, `"Meridian 7"`))
	testing.expect(t, strings.contains(dos, `GEO disposal burn.`))
	testing.expect(t, !strings.contains(dos, `GEO disposal b"`))

	// 2. Earned-hardware physical presence (A4):
	//    - Earth LEO debris is accessible via cislunar contractor (or local WREN-01)
	//    - Jupiter moon / asteroid without owned craft is BLOCKED until you fly hardware there!
	earth_deb_id: u64 = 0
	jup_moon_id: u64 = 0
	for o in s.u.objects {
		if !o.alive { continue }
		if earth_deb_id == 0 && o.kind == .Space_Debris && o.orbit.parent == .Earth {
			earth_deb_id = o.id
		}
		if jup_moon_id == 0 && o.kind == .Natural_Moon && o.orbit.parent == .Jupiter {
			jup_moon_id = o.id
		}
	}
	testing.expect(t, earth_deb_id > 0 && jup_moon_id > 0)

	p_earth := sim.session_plan_operation(&s, .Salvage, earth_deb_id, .Standard)
	testing.expect(t, p_earth.ok)

	p_jup := sim.session_plan_operation(&s, .Map_Moon, jup_moon_id, .Standard)
	testing.expect(t, !p_jup.ok && p_jup.physical_blocked)

	// 3. Timed operation lifecycle: start UNID survey -> advance past ETA -> one-time science package -> sell science
	unid_id: u64 = 0
	for o in s.u.objects {
		if o.alive && o.kind == .Unidentified_Object && o.orbit.parent == .Earth {
			unid_id = o.id
			break
		}
	}
	testing.expect(t, unid_id > 0)

	r_op := sim.session_dispatch_json(&s, fmt.tprintf(`{{"cmd":"start_op","kind":"survey","objId":%d,"mode":"standard"}}`, unid_id), context.temp_allocator)
	testing.expect(t, strings.contains(r_op, `"ok":true`))
	eta, has_eta := sim.session_next_op_eta(&s)
	testing.expect(t, has_eta && eta > s.u.now_s)

	// Strict 1:1 real-time clock policy: manual warp/advance is rejected, even after set_clock_policy attempts;
	// sync_realtime advances strictly forward with real UTC time, and reanchor_realtime heals future-warped legacy saves.
	testing.expect_value(t, s.clock_policy, sim.Sim_Clock_Policy.Multiplayer_Realtime)
	r_warp := sim.session_dispatch_json(&s, `{"cmd":"advance","dtS":3600}`, context.temp_allocator)
	testing.expect(t, strings.contains(r_warp, `"ok":false`))
	_ = sim.session_dispatch_json(&s, `{"cmd":"set_clock_policy","policy":"SOLO_SANDBOX"}`, context.temp_allocator)
	testing.expect_value(t, s.clock_policy, sim.Sim_Clock_Policy.Multiplayer_Realtime)
	r_warp2 := sim.session_dispatch_json(&s, `{"cmd":"advance","dtS":3600}`, context.temp_allocator)
	testing.expect(t, strings.contains(r_warp2, `"ok":false`))

	r_adv := sim.session_dispatch_json(&s, fmt.tprintf(`{{"cmd":"sync_realtime","nowS":%d}}`, eta + 2), context.temp_allocator)
	testing.expect(t, strings.contains(r_adv, `"opsCompleted":1`))
	testing.expect(t, len(s.science_queue) == 1)

	// Re-anchoring a future timestamp snaps back onto live UTC cleanly without discarding progress.
	r_re := sim.session_dispatch_json(&s, fmt.tprintf(`{{"cmd":"reanchor_realtime","nowS":%d}}`, s.u.now_s - 7200), context.temp_allocator)
	testing.expect(t, strings.contains(r_re, `"ok":true`))

	funds_before := s.ag.funds_usd
	r_sell := sim.session_dispatch_json(&s, `{"cmd":"sell_science"}`, context.temp_allocator)
	testing.expect(t, strings.contains(r_sell, `"ok":true`))
	testing.expect(t, s.ag.funds_usd > funds_before)
	testing.expect(t, s.progress.milestones.observe && s.progress.milestones.research)

	// 4. First-launch grant applies cleanly on blueprint deploy
	r_dep := sim.session_dispatch_json(&s,
		`{"cmd":"deploy_blueprint","name":"0RB1T-RELAY-1","bus":"MicroSat","prop":"Hydrazine","propKg":400,"powerSource":"Solar","launcher":"Small","targetBody":"Earth","instruments":["Optical","RelayDish"]}`,
		context.temp_allocator)
	testing.expect(t, strings.contains(r_dep, `"ok":true`))
	testing.expect(t, s.progress.first_launch_grant_used && s.progress.milestones.launch_sat)

	// 5. Orbit Lab dry-run computes real J2, drag, radiation, eclipse & aerobraking with ZERO state mutation
	rev_before := s.state_rev
	r_lab := sim.session_dispatch_json(&s,
		`{"cmd":"lab_simulate","parent":"Earth","altKm":420,"ecc":0.001,"incDeg":51.6,"massKg":1200,"areaM2":18,"powerSource":"Solar","powerW":4200,"batteryWh":1200,"radHardening":0.35,"heatShieldKg":180,"kp":6.5,"days":30}`,
		context.temp_allocator)
	testing.expect(t, strings.contains(r_lab, `"ok":true`))
	testing.expect(t, strings.contains(r_lab, `"periodMin":`))
	testing.expect_value(t, s.state_rev, rev_before)

	// 6. Snapshot & save/load round-trip preserves agency funds & callsign
	_ = sim.session_dispatch_json(&s, `{"cmd":"set_callsign","callsign":"ORBIT-V6"}`, context.temp_allocator)
	snap := sim.session_dispatch_json(&s, `{"cmd":"get_snapshot"}`, context.temp_allocator)
	testing.expect(t, strings.contains(snap, `"id":"ORBIT-V6"`))

	saved := sim.session_dispatch_json(&s, `{"cmd":"export_save"}`, context.temp_allocator)
	testing.expect(t, strings.contains(saved, `"schema":6`))
	saved_funds := s.ag.funds_usd

	s2 := sim.session_init(999, 0, 1_798_600_000)
	defer sim.session_destroy(&s2)
	ok_imp := sim.session_import_save_json(&s2, saved)
	testing.expect(t, ok_imp)
	testing.expect_value(t, s2.ag.funds_usd, saved_funds)
	testing.expect_value(t, s2.ag.id, "ORBIT-V6")
}

@(test)
test_npe_five_milestone_progression_and_profitable_guard :: proc(t: ^testing.T) {
	s := sim.session_init(2026, 0, 1_798_600_000)
	defer sim.session_destroy(&s)
	testing.expect_value(t, s.ag.funds_usd, sim.SESSION_STARTING_FUNDS_USD)
	// Step 1/2: perform a real survey, then sell its science package.
	unid: u64 = 0
	for o in s.u.objects { if o.alive && o.kind == .Unidentified_Object && o.orbit.parent == .Earth { unid = o.id; break } }
	testing.expect(t, unid != 0)
	_, ok_survey, _ := sim.session_start_operation(&s, .Survey, unid)
	testing.expect(t, ok_survey)
	eta, has_eta := sim.session_next_op_eta(&s)
	testing.expect(t, has_eta)
	_ = sim.session_advance(&s, eta + 1)
	_, _, sold, _ := sim.session_sell_science(&s)
	testing.expect(t, sold)
	testing.expect(t, s.progress.milestones.observe && s.progress.milestones.research)

	// Step 3: fulfill a reachable Earth/Luna contract and claim its reward.
	ci := -1
	op_for_c: sim.Op_Kind = .Observe
	for c, i in s.ag.contracts {
		if tgt, ok_t := sim.session_find_object(&s, c.target_id); ok_t && tgt.alive && (tgt.orbit.parent == .Earth || tgt.orbit.parent == .Moon) {
			ci = i
			#partial switch c.category {
			case .Satellite_Servicing: op_for_c = .Service
			case .Debris_Clearance:    op_for_c = .Salvage
			case .Asteroid_Survey:     op_for_c = .Survey
			case .UNID_Classification: op_for_c = .Observe
			case .Comet_Sample:        op_for_c = .Sample
			case .Moon_Mapping:        op_for_c = .Map_Moon
			}
			break
		}
	}
	testing.expect(t, ci >= 0)
	if ci >= 0 {
		cid := s.ag.contracts[ci].id
		_ = sim.session_dispatch_json(&s, fmt.tprintf(`{{"cmd":"accept_contract","contractId":%d}}`, cid), context.temp_allocator)
		tid := s.ag.contracts[ci].target_id
		_, ok_op, _ := sim.session_start_operation(&s, op_for_c, tid)
		testing.expect(t, ok_op)
		if ok_op {
			eta, _ = sim.session_next_op_eta(&s)
			_ = sim.session_advance(&s, eta + 1)
			_ = sim.session_dispatch_json(&s, fmt.tprintf(`{{"cmd":"claim_contract","contractId":%d}}`, cid), context.temp_allocator)
		}
	}
	testing.expect(t, s.progress.milestones.contract)

	// Step 4: launch a starter satellite. Its first-launch grant is applied once.
	launch := sim.session_dispatch_json(&s,
		`{"cmd":"deploy_blueprint","name":"0RB1T-STARTER-1","bus":"MicroSat","prop":"Hydrazine","propKg":400,"powerSource":"Solar","launcher":"Small","targetBody":"Earth","instruments":["Optical"]}`,
		context.temp_allocator)
	testing.expect(t, strings.contains(launch, `"ok":true`))
	testing.expect(t, s.progress.first_launch_grant_used && s.progress.milestones.launch_sat)

	// Negative net daily cashflow may not complete the profitable milestone.
	s.ag.daily_burn_usd = 45_000_000
	s.progress.milestones.profitable = false
	_ = sim.session_evaluate_progress(&s)
	testing.expect(t, sim.session_daily_cashflow(&s).net_daily < 0)
	testing.expect(t, !s.progress.milestones.profitable)
	// Sufficient passive revenue makes the net daily cashflow nonnegative.
	// A fueled three-module refinery on the existing station makes passive income exceed burn.
	for &o in s.u.objects {
		if o.owner_agency == s.ag.id && o.kind == .Space_Station {
			o.modules.solar_array = 3
			o.modules.refinery = 3
			o.modules.supply_pct = 100.0
			break
		}
	}
	s.ag.daily_burn_usd = 45_000
	_ = sim.session_evaluate_progress(&s)
	testing.expect(t, sim.session_daily_cashflow(&s).net_daily >= 0)
	testing.expect(t, s.progress.milestones.profitable)
}

@(test)
test_save_roundtrip_full_fidelity_and_schema_guard :: proc(t: ^testing.T) {
	s := sim.session_init(2026, 0, 1_798_600_000)
	defer sim.session_destroy(&s)
	s.ag.funds_usd = 7_654_321
	s.ag.daily_burn_usd = 123_456
	s.ag.science_sold_usd = 987_654
	s.ag.passive_revenue_usd = 222_333
	s.ag.deep_dishes_built = 2
	s.ag.shipyards_built = 3
	s.progress.first_launch_grant_used = true
	s.progress.first_sat_name = strings.clone("0RB1T-SAVE-CHECK")
	s.progress.stats = sim.Progress_Stats{ops_done = 11, science_sold_count = 4, contracts_claimed = 2, sats_launched = 1}
	s.progress.milestones = sim.Progress_Milestones{observe = true, research = true, contract = true, launch_sat = true, profitable = true}
	// Also seed representative volatile session state. The current schema is deliberately
	// checked for safety: unsupported imports must leave every active value untouched.
	append(&s.science_queue, sim.Science_Package{id = 88, obj_id = 12, name = strings.clone("Queued Sample"), spectral = strings.clone("M-type"), amount_usd = 456_789})
	append(&s.decisions, sim.Decision_Prompt{id = 77, kind = .Visitor, title = strings.clone("Decision pending"), detail = strings.clone("Keep"), primary_label = strings.clone("Accept"), secondary_label = strings.clone("Decline")})
	before := sim.session_dispatch_json(&s, `{"cmd":"export_save"}`, context.temp_allocator)
	testing.expect(t, strings.contains(before, `"schema":6`))
	active_funds := s.ag.funds_usd
	active_decision_count := len(s.decisions)
	bad := sim.session_import_save_json(&s, `{"schema":99,"seed":1,"nowS":1798600000}`)
	testing.expect(t, !bad)
	testing.expect_value(t, s.ag.funds_usd, active_funds)
	testing.expect_value(t, len(s.decisions), active_decision_count)

	s2 := sim.session_init(999, 0, 1_798_600_100)
	defer sim.session_destroy(&s2)
	ok := sim.session_import_save_json(&s2, before)
	testing.expect(t, ok)
	testing.expect_value(t, s2.ag.funds_usd, s.ag.funds_usd)
	testing.expect_value(t, s2.ag.daily_burn_usd, s.ag.daily_burn_usd)
	testing.expect_value(t, s2.ag.science_sold_usd, s.ag.science_sold_usd)
	testing.expect_value(t, s2.ag.passive_revenue_usd, s.ag.passive_revenue_usd)
	testing.expect_value(t, s2.ag.deep_dishes_built, s.ag.deep_dishes_built)
	testing.expect_value(t, s2.ag.shipyards_built, s.ag.shipyards_built)
	testing.expect(t, s2.progress.first_launch_grant_used)
	testing.expect_value(t, s2.progress.first_sat_name, "0RB1T-SAVE-CHECK")
	testing.expect_value(t, s2.progress.stats.ops_done, 11)
	testing.expect_value(t, s2.progress.stats.science_sold_count, 4)
	testing.expect_value(t, s2.progress.stats.contracts_claimed, 2)
	testing.expect_value(t, s2.progress.stats.sats_launched, 1)
	testing.expect(t, s2.progress.milestones.observe && s2.progress.milestones.research && s2.progress.milestones.contract && s2.progress.milestones.launch_sat && s2.progress.milestones.profitable)
}

@(test)
test_economy_guards_and_command_errors :: proc(t: ^testing.T) {
	s := sim.session_init(2026, 0, 1_798_600_000)
	defer sim.session_destroy(&s)
	comet: u64 = 0
	for &obj in s.u.objects {
		if obj.alive && obj.kind == .Comet {
			comet = obj.id
			// Launch/place an owned probe co-orbital with the comet so deep-space Sample is physically reachable.
			p := spawn_test_probe(&s.u, s.ag.id, "COMET-SCOUT-1", obj.orbit.parent, obj.orbit.a_km, s.u.now_s)
			p.orbit = obj.orbit
			break
		}
	}
	testing.expect(t, comet > 0)
	_, ok_sample, _ := sim.session_start_operation(&s, .Sample, comet)
	testing.expect(t, ok_sample)
	eta, _ := sim.session_next_op_eta(&s)
	_ = sim.session_advance(&s, eta + 1)
	o, found := sim.session_find_object(&s, comet)
	testing.expect(t, found && o.sample_collected)
	funds_after_sample := s.ag.funds_usd
	plan_again := sim.session_plan_operation(&s, .Sample, comet)
	_, started_again, _ := sim.session_start_operation(&s, .Sample, comet)
	testing.expect(t, !plan_again.ok && !started_again)
	testing.expect_value(t, s.ag.funds_usd, funds_after_sample)

	// A refinery earns only until its supply reaches the 10% operating threshold.
	station: u64 = 0
	for &obj in s.u.objects {
		if obj.owner_agency == s.ag.id { obj.is_relay = false }
		if obj.kind == .Space_Station && obj.owner_agency == s.ag.id { station = obj.id; obj.modules.refinery = 1; obj.modules.supply_pct = 12.0 }
	}
	if station == 0 {
		append(&s.u.objects, sim.Space_Object{id = 9_999_991, designation = strings.clone("TEST-REFINERY"), kind = .Space_Station, owner_agency = strings.clone(s.ag.id), alive = true, modules = sim.Station_Modules{refinery = 1, supply_pct = 12.0}})
	}
	s.ag.daily_burn_usd = 0
	passive_before := s.ag.passive_revenue_usd
	_ = sim.session_advance(&s, s.u.now_s + 3 * sim.DAY_S)
	// Supply falls from 12% to below 10%: refinery income accrues only for 0.8 day (52,000), not 3 days (195,000).
	testing.expect_value(t, s.ag.passive_revenue_usd - passive_before, 52_000)

	unknown := sim.session_dispatch_json(&s, `{"cmd":"queue_command","kind":"NO_SUCH_COMMAND","probeId":0}`, context.temp_allocator)
	testing.expect(t, strings.contains(unknown, `"ok":false`))

	// Negative-burn erosion stops at the offline grace floor.
	s.ag.funds_usd = sim.OFFLINE_GRACE_FLOOR_USD + 10_000
	s.ag.daily_burn_usd = 1_000_000
	_ = sim.session_advance(&s, s.u.now_s + 10 * sim.DAY_S)
	testing.expect_value(t, s.ag.funds_usd, sim.OFFLINE_GRACE_FLOOR_USD)

	trajectory := sim.session_traject_plan_json(&s, "Mars", 0, context.temp_allocator)
	_, depart_ok := sim.json_extract_i64(trajectory, "departS")
	_, arrive_ok := sim.json_extract_i64(trajectory, "arriveS")
	testing.expect(t, depart_ok && arrive_ok)
}
