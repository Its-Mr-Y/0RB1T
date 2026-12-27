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
    name:         string,
    bus:          Bus_Class,
    propulsion:   Propulsion_Type,
    propellant_kg: f64,
    instruments:  Instrument_Loadout,
    launcher:     Launcher_Type,
    autonomy:     Autonomy_Rules,
}

Blueprint_Metrics :: struct {
    dry_mass_kg:     f64,
    wet_mass_kg:     f64,
    isp_s:           f64,
    delta_v_ms:      f64,
    base_cost_usd:   i64,
    relay_discount_pct: f64,
    final_cost_usd:  i64,
    max_payload_kg:  f64,
    fits_launcher:   bool,
}

Contract_Category :: enum {
    Debris_Clearance,
    Asteroid_Survey,
    Satellite_Servicing,
    Relay_Deployment,
    Comet_Sample,
    Moon_Mapping,
    UNID_Classification,
}

Contract :: struct {
    id:           u64,
    category:     Contract_Category,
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
    name:         string,
    longitude_deg: f64,
    dish_m:       f64,
    radar_range_km: f64,
}

Agency :: struct {
    id:                   string,
    name:                 string,
    funds_usd:            i64,
    daily_burn_usd:       i64,
    science_sold_usd:     i64,
    ore_revenue_usd:      i64,
    passive_revenue_usd:  i64,
    total_burn_paid_usd:  i64,
    deep_dishes_built:    int,
    shipyards_built:      int,
    asteroids_captured:   int,
    discoveries:          int,
    staff:                [Staff_Role]int,
    ground_stations:      [dynamic]Ground_Station,
    contracts:            [dynamic]Contract,
    next_contract_id:     u64,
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
        name = strings.clone("P.O.S. Tracking Station Alpha"), longitude_deg = -116.8, dish_m = 34.0, radar_range_km = 50_000.0,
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

// Finds the best available public or owned relay network discount in the universe!
// Demonstrates: "Another player established a relay that makes your next mission substantially cheaper."
best_relay_discount_pct :: proc(u: ^Universe, agency_id: string, target_body: Body_ID) -> (discount_pct: f64, provider_name: string) {
    for obj in u.objects {
        if !obj.alive || !obj.is_relay { continue }
        same_zone := obj.orbit.parent == target_body || obj.orbit.parent == .Earth || obj.orbit.parent == .Sun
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

// Another player deploying a public relay reduces everyone's mission costs!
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
    obj := Space_Object{
        id                     = id,
        designation            = strings.clone(designation),
        unid_code              = fmt.aprintf("UNID-%04d", id),
        kind                   = .Player_Probe,
        true_kind              = .Player_Probe,
        orbit                  = orbit,
        mass_kg                = 1_850.0,
        radius_m               = 6.5,
        albedo                 = 0.50,
        spectral               = .A_Artificial_Alloy,
        health_pct             = 100.0,
        owner_agency           = strings.clone(owner_agency),
        is_relay               = true,
        relay_fee_discount_pct = clamp(discount_pct, 5.0, 45.0),
        relay_range_km         = 1_200_000_000.0,
        transponder_sig        = fmt.aprintf("PUB-RELAY-%04d", id),
        dv_budget_ms           = 1_200.0,
        alive                  = true,
    }
    append(&u.objects, obj)
    universe_push_event(u, now_s, .Player_Relay_Online, owner_agency, id,
        fmt.tprintf("%s brought relay %s online (%.0f%% mission cost savings)", owner_agency, designation, obj.relay_fee_discount_pct),
        fmt.tprintf("Public deep-space relay active around %s.", SOLAR_BODIES[orbit.parent].name))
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

    isp, eng_mass, eng_cost: f64
    switch bp.propulsion {
    case .Hydrazine_RCS:     isp = 230;  eng_mass = 45;  eng_cost = 180_000
    case .Biprop_Hypergolic: isp = 320;  eng_mass = 160; eng_cost = 520_000
    case .Hall_Ion_Drive:    isp = 2800; eng_mass = 210; eng_cost = 1_100_000
    case .Nuclear_Thermal:   isp = 850;  eng_mass = 780; eng_cost = 2_600_000
    }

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

    dry := bus_mass + eng_mass + inst_mass
    wet := dry + max(0.0, bp.propellant_kg)
    dv := tsiolkovsky_dv_ms(isp, wet, dry)
    base_cost := i64(bus_cost + eng_cost + inst_cost + launch_cost)

    disc_pct, _ := best_relay_discount_pct(u, agency_id, target_body)
    final_cost := i64(f64(base_cost) * (1.0 - disc_pct / 100.0))

    return Blueprint_Metrics{
        dry_mass_kg        = dry,
        wet_mass_kg        = wet,
        isp_s              = isp,
        delta_v_ms         = dv,
        base_cost_usd      = base_cost,
        relay_discount_pct = disc_pct,
        final_cost_usd     = final_cost,
        max_payload_kg     = launch_cap,
        fits_launcher      = wet <= launch_cap,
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
    obj := Space_Object{
        id                     = id,
        designation            = strings.clone(len(bp.name) > 0 ? bp.name : fmt.tprintf("CRAFT-%03d", id)),
        unid_code              = fmt.aprintf("UNID-%04d", id),
        kind                   = bp.bus == .Station_Core_Bus ? .Space_Station : .Player_Probe,
        true_kind              = bp.bus == .Station_Core_Bus ? .Space_Station : .Player_Probe,
        orbit                  = Kepler_Elements{.Earth, 6_820.0, 0.002, 28.5 * DEG2RAD, 0.3, 0.0, 0.0, now_s},
        mass_kg                = metrics.wet_mass_kg,
        radius_m               = bp.bus == .Station_Core_Bus ? 24.0 : 4.2,
        albedo                 = 0.48,
        spectral               = .A_Artificial_Alloy,
        health_pct             = 100.0,
        owner_agency           = strings.clone(ag.id),
        is_relay               = is_rel,
        relay_fee_discount_pct = is_rel ? 24.0 : 0.0,
        relay_range_km         = is_rel ? 1_000_000_000.0 : 500_000.0,
        transponder_sig        = fmt.aprintf("POS-%s-%04d", ag.id, id),
        dv_budget_ms           = metrics.delta_v_ms,
        alive                  = true,
    }
    if obj.kind == .Space_Station {
        obj.modules = Station_Modules{hab = 1, solar_array = 1, comms_hub = 1, supply_pct = 100.0}
    }
    append(&u.objects, obj)
    universe_set_knowledge(u, ag.id, Catalog_Entry{
        object_id = id, level = .Identified, sigma_km = 0.02, last_observed_s = now_s,
        observation_count = 1, catalogued = true, notes = "launched_by_agency",
    })
    return id, metrics, true, fmt.tprintf("Launched %s into LEO (dv %.0f m/s, cost $%d with %.0f%% relay discount).",
        obj.designation, metrics.delta_v_ms, metrics.final_cost_usd, metrics.relay_discount_pct)
}

// Dynamically generates government & commercial contracts based on real universe objects!
// Keeps up to 6 OPEN contracts active indefinitely across multi-thousand-hour campaigns.
agency_refresh_contracts :: proc(u: ^Universe, ag: ^Agency) {
    // Prune oldest completed contracts beyond 24 history entries so memory stays bounded over 5,000+ hours.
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
    if open_cnt >= 6 { return }

    add_c :: proc(ag: ^Agency, open_cnt: ^int, has_cat: ^[Contract_Category]bool, used_targets: ^map[u64]bool, cat: Contract_Category, client, title, brief: string, target_id: u64, reward: i64, baseline: f64 = 0.0) {
        if has_cat[cat] || open_cnt^ >= 6 { return }
        has_cat[cat] = true
        open_cnt^ += 1
        used_targets[target_id] = true
        cid := ag.next_contract_id
        ag.next_contract_id += 1
        append(&ag.contracts, Contract{
            id = cid, category = cat, client = strings.clone(client),
            title = strings.clone(title), brief = strings.clone(brief),
            target_id = target_id, baseline_pct = baseline, reward_usd = reward,
        })
    }

    for obj in u.objects {
        if !obj.alive || used_targets[obj.id] { continue }
        if open_cnt >= 6 { break }
        if obj.kind == .Space_Debris && !has_cat[.Debris_Clearance] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .Debris_Clearance, "Orbital Traffic Authority",
                fmt.tprintf("CLEAR HAZARD %s", obj.designation),
                "Catalogue and salvage LEO debris hazard before next conjunction.", obj.id, 420_000)
        } else if obj.kind == .Asteroid && obj.assay.platinum_ppm > 100.0 && !has_cat[.Asteroid_Survey] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .Asteroid_Survey, "Helios Metals Consortium",
                fmt.tprintf("ASSAY METALLIC %s", obj.designation),
                "Deliver full mass-spectrometer assay for platinum-group reserve valuation.", obj.id, 1_150_000)
        } else if obj.kind == .Artificial_Satellite && obj.health_pct < 75.0 && !has_cat[.Satellite_Servicing] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .Satellite_Servicing, "Aether SatCom Corp",
                fmt.tprintf("SERVICE %s", obj.designation),
                "Rendezvous and restore degraded station-keeping thrusters to 100%.", obj.id, 780_000)
        } else if obj.kind == .Unidentified_Object && !has_cat[.UNID_Classification] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .UNID_Classification, "Deep Space Surveillance Desk",
                fmt.tprintf("CLASSIFY %s", obj.unid_code),
                "Obtain multi-epoch trajectory fit and spectral classification.", obj.id, 650_000)
        } else if obj.kind == .Comet && !obj.sample_collected && !has_cat[.Comet_Sample] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .Comet_Sample, "Planetary Science Directorate",
                fmt.tprintf("COMA SAMPLE %s", obj.designation),
                "Predict perihelion window and collect volatile coma sample.", obj.id, 1_650_000)
        } else if obj.kind == .Natural_Moon && obj.surface_mapped_pct < 100.0 && !has_cat[.Moon_Mapping] {
            add_c(ag, &open_cnt, &has_cat, &used_targets, .Moon_Mapping, "Jovian Exploration Office",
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
    c.completed = true
    ag.funds_usd += c.reward_usd
    universe_push_event(u, now_s, .Contract_Completed, ag.id, c.target_id,
        fmt.tprintf("Contract verified & paid: %s (+$%d)", c.title, c.reward_usd), c.brief)
    agency_refresh_contracts(u, ag)
    return true, fmt.tprintf("Contract #%d verified and paid (+$%d).", c.id, c.reward_usd)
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
    daily_income := i64(refineries) * 65_000 + i64(public_relays) * 18_000
    burn_usd = i64(math.round(f64(daily_cost) * days))
    passive_usd = i64(math.round(f64(daily_income) * days))
    net_usd = passive_usd - burn_usd
    ag.funds_usd += net_usd
    ag.total_burn_paid_usd += burn_usd
    ag.passive_revenue_usd += passive_usd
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

agency_hire_staff :: proc(ag: ^Agency, role: Staff_Role) -> bool {
    cost :: i64(250_000)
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
