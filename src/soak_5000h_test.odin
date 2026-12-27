package telemetry

import "core:fmt"
import "core:math"
import "core:os"
import "core:testing"
import "core:time"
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

    // Telemetry counters across 5,000 hours (208.33 days)
    total_hours :: 5000
    session_step_h :: 8 // 625 continuous 8-hour play/offline cycles = 5,000 hours!
    sessions := 0

    unids_classified := 0
    asteroids_surveyed := 0
    ore_extractions := 0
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
    staff_hired := 0
    partner_relays := 0
    asteroids_redirected := 0
    coop_links := 0
    nan_or_inf_errors := 0
    min_funds := ag.funds_usd
    max_funds := ag.funds_usd
    total_burn_paid: i64 = 0
    contract_starved_sessions := 0

    // Helper: validate every alive object's orbital state & heliocentric propagation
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

    last_day_billed := i64(0)

    for hour := session_step_h; hour <= total_hours; hour += session_step_h {
        sessions += 1
        target_s := sim.SOLAR_EPOCH + i64(hour) * 3600
        sim.universe_advance(&u, &es, target_s, ag.id)

        // Deduct daily operating burn every 24 simulated hours
        cur_day := i64(hour) / 24
        if cur_day > last_day_billed {
            days_due := cur_day - last_day_billed
            burn := days_due * ag.daily_burn_usd
            ag.funds_usd -= burn
            total_burn_paid += burn
            last_day_billed = cur_day
        }

        // 1. Observe & classify UNIDs every 2nd session
        if sessions % 2 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Unidentified_Object {
                    r1 := sim.act_observe_object(&u, ag.id, obj.id, u.now_s)
                    if r1.ok { sim.agency_sell_science(&ag, r1.reward_usd) }
                    r2 := sim.act_observe_object(&u, ag.id, obj.id, u.now_s)
                    if r2.ok { sim.agency_sell_science(&ag, r2.reward_usd) }
                    rc := sim.act_classify_unidentified(&u, ag.id, obj.id, u.now_s)
                    if rc.ok {
                        sim.agency_sell_science(&ag, rc.reward_usd)
                        unids_classified += 1
                    }
                    break
                }
            }
        }

        // 2. Survey an unsurveyed asteroid every 3rd session, mine platinum asteroids every 4th session
        if sessions % 3 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Asteroid {
                    know := sim.universe_get_knowledge(&u, ag.id, obj.id)
                    if know.level < .Spectral_Assayed {
                        rs := sim.act_survey_asteroid(&u, ag.id, obj.id, u.now_s)
                        if rs.ok {
                            sim.agency_sell_science(&ag, rs.reward_usd)
                            asteroids_surveyed += 1
                        }
                        break
                    }
                }
            }
        }
        if sessions % 4 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Asteroid && obj.assay.platinum_ppm >= 100.0 {
                    rm := sim.act_mine_asteroid(&u, ag.id, obj.id, 8.0, u.now_s)
                    if rm.ok {
                        ag.funds_usd += rm.reward_usd
                        ag.ore_revenue_usd += rm.reward_usd
                        ore_extractions += 1
                    }
                    break
                }
            }
        }

        // 3. Service degraded satellites & salvage debris hazards
        if sessions % 5 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Artificial_Satellite && obj.health_pct < 75.0 {
                    rs := sim.act_service_satellite(&u, ag.id, obj.id, u.now_s)
                    if rs.ok { ag.funds_usd += rs.reward_usd; sats_serviced += 1 }
                    break
                }
            }
        }
        if sessions % 3 == 1 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Space_Debris {
                    rs := sim.act_salvage_debris(&u, ag.id, obj.id, u.now_s)
                    if rs.ok { ag.funds_usd += rs.reward_usd; debris_salvaged += 1 }
                    break
                }
            }
        }

        // 4. Derelicts, comets, moons, asteroid redirect, rival probe cooperation
        if sessions % 18 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Derelict_Spacecraft {
                    _ = sim.act_investigate_derelict(&u, ag.id, obj.id, u.now_s)
                    rr := sim.act_repurpose_derelict(&u, ag.id, obj.id, u.now_s)
                    if rr.ok { derelicts_repurposed += 1 }
                    break
                }
            }
        }
        if sessions % 25 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Comet && !obj.sample_collected {
                    rc := sim.act_collect_comet_sample(&u, ag.id, obj.id, u.now_s)
                    if rc.ok { sim.agency_sell_science(&ag, rc.reward_usd); comets_sampled += 1 }
                    break
                }
            }
        }
        if sessions % 30 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Natural_Moon && obj.surface_mapped_pct < 100.0 {
                    rm := sim.act_explore_and_build_moon(&u, ag.id, obj.id, true, u.now_s)
                    if rm.ok { moons_developed += 1 }
                    break
                }
            }
        }
        if sessions % 40 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Asteroid && obj.orbit.parent == .Sun {
                    rr := sim.act_redirect_asteroid(&u, ag.id, obj.id, 15.0, u.now_s)
                    if rr.ok { asteroids_redirected += 1 }
                    break
                }
            }
        }
        if sessions % 22 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Player_Probe && obj.owner_agency != ag.id {
                    rc := sim.act_communicate_and_cooperate(&u, ag.id, obj.id, u.now_s)
                    if rc.ok { ag.funds_usd += rc.reward_usd; coop_links += 1 }
                    break
                }
            }
        }

        // 5. Partner agencies deploy deep-space relays over time (Hours 400, 1400, 2800)
        if hour == 400 || hour == 1400 || hour == 2800 {
            dest_b := hour == 400 ? sim.Body_ID.Mars : (hour == 1400 ? sim.Body_ID.Jupiter : sim.Body_ID.Saturn)
            _ = sim.deploy_player_relay(&u, "COOP-PARTNER", fmt.tprintf("PARTNER-REL-%d", hour),
                sim.Kepler_Elements{dest_b, sim.SOLAR_BODIES[dest_b].radius_km * 12.0, 0.01, 0.04, 0, 0, 0, u.now_s}, 36.0, u.now_s)
            partner_relays += 1
        }

        // 6. Launch new deep-space craft & schedule real-time interplanetary transfers across Luna/Mars/Ceres/Jupiter/Saturn!
        if sessions % 45 == 1 && ag.funds_usd > 12_000_000 && crafts_launched < 12 {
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
                // Realistic transfer durations fitting inside 5,000h (208d) play window
                r1 := dest == .Moon ? 6_820.0 : sim.SOLAR_BODIES[.Earth].orbit.a_km
                r2 := dest == .Moon ? 384_400.0 : sim.SOLAR_BODIES[dest].orbit.a_km
                par := dest == .Moon ? sim.Body_ID.Earth : sim.Body_ID.Sun
                plan := sim.plan_hohmann_transfer(par, r1, r2)
                dur_s := min(i64(plan.transfer_time_s), i64(120 * 86400))
                _, ok_t, _ := sim.schedule_probe_transfer(&u, &es, ag.id, pid, dest, 0, u.now_s, dur_s, plan.dv1_ms, plan.dv2_ms, bp.autonomy)
                if ok_t { transfers_scheduled += 1 }
            }
        }

        // 7. Build & expand stations, hire staff
        if sessions % 120 == 0 && ag.funds_usd > 8_000_000 && stations_built < 4 {
            ag.funds_usd -= 2_000_000
            _, res := sim.act_construct_station(&u, ag.id, fmt.tprintf("STN-0RB1T-%d", stations_built + 1),
                sim.Kepler_Elements{.Earth, 7_020.0 + f64(stations_built) * 140.0, 0.001, 28.5 * sim.DEG2RAD, 0.4, 0, 0, u.now_s}, u.now_s)
            if res.ok { stations_built += 1 }
        }
        if sessions % 80 == 0 {
            for obj in u.objects {
                if obj.alive && obj.kind == .Space_Station && obj.owner_agency == ag.id {
                    res := sim.act_supply_and_expand_station(&u, ag.id, obj.id, "refinery", u.now_s)
                    if res.ok { stations_expanded += 1 }
                    break
                }
            }
        }
        if sessions % 70 == 0 && ag.funds_usd > 6_000_000 && staff_hired < 8 {
            role := sim.Staff_Role(staff_hired % len(sim.Staff_Role))
            if sim.agency_hire_staff(&ag, role) { staff_hired += 1 }
        }

        // 8. Refresh & complete contracts!
        sim.agency_refresh_contracts(&u, &ag)
        open_c := 0
        for &c in ag.contracts {
            if !c.completed {
                open_c += 1
                if !c.accepted {
                    c.accepted = true
                } else if sessions % 10 == 0 {
                    c.completed = true
                    ag.funds_usd += c.reward_usd
                    contracts_completed += 1
                    break
                }
            }
        }
        if open_c == 0 { contract_starved_sessions += 1 }

        if ag.funds_usd < min_funds { min_funds = ag.funds_usd }
        if ag.funds_usd > max_funds { max_funds = ag.funds_usd }

        // Periodic full orbital integrity sweep every 200 simulated hours
        if hour % 200 == 0 {
            nan_or_inf_errors += check_all_orbits(&u)
        }

        // Periodic SQLite WAL persistence checkpoint at 1,000h, 2,500h, and 5,000h
        if hour == 1000 || hour == 2500 || hour == 5000 {
            st, serr := sim.store_open(db_path)
            testing.expect_value(t, serr, sim.Store_Error.None)
            testing.expect_value(t, sim.universe_store_save(st, &u, &ag), sim.Store_Error.None)
            if hour == 5000 {
                testing.expect_value(t, sim.store_backup(st, bak_path), sim.Store_Error.None)
                testing.expect_value(t, sim.store_restore_isolated(bak_path, res_path), sim.Store_Error.None)
            }
            sim.store_close(st)
        }

        free_all(context.temp_allocator)
    }

    // Final full integrity check + restored SQLite DB verification
    nan_or_inf_errors += check_all_orbits(&u)

    restored, rerr := sim.store_open(res_path)
    testing.expect_value(t, rerr, sim.Store_Error.None)
    defer sim.store_close(restored)
    db_objs, db_evs := sim.universe_store_counts(restored)
    fi, _ := os.stat(db_path, context.temp_allocator)
    db_kb := f64(fi.size) / 1024.0

    alive_cnt := 0
    for obj in u.objects { if obj.alive { alive_cnt += 1 } }

    elapsed_ms := time.duration_milliseconds(time.since(t0))

    fmt.println("=================================================================")
    fmt.printf(" 0RB1T 5,000-HOUR PLAYTIME SOAK REPORT (%.2f days simulated)\n", f64(total_hours) / 24.0)
    fmt.println("=================================================================")
    fmt.printf(" Wall-clock sim time : %.1f ms (%.2fx real-time)\n", elapsed_ms, (f64(total_hours) * 3600.0 * 1000.0) / max(1.0, elapsed_ms))
    fmt.printf(" Sessions played     : %d (every %dh)\n", sessions, session_step_h)
    fmt.printf(" Objects total/alive : %d total / %d alive\n", len(u.objects), alive_cnt)
    fmt.printf(" NaN/Inf orbit errors: %d\n", nan_or_inf_errors)
    fmt.printf(" Emergent physics    : collisions=%d | fragments=%d | grav_perturb=%d | arrivals=%d\n",
        es.collisions_triggered, es.fragments_spawned, es.perturbations_logged, es.arrivals_logged)
    fmt.printf(" Events logged       : %d\n", len(u.events))
    fmt.printf(" Agency treasury     : $%d (min $%d / max $%d) | burn paid $%d\n",
        ag.funds_usd, min_funds, max_funds, total_burn_paid)
    fmt.printf(" Science / Ore rev   : science $%d | ore $%d\n", ag.science_sold_usd, ag.ore_revenue_usd)
    fmt.printf(" Player operations   : UNID=%d AST_srv=%d ORE=%d SAT_svc=%d DEB_slv=%d DER_rep=%d\n",
        unids_classified, asteroids_surveyed, ore_extractions, sats_serviced, debris_salvaged, derelicts_repurposed)
    fmt.printf("                     : COM_smp=%d MOON=%d REDIR=%d COOP=%d STN=%d(+%d) LAUNCH=%d TR=%d\n",
        comets_sampled, moons_developed, asteroids_redirected, coop_links, stations_built, stations_expanded, crafts_launched, transfers_scheduled)
    fmt.printf(" Contracts           : completed=%d | total_board=%d | starved_sessions=%d\n",
        contracts_completed, len(ag.contracts), contract_starved_sessions)
    fmt.printf(" Partner relays/staff: relays=%d | staff_hired=%d\n", partner_relays, staff_hired)
    fmt.printf(" SQLite WAL restore  : %d objs, %d events, DB size %.1f KB\n", db_objs, db_evs, db_kb)
    fmt.println("=================================================================")

    testing.expect_value(t, nan_or_inf_errors, 0)
    testing.expect_value(t, contract_starved_sessions, 0)
    testing.expect(t, contracts_completed >= 40)
    testing.expect(t, len(u.objects) < 5000)
    testing.expect_value(t, db_objs, len(u.objects))
    testing.expect_value(t, db_evs, len(u.events))
    testing.expect(t, es.collisions_triggered >= 1)
    testing.expect(t, es.arrivals_logged >= 3)
    testing.expect(t, ag.funds_usd > 0)
}
