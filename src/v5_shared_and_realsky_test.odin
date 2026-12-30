package telemetry

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "sim"

@(private="file")
cleanup_db :: proc(path: string) {
    _ = os.remove(path)
    _ = os.remove(strings.concatenate({path, "-wal"}, context.temp_allocator))
    _ = os.remove(strings.concatenate({path, "-shm"}, context.temp_allocator))
}

@(private="file")
Race_Ctx :: struct {
    host:      string,
    agency_id: string,
    req_key:   string,
    won:       ^int,
    lost:      ^int,
    errs:      ^int,
}

@(private="file")
race_worker :: proc(data: rawptr) {
    c := cast(^Race_Ctx)data
    body := fmt.tprintf(
        `{{"action":"claim_discovery","agency_id":"%s","name":"%s","request_key":"%s","object_key":"UNID-RACE-999","unid_code":"UNID-RACE-999","true_name":"2026-XR9","spectral_class":"M-Type","parent_body":"Sun"}}`,
        c.agency_id, c.agency_id, c.req_key)
    resp, ok := sim.http_request(c.host, "POST", "/api/v1/universe/action", body, context.temp_allocator)
    defer free_all(context.temp_allocator)
    if !ok || resp.status != 200 {
        sync.atomic_add(c.errs, 1)
        return
    }
    if strings.contains(resp.body, `"claimed":true`) {
        sync.atomic_add(c.won, 1)
    } else if strings.contains(resp.body, `"claimed":false`) {
        sync.atomic_add(c.lost, 1)
    } else {
        sync.atomic_add(c.errs, 1)
    }
}

@(test)
v5_shared_sky_discoveries_tolls_migration_and_backup :: proc(t: ^testing.T) {
    db_path := "test_v5_shared_sky.db"
    bak_path := "test_v5_shared_sky.bak.db"
    res_path := "test_v5_shared_sky.restored.db"
    cleanup_db(db_path); cleanup_db(bak_path); cleanup_db(res_path)
    defer { cleanup_db(db_path); cleanup_db(bak_path); cleanup_db(res_path) }

    store, serr := sim.store_open(db_path)
    testing.expect_value(t, serr, sim.Store_Error.None)
    defer sim.store_close(store)

    // 1. Seed a legacy v4-shaped shared_agencies & shared_discoveries table first to test zero-loss migration!
    v4_sql := `
CREATE TABLE shared_agencies (
    agency_id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    last_seen_s INTEGER NOT NULL,
    funds_usd INTEGER NOT NULL DEFAULT 4500000
);
INSERT INTO shared_agencies (agency_id, name, last_seen_s, funds_usd) VALUES ('LEGACY-V4', 'Legacy V4 Agency', 1798500000, 5120000);
CREATE TABLE shared_discoveries (
    object_key TEXT PRIMARY KEY,
    unid_code TEXT NOT NULL,
    true_name TEXT NOT NULL,
    discovered_by TEXT NOT NULL,
    discovered_at INTEGER NOT NULL
);
INSERT INTO shared_discoveries (object_key, unid_code, true_name, discovered_by, discovered_at) VALUES ('UNID-OLD-1', 'UNID-OLD-1', 'AST-OLD-1', 'LEGACY-V4', 1798500001);
`
    ok_v4, _ := sim.sql_exec(store.api, store.db, v4_sql)
    testing.expect(t, ok_v4)

    now := i64(1798660000)
    srv, ok_srv := sim.server_start(store, 0, sim.fixed_clock(now))
    testing.expect(t, ok_srv)
    defer sim.server_stop(srv)
    host := fmt.tprintf("127.0.0.1:%d", srv.port)

    // 2. Verify health advertises v5 shared_sky & realsky, and v4 rows survived migration!
    h, ok_h := sim.http_request(host, "GET", "/api/v1/universe/health", "", context.temp_allocator)
    testing.expect(t, ok_h && h.status == 200)
    testing.expect(t, strings.contains(h.body, `"shared_sky":true`))
    testing.expect(t, strings.contains(h.body, `"realsky":true`))

    st0, ok_st0 := sim.http_request(host, "GET", "/api/v1/universe/state", "", context.temp_allocator)
    testing.expect(t, ok_st0 && st0.status == 200)
    testing.expect(t, strings.contains(st0.body, `"LEGACY-V4"`))
    testing.expect(t, strings.contains(st0.body, `"UNID-OLD-1"`))

    // 3. Concurrent 12-agency first-discovery race on UNID-RACE-999 -> EXACTLY 1 wins!
    N :: 12
    won, lost, errs: int
    ctxs: [N]Race_Ctx
    thrs: [N]^thread.Thread
    for i in 0..<N {
        ctxs[i] = Race_Ctx{
            host      = host,
            agency_id = fmt.tprintf("RACER-%02d", i + 1),
            req_key   = fmt.tprintf("rk-race-%02d", i + 1),
            won       = &won,
            lost      = &lost,
            errs      = &errs,
        }
        thrs[i] = thread.create_and_start_with_data(&ctxs[i], race_worker)
    }
    for i in 0..<N {
        thread.join(thrs[i])
        thread.destroy(thrs[i])
    }
    testing.expect_value(t, errs, 0)
    testing.expect_value(t, won, 1)
    testing.expect_value(t, lost, N - 1)

    // 4. Deploy public relay by ALPHA-NET & verify cross-agency relay tolls + anti-abuse + exact USD conservation!
    dep_body := `{"action":"deploy_relay","agency_id":"ALPHA-NET","name":"Alpha Orbital","request_key":"rk-dep-1","sync_key":"ALPHA-NET:JOVE-REL-1","designation":"JOVE-REL-1","kind":"PRB","parent":"Jupiter","a_km":920000,"e":0.01,"is_relay":1,"relay_disc":32,"dv_ms":3200}`
    rd, ok_rd := sim.http_request(host, "POST", "/api/v1/universe/action", dep_body, context.temp_allocator)
    testing.expect(t, ok_rd && rd.status == 200 && strings.contains(rd.body, `"is_relay":true`))

    // 4a. Self-toll MUST be rejected (400)
    self_toll := `{"action":"pay_relay_toll","agency_id":"ALPHA-NET","request_key":"rk-self-1","relay_sync_key":"ALPHA-NET:JOVE-REL-1","amount_usd":15000,"op_kind":"SURVEY"}`
    r_self, ok_rs := sim.http_request(host, "POST", "/api/v1/universe/action", self_toll, context.temp_allocator)
    testing.expect(t, ok_rs && r_self.status == 400 && strings.contains(r_self.body, `"self_toll_rejected"`))

    // 4b. Unknown relay rejected (404) & out-of-range toll rejected (400)
    bad_rel := `{"action":"pay_relay_toll","agency_id":"BETA-OPS","request_key":"rk-bad-rel","relay_sync_key":"NOPE:REL","amount_usd":15000}`
    r_br, ok_br := sim.http_request(host, "POST", "/api/v1/universe/action", bad_rel, context.temp_allocator)
    testing.expect(t, ok_br && r_br.status == 404)
    bad_amt := `{"action":"pay_relay_toll","agency_id":"BETA-OPS","request_key":"rk-bad-amt","relay_sync_key":"ALPHA-NET:JOVE-REL-1","amount_usd":9999999}`
    r_ba, ok_ba := sim.http_request(host, "POST", "/api/v1/universe/action", bad_amt, context.temp_allocator)
    testing.expect(t, ok_ba && r_ba.status == 400)

    // 4c. Valid cross-agency toll + idempotent retry (must NOT double-credit!)
    toll_1 := `{"action":"pay_relay_toll","agency_id":"BETA-OPS","request_key":"rk-toll-1","relay_sync_key":"ALPHA-NET:JOVE-REL-1","amount_usd":18000,"op_kind":"DEEP_OP"}`
    rt1, ok_t1 := sim.http_request(host, "POST", "/api/v1/universe/action", toll_1, context.temp_allocator)
    testing.expect(t, ok_t1 && rt1.status == 200 && strings.contains(rt1.body, `"amount_usd":18000`))
    rt1_dup, ok_t1d := sim.http_request(host, "POST", "/api/v1/universe/action", toll_1, context.temp_allocator)
    testing.expect(t, ok_t1d && rt1_dup.status == 200 && rt1_dup.body == rt1.body)

    // 4d. Rate limit test: 19 more tolls from BETA-OPS succeed (total 20), 21st gets 429 toll_rate_limited!
    for i in 2..=20 {
        tb := fmt.tprintf(`{{"action":"pay_relay_toll","agency_id":"BETA-OPS","request_key":"rk-toll-%d","relay_sync_key":"ALPHA-NET:JOVE-REL-1","amount_usd":10000,"op_kind":"OP"}}`, i)
        r_i, ok_i := sim.http_request(host, "POST", "/api/v1/universe/action", tb, context.temp_allocator)
        testing.expect(t, ok_i && r_i.status == 200)
    }
    toll_21 := `{"action":"pay_relay_toll","agency_id":"BETA-OPS","request_key":"rk-toll-21","relay_sync_key":"ALPHA-NET:JOVE-REL-1","amount_usd":10000,"op_kind":"OP"}`
    r21, ok_21 := sim.http_request(host, "POST", "/api/v1/universe/action", toll_21, context.temp_allocator)
    testing.expect(t, ok_21 && r21.status == 429 && strings.contains(r21.body, `"toll_rate_limited"`))

    // Exact USD conservation: 18,000 + 19 * 10,000 = 208,000 USD pending for ALPHA-NET!
    expected_tolls := i64(18_000 + 19 * 10_000)
    st_a, ok_sa := sim.http_request(host, "GET", "/api/v1/universe/state?agency_id=ALPHA-NET", "", context.temp_allocator)
    testing.expect(t, ok_sa && st_a.status == 200)
    pend_v, ok_pv := sim.json_extract_i64(st_a.body, "my_pending_tolls_usd")
    testing.expect(t, ok_pv && pend_v == expected_tolls)
    testing.expect(t, strings.contains(st_a.body, `"leaderboard":[`))

    // 4e. Claim pending tolls atomically (and idempotent retry returns same receipt without double payout!)
    cl_body := `{"action":"claim_pending_tolls","agency_id":"ALPHA-NET","request_key":"rk-claim-tolls-1"}`
    rc1, ok_c1 := sim.http_request(host, "POST", "/api/v1/universe/action", cl_body, context.temp_allocator)
    testing.expect(t, ok_c1 && rc1.status == 200)
    claimed_1, ok_cl1 := sim.json_extract_i64(rc1.body, "claimed_usd")
    testing.expect(t, ok_cl1 && claimed_1 == expected_tolls)

    // Retry with SAME request_key -> identical receipt
    rc1_dup, ok_c1d := sim.http_request(host, "POST", "/api/v1/universe/action", cl_body, context.temp_allocator)
    testing.expect(t, ok_c1d && rc1_dup.body == rc1.body)

    // New claim with NEW request_key -> 0 pending left!
    cl_body2 := `{"action":"claim_pending_tolls","agency_id":"ALPHA-NET","request_key":"rk-claim-tolls-2"}`
    rc2, ok_c2 := sim.http_request(host, "POST", "/api/v1/universe/action", cl_body2, context.temp_allocator)
    testing.expect(t, ok_c2 && rc2.status == 200)
    claimed_2, ok_cl2 := sim.json_extract_i64(rc2.body, "claimed_usd")
    testing.expect(t, ok_cl2 && claimed_2 == 0)

    // 5. Online SQLite backup + isolated restore preserves all v5 tables cleanly!
    testing.expect_value(t, sim.store_backup(store, bak_path), sim.Store_Error.None)
    testing.expect_value(t, sim.store_restore_isolated(bak_path, res_path), sim.Store_Error.None)
    rst, rerr := sim.store_open(res_path)
    testing.expect_value(t, rerr, sim.Store_Error.None)
    defer sim.store_close(rst)
    code_r, body_r, _ := sim.shared_universe_state_json(rst, now, "ALPHA-NET", context.temp_allocator)
    testing.expect(t, code_r == 200)
    testing.expect(t, strings.contains(body_r, `"UNID-RACE-999"`))
    testing.expect(t, strings.contains(body_r, `"tolls_earned_usd":208000`))
}

@(test)
v5_realsky_catalog_propagation_sanity_and_etag :: proc(t: ^testing.T) {
    // 1. Load baked Real Sky catalog & verify iconic real spacecraft + NEOs
    cat, ok_cat := sim.realsky_load_baked()
    testing.expect(t, ok_cat)
    defer sim.realsky_destroy(&cat)
    testing.expect(t, len(cat.objects) >= 40)

    found_iss := false
    found_tiangong := false
    found_hubble := false
    found_jwst := false
    found_geo := false
    found_apophis := false
    nan_count := 0

    base_t := max(cat.generated_s, i64(1798660000))
    for obj in cat.objects {
        p_h, p_rel, v_rel := sim.realsky_propagate_state(obj, base_t)
        if math.is_nan(p_h.x) || math.is_nan(p_h.y) || math.is_nan(p_h.z) || math.is_nan(v_rel.x) {
            nan_count += 1
        }
        if obj.norad_id == 25544 {
            found_iss = true
            alt_km := sim.v3_len(p_rel) - sim.SOLAR_BODIES[.Earth].radius_km
            per_min := sim.kepler_period_s(obj.orbit) / 60.0
            testing.expect(t, alt_km >= 370.0 && alt_km <= 460.0)
            testing.expect(t, per_min >= 90.0 && per_min <= 95.5)
        } else if obj.norad_id == 48274 {
            found_tiangong = true
            alt_km := sim.v3_len(p_rel) - sim.SOLAR_BODIES[.Earth].radius_km
            testing.expect(t, alt_km >= 340.0 && alt_km <= 450.0)
        } else if obj.norad_id == 20580 {
            found_hubble = true
            alt_km := sim.v3_len(p_rel) - sim.SOLAR_BODIES[.Earth].radius_km
            testing.expect(t, alt_km >= 430.0 && alt_km <= 580.0)
        } else if obj.norad_id == 50463 && obj.lagrange == "SE-L2" {
            found_jwst = true
            earth_p, _ := sim.body_heliocentric_state(.Earth, base_t)
            dist_earth := sim.v3_dist(p_h, earth_p)
            // JWST halo orbit sits ~1.1M to 2.1M km from Earth around SE-L2!
            testing.expect(t, dist_earth >= 1_000_000.0 && dist_earth <= 2_200_000.0)
        } else if obj.category == "GEO" {
            found_geo = true
            alt_km := sim.v3_len(p_rel) - sim.SOLAR_BODIES[.Earth].radius_km
            testing.expect(t, alt_km >= 34_500.0 && alt_km <= 37_000.0)
        } else if obj.id == "JPL-99942" {
            found_apophis = true
            r_au := sim.v3_len(p_h) / sim.AU_KM
            testing.expect(t, r_au >= 0.7 && r_au <= 1.2)
        }

        // Propagate across full 365 days (73 samples) -> zero NaN / zero Inf!
        for day := 5; day <= 365; day += 5 {
            ph2, pr2, vr2 := sim.realsky_propagate_state(obj, base_t + i64(day) * 86400)
            for v in ([?]f64{ph2.x, ph2.y, ph2.z, pr2.x, pr2.y, pr2.z, vr2.x, vr2.y, vr2.z}) {
                if math.is_nan(v) || math.is_inf(v, 0) { nan_count += 1 }
            }
        }
    }
    testing.expect_value(t, nan_count, 0)
    testing.expect(t, found_iss)
    testing.expect(t, found_tiangong)
    testing.expect(t, found_hubble)
    testing.expect(t, found_jwst)
    testing.expect(t, found_geo)
    testing.expect(t, found_apophis)

    // 2. Verify GET /api/v1/realsky HTTP ETag & 304 Not Modified (both baked fallback & live disk file!)
    db_path := "test_v5_realsky.db"
    rs_file := "test_v5_realsky_live.json"
    cleanup_db(db_path); _ = os.remove(rs_file)
    defer { cleanup_db(db_path); _ = os.remove(rs_file) }

    store, serr := sim.store_open(db_path)
    testing.expect_value(t, serr, sim.Store_Error.None)
    defer sim.store_close(store)

    srv, ok_srv := sim.server_start(store, 0, sim.fixed_clock(base_t), rs_file)
    testing.expect(t, ok_srv)
    defer sim.server_stop(srv)
    host := fmt.tprintf("127.0.0.1:%d", srv.port)

    r1, ok_r1 := sim.http_request_headers(host, "GET", "/api/v1/realsky", "", "", "", context.temp_allocator)
    testing.expect(t, ok_r1 && r1.status == 200 && len(r1.etag) > 4)
    testing.expect(t, strings.contains(r1.body, `"ISS (ZARYA)"`))
    testing.expect(t, strings.contains(r1.cache_control, "max-age=1800"))

    // Same ETag -> 304 Not Modified!
    r2, ok_r2 := sim.http_request_headers(host, "GET", "/api/v1/realsky", "", "", r1.etag, context.temp_allocator)
    testing.expect(t, ok_r2 && r2.status == 304 && len(r2.body) == 0)

    // Now write a live real-sky.json file on disk -> server automatically serves it with a fresh ETag!
    _ = os.write_entire_file(rs_file, string(sim.REALSKY_BAKED_JSON))
    r3, ok_r3 := sim.http_request_headers(host, "GET", "/api/v1/realsky", "", "", r1.etag, context.temp_allocator)
    testing.expect(t, ok_r3 && r3.status == 200 && r3.etag != r1.etag)
    testing.expect(t, strings.contains(r3.etag, "realsky-"))
}
