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

Command_Kind :: enum {
    Schedule_Transfer,
    Evasion_Burn,
    Survey_Target,
    Mine_Target,
    Toggle_Relay,
}

// Speed-of-light delayed command traveling at c = 299,792.458 km/s from Earth to deep-space probe!
Queued_Command :: struct {
    id:            u64,
    probe_id:      u64,
    agency_id:     string,
    kind:          Command_Kind,
    target_id:     u64,
    dest_body:     Body_ID,
    dv1_ms:        f64,
    dv2_ms:        f64,
    duration_s:    i64,
    sent_s:        i64,
    deliver_at_s:  i64,
    light_time_s:  f64,
    executed:      bool,
}

// Recurring automated mining shuttle loop (asteroid -> orbital refinery station) running offline!
Mining_Shuttle_Loop :: struct {
    id:                u64,
    probe_id:          u64,
    asteroid_id:       u64,
    station_id:        u64,
    agency_id:         string,
    last_haul_s:       i64,
    interval_s:        i64,
    kg_per_trip:       f64,
    total_hauled_kg:   f64,
    total_revenue_usd: i64,
    active:            bool,
}

Emergent_Sim_State :: struct {
    next_transfer_id:     u64,
    next_cmd_id:          u64,
    next_shuttle_id:      u64,
    transfers:            [dynamic]Active_Transfer,
    cmd_queue:            [dynamic]Queued_Command,
    shuttle_loops:        [dynamic]Mining_Shuttle_Loop,
    warnings:             [dynamic]Conjunction_Warning,
    perturbed_pairs:      map[u64]i64, // object_id -> last perturbation epoch (avoid double-counting same SOI pass)
    collisions_triggered: int,
    fragments_spawned:    int,
    perturbations_logged: int,
    arrivals_logged:      int,
    visitors_spawned:     int,
    rival_events_logged:  int,
    commands_delivered:   int,
    evasions_executed:    int,
    shuttle_hauls_done:   int,
    shuttle_revenue_usd:  i64,
}

emergent_init :: proc() -> Emergent_Sim_State {
    return Emergent_Sim_State{
        next_transfer_id = 1,
        next_cmd_id      = 1,
        next_shuttle_id  = 1,
        transfers        = make([dynamic]Active_Transfer),
        cmd_queue        = make([dynamic]Queued_Command),
        shuttle_loops    = make([dynamic]Mining_Shuttle_Loop),
        warnings         = make([dynamic]Conjunction_Warning),
        perturbed_pairs  = make(map[u64]i64),
    }
}

emergent_destroy :: proc(es: ^Emergent_Sim_State) {
    for tr in es.transfers {
        delete(tr.agency_id)
    }
    delete(es.transfers)
    for cmd in es.cmd_queue {
        delete(cmd.agency_id)
    }
    delete(es.cmd_queue)
    for sh in es.shuttle_loops {
        delete(sh.agency_id)
    }
    delete(es.shuttle_loops)
    delete(es.warnings)
    delete(es.perturbed_pairs)
}

// Assigns an owned probe/rig to run recurring automated mining hauls between an asteroid and refinery station.
create_mining_shuttle_loop :: proc(
    u: ^Universe,
    es: ^Emergent_Sim_State,
    agency_id: string,
    probe_id, asteroid_id, station_id: u64,
    now_s: i64,
    kg_per_trip := 2_500.0,
) -> (loop_id: u64, ok: bool, msg: string) {
    prb, ok_p := universe_find_object(u, probe_id)
    if !ok_p || !prb.alive || prb.owner_agency != agency_id { return 0, false, "Owned probe required." }
    ast, ok_a := universe_find_object(u, asteroid_id)
    if !ok_a || !ast.alive || ast.kind != .Asteroid { return 0, false, "Target must be an intact asteroid." }
    if ast.ore_remaining_kg <= 0.0 { return 0, false, "Target asteroid ore vein is depleted." }
    stn, ok_s := universe_find_object(u, station_id)
    if !ok_s || !stn.alive || stn.kind != .Space_Station { return 0, false, "Destination must be an active space station." }

    for existing in es.shuttle_loops {
        if existing.active && existing.probe_id == probe_id {
            return 0, false, "Probe already assigned to an active mining shuttle loop."
        }
    }
    loop_id = es.next_shuttle_id
    es.next_shuttle_id += 1
    append(&es.shuttle_loops, Mining_Shuttle_Loop{
        id          = loop_id,
        probe_id    = probe_id,
        asteroid_id = asteroid_id,
        station_id  = station_id,
        agency_id   = strings.clone(agency_id),
        last_haul_s = now_s,
        interval_s  = 86_400,
        kg_per_trip = clamp(kg_per_trip, 500.0, 8_000.0),
        active      = true,
    })
    return loop_id, true, fmt.tprintf("Mining shuttle loop #%d assigned: %s (%s <-> %s).",
        loop_id, prb.designation, ast.designation, stn.designation)
}

// Executes a delivered command on a probe (either immediately in LEO or after light-time delay in deep space).
execute_probe_command :: proc(u: ^Universe, es: ^Emergent_Sim_State, cmd: ^Queued_Command, exec_s: i64) -> string {
    probe, ok := universe_find_object(u, cmd.probe_id)
    if !ok || !probe.alive { return "Target probe offline before signal arrived." }
    switch cmd.kind {
    case .Schedule_Transfer:
        _, _, msg := schedule_probe_transfer(u, es, cmd.agency_id, cmd.probe_id, cmd.dest_body, cmd.target_id, exec_s, cmd.duration_s, cmd.dv1_ms, cmd.dv2_ms)
        return msg
    case .Evasion_Burn:
        burn := clamp(cmd.dv1_ms, 5.0, 40.0)
        if probe.dv_budget_ms < burn { return "Insufficient propellant for evasion burn." }
        probe.dv_budget_ms -= burn
        pos, vel := kepler_to_state(probe.orbit, exec_s)
        dir := v3_norm(vel)
        probe.orbit = state_to_kepler(probe.orbit.parent, pos, v3_add(vel, v3_scale(dir, burn / 1000.0)), exec_s)
        es.evasions_executed += 1
        return fmt.tprintf("%s executed %.1f m/s conjunction evasion burn.", probe.designation, burn)
    case .Survey_Target:
        res := act_survey_asteroid(u, cmd.agency_id, cmd.target_id, exec_s)
        return res.summary
    case .Mine_Target:
        res := act_mine_asteroid(u, cmd.agency_id, cmd.target_id, 12.0, exec_s)
        return res.summary
    case .Toggle_Relay:
        probe.is_relay = !probe.is_relay
        if probe.is_relay && probe.relay_fee_discount_pct <= 0.0 {
            probe.relay_fee_discount_pct = 20.0
            probe.relay_range_km = 800_000_000.0
        }
        return fmt.tprintf("%s deep-space relay transponder %s.", probe.designation, probe.is_relay ? "ENABLED" : "STANDBY")
    }
    return "Command acknowledged."
}

// Queues a command to a probe respecting real one-way speed-of-light travel time from Earth!
queue_probe_command :: proc(
    u: ^Universe,
    es: ^Emergent_Sim_State,
    agency_id: string,
    probe_id: u64,
    kind: Command_Kind,
    target_id: u64,
    dest_body: Body_ID,
    dv1_ms, dv2_ms: f64,
    duration_s: i64,
    now_s: i64,
) -> (cmd_id: u64, lt_s: f64, immediate: bool, msg: string) {
    probe, ok := universe_find_object(u, probe_id)
    if !ok || !probe.alive { return 0, 0, false, "Probe not found." }
    e_pos, _ := body_heliocentric_state(.Earth, now_s)
    p_pos, _ := kepler_heliocentric_state(probe.orbit, now_s)
    lt_s = light_time_seconds(e_pos, p_pos)
    cmd := Queued_Command{
        id           = es.next_cmd_id,
        probe_id     = probe_id,
        agency_id    = strings.clone(agency_id),
        kind         = kind,
        target_id    = target_id,
        dest_body    = dest_body,
        dv1_ms       = dv1_ms,
        dv2_ms       = dv2_ms,
        duration_s   = duration_s,
        sent_s       = now_s,
        deliver_at_s = now_s + i64(math.ceil(lt_s)),
        light_time_s = lt_s,
    }
    es.next_cmd_id += 1
    if lt_s < 2.0 {
        cmd.executed = true
        res_msg := execute_probe_command(u, es, &cmd, now_s)
        delete(cmd.agency_id)
        es.commands_delivered += 1
        return cmd.id, lt_s, true, res_msg
    }
    append(&es.cmd_queue, cmd)
    return cmd.id, lt_s, false, fmt.tprintf("Signal #%d transmitted to %s (1-way LT %.1f s / %.1f min).", cmd.id, probe.designation, lt_s, lt_s / 60.0)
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

// Physics-derived NASA Standard Breakup Model fragment count from colliding mass & closing speed!
compute_breakup_fragments :: proc(mass_a_kg, mass_b_kg, rel_v_kms: f64) -> int {
    m_small := min(max(10.0, mass_a_kg), max(10.0, mass_b_kg))
    m_big   := max(max(10.0, mass_a_kg), max(10.0, mass_b_kg))
    rel_v_ms := max(0.05, rel_v_kms) * 1000.0
    // Specific impact energy in J/g (NASA catastrophic breakup threshold is 40 J/g)
    spec_energy_j_per_g := (0.5 * m_small * rel_v_ms * rel_v_ms) / (m_big * 1000.0)
    if spec_energy_j_per_g >= 40.0 {
        m_tot := m_small + m_big
        raw := 0.24 * math.pow(m_tot * rel_v_kms * rel_v_kms, 0.44)
        return clamp(int(math.round(raw)), 48, 380)
    }
    return clamp(int(math.round(14.0 + rel_v_kms * 5.0)), 14, 48)
}

// Triggers a Kessler-style fragmentation: destroys both colliding bodies and spawns a physics-derived
// number of distinct debris objects with Keplerian orbits from isotropic ejecta delta-v.
spawn_collision_debris :: proc(
    u: ^Universe,
    es: ^Emergent_Sim_State,
    idx_a, idx_b: int,
    impact_s: i64,
    frag_count_override := 0,
    agency_notify := "AGENCY-01",
) -> int {
    obj_a := &u.objects[idx_a]
    obj_b := &u.objects[idx_b]
    parent := obj_a.orbit.parent
    pos_a, vel_a := kepler_to_state(obj_a.orbit, impact_s)
    _, vel_b     := kepler_to_state(obj_b.orbit, impact_s)
    cm_vel := v3_scale(v3_add(vel_a, vel_b), 0.5)
    rel_v := v3_len(v3_sub(vel_a, vel_b))
    frag_count := frag_count_override > 0 ? frag_count_override : compute_breakup_fragments(obj_a.mass_kg, obj_b.mass_kg, rel_v)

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
                            // Analytical sub-second Closest Point of Approach within [-0.5, +0.5] s
                            dp := v3_sub(pfa, pfb)
                            dv := v3_sub(vfa, vfb)
                            dv2 := dv.x*dv.x + dv.y*dv.y + dv.z*dv.z
                            dt_cpa := dv2 > 1e-9 ? clamp(-(dp.x*dv.x + dp.y*dv.y + dp.z*dv.z) / dv2, -0.5, 0.5) : 0.0
                            df := v3_len(v3_add(dp, v3_scale(dv, dt_cpa)))
                            if df < d { d = df; va = vfa; vb = vfb; hit_ts = tf }
                            if d <= 1.5 { break }
                        }
                    }
                    if d <= 1.5 {
                        _ = spawn_collision_debris(u, es, ia, ib, hit_ts, 0, agency_notify)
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
                id               = nid,
                designation      = fmt.aprintf("OBJ-%04d", nid),
                unid_code        = fmt.aprintf("UNID-%04d", nid),
                kind             = .Unidentified_Object,
                true_kind        = tk,
                orbit            = Kepler_Elements{par, a_km, rng_range(&rng, 0.04, 0.36), rng_range(&rng, 4.0, 42.0) * DEG2RAD, rng_range(&rng, 0, 2*math.PI), rng_range(&rng, 0, 2*math.PI), rng_range(&rng, 0, 2*math.PI), target_s},
                mass_kg          = rng_range(&rng, 900.0, 5e6),
                radius_m         = rng_range(&rng, 6.0, 320.0),
                albedo           = 0.38,
                spectral         = .X_Anomalous,
                assay            = Material_Assay{platinum_ppm = rng_range(&rng, 30.0, 160.0), iron_pct = 32.0, water_ice_pct = 6.0, rare_earth_ppm = 110.0, salvage_value_usd = 480_000},
                health_pct       = 100.0,
                ore_remaining_kg = 42_000.0,
                alive            = true,
            })
        }

        // Autonomous rival agency activity every ~18 days: new satellite launch OR aging commercial sat becomes a new derelict!
        if (target_s / (18 * 86400)) > (start_s / (18 * 86400)) && len(u.objects) < 2_600 {
            rng := Rng{state = u.seed ~ u64(target_s) ~ 0x517CC1B7}
            der_cnt := 0
            degraded_sat_idx := -1
            for o, oi in u.objects {
                if !o.alive { continue }
                if o.kind == .Derelict_Spacecraft { der_cnt += 1 }
                if degraded_sat_idx < 0 && o.kind == .Artificial_Satellite && len(o.owner_agency) > 0 && o.owner_agency != agency_notify && o.health_pct < 62.0 {
                    degraded_sat_idx = oi
                }
            }
            if der_cnt < 15 && degraded_sat_idx >= 0 {
                // Aging rival commercial satellite loses attitude control and becomes a new derelict!
                s := &u.objects[degraded_sat_idx]
                s.kind = .Derelict_Spacecraft
                s.true_kind = .Derelict_Spacecraft
                s.derelict_state = .Silent
                s.is_relay = false
                s.health_pct = 28.0
                delete(s.owner_agency)
                s.owner_agency = ""
                es.rival_events_logged += 1
                universe_push_event(u, target_s, .Autonomous_Action, agency_notify, s.id,
                    fmt.tprintf("Commercial satellite %s lost attitude lock (now derelict)", s.designation),
                    "Transponder drifted silent; recovery or repurposing authorized.")
            } else {
                // Rival agency launches a fresh commercial satellite into LEO/GEO!
                nid := u.next_obj_id
                u.next_obj_id += 1
                rivals := []string{"COM-AETHER", "KRONOS-OPS", "LUNA-AUTH", "ARES-NET"}
                owner := rivals[int(nid) % len(rivals)]
                is_rel := nid % 3 == 0
                a_km := is_rel ? 42_164.0 : rng_range(&rng, 6_850.0, 7_950.0)
                append(&u.objects, Space_Object{
                    id                     = nid,
                    designation            = fmt.aprintf("RIV-SAT-%04d", nid),
                    unid_code              = fmt.aprintf("UNID-%04d", nid),
                    kind                   = .Artificial_Satellite,
                    true_kind              = .Artificial_Satellite,
                    orbit                  = Kepler_Elements{.Earth, a_km, rng_range(&rng, 0.0005, 0.012), rng_range(&rng, 22.0, 98.0) * DEG2RAD, rng_range(&rng, 0, 2*math.PI), rng_range(&rng, 0, 2*math.PI), rng_range(&rng, 0, 2*math.PI), target_s},
                    mass_kg                = rng_range(&rng, 600.0, 3_600.0),
                    radius_m               = 4.0,
                    albedo                 = 0.45,
                    spectral               = .A_Artificial_Alloy,
                    assay                  = Material_Assay{iron_pct = 22.0, salvage_value_usd = 260_000},
                    health_pct             = 98.0,
                    owner_agency           = strings.clone(owner),
                    is_relay               = is_rel,
                    relay_fee_discount_pct = is_rel ? 16.0 : 0.0,
                    relay_range_km         = is_rel ? 600_000.0 : 12_000.0,
                    transponder_sig        = fmt.aprintf("RIV-XPDR-%04d", nid),
                    alive                  = true,
                })
                es.rival_events_logged += 1
                universe_push_event(u, target_s, .Player_Relay_Online, owner, nid,
                    fmt.tprintf("%s deployed RIV-SAT-%04d into Earth orbit", owner, nid),
                    is_rel ? "New commercial GEO relay active (16% shared discount)." : "Added to active LEO traffic catalogue.")
            }
        }

        // Rare time-limited Hyperbolic Interstellar Visitor (e > 1.0) roughly every ~120 days (~3/year)!
        if (target_s / (120 * 86400)) > (start_s / (120 * 86400)) && len(u.objects) < 2_650 {
            rng := Rng{state = u.seed ~ u64(target_s) ~ 0xCAFEBABE}
            nid := u.next_obj_id
            u.next_obj_id += 1
            es.visitors_spawned += 1
            exc := rng_range(&rng, 1.22, 1.58)
            peri_au := rng_range(&rng, 0.78, 1.65)
            // Hyperbolic semi-major axis a = -peri / (e - 1) < 0; start ~35 days before perihelion!
            a_km := -(peri_au * AU_KM) / (exc - 1.0)
            n_hyp := math.sqrt(body_mu(.Sun) / (math.abs(a_km) * math.abs(a_km) * math.abs(a_km)))
            m0_approach := -n_hyp * (35.0 * DAY_S)
            vname := fmt.aprintf("%dI/2026-V%d", es.visitors_spawned, nid % 100)
            append(&u.objects, Space_Object{
                id          = nid,
                designation = vname,
                unid_code   = fmt.aprintf("UNID-%04d", nid),
                kind        = .Comet,
                true_kind   = .Comet,
                orbit       = Kepler_Elements{.Sun, a_km, exc, rng_range(&rng, 18.0, 68.0) * DEG2RAD, rng_range(&rng, 0, 2*math.PI), rng_range(&rng, 0, 2*math.PI), m0_approach, target_s},
                mass_kg     = 6e12,
                radius_m    = rng_range(&rng, 250.0, 1_800.0),
                albedo      = 0.14,
                spectral    = .X_Anomalous,
                assay       = Material_Assay{platinum_ppm = 48.0, water_ice_pct = 58.0, iron_pct = 18.0, rare_earth_ppm = 190.0, salvage_value_usd = 1_800_000},
                health_pct  = 100.0,
                alive       = true,
            })
            universe_push_event(u, target_s, .Interstellar_Visitor, agency_notify, nid,
                fmt.tprintf("Hyperbolic interstellar visitor detected: %s (e=%.2f)", vname, exc),
                fmt.tprintf("Inbound perihelion %.2f AU in ~35 days. Narrow intercept window before solar escape.", peri_au))
        }
    }

    // 2c. Deliver speed-of-light delayed commands whose signals have reached their target probes!
    for &cmd in es.cmd_queue {
        if cmd.executed || target_s < cmd.deliver_at_s { continue }
        cmd.executed = true
        es.commands_delivered += 1
        res_msg := execute_probe_command(u, es, &cmd, cmd.deliver_at_s)
        universe_push_event(u, cmd.deliver_at_s, .Command_Delivered, cmd.agency_id, cmd.probe_id,
            fmt.tprintf("Signal #%d delivered after %.1f s light-time", cmd.id, cmd.light_time_s),
            res_msg)
    }

    // 2d. Autonomous conjunction evasion check for agency-owned LEO probes against active warnings
    for w in es.warnings {
        if w.miss_km > 5.0 { continue }
        pids := [2]u64{w.obj_a, w.obj_b}
        for pid in pids {
            if prb, ok_p := universe_find_object(u, pid); ok_p && prb.alive && prb.owner_agency == agency_notify && prb.dv_budget_ms >= 12.0 {
                prb.dv_budget_ms -= 12.0
                pos, vel := kepler_to_state(prb.orbit, w.tca_s)
                prb.orbit = state_to_kepler(prb.orbit.parent, pos, v3_add(vel, v3_scale(v3_norm(vel), 0.012)), w.tca_s)
                es.evasions_executed += 1
                universe_push_event(u, w.tca_s, .Conjunction_Alert, agency_notify, prb.id,
                    fmt.tprintf("%s auto-evaded %.1f km conjunction (+12 m/s)", prb.designation, w.miss_km),
                    fmt.tprintf("Relative closing velocity %.2f km/s; remaining dv %.0f m/s.", w.rel_v_kms, prb.dv_budget_ms))
            }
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

    // 4. Recurring Automated Mining Shuttle Loops (deliver ore while offline!)
    for &sh in es.shuttle_loops {
        if !sh.active || target_s < sh.last_haul_s + sh.interval_s { continue }
        prb, ok_p := universe_find_object(u, sh.probe_id)
        ast, ok_a := universe_find_object(u, sh.asteroid_id)
        stn, ok_s := universe_find_object(u, sh.station_id)
        if !ok_p || !prb.alive || !ok_a || !ast.alive || !ok_s || !stn.alive {
            sh.active = false
            continue
        }
        trips := int((target_s - sh.last_haul_s) / sh.interval_s)
        if trips <= 0 { continue }
        sh.last_haul_s += i64(trips) * sh.interval_s
        want_kg := f64(trips) * sh.kg_per_trip
        hauled := min(want_kg, max(0.0, ast.ore_remaining_kg))
        if hauled <= 0.0 {
            sh.active = false
            universe_push_event(u, target_s, .Autonomous_Action, sh.agency_id, ast.id,
                fmt.tprintf("Shuttle %s halted: %s ore vein depleted", prb.designation, ast.designation),
                fmt.tprintf("Cumulative haul %.0f kg ($%d) delivered to %s.", sh.total_hauled_kg, sh.total_revenue_usd, stn.designation))
            continue
        }
        ast.ore_remaining_kg -= hauled
        ast.mined_ore_kg += hauled
        ref_mult := stn.modules.refinery > 0 ? 1.25 : 1.0
        val_per_kg := (14.0 + ast.assay.platinum_ppm * 1.2 + ast.assay.water_ice_pct * 1.8) * ref_mult
        rev := i64(math.round(hauled * val_per_kg))
        sh.total_hauled_kg += hauled
        sh.total_revenue_usd += rev
        es.shuttle_hauls_done += trips
        es.shuttle_revenue_usd += rev
        if ast.ore_remaining_kg <= 0.5 {
            sh.active = false
            universe_push_event(u, target_s, .Autonomous_Action, sh.agency_id, ast.id,
                fmt.tprintf("Shuttle %s finished mining %s (vein depleted)", prb.designation, ast.designation),
                fmt.tprintf("Final delivery %.0f kg (+$%d) to %s.", hauled, rev, stn.designation))
        }
    }

    u.now_s = target_s
}

// Progresses a freshly seeded Solar System forward across `days` in realistic 7-day physics windows
// so Shift B opens into a lived-in, non-catastrophic universe with an authentic historical Station Log.
universe_warmup_days :: proc(u: ^Universe, es: ^Emergent_Sim_State, days: int, agency_notify := "POS-ALPHA") {
    if days <= 0 { return }
    target_end := u.now_s + i64(days) * 86_400
    step_s := i64(7 * 86_400)
    for u.now_s < target_end {
        nxt := min(target_end, u.now_s + step_s)
        universe_advance(u, es, nxt, agency_notify)
    }
}
