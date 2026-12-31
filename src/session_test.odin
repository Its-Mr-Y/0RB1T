package orbit

import "core:fmt"
import "core:strings"
import "core:testing"
import "sim"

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

	r_adv := sim.session_dispatch_json(&s, fmt.tprintf(`{{"cmd":"advance","targetS":%d}}`, eta + 2), context.temp_allocator)
	testing.expect(t, strings.contains(r_adv, `"opsCompleted":1`))
	testing.expect(t, len(s.science_queue) == 1)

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
