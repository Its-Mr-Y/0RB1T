package sim

import "core:fmt"
import "core:math"
import "core:strings"

// =========================================================================
// SPACE AGENCY ECONOMY, MODULAR SPACECRAFT DESIGNER, CONTRACTS & RELAYS
// =========================================================================

Bus_Class :: enum {
    MicroSat_Bus,
    Explorer_Bus,
    DeepSpace_Bus,
    Mining_Rig_Bus,
    Station_Core_Bus,
}

Propulsion_Type :: enum {
    Hydrazine_RCS,      // Isp 230 s, cheap
    Biprop_Hypergolic,  // Isp 320 s, high thrust
    Hall_Ion_Drive,     // Isp 2800 s, deep-space efficiency
    Nuclear_Thermal,    // Isp 850 s, heavy interplanetary
}

Instrument_Flag :: enum {
    Optical_Imager,
    Synthetic_Radar,
    Mass_Spectrometer,
    Mining_Drill,
    Servicing_Arm,
    Sample_Capsule,
    Deep_Relay_Dish,
}

Instrument_Loadout :: bit_set[Instrument_Flag]

Launcher_Type :: enum {
    Small_LEO_Rocket,   // 1,200 kg to LEO, $1.4M
    Medium_GTO_Rocket,  // 5,500 kg to LEO, $3.2M
    Heavy_Interplanetary,// 18,000 kg to LEO, $6.8M
}

Spacecraft_Blueprint :: struct {
    name:           string,
    bus:            Bus_Class,
    propulsion:     Propulsion_Type,
    propellant_kg:  f64,
    instruments:    Instrument_Loadout,
    launcher:       Launcher_Type,
    autonomy:       Autonomy_Rules,
    // Extended engineering parameters (zero-defaulted cleanly):
    power_source:   Power_Source,
    heat_shield_kg: f64,
    rad_hardening:  f64, // 0.0 .. 0.90
    cryo_tank:      bool,
    cargo_cap_kg:   f64,
}

Blueprint_Metrics :: struct {
    dry_mass_kg:        f64,
    wet_mass_kg:        f64,
    isp_s:              f64,
    delta_v_ms:         f64,
    thrust_n:           f64,
    power_1au_w:        f64,
    base_cost_usd:      i64,
    relay_discount_pct: f64, // DSN ops/relay network efficiency savings
    dsn_ops_savings_usd: i64,
    final_cost_usd:     i64,
    max_payload_kg:     f64,
    fits_launcher:      bool,
}

Contract_Category :: enum {
    Debris_Clearance,
    Asteroid_Survey,
    Satellite_Servicing,
    Relay_Deployment,
    Comet_Sample,
    Moon_Mapping,
    UNID_Classification,
    Rescue_Recovery,
    Planetary_Defense,
    ISRU_Delivery,
}

Contract :: struct {
    id:           u64,
    category:     Contract_Category,
    tier:         Mission_Tier,
    client:       string,
    title:        string,
    brief:        string,
    target_id:    u64,
    baseline_pct: f64,
    reward_usd:   i64,
    accepted:     bool,
    completed:    bool,
}

Staff_Role :: enum {
    Flight_Dynamics,
    Deep_Space_Comms,
    Spectroscopy,
    Propulsion_Eng,
    Autonomy_AI,
}

Ground_Station :: struct {
    name:           string,
    longitude_deg:  f64,
    latitude_deg:   f64,
    dish_m:         f64,
    radar_range_km: f64,
}

Agency :: struct {
    id:                    string,
    name:                  string,
    funds_usd:             i64,
    daily_burn_usd:        i64,
    science_sold_usd:      i64,
    ore_revenue_usd:       i64,
    passive_revenue_usd:   i64,
    relay_toll_revenue_usd: i64,
    total_burn_paid_usd:   i64,
    deep_dishes_built:     int,
    shipyards_built:       int,
    asteroids_captured:    int,
    discoveries:           int,
    unsold_science_usd:    i64,
    staff:                 [Staff_Role]int,
    ground_stations:       [dynamic]Ground_Station,
    contracts:             [dynamic]Contract,
    next_contract_id:      u64,
}

agency_init :: proc(id, name: string, starting_funds: i64 = 12_000_000) -> Agency {
    ag := Agency{
        id               = strings.clone(id),
        name             = strings.clone(name),
        funds_usd        = starting_funds,
        daily_burn_usd   = 45_000,
        next_contract_id = 1,
        ground_stations  = make([dynamic]Ground_Station),
        contracts        = make([dynamic]Contract),
    }
    ag.staff[.Flight_Dynamics] = 2
    ag.staff[.Deep_Space_Comms] = 2
    ag.staff[.Spectroscopy] = 1
    ag.staff[.Propulsion_Eng] = 1
    ag.staff[.Autonomy_AI] = 1
    append(&ag.ground_stations, Ground_Station{
        name = strings.clone("P.O.S. Tracking Station Alpha"), longitude_deg = -116.8, latitude_deg = 35.4, dish_m = 34.0, radar_range_km = 50_000.0,
    })
    return ag
}

agency_destroy :: proc(ag: ^Agency) {
    delete(ag.id)
    delete(ag.name)
    for gs in ag.ground_stations { delete(gs.name) }
    delete(ag.ground_stations)
    for c in ag.contracts {
        delete(c.client)
        delete(c.title)
        delete(c.brief)
    }
    delete(ag.contracts)
}

// Finds the best geometrically relevant public or owned relay DSN ops savings for `target_body`!
// Relays no longer discount unrelated planets blindly: they must orbit `target_body` or act as a Sun-Earth L4/L5 / Earth-Moon L2 bridge.
best_relay_discount_pct :: proc(u: ^Universe, agency_id: string, target_body: Body_ID) -> (discount_pct: f64, provider_name: string) {
    for obj in u.objects {
        if !obj.alive || !obj.is_relay || obj.in_safe_mode || obj.rad_fault { continue }
        same_zone := obj.orbit.parent == target_body
        if !same_zone && target_body == .Earth && obj.orbit.parent == .Earth { same_zone = true }
        if !same_zone && target_body == .Moon && (obj.orbit.parent == .Moon || (obj.lagrange_point == .L2 && obj.lagrange_secondary == .Moon)) {
            same_zone = true
        }
        if !same_zone && target_body != .Earth && target_body != .Moon && is_l4_l5_conjunction_bridge(obj.lagrange_point, obj.lagrange_primary, obj.lagrange_secondary) {
            same_zone = true
        }
        if !same_zone { continue }
        eff := obj.relay_fee_discount_pct
        if obj.owner_agency == agency_id {
            eff = min(45.0, eff + 8.0)
        }
        if eff > discount_pct {
            discount_pct = eff
            provider_name = obj.designation
        }
    }
    return discount_pct, provider_name
}

// Another player deploying a public relay reduces everyone's deep-space DSN ops costs & bridges blackouts!
deploy_player_relay :: proc(
    u: ^Universe,
    owner_agency: string,
    designation: string,
    orbit: Kepler_Elements,
    discount_pct: f64,
    now_s: i64,
) -> u64 {
    id := u.next_obj_id
    u.next_obj_id += 1
    pwr_src := (orbit.parent == .Jupiter || orbit.parent == .Saturn) ? Power_Source.RTG_Nuclear : Power_Source.Solar_Array
    obj := Space_Object{
        id                     = id,
        designation            = strings.clone(designation),
        unid_code              = fmt.aprintf("UNID-%04d", id),
        kind                   = .Player_Probe,
        true_kind              = .Player_Probe,
        orbit                  = orbit,
        mass_kg                = 1_850.0,
        dry_mass_kg            = 1_450.0,
        propellant_kg          = 400.0,
        propellant_cap_kg      = 500.0,
        radius_m               = 6.5,
        albedo                 = 0.50,
        spectral               = .A_Artificial_Alloy,
        health_pct             = 100.0,
        owner_agency           = strings.clone(owner_agency),
        is_relay               = true,
        relay_fee_discount_pct = clamp(discount_pct, 5.0, 45.0),
        relay_range_km         = 1_200_000_000.0,
        relay_dish_m           = 7.5,
        relay_bandwidth_kbps   = 280.0,
        relay_toll_usd_per_mb  = 36.0,
        transponder_sig        = fmt.aprintf("PUB-RELAY-%04d", id),
        dv_budget_ms           = 1_200.0,
        propulsion             = .Hall_Ion_Drive,
        power_source           = pwr_src,
        power_w                = pwr_src == .RTG_Nuclear ? 950.0 : 4_800.0,
        battery_wh             = 640.0,
        battery_cap_wh         = 680.0,
        rad_hardening          = orbit.parent == .Jupiter ? 0.85 : 0.40,
        area_m2                = 26.0,
        cd                     = 2.2,
        instruments            = {.Deep_Relay_Dish, .Optical_Imager},
        autonomy_rules         = {.Auto_Low_Power_Safe_Mode, .Auto_Evade_Conjunction},
        autonomy_cfg           = default_autonomy_config(),
        alive                  = true,
    }
    append(&u.objects, obj)
    u.id_to_index[obj.id] = len(u.objects) - 1
    universe_push_event(u, now_s, .Player_Relay_Online, owner_agency, id,
        fmt.tprintf("%s brought relay %s online (%.0f%% DSN ops savings)", owner_agency, designation, obj.relay_fee_discount_pct),
        fmt.tprintf("Public RF relay active around %s (%.1fm dish, %.0f kbps).", SOLAR_BODIES[orbit.parent].name, obj.relay_dish_m, obj.relay_bandwidth_kbps))
    return id
}

evaluate_blueprint :: proc(u: ^Universe, agency_id: string, bp: Spacecraft_Blueprint, target_body := Body_ID.Earth) -> Blueprint_Metrics {
    bus_mass, bus_cost: f64
    switch bp.bus {
    case .MicroSat_Bus:     bus_mass = 180;  bus_cost = 450_000
    case .Explorer_Bus:     bus_mass = 620;  bus_cost = 1_150_000
    case .DeepSpace_Bus:    bus_mass = 1400; bus_cost = 2_400_000
    case .Mining_Rig_Bus:   bus_mass = 2600; bus_cost = 3_600_000
    case .Station_Core_Bus: bus_mass = 6500; bus_cost = 5_800_000
    }

    spec := propulsion_spec(bp.propulsion)
    isp := spec.isp_s
    eng_mass := spec.eng_mass_kg
    eng_cost := f64(spec.eng_cost_usd)

    // Power source mass, cost & nominal 1 AU electrical generation
    pwr_mass, pwr_cost, pwr_w: f64
    switch bp.power_source {
    case .Solar_Array:     pwr_mass = 0;   pwr_cost = 0;         pwr_w = 5_000.0
    case .RTG_Nuclear:     pwr_mass = 95;  pwr_cost = 1_100_000; pwr_w = 950.0
    case .Fission_Reactor: pwr_mass = 480; pwr_cost = 3_400_000; pwr_w = 12_000.0
    }

    shield_mass := clamp(bp.heat_shield_kg, 0.0, 2_500.0)
    shield_cost := shield_mass * 4_500.0
    rad_frac := clamp(bp.rad_hardening, 0.0, 0.90)
    rad_mass := rad_frac * 240.0
    rad_cost := rad_frac * 950_000.0

    inst_mass := 0.0
    inst_cost := 0.0
    if .Optical_Imager    in bp.instruments { inst_mass += 65;  inst_cost += 220_000 }
    if .Synthetic_Radar   in bp.instruments { inst_mass += 110; inst_cost += 340_000 }
    if .Mass_Spectrometer in bp.instruments { inst_mass += 55;  inst_cost += 280_000 }
    if .Mining_Drill      in bp.instruments { inst_mass += 420; inst_cost += 650_000 }
    if .Servicing_Arm     in bp.instruments { inst_mass += 180; inst_cost += 480_000 }
    if .Sample_Capsule    in bp.instruments { inst_mass += 130; inst_cost += 390_000 }
    if .Deep_Relay_Dish   in bp.instruments { inst_mass += 190; inst_cost += 540_000 }

    launch_cap, launch_cost: f64
    switch bp.launcher {
    case .Small_LEO_Rocket:     launch_cap = 1_200;  launch_cost = 1_400_000
    case .Medium_GTO_Rocket:    launch_cap = 5_500;  launch_cost = 3_200_000
    case .Heavy_Interplanetary: launch_cap = 18_000; launch_cost = 6_800_000
    }

    // Orbital Shipyard owned by this agency cuts rocket/fairing launch cost by 50%!
    has_shipyard := false
    for obj in u.objects {
        if obj.alive && obj.kind == .Space_Station && obj.owner_agency == agency_id && obj.modules.shipyard > 0 {
            has_shipyard = true
            break
        }
    }
    if has_shipyard { launch_cost *= 0.50 }

    // Deep-Space Network (DSN) operations & tracking lease allocation (scales with target regime!).
    // Relays save REAL ground-network DSN ops cost rather than discounting steel on Earth!
    dsn_ops_base: f64 = 250_000.0
    #partial switch target_body {
    case .Earth:   dsn_ops_base = 200_000.0
    case .Moon:    dsn_ops_base = 450_000.0
    case .Mars, .Venus, .Mercury: dsn_ops_base = 950_000.0
    case .Ceres, .Sun: dsn_ops_base = 1_250_000.0
    case:          dsn_ops_base = 1_900_000.0 // Jupiter, Saturn, outer system
    }

    dry := bus_mass + eng_mass + pwr_mass + shield_mass + rad_mass + inst_mass
    wet := dry + max(0.0, bp.propellant_kg)
    dv := tsiolkovsky_dv_ms(isp, wet, dry)
    hardware_cost := bus_cost + eng_cost + pwr_cost + shield_cost + rad_cost + inst_cost + launch_cost
    base_cost := i64(hardware_cost + dsn_ops_base)

    disc_pct, _ := best_relay_discount_pct(u, agency_id, target_body)
    dsn_savings := i64(dsn_ops_base * (disc_pct / 100.0))
    final_cost := max(i64(hardware_cost), base_cost - dsn_savings)

    return Blueprint_Metrics{
        dry_mass_kg         = dry,
        wet_mass_kg         = wet,
        isp_s               = isp,
        delta_v_ms          = dv,
        thrust_n            = spec.max_thrust_n,
        power_1au_w         = pwr_w,
        base_cost_usd       = base_cost,
        relay_discount_pct  = disc_pct,
        dsn_ops_savings_usd = dsn_savings,
        final_cost_usd      = final_cost,
        max_payload_kg      = launch_cap,
        fits_launcher       = wet <= launch_cap,
    }
}

// Launches a designed spacecraft into Earth LEO, deducting agency funds and adding it to the live Universe!
agency_launch_spacecraft :: proc(
    u: ^Universe,
    ag: ^Agency,
    bp: Spacecraft_Blueprint,
    target_body: Body_ID,
    now_s: i64,
) -> (probe_id: u64, metrics: Blueprint_Metrics, ok: bool, msg: string) {
    metrics = evaluate_blueprint(u, ag.id, bp, target_body)
    if !metrics.fits_launcher {
        return 0, metrics, false, fmt.tprintf("Overweight: %.0f kg exceeds launcher cap %.0f kg.", metrics.wet_mass_kg, metrics.max_payload_kg)
    }
    if ag.funds_usd < metrics.final_cost_usd {
        return 0, metrics, false, fmt.tprintf("Insufficient funds: need $%d, agency has $%d.", metrics.final_cost_usd, ag.funds_usd)
    }
    ag.funds_usd -= metrics.final_cost_usd

    id := u.next_obj_id
    u.next_obj_id += 1
    is_rel := .Deep_Relay_Dish in bp.instruments
    is_cryo := bp.cryo_tank || bp.propulsion == .Nuclear_Thermal
    cargo_cap := bp.cargo_cap_kg > 0.0 ? bp.cargo_cap_kg : (bp.bus == .Mining_Rig_Bus ? 6_000.0 : 500.0)
    rules := bp.autonomy
    if rules == {} {
        rules = {.Auto_Capture_Burn, .Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode}
    }
    launch_a_km := 7_050.0 // ~679 km safe operational LEO parking orbit
    if bp.bus == .Station_Core_Bus {
        launch_a_km = 6_850.0
    } else if is_rel {
        launch_a_km = 7_260.0 // ~889 km high-LEO relay shell (above heavy drag and below 1.15 Re Van Allen edge)
    }
    bus_area_m2 := 18.0
    switch bp.bus {
    case .MicroSat_Bus:     bus_area_m2 = 8.0
    case .Explorer_Bus:     bus_area_m2 = 18.0
    case .DeepSpace_Bus:    bus_area_m2 = 28.0
    case .Mining_Rig_Bus:   bus_area_m2 = 36.0
    case .Station_Core_Bus: bus_area_m2 = 450.0
    }
    launch_inc := 28.5 * DEG2RAD
    launch_lan := 0.3
    for existing in u.objects {
        if existing.alive && existing.kind == .Space_Station && existing.owner_agency == ag.id && existing.orbit.parent == .Earth {
            launch_inc = existing.orbit.i_rad
            launch_lan = existing.orbit.lan_rad
            break
        }
    }
    obj := Space_Object{
        id                     = id,
        designation            = strings.clone(len(bp.name) > 0 ? bp.name : fmt.tprintf("CRAFT-%03d", id)),
        unid_code              = fmt.aprintf("UNID-%04d", id),
        kind                   = bp.bus == .Station_Core_Bus ? .Space_Station : .Player_Probe,
        true_kind              = bp.bus == .Station_Core_Bus ? .Space_Station : .Player_Probe,
        orbit                  = Kepler_Elements{.Earth, launch_a_km, 0.002, launch_inc, launch_lan, 0.0, 0.0, now_s},
        mass_kg                = metrics.wet_mass_kg,
        dry_mass_kg            = metrics.dry_mass_kg,
        propellant_kg          = max(0.0, bp.propellant_kg),
        propellant_cap_kg      = max(500.0, bp.propellant_kg),
        cryo_propellant        = is_cryo,
        cargo_cap_kg           = cargo_cap,
        heat_shield_kg         = clamp(bp.heat_shield_kg, 0.0, 2_500.0),
        rad_hardening          = clamp(bp.rad_hardening, 0.0, 0.90),
        radius_m               = bp.bus == .Station_Core_Bus ? 24.0 : 4.2,
        area_m2                = bus_area_m2,
        cd                     = 2.2,
        albedo                 = 0.48,
        spectral               = .A_Artificial_Alloy,
        health_pct             = 100.0,
        owner_agency           = strings.clone(ag.id),
        is_relay               = is_rel,
        relay_fee_discount_pct = is_rel ? 24.0 : 0.0,
        relay_range_km         = is_rel ? 1_000_000_000.0 : 500_000.0,
        relay_dish_m           = is_rel ? 6.5 : 1.5,
        relay_bandwidth_kbps   = is_rel ? 240.0 : 45.0,
        relay_toll_usd_per_mb  = is_rel ? 38.0 : 0.0,
        transponder_sig        = fmt.aprintf("POS-%s-%04d", ag.id, id),
        dv_budget_ms           = metrics.delta_v_ms,
        propulsion             = bp.propulsion,
        power_source           = bp.power_source,
        power_w                = metrics.power_1au_w,
        battery_wh             = bp.bus == .Station_Core_Bus ? 3_500.0 : 480.0,
        battery_cap_wh         = bp.bus == .Station_Core_Bus ? 4_000.0 : 500.0,
        instruments            = bp.instruments,
        autonomy_rules         = rules,
        autonomy_cfg           = default_autonomy_config(),
        alive                  = true,
    }
    if obj.kind == .Space_Station {
        obj.modules = Station_Modules{hab = 1, solar_array = 1, comms_hub = 1, fuel_depot = 1, supply_pct = 100.0, propellant_depot_kg = 4_000.0}
    }
    append(&u.objects, obj)
    u.id_to_index[obj.id] = len(u.objects) - 1
    universe_set_knowledge(u, ag.id, Catalog_Entry{
        object_id = id, level = .Identified, sigma_km = 0.02, last_observed_s = now_s,
        observation_count = 1, catalogued = true, notes = "launched_by_agency",
    })
    return id, metrics, true, fmt.tprintf("Launched %s into LEO (dv %.0f m/s, cost $%d, DSN ops savings $%d).",
        obj.designation, metrics.delta_v_ms, metrics.final_cost_usd, metrics.dsn_ops_savings_usd)
}

// Dynamically generates government & commercial contracts based on real universe objects!
// Keeps up to 6 OPEN contracts active indefinitely across multi-thousand-hour campaigns.
agency_refresh_contracts :: proc(u: ^Universe, ag: ^Agency) {
    // Drop open non-debris contracts whose targets were destroyed/decayed so the 6-contract board never stalls.
    for i := len(ag.contracts) - 1; i >= 0; i -= 1 {
        c := ag.contracts[i]
        if !c.completed && c.category != .Debris_Clearance {
            tgt, found := universe_find_object(u, c.target_id)
            if !found || !tgt.alive {
                delete(c.client)
                delete(c.title)
                delete(c.brief)
                ordered_remove(&ag.contracts, i)
            }
        }
    }

    // Prune oldest completed contracts beyond 24 history entries so memory stays bounded over 10,000+ hours.
    completed_cnt := 0
    for c in ag.contracts {
        if c.completed { completed_cnt += 1 }
    }
    if completed_cnt > 24 {
        to_drop := completed_cnt - 24
        kept := make([dynamic]Contract, 0, len(ag.contracts))
        for c in ag.contracts {
            if c.completed && to_drop > 0 {
                delete(c.client)
                delete(c.title)
                delete(c.brief)
                to_drop -= 1
                continue
            }
            append(&kept, c)
        }
        delete(ag.contracts)
        ag.contracts = kept
    }

    open_cnt := 0
    has_cat: [Contract_Category]bool
    used_targets := make(map[u64]bool, context.temp_allocator)
    for c in ag.contracts {
        used_targets[c.target_id] = true
        if !c.completed {
            open_cnt += 1
            has_cat[c.category] = true
        }
    }
    // Guarantee layered timescale balance (fast LEO/Cislunar contracts alongside deeper missions) within the 6-contract cap!
    if open_cnt < 6 {
        _ = ensure_first_week_mission_arc(u, ag)
        // Re-tally open contracts and trim any excess beyond 6 if open_cnt was already near cap
        open_cnt = 0
        has_cat = {}
        clear(&used_targets)
        for c in ag.contracts {
            used_targets[c.target_id] = true
            if !c.completed {
                open_cnt += 1
                has_cat[c.category] = true
            }
        }
        for open_cnt > 6 && len(ag.contracts) > 0 {
            last := pop(&ag.contracts)
            delete(last.client)
            delete(last.title)
            delete(last.brief)
            open_cnt -= 1
        }
    }
    if open_cnt >= 6 { return }

    add_c :: proc(ag: ^Agency, open_cnt: ^int, has_cat: ^[Contract_Category]bool, used_targets: ^map[u64]bool, cat: Contract_Category, tier: Mission_Tier, client, title, brief: string, target_id: u64, reward: i64, baseline: f64 = 0.0) {
        if has_cat[cat] || open_cnt^ >= 6 { return }
        has_cat[cat] = true
        open_cnt^ += 1
        used_targets[target_id] = true
        cid := ag.next_contract_id
        ag.next_contract_id += 1
        append(&ag.contracts, Contract{
            id = cid, category = cat, tier = tier, client = strings.clone(client),
            title = strings.clone(title), brief = strings.clone(brief),
            target_id = target_id, baseline_pct = baseline, reward_usd = reward,
        })
    }

    for obj in u.objects {
        if !obj.alive || used_targets[obj.id] { continue }
        if open_cnt >= 6 { break }
        tier := classify_mission_tier(obj.orbit)
        if obj.kind == .Space_Debris && !has_cat[.Debris_Clearance] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .Debris_Clearance, tier, "Orbital Traffic Authority",
                fmt.tprintf("CLEAR HAZARD %s", obj.designation),
                "Catalogue and salvage LEO debris hazard before next conjunction.", obj.id, 420_000)
        } else if obj.kind == .Asteroid && obj.assay.platinum_ppm > 100.0 && !has_cat[.Asteroid_Survey] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .Asteroid_Survey, tier, "Helios Metals Consortium",
                fmt.tprintf("ASSAY METALLIC %s", obj.designation),
                "Deliver full mass-spectrometer assay for platinum-group reserve valuation.", obj.id, 1_150_000)
        } else if obj.kind == .Artificial_Satellite && obj.health_pct < 75.0 && !has_cat[.Satellite_Servicing] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .Satellite_Servicing, tier, "Aether SatCom Corp",
                fmt.tprintf("SERVICE %s", obj.designation),
                "Rendezvous and restore degraded station-keeping thrusters to 100%.", obj.id, 780_000)
        } else if obj.kind == .Unidentified_Object && !has_cat[.UNID_Classification] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .UNID_Classification, tier, "Deep Space Surveillance Desk",
                fmt.tprintf("CLASSIFY %s", obj.unid_code),
                "Obtain multi-epoch trajectory fit and spectral classification.", obj.id, 650_000)
        } else if obj.kind == .Comet && !obj.sample_collected && !has_cat[.Comet_Sample] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .Comet_Sample, tier, "Planetary Science Directorate",
                fmt.tprintf("COMA SAMPLE %s", obj.designation),
                "Predict perihelion window and collect volatile coma sample.", obj.id, 1_650_000)
        } else if obj.kind == .Natural_Moon && obj.surface_mapped_pct < 100.0 && !has_cat[.Moon_Mapping] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .Moon_Mapping, tier, "Jovian Exploration Office",
                fmt.tprintf("MAP %s SURFACE", obj.designation),
                "Increase orbital radar surface mapping coverage of target moon.", obj.id, 1_900_000, obj.surface_mapped_pct)
        }
    }
}

// Verifies whether a contract's real in-universe objective has actually been completed!
contract_is_fulfilled :: proc(u: ^Universe, ag: ^Agency, c: Contract) -> bool {
    obj, found := universe_find_object(u, c.target_id)
    switch c.category {
    case .Debris_Clearance:
        return !found || !obj.alive
    case .Asteroid_Survey:
        if !found || !obj.alive { return false }
        know := universe_get_knowledge(u, ag.id, c.target_id)
        return know.level >= .Spectral_Assayed
    case .Satellite_Servicing:
        return found && obj.alive && obj.health_pct >= 98.0
    case .UNID_Classification:
        return found && obj.alive && obj.kind != .Unidentified_Object
    case .Comet_Sample:
        return found && obj.alive && obj.sample_collected
    case .Moon_Mapping:
        return found && obj.alive && (obj.surface_mapped_pct >= min(100.0, c.baseline_pct + 20.0))
    case .Relay_Deployment:
        for o in u.objects {
            if o.alive && o.owner_agency == ag.id && o.is_relay { return true }
        }
        return false
    case .Rescue_Recovery:
        return found && obj.alive && !obj.in_safe_mode && !obj.rad_fault && obj.health_pct >= 75.0
    case .Planetary_Defense:
        return found && obj.alive && obj.orbit.a_km > 0.0 && (obj.orbit.e < 0.99)
    case .ISRU_Delivery:
        return found && obj.alive && obj.kind == .Space_Station && obj.modules.propellant_depot_kg >= 500.0
    }
    return false
}

// Claims contract payout ONLY when the real simulation objective is fulfilled.
agency_claim_contract :: proc(u: ^Universe, ag: ^Agency, idx: int, now_s: i64) -> (ok: bool, msg: string) {
    if idx < 0 || idx >= len(ag.contracts) { return false, "Invalid contract index." }
    c := &ag.contracts[idx]
    if c.completed { return false, "Contract already completed." }
    if !c.accepted {
        c.accepted = true
        return true, fmt.tprintf("Accepted contract #%d: %s.", c.id, c.title)
    }
    if !contract_is_fulfilled(u, ag, c^) {
        return false, fmt.tprintf("Objective incomplete for #%d (%s). Complete target #%d first.", c.id, c.title, c.target_id)
    }
    cid := c.id
    reward := c.reward_usd
    c.completed = true
    ag.funds_usd += reward
    universe_push_event(u, now_s, .Contract_Completed, ag.id, c.target_id,
        fmt.tprintf("Contract verified & paid: %s (+$%d)", c.title, reward), c.brief)
    agency_refresh_contracts(u, ag)
    return true, fmt.tprintf("Contract #%d verified and paid (+$%d).", cid, reward)
}

// Automatically bills daily agency/fleet/station upkeep and credits passive refinery & public relay toll revenue!
agency_advance_economy :: proc(u: ^Universe, ag: ^Agency, start_s, target_s: i64) -> (net_usd: i64, burn_usd: i64, passive_usd: i64) {
    if target_s <= start_s { return 0, 0, 0 }
    days := f64(target_s - start_s) / DAY_S
    owned_probes := 0
    owned_stations := 0
    refineries := 0
    public_relays := 0
    for obj in u.objects {
        if !obj.alive || obj.owner_agency != ag.id { continue }
        if obj.kind == .Player_Probe { owned_probes += 1 }
        if obj.kind == .Space_Station {
            owned_stations += 1
            if obj.modules.supply_pct > 10.0 { refineries += obj.modules.refinery }
        }
        if obj.is_relay { public_relays += 1 }
    }
    daily_cost := ag.daily_burn_usd + i64(owned_probes) * 15_000 + i64(owned_stations) * 45_000
    refinery_usd := i64(math.round(f64(i64(refineries) * 65_000) * days))
    relay_toll_usd := i64(math.round(f64(i64(public_relays) * 18_000) * days))
    burn_usd = i64(math.round(f64(daily_cost) * days))
    passive_usd = refinery_usd + relay_toll_usd
    net_usd = passive_usd - burn_usd
    ag.funds_usd += net_usd
    ag.total_burn_paid_usd += burn_usd
    ag.passive_revenue_usd += passive_usd
    ag.relay_toll_revenue_usd += relay_toll_usd
    return net_usd, burn_usd, passive_usd
}

// Late-game capital sink #1: 70 m Deep Space Ground Dish ($18M -> +25% science payout & deep-space sensitivity).
agency_build_deep_dish :: proc(ag: ^Agency, name: string, lon_deg: f64) -> (ok: bool, msg: string) {
    cost :: i64(18_000_000)
    if ag.funds_usd < cost { return false, "Need $18.0M to construct a 70m Deep Space Network dish." }
    ag.funds_usd -= cost
    ag.deep_dishes_built += 1
    ag.daily_burn_usd += 25_000
    append(&ag.ground_stations, Ground_Station{
        name = strings.clone(name), longitude_deg = lon_deg, dish_m = 70.0, radar_range_km = 500_000_000.0,
    })
    return true, fmt.tprintf("Commissioned 70m DSN dish %s (-$18M, +25%% science yield).", name)
}

// Late-game capital sink #2: Orbital Shipyard module ($28M -> cuts spacecraft launch costs by 50%!).
agency_build_shipyard :: proc(u: ^Universe, ag: ^Agency, stn_id: u64, now_s: i64) -> (ok: bool, msg: string) {
    cost :: i64(28_000_000)
    if ag.funds_usd < cost { return false, "Need $28.0M to install an Orbital Shipyard module." }
    stn, found := universe_find_object(u, stn_id)
    if !found || !stn.alive || stn.kind != .Space_Station || stn.owner_agency != ag.id {
        return false, "Select an agency-owned space station to install the Orbital Shipyard."
    }
    ag.funds_usd -= cost
    ag.shipyards_built += 1
    _ = act_supply_and_expand_station(u, ag.id, stn_id, "shipyard", now_s)
    universe_push_event(u, now_s, .Station_Expanded, ag.id, stn_id,
        fmt.tprintf("Orbital Shipyard commissioned at %s (-$28M)", stn.designation),
        "In-orbit assembly active: spacecraft rocket launch costs cut by 50%.")
    return true, fmt.tprintf("Installed Orbital Shipyard at %s (-$28M; rocket launch costs -50%%).", stn.designation)
}

// Late-game capital sink #3: Asteroid Capture Megaproject ($35M -> hauls surveyed NEA into high Earth orbit!).
agency_capture_asteroid :: proc(u: ^Universe, ag: ^Agency, ast_id: u64, now_s: i64) -> (ok: bool, msg: string) {
    cost :: i64(35_000_000)
    if ag.funds_usd < cost { return false, "Need $35.0M for an Asteroid Capture & Tow megaproject." }
    ast, found := universe_find_object(u, ast_id)
    if !found || !ast.alive || ast.kind != .Asteroid { return false, "Target must be an intact asteroid." }
    ag.funds_usd -= cost
    ag.asteroids_captured += 1
    ast.orbit = Kepler_Elements{.Earth, 185_000.0 + f64(ag.asteroids_captured) * 14_000.0, 0.04, 14.0 * DEG2RAD, 0.6, 0.0, 0.0, now_s}
    ast.ore_remaining_kg += 120_000.0
    universe_push_event(u, now_s, .Autonomous_Action, ag.id, ast_id,
        fmt.tprintf("Megaproject complete: %s captured into high Earth orbit (-$35M)", ast.designation),
        "Accessible metallic core stabilized in cislunar space for permanent refinery ops.")
    return true, fmt.tprintf("Captured %s into Earth orbit (-$35M, +120,000 kg ore access).", ast.designation)
}

staff_role_cap :: proc(role: Staff_Role) -> int {
    switch role {
    case .Flight_Dynamics:  return 6
    case .Deep_Space_Comms: return 6
    case .Spectroscopy:     return 7
    case .Propulsion_Eng:   return 7
    case .Autonomy_AI:      return 6
    }
    return 6
}

agency_hire_staff :: proc(ag: ^Agency, role: Staff_Role) -> bool {
    cost :: i64(250_000)
    if ag.staff[role] >= staff_role_cap(role) { return false }
    if ag.funds_usd < cost { return false }
    ag.funds_usd -= cost
    ag.staff[role] += 1
    ag.daily_burn_usd += 8_000
    return true
}

agency_sell_science :: proc(ag: ^Agency, amount_usd: i64) {
    if amount_usd <= 0 { return }
    bonus := 1.0 + f64(ag.deep_dishes_built) * 0.25
    final_amt := i64(f64(amount_usd) * bonus)
    ag.funds_usd += final_amt
    ag.science_sold_usd += final_amt
}

// v2: Queues calibrated assay science (scaled by Spectroscopy specialists) so science can only be brokered once per assay!
agency_queue_science :: proc(ag: ^Agency, base_usd: i64) -> i64 {
    if base_usd <= 0 { return 0 }
    spec_bonus := 1.0 + f64(min(7, max(0, ag.staff[.Spectroscopy]))) * 0.12
    dish_bonus := 1.0 + f64(ag.deep_dishes_built) * 0.25
    amt := i64(math.round(f64(base_usd) * spec_bonus * dish_bonus))
    ag.unsold_science_usd += amt
    return amt
}

agency_broker_science :: proc(ag: ^Agency) -> (sold_usd: i64, ok: bool, msg: string) {
    if ag.unsold_science_usd <= 0 {
        return 0, false, "No calibrated science packages queued. Complete a Spectral Assay first."
    }
    sold_usd = ag.unsold_science_usd
    ag.unsold_science_usd = 0
    ag.funds_usd += sold_usd
    ag.science_sold_usd += sold_usd
    return sold_usd, true, fmt.tprintf("Brokered calibrated science packages (+$%d).", sold_usd)
}

// v2: Paid Solar Array ($600k) and power-capped paid Ore Refinery ($1.5M) -- eliminates unlimited free refinery exploit.
agency_add_solar_array :: proc(u: ^Universe, ag: ^Agency, stn_id: u64, now_s: i64) -> (ok: bool, msg: string) {
    cost :: i64(600_000)
    if ag.funds_usd < cost { return false, "Need $600k to expand station solar power." }
    stn, found := universe_find_object(u, stn_id)
    if !found || !stn.alive || stn.kind != .Space_Station || stn.owner_agency != ag.id {
        return false, "No agency-owned station available."
    }
    ag.funds_usd -= cost
    stn.modules.solar_array += 1
    universe_push_event(u, now_s, .Station_Expanded, ag.id, stn_id,
        fmt.tprintf("Expanded solar array on %s (-$600k)", stn.designation),
        fmt.tprintf("Station power capacity now supports up to %d ore refineries.", stn.modules.solar_array))
    return true, fmt.tprintf("Added Solar Array #%d to %s (-$600k).", stn.modules.solar_array, stn.designation)
}

agency_add_refinery :: proc(u: ^Universe, ag: ^Agency, stn_id: u64, now_s: i64) -> (ok: bool, msg: string) {
    cost :: i64(1_500_000)
    stn, found := universe_find_object(u, stn_id)
    if !found || !stn.alive || stn.kind != .Space_Station || stn.owner_agency != ag.id {
        return false, "No agency-owned station available."
    }
    cap := max(1, stn.modules.solar_array)
    if stn.modules.refinery >= cap {
        return false, fmt.tprintf("%s power grid full (%d/%d refineries). Add a Solar Array ($600k) first.", stn.designation, stn.modules.refinery, cap)
    }
    if ag.funds_usd < cost { return false, "Need $1.50M to install an Ore Refinery module." }
    ag.funds_usd -= cost
    _ = act_supply_and_expand_station(u, ag.id, stn_id, "refinery", now_s)
    return true, fmt.tprintf("Installed Ore Refinery #%d on %s (-$1.50M · +$65k/day).", stn.modules.refinery, stn.designation)
}
