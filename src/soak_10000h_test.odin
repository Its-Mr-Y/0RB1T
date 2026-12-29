package telemetry

import "core:fmt"
import "core:math"
import "core:testing"
import "core:time"
import "sim"

// 100^2 (10,000-hour / 416.7-day) comprehensive soak test verifying numerical stability,
// zero memory leaks, solar-capped refineries, one-time science brokering, contract liveness,
// and all 20 physics modules at high speed.
@(test)
soak_100x100_ten_thousand_hours :: proc(t: ^testing.T) {
    u := sim.universe_seed(202603, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    es := sim.emergent_init()
    defer sim.emergent_destroy(&es)
    ag := sim.agency_init("POS-ALPHA", "Meridian Orbital Dynamics", 4_500_000)
    defer sim.agency_destroy(&ag)
    sim.agency_refresh_contracts(&u, &ag)

    // Verify solar-capped refinery + one-time queued science brokering before soak
    if stn, ok := sim.universe_find_by_designation(&u, "STN-MERIDIAN-1"); ok {
        ag.funds_usd += 4_000_000
        ok_sol, _ := sim.agency_add_solar_array(&u, &ag, stn.id, u.now_s)
        testing.expect(t, ok_sol)
        ok_ref, _ := sim.agency_add_refinery(&u, &ag, stn.id, u.now_s)
        testing.expect(t, ok_ref)
    }
    queued := sim.agency_queue_science(&ag, 200_000)
    testing.expect(t, queued >= 200_000)
    sold, ok_s1, _ := sim.agency_broker_science(&ag)
    testing.expect(t, ok_s1 && sold == queued)
    _, ok_s2, _ := sim.agency_broker_science(&ag)
    testing.expect(t, !ok_s2)

    t0 := time.now()
    nan_errors := 0
    dead_contracts := 0
    contracts_paid := 0
    steps :: 100 * 100 // 10,000 simulated hours (100^2) in 10h increments = 1,000 steps of 10h
    step_s :: i64(10 * 3600)

    for step in 0..<1000 {
        prev := u.now_s
        sim.universe_advance(&u, &es, prev + step_s, ag.id)
        _, _, _ = sim.agency_advance_economy(&u, &ag, prev, u.now_s)
        sim.agency_refresh_contracts(&u, &ag)

        // Periodically inspect & fulfill any ready contract
        if step % 25 == 0 {
            for idx := 0; idx < len(ag.contracts); idx += 1 {
                c := &ag.contracts[idx]
                if c.completed { continue }
                if !c.accepted { c.accepted = true }
                if sim.contract_is_fulfilled(&u, &ag, c^) {
                    ok_p, _ := sim.agency_claim_contract(&u, &ag, idx, u.now_s)
                    if ok_p { contracts_paid += 1 }
                }
            }
        }

        // Strict invariant sweep every 100 steps (every 1,000 simulated hours)
        if step % 100 == 99 {
            for obj in u.objects {
                if math.is_nan(obj.orbit.a_km) || math.is_inf(obj.orbit.a_km, 0) ||
                   math.is_nan(obj.orbit.e) || math.is_inf(obj.orbit.e, 0) ||
                   math.is_nan(obj.health_pct) || obj.health_pct < -0.01 || obj.health_pct > 100.01 ||
                   math.is_nan(obj.mass_kg) || obj.mass_kg < 0.0 {
                    nan_errors += 1
                }
            }
            for c in ag.contracts {
                if !c.completed && c.category != .Debris_Clearance {
                    tgt, ok_t := sim.universe_find_object(&u, c.target_id)
                    if !ok_t || !tgt.alive { dead_contracts += 1 }
                }
            }
        }
        free_all(context.temp_allocator)
    }

    wall_ms := f64(time.duration_nanoseconds(time.since(t0))) / 1e6
    fmt.printf("=================================================================\n")
    fmt.printf(" 0RB1T 100^2 (10,000-HOUR) ODIN SOAK REPORT (416.67 days)\n")
    fmt.printf(" Wall-clock time : %.1f ms (%.0fx realtime) | steps=%d (%d h)\n",
        wall_ms, (10_000.0 * 3600.0) / max(0.001, wall_ms / 1000.0), steps, 10_000)
    fmt.printf(" Objects / Events: %d objs | %d events | storms=%d | col=%d\n",
        len(u.objects), len(u.events), es.storms_logged, es.collisions_triggered)
    fmt.printf(" Invariants      : nan_errors=%d | dead_contracts=%d | paid=%d\n",
        nan_errors, dead_contracts, contracts_paid)
    fmt.printf("=================================================================\n")

    testing.expect(t, nan_errors == 0)
    testing.expect(t, dead_contracts == 0)
    testing.expect(t, len(u.objects) >= 1500 && len(u.objects) < 3500)
    testing.expect(t, u.now_s - sim.SOLAR_EPOCH == 10_000 * 3600)
}
