package orbit_wasm

import "base:runtime"
import "core:math"
import sim "../sim"

// =========================================================================
// 0RB1T WEBASSEMBLY CORE ABI (`0rb1t-core.wasm`)
// Single authoritative Odin physics & agency simulation shared by Web,
// Android WebView, OpenGame, and Local Desktop.
//
// Design invariants:
//   1. Hot 60 FPS rendering uses flat linear-memory `f64` buffers filled in
//      a single `wasm_compute_frame` call — zero per-frame allocations and
//      zero JS-WASM boundary churn.
//   2. Stateful mutations & rich queries flow through one deterministic JSON
//      command channel (`wasm_dispatch`), reusing persistent I/O buffers.
//   3. Every exported entrypoint resets `context.temp_allocator` before return.
// =========================================================================

MAX_BODIES      :: len(sim.Body_ID)
MAX_RENDER_OBJS :: 4096
MAX_REAL_OBJS   :: 1024
MAX_DISPATCH_BYTES :: 16 * 1024 * 1024
MAX_WARMUP_DAYS :: 365
MAX_CURVE_PTS   :: 192

@(private="file") g_initialized: bool
@(private="file") g_session:     sim.Session

// Zero-copy linear-memory frame buffers read directly as Float64Array in JS
@(private="file") g_body_pos:   [MAX_BODIES * 3]f64
@(private="file") g_obj_pos:    [MAX_RENDER_OBJS * 3]f64
@(private="file") g_real_pos:   [MAX_REAL_OBJS * 6]f64 // [helio_x,y,z, rel_x,y,z]
@(private="file") g_curve_pos:  [MAX_CURVE_PTS * 3]f64
@(private="file") g_aux_f64:    [16]f64 // [obj_hx,hy,hz, link_tx,ty,tz, rel_vx,vy,vz, ...]

@(private="file") g_obj_count:  i32
@(private="file") g_real_count: i32

// Reusable JSON command I/O buffers
@(private="file") g_in_buf:  [dynamic]byte
@(private="file") g_out_buf: [dynamic]byte

@(private="file")
ensure_init :: proc() {
	if !g_initialized {
		g_session = sim.session_init(2026, 0, 0)
		g_initialized = true
	}
}

@(export)
wasm_init :: proc "c" (seed: i64, warmup_days: i32, now_unix_s: i64) -> i32 {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)

	if g_initialized {
		sim.session_destroy(&g_session)
	}
	eff_seed := seed > 0 ? u64(seed) : u64(2026)
	safe_warmup := clamp(int(warmup_days), 0, MAX_WARMUP_DAYS)
	g_session = sim.session_init(eff_seed, safe_warmup, now_unix_s)
	g_initialized = true
	return i32(len(g_session.u.objects))
}

@(export)
wasm_state_rev :: proc "c" () -> i32 {
	if !g_initialized { return 0 }
	return i32(g_session.state_rev)
}

@(export)
wasm_in_buf_ptr :: proc "c" (need_bytes: i32) -> rawptr {
	context = runtime.default_context()
	if need_bytes < 0 || need_bytes > MAX_DISPATCH_BYTES { return nil }
	want := max(1024, int(need_bytes))
	if len(g_in_buf) < want {
		resize(&g_in_buf, want)
	}
	return raw_data(g_in_buf)
}

@(export)
wasm_out_buf_ptr :: proc "c" () -> rawptr {
	if len(g_out_buf) == 0 { return nil }
	return raw_data(g_out_buf)
}

@(export)
wasm_dispatch :: proc "c" (in_len: i32) -> i32 {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	ensure_init()

	if in_len <= 0 || int(in_len) > len(g_in_buf) || int(in_len) > MAX_DISPATCH_BYTES {
		err_resp := `{"ok":false,"error":"invalid input length"}`
		clear(&g_out_buf)
		append(&g_out_buf, ..transmute([]byte)err_resp)
		return i32(len(g_out_buf))
	}
	n := int(in_len)
	cmd_str := string(g_in_buf[:n])
	resp := sim.session_dispatch_json(&g_session, cmd_str, context.temp_allocator)

	clear(&g_out_buf)
	append(&g_out_buf, ..transmute([]byte)resp)
	return i32(len(g_out_buf))
}

// Evaluates all 19 Solar System bodies, all simulated objects, and (optionally) all
// Real-World Sky ephemerides into contiguous `f64` arrays in a single zero-GC call!
@(export)
wasm_compute_frame :: proc "c" (sim_now_f64: f64, utc_now_f64: f64, include_realsky: i32) {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	ensure_init()

	sim_t := i64(math.round(sim_now_f64))
	utc_t := i64(math.round(utc_now_f64))

	// 1. Solar System hierarchy (19 bodies: Sun -> planets -> natural moons)
	body_cache: [sim.Body_ID]sim.Vec3
	body_cache[.Sun] = {0, 0, 0}
	for id in sim.Body_ID {
		sb := sim.SOLAR_BODIES[id]
		if id == .Sun || sb.parent != .Sun { continue }
		p, _ := sim.kepler_to_state(sb.orbit, sim_t)
		body_cache[id] = p
	}
	for id in sim.Body_ID {
		sb := sim.SOLAR_BODIES[id]
		if id == .Sun || sb.parent == .Sun { continue }
		p_rel, _ := sim.kepler_to_state(sb.orbit, sim_t)
		body_cache[id] = sim.v3_add(body_cache[sb.parent], p_rel)
	}
	for id in sim.Body_ID {
		bi := int(id) * 3
		g_body_pos[bi + 0] = body_cache[id].x
		g_body_pos[bi + 1] = body_cache[id].y
		g_body_pos[bi + 2] = body_cache[id].z
	}

	// 2. All simulated Solar System objects (1,540–1,900+ bodies)
	n_objs := clamp(len(g_session.u.objects), 0, MAX_RENDER_OBJS)
	g_obj_count = i32(n_objs)
	for i in 0 ..< n_objs {
		o := g_session.u.objects[i]
		oi := i * 3
		if !o.alive {
			g_obj_pos[oi + 0] = 0
			g_obj_pos[oi + 1] = 0
			g_obj_pos[oi + 2] = 0
			continue
		}
		hp: sim.Vec3
		if o.lagrange_point != .None {
			if ls, ok := sim.compute_lagrange_state(o.lagrange_primary, o.lagrange_secondary, o.lagrange_point, sim_t); ok {
				hp = ls.pos_helio_km
			} else {
				hp, _ = sim.resolve_object_heliocentric_pos(o, sim_t)
			}
		} else {
			rel, _ := sim.kepler_to_state(o.orbit, sim_t)
			hp = sim.v3_add(body_cache[o.orbit.parent], rel)
		}
		g_obj_pos[oi + 0] = hp.x
		g_obj_pos[oi + 1] = hp.y
		g_obj_pos[oi + 2] = hp.z
	}

	// 3. Real-World Sky ephemerides (CelesTrak GP J2 + JWST SE-L2 + NASA/JPL NEOs)
	if include_realsky != 0 {
		n_real := clamp(len(g_session.realsky.objects), 0, MAX_REAL_OBJS)
		g_real_count = i32(n_real)
		for i in 0 ..< n_real {
			ro := g_session.realsky.objects[i]
			hp, rp, _ := sim.realsky_propagate_state(ro, utc_t)
			// Anchor Earth-orbiting Real Sky objects onto the rendered Earth position so Earth & ISS never drift apart in overlay mode
			if ro.parent == .Earth {
				hp = sim.v3_add(body_cache[.Earth], rp)
			} else if ro.lagrange == "SE-L2" {
				hp, _, _ = sim.realsky_propagate_state(ro, sim_t)
				rp = sim.v3_sub(hp, body_cache[.Earth])
			}
			ri := i * 6
			g_real_pos[ri + 0] = hp.x
			g_real_pos[ri + 1] = hp.y
			g_real_pos[ri + 2] = hp.z
			g_real_pos[ri + 3] = rp.x
			g_real_pos[ri + 4] = rp.y
			g_real_pos[ri + 5] = rp.z
		}
	} else {
		g_real_count = 0
	}
}

// Samples a 3D orbital path (elliptical or hyperbolic) into g_curve_pos for clean viewport rendering.
@(export)
wasm_sample_object_orbit :: proc "c" (obj_idx: i32, now_f64: f64, samples: i32) -> i32 {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	ensure_init()

	idx := int(obj_idx)
	if idx < 0 || idx >= len(g_session.u.objects) { return 0 }
	o := g_session.u.objects[idx]
	if !o.alive { return 0 }

	cnt := clamp(int(samples), 8, MAX_CURVE_PTS)
	t0 := i64(math.round(now_f64))
	par_p, _ := sim.body_heliocentric_state(o.orbit.parent, t0)

	per := sim.kepler_period_s(o.orbit)
	if per > 0.0 {
		for k in 0 ..< cnt {
			dt := (f64(k) / f64(cnt - 1)) * per
			rel, _ := sim.kepler_to_state(o.orbit, t0 + i64(math.round(dt)))
			hp := sim.v3_add(par_p, rel)
			g_curve_pos[k * 3 + 0] = hp.x
			g_curve_pos[k * 3 + 1] = hp.y
			g_curve_pos[k * 3 + 2] = hp.z
		}
	} else {
		span := 120.0 * sim.DAY_S
		for k in 0 ..< cnt {
			frac := (f64(k) / f64(cnt - 1)) - 0.5
			rel, _ := sim.kepler_to_state(o.orbit, t0 + i64(math.round(frac * span)))
			hp := sim.v3_add(par_p, rel)
			g_curve_pos[k * 3 + 0] = hp.x
			g_curve_pos[k * 3 + 1] = hp.y
			g_curve_pos[k * 3 + 2] = hp.z
		}
	}
	return i32(cnt)
}

@(export)
wasm_sample_realsky_orbit :: proc "c" (real_idx: i32, sim_now_f64: f64, utc_now_f64: f64, samples: i32) -> i32 {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	ensure_init()

	idx := int(real_idx)
	if idx < 0 || idx >= len(g_session.realsky.objects) { return 0 }
	ro := g_session.realsky.objects[idx]
	cnt := clamp(int(samples), 8, MAX_CURVE_PTS)
	sim_t := i64(math.round(sim_now_f64))
	utc_t := i64(math.round(utc_now_f64))
	earth_sim, _ := sim.body_heliocentric_state(.Earth, sim_t)

	per := ro.lagrange == "SE-L2" ? 180.0 * sim.DAY_S : sim.kepler_period_s(ro.orbit)
	if per <= 0.0 { per = 365.0 * sim.DAY_S }

	for k in 0 ..< cnt {
		dt := i64(math.round((f64(k) / f64(cnt - 1)) * per))
		hp: sim.Vec3
		if ro.parent == .Earth {
			_, rp, _ := sim.realsky_propagate_state(ro, utc_t + dt)
			hp = sim.v3_add(earth_sim, rp)
		} else if ro.lagrange == "SE-L2" {
			hp, _, _ = sim.realsky_propagate_state(ro, sim_t + dt)
		} else {
			hp, _, _ = sim.realsky_propagate_state(ro, utc_t + dt)
		}
		g_curve_pos[k * 3 + 0] = hp.x
		g_curve_pos[k * 3 + 1] = hp.y
		g_curve_pos[k * 3 + 2] = hp.z
	}
	return i32(cnt)
}

@(export)
wasm_sample_search_arc :: proc "c" (obj_idx: i32, now_f64: f64) -> i32 {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	ensure_init()

	idx := int(obj_idx)
	if idx < 0 || idx >= len(g_session.u.objects) { return 0 }
	o := g_session.u.objects[idx]
	know := sim.universe_get_knowledge(&g_session.u, g_session.ag.id, o.id)
	arc := sim.compute_search_arc(o, know, i64(math.round(now_f64)))
	cnt := min(arc.point_count, MAX_CURVE_PTS)
	for k in 0 ..< cnt {
		g_curve_pos[k * 3 + 0] = arc.points_helio[k].x
		g_curve_pos[k * 3 + 1] = arc.points_helio[k].y
		g_curve_pos[k * 3 + 2] = arc.points_helio[k].z
	}
	return i32(cnt)
}

// Evaluates exact 3D eclipse, velocity vector, and RF telemetry link geometry for a selected/focused object.
// Writes into g_aux_f64:
//   [0..2]  obj_helio_km
//   [3..5]  link_target_helio_km (Earth or Relay)
//   [6..8]  rel_pos_km
//   [9..11] rel_vel_kms
//   [12]    in_eclipse (0/1)
//   [13]    link_ok (0/1)
//   [14]    via_relay (0/1)
//   [15]    light_time_s
@(export)
wasm_eval_object_optics :: proc "c" (obj_idx: i32, now_f64: f64) -> i32 {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	ensure_init()

	idx := int(obj_idx)
	if idx < 0 || idx >= len(g_session.u.objects) { return 0 }
	o := g_session.u.objects[idx]
	t := i64(math.round(now_f64))

	hp, _ := sim.resolve_object_heliocentric_pos(o, t)
	rp, rv := sim.kepler_to_state(o.orbit, t)
	pt := sim.evaluate_power_thermal(o, t)
	route := sim.find_best_comm_route(&g_session.u, &g_session.ag, hp, o.orbit.parent, t, g_session.es.weather.rf_attenuation_db)

	link_tgt, _ := sim.body_heliocentric_state(.Earth, t)
	if route.via_relay && route.relay_id > 0 {
		if r_obj, ok_r := sim.session_find_object(&g_session, route.relay_id); ok_r && r_obj.alive {
			link_tgt, _ = sim.resolve_object_heliocentric_pos(r_obj^, t)
		}
	}

	g_aux_f64[0] = hp.x;       g_aux_f64[1] = hp.y;       g_aux_f64[2] = hp.z
	g_aux_f64[3] = link_tgt.x; g_aux_f64[4] = link_tgt.y; g_aux_f64[5] = link_tgt.z
	g_aux_f64[6] = rp.x;       g_aux_f64[7] = rp.y;       g_aux_f64[8] = rp.z
	g_aux_f64[9] = rv.x;       g_aux_f64[10] = rv.y;      g_aux_f64[11] = rv.z
	g_aux_f64[12] = pt.in_eclipse ? 1.0 : 0.0
	g_aux_f64[13] = route.connected ? 1.0 : 0.0
	g_aux_f64[14] = route.via_relay ? 1.0 : 0.0
	g_aux_f64[15] = route.total_light_time_s
	return 1
}

@(export) wasm_body_pos_ptr  :: proc "c" () -> rawptr { return &g_body_pos[0] }
@(export) wasm_obj_pos_ptr   :: proc "c" () -> rawptr { return &g_obj_pos[0] }
@(export) wasm_real_pos_ptr  :: proc "c" () -> rawptr { return &g_real_pos[0] }
@(export) wasm_curve_pos_ptr :: proc "c" () -> rawptr { return &g_curve_pos[0] }
@(export) wasm_aux_f64_ptr   :: proc "c" () -> rawptr { return &g_aux_f64[0] }
@(export) wasm_obj_count     :: proc "c" () -> i32    { return g_obj_count }
@(export) wasm_real_count    :: proc "c" () -> i32    { return g_real_count }

main :: proc() {}
