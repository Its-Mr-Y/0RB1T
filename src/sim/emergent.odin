package sim

import "core:fmt"
import "core:math"
import "core:strings"

Autonomy_Rule :: enum {
    Auto_Capture_Burn,
    Auto_Survey_On_Arrival,
    Auto_Mine_And_Flag_Platinum,
    Auto_Evade_Conjunction,
    Auto_Low_Power_Safe_Mode,
}

Autonomy_Rules :: bit_set[Autonomy_Rule]

Active_Transfer :: struct {
    id:             u64,
    probe_id:       u64,
    agency_id:      string,
    origin_body:    Body_ID,
    dest_body:      Body_ID,
    dest_object_id: u64,
    depart_s:       i64,
    arrive_s:       i64,
    dv_depart_ms:   f64,
    dv_capture_ms:  f64,
    rules:          Autonomy_Rules,
    completed:      bool,
}

Conjunction_Warning :: struct {
    obj_a:      u64,
    obj_b:      u64,
    tca_s:      i64,
    miss_km:    f64,
    rel_v_kms:  f64,
}

Emergent_Sim_State :: struct {
    next_transfer_id:     u64,
    transfers:            [dynamic]Active_Transfer,
    warnings:             [dynamic]Conjunction_Warning,
    perturbed_pairs:      map[u64]i64, // object_id -> last perturbation epoch (avoid double-counting same SOI pass)
    collisions_triggered: int,
    fragments_spawned:    int,
    perturbations_logged: int,
    arrivals_logged:      int,
}

emergent_init :: proc() -> Emergent_Sim_State {
    return Emergent_Sim_State{
        next_transfer_id = 1,
        transfers        = make([dynamic]Active_Transfer),
        warnings         = make([dynamic]Conjunction_Warning),
        perturbed_pairs  = make(map[u64]i64),
    }
}

emergent_destroy :: proc(es: ^Emergent_Sim_State) {
    for tr in es.transfers {
        delete(tr.agency_id)
    }
    delete(es.transfers)
    delete(es.warnings)
    delete(es.perturbed_pairs)
}

// Schedules a real-time interplanetary or orbital transfer for a probe.
// Flight continues deterministically while offline and triggers arrival + autonomy rules on completion!
schedule_probe_transfer :: proc(
    u: ^Universe,
    es: ^Emergent_Sim_State,
    agency_id: string,
    probe_id: u64,
    dest_body: Body_ID,
    dest_object_id: u64,
    now_s: i64,
    flight_duration_s: i64,
    dv_depart_ms: f64,
    dv_capture_ms: f64,
    rules: Autonomy_Rules = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Evade_Conjunction},
) -> (tr_id: u64, ok: bool, msg: string) {
    if math.is_nan(dv_depart_ms) || math.is_inf(dv_depart_ms, 0) || dv_depart_ms < 0.0 ||
       math.is_nan(dv_capture_ms) || math.is_inf(dv_capture_ms, 0) || dv_capture_ms < 0.0 {
        return 0, false, "Transfer delta-v must be finite and nonnegative."
    }
    probe, found := universe_find_object(u, probe_id)
    if !found || !probe.alive { return 0, false, "Probe not found." }
    for existing in es.transfers {
        if !existing.completed && existing.probe_id == probe_id {
            return 0, false, fmt.tprintf("Probe %s already has active transfer #%d.", probe.designation, existing.id)
        }
    }
    required_dv := .Auto_Capture_Burn in rules ? (dv_depart_ms + dv_capture_ms) : dv_depart_ms
    if probe.dv_budget_ms < required_dv {
        return 0, false, fmt.tprintf("Insufficient delta-v: need %.0f m/s, probe has %.0f m/s.", required_dv, probe.dv_budget_ms)
    }
    probe.dv_budget_ms -= dv_depart_ms
    tr_id = es.next_transfer_id
    es.next_transfer_id += 1
    append(&es.transfers, Active_Transfer{
        id             = tr_id,
        probe_id       = probe_id,
        agency_id      = strings.clone(agency_id),
        origin_body    = probe.orbit.parent,
        dest_body      = dest_body,
        dest_object_id = dest_object_id,
        depart_s       = now_s,
        arrive_s       = now_s + max(i64(600), flight_duration_s),
        dv_depart_ms   = dv_depart_ms,
        dv_capture_ms  = dv_capture_ms,
        rules          = rules,
    })
    return tr_id, true, fmt.tprintf("Transfer #%d scheduled for %s -> %s (ETA %.1f days).",
        tr_id, probe.designation, SOLAR_BODIES[dest_body].name, f64(flight_duration_s) / DAY_S)
}

// Triggers a Kessler-style fragmentation: destroys both colliding bodies and spawns `frag_count`
// distinct debris objects with physically derived Keplerian orbits from isotropic ejecta delta-v.
spawn_collision_debris :: proc(
    u: ^Universe,
    es: ^Emergent_Sim_State,
    idx_a, idx_b: int,
    impact_s: i64,
    frag_count := 340,
    agency_notify := "AGENCY-01",
) -> int {
    obj_a := &u.objects[idx_a]
    obj_b := &u.objects[idx_b]
    parent := obj_a.orbit.parent
    pos_a, vel_a := kepler_to_state(obj_a.orbit, impact_s)
    _, vel_b     := kepler_to_state(obj_b.orbit, impact_s)
    cm_vel := v3_scale(v3_add(vel_a, vel_b), 0.5)
    rel_v := v3_len(v3_sub(vel_a, vel_b))

    name_a := strings.clone(obj_a.designation, context.temp_allocator)
    name_b := strings.clone(obj_b.designation, context.temp_allocator)
    id_a := obj_a.id
    obj_a.alive = false
    obj_a.health_pct = 0.0
    obj_b.alive = false
    obj_b.health_pct = 0.0

    es.collisions_triggered += 1
    col_tag := es.collisions_triggered
    rng := Rng{state = u.seed ~ u64(impact_s) ~ (id_a << 16)}

    spawned := 0
    for f in 0..<frag_count {
        // Isotropic ejecta impulse (15..260 m/s) producing realistic Gabbard-diagram spread of orbits!
        theta := rng_range(&rng, 0.0, 2.0 * math.PI)
        cos_phi := rng_range(&rng, -1.0, 1.0)
        sin_phi := math.sqrt(max(0.0, 1.0 - cos_phi * cos_phi))
        ej_kms := rng_range(&rng, 0.015, 0.260)
        dv := Vec3{ej_kms * sin_phi * math.cos(theta), ej_kms * sin_phi * math.sin(theta), ej_kms * cos_phi}
        frag_vel := v3_add(cm_vel, dv)
        frag_orb := state_to_kepler(parent, pos_a, frag_vel, impact_s)
        // Skip sub-orbital immediate re-entry shards; keep persistent orbiting fragments.
        if frag_orb.e >= 0.98 || kepler_periapsis_km(frag_orb) < SOLAR_BODIES[parent].radius_km + 120.0 {
            frag_vel = v3_add(vel_a, v3_scale(dv, 0.25))
            frag_orb = state_to_kepler(parent, pos_a, frag_vel, impact_s)
        }
        fid := u.next_obj_id
        u.next_obj_id += 1
        frag := Space_Object{
            id          = fid,
            designation = fmt.aprintf("DEB-K%d-%03d", col_tag, f + 1),
            unid_code   = fmt.aprintf("UNID-%04d", fid),
            kind        = .Space_Debris,
            true_kind   = .Space_Debris,
            orbit       = frag_orb,
            mass_kg     = rng_range(&rng, 0.8, 35.0),
            radius_m    = rng_range(&rng, 0.08, 0.9),
            albedo      = 0.32,
            spectral    = .A_Artificial_Alloy,
            assay       = Material_Assay{iron_pct = 25.0, salvage_value_usd = 22_000},
            health_pct  = 5.0,
            alive       = true,
        }
        append(&u.objects, frag)
        universe_set_knowledge(u, agency_notify, Catalog_Entry{
            object_id = fid, level = .Identified, sigma_km = 2.8,
            last_observed_s = impact_s, observation_count = 1, catalogued = true,
            notes = fmt.tprintf("collision_%s_%s", name_a, name_b),
        })
        spawned += 1
    }

    es.fragments_spawned += spawned
    universe_push_event(u, impact_s, .Satellite_Collision, agency_notify, id_a,
        fmt.tprintf("Collision overnight: %s & %s created %d new debris fragments", name_a, name_b, spawned),
        fmt.tprintf("Impact relative speed %.2f km/s around %s. Radar network tracking %d fragments.", rel_v, SOLAR_BODIES[parent].name, spawned))
    return spawned
}

// Applies a physical hyperbolic flyby turn angle when a heliocentric asteroid/comet enters a planet's SOI.
apply_gravity_perturbation :: proc(
    u: ^Universe,
    es: ^Emergent_Sim_State,
    obj: ^Space_Object,
    planet: Body_ID,
    enc_s: i64,
    agency_notify := "AGENCY-01",
) -> bool {
    if last_t, ok := es.perturbed_pairs[obj.id]; ok && math.abs(f64(enc_s - last_t)) < 30.0 * DAY_S {
        return false
    }
    p_pos, p_vel := body_heliocentric_state(planet, enc_s)
    o_pos, o_vel := kepler_heliocentric_state(obj.orbit, enc_s)
    r_rel := v3_sub(o_pos, p_pos)
    dist := v3_len(r_rel)
    soi := SOLAR_BODIES[planet].soi_km
    if dist >= soi || dist < 10.0 { return false }

    v_inf := v3_sub(o_vel, p_vel)
    v_inf_mag := v3_len(v_inf)
    if v_inf_mag < 0.05 { return false }

    // Hyperbolic deflection angle delta = 2 * atan(mu / (b * v_inf^2)), clamped to realistic encounter bend.
    mu_p := body_mu(planet)
    b := max(SOLAR_BODIES[planet].radius_km * 2.5, dist)
    delta := 2.0 * math.atan(mu_p / (b * v_inf_mag * v_inf_mag))
    delta = clamp(delta, 0.03, 0.65)

    // Rotate v_inf in the encounter plane toward the planet.
    n_hat := v3_norm(v3_cross(r_rel, v_inf))
    perp_hat := v3_norm(v3_cross(n_hat, v_inf))
    v_inf_out := v3_add(v3_scale(v_inf, math.cos(delta)), v3_scale(perp_hat, v_inf_mag * math.sin(delta)))
    new_vel := v3_add(p_vel, v_inf_out)

    old_a_au := obj.orbit.a_km / AU_KM
    old_e := obj.orbit.e
    obj.orbit = state_to_kepler(.Sun, o_pos, new_vel, enc_s)
    es.perturbed_pairs[obj.id] = enc_s
    es.perturbations_logged += 1

    universe_push_event(u, enc_s, .Gravity_Perturbation, agency_notify, obj.id,
        fmt.tprintf("Gravitational encounter altered %s trajectory near %s", obj.designation, SOLAR_BODIES[planet].name),
        fmt.tprintf("Flyby at %.0f km deflected orbit: a %.3f->%.3f AU, e %.3f->%.3f (turn %.1f deg).",
            dist, old_a_au, obj.orbit.a_km / AU_KM, old_e, obj.orbit.e, delta * RAD2DEG))
    return true
}

// Advances the entire Solar System across [u.now_s .. target_s] (minutes, overnight, or months offline!)
// evaluating unscripted collisions, planetary gravity perturbations, deep-space arrivals, and autonomy rules.
universe_advance :: proc(u: ^Universe, es: ^Emergent_Sim_State, target_s: i64, agency_notify := "AGENCY-01") {
    if target_s <= u.now_s { return }
    start_s := u.now_s
    span := target_s - start_s

    // 1. Conjunction & orbital collision scan in congested Earth LEO shells.
    // Precompute satellite positions per timestamp in O(N*T) instead of O(N^2*T) Kepler solves (~8x faster!).
    clear(&es.warnings)
    sat_indices := make([dynamic]int, context.temp_allocator)
    for obj, idx in u.objects {
        if obj.alive && obj.kind == .Artificial_Satellite && obj.orbit.parent == .Earth && obj.orbit.a_km < 9_000.0 {
            append(&sat_indices, idx)
        }
    }

    nsat := len(sat_indices)
    if nsat >= 2 {
        // Pre-filter co-altitude candidate pairs once (O(N^2) cheap float compares, zero Kepler calls)
        Sat_Pair :: struct { a, b: int }
        pairs := make([dynamic]Sat_Pair, context.temp_allocator)
        ra_min := make([]f64, nsat, context.temp_allocator)
        ra_max := make([]f64, nsat, context.temp_allocator)
        for i in 0..<nsat {
            ob := u.objects[sat_indices[i]].orbit
            ra_min[i] = kepler_periapsis_km(ob)
            ra_max[i] = kepler_apoapsis_km(ob)
        }
        for i := 0; i < nsat; i += 1 {
            oa_a := u.objects[sat_indices[i]].orbit.a_km
            for j := i + 1; j < nsat; j += 1 {
                if math.abs(oa_a - u.objects[sat_indices[j]].orbit.a_km) > 45.0 { continue }
                if ra_max[j] < ra_min[i] - 30.0 || ra_min[j] > ra_max[i] + 30.0 { continue }
                append(&pairs, Sat_Pair{i, j})
            }
        }

        if len(pairs) > 0 {
            sat_pos := make([]Vec3, nsat, context.temp_allocator)
            sat_vel := make([]Vec3, nsat, context.temp_allocator)
            collision_sample_end := min(target_s, start_s + i64(6_000))
            for ts := start_s; ts <= collision_sample_end; ts += 60 {
                for i in 0..<nsat {
                    idx := sat_indices[i]
                    if !u.objects[idx].alive { continue }
                    sat_pos[i], sat_vel[i] = kepler_to_state(u.objects[idx].orbit, ts)
                }
                for pr in pairs {
                    ia := sat_indices[pr.a]
                    ib := sat_indices[pr.b]
                    if !u.objects[ia].alive || !u.objects[ib].alive { continue }
                    d := v3_dist(sat_pos[pr.a], sat_pos[pr.b])
                    if d > 450.0 { continue }
                    hit_ts := ts
                    va := sat_vel[pr.a]
                    vb := sat_vel[pr.b]
                    if d > 1.5 {
                        oa := u.objects[ia].orbit
                        ob := u.objects[ib].orbit
                        for tf := max(start_s, ts - 59); tf <= min(collision_sample_end, ts + 59); tf += 1 {
                            pfa, vfa := kepler_to_state(oa, tf)
                            pfb, vfb := kepler_to_state(ob, tf)
                            df := v3_dist(pfa, pfb)
                            if df < d { d = df; va = vfa; vb = vfb; hit_ts = tf }
                            if d <= 1.5 { break }
                        }
                    }
                    if d <= 1.5 {
                        _ = spawn_collision_debris(u, es, ia, ib, hit_ts, 340, agency_notify)
                    } else if d <= 30.0 {
                        append(&es.warnings, Conjunction_Warning{
                            obj_a = u.objects[ia].id, obj_b = u.objects[ib].id,
                            tca_s = hit_ts, miss_km = d, rel_v_kms = v3_len(v3_sub(va, vb)),
                        })
                    }
                }
            }
        }
    }

    // 2. Planetary gravitational encounter scan for heliocentric NEAs & Comets.
    // Precompute planet ephemerides ONCE per timestamp across all 695+ small bodies (~100x fewer planet solves!).
    grav_planets := [3]Body_ID{.Earth, .Mars, .Jupiter}
    step_grav := max(i64(3600), span / 24)
    if step_grav > i64(6 * 3600) { step_grav = i64(6 * 3600) }
    grav_times := make([dynamic]i64, context.temp_allocator)
    for ts := start_s + step_grav; ts <= target_s; ts += step_grav {
        append(&grav_times, ts)
    }
    nt := len(grav_times)
    if nt > 0 {
        pl_pos := make([][3]Vec3, nt, context.temp_allocator)
        pl_rp, pl_ra, pl_soi: [3]f64
        for pi in 0..<3 {
            pb := SOLAR_BODIES[grav_planets[pi]]
            pl_rp[pi] = kepler_periapsis_km(pb.orbit)
            pl_ra[pi] = kepler_apoapsis_km(pb.orbit)
            pl_soi[pi] = pb.soi_km
        }
        for ti in 0..<nt {
            for pi in 0..<3 {
                pl_pos[ti][pi], _ = body_heliocentric_state(grav_planets[pi], grav_times[ti])
            }
        }

        for &obj in u.objects {
            if !obj.alive || obj.orbit.parent != .Sun { continue }
            if obj.kind != .Asteroid && obj.kind != .Comet { continue }
            rp := kepler_periapsis_km(obj.orbit)
            ra := kepler_apoapsis_km(obj.orbit)
            for pi in 0..<3 {
                if ra < pl_rp[pi] - pl_soi[pi] || rp > pl_ra[pi] + pl_soi[pi] { continue }
                for ti in 0..<nt {
                    o_pos, _ := kepler_to_state(obj.orbit, grav_times[ti])
                    if v3_dist(pl_pos[ti][pi], o_pos) < pl_soi[pi] {
                        if apply_gravity_perturbation(u, es, &obj, grav_planets[pi], grav_times[ti], agency_notify) {
                            break
                        }
                    }
                }
            }
        }
    }

    // 2b. Long-horizon living Solar System maintenance (multi-day/month play):
    // - Subtle realistic wear on commercial satellites (~0.04%/day) so servicing work never dries up
    // - Natural atmospheric drag re-entry for very low LEO collision debris after 45+ days
    // - Periodic new incoming deep-space UNID tracks when active UNID count dips below 25
    days_span := f64(span) / DAY_S
    if days_span > 0.0 {
        unid_alive := 0
        for &obj in u.objects {
            if !obj.alive { continue }
            if obj.kind == .Unidentified_Object {
                unid_alive += 1
            } else if obj.kind == .Artificial_Satellite && len(obj.owner_agency) > 0 && obj.owner_agency != agency_notify {
                wear := days_span * 0.04
                obj.health_pct = max(35.0, obj.health_pct - wear)
            } else if obj.kind == .Space_Debris && obj.orbit.parent == .Earth && obj.orbit.epoch_s > u.epoch_s {
                // Collision debris dipping below 320 km altitude naturally re-enters after ~45 days
                if kepler_periapsis_km(obj.orbit) < SOLAR_BODIES[.Earth].radius_km + 320.0 && (target_s - obj.orbit.epoch_s) > 45 * 86400 {
                    obj.alive = false
                    obj.health_pct = 0.0
                }
            }
        }
        // Seed a fresh deep-space UNID track if surveillance catalog gets depleted over months of play
        if unid_alive < 25 && (target_s / (14 * 86400)) > (start_s / (14 * 86400)) {
            rng := Rng{state = u.seed ~ u64(target_s) ~ 0x9E3779B9}
            nid := u.next_obj_id
            u.next_obj_id += 1
            tk := nid % 2 == 0 ? Object_Kind.Asteroid : Object_Kind.Derelict_Spacecraft
            par := tk == .Asteroid ? Body_ID.Sun : Body_ID.Earth
            a_km := par == .Sun ? rng_range(&rng, 0.95, 3.6) * AU_KM : rng_range(&rng, 7_800.0, 44_000.0)
            append(&u.objects, Space_Object{
                id          = nid,
                designation = fmt.aprintf("OBJ-%04d", nid),
                unid_code   = fmt.aprintf("UNID-%04d", nid),
                kind        = .Unidentified_Object,
                true_kind   = tk,
                orbit       = Kepler_Elements{par, a_km, rng_range(&rng, 0.04, 0.36), rng_range(&rng, 4.0, 42.0) * DEG2RAD, rng_range(&rng, 0, 2*math.PI), rng_range(&rng, 0, 2*math.PI), rng_range(&rng, 0, 2*math.PI), target_s},
                mass_kg     = rng_range(&rng, 900.0, 5e6),
                radius_m    = rng_range(&rng, 6.0, 320.0),
                albedo      = 0.38,
                spectral    = .X_Anomalous,
                assay       = Material_Assay{platinum_ppm = rng_range(&rng, 30.0, 160.0), iron_pct = 32.0, water_ice_pct = 6.0, rare_earth_ppm = 110.0, salvage_value_usd = 480_000},
                health_pct  = 100.0,
                alive       = true,
            })
        }
    }

    // 3. Complete overdue interplanetary transfers & execute autonomous flight rules!
    for &tr in es.transfers {
        if tr.completed || target_s < tr.arrive_s { continue }
        tr.completed = true
        probe, found := universe_find_object(u, tr.probe_id)
        if !found || !probe.alive { continue }

        // Autonomous capture burn at destination body!
        if .Auto_Capture_Burn in tr.rules && probe.dv_budget_ms >= tr.dv_capture_ms {
            probe.dv_budget_ms -= tr.dv_capture_ms
        }
        dest_r := SOLAR_BODIES[tr.dest_body].radius_km * 3.2
        if tr.dest_object_id != 0 {
            if tgt, ok_t := universe_find_object(u, tr.dest_object_id); ok_t && tgt.alive {
                probe.orbit = tgt.orbit
                probe.orbit.m0_rad = wrap_two_pi(tgt.orbit.m0_rad + 0.0005)
                probe.orbit.epoch_s = tr.arrive_s
            }
        } else {
            probe.orbit = Kepler_Elements{tr.dest_body, dest_r, 0.04, 8.0 * DEG2RAD, 0.2, 0.0, 0.0, tr.arrive_s}
        }

        es.arrivals_logged += 1
        days := f64(tr.arrive_s - tr.depart_s) / DAY_S
        universe_push_event(u, tr.arrive_s, .Deep_Space_Arrival, tr.agency_id, probe.id,
            fmt.tprintf("%s reached %s after %.0f days in transit", probe.designation, SOLAR_BODIES[tr.dest_body].name, days),
            fmt.tprintf("Autonomous capture burn completed (remaining dv %.0f m/s).", probe.dv_budget_ms))

        // Autonomous survey / mining rule on arrival!
        if tr.dest_object_id != 0 && (.Auto_Survey_On_Arrival in tr.rules || .Auto_Mine_And_Flag_Platinum in tr.rules) {
            if tgt, ok_t := universe_find_object(u, tr.dest_object_id); ok_t && tgt.alive && tgt.kind == .Asteroid {
                _ = act_survey_asteroid(u, tr.agency_id, tgt.id, tr.arrive_s)
                if .Auto_Mine_And_Flag_Platinum in tr.rules {
                    _ = act_mine_asteroid(u, tr.agency_id, tgt.id, 24.0, tr.arrive_s)
                }
            }
        }
    }

    u.now_s = target_s
}
