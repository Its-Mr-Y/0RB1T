package orbit

import "core:fmt"
import "core:testing"
import "host"
import "sim"

@(test)
soak_90_day_multi_agency_solar_system_and_sqlite_restore :: proc(t: ^testing.T) {
    db_path := "test_0rb1t_90day_soak.db"
    bak_path := "test_0rb1t_90day.bak.db"
    res_path := "test_0rb1t_90day_restored.db"
    cleanup_db(db_path)
    cleanup_db(bak_path)
    cleanup_db(res_path)
    defer cleanup_db(db_path)
    defer cleanup_db(bak_path)
    defer cleanup_db(res_path)

    u := sim.universe_seed(42026, sim.SOLAR_EPOCH, "MERIDIAN")
    defer sim.universe_destroy(&u)
    es := sim.emergent_init()
    defer sim.emergent_destroy(&es)
    ag := sim.agency_init("MERIDIAN", "Meridian Orbital Dynamics", 25_000_000)
    defer sim.agency_destroy(&ag)

    // Launch a deep-space Jupiter spacecraft and a Belt mining rig
    bp_jup := sim.Spacecraft_Blueprint{
        name = "0RB1T-JOVE-1", bus = .DeepSpace_Bus, propulsion = .Hall_Ion_Drive,
        propellant_kg = 2_400.0, instruments = {.Optical_Imager, .Mass_Spectrometer, .Deep_Relay_Dish},
        launcher = .Medium_GTO_Rocket,
    }
    jup_id, _, ok_j, _ := sim.agency_launch_spacecraft(&u, &ag, bp_jup, .Jupiter, u.now_s)
    testing.expect(t, ok_j)
    _, ok_tj, _ := sim.schedule_probe_transfer(&u, &es, ag.id, jup_id, .Jupiter, 0, u.now_s, 90*86400, 6_200.0, 2_100.0)
    testing.expect(t, ok_tj)

    // Advance 90 full days in multi-day chunks, verifying zero crashes, emergent physics, and Jupiter arrival!
    for day := 1; day <= 90; day += 5 {
        sim.universe_advance(&u, &es, sim.SOLAR_EPOCH + i64(day) * 86400, ag.id)
    }
    sim.universe_advance(&u, &es, sim.SOLAR_EPOCH + 91 * 86400, ag.id)

    testing.expect(t, len(u.objects) >= 1540)
    testing.expect(t, es.arrivals_logged >= 1)
    testing.expect(t, es.rival_events_logged >= 1)

    jcraft, ok_jc := sim.universe_find_object(&u, jup_id)
    testing.expect(t, ok_jc)
    testing.expect_value(t, jcraft.orbit.parent, sim.Body_ID.Jupiter)

    // Persist entire 1,880+ object Solar System to SQLite WAL, backup online, and restore in isolation!
    store, serr := host.store_open(db_path)
    testing.expect_value(t, serr, host.Store_Error.None)
    defer host.store_close(store)

    testing.expect_value(t, host.universe_store_save(store, &u, &ag), host.Store_Error.None)
    testing.expect_value(t, host.store_backup(store, bak_path), host.Store_Error.None)
    testing.expect_value(t, host.store_restore_isolated(bak_path, res_path), host.Store_Error.None)

    restored, rerr := host.store_open(res_path)
    testing.expect_value(t, rerr, host.Store_Error.None)
    defer host.store_close(restored)
    ocnt, ecnt := host.universe_store_counts(restored)
    testing.expect_value(t, ocnt, len(u.objects))
    testing.expect_value(t, ecnt, len(u.events))
    _ = fmt.tprintf("Soak verified: %d objects, %d events", ocnt, ecnt)
}

@(test)
soak_1_year_warmup_no_catastrophe :: proc(t: ^testing.T) {
    u := sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA")
    defer sim.universe_destroy(&u)
    es := sim.emergent_init()
    defer sim.emergent_destroy(&es)

    sim.universe_warmup_days(&u, &es, 365, "POS-ALPHA")

    sats_alive := 0
    deb_alive := 0
    for obj in u.objects {
        if !obj.alive { continue }
        if obj.kind == .Artificial_Satellite { sats_alive += 1 }
        if obj.kind == .Space_Debris { deb_alive += 1 }
    }
    fmt.printf("1-YEAR WARMUP CHECK: total=%d | sats_alive=%d | deb_alive=%d | events=%d | col=%d (+%d) | grav=%d | vis=%d | rivals=%d\n",
        len(u.objects), sats_alive, deb_alive, len(u.events),
        es.collisions_triggered, es.fragments_spawned, es.perturbations_logged, es.visitors_spawned, es.rival_events_logged)

    // Verify authentic populated Station Log with ZERO runaway Kessler catastrophe!
    testing.expect(t, len(u.events) >= 10)
    testing.expect(t, sats_alive >= 190)       // >85% of satellite fleet intact
    testing.expect(t, deb_alive <= 1_500)      // Debris field bounded, zero cascade explosion
    testing.expect(t, es.collisions_triggered <= 8)
    testing.expect(t, es.visitors_spawned >= 2 && es.visitors_spawned <= 5)
}
