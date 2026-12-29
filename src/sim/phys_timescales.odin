package sim

import "core:fmt"
import "core:math"
import "core:strings"

// =========================================================================
// LAYERED ORBITAL TIMESCALES, STRICT PHYSICAL PRESENCE & CLOCK POLICY GUARDS
// =========================================================================

LEO_TUG_MAX_A_KM           :: 12_000.0
LEO_TUG_FEE_USD            :: i64(140_000)
EARTH_INNER_SHELL_MAX_A_KM :: 50_000.0
NEA_MAX_A_AU               :: 1.65
MAIN_BELT_MAX_A_AU         :: 3.6
HELIO_PROXIMITY_AU         :: 0.15

Clock_Step_Check :: struct {
    allowed:          bool,
    effective_step_s: i64,
    reason:           string,
}

Physical_Access_Check :: struct {
    allowed:     bool,
    via_leo_tug: bool,
    craft_id:    u64,
    tug_fee_usd: i64,
    reason:      string,
}

// Classifies an orbit into its natural operational timescale tier.
classify_mission_tier :: proc(target_orbit: Kepler_Elements) -> Mission_Tier {
    switch target_orbit.parent {
    case .Earth:
        if target_orbit.a_km > 0.0 && target_orbit.a_km < EARTH_INNER_SHELL_MAX_A_KM {
            return .LEO_Hours
        }
        return .Cislunar_Days

    case .Moon:
        return .Cislunar_Days

    case .Sun:
        if target_orbit.a_km > 0.0 && target_orbit.a_km <= NEA_MAX_A_AU * AU_KM {
            return .NEA_Weeks
        }
        if target_orbit.a_km > 0.0 && target_orbit.a_km <= MAIN_BELT_MAX_A_AU * AU_KM {
            return .Interplanetary_Months
        }
        return .Outer_System_Years

    case .Mercury, .Venus, .Mars, .Phobos, .Deimos, .Ceres:
        return .Interplanetary_Months

    case .Jupiter, .Io, .Europa, .Ganymede, .Callisto, .Saturn, .Titan, .Enceladus, .Uranus, .Neptune:
        return .Outer_System_Years
    }
    return .Outer_System_Years
}

mission_tier_label :: proc(tier: Mission_Tier) -> string {
    switch tier {
    case .LEO_Hours:             return "LEO (Hours)"
    case .Cislunar_Days:         return "Cislunar (Days)"
    case .NEA_Weeks:             return "NEA (Weeks)"
    case .Interplanetary_Months: return "Interplanetary (Months)"
    case .Outer_System_Years:    return "Outer System (Years)"
    }
    return "Unknown"
}

typical_mission_hours :: proc(tier: Mission_Tier) -> f64 {
    switch tier {
    case .LEO_Hours:             return 6.0
    case .Cislunar_Days:         return 72.0
    case .NEA_Weeks:             return 336.0
    case .Interplanetary_Months: return 4_320.0
    case .Outer_System_Years:    return 26_280.0
    }
    return 6.0
}

// Enforces clock advancement / scrubbing rules per simulation clock policy.
validate_clock_step :: proc(policy: Sim_Clock_Policy, requested_step_s: i64) -> Clock_Step_Check {
    switch policy {
    case .Multiplayer_Realtime:
        return Clock_Step_Check{
            allowed          = false,
            effective_step_s = 0,
            reason           = "Multiplayer real-time policy enforces strict 1:1 live time; manual step/warp is disabled.",
        }

    case .Rehearsal_Preview:
        if requested_step_s < 0 {
            return Clock_Step_Check{
                allowed          = true,
                effective_step_s = requested_step_s,
                reason           = "Rehearsal preview allows backward time scrubbing.",
            }
        }
        return Clock_Step_Check{
            allowed          = true,
            effective_step_s = requested_step_s,
            reason           = "Rehearsal preview allows forward time scrubbing.",
        }

    case .Solo_Sandbox:
        if requested_step_s < 0 {
            return Clock_Step_Check{
                allowed          = false,
                effective_step_s = 0,
                reason           = "Backward time scrubbing is only permitted in Rehearsal Preview mode.",
            }
        }
        if requested_step_s == 0 {
            return Clock_Step_Check{
                allowed          = false,
                effective_step_s = 0,
                reason           = "Solo sandbox manual time step requires a positive forward duration.",
            }
        }
        return Clock_Step_Check{
            allowed          = true,
            effective_step_s = requested_step_s,
            reason           = "Solo sandbox forward time step permitted.",
        }
    }
    return Clock_Step_Check{
        allowed          = false,
        effective_step_s = 0,
        reason           = "Unknown clock policy.",
    }
}

// Enforces strict physical presence everywhere beyond Earth LEO.
// Commercial LEO tug onboarding is permitted ONLY for Earth LEO targets (a_km < 12,000 km).
check_physical_operation_access :: proc(
    u: ^Universe,
    agency_id: string,
    target: Space_Object,
    now_s: i64,
    required_instrument := Instrument_Flag.Optical_Imager,
    check_instrument := false,
) -> Physical_Access_Check {
    found_faulted_or_safe := false
    found_missing_inst := false

    if u != nil && len(agency_id) > 0 {
        for obj in u.objects {
            if !obj.alive || obj.owner_agency != agency_id { continue }
            if obj.kind != .Player_Probe && obj.kind != .Space_Station { continue }
            if !craft_in_target_zone(obj, target, now_s) { continue }

            if obj.rad_fault || obj.in_safe_mode {
                found_faulted_or_safe = true
                continue
            }
            if check_instrument && !(required_instrument in obj.instruments) {
                found_missing_inst = true
                continue
            }

            return Physical_Access_Check{
                allowed     = true,
                via_leo_tug = false,
                craft_id    = obj.id,
                tug_fee_usd = 0,
                reason      = "Agency craft on-station in target orbital zone.",
            }
        }
    }

    if target.orbit.parent == .Earth && target.orbit.a_km > 0.0 && target.orbit.a_km < LEO_TUG_MAX_A_KM {
        return Physical_Access_Check{
            allowed     = true,
            via_leo_tug = true,
            craft_id    = 0,
            tug_fee_usd = LEO_TUG_FEE_USD,
            reason      = "Commercial LEO tug authorized for Earth LEO onboarding.",
        }
    }

    if found_missing_inst {
        return Physical_Access_Check{
            allowed     = false,
            via_leo_tug = false,
            craft_id    = 0,
            tug_fee_usd = 0,
            reason      = "On-station agency craft lacks required instrument; launch or transfer an equipped vehicle.",
        }
    }
    if found_faulted_or_safe {
        return Physical_Access_Check{
            allowed     = false,
            via_leo_tug = false,
            craft_id    = 0,
            tug_fee_usd = 0,
            reason      = "On-station agency craft is faulted or in safe mode; recover craft or transfer a replacement.",
        }
    }
    return Physical_Access_Check{
        allowed     = false,
        via_leo_tug = false,
        craft_id    = 0,
        tug_fee_usd = 0,
        reason      = "No agency craft in target orbital zone; launch or transfer a spacecraft beyond Earth LEO.",
    }
}

// Guarantees a balanced first-week mission arc on the agency's open contract board:
// at least 2 fast (.LEO_Hours / .Cislunar_Days) contracts alongside deeper
// (.NEA_Weeks / .Interplanetary_Months) contracts. Returns number of contracts added.
ensure_first_week_mission_arc :: proc(u: ^Universe, ag: ^Agency) -> int {
    if u == nil || ag == nil { return 0 }

    used_targets := make(map[u64]bool)
    defer delete(used_targets)

    fast_count := 0
    has_leo := false
    has_cislunar := false
    has_nea := false
    has_interplanetary := false

    for &c in ag.contracts {
        used_targets[c.target_id] = true
        if c.completed { continue }

        tier := effective_contract_tier(u, c)
        c.tier = tier
        switch tier {
        case .LEO_Hours:
            fast_count += 1
            has_leo = true
        case .Cislunar_Days:
            fast_count += 1
            has_cislunar = true
        case .NEA_Weeks:
            has_nea = true
        case .Interplanetary_Months:
            has_interplanetary = true
        case .Outer_System_Years:
        }
    }

    added := 0

    if !has_leo && fast_count < 2 {
        if find_and_add_tier_contract(u, ag, &used_targets, .LEO_Hours) {
            added += 1
            fast_count += 1
            has_leo = true
        }
    }

    if !has_cislunar && fast_count < 2 {
        if find_and_add_tier_contract(u, ag, &used_targets, .Cislunar_Days) {
            added += 1
            fast_count += 1
            has_cislunar = true
        }
    }

    for fast_count < 2 {
        if find_and_add_tier_contract(u, ag, &used_targets, .LEO_Hours) {
            added += 1
            fast_count += 1
            continue
        }
        if find_and_add_tier_contract(u, ag, &used_targets, .Cislunar_Days) {
            added += 1
            fast_count += 1
            continue
        }
        break
    }

    if !has_nea {
        if find_and_add_tier_contract(u, ag, &used_targets, .NEA_Weeks) {
            added += 1
        }
    }

    if !has_interplanetary {
        if find_and_add_tier_contract(u, ag, &used_targets, .Interplanetary_Months) {
            added += 1
        }
    }

    return added
}

// =========================================================================
// INTERNAL HELPERS
// =========================================================================

@(private="file")
earth_orbital_zone :: proc(a_km: f64) -> int {
    if a_km > 0.0 && a_km < LEO_TUG_MAX_A_KM {
        return 0 // LEO
    }
    if a_km >= LEO_TUG_MAX_A_KM && a_km < EARTH_INNER_SHELL_MAX_A_KM {
        return 1 // MEO / GEO
    }
    return 2 // High Earth / Cislunar / Escape
}

@(private="file")
craft_in_target_zone :: proc(craft, target: Space_Object, now_s: i64) -> bool {
    if craft.orbit.parent != target.orbit.parent {
        return false
    }
    if target.orbit.parent == .Earth {
        return earth_orbital_zone(craft.orbit.a_km) == earth_orbital_zone(target.orbit.a_km)
    }
    if target.orbit.parent == .Sun {
        craft_pos, _ := kepler_heliocentric_state(craft.orbit, now_s)
        target_pos, _ := kepler_heliocentric_state(target.orbit, now_s)
        dist_km := v3_dist(craft_pos, target_pos)
        if dist_km <= HELIO_PROXIMITY_AU * AU_KM {
            return true
        }
        if craft.orbit.a_km > 0.0 && target.orbit.a_km > 0.0 {
            da_au := math.abs(craft.orbit.a_km - target.orbit.a_km) / AU_KM
            de := math.abs(craft.orbit.e - target.orbit.e)
            di := math.abs(craft.orbit.i_rad - target.orbit.i_rad)
            if da_au <= 0.02 && de <= 0.03 && di <= 3.0 * DEG2RAD && dist_km <= 0.5 * AU_KM {
                return true
            }
        }
        return false
    }
    return true
}

@(private="file")
effective_contract_tier :: proc(u: ^Universe, c: Contract) -> Mission_Tier {
    if obj, found := universe_find_object(u, c.target_id); found {
        return classify_mission_tier(obj.orbit)
    }
    return c.tier
}

@(private="file")
object_display_tag :: proc(obj: Space_Object) -> string {
    if len(obj.designation) > 0 { return obj.designation }
    if len(obj.unid_code) > 0 { return obj.unid_code }
    return "TARGET"
}

@(private="file")
append_arc_contract :: proc(
    ag: ^Agency,
    used_targets: ^map[u64]bool,
    cat: Contract_Category,
    tier: Mission_Tier,
    client: string,
    title_owned: string,
    brief: string,
    target_id: u64,
    reward_usd: i64,
    baseline_pct := 0.0,
) {
    if ag.next_contract_id == 0 {
        ag.next_contract_id = 1
    }
    cid := ag.next_contract_id
    ag.next_contract_id += 1
    used_targets[target_id] = true
    append(&ag.contracts, Contract{
        id           = cid,
        category     = cat,
        tier         = tier,
        client       = strings.clone(client),
        title        = title_owned,
        brief        = strings.clone(brief),
        target_id    = target_id,
        baseline_pct = baseline_pct,
        reward_usd   = reward_usd,
    })
}

@(private="file")
find_and_add_tier_contract :: proc(
    u: ^Universe,
    ag: ^Agency,
    used_targets: ^map[u64]bool,
    want_tier: Mission_Tier,
) -> bool {
    best_idx := -1
    best_prio := -1
    best_cat := Contract_Category.Asteroid_Survey

    for obj, idx in u.objects {
        if !obj.alive || used_targets[obj.id] { continue }
        if obj.kind == .Player_Probe || obj.kind == .Space_Station { continue }
        if classify_mission_tier(obj.orbit) != want_tier { continue }

        prio := -1
        cat := Contract_Category.Asteroid_Survey

        switch want_tier {
        case .LEO_Hours:
            if obj.kind == .Space_Debris && obj.orbit.a_km < LEO_TUG_MAX_A_KM {
                prio = 100; cat = .Debris_Clearance
            } else if obj.kind == .Artificial_Satellite && obj.orbit.a_km < LEO_TUG_MAX_A_KM && obj.health_pct < 85.0 {
                prio = 90; cat = .Satellite_Servicing
            } else if obj.kind == .Unidentified_Object {
                prio = 70; cat = .UNID_Classification
            } else if obj.kind == .Space_Debris {
                prio = 60; cat = .Debris_Clearance
            } else if obj.kind == .Artificial_Satellite && obj.health_pct < 100.0 {
                prio = 50; cat = .Satellite_Servicing
            } else if obj.kind == .Derelict_Spacecraft {
                prio = 40; cat = .Rescue_Recovery
            }

        case .Cislunar_Days:
            if obj.kind == .Natural_Moon && obj.surface_mapped_pct < 100.0 {
                prio = 100; cat = .Moon_Mapping
            } else if obj.kind == .Artificial_Satellite && obj.health_pct < 85.0 {
                prio = 90; cat = .Satellite_Servicing
            } else if obj.kind == .Derelict_Spacecraft {
                prio = 75; cat = .Rescue_Recovery
            } else if obj.kind == .Asteroid {
                prio = 60; cat = .Asteroid_Survey
            } else if obj.kind == .Unidentified_Object {
                prio = 50; cat = .UNID_Classification
            }

        case .NEA_Weeks:
            if obj.kind == .Asteroid && obj.assay.platinum_ppm >= 60.0 {
                prio = 100; cat = .Asteroid_Survey
            } else if obj.kind == .Asteroid {
                prio = 85; cat = .Asteroid_Survey
            } else if obj.kind == .Unidentified_Object {
                prio = 70; cat = .UNID_Classification
            } else if obj.kind == .Comet && !obj.sample_collected {
                prio = 60; cat = .Comet_Sample
            }

        case .Interplanetary_Months:
            if obj.kind == .Asteroid && obj.assay.platinum_ppm >= 80.0 {
                prio = 100; cat = .Asteroid_Survey
            } else if obj.kind == .Natural_Moon && obj.surface_mapped_pct < 100.0 {
                prio = 90; cat = .Moon_Mapping
            } else if obj.kind == .Asteroid {
                prio = 80; cat = .Asteroid_Survey
            } else if obj.kind == .Comet && !obj.sample_collected {
                prio = 70; cat = .Comet_Sample
            } else if obj.kind == .Artificial_Satellite && obj.health_pct < 90.0 {
                prio = 60; cat = .Satellite_Servicing
            } else if obj.kind == .Unidentified_Object {
                prio = 50; cat = .UNID_Classification
            }

        case .Outer_System_Years:
            if obj.kind == .Natural_Moon && obj.surface_mapped_pct < 100.0 {
                prio = 90; cat = .Moon_Mapping
            } else if obj.kind == .Asteroid {
                prio = 75; cat = .Asteroid_Survey
            } else if obj.kind == .Comet && !obj.sample_collected {
                prio = 65; cat = .Comet_Sample
            }
        }

        if prio > best_prio {
            best_prio = prio
            best_idx = idx
            best_cat = cat
            if best_prio == 100 { break }
        }
    }

    if best_idx < 0 { return false }

    target := u.objects[best_idx]
    tag := object_display_tag(target)

    switch best_cat {
    case .Debris_Clearance:
        append_arc_contract(
            ag, used_targets, .Debris_Clearance, want_tier,
            "Orbital Traffic Authority",
            fmt.aprintf("CLEAR LEO HAZARD %s", tag),
            "Remove orbital debris fragment via agency craft or commercial LEO tug.",
            target.id, 420_000,
        )
    case .Satellite_Servicing:
        reward: i64 = want_tier == .LEO_Hours ? 680_000 : (want_tier == .Cislunar_Days ? 950_000 : 1_600_000)
        append_arc_contract(
            ag, used_targets, .Satellite_Servicing, want_tier,
            want_tier == .LEO_Hours ? "Aether SatCom Corp" : "Orbital Relay Authority",
            fmt.aprintf("SERVICE %s", tag),
            "Rendezvous in-zone and restore degraded station-keeping systems to 100%.",
            target.id, reward,
        )
    case .UNID_Classification:
        unid_tag := len(target.unid_code) > 0 ? target.unid_code : tag
        append_arc_contract(
            ag, used_targets, .UNID_Classification, want_tier,
            "Deep Space Surveillance Desk",
            fmt.aprintf("CLASSIFY %s", unid_tag),
            "Acquire multi-epoch astrometry and spectral classification.",
            target.id, want_tier == .LEO_Hours ? 520_000 : 890_000,
        )
    case .Moon_Mapping:
        append_arc_contract(
            ag, used_targets, .Moon_Mapping, want_tier,
            want_tier == .Cislunar_Days ? "Lunar Exploration Directorate" : "Planetary Exploration Office",
            fmt.aprintf("MAP %s SURFACE", tag),
            "Deploy radar mapping passes to expand surface coverage by at least 20%.",
            target.id, want_tier == .Cislunar_Days ? 1_100_000 : 1_850_000,
            target.surface_mapped_pct,
        )
    case .Rescue_Recovery:
        append_arc_contract(
            ag, used_targets, .Rescue_Recovery, want_tier,
            "Cislunar Recovery Consortium",
            fmt.aprintf("RECOVER %s", tag),
            "Rendezvous with derelict spacecraft, stabilize attitude, and restore systems.",
            target.id, 1_250_000,
        )
    case .Asteroid_Survey:
        reward: i64 = want_tier == .NEA_Weeks ? 1_450_000 : (want_tier == .Cislunar_Days ? 1_200_000 : 2_250_000)
        append_arc_contract(
            ag, used_targets, .Asteroid_Survey, want_tier,
            want_tier == .NEA_Weeks ? "Near-Earth Resource Office" : "Helios Metals Consortium",
            fmt.aprintf("ASSAY %s", tag),
            "Perform on-station spectral and mass-spectrometer reserve valuation.",
            target.id, reward,
        )
    case .Comet_Sample:
        append_arc_contract(
            ag, used_targets, .Comet_Sample, want_tier,
            "Planetary Science Directorate",
            fmt.aprintf("COMA SAMPLE %s", tag),
            "Intercept comet trajectory and capture volatile coma sample.",
            target.id, want_tier == .NEA_Weeks ? 1_550_000 : 2_100_000,
        )
    case .Relay_Deployment, .Planetary_Defense, .ISRU_Delivery:
        return false
    }

    return true
}
