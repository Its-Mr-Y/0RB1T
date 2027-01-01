package orbit

import "core:fmt"
import "core:math"
import "core:os"
import "core:testing"
import "core:time"
import "host"
import "sim"

@(test)
soak_5000_hours_of_playtime :: proc(t: ^testing.T) {
    t0 := time.now()

    db_path := "test_0rb1t_5000h.db"
    bak_path := "test_0rb1t_5000h.bak.db"
    res_path := "test_0rb1t_5000h_restored.db"
    cleanup_db(db_path)
    cleanup_db(bak_path)
    cleanup_db(res_path)
    defer cleanup_db(db_path)
    defer cleanup_db(bak_path)
    defer cleanup_db(res_path)

    u := sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    es := sim.emergent_init()
    defer sim.emergent_destroy(&es)
    ag := sim.agency_init("POS-ALPHA", "Meridian Orbital Dynamics", 18_000_000)
    defer sim.agency_destroy(&ag)

    sim.agency_refresh_contracts(&u, &ag)

    total_hours :: 5000
    session_step_h :: 8 // 625 continuous 8-hour play/offline cycles = 5,000 hours (208.33 days)
    sessions := 0

    unids_classified := 0
    asteroids_surveyed := 0
    ore_extractions := 0
    veins_depleted := 0
    sats_serviced := 0
    debris_salvaged := 0
    derelicts_repurposed := 0
    comets_sampled := 0
    moons_developed := 0
    stations_built := 0
    stations_expanded := 0
    crafts_launched := 0
    transfers_scheduled := 0
    contracts_completed := 0
    contracts_rejected_incomplete := 0
    staff_hired := 0
    partner_relays := 0
    asteroids_redirected := 0
    coop_links := 0
    dispatch_fees_paid: i64 = 0
    nan_or_inf_errors := 0
    min_funds := ag.funds_usd
    max_funds := ag.funds_usd
    contract_starved_sessions := 0
    delayed_cmds_sent := 0

    check_all_orbits :: proc(u: ^sim.Universe) -> int {
        bad := 0
        for obj in u.objects {
            if !obj.alive { continue }
            el := obj.orbit
            if math.is_nan(el.a_km) || math.is_inf(el.a_km, 0) ||
               math.is_nan(el.e) || math.is_inf(el.e, 0) || el.e < 0.0 ||
               math.is_nan(el.i_rad) || math.is_inf(el.i_rad, 0) ||
               math.is_nan(el.m0_rad) || math.is_inf(el.m0_rad, 0) {
                bad += 1
                continue
            }
            p, v := sim.kepler_heliocentric_state(el, u.now_s)
            if math.is_nan(p.x) || math.is_nan(p.y) || math.is_nan(p.z) ||
               math.is_nan(v.x) || math.is_nan(v.y) || math.is_nan(v.z) ||
               math.is_inf(p.x, 0) || math.is_inf(v.x, 0) {
                bad += 1
            }
        }
        return bad
    }

    // Verify premature contract claim is REJECTED before objective is fulfilled!
    if len(ag.contracts) > 0 {
        ag.contracts[0].accepted = true
        ok_premature, _ := sim.agency_claim_contract(&u, &ag, 0, u.now_s)
        if !ok_premature { contracts_rejected_incomplete += 1 }
    }

    // Send a real speed-of-light delayed command to an agency Main Belt scout (~23 min 1-way LT)!
    prosp := spawn_test_probe(&u, ag.id, "BELT-SCOUT-1", .Sun, 2.38 * sim.AU_KM, u.now_s)
    {
        _, lt_s, imm, _ := sim.queue_probe_command(&u, &es, ag.id, prosp.id, .Toggle_Relay, 0, .Sun, 0, 0, 0, u.now_s)
        testing.expect(t, !imm && lt_s > 60.0)
        delayed_cmds_sent += 1
    }

    for hour := session_step_h; hour <= total_hours; hour += session_step_h {
        sessions += 1
        prev_s := u.now_s
        target_s := sim.SOLAR_EPOCH + i64(hour) * 3600
        sim.universe_advance(&u, &es, target_s, ag.id)
        _, _, _ = sim.agency_advance_economy(&u, &ag, prev_s, target_s)

        // 1. Actively work on accepted contracts by fulfilling their REAL in-universe objectives!
        sim.agency_refresh_contracts(&u, &ag)
        open_c := 0
        for &c, idx in ag.contracts {
            if c.completed { continue }
            open_c += 1
            if !c.accepted { c.accepted = true }
            // Fulfill one contract objective every 10th session using real orbital actions
            if sessions % 10 == 0 && !sim.contract_is_fulfilled(&u, &ag, c) {
                if tgt, ok_t := sim.universe_find_object(&u, c.target_id); ok_t && tgt.alive {
                    fee := sim.agency_dispatch_fee_usd(&u, ag.id, tgt.orbit.parent)
                    if ag.funds_usd >= fee {
                        ag.funds_usd -= fee
                        dispatch_fees_paid += fee
                        #partial switch c.category {
                        case .Debris_Clearance:
                            r := sim.act_salvage_debris(&u, ag.id, tgt.id, u.now_s)
                            if r.ok { ag.funds_usd += r.reward_usd; debris_salvaged += 1 }
                        case .Asteroid_Survey:
                            r := sim.act_survey_asteroid(&u, ag.id, tgt.id, u.now_s)
                            if r.ok { sim.agency_sell_science(&ag, r.reward_usd); asteroids_surveyed += 1 }
                        case .Satellite_Servicing:
                            r := sim.act_service_satellite(&u, ag.id, tgt.id, u.now_s)
                            if r.ok { ag.funds_usd += r.reward_usd; sats_serviced += 1 }
                        case .UNID_Classification:
                            _ = sim.act_observe_object(&u, ag.id, tgt.id, u.now_s)
                            _ = sim.act_observe_object(&u, ag.id, tgt.id, u.now_s)
                            r := sim.act_classify_unidentified(&u, ag.id, tgt.id, u.now_s)
                            if r.ok { sim.agency_sell_science(&ag, r.reward_usd); unids_classified += 1 }
                        case .Comet_Sample:
                            r := sim.act_collect_comet_sample(&u, ag.id, tgt.id, u.now_s)
                            if r.ok { sim.agency_sell_science(&ag, r.reward_usd); comets_sampled += 1 }
                        case .Moon_Mapping:
                            r := sim.act_explore_and_build_moon(&u, ag.id, tgt.id, true, u.now_s)
                            if r.ok { moons_developed += 1 }
                        }
                    }
                }
            }
            if sim.contract_is_fulfilled(&u, &ag, c) {
                if ok_cl, _ := sim.agency_claim_contract(&u, &ag, idx, u.now_s); ok_cl {
                    contracts_completed += 1
                    break
                }
            }
        }
        if open_c == 0 { contract_starved_sessions += 1 }

        // 2. Ongoing exploration & mining (with finite asteroid veins & proximity dispatch fees!)
        if sessions % 4 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Unidentified_Object {
                    r1 := sim.act_observe_object(&u, ag.id, obj.id, u.now_s)
                    if r1.ok { sim.agency_sell_science(&ag, r1.reward_usd) }
                    r2 := sim.act_observe_object(&u, ag.id, obj.id, u.now_s)
                    if r2.ok { sim.agency_sell_science(&ag, r2.reward_usd) }
                    rc := sim.act_classify_unidentified(&u, ag.id, obj.id, u.now_s)
                    if rc.ok { sim.agency_sell_science(&ag, rc.reward_usd); unids_classified += 1 }
                    break
                }
            }
        }
        if sessions % 5 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Asteroid && obj.assay.platinum_ppm >= 100.0 && obj.ore_remaining_kg > 0.0 {
                    fee := sim.agency_dispatch_fee_usd(&u, ag.id, obj.orbit.parent)
                    if ag.funds_usd >= fee {
                        ag.funds_usd -= fee
                        dispatch_fees_paid += fee
                        rm := sim.act_mine_asteroid(&u, ag.id, obj.id, 24.0, u.now_s)
                        if rm.ok {
                            ag.funds_usd += rm.reward_usd
                            ag.ore_revenue_usd += rm.reward_usd
                            ore_extractions += 1
                            if obj.ore_remaining_kg <= 0.5 { veins_depleted += 1 }
                        }
                    }
                    break
                }
            }
        }
        if sessions % 6 == 1 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Space_Debris {
                    fee := sim.agency_dispatch_fee_usd(&u, ag.id, obj.orbit.parent)
                    if ag.funds_usd >= fee {
                        ag.funds_usd -= fee
                        dispatch_fees_paid += fee
                        rs := sim.act_salvage_debris(&u, ag.id, obj.id, u.now_s)
                        if rs.ok { ag.funds_usd += rs.reward_usd; debris_salvaged += 1 }
                    }
                    break
                }
            }
        }
        if sessions % 20 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Derelict_Spacecraft {
                    _ = sim.act_investigate_derelict(&u, ag.id, obj.id, u.now_s)
                    rr := sim.act_repurpose_derelict(&u, ag.id, obj.id, u.now_s)
                    if rr.ok { derelicts_repurposed += 1 }
                    break
                }
            }
        }
        if sessions % 42 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Asteroid && obj.orbit.parent == .Sun {
                    rr := sim.act_redirect_asteroid(&u, ag.id, obj.id, 15.0, u.now_s)
                    if rr.ok { asteroids_redirected += 1 }
                    break
                }
            }
        }
        if sessions % 24 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Player_Probe && obj.owner_agency != ag.id {
                    rc := sim.act_communicate_and_cooperate(&u, ag.id, obj.id, u.now_s)
                    if rc.ok { ag.funds_usd += rc.reward_usd; coop_links += 1 }
                    break
                }
            }
        }

        // 3. Partner relays, deep-space launches & interplanetary transfers
        if hour == 400 || hour == 1400 || hour == 2800 {
            dest_b := hour == 400 ? sim.Body_ID.Mars : (hour == 1400 ? sim.Body_ID.Jupiter : sim.Body_ID.Saturn)
            _ = sim.deploy_player_relay(&u, "COOP-PARTNER", fmt.tprintf("PARTNER-REL-%d", hour),
                sim.Kepler_Elements{dest_b, sim.SOLAR_BODIES[dest_b].radius_km * 12.0, 0.01, 0.04, 0, 0, 0, u.now_s}, 36.0, u.now_s)
            partner_relays += 1
        }
        if sessions % 50 == 1 && ag.funds_usd > 12_000_000 && crafts_launched < 10 {
            dests := []sim.Body_ID{.Moon, .Mars, .Ceres, .Jupiter, .Saturn}
            dest := dests[crafts_launched % len(dests)]
            bp := sim.Spacecraft_Blueprint{
                name          = fmt.tprintf("0RB1T-EXP-%02d", crafts_launched + 1),
                bus           = .DeepSpace_Bus,
                propulsion    = .Hall_Ion_Drive,
                propellant_kg = 2_400.0,
                instruments   = {.Optical_Imager, .Mass_Spectrometer, .Deep_Relay_Dish},
                launcher      = .Medium_GTO_Rocket,
                autonomy      = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Mine_And_Flag_Platinum},
            }
            pid, _, ok_l, _ := sim.agency_launch_spacecraft(&u, &ag, bp, dest, u.now_s)
            if ok_l {
                crafts_launched += 1
                r1 := dest == .Moon ? 6_820.0 : sim.SOLAR_BODIES[.Earth].orbit.a_km
                r2 := dest == .Moon ? 384_400.0 : sim.SOLAR_BODIES[dest].orbit.a_km
                par := dest == .Moon ? sim.Body_ID.Earth : sim.Body_ID.Sun
                plan := sim.plan_hohmann_transfer(par, r1, r2)
                dur_s := min(i64(plan.transfer_time_s), i64(120 * 86400))
                _, ok_t, _ := sim.schedule_probe_transfer(&u, &es, ag.id, pid, dest, 0, u.now_s, dur_s, plan.dv1_ms, plan.dv2_ms, bp.autonomy)
                if ok_t { transfers_scheduled += 1 }
            }
        }

        // 4. Stations, staff & LATE-GAME CAPITAL SINKS (70m DSN Dish, Orbital Shipyard, Asteroid Capture!)
        if sessions % 120 == 0 && ag.funds_usd > 8_000_000 && stations_built < 3 {
            ag.funds_usd -= 2_000_000
            _, res := sim.act_construct_station(&u, ag.id, fmt.tprintf("STN-0RB1T-%d", stations_built + 1),
                sim.Kepler_Elements{.Earth, 7_020.0 + f64(stations_built) * 140.0, 0.001, 28.5 * sim.DEG2RAD, 0.4, 0, 0, u.now_s}, u.now_s)
            if res.ok { stations_built += 1 }
        }
        if sessions % 85 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Space_Station && obj.owner_agency == ag.id {
                    res := sim.act_supply_and_expand_station(&u, ag.id, obj.id, "refinery", u.now_s)
                    if res.ok { stations_expanded += 1 }
                    break
                }
            }
        }
        if sessions % 70 == 0 && ag.funds_usd > 6_000_000 && staff_hired < 8 {
            if sim.agency_hire_staff(&ag, sim.Staff_Role(staff_hired % len(sim.Staff_Role))) { staff_hired += 1 }
        }
        if ag.deep_dishes_built < 2 && ag.funds_usd > 28_000_000 {
            _, _ = sim.agency_build_deep_dish(&ag, fmt.tprintf("DSN-70M-%d", ag.deep_dishes_built + 1), -116.8 + f64(ag.deep_dishes_built + 1) * 120.0)
        }
        if ag.shipyards_built < 1 && ag.funds_usd > 36_000_000 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Space_Station && obj.owner_agency == ag.id {
                    _, _ = sim.agency_build_shipyard(&u, &ag, obj.id, u.now_s)
                    break
                }
            }
        }
        if ag.asteroids_captured < 1 && ag.funds_usd > 44_000_000 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Asteroid && obj.orbit.parent == .Sun {
                    _, _ = sim.agency_capture_asteroid(&u, &ag, obj.id, u.now_s)
                    break
                }
            }
        }

        if ag.funds_usd < min_funds { min_funds = ag.funds_usd }
        if ag.funds_usd > max_funds { max_funds = ag.funds_usd }

        if hour % 200 == 0 {
            nan_or_inf_errors += check_all_orbits(&u)
        }

        if hour == 1000 || hour == 2500 || hour == 5000 {
            st, serr := host.store_open(db_path)
            testing.expect_value(t, serr, host.Store_Error.None)
            testing.expect_value(t, host.universe_store_save(st, &u, &ag), host.Store_Error.None)
            if hour == 5000 {
                testing.expect_value(t, host.store_backup(st, bak_path), host.Store_Error.None)
                testing.expect_value(t, host.store_restore_isolated(bak_path, res_path), host.Store_Error.None)
            }
            host.store_close(st)
        }

        free_all(context.temp_allocator)
    }

    nan_or_inf_errors += check_all_orbits(&u)

    restored, rerr := host.store_open(res_path)
    testing.expect_value(t, rerr, host.Store_Error.None)
    defer host.store_close(restored)
    db_objs, db_evs := host.universe_store_counts(restored)
    fi, _ := os.stat(db_path, context.temp_allocator)
    db_kb := f64(fi.size) / 1024.0

    alive_cnt := 0
    for obj in u.objects { if obj.alive { alive_cnt += 1 } }
    elapsed_ms := time.duration_milliseconds(time.since(t0))

    fmt.println("=================================================================")
    fmt.printf(" 0RB1T 5,000-HOUR REBALANCED SOAK REPORT (%.2f days)\n", f64(total_hours) / 24.0)
    fmt.println("=================================================================")
    fmt.printf(" Wall-clock sim time : %.1f ms (%.0fx real-time)\n", elapsed_ms, (f64(total_hours) * 3600.0 * 1000.0) / max(1.0, elapsed_ms))
    fmt.printf(" Objects total/alive : %d total / %d alive\n", len(u.objects), alive_cnt)
    fmt.printf(" NaN/Inf orbit errors: %d\n", nan_or_inf_errors)
    fmt.printf(" Emergent physics    : collisions=%d | frags=%d | grav=%d | arrivals=%d | visitors=%d | rivals=%d\n",
        es.collisions_triggered, es.fragments_spawned, es.perturbations_logged, es.arrivals_logged, es.visitors_spawned, es.rival_events_logged)
    fmt.printf(" Light-time cmds     : sent=%d | delivered=%d | auto_evasions=%d\n",
        delayed_cmds_sent, es.commands_delivered, es.evasions_executed)
    fmt.printf(" Agency treasury     : $%d (min $%d / max $%d)\n", ag.funds_usd, min_funds, max_funds)
    fmt.printf(" Economy breakdown   : burn -$%d | dispatch -$%d | passive +$%d | sci +$%d | ore +$%d\n",
        ag.total_burn_paid_usd, dispatch_fees_paid, ag.passive_revenue_usd, ag.science_sold_usd, ag.ore_revenue_usd)
    fmt.printf(" Megastructures      : 70m_dishes=%d | shipyards=%d | captured_ast=%d | veins_depleted=%d\n",
        ag.deep_dishes_built, ag.shipyards_built, ag.asteroids_captured, veins_depleted)
    fmt.printf(" Contracts           : verified_paid=%d | premature_blocked=%d | starved=%d\n",
        contracts_completed, contracts_rejected_incomplete, contract_starved_sessions)
    fmt.printf(" SQLite WAL restore  : %d objs, %d events, DB size %.1f KB\n", db_objs, db_evs, db_kb)
    fmt.println("=================================================================")

    testing.expect_value(t, nan_or_inf_errors, 0)
    testing.expect_value(t, contract_starved_sessions, 0)
    testing.expect(t, contracts_rejected_incomplete >= 1)
    testing.expect(t, contracts_completed >= 40)
    testing.expect(t, es.visitors_spawned >= 1)
    testing.expect(t, es.rival_events_logged >= 8)
    testing.expect(t, es.commands_delivered >= 1)
    testing.expect(t, ag.deep_dishes_built >= 1)
    testing.expect(t, ag.shipyards_built >= 1)
    testing.expect(t, ag.asteroids_captured >= 1)
    testing.expect(t, len(u.objects) < 3500)
    testing.expect_value(t, db_objs, len(u.objects))
    testing.expect_value(t, db_evs, len(u.events))
    testing.expect(t, ag.funds_usd > 0)
}
