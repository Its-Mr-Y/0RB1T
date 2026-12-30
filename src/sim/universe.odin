package sim

import "core:fmt"
import "core:math"
import "core:strings"

Object_Kind :: enum {
    Artificial_Satellite, // Track, identify, intercept, service
    Asteroid,             // Discover, survey, mine, redirect
    Comet,                // Predict encounters, collect samples
    Space_Debris,         // Catalogue, salvage, avoid collisions
    Derelict_Spacecraft,  // Investigate, recover, repurpose
    Space_Station,        // Construct, supply, expand
    Unidentified_Object,  // Observe, calculate trajectories, classify
    Player_Probe,         // Track, communicate, cooperate
    Natural_Moon,         // Map, explore, establish infrastructure
}

Spectral_Class :: enum {
    Unknown,
    C_Carbonaceous,
    S_Silicaceous,
    M_Metallic,
    I_Icy_Cometary,
    A_Artificial_Alloy,
    X_Anomalous,
}

Derelict_State :: enum {
    None,
    Silent,
    Investigated,
    Recovered,
    Repurposed,
}

Knowledge_Level :: enum {
    Undetected,
    Unidentified_Track,
    Orbit_Determined,
    Identified,
    Spectral_Assayed,
}

Material_Assay :: struct {
    platinum_ppm:      f64,
    iron_pct:          f64,
    water_ice_pct:     f64,
    silicate_pct:      f64,
    rare_earth_ppm:    f64,
    salvage_value_usd: i64,
}

Station_Modules :: struct {
    hab:                 int,
    fuel_depot:          int,
    solar_array:         int,
    comms_hub:           int,
    refinery:            int,
    shipyard:            int,
    lab:                 int,
    supply_pct:          f64,
    propellant_depot_kg: f64, // Cracked LH2/LOX / water propellant available for refueling
    water_ice_stock_kg:  f64, // Raw water ice awaiting ISRU electrolysis
    ore_stock_kg:        f64, // Refined metallic ore buffer
}

Space_Object :: struct {
    id:                     u64,
    designation:            string,
    unid_code:              string,
    kind:                   Object_Kind,
    true_kind:              Object_Kind, // Underlying class for Unidentified_Object once classified!
    orbit:                  Kepler_Elements,
    mass_kg:                f64,
    radius_m:               f64,
    albedo:                 f64,
    spectral:               Spectral_Class,
    assay:                  Material_Assay,
    health_pct:             f64,
    owner_agency:           string,
    is_relay:               bool,
    relay_fee_discount_pct: f64, // Legacy/DSN ops savings pct
    relay_range_km:         f64,
    modules:                Station_Modules,
    moon_body:              Body_ID,
    surface_mapped_pct:     f64,
    infra_outposts:         int,
    derelict_state:         Derelict_State,
    sample_collected:       bool,
    mined_ore_kg:           f64,
    ore_remaining_kg:       f64,
    transponder_sig:        string,
    discovered_by:          string,
    discovered_at:          i64,
    dv_budget_ms:           f64,
    alive:                  bool,
    // Extended real-physics spacecraft & celestial state:
    propulsion:             Propulsion_Type,
    power_source:           Power_Source,
    power_w:                f64,
    battery_wh:             f64,
    battery_cap_wh:         f64,
    dry_mass_kg:            f64,
    propellant_kg:          f64,
    propellant_cap_kg:      f64,
    cryo_propellant:        bool,
    cargo_ore_kg:           f64,
    cargo_ice_kg:           f64,
    cargo_cap_kg:           f64,
    rad_hardening:          f64, // 0..1 shielding attenuation factor
    rad_dose_krad:          f64,
    rad_fault:              bool,
    heat_shield_kg:         f64,
    area_m2:                f64,
    cd:                     f64, // Drag coefficient (~2.2 spacecraft/debris)
    spin_period_s:          f64, // Rotation period in seconds (0 = attitude stabilized)
    is_tumbling:            bool,
    lagrange_point:         Lagrange_ID,
    lagrange_primary:       Body_ID,
    lagrange_secondary:     Body_ID,
    relay_bandwidth_kbps:   f64,
    relay_toll_usd_per_mb:  f64,
    relay_dish_m:           f64,
    instruments:            Instrument_Loadout,
    autonomy_rules:         Autonomy_Rules,
    autonomy_cfg:           Autonomy_Config,
    in_safe_mode:           bool,
}

Catalog_Entry :: struct {
    object_id:               u64,
    level:                   Knowledge_Level,
    sigma_km:                f64,
    along_track_sigma_km:    f64,
    cross_track_sigma_km:    f64,
    last_observed_s:         i64,
    observation_count:       int,
    triangulation_baselines: int,
    catalogued:              bool,
    notes:                   string,
}

Emergent_Event_Kind :: enum {
    Satellite_Collision,
    Platinum_Discovery,
    Player_Relay_Online,
    Gravity_Perturbation,
    Deep_Space_Arrival,
    Object_Discovered,
    Object_Classified,
    Autonomous_Action,
    Contract_Completed,
    Station_Expanded,
    Interstellar_Visitor,
    Conjunction_Alert,
    Command_Delivered,
    Financial_Report,
    Solar_Storm,
    Missed_Capture,
    Aerobraking_Event,
    Radiation_Fault,
    Propellant_Boiloff,
    Planetary_Defense,
    ISRU_Refuel,
    Relay_Blackout,
    Detumble_Complete,
    Triangulation_Lock,
}

Emergent_Event :: struct {
    seq:         u64,
    occurred_s:  i64,
    kind:        Emergent_Event_Kind,
    agency_id:   string,
    object_id:   u64,
    headline:    string,
    detail:      string,
}

Universe :: struct {
    seed:          u64,
    epoch_s:       i64,
    now_s:         i64,
    next_obj_id:   u64,
    next_event_seq: u64,
    objects:       [dynamic]Space_Object,
    // Fog-of-knowledge keyed by "<agency_id>:<object_id>"
    knowledge:     map[string]Catalog_Entry,
    events:        [dynamic]Emergent_Event,
}

object_kind_label :: proc(k: Object_Kind) -> string {
    switch k {
    case .Artificial_Satellite: return "SAT"
    case .Asteroid:             return "AST"
    case .Comet:                return "COM"
    case .Space_Debris:         return "DEB"
    case .Derelict_Spacecraft:  return "DER"
    case .Space_Station:        return "STN"
    case .Unidentified_Object:  return "UNID"
    case .Player_Probe:         return "PRB"
    case .Natural_Moon:         return "MOON"
    }
    return "UNK"
}

spectral_label :: proc(s: Spectral_Class) -> string {
    switch s {
    case .Unknown:            return "UNK"
    case .C_Carbonaceous:     return "C-Type (Carbonaceous)"
    case .S_Silicaceous:      return "S-Type (Silicaceous)"
    case .M_Metallic:         return "M-Type (Metallic / Pt-Group)"
    case .I_Icy_Cometary:     return "I-Type (Volatile Ice)"
    case .A_Artificial_Alloy: return "A-Type (Al-Ti Spacecraft Alloy)"
    case .X_Anomalous:        return "X-Type (High-Albedo Anomalous)"
    }
    return "UNK"
}

// Fast deterministic SplitMix64 PRNG so every universe seed is 100% reproducible.
Rng :: struct { state: u64 }

rng_next :: proc(r: ^Rng) -> u64 {
    r.state += 0x9e3779b97f4a7c15
    z := r.state
    z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
    z = (z ~ (z >> 27)) * 0x94d049bb133111eb
    return z ~ (z >> 31)
}

rng_f64 :: proc(r: ^Rng) -> f64 {
    return f64(rng_next(r) >> 11) * (1.0 / f64(u64(1) << 53))
}

rng_range :: proc(r: ^Rng, lo, hi: f64) -> f64 {
    return lo + (hi - lo) * rng_f64(r)
}

knowledge_key :: proc(agency_id: string, obj_id: u64, allocator := context.temp_allocator) -> string {
    return fmt.aprintf("%s:%d", agency_id, obj_id, allocator = allocator)
}

universe_destroy :: proc(u: ^Universe) {
    for obj in u.objects {
        delete(obj.designation)
        delete(obj.unid_code)
        delete(obj.owner_agency)
        delete(obj.transponder_sig)
        delete(obj.discovered_by)
    }
    delete(u.objects)
    for k, v in u.knowledge {
        delete(k)
        delete(v.notes)
    }
    delete(u.knowledge)
    for ev in u.events {
        delete(ev.agency_id)
        delete(ev.headline)
        delete(ev.detail)
    }
    delete(u.events)
}

universe_push_event :: proc(u: ^Universe, occurred_s: i64, kind: Emergent_Event_Kind, agency_id: string, object_id: u64, headline, detail: string) {
    u.next_event_seq += 1
    append(&u.events, Emergent_Event{
        seq        = u.next_event_seq,
        occurred_s = occurred_s,
        kind       = kind,
        agency_id  = strings.clone(agency_id),
        object_id  = object_id,
        headline   = strings.clone(headline),
        detail     = strings.clone(detail),
    })
}

universe_find_object :: proc(u: ^Universe, id: u64) -> (^Space_Object, bool) {
    for &obj in u.objects {
        if obj.id == id { return &obj, true }
    }
    return nil, false
}

universe_find_by_designation :: proc(u: ^Universe, name: string) -> (^Space_Object, bool) {
    for &obj in u.objects {
        if obj.designation == name || obj.unid_code == name {
            return &obj, true
        }
    }
    return nil, false
}

universe_set_knowledge :: proc(u: ^Universe, agency_id: string, entry: Catalog_Entry) {
    e := entry
    if e.along_track_sigma_km <= 0.0 && e.sigma_km > 0.0 {
        e.along_track_sigma_km = e.sigma_km * 0.92
        e.cross_track_sigma_km = e.sigma_km * 0.39
    }
    key_tmp := knowledge_key(agency_id, e.object_id, context.temp_allocator)
    if existing, ok := &u.knowledge[key_tmp]; ok {
        delete(existing.notes)
        existing^ = e
        existing.notes = strings.clone(e.notes)
        return
    }
    cloned_entry := e
    cloned_entry.notes = strings.clone(e.notes)
    u.knowledge[strings.clone(key_tmp)] = cloned_entry
}

universe_get_knowledge :: proc(u: ^Universe, agency_id: string, obj_id: u64) -> Catalog_Entry {
    key_tmp := knowledge_key(agency_id, obj_id, context.temp_allocator)
    if e, ok := u.knowledge[key_tmp]; ok {
        return e
    }
    return Catalog_Entry{object_id = obj_id, level = .Undetected, sigma_km = 1e6}
}

// Returns the fog-of-knowledge display name for an object as seen by `agency_id`.
// Undetected/Unidentified objects NEVER spoil their true designation!
universe_visible_name :: proc(u: ^Universe, agency_id: string, obj: Space_Object) -> string {
    if obj.kind == .Natural_Moon || obj.owner_agency == agency_id {
        return obj.designation
    }
    k := universe_get_knowledge(u, agency_id, obj.id)
    if k.level >= .Identified {
        return obj.designation
    }
    return obj.unid_code
}

// Deterministically seeds a Solar System with 1,540+ physically simulated objects across all 9 classes.
universe_seed :: proc(seed: u64, epoch_s: i64, default_agency := "AGENCY-01") -> Universe {
    u := Universe{
        seed        = seed,
        epoch_s     = epoch_s,
        now_s       = epoch_s,
        next_obj_id = 1,
        objects     = make([dynamic]Space_Object, 0, 2048),
        knowledge   = make(map[string]Catalog_Entry),
        events      = make([dynamic]Emergent_Event, 0, 128),
    }
    rng := Rng{state = seed == 0 ? 0x54454C454D455452 : seed}

    alloc_id :: proc(u: ^Universe) -> u64 {
        id := u.next_obj_id
        u.next_obj_id += 1
        return id
    }

    // 1. Natural Moons (9 major Solar System moons)
    moons := []Body_ID{.Moon, .Phobos, .Deimos, .Io, .Europa, .Ganymede, .Callisto, .Titan, .Enceladus}
    for mb in moons {
        b := SOLAR_BODIES[mb]
        id := alloc_id(&u)
        ice_pct := (mb == .Europa || mb == .Enceladus || mb == .Titan || mb == .Ganymede || mb == .Callisto) ? 62.0 : 4.5
        obj := Space_Object{
            id                 = id,
            designation        = strings.clone(b.name),
            unid_code          = fmt.aprintf("MOON-%04d", id),
            kind               = .Natural_Moon,
            true_kind          = .Natural_Moon,
            orbit              = b.orbit,
            mass_kg            = 1e20,
            radius_m           = b.radius_km * 1000.0,
            albedo             = mb == .Enceladus ? 0.81 : 0.14,
            spectral           = ice_pct > 20.0 ? .I_Icy_Cometary : .S_Silicaceous,
            assay              = Material_Assay{platinum_ppm = 4.0, iron_pct = 12.0, water_ice_pct = ice_pct, silicate_pct = 100.0 - ice_pct - 12.0, rare_earth_ppm = 18.0},
            health_pct         = 100.0,
            moon_body          = mb,
            surface_mapped_pct = mb == .Moon ? 35.0 : 5.0,
            alive              = true,
        }
        append(&u.objects, obj)
        universe_set_knowledge(&u, default_agency, Catalog_Entry{object_id = id, level = .Identified, sigma_km = 0.5, last_observed_s = epoch_s, observation_count = 1, catalogued = true, notes = "ephemeris_known"})
    }

    // 2. Artificial Satellites (220 across congested LEO shells, MEO, GEO, Lunar & Mars orbit)
    // Purely procedural orbits across realistic crowded altitude shells — zero hand-scripted crashes!
    leo_shells := [3]f64{6_920.0, 7_150.0, 7_580.0}
    for i in 0..<220 {
        id := alloc_id(&u)
        parent := Body_ID.Earth
        a_km: f64
        inc_rad: f64
        e: f64
        lan: f64
        argp: f64
        m0: f64
        owner := "CIV-SATCOM"
        is_relay := false
        disc := 0.0
        if i < 150 {
            // Crowded commercial/navigation/SSO LEO shells where conjunctions emerge organically
            shell := leo_shells[i % len(leo_shells)]
            a_km = shell + rng_range(&rng, -32.0, 32.0)
            e = rng_range(&rng, 0.0002, 0.012)
            inc_rad = (i % 4 == 0 ? rng_range(&rng, 96.5, 99.2) : rng_range(&rng, 42.0, 86.0)) * DEG2RAD
            lan = rng_range(&rng, 0.0, 2.0 * math.PI)
            argp = rng_range(&rng, 0.0, 2.0 * math.PI)
            m0 = rng_range(&rng, 0.0, 2.0 * math.PI)
            owner = i % 3 == 0 ? "GOV-NAVNET" : (i % 5 == 0 ? "COM-AETHER" : "COM-ORBITEL")
        } else if i < 195 {
            a_km = i < 170 ? rng_range(&rng, 20_100.0, 26_600.0) : 42_164.0
            e = rng_range(&rng, 0.0001, 0.004)
            inc_rad = rng_range(&rng, 0.05, 55.0) * DEG2RAD
            lan = rng_range(&rng, 0.0, 2.0 * math.PI)
            argp = rng_range(&rng, 0.0, 2.0 * math.PI)
            m0 = rng_range(&rng, 0.0, 2.0 * math.PI)
            is_relay = (i >= 175)
            disc = is_relay ? 12.0 : 0.0
            owner = is_relay ? "COOP-GEORELAY" : "COM-BROADCAST"
        } else {
            parent = i < 208 ? .Moon : .Mars
            a_km = parent == .Moon ? rng_range(&rng, 1_900.0, 4_500.0) : rng_range(&rng, 3_800.0, 12_000.0)
            e = rng_range(&rng, 0.001, 0.04)
            inc_rad = rng_range(&rng, 10.0, 88.0) * DEG2RAD
            lan = rng_range(&rng, 0.0, 2.0 * math.PI)
            argp = rng_range(&rng, 0.0, 2.0 * math.PI)
            m0 = rng_range(&rng, 0.0, 2.0 * math.PI)
            is_relay = true
            disc = 15.0
            owner = parent == .Moon ? "LUNA-COMMS" : "ARES-NET"
        }
        health := i % 11 == 0 ? rng_range(&rng, 35.0, 68.0) : rng_range(&rng, 82.0, 100.0)
        obj := Space_Object{
            id                     = id,
            designation            = fmt.aprintf("SAT-%04d", i + 1),
            unid_code              = fmt.aprintf("UNID-%04d", id),
            kind                   = .Artificial_Satellite,
            true_kind              = .Artificial_Satellite,
            orbit                  = Kepler_Elements{parent, a_km, e, inc_rad, lan, argp, m0, epoch_s},
            mass_kg                = rng_range(&rng, 320.0, 4_800.0),
            radius_m               = rng_range(&rng, 1.5, 9.0),
            albedo                 = 0.35,
            spectral               = .A_Artificial_Alloy,
            assay                  = Material_Assay{iron_pct = 15.0, salvage_value_usd = 240_000},
            health_pct             = health,
            owner_agency           = strings.clone(owner),
            is_relay               = is_relay,
            relay_fee_discount_pct = disc,
            relay_range_km         = is_relay ? 600_000.0 : 12_000.0,
            relay_dish_m           = is_relay ? 4.5 : 0.0,
            relay_bandwidth_kbps   = is_relay ? (parent == .Earth ? 420.0 : 260.0) : 0.0,
            relay_toll_usd_per_mb  = is_relay ? (parent == .Earth ? 24.0 : 32.0) : 0.0,
            transponder_sig        = fmt.aprintf("POS-XPDR-%04d", i + 1),
            alive                  = true,
        }
        append(&u.objects, obj)
        // Initial ground radar tracks Earth-orbit satellites as identified or UNID tracks.
        if parent == .Earth && i < 160 {
            universe_set_knowledge(&u, default_agency, Catalog_Entry{
                object_id = id, level = i < 120 ? .Identified : .Unidentified_Track,
                sigma_km = i < 120 ? 1.2 : 18.0, last_observed_s = epoch_s, observation_count = i < 120 ? 3 : 1,
                catalogued = i < 120, notes = "ground_radar",
            })
        }
    }

    // 3. Asteroids (650 procedural NEAs, Main Belt, and Jupiter Trojans — zero hand-rigged flybys or veins)
    for i in 0..<650 {
        id := alloc_id(&u)
        a_au: f64
        e: f64
        inc_deg: f64
        spec: Spectral_Class
        pt_ppm: f64
        ice_pct: f64
        fe_pct: f64
        if i < 95 {
            // Near-Earth & Mars-crossing Asteroids (NEAs — realistic low-to-moderate ecliptic inclinations)
            a_au = rng_range(&rng, 0.82, 1.52)
            e = rng_range(&rng, 0.04, 0.44)
            inc_deg = rng_range(&rng, 0.3, 12.0)
            r := rng_f64(&rng)
            spec = r < 0.14 ? .M_Metallic : (r < 0.52 ? .S_Silicaceous : .C_Carbonaceous)
            if spec == .M_Metallic {
                u_pt := rng_f64(&rng)
                pt_ppm = 35.0 + u_pt * u_pt * u_pt * 175.0
            } else {
                pt_ppm = rng_range(&rng, 1.0, 18.0)
            }
            ice_pct = spec == .C_Carbonaceous ? rng_range(&rng, 8.0, 24.0) : rng_range(&rng, 0.2, 3.0)
            fe_pct = spec == .M_Metallic ? rng_range(&rng, 58.0, 82.0) : rng_range(&rng, 10.0, 28.0)
        } else if i < 560 {
            // Main Asteroid Belt (2.1 - 3.3 AU) with skewed rare-metal distribution
            a_au = rng_range(&rng, 2.10, 3.32)
            e = rng_range(&rng, 0.02, 0.24)
            inc_deg = rng_range(&rng, 0.4, 18.0)
            r := rng_f64(&rng)
            spec = r < 0.12 ? .M_Metallic : (r < 0.45 ? .S_Silicaceous : .C_Carbonaceous)
            if spec == .M_Metallic {
                u_pt := rng_f64(&rng)
                pt_ppm = 40.0 + u_pt * u_pt * u_pt * 185.0
            } else {
                pt_ppm = rng_range(&rng, 0.5, 15.0)
            }
            ice_pct = spec == .C_Carbonaceous ? rng_range(&rng, 10.0, 28.0) : rng_range(&rng, 0.5, 4.0)
            fe_pct = spec == .M_Metallic ? rng_range(&rng, 60.0, 85.0) : rng_range(&rng, 8.0, 26.0)
        } else {
            // Jupiter Trojans placed authentically in Sun-Jupiter L4 (+60 deg) and L5 (-60 deg) stability zones!
            a_au = rng_range(&rng, 5.12, 5.29)
            e = rng_range(&rng, 0.02, 0.12)
            inc_deg = rng_range(&rng, 2.0, 24.0)
            spec = .C_Carbonaceous
            pt_ppm = rng_range(&rng, 2.0, 22.0)
            ice_pct = rng_range(&rng, 15.0, 35.0)
            fe_pct = rng_range(&rng, 8.0, 18.0)
        }
        m0 := rng_range(&rng, 0.0, 2.0 * math.PI)
        lan := rng_range(&rng, 0.0, 2.0 * math.PI)
        argp := rng_range(&rng, 0.0, 2.0 * math.PI)
        rad_m := rng_range(&rng, 45.0, 14_000.0)
        ast_orb := Kepler_Elements{.Sun, a_au * AU_KM, e, inc_deg * DEG2RAD, lan, argp, m0, epoch_s}
        ast_lp := Lagrange_ID.None
        ast_lpri := Body_ID.Sun
        ast_lsec := Body_ID.Sun
        if i >= 560 {
            ast_lp = (i % 2 == 0) ? Lagrange_ID.L4 : Lagrange_ID.L5
            ast_lpri = .Sun
            ast_lsec = .Jupiter
            troj := lagrange_object_orbit(.Sun, .Jupiter, ast_lp, epoch_s)
            // Libration spread (+/- 12 deg around Jupiter L4/L5)
            troj.a_km = a_au * AU_KM
            troj.e = e
            troj.i_rad = inc_deg * DEG2RAD
            troj.m0_rad = wrap_two_pi(troj.m0_rad + rng_range(&rng, -12.0, 12.0) * DEG2RAD)
            ast_orb = troj
        }
        spin_p, spin_tumb := default_object_spin(id, .Asteroid, rad_m, spec)
        obj := Space_Object{
            id                 = id,
            designation        = fmt.aprintf("AST-%04d", i + 1),
            unid_code          = fmt.aprintf("UNID-%04d", id),
            kind               = .Asteroid,
            true_kind          = .Asteroid,
            orbit              = ast_orb,
            mass_kg            = rad_m * rad_m * rad_m * 9.0,
            radius_m           = rad_m,
            albedo             = spec == .M_Metallic ? 0.22 : (spec == .S_Silicaceous ? 0.18 : 0.06),
            spectral           = spec,
            assay              = Material_Assay{
                platinum_ppm      = pt_ppm,
                iron_pct          = fe_pct,
                water_ice_pct     = ice_pct,
                silicate_pct      = max(0.0, 100.0 - fe_pct - ice_pct),
                rare_earth_ppm    = rng_range(&rng, 5.0, 110.0),
                salvage_value_usd = i64(pt_ppm * 8_500.0 + ice_pct * 4_000.0),
            },
            health_pct         = 100.0,
            ore_remaining_kg   = clamp(rad_m * 14.0, 12_000.0, 160_000.0),
            spin_period_s      = spin_p,
            is_tumbling        = spin_tumb,
            lagrange_point     = ast_lp,
            lagrange_primary   = ast_lpri,
            lagrange_secondary = ast_lsec,
            alive              = true,
        }
        append(&u.objects, obj)
        if i < 40 {
            universe_set_knowledge(&u, default_agency, Catalog_Entry{
                object_id = id, level = .Orbit_Determined, sigma_km = 420.0,
                last_observed_s = epoch_s, observation_count = 2, catalogued = true, notes = "survey_archive",
            })
        }
    }

    // 4. Comets (45 eccentric icy bodies crossing inner and outer Solar System)
    for i in 0..<45 {
        id := alloc_id(&u)
        a_au := rng_range(&rng, 2.8, 18.0)
        e := rng_range(&rng, 0.52, 0.92)
        c_rad := rng_range(&rng, 350.0, 6_500.0)
        c_spin, c_tumb := default_object_spin(id, .Comet, c_rad, .I_Icy_Cometary)
        obj := Space_Object{
            id            = id,
            designation   = fmt.aprintf("C/2026-P%02d", i + 1),
            unid_code     = fmt.aprintf("UNID-%04d", id),
            kind          = .Comet,
            true_kind     = .Comet,
            orbit         = Kepler_Elements{
                .Sun, a_au * AU_KM, e,
                rng_range(&rng, 4.0, 62.0) * DEG2RAD,
                rng_range(&rng, 0.0, 2.0 * math.PI),
                rng_range(&rng, 0.0, 2.0 * math.PI),
                rng_range(&rng, 0.0, 2.0 * math.PI),
                epoch_s,
            },
            mass_kg       = rng_range(&rng, 1e11, 8e13),
            radius_m      = c_rad,
            albedo        = 0.04,
            spectral      = .I_Icy_Cometary,
            assay         = Material_Assay{platinum_ppm = 2.0, iron_pct = 5.0, water_ice_pct = 72.0, silicate_pct = 23.0, rare_earth_ppm = 30.0, salvage_value_usd = 450_000},
            health_pct    = 100.0,
            spin_period_s = c_spin,
            is_tumbling   = c_tumb,
            alive         = true,
        }
        append(&u.objects, obj)
        if i < 8 {
            universe_set_knowledge(&u, default_agency, Catalog_Entry{
                object_id = id, level = .Identified, sigma_km = 1_200.0,
                last_observed_s = epoch_s, observation_count = 3, catalogued = true, notes = "ephemeris_comet",
            })
        }
    }

    // 5. Space Debris (450 tracked & untracked fragments in LEO/MEO/GEO)
    for i in 0..<450 {
        id := alloc_id(&u)
        a_km := i < 380 ? rng_range(&rng, 6_760.0, 8_400.0) : rng_range(&rng, 41_800.0, 42_600.0)
        d_rad := rng_range(&rng, 0.15, 3.2)
        d_spin, d_tumb := default_object_spin(id, .Space_Debris, d_rad, .A_Artificial_Alloy)
        obj := Space_Object{
            id            = id,
            designation   = fmt.aprintf("DEB-%04d", i + 1),
            unid_code     = fmt.aprintf("UNID-%04d", id),
            kind          = .Space_Debris,
            true_kind     = .Space_Debris,
            orbit         = Kepler_Elements{
                .Earth, a_km, rng_range(&rng, 0.0005, 0.06),
                rng_range(&rng, 5.0, 102.0) * DEG2RAD,
                rng_range(&rng, 0.0, 2.0 * math.PI),
                rng_range(&rng, 0.0, 2.0 * math.PI),
                rng_range(&rng, 0.0, 2.0 * math.PI),
                epoch_s,
            },
            mass_kg       = rng_range(&rng, 2.5, 950.0),
            radius_m      = d_rad,
            albedo        = 0.28,
            spectral      = .A_Artificial_Alloy,
            assay         = Material_Assay{iron_pct = 30.0, salvage_value_usd = i64(rng_range(&rng, 18_000.0, 185_000.0))},
            health_pct    = 10.0,
            area_m2       = math.PI * d_rad * d_rad,
            cd            = 2.2,
            spin_period_s = d_spin,
            is_tumbling   = d_tumb,
            alive         = true,
        }
        append(&u.objects, obj)
        if i < 90 {
            universe_set_knowledge(&u, default_agency, Catalog_Entry{
                object_id = id, level = .Identified, sigma_km = 3.5,
                last_observed_s = epoch_s, observation_count = 2, catalogued = true, notes = "debris_radar",
            })
        }
    }

    // 6. Derelict Spacecraft (35 abandoned probes/stages/hulls in graveyard, lunar & deep space)
    for i in 0..<35 {
        id := alloc_id(&u)
        parent := i < 15 ? Body_ID.Earth : (i < 24 ? Body_ID.Moon : Body_ID.Sun)
        a_km := parent == .Earth ? rng_range(&rng, 42_450.0, 44_200.0) :
                (parent == .Moon ? rng_range(&rng, 2_200.0, 9_000.0) : rng_range(&rng, 1.05, 3.1) * AU_KM)
        dr_rad := rng_range(&rng, 2.5, 11.0)
        dr_spin, dr_tumb := default_object_spin(id, .Derelict_Spacecraft, dr_rad, .A_Artificial_Alloy)
        obj := Space_Object{
            id              = id,
            designation     = fmt.aprintf("DER-POS-%03d", i + 1),
            unid_code       = fmt.aprintf("UNID-%04d", id),
            kind            = .Derelict_Spacecraft,
            true_kind       = .Derelict_Spacecraft,
            orbit           = Kepler_Elements{
                parent, a_km, rng_range(&rng, 0.005, 0.14),
                rng_range(&rng, 1.0, 35.0) * DEG2RAD,
                rng_range(&rng, 0.0, 2.0 * math.PI),
                rng_range(&rng, 0.0, 2.0 * math.PI),
                rng_range(&rng, 0.0, 2.0 * math.PI),
                epoch_s,
            },
            mass_kg         = rng_range(&rng, 650.0, 6_400.0),
            radius_m        = dr_rad,
            albedo          = 0.42,
            spectral        = .A_Artificial_Alloy,
            assay           = Material_Assay{platinum_ppm = 35.0, iron_pct = 20.0, rare_earth_ppm = 95.0, salvage_value_usd = i64(rng_range(&rng, 350_000.0, 1_450_000.0))},
            health_pct      = rng_range(&rng, 18.0, 52.0),
            derelict_state  = .Silent,
            transponder_sig = fmt.aprintf("DEAD-BCN-%03d // 17s ECHO", i + 1),
            area_m2         = math.PI * dr_rad * dr_rad * 0.5,
            cd              = 2.2,
            spin_period_s   = dr_spin,
            is_tumbling     = dr_tumb,
            alive           = true,
        }
        append(&u.objects, obj)
        if i < 6 {
            universe_set_knowledge(&u, default_agency, Catalog_Entry{
                object_id = id, level = .Unidentified_Track, sigma_km = 24.0,
                last_observed_s = epoch_s, observation_count = 1, notes = "weak_radar_return",
            })
        }
    }

    // 7. Space Stations (12 stations across LEO, Lunar Gateway, Mars, Belt, Jupiter)
    stn_specs := [12]struct{ name: string, parent: Body_ID, a_km: f64, owner: string }{
        {"STN-ORBITAL-1",    .Earth,   6_791.0,   default_agency},
        {"STN-HIGHPORT-GEO", .Earth,   42_164.0,  "CONSORTIUM-A"},
        {"STN-LUNA-GATE",    .Moon,    2_600.0,   "LUNA-AUTHORITY"},
        {"STN-PHOBOS-DEPOT", .Mars,    10_200.0,  "ARES-LOGISTICS"},
        {"STN-CERES-REFIN",  .Ceres,   1_200.0,   "BELT-SYNDICATE"},
        {"STN-EUROPA-RING",  .Jupiter, 690_000.0, "JOVIAN-SCI"},
        {"STN-TITAN-BASE",   .Saturn,  1_250_000.0,"SATURN-CORP"},
        {"STN-LEO-YARD-2",   .Earth,   6_920.0,   "POS-SHIPYARD"},
        {"STN-LEO-LAB-3",    .Earth,   7_040.0,   "SCI-COALITION"},
        {"STN-GEO-RELAY-HQ", .Earth,   42_164.0,  "RELAY-GUILD"},
        {"STN-LUNA-REFIN",   .Moon,    3_400.0,   "HELIUM-COOP"},
        {"STN-MARS-ORBITAL", .Mars,    6_200.0,   "RED-FRONTIER"},
    }
    for sp, i in stn_specs {
        id := alloc_id(&u)
        pwr_src := (sp.parent == .Jupiter || sp.parent == .Saturn) ? Power_Source.Fission_Reactor : Power_Source.Solar_Array
        obj := Space_Object{
            id                     = id,
            designation            = strings.clone(sp.name),
            unid_code              = fmt.aprintf("UNID-%04d", id),
            kind                   = .Space_Station,
            true_kind              = .Space_Station,
            orbit                  = Kepler_Elements{sp.parent, sp.a_km, 0.0008, 28.5 * DEG2RAD, f64(i) * 0.5, 0.0, f64(i) * 0.7, epoch_s},
            mass_kg                = 420_000.0,
            dry_mass_kg            = 400_000.0,
            radius_m               = 55.0,
            albedo                 = 0.55,
            spectral               = .A_Artificial_Alloy,
            health_pct             = 96.0,
            owner_agency           = strings.clone(sp.owner),
            is_relay               = true,
            relay_fee_discount_pct = 18.0,
            relay_range_km         = 2_500_000.0,
            relay_dish_m           = 8.0,
            relay_bandwidth_kbps   = 500.0,
            relay_toll_usd_per_mb  = 35.0,
            power_source           = pwr_src,
            power_w                = 24_000.0,
            battery_wh             = 4_800.0,
            battery_cap_wh         = 5_000.0,
            rad_hardening          = (sp.parent == .Jupiter) ? 0.88 : 0.45,
            area_m2                = 1_200.0,
            cd                     = 2.2,
            dv_budget_ms           = 450.0,
            autonomy_rules         = {.Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode},
            autonomy_cfg           = default_autonomy_config(),
            modules                = Station_Modules{
                hab = 2, fuel_depot = 1, solar_array = 2, comms_hub = 1, supply_pct = 78.0,
                propellant_depot_kg = 12_000.0, water_ice_stock_kg = 4_000.0,
            },
            alive                  = true,
        }
        append(&u.objects, obj)
        universe_set_knowledge(&u, default_agency, Catalog_Entry{
            object_id = id, level = .Identified, sigma_km = 0.2,
            last_observed_s = epoch_s, observation_count = 10, catalogued = true, notes = "station_transponder",
        })
    }

    // 8. Unidentified Objects (95 anomalous/untracked tracks waiting for observation, orbit fit & classification)
    for i in 0..<95 {
        id := alloc_id(&u)
        under := i % 3 == 0 ? Object_Kind.Asteroid : (i % 3 == 1 ? Object_Kind.Derelict_Spacecraft : Object_Kind.Artificial_Satellite)
        parent := under == .Asteroid ? Body_ID.Sun : Body_ID.Earth
        a_km := parent == .Sun ? rng_range(&rng, 0.92, 3.8) * AU_KM : rng_range(&rng, 7_400.0, 45_000.0)
        u_rad := rng_range(&rng, 3.0, 280.0)
        u_spin, u_tumb := default_object_spin(id, under, u_rad, .X_Anomalous)
        obj := Space_Object{
            id          = id,
            designation = fmt.aprintf("OBJ-%04d", id),
            unid_code   = fmt.aprintf("UNID-%04d", id),
            kind        = .Unidentified_Object,
            true_kind   = under,
            orbit       = Kepler_Elements{
                parent, a_km, rng_range(&rng, 0.02, 0.38),
                rng_range(&rng, 3.0, 48.0) * DEG2RAD,
                rng_range(&rng, 0.0, 2.0 * math.PI),
                rng_range(&rng, 0.0, 2.0 * math.PI),
                rng_range(&rng, 0.0, 2.0 * math.PI),
                epoch_s,
            },
            mass_kg         = rng_range(&rng, 800.0, 1e8),
            radius_m        = u_rad,
            albedo          = rng_range(&rng, 0.15, 0.72),
            spectral        = .X_Anomalous,
            assay           = Material_Assay{platinum_ppm = rng_range(&rng, 20.0, 130.0), rare_earth_ppm = 140.0, salvage_value_usd = 520_000},
            health_pct      = 100.0,
            transponder_sig = under == .Asteroid ? "" : fmt.aprintf("ANOM-RF-%04d", id),
            spin_period_s   = u_spin,
            is_tumbling     = u_tumb,
            alive           = true,
        }
        append(&u.objects, obj)
        if i < 20 {
            universe_set_knowledge(&u, default_agency, Catalog_Entry{
                object_id = id, level = .Unidentified_Track, sigma_km = 85.0,
                last_observed_s = epoch_s, observation_count = 1, notes = "unclassified_transient",
            })
        }
    }

    // 9. Player & Other-Agency Probes (24 active probes: 2 owned by default_agency + 22 rival/coop player probes!)
    for i in 0..<24 {
        id := alloc_id(&u)
        mine := i < 2
        owner := mine ? default_agency : fmt.tprintf("PLAYER-%02d", (i % 8) + 2)
        parent := i == 0 ? Body_ID.Earth : (i == 1 ? Body_ID.Sun : (i < 10 ? Body_ID.Earth : (i < 16 ? Body_ID.Mars : Body_ID.Jupiter)))
        a_km: f64
        #partial switch parent {
        case .Earth:
            rng_a := rng_range(&rng, 7_100.0, 38_000.0)
            a_km = i == 0 ? 6_980.0 : rng_a
        case .Mars:    a_km = rng_range(&rng, 4_200.0, 15_000.0)
        case .Jupiter: a_km = rng_range(&rng, 520_000.0, 1_950_000.0)
        case:          a_km = i == 1 ? 2.38 * AU_KM : rng_range(&rng, 1.1, 4.8) * AU_KM
        }
        is_rel := !mine && (i % 4 == 0)
        pwr_src := (parent == .Jupiter) ? Power_Source.RTG_Nuclear : Power_Source.Solar_Array
        prop_t := i == 1 ? Propulsion_Type.Hall_Ion_Drive : Propulsion_Type.Biprop_Hypergolic
        obj := Space_Object{
            id                     = id,
            designation            = i == 0 ? strings.clone("WREN-01") : (i == 1 ? strings.clone("PROSPECTOR-1") : fmt.aprintf("PRB-%02d", i + 1)),
            unid_code              = fmt.aprintf("UNID-%04d", id),
            kind                   = .Player_Probe,
            true_kind              = .Player_Probe,
            orbit                  = Kepler_Elements{parent, a_km, 0.02, 12.0 * DEG2RAD, f64(i) * 0.4, 0.0, f64(i) * 0.6, epoch_s},
            mass_kg                = 1_250.0,
            dry_mass_kg            = 750.0,
            propellant_kg          = 500.0,
            propellant_cap_kg      = 800.0,
            cargo_cap_kg           = i == 1 ? 3_500.0 : 400.0,
            radius_m               = 3.5,
            albedo                 = 0.45,
            spectral               = .A_Artificial_Alloy,
            health_pct             = 100.0,
            owner_agency           = strings.clone(owner),
            is_relay               = is_rel,
            relay_fee_discount_pct = is_rel ? 28.0 : 0.0,
            relay_range_km         = is_rel ? 900_000_000.0 : 250_000.0,
            relay_dish_m           = is_rel ? 5.0 : 1.8,
            relay_bandwidth_kbps   = is_rel ? 180.0 : 40.0,
            relay_toll_usd_per_mb  = is_rel ? 42.0 : 0.0,
            transponder_sig        = fmt.aprintf("AGENCY-PING-%02d", i + 1),
            dv_budget_ms           = mine ? 3_800.0 : 2_200.0,
            propulsion             = prop_t,
            power_source           = pwr_src,
            power_w                = pwr_src == .RTG_Nuclear ? 850.0 : 2_400.0,
            battery_wh             = 420.0,
            battery_cap_wh         = 450.0,
            rad_hardening          = parent == .Jupiter ? 0.85 : 0.35,
            area_m2                = 18.0,
            cd                     = 2.2,
            instruments            = i == 1 ? {.Optical_Imager, .Mass_Spectrometer, .Mining_Drill} : {.Optical_Imager, .Synthetic_Radar, .Servicing_Arm},
            autonomy_rules         = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode},
            autonomy_cfg           = default_autonomy_config(),
            alive                  = true,
        }
        append(&u.objects, obj)
        if mine || i < 12 {
            universe_set_knowledge(&u, default_agency, Catalog_Entry{
                object_id = id, level = .Identified, sigma_km = mine ? 0.05 : 4.5,
                last_observed_s = epoch_s, observation_count = mine ? 50 : 3, catalogued = true,
                notes = mine ? "owned_telemetry" : "public_transponder",
            })
        }
    }

    // 10. Iconic Cooperative Lagrange Halo Relays (Sun-Earth L4/L5 solar-conjunction bridges & Earth-Moon L2!)
    lag_specs := [3]struct{ name: string, pri, sec: Body_ID, pt: Lagrange_ID, owner: string }{
        {"RELAY-SE-L4", .Sun,   .Earth, .L4, "RELAY-GUILD"},
        {"RELAY-SE-L5", .Sun,   .Earth, .L5, "COOP-DEEPNET"},
        {"RELAY-EM-L2", .Earth, .Moon,  .L2, "LUNA-COMMS"},
    }
    for ls in lag_specs {
        id := alloc_id(&u)
        lorb := lagrange_object_orbit(ls.pri, ls.sec, ls.pt, epoch_s)
        obj := Space_Object{
            id                     = id,
            designation            = strings.clone(ls.name),
            unid_code              = fmt.aprintf("UNID-%04d", id),
            kind                   = .Player_Probe,
            true_kind              = .Player_Probe,
            orbit                  = lorb,
            mass_kg                = 2_400.0,
            dry_mass_kg            = 1_900.0,
            propellant_kg          = 500.0,
            propellant_cap_kg      = 600.0,
            radius_m               = 7.5,
            albedo                 = 0.52,
            spectral               = .A_Artificial_Alloy,
            health_pct             = 100.0,
            owner_agency           = strings.clone(ls.owner),
            is_relay               = true,
            relay_fee_discount_pct = 26.0,
            relay_range_km         = 1_500_000_000.0,
            relay_dish_m           = 8.5,
            relay_bandwidth_kbps   = 320.0,
            relay_toll_usd_per_mb  = 38.0,
            transponder_sig        = fmt.aprintf("LAG-RELAY-%04d", id),
            dv_budget_ms           = 1_600.0,
            propulsion             = .Hall_Ion_Drive,
            power_source           = .Solar_Array,
            power_w                = 6_000.0,
            battery_wh             = 900.0,
            battery_cap_wh         = 950.0,
            lagrange_point         = ls.pt,
            lagrange_primary       = ls.pri,
            lagrange_secondary     = ls.sec,
            instruments            = {.Deep_Relay_Dish, .Optical_Imager},
            autonomy_rules         = {.Auto_Low_Power_Safe_Mode, .Auto_Evade_Conjunction},
            autonomy_cfg           = default_autonomy_config(),
            alive                  = true,
        }
        append(&u.objects, obj)
        universe_set_knowledge(&u, default_agency, Catalog_Entry{
            object_id = id, level = .Identified, sigma_km = 1.5,
            last_observed_s = epoch_s, observation_count = 8, catalogued = true,
            notes = "lagrange_halo_relay",
        })
    }

    return u
}

// =========================================================================
// ALL 9 OBJECT INTERACTION VERBS (pure simulation rules, light-time aware)
// =========================================================================

Action_Result :: struct {
    ok:           bool,
    light_time_s: f64,
    reward_usd:   i64,
    dv_used_ms:   f64,
    summary:      string,
}

// 1. Track / Observe any object (refines sigma_km & along-track covariance, awards reacquisition & first-discovery bonuses!).
act_observe_object :: proc(u: ^Universe, agency_id: string, obj_id: u64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, obj_id)
    if !found || !obj.alive { return {ok = false, summary = "Object not found or no longer intact."} }

    earth_pos, _ := body_heliocentric_state(.Earth, now_s)
    obj_pos, _   := resolve_object_heliocentric_pos(obj^, now_s)
    lt := light_time_seconds(earth_pos, obj_pos)

    cur := universe_get_knowledge(u, agency_id, obj_id)
    reacq_bonus := cur.observation_count > 0 ? reacquisition_bounty_usd(cur) : i64(0)
    cur.observation_count += 1
    cur.last_observed_s = now_s
    cur.sigma_km = max(0.1, cur.sigma_km * 0.25)

    reward: i64 = 15_000 + reacq_bonus
    if cur.level == .Undetected {
        cur.level = .Unidentified_Track
        cur.sigma_km = 60.0
    } else if cur.level == .Unidentified_Track {
        cur.level = .Orbit_Determined
        cur.sigma_km = 8.0
        reward = 45_000 + reacq_bonus
    } else if cur.level == .Orbit_Determined {
        cur.level = .Identified
        cur.sigma_km = 1.0
        cur.catalogued = true
        reward = 85_000 + reacq_bonus
    }
    cur.along_track_sigma_km = cur.sigma_km * 0.92
    cur.cross_track_sigma_km = cur.sigma_km * 0.39

    if len(obj.discovered_by) == 0 && obj.kind != .Natural_Moon && obj.kind != .Space_Station {
        obj.discovered_by = strings.clone(agency_id)
        obj.discovered_at = now_s
        reward += 120_000
        universe_push_event(u, now_s, .Object_Discovered, agency_id, obj.id,
            fmt.tprintf("First discovery logged: %s", obj.unid_code),
            fmt.tprintf("%s established initial track (light-time %.1f s).", agency_id, lt))
    }

    universe_set_knowledge(u, agency_id, cur)
    return Action_Result{ok = true, light_time_s = lt, reward_usd = reward, summary = fmt.tprintf("Observation logged (%v, sigma %.2f km, light-time %.1f s).", cur.level, cur.sigma_km, lt)}
}

// Visibility-gated observation using optical apparent magnitude, solar glare exclusion, and 1/R^4 radar SNR!
act_observe_object_with_agency :: proc(u: ^Universe, ag: ^Agency, obj_id: u64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, obj_id)
    if !found || !obj.alive { return {ok = false, summary = "Object not found or no longer intact."} }
    vis := evaluate_observation_visibility(u, ag, obj^, now_s)
    if !vis.observable {
        return Action_Result{
            ok = false,
            summary = fmt.tprintf("Target obscured (%s; mag %.1f, elong %.1f deg, radar %.1f dB).",
                vis.reason, vis.apparent_mag, vis.solar_elongation_deg, vis.radar_snr_db),
        }
    }
    res := act_observe_object(u, ag.id, obj_id, now_s)
    if res.ok {
        cur := universe_get_knowledge(u, ag.id, obj_id)
        cur.sigma_km = max(0.08, cur.sigma_km * vis.sigma_reduction_factor)
        cur.along_track_sigma_km = cur.sigma_km * 0.92
        cur.cross_track_sigma_km = cur.sigma_km * 0.39
        universe_set_knowledge(u, ag.id, cur)
        res.summary = fmt.tprintf("[%v] %s (mag %.1f, elong %.0f deg)", vis.channel, res.summary, vis.apparent_mag, vis.solar_elongation_deg)
    }
    return res
}

// Classify an Unidentified_Object -> reveals true_kind and designation!
act_classify_unidentified :: proc(u: ^Universe, agency_id: string, obj_id: u64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, obj_id)
    if !found || !obj.alive { return {ok = false, summary = "Object not found."} }
    cur := universe_get_knowledge(u, agency_id, obj_id)
    if cur.observation_count < 2 {
        return {ok = false, summary = "Need at least 2 observations to determine trajectory before classification."}
    }
    if obj.kind == .Unidentified_Object {
        obj.kind = obj.true_kind
        if obj.kind == .Asteroid { obj.spectral = .M_Metallic }
        else { obj.spectral = .A_Artificial_Alloy }
    }
    cur.level = .Spectral_Assayed
    cur.catalogued = true
    cur.sigma_km = 0.5
    cur.along_track_sigma_km = 0.46
    cur.cross_track_sigma_km = 0.20
    cur.notes = "classified"
    universe_set_knowledge(u, agency_id, cur)
    universe_push_event(u, now_s, .Object_Classified, agency_id, obj.id,
        fmt.tprintf("%s classified as %s (%s)", obj.unid_code, object_kind_label(obj.kind), obj.designation),
        fmt.tprintf("Trajectory fit and spectral signature confirmed by %s.", agency_id))
    return Action_Result{ok = true, reward_usd = 175_000, summary = fmt.tprintf("Classified %s as %s.", obj.unid_code, obj.designation)}
}

// Artificial Satellite or Recoverable Probe: Service degraded/faulted craft (+health, clears radiation fault/safe mode).
act_service_satellite :: proc(u: ^Universe, agency_id: string, sat_id: u64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, sat_id)
    if !found || !obj.alive || (obj.kind != .Artificial_Satellite && obj.kind != .Player_Probe) {
        return {ok = false, summary = "Target is not an intact artificial satellite or recoverable probe."}
    }
    dv_extra := 0.0
    if obj.is_tumbling {
        spin := analyze_object_spin(obj^)
        dv_extra = spin.detumble_dv_ms
        obj.is_tumbling = false
        obj.spin_period_s = 0.0
    }
    delta := 100.0 - obj.health_pct
    obj.health_pct = 100.0
    obj.rad_fault = false
    obj.rad_dose_krad = 0.0
    obj.in_safe_mode = false
    if obj.battery_cap_wh > 0.0 { obj.battery_wh = obj.battery_cap_wh }
    pay := obj.kind == .Artificial_Satellite ? i64(180_000 + delta * 6_000.0) : i64(0)
    return Action_Result{ok = true, reward_usd = pay, dv_used_ms = 140.0 + dv_extra, summary = fmt.tprintf("Serviced %s to 100%% health & cleared faults (+$%d).", obj.designation, pay)}
}

// Asteroid: Survey spectral composition (flags unusually platinum-rich finds!), Mine ore, or Redirect orbit!
act_survey_asteroid :: proc(u: ^Universe, agency_id: string, ast_id: u64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, ast_id)
    if !found || !obj.alive || obj.kind != .Asteroid {
        return {ok = false, summary = "Target is not an asteroid."}
    }
    cur := universe_get_knowledge(u, agency_id, ast_id)
    cur.level = .Spectral_Assayed
    cur.catalogued = true
    cur.last_observed_s = now_s
    universe_set_knowledge(u, agency_id, cur)

    if obj.assay.platinum_ppm >= 100.0 {
        universe_push_event(u, now_s, .Platinum_Discovery, agency_id, obj.id,
            fmt.tprintf("Platinum-rich asteroid surveyed: %s (%.1f ppm Pt)", obj.designation, obj.assay.platinum_ppm),
            fmt.tprintf("Assay confirms M-type metallic body (%.1f%% Fe, %.1f ppm Pt).", obj.assay.iron_pct, obj.assay.platinum_ppm))
    }
    return Action_Result{
        ok = true,
        reward_usd = i64(90_000 + obj.assay.platinum_ppm * 1_500.0),
        summary = fmt.tprintf("Surveyed %s: %s, Pt %.1f ppm, H2O %.1f%%.", obj.designation, spectral_label(obj.spectral), obj.assay.platinum_ppm, obj.assay.water_ice_pct),
    }
}

// Returns true if the agency operates an active probe or station in the target's orbital zone.
agency_has_local_craft :: proc(u: ^Universe, agency_id: string, parent: Body_ID) -> bool {
    for obj in u.objects {
        if !obj.alive || obj.owner_agency != agency_id { continue }
        if obj.kind != .Player_Probe && obj.kind != .Space_Station { continue }
        if obj.orbit.parent == parent { return true }
    }
    return false
}

// Contractor dispatch fee when performing physical operations without an agency vehicle already on-station.
agency_dispatch_fee_usd :: proc(u: ^Universe, agency_id: string, parent: Body_ID) -> i64 {
    if agency_has_local_craft(u, agency_id, parent) { return 0 }
    #partial switch parent {
    case .Earth:   return 140_000
    case .Moon:    return 260_000
    case .Mars:    return 360_000
    case .Ceres:   return 480_000
    case .Sun:     return 520_000
    case:          return 650_000
    }
}

act_mine_asteroid :: proc(u: ^Universe, agency_id: string, ast_id: u64, hours: f64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, ast_id)
    if !found || !obj.alive || obj.kind != .Asteroid {
        return {ok = false, summary = "Target is not an asteroid."}
    }
    if obj.ore_remaining_kg <= 0.5 {
        return {ok = false, summary = fmt.tprintf("Accessible surface ore vein on %s is depleted.", obj.designation)}
    }
    // Check centrifugal shedding: fast rotators require polar anchoring (slight yield factor).
    spin := analyze_object_spin(obj^)
    anchor_mult := spin.equator_shedding ? 0.75 : 1.0
    want_kg := max(10.0, hours * 125.0 * anchor_mult)
    extracted_kg := min(want_kg, obj.ore_remaining_kg)
    obj.ore_remaining_kg -= extracted_kg
    obj.mined_ore_kg += extracted_kg
    // Balanced real-economy ore valuation (rich 185 ppm Pt vein yields ~$240/kg, depleted over multi-month ops)
    value := i64(extracted_kg * (14.0 + obj.assay.platinum_ppm * 1.2 + obj.assay.water_ice_pct * 1.8))
    anchor_note := spin.equator_shedding ? " [SPIN-POLE ANCHOR]" : ""
    return Action_Result{
        ok = true,
        reward_usd = value,
        summary = fmt.tprintf("Mined %.0f kg from %s%s (ore valuation $%d, %.0f kg remaining).",
            extracted_kg, obj.designation, anchor_note, value, obj.ore_remaining_kg),
    }
}

// Momentum-conserving physical planetary defense kinetic strike using an owned spacecraft impactor!
act_redirect_asteroid_physical :: proc(u: ^Universe, agency_id: string, impactor_id, ast_id: u64, rel_v_kms: f64, now_s: i64) -> Action_Result {
    dres := apply_kinetic_deflection(u, agency_id, impactor_id, ast_id, rel_v_kms, now_s)
    return Action_Result{
        ok         = dres.ok,
        dv_used_ms = dres.dv_applied_ms,
        summary    = dres.summary,
    }
}

// Mass-aware asteroid deflection (scales request by momentum physics; preserves legacy call signature).
act_redirect_asteroid :: proc(u: ^Universe, agency_id: string, ast_id: u64, dv_ms: f64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, ast_id)
    if !found || !obj.alive || obj.kind != .Asteroid {
        return {ok = false, summary = "Target is not an asteroid."}
    }
    pos, vel := kepler_to_state(obj.orbit, now_s)
    dir := v3_norm(vel)
    beta := ejecta_momentum_beta(obj.spectral)
    // Scale impulse physically by mass when huge while remaining bounded and measurable.
    mass_scale := clamp(1.0e8 / max(1.0e6, obj.mass_kg), 1.0e-4, 1.0)
    eff_dv := dv_ms * mass_scale * (beta / 2.5)
    if math.abs(eff_dv) < 1e-4 { eff_dv = dv_ms >= 0 ? 1e-4 : -1e-4 }
    new_vel := v3_add(vel, v3_scale(dir, eff_dv / 1000.0))
    old_a := obj.orbit.a_km
    obj.orbit = state_to_kepler(obj.orbit.parent, pos, new_vel, now_s)
    return Action_Result{
        ok = true,
        dv_used_ms = math.abs(eff_dv),
        summary = fmt.tprintf("Deflected %s (beta=%.1f, M=%.1e kg) by %+.4f m/s: a %.0f -> %.0f km.",
            obj.designation, beta, obj.mass_kg, eff_dv, old_a, obj.orbit.a_km),
    }
}

// Comet: Predict perihelion encounter & collect volatile sample.
act_predict_comet_encounter :: proc(u: ^Universe, comet_id: u64, now_s: i64) -> (peri_km: f64, time_to_peri_s: f64, ok: bool) {
    obj, found := universe_find_object(u, comet_id)
    if !found || !obj.alive || obj.kind != .Comet { return 0, 0, false }
    peri_km = kepler_periapsis_km(obj.orbit)
    p := kepler_period_s(obj.orbit)
    if p <= 0 { return peri_km, 0, true }
    n := 2.0 * math.PI / p
    M := wrap_two_pi(obj.orbit.m0_rad + n * f64(now_s - obj.orbit.epoch_s))
    time_to_peri_s = (2.0 * math.PI - M) / n
    return peri_km, time_to_peri_s, true
}

act_collect_comet_sample :: proc(u: ^Universe, agency_id: string, comet_id: u64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, comet_id)
    if !found || !obj.alive || obj.kind != .Comet { return {ok = false, summary = "Target is not a comet."} }
    obj.sample_collected = true
    return Action_Result{ok = true, reward_usd = 620_000, dv_used_ms = 420.0, summary = fmt.tprintf("Collected volatile coma sample from %s (+$620000 science value).", obj.designation)}
}

// Space Debris: Salvage fragment (removes orbital hazard & yields alloy salvage value).
act_salvage_debris :: proc(u: ^Universe, agency_id: string, deb_id: u64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, deb_id)
    if !found || !obj.alive || obj.kind != .Space_Debris { return {ok = false, summary = "Target is not active debris."} }
    obj.alive = false
    val := max(i64(25_000), obj.assay.salvage_value_usd)
    return Action_Result{ok = true, reward_usd = val, dv_used_ms = 65.0, summary = fmt.tprintf("Salvaged %s and cleared hazard (+$%d).", obj.designation, val)}
}

// Derelict Spacecraft: Investigate, Recover, or Repurpose into an active owned probe/relay!
act_investigate_derelict :: proc(u: ^Universe, agency_id: string, der_id: u64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, der_id)
    if !found || !obj.alive || obj.kind != .Derelict_Spacecraft { return {ok = false, summary = "Target is not a derelict."} }
    obj.derelict_state = .Investigated
    cur := universe_get_knowledge(u, agency_id, der_id)
    cur.level = .Spectral_Assayed
    cur.catalogued = true
    universe_set_knowledge(u, agency_id, cur)
    spin := analyze_object_spin(obj^)
    return Action_Result{ok = true, reward_usd = 140_000, summary = fmt.tprintf("Investigated %s: transponder [%s], hull %.0f%%, spin %.0fs%s.",
        obj.designation, obj.transponder_sig, obj.health_pct, spin.period_s, spin.is_tumbling ? " (TUMBLING)" : "")}
}

act_repurpose_derelict :: proc(u: ^Universe, agency_id: string, der_id: u64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, der_id)
    if !found || !obj.alive || obj.kind != .Derelict_Spacecraft { return {ok = false, summary = "Target is not a derelict."} }
    detumble_dv := 0.0
    if obj.is_tumbling {
        spin := analyze_object_spin(obj^)
        detumble_dv = spin.detumble_dv_ms
        obj.is_tumbling = false
        obj.spin_period_s = 0.0
    }
    obj.derelict_state = .Repurposed
    obj.kind = .Player_Probe
    delete(obj.owner_agency)
    obj.owner_agency = strings.clone(agency_id)
    obj.health_pct = 75.0
    obj.is_relay = true
    obj.relay_fee_discount_pct = 15.0
    obj.relay_range_km = 500_000_000.0
    obj.relay_dish_m = 4.5
    obj.relay_bandwidth_kbps = 140.0
    obj.relay_toll_usd_per_mb = 30.0
    obj.power_w = 1_800.0
    obj.battery_wh = 320.0
    obj.battery_cap_wh = 400.0
    obj.autonomy_rules = {.Auto_Low_Power_Safe_Mode, .Auto_Evade_Conjunction}
    obj.autonomy_cfg = default_autonomy_config()
    obj.in_safe_mode = false
    obj.rad_fault = false
    return Action_Result{ok = true, dv_used_ms = 180.0 + detumble_dv, summary = fmt.tprintf("Detumbled & repurposed derelict %s into active relay probe under %s.", obj.designation, agency_id)}
}

// Space Station: Construct new station, Supply consumables, Expand modules!
act_construct_station :: proc(u: ^Universe, agency_id, name: string, orbit: Kepler_Elements, now_s: i64) -> (u64, Action_Result) {
    id := u.next_obj_id
    u.next_obj_id += 1
    obj := Space_Object{
        id = id, designation = strings.clone(name), unid_code = fmt.aprintf("UNID-%04d", id),
        kind = .Space_Station, true_kind = .Space_Station, orbit = orbit,
        mass_kg = 180_000.0, dry_mass_kg = 170_000.0, radius_m = 32.0, albedo = 0.55, spectral = .A_Artificial_Alloy,
        health_pct = 100.0, owner_agency = strings.clone(agency_id),
        is_relay = true, relay_fee_discount_pct = 20.0, relay_range_km = 400_000_000.0,
        relay_dish_m = 6.5, relay_bandwidth_kbps = 360.0, relay_toll_usd_per_mb = 32.0,
        power_source = .Solar_Array, power_w = 18_000.0, battery_wh = 3_600.0, battery_cap_wh = 4_000.0,
        area_m2 = 850.0, cd = 2.2, dv_budget_ms = 400.0,
        autonomy_rules = {.Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode},
        autonomy_cfg = default_autonomy_config(),
        modules = Station_Modules{hab = 1, fuel_depot = 1, solar_array = 1, comms_hub = 1, supply_pct = 100.0, propellant_depot_kg = 6_000.0, water_ice_stock_kg = 2_000.0},
        alive = true,
    }
    append(&u.objects, obj)
    universe_set_knowledge(u, agency_id, Catalog_Entry{object_id = id, level = .Identified, sigma_km = 0.05, last_observed_s = now_s, observation_count = 1, catalogued = true, notes = "owned_station"})
    universe_push_event(u, now_s, .Station_Expanded, agency_id, id,
        fmt.tprintf("Orbital station constructed: %s", name),
        fmt.tprintf("%s deployed core hab + solar + comms array around %s.", agency_id, SOLAR_BODIES[orbit.parent].name))
    return id, Action_Result{ok = true, summary = fmt.tprintf("Constructed station %s (ID %d).", name, id)}
}

act_supply_and_expand_station :: proc(u: ^Universe, agency_id: string, stn_id: u64, add_module: string, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, stn_id)
    if !found || !obj.alive || obj.kind != .Space_Station { return {ok = false, summary = "Target is not a space station."} }
    obj.modules.supply_pct = 100.0
    switch add_module {
    case "hab":        obj.modules.hab += 1
    case "fuel_depot": obj.modules.fuel_depot += 1
    case "refinery":   obj.modules.refinery += 1
    case "shipyard":   obj.modules.shipyard += 1
    case "lab":        obj.modules.lab += 1
    case "comms_hub":  obj.modules.comms_hub += 1; obj.relay_fee_discount_pct = min(45.0, obj.relay_fee_discount_pct + 5.0)
    }
    obj.mass_kg += 45_000.0
    return Action_Result{ok = true, summary = fmt.tprintf("Supplied %s (100%%) and installed %s module.", obj.designation, add_module)}
}

// Other Players' Probes: Communicate (light-time aware) & Cooperate (relay/science share).
act_communicate_and_cooperate :: proc(u: ^Universe, agency_id: string, probe_id: u64, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, probe_id)
    if !found || !obj.alive || obj.kind != .Player_Probe { return {ok = false, summary = "Target is not a player probe."} }
    earth_p, _ := body_heliocentric_state(.Earth, now_s)
    probe_p, _ := kepler_heliocentric_state(obj.orbit, now_s)
    lt := light_time_seconds(earth_p, probe_p)
    return Action_Result{
        ok = true, light_time_s = lt, reward_usd = 40_000,
        summary = fmt.tprintf("Linked with %s (%s), 1-way light-time %.1f s. Shared telemetry & %.0f%% relay discount.", obj.designation, obj.owner_agency, lt, obj.relay_fee_discount_pct),
    }
}

// Natural Moons: Map surface, Explore, Establish orbital/surface infrastructure!
act_explore_and_build_moon :: proc(u: ^Universe, agency_id: string, moon_obj_id: u64, build_outpost: bool, now_s: i64) -> Action_Result {
    obj, found := universe_find_object(u, moon_obj_id)
    if !found || !obj.alive || obj.kind != .Natural_Moon { return {ok = false, summary = "Target is not a natural moon."} }
    obj.surface_mapped_pct = min(100.0, obj.surface_mapped_pct + 20.0)
    if build_outpost {
        obj.infra_outposts += 1
        obj.is_relay = true
        obj.relay_fee_discount_pct = min(40.0, f64(obj.infra_outposts) * 10.0)
    }
    return Action_Result{
        ok = true, reward_usd = build_outpost ? 0 : 110_000,
        summary = fmt.tprintf("%s mapped to %.0f%% (%d infrastructure outpost(s)).", obj.designation, obj.surface_mapped_pct, obj.infra_outposts),
    }
}
