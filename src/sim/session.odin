package sim

import "core:fmt"
import "core:math"
import "core:strings"

// =========================================================================
// UNIFIED WORKSTATION SESSION (Authoritative Pure Odin — Native & WASM)
// Owns the Solar System, emergent physics, agency economy, timed operations,
// calibrated science queue, ORBI milestones, Real-World Sky & Orbit Lab.
// =========================================================================

SESSION_STARTING_FUNDS_USD :: i64(4_500_000)
LOCAL_HELIO_REACH_AU       :: 0.45
REFINERY_COST_USD          :: i64(1_500_000)
SOLAR_ARRAY_COST_USD       :: i64(600_000)
RESUPPLY_COST_USD          :: i64(108_000)
DSN_DISH_COST_USD          :: i64(18_000_000)
FIRST_LAUNCH_GRANT_USD     :: i64(1_000_000)
OFFLINE_GRACE_FLOOR_USD    :: i64(500_000)

Op_Kind :: enum {
	Observe,
	Triangulate,
	Survey,
	Detumble,
	Service,
	Mine,
	Salvage,
	Sample,
	Repurpose,
	Map_Moon,
	Deflect,
	Resupply,
}

Op_Mode :: enum {
	Standard,
	Deep,
}

Timed_Operation :: struct {
	id:          u64,
	kind:        Op_Kind,
	mode:        Op_Mode,
	obj_id:      u64,
	obj_name:    string,
	title:       string,
	actor_name:  string,
	actor_id:    u64,
	fee_usd:     i64,
	start_s:     i64,
	end_s:       i64,
	duration_s:  i64,
	est_payout:  i64,
	completed:   bool,
}

Op_Plan :: struct {
	ok:               bool,
	kind:             Op_Kind,
	mode:             Op_Mode,
	obj_id:           u64,
	obj_name:         string,
	title:            string,
	actor_name:       string,
	actor_id:         u64,
	fee_usd:          i64,
	duration_s:       i64,
	est_payout:       i64,
	can_afford:       bool,
	physical_blocked: bool,
	light_time_s:     f64,
	note:             string,
	error_msg:        string,
}

Op_Result :: struct {
	id:             u64,
	kind:           Op_Kind,
	obj_id:         u64,
	obj_name:       string,
	actor_id:       u64,
	headline:       string,
	detail:         string,
	delta_usd:      i64,
	unlock_dossier: bool,
	completed_s:    i64,
}

Science_Package :: struct {
	id:         u64,
	obj_id:     u64,
	name:       string,
	spectral:   string,
	amount_usd: i64,
}

Decision_Kind :: enum {
	Conjunction,
	Visitor,
}

Decision_Prompt :: struct {
	id:              u64,
	kind:            Decision_Kind,
	obj_id:          u64,
	probe_id:        u64,
	title:           string,
	detail:          string,
	primary_label:   string,
	secondary_label: string,
	created_s:       i64,
	resolved:        bool,
}

Progress_Milestones :: struct {
	observe:    bool,
	research:   bool,
	contract:   bool,
	launch_sat: bool,
	profitable: bool,
}

Progress_Stats :: struct {
	ops_done:           int,
	science_sold_count: int,
	contracts_claimed:  int,
	sats_launched:      int,
}

Progress_State :: struct {
	rank:                   string,
	milestones:             Progress_Milestones,
	first_launch_grant_used: bool,
	first_sat_name:         string,
	stats:                  Progress_Stats,
}

Daily_Cashflow :: struct {
	probes:         int,
	stations:       int,
	refineries:     int,
	relays:         int,
	burn_daily:     i64,
	refinery_daily: i64,
	toll_daily:     i64,
	income_daily:   i64,
	net_daily:      i64,
}

Staff_Bonuses :: struct {
	op_time_mult:    f64,
	dispatch_mult:   f64,
	scan_time_mult:  f64,
	science_mult:    f64,
	sigma_mult:      f64,
	launch_dv_mult:  f64,
	mine_yield_mult: f64,
	shuttle_mult:    f64,
	push_wear_dmg:   f64,
}

Dispatch_Info :: struct {
	allowed:    bool,
	fee_usd:    i64,
	craft_id:   u64,
	craft_name: string,
	in_reach:   bool,
	dist_au:    f64,
	note:       string,
}

Advance_Digest :: struct {
	elapsed_s:       i64,
	net_funds_usd:   i64,
	burn_usd:        i64,
	passive_usd:     i64,
	ops_completed:   int,
	new_event_count: int,
}

Lab_Sim_Config :: struct {
	parent:           Body_ID,
	alt_km:           f64,
	ecc:              f64,
	inc_deg:          f64,
	mass_kg:          f64,
	area_m2:          f64,
	power_source:     Power_Source,
	power_1au_w:      f64,
	battery_cap_wh:   f64,
	rad_hardening:    f64,
	heat_shield_kg:   f64,
	kp_index:         f64,
	duration_days:    f64,
}

Lab_Sim_Report :: struct {
	period_min:         f64,
	j2_dlan_deg_day:    f64,
	j2_dargp_deg_day:   f64,
	drag_mult:          f64,
	est_lifetime_days:  f64,
	alt_loss_km:        f64,
	reentered:          bool,
	eclipse_fraction:   f64,
	solar_flux_w_m2:    f64,
	eq_temp_k:          f64,
	battery_min_pct:    f64,
	rad_krad_day:       f64,
	rad_total_krad:     f64,
	rad_fault_risk:     bool,
	aero_corridor_min:  f64,
	aero_corridor_max:  f64,
	aero_viable:        bool,
}

Session :: struct {
	u:                     Universe,
	es:                    Emergent_Sim_State,
	ag:                    Agency,
	clock_policy:          Sim_Clock_Policy,
	realsky:               Real_Sky_Catalog,
	realsky_live_loaded:   bool,
	operations:            [dynamic]Timed_Operation,
	science_queue:         [dynamic]Science_Package,
	science_claimed:       map[u64]bool,
	decisions:             [dynamic]Decision_Prompt,
	last_op_results:       [dynamic]Op_Result,
	progress:              Progress_State,
	next_op_id:            u64,
	next_science_id:       u64,
	next_decision_id:      u64,
	historical_cutoff_seq: u64,
	last_conjunction_dec_s: i64,
	triangulations:        int,
	deflections:           int,
	state_rev:             u64,
	// O(1) id -> index cache rebuilt lazily when len(u.objects) changes
	obj_index:             map[u64]int,
	obj_index_len:         int,
}

PROGRESS_RANKS := [6]string{
	"CADET",
	"OBSERVER",
	"ANALYST",
	"CONTRACTOR",
	"DIRECTOR",
	"ORBITAL MAGNATE",
}

@(private="file")
destroy_timed_op :: proc(op: ^Timed_Operation) {
	delete(op.obj_name)
	delete(op.title)
	delete(op.actor_name)
}

@(private="file")
destroy_op_result :: proc(r: ^Op_Result) {
	delete(r.obj_name)
	delete(r.headline)
	delete(r.detail)
}

@(private="file")
destroy_science_pkg :: proc(p: ^Science_Package) {
	delete(p.name)
	delete(p.spectral)
}

@(private="file")
destroy_decision :: proc(d: ^Decision_Prompt) {
	delete(d.title)
	delete(d.detail)
	delete(d.primary_label)
	delete(d.secondary_label)
}

session_init :: proc(seed: u64 = 2026, warmup_days: int = 365, now_unix_s: i64 = 0) -> Session {
	eff_now := now_unix_s > 0 ? now_unix_s : SOLAR_EPOCH + i64(warmup_days) * 86_400
	epoch_s := eff_now - i64(max(0, warmup_days)) * 86_400

	s := Session{
		u                = universe_seed(seed, epoch_s, "POS-ALPHA"),
		es               = emergent_init(),
		ag               = agency_init("POS-ALPHA", "Precision Orbital Systems", SESSION_STARTING_FUNDS_USD),
		clock_policy     = .Multiplayer_Realtime,
		operations       = make([dynamic]Timed_Operation),
		science_queue    = make([dynamic]Science_Package),
		science_claimed  = make(map[u64]bool),
		decisions        = make([dynamic]Decision_Prompt),
		last_op_results  = make([dynamic]Op_Result),
		next_op_id       = 1,
		next_science_id  = 1,
		next_decision_id = 1,
		state_rev        = 1,
		obj_index        = make(map[u64]int),
	}
	s.progress.rank = PROGRESS_RANKS[0]

	if cat, ok := realsky_load_baked(); ok {
		s.realsky = cat
	}

	if warmup_days > 0 {
		universe_warmup_days(&s.u, &s.es, warmup_days, s.ag.id)
		s.historical_cutoff_seq = s.u.next_event_seq
		s.ag.funds_usd = SESSION_STARTING_FUNDS_USD
		s.ag.total_burn_paid_usd = 0
		s.ag.passive_revenue_usd = 0
		s.ag.relay_toll_revenue_usd = 0
	}

	agency_refresh_contracts(&s.u, &s.ag)
	session_rebuild_index(&s)
	session_evaluate_progress(&s)
	return s
}

session_destroy :: proc(s: ^Session) {
	universe_destroy(&s.u)
	emergent_destroy(&s.es)
	agency_destroy(&s.ag)
	realsky_destroy(&s.realsky)
	for &op in s.operations { destroy_timed_op(&op) }
	delete(s.operations)
	for &p in s.science_queue { destroy_science_pkg(&p) }
	delete(s.science_queue)
	delete(s.science_claimed)
	for &d in s.decisions { destroy_decision(&d) }
	delete(s.decisions)
	for &r in s.last_op_results { destroy_op_result(&r) }
	delete(s.last_op_results)
	delete(s.progress.first_sat_name)
	delete(s.obj_index)
	s^ = {}
}

session_rebuild_index :: proc(s: ^Session) {
	clear(&s.u.id_to_index)
	clear(&s.obj_index)
	for obj, idx in s.u.objects {
		s.u.id_to_index[obj.id] = idx
		s.obj_index[obj.id] = idx
	}
	s.obj_index_len = len(s.u.objects)
}

session_find_object :: proc(s: ^Session, obj_id: u64) -> (^Space_Object, bool) {
	return universe_find_object(&s.u, obj_id)
}

session_staff_bonuses :: proc(s: ^Session) -> Staff_Bonuses {
	fd := max(1, s.ag.staff[.Flight_Dynamics])
	cm := max(1, s.ag.staff[.Deep_Space_Comms])
	sp := max(0, s.ag.staff[.Spectroscopy])
	pr := max(1, s.ag.staff[.Propulsion_Eng])
	au := max(1, s.ag.staff[.Autonomy_AI])
	return Staff_Bonuses{
		op_time_mult    = clamp(1.0 - f64(fd - 1) * 0.08, 0.55, 1.0),
		dispatch_mult   = clamp(1.0 - f64(fd - 1) * 0.06, 0.70, 1.0),
		scan_time_mult  = clamp(1.0 - f64(cm - 1) * 0.10, 0.50, 1.0),
		science_mult    = (1.0 + f64(s.ag.deep_dishes_built) * 0.25) * (1.0 + f64(min(7, sp)) * 0.12),
		sigma_mult      = clamp(1.0 - f64(max(0, sp - 1)) * 0.12, 0.45, 1.0),
		launch_dv_mult  = 1.0 + f64(min(6, pr - 1)) * 0.05,
		mine_yield_mult = 1.0 + f64(min(6, pr - 1)) * 0.10,
		shuttle_mult    = 1.0 + f64(min(6, au - 1)) * 0.10,
		push_wear_dmg   = f64(max(1, 4 - (au / 2))),
	}
}

session_daily_cashflow :: proc(s: ^Session) -> Daily_Cashflow {
	cf: Daily_Cashflow
	for obj in s.u.objects {
		if !obj.alive || obj.owner_agency != s.ag.id { continue }
		if obj.kind == .Player_Probe { cf.probes += 1 }
		if obj.kind == .Space_Station {
			cf.stations += 1
			if obj.modules.refinery > 0 && obj.modules.supply_pct > 10.0 {
				cf.refineries += obj.modules.refinery
			}
		}
		if obj.is_relay && !obj.in_safe_mode { cf.relays += 1 }
	}
	cf.burn_daily     = max(i64(45_000), s.ag.daily_burn_usd) + i64(cf.probes) * 15_000 + i64(cf.stations) * 45_000
	cf.refinery_daily = i64(cf.refineries) * 65_000
	cf.toll_daily     = i64(cf.relays) * 22_000
	cf.income_daily   = cf.refinery_daily + cf.toll_daily
	cf.net_daily      = cf.income_daily - cf.burn_daily
	return cf
}

session_evaluate_progress :: proc(s: ^Session) -> Progress_State {
	m := &s.progress.milestones
	st := &s.progress.stats
	if st.science_sold_count > 0 || (len(s.science_claimed) > 0 && len(s.science_queue) == 0 && s.ag.science_sold_usd > 0) {
		m.observe = true
		m.research = true
	}
	if st.contracts_claimed > 0 {
		m.contract = true
	} else {
		for c in s.ag.contracts {
			if c.completed { m.contract = true; break }
		}
	}
	for obj in s.u.objects {
		if obj.alive && obj.owner_agency == s.ag.id && (obj.kind == .Player_Probe || obj.kind == .Space_Station) && strings.has_prefix(obj.designation, "0RB1T-") {
			m.launch_sat = true
			if len(s.progress.first_sat_name) == 0 {
				s.progress.first_sat_name = strings.clone(obj.designation)
			}
			break
		}
	}
	if st.sats_launched > 0 || s.progress.first_launch_grant_used {
		m.launch_sat = true
	}
	cf := session_daily_cashflow(s)
	if m.launch_sat && cf.net_daily >= 0 {
		m.profitable = true
	}
	done := (m.observe ? 1 : 0) + (m.research ? 1 : 0) + (m.contract ? 1 : 0) + (m.launch_sat ? 1 : 0) + (m.profitable ? 1 : 0)
	s.progress.rank = PROGRESS_RANKS[clamp(done, 0, len(PROGRESS_RANKS) - 1)]
	return s.progress
}

// Earned-hardware physical dispatch rule (A4):
// - If the agency has an active probe/station on-station (same planetary zone, or within 0.45 AU in Solar orbit): $0 local ops.
// - In Earth or Luna orbit without a local craft: commercial cislunar contractor available for a fee.
// - Beyond Earth/Luna (Mars, Ceres, Belt, Jupiter, Saturn, outer system): physical presence REQUIRED — launch & fly your own spacecraft!
session_dispatch_info :: proc(s: ^Session, obj: Space_Object) -> Dispatch_Info {
	par := obj.orbit.parent
	o_pos, _ := resolve_object_heliocentric_pos(obj, s.u.now_s)

	best_craft: ^Space_Object = nil
	best_dist_km: f64 = 1.0e30
	for &c in s.u.objects {
		if !c.alive || c.owner_agency != s.ag.id || c.id == obj.id { continue }
		if c.kind != .Player_Probe && c.kind != .Space_Station { continue }
		if c.in_safe_mode || c.rad_fault { continue }
		if par != .Sun && c.orbit.parent == par {
			c_pos, _ := resolve_object_heliocentric_pos(c, s.u.now_s)
			d := v3_dist(c_pos, o_pos)
			if d < best_dist_km {
				best_dist_km = d
				best_craft = &c
			}
		} else if par == .Sun && c.orbit.parent == .Sun {
			c_pos, _ := resolve_object_heliocentric_pos(c, s.u.now_s)
			d := v3_dist(c_pos, o_pos)
			if d < best_dist_km {
				best_dist_km = d
				best_craft = &c
			}
		}
	}

	dist_au := best_craft != nil ? best_dist_km / AU_KM : 999.0
	in_reach := best_craft != nil && (par != .Sun || dist_au <= LOCAL_HELIO_REACH_AU)
	if in_reach {
		note := fmt.tprintf("%s on-station · $0", best_craft.designation)
		if par == .Sun {
			note = fmt.tprintf("%s in range (%.2f AU) · $0", best_craft.designation, dist_au)
		}
		return Dispatch_Info{
			allowed    = true,
			fee_usd    = 0,
			craft_id   = best_craft.id,
			craft_name = best_craft.designation,
			in_reach   = true,
			dist_au    = dist_au,
			note       = note,
		}
	}

	// Commercial contractors operate strictly inside the Earth-Moon cislunar zone.
	if par == .Earth || par == .Moon {
		bon := session_staff_bonuses(s)
		rel_pct, _ := best_relay_discount_pct(&s.u, s.ag.id, par)
		raw := par == .Earth ? 140_000.0 : 240_000.0
		fee := i64(math.round(raw * bon.dispatch_mult * (1.0 - rel_pct / 200.0)))
		return Dispatch_Info{
			allowed    = true,
			fee_usd    = fee,
			craft_id   = 0,
			craft_name = par == .Earth ? "Earth LEO Contractor Tug" : "Cislunar Contractor Tug",
			in_reach   = false,
			dist_au    = dist_au,
			note       = fmt.tprintf("Cislunar contractor in %s (-$%dk)", SOLAR_BODIES[par].name, fee / 1000),
		}
	}

	// Deep space requires earned hardware on-station!
	return Dispatch_Info{
		allowed    = false,
		fee_usd    = 0,
		craft_id   = best_craft != nil ? best_craft.id : 0,
		craft_name = best_craft != nil ? best_craft.designation : "",
		in_reach   = false,
		dist_au    = dist_au,
		note       = fmt.tprintf("Deep-space spacecraft required at %s (no commercial contractors beyond Luna)", SOLAR_BODIES[par].name),
	}
}

op_kind_from_str :: proc(name: string) -> (Op_Kind, bool) {
	switch name {
	case "observe":     return .Observe, true
	case "triangulate": return .Triangulate, true
	case "survey":      return .Survey, true
	case "detumble":    return .Detumble, true
	case "service":     return .Service, true
	case "mine":        return .Mine, true
	case "salvage":     return .Salvage, true
	case "sample":      return .Sample, true
	case "repurpose":   return .Repurpose, true
	case "map_moon":    return .Map_Moon, true
	case "deflect", "redirect": return .Deflect, true
	case "resupply":    return .Resupply, true
	}
	return .Observe, false
}

op_kind_to_str :: proc(k: Op_Kind) -> string {
	switch k {
	case .Observe:     return "observe"
	case .Triangulate: return "triangulate"
	case .Survey:      return "survey"
	case .Detumble:    return "detumble"
	case .Service:     return "service"
	case .Mine:        return "mine"
	case .Salvage:     return "salvage"
	case .Sample:      return "sample"
	case .Repurpose:   return "repurpose"
	case .Map_Moon:    return "map_moon"
	case .Deflect:     return "deflect"
	case .Resupply:    return "resupply"
	}
	return "observe"
}

session_plan_operation :: proc(s: ^Session, kind: Op_Kind, obj_id: u64, mode: Op_Mode = .Standard) -> Op_Plan {
	obj, found := session_find_object(s, obj_id)
	if !found || !obj.alive {
		return Op_Plan{ok = false, error_msg = "Target no longer intact."}
	}
	for existing in s.operations {
		if !existing.completed && existing.obj_id == obj.id {
			return Op_Plan{ok = false, error_msg = fmt.tprintf("An operation is already active on %s.", universe_visible_name(&s.u, s.ag.id, obj^))}
		}
	}

	now := s.u.now_s
	bon := session_staff_bonuses(s)
	o_pos, _ := resolve_object_heliocentric_pos(obj^, now)
	e_pos, _ := body_heliocentric_state(.Earth, now)
	lt := light_time_seconds(e_pos, o_pos)
	route := find_best_comm_route(&s.u, &s.ag, o_pos, obj.orbit.parent, now, s.es.weather.rf_attenuation_db)
	if route.connected && route.total_light_time_s > lt {
		lt = route.total_light_time_s
	}

	dp: Dispatch_Info
	if kind != .Observe && kind != .Triangulate && kind != .Survey {
		dp = session_dispatch_info(s, obj^)
	}
	know := universe_get_knowledge(&s.u, s.ag.id, obj.id)
	spin := analyze_object_spin(obj^)
	is_deep := mode == .Deep
	is_local := obj.orbit.parent == .Earth || obj.orbit.parent == .Moon
	vname := universe_visible_name(&s.u, s.ag.id, obj^)

	plan := Op_Plan{
		ok           = true,
		kind         = kind,
		mode         = mode,
		obj_id       = obj.id,
		obj_name     = vname,
		actor_name   = "P.O.S. Station Alpha",
		light_time_s = lt,
	}

	switch kind {
	case .Observe:
		base_dur := is_local ? 14.0 : clamp(lt * 0.45, 45.0, 420.0)
		occ_mult := (route.connected && !route.via_relay) ? 1.0 : (route.via_relay ? 1.35 : 1.75)
		plan.duration_s = max(i64(8), i64(math.round(base_dur * occ_mult * bon.scan_time_mult * (is_deep ? 1.7 : 1.0))))
		base_rew: i64 = 12_000
		#partial switch know.level {
		case .Undetected:         base_rew = 20_000
		case .Unidentified_Track: base_rew = 45_000
		case .Orbit_Determined:   base_rew = 85_000
		}
		disc_bonus := (len(obj.discovered_by) == 0 && obj.kind != .Natural_Moon && obj.kind != .Space_Station) ? i64(100_000) : i64(0)
		bounty := know.observation_count > 0 ? reacquisition_bounty_usd(know) : i64(0)
		plan.est_payout = i64(math.round(f64(base_rew + disc_bonus + bounty) * (is_deep ? 1.3 : 1.0)))
		plan.title = is_deep ? "DEEP OBSERVATION PASS" : "QUICK TRACKING FIX"
		if route.via_relay && route.relay_id > 0 {
			if r_obj, ok_r := session_find_object(s, route.relay_id); ok_r {
				plan.actor_name = r_obj.designation
				plan.actor_id = r_obj.id
			}
		}
		plan.note = fmt.tprintf("%s · raises Knowledge to LVL %d/4", route.connected ? "RF/Optical Pass" : "Queued (scheduled next contact window)", min(3, int(know.level) + 1))

	case .Triangulate:
		if len(s.ag.ground_stations) < 2 {
			has_relay := false
			for o in s.u.objects {
				if o.alive && o.is_relay && !o.in_safe_mode { has_relay = true; break }
			}
			if !has_relay {
				return Op_Plan{ok = false, error_msg = "Need at least 2 ground stations or an orbital relay for parallax triangulation."}
			}
		}
		bounty := know.observation_count > 0 ? reacquisition_bounty_usd(know) : i64(0)
		plan.duration_s = max(i64(12), i64(math.round((is_local ? 18.0 : 120.0) * bon.scan_time_mult)))
		plan.title = "COOP TRIANGULATION FIX"
		plan.actor_name = "DSN Multi-Station Net"
		plan.est_payout = 95_000 + bounty
		plan.note = "Multi-baseline parallax sharpens cross-track & along-track ephemeris sigma."

	case .Survey:
		base_dur := is_local ? 22.0 : clamp(lt * 0.60, 60.0, 600.0)
		occ_mult := (route.connected && !route.via_relay) ? 1.0 : (route.via_relay ? 1.35 : 1.75)
		plan.duration_s = max(i64(12), i64(math.round(base_dur * occ_mult * bon.scan_time_mult * (is_deep ? 1.7 : 1.0))))
		already_sold := s.science_claimed[obj.id]
		if !already_sold {
			raw := 110_000.0 + obj.assay.platinum_ppm * 1_800.0 + obj.assay.water_ice_pct * 1_400.0 + obj.assay.rare_earth_ppm * 600.0
			plan.est_payout = i64(math.round(raw * bon.science_mult * (is_deep ? 1.35 : 1.0)))
		}
		if obj.kind == .Unidentified_Object {
			plan.title = is_deep ? "DEEP SPECTRAL ASSAY & CLASSIFY" : "SPECTRAL ASSAY & CLASSIFY"
		} else {
			plan.title = is_deep ? "DEEP SPECTRAL ASSAY" : "SPECTRAL ASSAY"
		}
		if dp.in_reach && dp.craft_id > 0 {
			plan.actor_name = dp.craft_name
			plan.actor_id = dp.craft_id
		}
		if already_sold {
			plan.note = "Refines orbital covariance (science package already claimed for this body)."
		} else {
			plan.note = "Yields one-time Calibrated Science Package for brokering in SPECTRA."
		}

	case .Detumble:
		if !dp.allowed { return Op_Plan{ok = false, physical_blocked = true, error_msg = dp.note} }
		plan.fee_usd = dp.fee_usd
		plan.duration_s = max(i64(16), i64(math.round((is_local ? 32.0 : 180.0) * bon.op_time_mult)))
		plan.title = "DETUMBLE TARGET"
		plan.actor_name = dp.craft_name
		plan.actor_id = dp.craft_id
		plan.note = fmt.tprintf("%s · stabilizes spin rate (%.0f m/s est) for docking or mining", dp.note, spin.detumble_dv_ms)

	case .Service:
		if obj.kind != .Artificial_Satellite && obj.kind != .Player_Probe {
			return Op_Plan{ok = false, error_msg = "Select an Artificial Satellite or Probe to service."}
		}
		if obj.health_pct >= 98.0 && !obj.in_safe_mode && !obj.rad_fault {
			return Op_Plan{ok = false, error_msg = "Target spacecraft is already healthy (>=98%) with no active faults."}
		}
		if !dp.allowed { return Op_Plan{ok = false, physical_blocked = true, error_msg = dp.note} }
		plan.fee_usd = dp.fee_usd
		plan.duration_s = max(i64(18), i64(math.round((is_local ? 45.0 : 300.0) * bon.op_time_mult * (is_deep ? 1.55 : 1.0))))
		plan.est_payout = obj.owner_agency == s.ag.id ? 0 : i64(math.round((180_000.0 + (100.0 - obj.health_pct) * 6_000.0) * (is_deep ? 1.3 : 1.0)))
		plan.title = is_deep ? "OVERHAUL SATELLITE" : "SERVICE THRUSTERS"
		plan.actor_name = dp.craft_name
		plan.actor_id = dp.craft_id
		plan.note = fmt.tprintf("%s · restores bus health to 100%% & clears faults", dp.note)

	case .Mine:
		if obj.kind != .Asteroid { return Op_Plan{ok = false, error_msg = "Select an Asteroid to mine."} }
		if !dp.allowed { return Op_Plan{ok = false, physical_blocked = true, error_msg = dp.note} }
		if spin.is_tumbling { return Op_Plan{ok = false, error_msg = "Target is tumbling dangerously. Run DETUMBLE first."} }
		if obj.ore_remaining_kg <= 0.5 { return Op_Plan{ok = false, error_msg = fmt.tprintf("Accessible surface ore vein on %s is depleted.", obj.designation)} }
		plan.fee_usd = dp.fee_usd
		plan.duration_s = max(i64(24), i64(math.round((is_local ? 60.0 : 480.0) * bon.op_time_mult * (is_deep ? 1.65 : 1.0))))
		kg := min(3_000.0 * bon.mine_yield_mult * (is_deep ? 1.4 : 1.0), obj.ore_remaining_kg)
		plan.est_payout = i64(math.round(kg * (14.0 + obj.assay.platinum_ppm * 1.2 + obj.assay.water_ice_pct * 1.8)))
		plan.title = is_deep ? "HIGH-YIELD ORE EXTRACTION" : "STANDARD ORE EXTRACTION"
		plan.actor_name = dp.craft_name
		plan.actor_id = dp.craft_id
		plan.note = fmt.tprintf("%s · extracts ~%.0f kg ore", dp.note, kg)

	case .Salvage:
		if obj.kind != .Space_Debris { return Op_Plan{ok = false, error_msg = "Select Space Debris to salvage."} }
		if !dp.allowed { return Op_Plan{ok = false, physical_blocked = true, error_msg = dp.note} }
		plan.fee_usd = dp.fee_usd
		plan.duration_s = max(i64(15), i64(math.round(35.0 * bon.op_time_mult * (is_deep ? 1.5 : 1.0))))
		plan.est_payout = i64(math.round(f64(max(i64(45_000), obj.assay.salvage_value_usd)) * (is_deep ? 1.35 : 1.0)))
		plan.title = is_deep ? "FULL ALLOY RECOVERY" : "SALVAGE DEBRIS HAZARD"
		plan.actor_name = dp.craft_name
		plan.actor_id = dp.craft_id
		plan.note = fmt.tprintf("%s · removes orbital collision hazard", dp.note)

	case .Sample:
		if obj.kind != .Comet { return Op_Plan{ok = false, error_msg = "Select a Comet to sample."} }
		if obj.sample_collected { return Op_Plan{ok = false, error_msg = "Sample already collected from this comet."} }
		if !dp.allowed { return Op_Plan{ok = false, physical_blocked = true, error_msg = dp.note} }
		plan.fee_usd = dp.fee_usd
		plan.duration_s = max(i64(30), i64(math.round(420.0 * bon.op_time_mult * (is_deep ? 1.6 : 1.0))))
		plan.est_payout = i64(math.round(620_000.0 * bon.science_mult * (is_deep ? 1.3 : 1.0)))
		plan.title = is_deep ? "DEEP COMA CORE SAMPLE" : "COLLECT COMA SAMPLE"
		plan.actor_name = dp.craft_name
		plan.actor_id = dp.craft_id
		plan.note = fmt.tprintf("%s · volatile coma science return", dp.note)

	case .Repurpose:
		if obj.kind != .Derelict_Spacecraft { return Op_Plan{ok = false, error_msg = "Select a Derelict Spacecraft to repurpose."} }
		if !dp.allowed { return Op_Plan{ok = false, physical_blocked = true, error_msg = dp.note} }
		if spin.is_tumbling { return Op_Plan{ok = false, error_msg = "Derelict is tumbling. Run DETUMBLE first."} }
		plan.fee_usd = dp.fee_usd
		plan.duration_s = max(i64(25), i64(math.round((is_local ? 65.0 : 360.0) * bon.op_time_mult)))
		plan.title = "REPURPOSE DERELICT RELAY"
		plan.actor_name = dp.craft_name
		plan.actor_id = dp.craft_id
		plan.note = fmt.tprintf("%s · converts hulk into an owned 15%% relay probe", dp.note)

	case .Map_Moon:
		if obj.kind != .Natural_Moon { return Op_Plan{ok = false, error_msg = "Select a Natural Moon to map."} }
		if obj.surface_mapped_pct >= 100.0 { return Op_Plan{ok = false, error_msg = "Moon surface is already 100% mapped."} }
		if !dp.allowed { return Op_Plan{ok = false, physical_blocked = true, error_msg = dp.note} }
		plan.fee_usd = dp.fee_usd
		plan.duration_s = max(i64(25), i64(math.round((is_local ? 60.0 : 360.0) * bon.op_time_mult * (is_deep ? 1.5 : 1.0))))
		plan.title = is_deep ? "HIGH-RES RADAR MAPPING" : "MAP SURFACE & OUTPOST"
		plan.actor_name = dp.craft_name
		plan.actor_id = dp.craft_id
		plan.note = fmt.tprintf("%s · +%d%% surface coverage & outpost relay", dp.note, is_deep ? 30 : 20)

	case .Deflect:
		if obj.kind != .Asteroid { return Op_Plan{ok = false, error_msg = "Select an Asteroid to deflect."} }
		if !dp.allowed { return Op_Plan{ok = false, physical_blocked = true, error_msg = dp.note} }
		plan.fee_usd = dp.fee_usd
		plan.duration_s = max(i64(25), i64(math.round(240.0 * bon.op_time_mult)))
		plan.title = "KINETIC IMPACTOR DEFLECT"
		plan.actor_name = dp.craft_name
		plan.actor_id = dp.craft_id
		plan.note = fmt.tprintf("%s · applies momentum-conserving deflection impulse", dp.note)

	case .Resupply:
		if obj.kind != .Space_Station || obj.owner_agency != s.ag.id {
			return Op_Plan{ok = false, error_msg = "Select an agency-owned space station to resupply."}
		}
		if obj.modules.supply_pct >= 99.0 {
			return Op_Plan{ok = false, error_msg = "Station consumables are already at 100%."}
		}
		plan.fee_usd = RESUPPLY_COST_USD
		plan.duration_s = max(i64(15), i64(math.round(40.0 * bon.op_time_mult)))
		plan.title = "RESUPPLY ORBITAL STATION"
		plan.actor_name = "Cargo Ferry"
		plan.note = fmt.tprintf("Restores %s consumables to 100%% for refinery ops.", obj.designation)
	}

	plan.can_afford = s.ag.funds_usd >= plan.fee_usd
	return plan
}

session_start_operation :: proc(s: ^Session, kind: Op_Kind, obj_id: u64, mode: Op_Mode = .Standard) -> (op_id: u64, ok: bool, msg: string) {
	plan := session_plan_operation(s, kind, obj_id, mode)
	if !plan.ok { return 0, false, plan.error_msg }
	if !plan.can_afford {
		return 0, false, fmt.tprintf("Need $%dk for %s (agency has $%dk).", plan.fee_usd / 1000, plan.title, s.ag.funds_usd / 1000)
	}
	if plan.fee_usd > 0 {
		s.ag.funds_usd -= plan.fee_usd
	}
	op_id = s.next_op_id
	s.next_op_id += 1
	append(&s.operations, Timed_Operation{
		id         = op_id,
		kind       = plan.kind,
		mode       = plan.mode,
		obj_id     = plan.obj_id,
		obj_name   = strings.clone(plan.obj_name),
		title      = strings.clone(plan.title),
		actor_name = strings.clone(plan.actor_name),
		actor_id   = plan.actor_id,
		fee_usd    = plan.fee_usd,
		start_s    = s.u.now_s,
		end_s      = s.u.now_s + plan.duration_s,
		duration_s = plan.duration_s,
		est_payout = plan.est_payout,
		completed  = false,
	})
	s.state_rev += 1
	dur_txt := plan.duration_s < 120 ? fmt.tprintf("%ds", plan.duration_s) : fmt.tprintf("%.1fm", f64(plan.duration_s) / 60.0)
	return op_id, true, fmt.tprintf("Started %s on %s via %s (ETA %s).", plan.title, plan.obj_name, plan.actor_name, dur_txt)
}

@(private="file")
push_op_result :: proc(s: ^Session, res: Op_Result) {
	append(&s.last_op_results, res)
	for len(s.last_op_results) > 10 {
		destroy_op_result(&s.last_op_results[0])
		ordered_remove(&s.last_op_results, 0)
	}
}

@(private="file")
complete_operation :: proc(s: ^Session, op: ^Timed_Operation, exec_s: i64) {
	op.completed = true
	obj, found := session_find_object(s, op.obj_id)
	if !found || !obj.alive {
		push_op_result(s, Op_Result{
			id = op.id, kind = op.kind, obj_id = op.obj_id,
			obj_name = strings.clone(op.obj_name), actor_id = op.actor_id,
			headline = fmt.aprintf("%s aborted", op.title),
			detail = strings.clone("Target no longer intact."),
			completed_s = exec_s,
		})
		return
	}

	bon := session_staff_bonuses(s)
	is_deep := op.mode == .Deep
	delta_usd: i64 = 0
	headline := ""
	detail := ""
	unlock_dossier := false

	switch op.kind {
	case .Observe:
		cur := universe_get_knowledge(&s.u, s.ag.id, obj.id)
		bounty := cur.observation_count > 0 ? reacquisition_bounty_usd(cur) : i64(0)
		cur.observation_count += 1
		cur.last_observed_s = exec_s
		dish_div := math.pow(0.5, f64(s.ag.deep_dishes_built)) * bon.sigma_mult * (is_deep ? 0.65 : 1.0)
		rew: i64 = 12_000
		#partial switch cur.level {
		case .Undetected:
			cur.level = .Unidentified_Track
			cur.sigma_km = 60.0 * dish_div
			rew = 20_000
		case .Unidentified_Track:
			cur.level = .Orbit_Determined
			cur.sigma_km = 8.0 * dish_div
			rew = 45_000
		case .Orbit_Determined:
			cur.level = .Identified
			cur.sigma_km = 1.0 * dish_div
			cur.catalogued = true
			rew = 85_000
			unlock_dossier = true
		case:
			cur.sigma_km = max(0.05, cur.sigma_km * 0.55)
		}
		cur.along_track_sigma_km = cur.sigma_km * 0.92
		cur.cross_track_sigma_km = max(0.02, cur.sigma_km * 0.39)
		if len(obj.discovered_by) == 0 && obj.kind != .Natural_Moon && obj.kind != .Space_Station {
			obj.discovered_by = strings.clone(s.ag.id)
			obj.discovered_at = exec_s
			s.ag.discoveries += 1
			rew += 100_000
			unlock_dossier = true
			universe_push_event(&s.u, exec_s, .Object_Discovered, s.ag.id, obj.id,
				fmt.tprintf("First discovery logged: %s", obj.unid_code),
				fmt.tprintf("%s locked initial ephemeris via %s.", s.ag.id, op.actor_name))
		}
		rew = i64(math.round(f64(rew + bounty) * (is_deep ? 1.3 : 1.0)))
		universe_set_knowledge(&s.u, s.ag.id, cur)
		s.ag.funds_usd += rew
		s.ag.science_sold_usd += rew
		delta_usd = rew
		headline = fmt.tprintf("Fix acquired: %s (LVL %d/4)", universe_visible_name(&s.u, s.ag.id, obj^), int(cur.level))
		detail = fmt.tprintf("Sigma %.1f km · tracking stipend +$%dk.", cur.sigma_km, rew / 1000)

	case .Triangulate:
		earth_p, _ := body_heliocentric_state(.Earth, exec_s)
		obs_a := len(s.ag.ground_stations) > 0 ? ground_station_helio_pos(s.ag.ground_stations[0], exec_s) : earth_p
		obs_b := obs_a
		partner := "RELAY-NET"
		if len(s.ag.ground_stations) >= 2 {
			obs_b = ground_station_helio_pos(s.ag.ground_stations[1], exec_s)
			partner = s.ag.id
		} else {
			for ro in s.u.objects {
				if ro.alive && ro.is_relay && !ro.in_safe_mode {
					obs_b, _ = resolve_object_heliocentric_pos(ro, exec_s)
					partner = len(ro.owner_agency) > 0 ? ro.owner_agency : "RELAY-NET"
					break
				}
			}
		}
		res := apply_cooperative_triangulation(&s.u, s.ag.id, partner, obs_a, obs_b, obj.id, exec_s)
		if res.ok {
			s.triangulations += 1
			bonus_usd := i64(95_000) + reacquisition_bounty_usd(universe_get_knowledge(&s.u, s.ag.id, obj.id))
			s.ag.funds_usd += bonus_usd
			delta_usd = bonus_usd
			headline = fmt.tprintf("Triangulated %s", universe_visible_name(&s.u, s.ag.id, obj^))
			detail = fmt.tprintf("Baseline %.0f km · sigma %.2f km (+$%dk).", res.baseline_km, res.combined_sigma_km, bonus_usd / 1000)
		} else {
			headline = fmt.tprintf("Triangulation inconclusive: %s", universe_visible_name(&s.u, s.ag.id, obj^))
			detail = "Insufficient angular parallax between available stations and relays."
		}

	case .Detumble:
		obj.is_tumbling = false
		obj.spin_period_s = 0.0
		if op.actor_id > 0 {
			if actor, ok_a := session_find_object(s, op.actor_id); ok_a && actor.alive {
				actor.dv_budget_ms = max(0.0, actor.dv_budget_ms - 18.0)
			}
		}
		universe_push_event(&s.u, exec_s, .Detumble_Complete, s.ag.id, obj.id,
			fmt.tprintf("Detumbled %s", universe_visible_name(&s.u, s.ag.id, obj^)),
			"Target attitude stabilized for safe docking, mining, or repurposing.")
		headline = fmt.tprintf("Detumbled %s", universe_visible_name(&s.u, s.ag.id, obj^))
		detail = "Target spin rate zeroed for safe rendezvous."

	case .Survey:
		unlock_dossier = true
		was_unid := obj.kind == .Unidentified_Object
		if was_unid {
			obj.kind = obj.true_kind
			obj.spectral = obj.kind == .Asteroid ? .M_Metallic : .A_Artificial_Alloy
			universe_push_event(&s.u, exec_s, .Object_Classified, s.ag.id, obj.id,
				fmt.tprintf("%s classified as %s (%s)", obj.unid_code, object_kind_label(obj.kind), obj.designation),
				fmt.tprintf("Trajectory fit & spectral return verified via %s.", op.actor_name))
		}
		sig := 0.35 * bon.sigma_mult
		universe_set_knowledge(&s.u, s.ag.id, Catalog_Entry{
			object_id = obj.id, level = .Spectral_Assayed, sigma_km = sig,
			along_track_sigma_km = sig * 0.92, cross_track_sigma_km = sig * 0.39,
			last_observed_s = exec_s, observation_count = 4, catalogued = true, notes = "assayed",
		})
		if obj.kind == .Asteroid && obj.assay.platinum_ppm >= 100.0 {
			universe_push_event(&s.u, exec_s, .Platinum_Discovery, s.ag.id, obj.id,
				fmt.tprintf("Platinum-rich asteroid surveyed: %s (%.1f ppm Pt)", obj.designation, obj.assay.platinum_ppm),
				fmt.tprintf("M-type metallic assay confirmed (%.1f%% Fe).", obj.assay.iron_pct))
		}
		if !s.science_claimed[obj.id] {
			s.science_claimed[obj.id] = true
			raw := 110_000.0 + obj.assay.platinum_ppm * 1_800.0 + obj.assay.water_ice_pct * 1_400.0 + obj.assay.rare_earth_ppm * 600.0
			pkg_val := i64(math.round(raw * bon.science_mult * (is_deep ? 1.35 : 1.0)))
			pid := s.next_science_id
			s.next_science_id += 1
			append(&s.science_queue, Science_Package{
				id = pid, obj_id = obj.id,
				name = strings.clone(obj.designation),
				spectral = strings.clone(spectral_label(obj.spectral)),
				amount_usd = pkg_val,
			})
			s.ag.unsold_science_usd += pkg_val
			headline = was_unid ? fmt.tprintf("Classified %s -> %s", obj.unid_code, obj.designation) : fmt.tprintf("Assay complete: %s", obj.designation)
			detail = fmt.tprintf("Calibrated science package ready (+$%dk) — broker once in SPECTRA.", pkg_val / 1000)
		} else {
			headline = fmt.tprintf("Re-calibrated %s", obj.designation)
			detail = "Orbit covariance sharpened (science package already claimed)."
		}

	case .Service:
		pay := obj.owner_agency == s.ag.id ? i64(0) : i64(math.round((180_000.0 + (100.0 - obj.health_pct) * 6_000.0) * (is_deep ? 1.3 : 1.0)))
		obj.health_pct = 100.0
		obj.in_safe_mode = false
		obj.rad_fault = false
		obj.rad_dose_krad = 0.0
		if obj.battery_cap_wh > 0.0 { obj.battery_wh = obj.battery_cap_wh }
		s.ag.funds_usd += pay
		delta_usd = pay
		if is_deep && op.actor_id > 0 {
			if actor, ok_a := session_find_object(s, op.actor_id); ok_a && actor.alive {
				actor.health_pct = max(40.0, actor.health_pct - bon.push_wear_dmg)
			}
		}
		headline = fmt.tprintf("Serviced %s to 100%%", obj.designation)
		detail = fmt.tprintf("Thrusters & bus restored via %s (+$%dk).", op.actor_name, pay / 1000)
		universe_push_event(&s.u, exec_s, .Contract_Completed, s.ag.id, obj.id, headline, detail)

	case .Mine:
		kg := min(3_000.0 * bon.mine_yield_mult * (is_deep ? 1.4 : 1.0), max(0.0, obj.ore_remaining_kg))
		obj.ore_remaining_kg = max(0.0, obj.ore_remaining_kg - kg)
		obj.mined_ore_kg += kg
		val := i64(math.round(kg * (14.0 + obj.assay.platinum_ppm * 1.2 + obj.assay.water_ice_pct * 1.8)))
		s.ag.funds_usd += val
		s.ag.ore_revenue_usd += val
		delta_usd = val
		if is_deep && op.actor_id > 0 {
			if actor, ok_a := session_find_object(s, op.actor_id); ok_a && actor.alive {
				actor.health_pct = max(40.0, actor.health_pct - bon.push_wear_dmg)
			}
		}
		headline = fmt.tprintf("Mined %.0f kg from %s", kg, obj.designation)
		detail = fmt.tprintf("Ore revenue +$%dk · %.0f kg vein remaining.", val / 1000, obj.ore_remaining_kg)

	case .Salvage:
		obj.alive = false
		obj.health_pct = 0.0
		val := i64(math.round(f64(max(i64(45_000), obj.assay.salvage_value_usd)) * (is_deep ? 1.35 : 1.0)))
		s.ag.funds_usd += val
		delta_usd = val
		headline = fmt.tprintf("Salvaged hazard %s", obj.designation)
		detail = fmt.tprintf("Debris removed from orbit (+$%dk).", val / 1000)
		universe_push_event(&s.u, exec_s, .Object_Discovered, s.ag.id, obj.id, headline, detail)

	case .Sample:
		if obj.sample_collected { return }
		obj.sample_collected = true
		rew := i64(math.round(620_000.0 * bon.science_mult * (is_deep ? 1.3 : 1.0)))
		s.ag.funds_usd += rew
		s.ag.science_sold_usd += rew
		delta_usd = rew
		unlock_dossier = true
		headline = fmt.tprintf("Coma sample returned: %s", obj.designation)
		detail = fmt.tprintf("Volatile analysis credited +$%dk.", rew / 1000)
		universe_push_event(&s.u, exec_s, .Object_Discovered, s.ag.id, obj.id, headline, detail)

	case .Repurpose:
		_ = act_repurpose_derelict(&s.u, s.ag.id, obj.id, exec_s)
		obj.dv_budget_ms = 1_800.0
		unlock_dossier = true
		headline = fmt.tprintf("Repurposed %s into active relay", obj.designation)
		detail = "Now part of your fleet with 15% relay discount & 1,800 m/s dv."
		universe_push_event(&s.u, exec_s, .Player_Relay_Online, s.ag.id, obj.id, headline, detail)

	case .Map_Moon:
		obj.surface_mapped_pct = min(100.0, obj.surface_mapped_pct + (is_deep ? 30.0 : 20.0))
		obj.infra_outposts += 1
		obj.is_relay = true
		obj.relay_fee_discount_pct = min(40.0, f64(obj.infra_outposts) * 10.0)
		unlock_dossier = true
		headline = fmt.tprintf("%s mapped to %.0f%%", obj.designation, obj.surface_mapped_pct)
		detail = fmt.tprintf("Outpost #%d online (%.0f%% local relay discount).", obj.infra_outposts, obj.relay_fee_discount_pct)
		universe_push_event(&s.u, exec_s, .Station_Expanded, s.ag.id, obj.id, headline, detail)

	case .Deflect:
		res := act_redirect_asteroid(&s.u, s.ag.id, obj.id, 15.0, exec_s)
		s.deflections += 1
		headline = fmt.tprintf("Deflected %s", obj.designation)
		detail = res.summary
		universe_push_event(&s.u, exec_s, .Planetary_Defense, s.ag.id, obj.id, headline, detail)

	case .Resupply:
		obj.modules.supply_pct = 100.0
		obj.health_pct = min(100.0, obj.health_pct + 10.0)
		headline = fmt.tprintf("Resupplied %s", obj.designation)
		detail = "Station consumables restored to 100% for continuous refinery ops."
	}

	push_op_result(s, Op_Result{
		id = op.id, kind = op.kind, obj_id = obj.id,
		obj_name = strings.clone(universe_visible_name(&s.u, s.ag.id, obj^)),
		actor_id = op.actor_id,
		headline = strings.clone(headline),
		detail = strings.clone(detail),
		delta_usd = delta_usd,
		unlock_dossier = unlock_dossier,
		completed_s = exec_s,
	})
	s.progress.stats.ops_done += 1
	if op.kind == .Observe || op.kind == .Triangulate || op.kind == .Survey { s.progress.milestones.observe = true }
	s.state_rev += 1
}

session_advance_operations :: proc(s: ^Session, target_s: i64) -> int {
	done_count := 0
	for &op in s.operations {
		if op.completed || target_s < op.end_s { continue }
		complete_operation(s, &op, op.end_s)
		done_count += 1
	}
	// Prune completed operations beyond latest 8
	if len(s.operations) > 24 {
		kept := make([dynamic]Timed_Operation, 0, len(s.operations))
		comp_seen := 0
		for i := len(s.operations) - 1; i >= 0; i -= 1 {
			op := s.operations[i]
			if !op.completed || comp_seen < 8 {
				if op.completed { comp_seen += 1 }
				append(&kept, op)
			} else {
				destroy_timed_op(&s.operations[i])
			}
		}
		// Reverse back to chronological order
		for i := 0; i < len(kept) / 2; i += 1 {
			j := len(kept) - 1 - i
			kept[i], kept[j] = kept[j], kept[i]
		}
		delete(s.operations)
		s.operations = kept
	}
	return done_count
}

session_next_op_eta :: proc(s: ^Session) -> (eta_s: i64, found: bool) {
	soonest := max(i64)
	for op in s.operations {
		if !op.completed && op.end_s > s.u.now_s && op.end_s < soonest {
			soonest = op.end_s
			found = true
		}
	}
	for cmd in s.es.cmd_queue {
		if !cmd.executed && cmd.deliver_at_s > s.u.now_s && cmd.deliver_at_s < soonest {
			soonest = cmd.deliver_at_s
			found = true
		}
	}
	return soonest, found
}

@(private="file")
push_decision :: proc(s: ^Session, kind: Decision_Kind, obj_id, probe_id: u64, title, detail, primary_lbl, secondary_lbl: string) {
	active := 0
	for d in s.decisions {
		if !d.resolved {
			active += 1
			if d.kind == kind && d.obj_id == obj_id { return }
		}
	}
	if active >= 3 { return }
	did := s.next_decision_id
	s.next_decision_id += 1
	append(&s.decisions, Decision_Prompt{
		id = did, kind = kind, obj_id = obj_id, probe_id = probe_id,
		title = strings.clone(title), detail = strings.clone(detail),
		primary_label = strings.clone(primary_lbl), secondary_label = strings.clone(secondary_lbl),
		created_s = s.u.now_s,
	})
	resolved := 0
	for d in s.decisions { if d.resolved { resolved += 1 } }
	for resolved > 16 {
		removed := false
		for i := 0; i < len(s.decisions); i += 1 {
			if s.decisions[i].resolved {
				destroy_decision(&s.decisions[i])
				ordered_remove(&s.decisions, i)
				resolved -= 1
				removed = true
				break
			}
		}
		if !removed { break }
	}
}

// Re-anchors a legacy Solo-Sandbox save that was warped ahead of real UTC time back onto live UTC
// without discarding player progress, fleet, or active operations.
session_reanchor_realtime :: proc(s: ^Session, now_s: i64) {
	if now_s <= 0 || now_s >= s.u.now_s { return }
	delta := now_s - s.u.now_s // negative shift back to real UTC
	s.u.epoch_s += delta
	s.u.now_s = now_s
	for &obj in s.u.objects {
		obj.orbit.epoch_s += delta
	}
	for &op in s.operations {
		op.start_s += delta
		op.end_s += delta
	}
	for &tr in s.es.transfers {
		tr.depart_s += delta
		tr.arrive_s += delta
		tr.transfer_orbit.epoch_s += delta
	}
	for &cmd in s.es.cmd_queue {
		cmd.sent_s += delta
		cmd.deliver_at_s += delta
	}
	for &sh in s.es.shuttle_loops {
		sh.last_haul_s += delta
	}
	s.state_rev += 1
}

session_advance :: proc(s: ^Session, target_s: i64) -> Advance_Digest {
	if target_s <= s.u.now_s { return {} }
	start_s := s.u.now_s
	span := target_s - start_s
	funds_before := s.ag.funds_usd
	prev_ev_seq := s.u.next_event_seq
	prev_visitors := s.es.visitors_spawned
	prev_shuttle_rev := s.es.shuttle_revenue_usd

	// 1. Advance all 20 physics modules across the Solar System
	universe_advance(&s.u, &s.es, target_s, s.ag.id)

	// 2. Complete timed operations
	ops_done := session_advance_operations(s, target_s)

	// 3. Daily cashflow + station refinery supply burn + mining shuttle ore revenue + offline grace floor
	days := f64(span) / DAY_S
	cf := session_daily_cashflow(s)
	burn_usd := i64(math.round(f64(cf.burn_daily) * days))
	refinery_income: f64 = 0
	for &obj in s.u.objects {
		if obj.alive && obj.owner_agency == s.ag.id && obj.kind == .Space_Station && obj.modules.refinery > 0 {
			active_days := min(days, max(0.0, (obj.modules.supply_pct - 10.0) / (2.5 * f64(obj.modules.refinery))))
			refinery_income += active_days * f64(obj.modules.refinery) * 65_000.0
			obj.modules.supply_pct = max(0.0, obj.modules.supply_pct - days * 2.5 * f64(obj.modules.refinery))
		}
	}
	bon := session_staff_bonuses(s)
	shuttle_rev_delta := i64(math.round(f64(max(i64(0), s.es.shuttle_revenue_usd - prev_shuttle_rev)) * bon.shuttle_mult))
	passive_usd := i64(math.round(refinery_income + f64(cf.toll_daily) * days))
	net_econ := passive_usd + shuttle_rev_delta - burn_usd

	if net_econ < 0 {
		prev_funds := s.ag.funds_usd
		new_funds := prev_funds + net_econ
		s.ag.funds_usd = max(new_funds, min(prev_funds, OFFLINE_GRACE_FLOOR_USD))
	} else { s.ag.funds_usd += net_econ }
	s.ag.total_burn_paid_usd += burn_usd
	s.ag.passive_revenue_usd += passive_usd
	s.ag.ore_revenue_usd += shuttle_rev_delta
	s.ag.relay_toll_revenue_usd += i64(math.round(f64(cf.toll_daily) * days))
	if ops_done > 0 { session_evaluate_progress(s) }

	// 4. Surface emergent decision alerts (conjunction threats & interstellar visitors)
	if len(s.es.warnings) > 0 && target_s - s.last_conjunction_dec_s >= 3_600 {
		for w in s.es.warnings {
			oa, ok_a := session_find_object(s, w.obj_a)
			ob, ok_b := session_find_object(s, w.obj_b)
			if !ok_a || !ok_b { continue }
			owned_probe: u64 = 0
			if oa.owner_agency == s.ag.id && oa.kind == .Player_Probe { owned_probe = oa.id }
			else if ob.owner_agency == s.ag.id && ob.kind == .Player_Probe { owned_probe = ob.id }
			if owned_probe > 0 {
				s.last_conjunction_dec_s = target_s
				push_decision(s, .Conjunction, owned_probe, owned_probe,
					fmt.tprintf("CONJUNCTION ALERT: %s / %s", oa.designation, ob.designation),
					fmt.tprintf("Predicted miss %.2f km (%.2f km/s). Execute +12 m/s evasion burn or hold orbit?", w.miss_km, w.rel_v_kms),
					"EVADE (+12 m/s)", "HOLD ORBIT")
				break
			}
		}
	}
	if s.es.visitors_spawned > prev_visitors {
		for i := len(s.u.objects) - 1; i >= 0; i -= 1 {
			o := s.u.objects[i]
			if o.alive && o.kind == .Comet && o.orbit.e >= 1.0 {
				push_decision(s, .Visitor, o.id, 0,
					fmt.tprintf("INTERSTELLAR VISITOR: %s", o.designation),
					fmt.tprintf("Hyperbolic interloper (e=%.2f) inbound. Plot rapid intercept in TRAJECT?", o.orbit.e),
					"LOCK IN TRAJECT", "ARCHIVE")
				break
			}
		}
	}

	// 5. Keep event log bounded & refresh contracts/progress
	if len(s.u.events) > 350 {
		drop := len(s.u.events) - 350
		for i in 0 ..< drop {
			delete(s.u.events[i].agency_id)
			delete(s.u.events[i].headline)
			delete(s.u.events[i].detail)
		}
		copy(s.u.events[:350], s.u.events[drop:])
		resize(&s.u.events, 350)
	}

	agency_refresh_contracts(&s.u, &s.ag)
	session_evaluate_progress(s)
	s.state_rev += 1

	new_evs := 0
	for ev in s.u.events {
		if ev.seq > prev_ev_seq && ev.seq > s.historical_cutoff_seq { new_evs += 1 }
	}
	return Advance_Digest{
		elapsed_s       = span,
		net_funds_usd   = s.ag.funds_usd - funds_before,
		burn_usd        = burn_usd,
		passive_usd     = passive_usd,
		ops_completed   = ops_done,
		new_event_count = new_evs,
	}
}

session_sell_science :: proc(s: ^Session) -> (count: int, total_usd: i64, ok: bool, msg: string) {
	if len(s.science_queue) == 0 {
		return 0, 0, false, "No calibrated science packages queued. Complete a Level-4 Spectral Assay first."
	}
	for &p in s.science_queue {
		total_usd += p.amount_usd
		destroy_science_pkg(&p)
	}
	count = len(s.science_queue)
	clear(&s.science_queue)
	s.ag.unsold_science_usd = 0
	s.ag.funds_usd += total_usd
	s.ag.science_sold_usd += total_usd
	s.progress.stats.science_sold_count += count
	session_evaluate_progress(s)
	universe_push_event(&s.u, s.u.now_s, .Object_Discovered, s.ag.id, 0,
		fmt.tprintf("Sold %d calibrated science package%s (+$%dk)", count, count == 1 ? "" : "s", total_usd / 1000),
		"Verified Level-4 spectral assay data brokered to research consortia.")
	s.state_rev += 1
	return count, total_usd, true, fmt.tprintf("Sold %d calibrated science package%s for +$%dk.", count, count == 1 ? "" : "s", total_usd / 1000)
}

session_eval_blueprint_with_grant :: proc(s: ^Session, bp: Spacecraft_Blueprint, target_body: Body_ID) -> (m: Blueprint_Metrics, first_grant: i64) {
	m = evaluate_blueprint(&s.u, s.ag.id, bp, target_body)
	bon := session_staff_bonuses(s)
	m.delta_v_ms *= bon.launch_dv_mult
	if !s.progress.first_launch_grant_used {
		first_grant = min(FIRST_LAUNCH_GRANT_USD, max(i64(0), m.final_cost_usd - 450_000))
		m.final_cost_usd -= first_grant
	}
	return m, first_grant
}

session_deploy_blueprint :: proc(s: ^Session, bp: Spacecraft_Blueprint, target_body: Body_ID) -> (obj_id: u64, ok: bool, msg: string) {
	clean_name, name_ok, name_err := validate_craft_designation(bp.name)
	if !name_ok {
		return 0, false, name_err
	}
	bp_clean := bp
	bp_clean.name = clean_name
	m, grant := session_eval_blueprint_with_grant(s, bp_clean, target_body)
	if !m.fits_launcher {
		return 0, false, fmt.tprintf("Overweight: %.0f kg exceeds launcher limit %.0f kg.", m.wet_mass_kg, m.max_payload_kg)
	}
	if s.ag.funds_usd < m.final_cost_usd {
		return 0, false, fmt.tprintf("Insufficient funds: need $%.2fM, agency has $%.2fM.", f64(m.final_cost_usd) / 1e6, f64(s.ag.funds_usd) / 1e6)
	}
	// Temporarily top up agency by grant amount if active so agency_launch_spacecraft deducts exact net cost
	if grant > 0 {
		s.ag.funds_usd += grant
		s.progress.first_launch_grant_used = true
	}
	obj_id, _, ok, msg = agency_launch_spacecraft(&s.u, &s.ag, bp_clean, target_body, s.u.now_s)
	if !ok {
		if grant > 0 {
			s.ag.funds_usd -= grant
			s.progress.first_launch_grant_used = false
		}
		return 0, false, msg
	}
	if deployed, found := session_find_object(s, obj_id); found {
		deployed.dv_budget_ms = m.delta_v_ms
		if len(s.progress.first_sat_name) == 0 {
			s.progress.first_sat_name = strings.clone(deployed.designation)
		}
	}
	s.progress.stats.sats_launched += 1
	session_evaluate_progress(s)
	s.state_rev += 1
	return obj_id, true, msg
}

session_resolve_decision :: proc(s: ^Session, dec_id: u64, choice: string) -> (ok: bool, focus_id: u64, open_app: string, msg: string) {
	for &d in s.decisions {
		if d.id != dec_id || d.resolved { continue }
		if choice == "dismiss" {
			d.resolved = true
			s.state_rev += 1
			return true, 0, "", fmt.tprintf("Logged & dismissed: %s.", d.title)
		}
		if d.kind == .Conjunction && choice == "primary" && d.probe_id > 0 {
			cid, _, _, qmsg := queue_probe_command_rf(&s.u, &s.es, &s.ag, d.probe_id, .Evasion_Burn, 0, .Earth, 12.0, 0.0, 0, s.u.now_s)
			if cid == 0 { return false, d.probe_id, "", qmsg }
			d.resolved = true
			s.state_rev += 1
			return true, d.probe_id, "", qmsg
		}
		if d.kind == .Visitor && choice == "primary" {
			d.resolved = true
			s.state_rev += 1
			return true, d.obj_id, "traject", fmt.tprintf("Locked interstellar visitor for intercept planning.")
		}
		d.resolved = true
		s.state_rev += 1
		return true, d.obj_id, "", "Decision recorded."
	}
	return false, 0, "", "Decision already resolved."
}

session_set_callsign :: proc(s: ^Session, new_callsign: string) {
	clean := strings.trim_space(new_callsign)
	if len(clean) == 0 || clean == s.ag.id { return }
	old_id := s.ag.id
	new_id := strings.to_upper(clean[:min(len(clean), 24)])
	for &o in s.u.objects {
		if o.owner_agency == old_id {
			delete(o.owner_agency)
			o.owner_agency = strings.clone(new_id)
		}
	}
	// Migrate fog-of-knowledge keys to new callsign
	migrated := make(map[string]Catalog_Entry, len(s.u.knowledge))
	old_prefix := fmt.tprintf("%s:", old_id)
	for k, v in s.u.knowledge {
		if strings.has_prefix(k, old_prefix) {
			suffix := k[len(old_prefix):]
			nk := fmt.aprintf("%s:%s", new_id, suffix)
			migrated[nk] = v
			delete(k)
		} else {
			migrated[k] = v
		}
	}
	delete(s.u.knowledge)
	s.u.knowledge = migrated
	delete(s.ag.id)
	s.ag.id = new_id
	s.state_rev += 1
}

// Pure read-only real-world physics dry-run (Orbit Lab console engine!).
// Zero side effects on agency funds, fleet, or universe state.
session_lab_simulate :: proc(s: ^Session, cfg: Lab_Sim_Config) -> Lab_Sim_Report {
	b := SOLAR_BODIES[cfg.parent]
	a_km := b.radius_km + max(120.0, cfg.alt_km)
	ecc := clamp(cfg.ecc, 0.0, 0.92)
	el := Kepler_Elements{
		parent   = cfg.parent,
		a_km     = a_km,
		e        = ecc,
		i_rad    = clamp(cfg.inc_deg, 0.0, 180.0) * DEG2RAD,
		lan_rad  = 0.0,
		argp_rad = 0.0,
		m0_rad   = 0.0,
		epoch_s  = s.u.now_s,
	}

	j2 := compute_j2_rates(el)
	per_s := kepler_period_s(el)
	drag_mult := 1.0 + max(0.0, cfg.kp_index - 2.0) * 0.45

	probe := Space_Object{
		id              = 0,
		kind            = .Player_Probe,
		orbit           = el,
		mass_kg         = max(50.0, cfg.mass_kg),
		dry_mass_kg     = max(50.0, cfg.mass_kg * 0.65),
		area_m2         = max(1.0, cfg.area_m2),
		cd              = 2.2,
		power_source    = cfg.power_source,
		power_w         = max(100.0, cfg.power_1au_w),
		battery_wh      = max(100.0, cfg.battery_cap_wh),
		battery_cap_wh  = max(100.0, cfg.battery_cap_wh),
		rad_hardening   = clamp(cfg.rad_hardening, 0.0, 0.95),
		heat_shield_kg  = max(0.0, cfg.heat_shield_kg),
		alive           = true,
	}

	days := clamp(cfg.duration_days, 1.0, 365.0)
	dt_s := days * DAY_S
	start_alt := kepler_periapsis_km(probe.orbit) - b.radius_km
	drag_res := apply_atmospheric_drag(&probe, dt_s, drag_mult)
	end_alt := kepler_periapsis_km(probe.orbit) - b.radius_km

	pt := evaluate_power_thermal(probe, s.u.now_s)
	rad := sample_radiation_belt(el, probe.rad_hardening, s.u.now_s)
	total_rad := rad.shielded_krad_day * days
	ecl_wh_draw := pt.load_w * (per_s / 3600.0) * pt.eclipse_fraction
	bat_min_pct := clamp((1.0 - ecl_wh_draw / max(1.0, probe.battery_cap_wh)) * 100.0, 0.0, 100.0)

	aero_min, aero_max: f64
	aero_ok := false
	if b.atmo_top_km > 0.0 {
		plan := plan_aerobraking_corridor(cfg.parent, 3.2, probe.mass_kg, probe.area_m2, probe.heat_shield_kg)
		aero_ok = plan.viable
		if plan.viable {
			aero_min = max(25.0, plan.recommended_peri_alt_km - 12.0)
			aero_max = plan.recommended_peri_alt_km + 18.0
		}
	}

	return Lab_Sim_Report{
		period_min        = per_s / 60.0,
		j2_dlan_deg_day   = j2.d_lan_deg_day,
		j2_dargp_deg_day  = j2.d_argp_deg_day,
		drag_mult         = drag_mult,
		est_lifetime_days = estimate_orbital_lifetime_days(el, probe.mass_kg, probe.area_m2, probe.cd, drag_mult),
		alt_loss_km       = max(0.0, start_alt - end_alt),
		reentered         = drag_res.reentered,
		eclipse_fraction  = pt.eclipse_fraction,
		solar_flux_w_m2   = pt.solar_flux_w_m2,
		eq_temp_k         = pt.eq_temp_k,
		battery_min_pct   = bat_min_pct,
		rad_krad_day      = rad.shielded_krad_day,
		rad_total_krad    = total_rad,
		rad_fault_risk    = total_rad >= 30.0,
		aero_corridor_min = aero_min,
		aero_corridor_max = aero_max,
		aero_viable       = aero_ok,
	}
}
