package telemetry

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "sim"

cleanup_db :: proc(path: string) {
    _ = os.remove(path)
    _ = os.remove(fmt.tprintf("%s-wal", path))
    _ = os.remove(fmt.tprintf("%s-shm", path))
}

@(test)
v03_http_idempotent_plans_and_zero_leak :: proc(t: ^testing.T) {
    db_path := "test_v03_leak.db"
    cleanup_db(db_path)
    defer cleanup_db(db_path)

    epoch := i64(1720000000)
    store, serr := sim.store_open(db_path)
    testing.expect_value(t, serr, sim.Store_Error.None)
    defer sim.store_close(store)

    srv, ok_srv := sim.server_start(store, 0, sim.fixed_clock(epoch))
    testing.expect(t, ok_srv)
    defer sim.server_stop(srv)

    host := fmt.tprintf("127.0.0.1:%d", srv.port)

    // Health check
    h, ok_h := sim.http_request(host, "GET", "/health", "")
    testing.expect(t, ok_h)
    defer delete(h.body)
    testing.expect_value(t, h.status, 200)
    testing.expect(t, strings.contains(h.body, `"ok":true`))

    // Create station
    cr, ok_cr := sim.http_request(host, "POST", "/v1/stations",
        fmt.tprintf(`{{"station_id":"lumen-1","callsign":"Lumen Prime","first":"camera","epoch":%d}}`, epoch))
    testing.expect(t, ok_cr)
    defer delete(cr.body)
    testing.expect_value(t, cr.status, 201)

    // Idempotent plan submission with stable request_key
    plan_body := `{"request_key":"rk-orb2-rad","orbit":2,"instrument":"radio","send":60}`
    p1, ok_p1 := sim.http_request(host, "POST", "/v1/stations/lumen-1/plans", plan_body)
    testing.expect(t, ok_p1)
    defer delete(p1.body)
    testing.expect_value(t, p1.status, 200)

    p2, ok_p2 := sim.http_request(host, "POST", "/v1/stations/lumen-1/plans", plan_body)
    testing.expect(t, ok_p2)
    defer delete(p2.body)
    testing.expect_value(t, p2.status, 200)
    testing.expect_value(t, p1.body, p2.body)

    // Rejected burst plan returns 422 and preserves Orbit 2 radio plan
    pb, ok_pb := sim.http_request(host, "POST", "/v1/stations/lumen-1/plans",
        `{"request_key":"rk-orb2-burst","orbit":2,"instrument":"burst","send":60}`)
    testing.expect(t, ok_pb)
    defer delete(pb.body)
    testing.expect_value(t, pb.status, 422)
    testing.expect(t, strings.contains(pb.body, "reserve_violation"))

    // Verify ZERO leak during blackout (T+180 s), contact (T+331 s), and partial downlink (T+343 s)!
    for t_off in ([]i64{180, 331, 343}) {
        sim.server_set_clock(srv, sim.fixed_clock(epoch + t_off))
        snap, ok_s := sim.http_request(host, "GET", "/v1/stations/lumen-1/snapshot", "")
        testing.expect(t, ok_s)
        defer delete(snap.body)
        testing.expect_value(t, snap.status, 200)
        testing.expect(t, strings.contains(snap.body, `"delivered_count":0`))
        testing.expect(t, !strings.contains(snap.body, "frame-43"))
        testing.expect(t, !strings.contains(snap.body, "pulse-17s"))

        evs, ok_e := sim.http_request(host, "GET", "/v1/stations/lumen-1/events?after=0", "")
        testing.expect(t, ok_e)
        defer delete(evs.body)
        testing.expect(t, !strings.contains(evs.body, "observation_delivered"))
        testing.expect(t, !strings.contains(evs.body, "frame-43"))
    }

    // At T+344 s, Camera observation delivers ONCE and appears in snapshot & event stream!
    sim.server_set_clock(srv, sim.fixed_clock(epoch + 344))
    snap_done, ok_sd := sim.http_request(host, "GET", "/v1/stations/lumen-1/snapshot", "")
    testing.expect(t, ok_sd)
    defer delete(snap_done.body)
    testing.expect(t, strings.contains(snap_done.body, `"delivered_count":1`))
    testing.expect(t, strings.contains(snap_done.body, "frame-43"))
    testing.expect(t, !strings.contains(snap_done.body, "pulse-17s"))
}

@(test)
v03_crash_restart_mid_pass_matches_uninterrupted :: proc(t: ^testing.T) {
    db_crash := "test_v03_crash.db"
    db_clean := "test_v03_clean.db"
    cleanup_db(db_crash)
    cleanup_db(db_clean)
    defer cleanup_db(db_crash)
    defer cleanup_db(db_clean)

    epoch := i64(1730000000)
    o2 := i64(orbit_start(2))
    final_time := epoch + o2 + 336

    // --- Run A: Host crashes/restarts mid-acquisition (T+180 s) and mid-downlink (T+338 s) ---
    {
        st1, e1 := sim.store_open(db_crash)
        testing.expect_value(t, e1, sim.Store_Error.None)
        srv1, ok1 := sim.server_start(st1, 0, sim.fixed_clock(epoch + 10))
        testing.expect(t, ok1)
        h1 := fmt.tprintf("127.0.0.1:%d", srv1.port)
        r1, _ := sim.http_request(h1, "POST", "/v1/stations",
            fmt.tprintf(`{{"station_id":"st-a","first":"camera","epoch":%d}}`, epoch))
        delete(r1.body)
        r2, _ := sim.http_request(h1, "POST", "/v1/stations/st-a/plans",
            `{"request_key":"k-plan-2","orbit":2,"instrument":"radio","send":60}`)
        delete(r2.body)
        // Advance to mid-acquisition (T+180 s), poll once, then stop host abruptly
        sim.server_set_clock(srv1, sim.fixed_clock(epoch + 180))
        r3, _ := sim.http_request(h1, "GET", "/v1/stations/st-a/snapshot", "")
        delete(r3.body)
        sim.server_stop(srv1)
        sim.store_close(st1)
    }
    {
        // Restart mid-downlink (T+338 s), poll, stop host again
        st2, e2 := sim.store_open(db_crash)
        testing.expect_value(t, e2, sim.Store_Error.None)
        srv2, ok2 := sim.server_start(st2, 0, sim.fixed_clock(epoch + 338))
        testing.expect(t, ok2)
        h2 := fmt.tprintf("127.0.0.1:%d", srv2.port)
        r4, _ := sim.http_request(h2, "GET", "/v1/stations/st-a/snapshot", "")
        testing.expect(t, strings.contains(r4.body, `"delivered_count":0`))
        delete(r4.body)
        sim.server_stop(srv2)
        sim.store_close(st2)
    }

    snap_crash: string
    defer delete(snap_crash)
    {
        // Reconnect from a second console after Orbit 2 completes
        st3, e3 := sim.store_open(db_crash)
        testing.expect_value(t, e3, sim.Store_Error.None)
        defer sim.store_close(st3)
        srv3, ok3 := sim.server_start(st3, 0, sim.fixed_clock(final_time))
        testing.expect(t, ok3)
        defer sim.server_stop(srv3)
        h3 := fmt.tprintf("127.0.0.1:%d", srv3.port)
        r5, ok5 := sim.http_request(h3, "GET", "/v1/stations/st-a/snapshot", "")
        testing.expect(t, ok5)
        snap_crash = r5.body
        testing.expect_value(t, sim.store_observation_count(st3, "st-a"), 2)
    }

    // --- Run B: Uninterrupted host ---
    snap_clean: string
    defer delete(snap_clean)
    {
        stc, ec := sim.store_open(db_clean)
        testing.expect_value(t, ec, sim.Store_Error.None)
        defer sim.store_close(stc)
        srvc, okc := sim.server_start(stc, 0, sim.fixed_clock(epoch + 10))
        testing.expect(t, okc)
        defer sim.server_stop(srvc)
        hc := fmt.tprintf("127.0.0.1:%d", srvc.port)
        rc1, _ := sim.http_request(hc, "POST", "/v1/stations",
            fmt.tprintf(`{{"station_id":"st-a","first":"camera","epoch":%d}}`, epoch))
        delete(rc1.body)
        rc2, _ := sim.http_request(hc, "POST", "/v1/stations/st-a/plans",
            `{"request_key":"k-plan-2","orbit":2,"instrument":"radio","send":60}`)
        delete(rc2.body)
        sim.server_set_clock(srvc, sim.fixed_clock(final_time))
        rc3, ok3 := sim.http_request(hc, "GET", "/v1/stations/st-a/snapshot", "")
        testing.expect(t, ok3)
        snap_clean = rc3.body
        testing.expect_value(t, sim.store_observation_count(stc, "st-a"), 2)
    }

    // Crash-restarted journal matches uninterrupted journal identically!
    testing.expect_value(t, snap_crash, snap_clean)
    testing.expect(t, strings.contains(snap_crash, `"delivered_count":2`))
}

@(test)
v03_backup_and_isolated_restore :: proc(t: ^testing.T) {
    db_src := "test_v03_src.db"
    bak_file := "test_v03_src.bak.db"
    db_dst := "test_v03_restored.db"
    cleanup_db(db_src)
    cleanup_db(bak_file)
    cleanup_db(db_dst)
    defer cleanup_db(db_src)
    defer cleanup_db(bak_file)
    defer cleanup_db(db_dst)

    epoch := i64(1740000000)
    src, err := sim.store_open(db_src)
    testing.expect_value(t, err, sim.Store_Error.None)
    defer sim.store_close(src)

    testing.expect_value(t, sim.store_create_station(src, "backup-st", "Lumen Backup", epoch, .Camera), sim.Store_Error.None)
    added, cerr := sim.store_catch_up(src, "backup-st", epoch + 8 * 3600)
    testing.expect_value(t, cerr, sim.Store_Error.None)
    testing.expect_value(t, added, 5)

    // Online backup while WAL DB is open
    testing.expect_value(t, sim.store_backup(src, bak_file), sim.Store_Error.None)
    // Refuses to overwrite existing DB
    testing.expect_value(t, sim.store_restore_isolated(bak_file, db_src), sim.Store_Error.Already_Exists)
    // Isolated restore + PRAGMA integrity_check succeeds
    testing.expect_value(t, sim.store_restore_isolated(bak_file, db_dst), sim.Store_Error.None)

    restored, rerr := sim.store_open(db_dst)
    testing.expect_value(t, rerr, sim.Store_Error.None)
    defer sim.store_close(restored)
    testing.expect_value(t, sim.store_observation_count(restored, "backup-st"), 5)
}

@(test)
v04_shared_universe_multi_agency_sync_and_cors :: proc(t: ^testing.T) {
    db_path := "test_v04_shared_universe.db"
    cleanup_db(db_path)
    defer cleanup_db(db_path)

    epoch := i64(1750000000)
    store, serr := sim.store_open(db_path)
    testing.expect_value(t, serr, sim.Store_Error.None)
    defer sim.store_close(store)

    srv, ok_srv := sim.server_start(store, 0, sim.fixed_clock(epoch))
    testing.expect(t, ok_srv)
    defer sim.server_stop(srv)
    host := fmt.tprintf("127.0.0.1:%d", srv.port)

    // CORS preflight succeeds with 204
    opt, ok_opt := sim.http_request(host, "OPTIONS", "/api/v1/universe/action", "")
    testing.expect(t, ok_opt)
    defer delete(opt.body)
    testing.expect_value(t, opt.status, 204)

    // Shared universe health endpoint
    uh, ok_uh := sim.http_request(host, "GET", "/api/v1/universe/health", "")
    testing.expect(t, ok_uh)
    defer delete(uh.body)
    testing.expect_value(t, uh.status, 200)
    testing.expect(t, strings.contains(uh.body, `"service":"0rb1t-universe"`))

    // Agency A deploys a shared Jupiter relay (idempotent on retry)
    rel_body := `{"action":"deploy_relay","agency_id":"POS-ALPHA","name":"Meridian Dynamics","request_key":"rk-rel-1","designation":"ALPHA-JOVE-REL","kind":"PRB","parent":"Jupiter","a_km":920000,"e":0.01,"is_relay":1,"relay_disc":34,"dv_ms":3800}`
    r1, ok_r1 := sim.http_request(host, "POST", "/api/v1/universe/action", rel_body)
    testing.expect(t, ok_r1)
    defer delete(r1.body)
    testing.expect_value(t, r1.status, 200)
    testing.expect(t, strings.contains(r1.body, `"is_relay":true`))

    r1_dup, ok_r1d := sim.http_request(host, "POST", "/api/v1/universe/action", rel_body)
    testing.expect(t, ok_r1d)
    defer delete(r1_dup.body)
    testing.expect_value(t, r1_dup.body, r1.body)

    // Agency A claims first discovery on UNID-1042 -> claimed:true
    d1, ok_d1 := sim.http_request(host, "POST", "/api/v1/universe/action",
        `{"action":"claim_discovery","agency_id":"POS-ALPHA","request_key":"rk-disc-a","object_key":"UNID-1042","unid_code":"UNID-1042","true_name":"16-Psyche-B"}`)
    testing.expect(t, ok_d1)
    defer delete(d1.body)
    testing.expect_value(t, d1.status, 200)
    testing.expect(t, strings.contains(d1.body, `"claimed":true`))

    // Agency B races for UNID-1042 -> claimed:false, owner:POS-ALPHA
    d2, ok_d2 := sim.http_request(host, "POST", "/api/v1/universe/action",
        `{"action":"claim_discovery","agency_id":"KRONOS-OPS","name":"Kronos Orbital","request_key":"rk-disc-b","object_key":"UNID-1042","unid_code":"UNID-1042","true_name":"16-Psyche-B"}`)
    testing.expect(t, ok_d2)
    defer delete(d2.body)
    testing.expect_value(t, d2.status, 200)
    testing.expect(t, strings.contains(d2.body, `"claimed":false`))
    testing.expect(t, strings.contains(d2.body, `"owner":"POS-ALPHA"`))

    // Agency B syncs its own spacecraft
    p2, ok_p2 := sim.http_request(host, "POST", "/api/v1/universe/action",
        `{"action":"sync_craft","agency_id":"KRONOS-OPS","name":"Kronos Orbital","request_key":"rk-prb-b","designation":"KRONOS-VANGUARD","kind":"PRB","parent":"Mars","a_km":6400,"e":0.02,"is_relay":0,"dv_ms":4200}`)
    testing.expect(t, ok_p2)
    defer delete(p2.body)
    testing.expect_value(t, p2.status, 200)

    // Combined universe state returns BOTH agencies, shared relay, rival probe, discovery rights, and shared events!
    st_resp, ok_st := sim.http_request(host, "GET", "/api/v1/universe/state", "")
    testing.expect(t, ok_st)
    defer delete(st_resp.body)
    testing.expect_value(t, st_resp.status, 200)
    testing.expect(t, strings.contains(st_resp.body, `"POS-ALPHA"`))
    testing.expect(t, strings.contains(st_resp.body, `"KRONOS-OPS"`))
    testing.expect(t, strings.contains(st_resp.body, `"ALPHA-JOVE-REL"`))
    testing.expect(t, strings.contains(st_resp.body, `"KRONOS-VANGUARD"`))
    testing.expect(t, strings.contains(st_resp.body, `"UNID-1042"`))
}
