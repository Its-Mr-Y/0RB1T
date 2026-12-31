package orbit

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "host"
import "sim"

@(test)
v4_proxmox_accounts_cloud_saves_conflict_recovery_and_backup :: proc(t: ^testing.T) {
    db_path := "test_v4_accounts.db"
    bak_path := "test_v4_accounts.bak.db"
    res_path := "test_v4_accounts.restored.db"
    _ = os.remove(db_path); _ = os.remove(strings.concatenate({db_path, "-wal"}, context.temp_allocator)); _ = os.remove(strings.concatenate({db_path, "-shm"}, context.temp_allocator))
    _ = os.remove(bak_path); _ = os.remove(res_path)
    defer {
        _ = os.remove(db_path); _ = os.remove(strings.concatenate({db_path, "-wal"}, context.temp_allocator)); _ = os.remove(strings.concatenate({db_path, "-shm"}, context.temp_allocator))
        _ = os.remove(bak_path); _ = os.remove(res_path)
    }

    store, serr := host.store_open(db_path)
    testing.expect_value(t, serr, host.Store_Error.None)
    defer host.store_close(store)

    now := i64(1798600000)
    srv, ok_srv := host.server_start(store, 0, host.fixed_clock(now))
    testing.expect(t, ok_srv)
    defer host.server_stop(srv)
    addr := fmt.tprintf("127.0.0.1:%d", srv.port)

    // 1. Health reports accounts enabled
    h, ok_h := host.http_request(addr, "GET", "/api/v1/universe/health", "", context.temp_allocator)
    testing.expect(t, ok_h && h.status == 200)
    testing.expect(t, strings.contains(h.body, `"accounts":true`))

    // 2. Reject short password & bad handle
    bad_pw, ok_bp := host.http_request(addr, "POST", "/api/v1/auth/register", `{"handle":"Commander_1","password":"short"}`, context.temp_allocator)
    testing.expect(t, ok_bp && bad_pw.status == 400)
    bad_hd, ok_bh := host.http_request(addr, "POST", "/api/v1/auth/register", `{"handle":"a!","password":"longpassword123"}`, context.temp_allocator)
    testing.expect(t, ok_bh && bad_hd.status == 400)

    // 3. Register new account with initial guest save + progress
    reg_body := `{"handle":"OrbiPilot","password":"Str0ng!Pass\"Word","app_version":"v4","sim_now_s":1798600123,"funds_usd":4500000,"rank_level":1,"milestones":{"observe":true},"stats":{"ops":1},"save":{"version":1,"objects":[{"id":1,"designation":"WREN-01"}],"agency":{"funds":4500000}}}`
    r1, ok_r1 := host.http_request(addr, "POST", "/api/v1/auth/register", reg_body, context.temp_allocator)
    testing.expect(t, ok_r1 && r1.status == 201)
    tok1, ok_t1 := sim.json_extract_string(r1.body, "token")
    rec1, ok_rec1 := sim.json_extract_string(r1.body, "recovery_key")
    testing.expect(t, ok_t1 && len(tok1) == 64)
    testing.expect(t, ok_rec1 && strings.has_prefix(rec1, "0RB1T-"))

    // 4. Duplicate handle (case-insensitive) rejected with 409
    r_dup, ok_rd := host.http_request(addr, "POST", "/api/v1/auth/register", `{"handle":"orbipilot","password":"anotherpassword99"}`, context.temp_allocator)
    testing.expect(t, ok_rd && r_dup.status == 409)

    // 5. Wrong password rejected with 401; correct password (with escaped quote!) succeeds
    l_bad, ok_lb := host.http_request(addr, "POST", "/api/v1/auth/login", `{"handle":"orbipilot","password":"wrongpassword"}`, context.temp_allocator)
    testing.expect(t, ok_lb && l_bad.status == 401)
    l_ok, ok_lo := host.http_request(addr, "POST", "/api/v1/auth/login", `{"handle":"orbipilot","password":"Str0ng!Pass\"Word"}`, context.temp_allocator)
    testing.expect(t, ok_lo && l_ok.status == 200)
    tok2, ok_t2 := sim.json_extract_string(l_ok.body, "token")
    testing.expect(t, ok_t2 && len(tok2) == 64)

    // 6. Unauthorized /me rejected; authorized /me & /save succeed
    me_no, ok_mn := host.http_request(addr, "GET", "/api/v1/account/me", "", context.temp_allocator)
    testing.expect(t, ok_mn && me_no.status == 401)
    me_ok, ok_mo := host.http_request_auth(addr, "GET", "/api/v1/account/me", "", tok2, context.temp_allocator)
    testing.expect(t, ok_mo && me_ok.status == 200 && strings.contains(me_ok.body, `"handle":"OrbiPilot"`))

    // 7. Large realistic save (~260 KB) upload with revision 1 -> revision 2
    big_pad := strings.repeat("A", 250_000, context.temp_allocator)
    put_ok_body := fmt.tprintf(`{{"expected_revision":1,"app_version":"v4","sim_now_s":1798605000,"funds_usd":5250000,"rank_level":2,"first_sat_name":"0RB1T-1567","daily_net_usd":7000,"milestones":{{"observe":true,"launch":true}},"stats":{{"sats":1}},"save":{{"version":1,"pad":"%s","agency":{{"funds":5250000}}}}}}`, big_pad)
    p1, ok_p1 := host.http_request_auth(addr, "PUT", "/api/v1/account/save", put_ok_body, tok2, context.temp_allocator)
    testing.expect(t, ok_p1 && p1.status == 200 && strings.contains(p1.body, `"revision":2`))

    // 8. Stale revision upload triggers 409 Conflict (protects against clobbering another device!)
    stale_body := `{"expected_revision":1,"app_version":"v4","sim_now_s":1798602000,"funds_usd":1000,"save":{"version":1}}`
    p_conf, ok_pc := host.http_request_auth(addr, "PUT", "/api/v1/account/save", stale_body, tok1, context.temp_allocator)
    testing.expect(t, ok_pc && p_conf.status == 409 && strings.contains(p_conf.body, `"revision_conflict"`))

    // 9. GET /api/v1/account/save returns full 250 KB save intact
    g_sv, ok_gs := host.http_request_auth(addr, "GET", "/api/v1/account/save", "", tok2, context.temp_allocator)
    testing.expect(t, ok_gs && g_sv.status == 200 && len(g_sv.body) > 250_000 && strings.contains(g_sv.body, `"first_sat_name":"0RB1T-1567"`))

    // 10. Logout revokes tok2 immediately
    lo, ok_out := host.http_request_auth(addr, "POST", "/api/v1/auth/logout", "", tok2, context.temp_allocator)
    testing.expect(t, ok_out && lo.status == 200)
    me_rev, ok_mr := host.http_request_auth(addr, "GET", "/api/v1/account/me", "", tok2, context.temp_allocator)
    testing.expect(t, ok_mr && me_rev.status == 401)

    // 11. Recovery key resets password, rotates recovery key, and revokes old sessions (tok1)
    rec_body := fmt.tprintf(`{{"handle":"OrbiPilot","recovery_key":"%s","new_password":"BrandNewPassword99!"}}`, rec1)
    rc, ok_rc := host.http_request(addr, "POST", "/api/v1/auth/recover", rec_body, context.temp_allocator)
    testing.expect(t, ok_rc && rc.status == 200)
    tok3, ok_t3 := sim.json_extract_string(rc.body, "token")
    testing.expect(t, ok_t3 && len(tok3) == 64)
    me_old, ok_mo2 := host.http_request_auth(addr, "GET", "/api/v1/account/me", "", tok1, context.temp_allocator)
    testing.expect(t, ok_mo2 && me_old.status == 401)
    me_new, ok_mn2 := host.http_request_auth(addr, "GET", "/api/v1/account/me", "", tok3, context.temp_allocator)
    testing.expect(t, ok_mn2 && me_new.status == 200)

    // 12. Online backup + isolated restore preserves account & cloud save intact
    testing.expect_value(t, host.store_backup(store, bak_path), host.Store_Error.None)
    testing.expect_value(t, host.store_restore_isolated(bak_path, res_path), host.Store_Error.None)
    rst, rerr := host.store_open(res_path)
    testing.expect_value(t, rerr, host.Store_Error.None)
    defer host.store_close(rst)
    code_r, body_r := host.account_get_save_json(rst, tok3, now, context.temp_allocator)
    testing.expect(t, code_r == 200 && strings.contains(body_r, `"first_sat_name":"0RB1T-1567"`))
}
