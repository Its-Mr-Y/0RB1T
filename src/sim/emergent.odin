package sim

import "core:fmt"
import "core:math"
import "core:strings"

MAX_DEBRIS_FRAGMENTS :: 750

// Inserts a spawned object, recycling a retired non-owned debris or escaped-visitor slot when available
// so long-running persistent worlds never stall on dead-object bloat or leak strings.
universe_insert_object :: proc(u: ^Universe, obj: Space_Object, skip_a := -1, skip_b := -1) -> int {
    for &existing, idx in u.objects {
        if idx == skip_a || idx == skip_b { continue }
        if !existing.alive && len(existing.owner_agency) == 0 && (existing.kind == .Space_Debris || existing.orbit.e >= 1.0) {
            delete_key(&u.id_to_index, existing.id)
            delete(existing.designation)
            delete(existing.unid_code)
            delete(existing.owner_agency)
            delete(existing.transponder_sig)
            delete(existing.discovered_by)
            existing = obj
            u.id_to_index[obj.id] = idx
            return idx
        }
    }
    append(&u.objects, obj)
    idx := len(u.objects) - 1
    u.id_to_index[obj.id] = idx
    return idx
}

Autonomy_Rule :: enum {
    Auto_Capture_Burn,
    Auto_Survey_On_Arrival,
    Auto_Mine_And_Flag_Platinum,
    Auto_Evade_Conjunction,
    Auto_Low_Power_Safe_Mode,
}

Autonomy_Rules :: bit_set[Autonomy_Rule]

Active_Transfer :: struct {
    id:                  u64,
    probe_id:            u64,
    agency_id:           string,
    origin_body:         Body_ID,
    dest_body:           Body_ID,
    dest_object_id:      u64,
    depart_s:            i64,
    arrive_s:            i64,
    dv_depart_ms:        f64,
    dv_capture_ms:       f64,
    rules:               Autonomy_Rules,
    completed:           bool,
    // Extended continuous transfer physics:
    transfer_orbit:      Kepler_Elements,
    use_transfer_orbit:  bool,
    burn_error_frac:     f64,
    correction_dv_ms:    f64,
    correction_queued:   bool,
    target_aerocapture:  bool,
    target_peri_alt_km:  f64,
    low_thrust_spiral:   bool,
    missed_capture:      bool,
}

Conjunction_Warning :: struct {
    obj_a:      u64,
    obj_b:      u64,
    tca_s:      i64,
    miss_km:    f64,
    rel_v_kms:  f64,
    pc:         f64, // 2D projected collision probability
    sigma_km:   f64, // Combined positional uncertainty
}

Command_Kind :: enum {
    Schedule_Transfer,
    Evasion_Burn,
    Survey_Target,
    Mine_Target,
    Toggle_Relay,
    Midcourse_Correction,
    Detumble_Target,
    Refuel_At_Depot,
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
    // Extended physical haul fields:
    dv_per_roundtrip:  f64,
    ice_fraction:      f64,
    physical_mode:     bool,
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
    // Extended real-physics tracking state:
    weather:              Space_Weather_State,
    micro_debris_flux:    [8]Shell_Flux_Band,
    missed_captures:      int,
    aerobrakes_done:      int,
    storms_logged:        int,
    rad_faults_logged:    int,
    isru_propellant_kg:   f64,
    relay_tolls_usd:      i64,
}

emergent_init :: proc() -> Emergent_Sim_State {
    return Emergent_Sim_State{
        next_transfer_id  = 1,
        next_cmd_id       = 1,
        next_shuttle_id   = 1,
        transfers         = make([dynamic]Active_Transfer),
        cmd_queue         = make([dynamic]Queued_Command),
        shuttle_loops     = make([dynamic]Mining_Shuttle_Loop),
        warnings          = make([dynamic]Conjunction_Warning),
        perturbed_pairs   = make(map[u64]i64),
        weather           = default_space_weather(SOLAR_EPOCH),
        micro_debris_flux = default_micro_debris_bands(),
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
    case .Midcourse_Correction:
        corr := clamp(cmd.dv1_ms, 1.0, 250.0)
        if probe.dv_budget_ms < corr { return "Insufficient propellant for midcourse correction." }
        probe.dv_budget_ms -= corr
        for &tr in es.transfers {
            if !tr.completed && tr.probe_id == probe.id {
                tr.correction_queued = true
                tr.correction_dv_ms += corr
                tr.burn_error_frac *= 0.15
                break
            }
        }
        return fmt.tprintf("%s executed %.1f m/s midcourse trajectory correction.", probe.designation, corr)
    case .Detumble_Target:
        if tgt, ok_t := universe_find_object(u, cmd.target_id); ok_t && tgt.alive {
            dv_need := clamp(cmd.dv1_ms, 2.0, 60.0)
            if probe.dv_budget_ms < dv_need { return "Insufficient delta-v for detumble burn." }
            probe.dv_budget_ms -= dv_need
            tgt.is_tumbling = false
            tgt.spin_period_s = 0.0
            universe_push_event(u, exec_s, .Detumble_Complete, cmd.agency_id, tgt.id,
                fmt.tprintf("%s detumbled %s (%.1f m/s)", probe.designation, tgt.designation, dv_need),
                "Target attitude stabilized for safe docking, servicing, or salvage.")
            return fmt.tprintf("%s detumbled %s.", probe.designation, tgt.designation)
        }
        return "Detumble target no longer intact."
    case .Refuel_At_Depot:
        if stn, ok_s := universe_find_object(u, cmd.target_id); ok_s && stn.alive && stn.kind == .Space_Station {
            need := max(0.0, probe.propellant_cap_kg - probe.propellant_kg)
            xfer := min(need, stn.modules.propellant_depot_kg)
            if xfer > 0.0 {
                stn.modules.propellant_depot_kg -= xfer
                probe.propellant_kg += xfer
                return fmt.tprintf("%s refueled %.0f kg propellant at %s.", probe.designation, xfer, stn.designation)
            }
        }
        return "Depot propellant unavailable."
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

// RF-geometry-aware command transmitter: checks Earth rotation horizon elevation, planetary occultation,
// solar conjunction blackout, and 1-hop relay routing (strictly obeying total_light_time_s >= direct_light_time_s!).
queue_probe_command_rf :: proc(
    u: ^Universe,
    es: ^Emergent_Sim_State,
    ag: ^Agency,
    probe_id: u64,
    kind: Command_Kind,
    target_id: u64,
    dest_body: Body_ID,
    dv1_ms, dv2_ms: f64,
    duration_s: i64,
    now_s: i64,
) -> (cmd_id: u64, route: RF_Route_Result, immediate: bool, msg: string) {
    probe, ok := universe_find_object(u, probe_id)
    if !ok || !probe.alive { return 0, {}, false, "Probe not found." }
    p_pos, _ := resolve_object_heliocentric_pos(probe^, now_s)
    route = find_best_comm_route(u, ag, p_pos, probe.orbit.parent, now_s, es.weather.rf_attenuation_db)
    if !route.connected {
        reason := route.solar_conjunction ? "SOLAR CONJUNCTION BLACKOUT (Sun blocking direct link -- deploy Sun-Earth L4/L5 relay!)" :
                  (route.occulted_by != .Sun ? fmt.tprintf("OCCULTED BY %s -- waiting for contact window or relay.", SOLAR_BODIES[route.occulted_by].name) :
                  "Below all ground station horizons -- wait for Earth rotation pass or add longitude dish.")
        universe_push_event(u, now_s, .Relay_Blackout, ag.id, probe_id,
            fmt.tprintf("Uplink to %s blocked by RF geometry", probe.designation), reason)
        return 0, route, false, reason
    }
    lt_s := route.total_light_time_s
    if route.via_relay && route.toll_usd_per_mb > 0.0 {
        toll := i64(math.round(route.toll_usd_per_mb))
        if ag.funds_usd >= toll {
            ag.funds_usd -= toll
            es.relay_tolls_usd += toll
        }
    }
    cmd := Queued_Command{
        id           = es.next_cmd_id,
        probe_id     = probe_id,
        agency_id    = strings.clone(ag.id),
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
        return cmd.id, route, true, res_msg
    }
    append(&es.cmd_queue, cmd)
    hop := route.via_relay ? fmt.tprintf(" via Relay #%d", route.relay_id) : " direct"
    return cmd.id, route, false, fmt.tprintf("RF Signal #%d%s -> %s (1-way LT %.1f s, %.1f kbps).", cmd.id, hop, probe.designation, lt_s, route.data_rate_kbps)
}

// Schedules a real-time interplanetary or orbital transfer with continuous transfer orbit propagation!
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
    target_aerocapture := false,
    target_peri_alt_km := 50.0,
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
    required_dv := (.Auto_Capture_Burn in rules && !target_aerocapture) ? (dv_depart_ms + dv_capture_ms) : dv_depart_ms
    if probe.dv_budget_ms < required_dv {
        return 0, false, fmt.tprintf("Insufficient delta-v: need %.0f m/s, probe has %.0f m/s.", required_dv, probe.dv_budget_ms)
    }
    probe.dv_budget_ms -= dv_depart_ms
    arrive_s := now_s + max(i64(600), flight_duration_s)
    orig_body := probe.orbit.parent

    // Build continuous real conic transfer orbit so the craft visibly flies across the Solar System!
    tr_orb, ok_orb := build_continuous_transfer_orbit(orig_body, dest_body, now_s, arrive_s)
    if ok_orb && dest_object_id == 0 {
        probe.orbit = tr_orb
    }
    burn_err := min(0.012, compute_burn_execution_error(u.seed, probe_id, now_s, 3))

    tr_id = es.next_transfer_id
    es.next_transfer_id += 1
    append(&es.transfers, Active_Transfer{
        id                 = tr_id,
        probe_id           = probe_id,
        agency_id          = strings.clone(agency_id),
        origin_body        = orig_body,
        dest_body          = dest_body,
        dest_object_id     = dest_object_id,
        depart_s           = now_s,
        arrive_s           = arrive_s,
        dv_depart_ms       = dv_depart_ms,
        dv_capture_ms      = dv_capture_ms,
        rules              = rules,
        transfer_orbit     = tr_orb,
        use_transfer_orbit = ok_orb,
        burn_error_frac    = burn_err,
        target_aerocapture = target_aerocapture,
        target_peri_alt_km = target_peri_alt_km,
        low_thrust_spiral  = probe.propulsion == .Hall_Ion_Drive,
    })
    mode_tag := target_aerocapture ? " [AEROCAPTURE]" : ""
    return tr_id, true, fmt.tprintf("Transfer #%d scheduled for %s -> %s%s (ETA %.1f days, err %.2f%%).",
        tr_id, probe.designation, SOLAR_BODIES[dest_body].name, mode_tag, f64(flight_duration_s) / DAY_S, burn_err * 100.0)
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
    debris_live := 0
    for existing in u.objects {
        if existing.alive && existing.kind == .Space_Debris { debris_live += 1 }
    }
    frag_count = min(frag_count, max(0, MAX_DEBRIS_FRAGMENTS - debris_live))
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
        _ = universe_insert_object(u, frag, idx_a, idx_b)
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
    // Cooldown exceeds the planet's SOI crossing time so a single flyby applies one integrated patched-conic bend.
    cool_days := planet == .Jupiter ? 365.0 : 60.0
    if last_t, ok := es.perturbed_pairs[obj.id]; ok && math.abs(f64(enc_s - last_t)) < cool_days * DAY_S {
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
    // Only apply the encounter bend while inbound (approaching periapsis); never pull an outbound body back inward.
    if v3_dot(r_rel, v_inf) >= 0.0 { return false }

    // Hyperbolic deflection angle delta = 2 * atan(mu / (b * v_inf^2)) with no artificial minimum turn floor.
    mu_p := body_mu(planet)
    b := max(SOLAR_BODIES[planet].radius_km * 2.5, dist)
    delta := 2.0 * math.atan(mu_p / (b * v_inf_mag * v_inf_mag))
    if delta < 0.001 { return false }
    delta = min(delta, 0.65)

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
// evaluating space weather, continuous CPA conjunctions, J2 precession, drag, gravity encounters,
// power/thermal/radiation/cryo hazards, growing orbit uncertainty, autonomy, transfers & ISRU logistics.
universe_advance :: proc(u: ^Universe, es: ^Emergent_Sim_State, target_s: i64, agency_notify := "AGENCY-01") {
    if target_s <= u.now_s { return }
    start_s := u.now_s
    span := target_s - start_s

    // 0. Advance 11-year solar cycle & deterministic CME space weather storms!
    if started_storm, storm_msg := advance_space_weather(&es.weather, u.seed, start_s, target_s); started_storm {
        es.storms_logged += 1
        universe_push_event(u, target_s, .Solar_Storm, agency_notify, 0,
            fmt.tprintf("Geomagnetic solar storm active (Kp %.1f, drag %.1fx)", es.weather.kp_index, es.weather.drag_multiplier),
            storm_msg)
    }

    // 1. Continuous CPA conjunction & orbital collision screening across ALL Earth-orbiting objects (including debris!).
    clear(&es.warnings)
    _, _ = screen_earth_conjunctions(u, es, start_s, target_s, agency_notify)

    // 2. Planetary gravitational encounter scan for heliocentric NEAs & Comets.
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
            el := obj.orbit
            abs_a := math.abs(el.a_km)
            if abs_a < 1e-6 { continue }
            sun_mu := body_mu(.Sun)
            n_obj := math.sqrt(sun_mu / (abs_a * abs_a * abs_a))
            sq_obj := el.e < 1.0 ? math.sqrt(max(0.0, 1.0 - el.e * el.e)) : math.sqrt(max(1e-9, el.e * el.e - 1.0))
            cO, sO := math.cos(el.lan_rad), math.sin(el.lan_rad)
            cw, sw := math.cos(el.argp_rad), math.sin(el.argp_rad)
            ci, si := math.cos(el.i_rad), math.sin(el.i_rad)
            Px, Py, Pz := cO*cw - sO*sw*ci, sO*cw + cO*sw*ci, sw*si
            Qx, Qy, Qz := -cO*sw - sO*cw*ci, -sO*sw + cO*cw*ci, cw*si
            for pi in 0..<3 {
                if ra < pl_rp[pi] - pl_soi[pi] || rp > pl_ra[pi] + pl_soi[pi] { continue }
                for ti in 0..<nt {
                    M := el.m0_rad + n_obj * f64(grav_times[ti] - el.epoch_s)
                    xpf, ypf: f64
                    if el.e < 1.0 {
                        E := solve_kepler_elliptical(M, el.e)
                        xpf = abs_a * (math.cos(E) - el.e)
                        ypf = abs_a * sq_obj * math.sin(E)
                    } else {
                        H := solve_kepler_hyperbolic(M, el.e)
                        xpf = abs_a * (el.e - math.cosh(H))
                        ypf = abs_a * sq_obj * math.sinh(H)
                    }
                    o_pos := Vec3{Px*xpf + Qx*ypf, Py*xpf + Qy*ypf, Pz*xpf + Qz*ypf}
                    if v3_dist(pl_pos[ti][pi], o_pos) < pl_soi[pi] {
                        if apply_gravity_perturbation(u, es, &obj, grav_planets[pi], grav_times[ti], agency_notify) {
                            break
                        }
                    }
                }
            }
        }
    }

    // 2b. Living Solar System real physics: J2 nodal precession, continuous drag decay, micro-debris wear,
    //     power/eclipses, radiation belts, cryo boil-off, station ISRU electrolysis, and uncertainty growth!
    days_span := f64(span) / DAY_S
    if days_span > 0.0 {
        unid_alive := 0
        alive_total := 0
        for &obj in u.objects {
            if !obj.alive { continue }
            alive_total += 1

            // Retire hyperbolic interstellar visitors once they have passed perihelion and escaped beyond 30 AU.
            if obj.orbit.e >= 1.0 && obj.orbit.parent == .Sun && target_s > obj.orbit.epoch_s + 365 * 86_400 {
                hp, _ := kepler_to_state(obj.orbit, target_s)
                if v3_len(hp) > 30.0 * AU_KM {
                    obj.alive = false
                    alive_total -= 1
                    continue
                }
            }

            // Secular J2 oblateness precession for planetary/lunar orbiters (non-Lagrange)
            if obj.lagrange_point == .None && obj.orbit.parent != .Sun && obj.orbit.e < 0.95 {
                if SOLAR_BODIES[obj.orbit.parent].j2 > 0.0 {
                    apply_j2_precession(&obj.orbit, f64(span))
                }
            }

            // Continuous ballistic atmospheric drag decay (boosted by CME solar storms!)
            if obj.orbit.parent == .Earth && obj.lagrange_point == .None {
                peri_alt := kepler_periapsis_km(obj.orbit) - SOLAR_BODIES[.Earth].radius_km
                if peri_alt < 900.0 && (obj.kind == .Space_Debris || obj.kind == .Artificial_Satellite || obj.kind == .Player_Probe || obj.kind == .Space_Station) {
                    drag_res := apply_atmospheric_drag(&obj, f64(span), es.weather.drag_multiplier)
                    if drag_res.reentered {
                        obj.alive = false
                        obj.health_pct = 0.0
                        alive_total -= 1
                        if (obj.kind == .Player_Probe || obj.kind == .Space_Station) && obj.owner_agency == agency_notify {
                            universe_push_event(u, target_s, .Autonomous_Action, agency_notify, obj.id,
                                fmt.tprintf("%s lost on atmospheric reentry", obj.designation),
                                "Orbital decay dropped periapsis below fatal atmosphere threshold after propellant depletion.")
                        }
                        continue
                    }
                }
                // Bounded micro-debris flux abrasion in polluted LEO shells
                if peri_alt >= 150.0 && peri_alt < 40_000.0 && obj.kind == .Artificial_Satellite && obj.owner_agency != agency_notify {
                    area := obj.area_m2 > 0.0 ? obj.area_m2 : 12.0
                    _, wear_md := sample_micro_debris_wear(es.micro_debris_flux, peri_alt, area, days_span)
                    obj.health_pct = max(35.0, obj.health_pct - wear_md)
                }
            }

            if obj.kind == .Unidentified_Object {
                unid_alive += 1
            } else if obj.kind == .Artificial_Satellite && len(obj.owner_agency) > 0 && obj.owner_agency != agency_notify {
                wear := days_span * 0.04
                obj.health_pct = max(35.0, obj.health_pct - wear)
            } else if obj.kind == .Space_Station && obj.modules.refinery > 0 && obj.modules.water_ice_stock_kg > 0.1 {
                // ISRU water-ice electrolysis into orbital depot propellant
                isru_res := process_station_isru(&obj, f64(span))
                es.isru_propellant_kg += isru_res.propellant_produced_kg
            }

            // Agency-owned craft physics: battery/eclipse, radiation belts, cryogenic boil-off, programmable autonomy
            if (obj.kind == .Player_Probe || obj.kind == .Space_Station) && obj.owner_agency == agency_notify {
                if obj.battery_cap_wh > 0.0 {
                    _, _ = step_spacecraft_battery(&obj, f64(span), target_s)
                }
                was_fault := obj.rad_fault
                _, faulted := apply_radiation_exposure(&obj, f64(span), target_s)
                if faulted && !was_fault {
                    es.rad_faults_logged += 1
                    universe_push_event(u, target_s, .Radiation_Fault, agency_notify, obj.id,
                        fmt.tprintf("%s entered safe mode after radiation dose (%.1f krad)", obj.designation, obj.rad_dose_krad),
                        "Recoverable avionics fault triggered in radiation belt; dispatch servicing tug to restore.")
                }
                if obj.cryo_propellant || obj.propulsion == .Nuclear_Thermal {
                    boil := apply_cryo_boiloff(&obj, f64(span), target_s)
                    if boil.kg_lost >= 25.0 {
                        universe_push_event(u, target_s, .Propellant_Boiloff, agency_notify, obj.id,
                            fmt.tprintf("%s lost %.0f kg cryo propellant to boil-off", obj.designation, boil.kg_lost),
                            fmt.tprintf("Boil-off rate %.2f%%/day; remaining delta-v %.0f m/s.", boil.rate_pct_per_day, obj.dv_budget_ms))
                    }
                }
                dec := evaluate_probe_autonomy(&obj, es.warnings[:], es.weather, target_s)
                if dec.triggered {
                    if dec.action == .Evade_Conjunction {
                        es.evasions_executed += 1
                        universe_push_event(u, target_s, .Conjunction_Alert, agency_notify, obj.id,
                            fmt.tprintf("%s auto-evaded conjunction (%.1f m/s)", obj.designation, dec.dv_spent_ms),
                            dec.note)
                    } else if dec.action == .Station_Reboost {
                        universe_push_event(u, target_s, .Autonomous_Action, agency_notify, obj.id,
                            fmt.tprintf("%s executed storm drag auto-reboost (%.1f m/s)", obj.designation, dec.dv_spent_ms),
                            dec.note)
                    }
                }
            }
        }

        // Propagate growing along-track / cross-track orbit uncertainty on neglected agency catalog tracks!
        propagate_all_uncertainties(u, agency_notify, target_s, es.weather.drag_multiplier)

        // Seed a fresh deep-space UNID track if surveillance catalog gets depleted over months of play
        if unid_alive < 25 && (target_s / (14 * 86400)) > (start_s / (14 * 86400)) {
            rng := Rng{state = u.seed ~ u64(target_s) ~ 0x9E3779B9}
            nid := u.next_obj_id
            u.next_obj_id += 1
            tk := nid % 2 == 0 ? Object_Kind.Asteroid : Object_Kind.Derelict_Spacecraft
            par := tk == .Asteroid ? Body_ID.Sun : Body_ID.Earth
            a_km := par == .Sun ? rng_range(&rng, 0.95, 3.6) * AU_KM : rng_range(&rng, 7_800.0, 44_000.0)
            urad := rng_range(&rng, 6.0, 320.0)
            uspin, utumb := default_object_spin(nid, tk, urad, .X_Anomalous)
            _ = universe_insert_object(u, Space_Object{
                id               = nid,
                designation      = fmt.aprintf("OBJ-%04d", nid),
                unid_code        = fmt.aprintf("UNID-%04d", nid),
                kind             = .Unidentified_Object,
                true_kind        = tk,
                orbit            = Kepler_Elements{par, a_km, rng_range(&rng, 0.04, 0.36), rng_range(&rng, 4.0, 42.0) * DEG2RAD, rng_range(&rng, 0, 2*math.PI), rng_range(&rng, 0, 2*math.PI), rng_range(&rng, 0, 2*math.PI), target_s},
                mass_kg          = rng_range(&rng, 900.0, 5e6),
                radius_m         = urad,
                albedo           = 0.38,
                spectral         = .X_Anomalous,
                assay            = Material_Assay{platinum_ppm = rng_range(&rng, 30.0, 160.0), iron_pct = 32.0, water_ice_pct = 6.0, rare_earth_ppm = 110.0, salvage_value_usd = 480_000},
                health_pct       = 100.0,
                ore_remaining_kg = 42_000.0,
                spin_period_s    = uspin,
                is_tumbling      = utumb,
                alive            = true,
            })
            alive_total += 1
        }

        // Autonomous rival agency activity every ~18 days: aging commercial sat becomes derelict OR new launch up to steady-state traffic cap.
        if (target_s / (18 * 86400)) > (start_s / (18 * 86400)) && alive_total < 2_300 {
            rng := Rng{state = u.seed ~ u64(target_s) ~ 0x517CC1B7}
            der_cnt := 0
            sat_alive := 0
            degraded_sat_idx := -1
            for o, oi in u.objects {
                if !o.alive { continue }
                if o.kind == .Derelict_Spacecraft { der_cnt += 1 }
                if o.kind == .Artificial_Satellite { sat_alive += 1 }
                if degraded_sat_idx < 0 && o.kind == .Artificial_Satellite && len(o.owner_agency) > 0 && o.owner_agency != agency_notify && o.health_pct < 62.0 {
                    degraded_sat_idx = oi
                }
            }
            if der_cnt < 15 && degraded_sat_idx >= 0 {
                // Aging rival commercial satellite loses attitude control and starts tumbling as a derelict!
                s := &u.objects[degraded_sat_idx]
                s.kind = .Derelict_Spacecraft
                s.true_kind = .Derelict_Spacecraft
                s.derelict_state = .Silent
                s.is_relay = false
                s.health_pct = 28.0
                s.spin_period_s, s.is_tumbling = default_object_spin(s.id, .Derelict_Spacecraft, s.radius_m, s.spectral)
                delete(s.owner_agency)
                s.owner_agency = ""
                es.rival_events_logged += 1
                universe_push_event(u, target_s, .Autonomous_Action, agency_notify, s.id,
                    fmt.tprintf("Commercial satellite %s lost attitude lock (now derelict)", s.designation),
                    "Transponder drifted silent & tumbling; detumble/recovery authorized.")
            } else if sat_alive < 260 {
                // Rival agency launches a fresh commercial satellite into LEO/GEO!
                nid := u.next_obj_id
                u.next_obj_id += 1
                rivals := []string{"COM-AETHER", "KRONOS-OPS", "LUNA-AUTH", "ARES-NET"}
                owner := rivals[int(nid) % len(rivals)]
                is_rel := nid % 3 == 0
                a_km := is_rel ? 42_164.0 : rng_range(&rng, 6_850.0, 7_950.0)
                _ = universe_insert_object(u, Space_Object{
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
                    relay_dish_m           = is_rel ? 4.0 : 1.0,
                    relay_bandwidth_kbps   = is_rel ? 160.0 : 20.0,
                    transponder_sig        = fmt.aprintf("RIV-XPDR-%04d", nid),
                    area_m2                = 24.0,
                    cd                     = 2.2,
                    alive                  = true,
                })
                alive_total += 1
                es.rival_events_logged += 1
                universe_push_event(u, target_s, .Player_Relay_Online, owner, nid,
                    fmt.tprintf("%s deployed RIV-SAT-%04d into Earth orbit", owner, nid),
                    is_rel ? "New commercial GEO relay active (DSN ops routing available)." : "Added to active LEO traffic catalogue.")
            }
        }

        // Rare time-limited Hyperbolic Interstellar Visitor (e > 1.0) roughly every ~120 days (~3/year)!
        if (target_s / (120 * 86400)) > (start_s / (120 * 86400)) && alive_total < 2_350 {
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
            vrad := rng_range(&rng, 250.0, 1_800.0)
            vspin, vtumb := default_object_spin(nid, .Comet, vrad, .X_Anomalous)
            _ = universe_insert_object(u, Space_Object{
                id            = nid,
                designation   = vname,
                unid_code     = fmt.aprintf("UNID-%04d", nid),
                kind          = .Comet,
                true_kind     = .Comet,
                orbit         = Kepler_Elements{.Sun, a_km, exc, rng_range(&rng, 18.0, 68.0) * DEG2RAD, rng_range(&rng, 0, 2*math.PI), rng_range(&rng, 0, 2*math.PI), m0_approach, target_s},
                mass_kg       = 6e12,
                radius_m      = vrad,
                albedo        = 0.14,
                spectral      = .X_Anomalous,
                assay         = Material_Assay{platinum_ppm = 48.0, water_ice_pct = 58.0, iron_pct = 18.0, rare_earth_ppm = 190.0, salvage_value_usd = 1_800_000},
                health_pct    = 100.0,
                spin_period_s = vspin,
                is_tumbling   = vtumb,
                alive         = true,
            })
            alive_total += 1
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

    // 3. Complete overdue interplanetary transfers via real arrival physics (capture, aerocapture, or missed-capture drift)!
    for &tr in es.transfers {
        if tr.completed || target_s < tr.arrive_s { continue }
        probe, found := universe_find_object(u, tr.probe_id)
        if !found || !probe.alive {
            tr.completed = true
            continue
        }

        // Handle explicit aerocapture arrival via real Sutton-Graves aeropass physics!
        if tr.target_aerocapture && SOLAR_BODIES[tr.dest_body].atmo_top_km > 0.0 {
            tr.completed = true
            hyp_in := Kepler_Elements{tr.dest_body, -(SOLAR_BODIES[tr.dest_body].radius_km + tr.target_peri_alt_km) / 0.35, 1.35, 10.0 * DEG2RAD, 0.2, 0.0, 0.0, tr.arrive_s}
            area := probe.area_m2 > 0.0 ? probe.area_m2 : 18.0
            cd := probe.cd > 0.0 ? probe.cd : 2.2
            ares := simulate_aeropass(tr.dest_body, hyp_in, tr.target_peri_alt_km, max(100.0, probe.mass_kg), area, cd, probe.heat_shield_kg, tr.arrive_s, es.weather.drag_multiplier)
            if !ares.survived {
                probe.alive = false
                probe.health_pct = 0.0
                universe_push_event(u, tr.arrive_s, .Aerobraking_Event, tr.agency_id, probe.id,
                    fmt.tprintf("%s burned up during %s aerocapture (%.0f W/cm^2)", probe.designation, SOLAR_BODIES[tr.dest_body].name, ares.peak_heat_w_cm2),
                    "Thermal load exceeded heat shield capacity during atmospheric entry.")
            } else if ares.captured {
                probe.orbit = ares.new_orbit
                probe.heat_shield_kg = max(0.0, probe.heat_shield_kg - ares.shield_ablated_kg)
                es.arrivals_logged += 1
                es.aerobrakes_done += 1
                universe_push_event(u, tr.arrive_s, .Aerobraking_Event, tr.agency_id, probe.id,
                    fmt.tprintf("%s aerocaptured at %s (shed %.0f m/s)", probe.designation, SOLAR_BODIES[tr.dest_body].name, ares.dv_shed_ms),
                    fmt.tprintf("Peak heat %.1f W/cm^2, %.1f g, shield ablated %.1f kg.", ares.peak_heat_w_cm2, ares.peak_g_load, ares.shield_ablated_kg))
            } else {
                // Skipped out -> fall into recoverable missed-capture flyby
                tr.missed_capture = true
                es.missed_captures += 1
                probe.in_safe_mode = true
                dest_p, dest_v := body_heliocentric_state(tr.dest_body, tr.arrive_s)
                probe.orbit = state_to_kepler(.Sun, v3_add(dest_p, Vec3{SOLAR_BODIES[tr.dest_body].radius_km * 12.0, 0, 0}), v3_add(dest_v, Vec3{0, 2.0, 0.2}), tr.arrive_s)
                universe_push_event(u, tr.arrive_s, .Missed_Capture, tr.agency_id, probe.id,
                    fmt.tprintf("%s skipped out of %s atmosphere into solar drift", probe.designation, SOLAR_BODIES[tr.dest_body].name),
                    "Periapsis too high for aerocapture; craft recoverable in safe mode.")
            }
            continue
        }

        res := resolve_transfer_arrival(u, probe, &tr, target_s, context.temp_allocator)
        if res.outcome == .Captured || res.outcome == .Aerocaptured {
            es.arrivals_logged += 1
            days := f64(tr.arrive_s - tr.depart_s) / DAY_S
            universe_push_event(u, tr.arrive_s, .Deep_Space_Arrival, tr.agency_id, probe.id,
                fmt.tprintf("%s reached %s after %.0f days in transit", probe.designation, SOLAR_BODIES[tr.dest_body].name, days),
                res.summary)

            // Autonomous survey / mining rule on arrival!
            if tr.dest_object_id != 0 && (.Auto_Survey_On_Arrival in tr.rules || .Auto_Mine_And_Flag_Platinum in tr.rules) {
                if tgt, ok_t := universe_find_object(u, tr.dest_object_id); ok_t && tgt.alive && tgt.kind == .Asteroid {
                    _ = act_survey_asteroid(u, tr.agency_id, tgt.id, tr.arrive_s)
                    if .Auto_Mine_And_Flag_Platinum in tr.rules {
                        _ = act_mine_asteroid(u, tr.agency_id, tgt.id, 24.0, tr.arrive_s)
                    }
                }
            }
        } else {
            es.missed_captures += 1
            universe_push_event(u, tr.arrive_s, .Missed_Capture, tr.agency_id, probe.id,
                fmt.tprintf("%s missed capture at %s -- entered flyby drift", probe.designation, SOLAR_BODIES[tr.dest_body].name),
                res.summary)
        }
    }

    // 4. Recurring Automated Mining Shuttle Loops (delivers ore revenue + real water-ice stock for ISRU!)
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
        ice_frac := clamp(ast.assay.water_ice_pct / 100.0, 0.0, 0.85)
        ice_delivered := hauled * ice_frac
        ore_delivered := hauled - ice_delivered
        stn.modules.water_ice_stock_kg += ice_delivered
        stn.modules.ore_stock_kg += ore_delivered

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
                fmt.tprintf("Final delivery %.0f kg (+$%d, %.0f kg H2O ice for ISRU) to %s.", hauled, rev, ice_delivered, stn.designation))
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
