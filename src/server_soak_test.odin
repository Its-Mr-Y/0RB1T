package orbit

import "core:fmt"
import "core:net"
import "core:os"
import "core:strings"
import "core:testing"
import "core:thread"
import "core:time"
import "host"
import "sim"

// =========================================================================
// 0RB1T v6 CONCURRENT SERVER SOAK & HARDENING VERIFICATION
// Hammers a live multi-worker HTTP/1.1 + SQLite WAL server concurrently across
// Shared Sky races, idempotent relay tolls, accounts/saves, Real-Sky ETag/304,
// HEAD/301/100-continue, static WASM serving, and live online VACUUM backups.
// =========================================================================

@(private="file")
Soak_Worker_Ctx :: struct {
	worker_id:     int,
	addr:          string,
	realsky_etag:  string,
	relay_key:     string,
	token:         string,
	total_reqs:    int,
	failures:      int,
	claims_won:    int,
	tolls_paid:    i64,
	not_mods:      int,
	wasm_hits:     int,
}

@(private="file")
server_soak_worker :: proc(data: rawptr) {
	ctx := cast(^Soak_Worker_Ctx)data
	defer free_all(context.temp_allocator)
	ag := fmt.aprintf("SOAK-AG-%d", ctx.worker_id)
	defer delete(ag)

	// 1. Register agency in Shared Sky
	{
		body := fmt.tprintf(`{{"action":"register_agency","agency_id":"%s","name":"Soak Agency %d","funds_usd":5000000}}`, ag, ctx.worker_id)
		r, ok := host.http_request(ctx.addr, "POST", "/api/v1/universe/action", body, context.temp_allocator)
		ctx.total_reqs += 1
		if !ok || r.status != 200 { ctx.failures += 1 }
	}

	// 2. Race all 8 workers to claim the exact same 12 UNID discoveries + pay idempotent relay tolls + poll state & Real-Sky
	for i in 0 ..< 12 {
		// Atomic discovery race (all workers claim OBJ-RACE-0..11; exactly 1 must win per object!)
		disc_body := fmt.tprintf(
			`{{"action":"claim_discovery","agency_id":"%s","request_key":"disc-%s-%d","object_key":"OBJ-RACE-%d","unid_code":"UNID-%04d","true_name":"AST-RACE-%d","parent_body":"Sun"}}`,
			ag, ag, i, i, 7000 + i, i)
		rd, ok_d := host.http_request(ctx.addr, "POST", "/api/v1/universe/action", disc_body, context.temp_allocator)
		ctx.total_reqs += 1
		if !ok_d || rd.status != 200 {
			ctx.failures += 1
		} else if strings.contains(rd.body, `"claimed":true`) {
			ctx.claims_won += 1
		}

		// Sync craft (256+ total actions also exercises periodic retention pruning!)
		sync_body := fmt.tprintf(
			`{{"action":"sync_craft","agency_id":"%s","request_key":"craft-%s-%d","designation":"PROBE-%d-%d","parent":"Mars","a_km":7200,"e":0.02}}`,
			ag, ag, i, ctx.worker_id, i)
		rs, ok_s := host.http_request(ctx.addr, "POST", "/api/v1/universe/action", sync_body, context.temp_allocator)
		ctx.total_reqs += 1
		if !ok_s || rs.status != 200 { ctx.failures += 1 }

		// Pay relay toll twice with the SAME request_key (must credit EXACTLY once!)
		if i < 4 {
			amt := i64(5_000 + ctx.worker_id * 500)
			toll_body := fmt.tprintf(
				`{{"action":"pay_relay_toll","agency_id":"%s","request_key":"toll-%s-%d","relay_sync_key":"%s","amount_usd":%d,"op_kind":"SOAK_ROUTING"}}`,
				ag, ag, i, ctx.relay_key, amt)
			rt1, ok_t1 := host.http_request(ctx.addr, "POST", "/api/v1/universe/action", toll_body, context.temp_allocator)
			rt2, ok_t2 := host.http_request(ctx.addr, "POST", "/api/v1/universe/action", toll_body, context.temp_allocator)
			ctx.total_reqs += 2
			if !ok_t1 || rt1.status != 200 || !ok_t2 || rt2.status != 200 || rt1.body != rt2.body {
				ctx.failures += 1
			} else {
				ctx.tolls_paid += amt
			}
		}

		// Fast stat-only Real-Sky 304 Not Modified check
		rr, ok_r := host.http_request_headers(ctx.addr, "GET", "/api/v1/realsky", "", "", ctx.realsky_etag, context.temp_allocator)
		ctx.total_reqs += 1
		if !ok_r || rr.status != 304 { ctx.failures += 1 } else { ctx.not_mods += 1 }

		// Shared Sky state poll
		rst, ok_st := host.http_request(ctx.addr, "GET", fmt.tprintf("/api/v1/universe/state?agency_id=%s", ag), "", context.temp_allocator)
		ctx.total_reqs += 1
		if !ok_st || rst.status != 200 || !strings.contains(rst.body, `"ok":true`) { ctx.failures += 1 }

		// Authenticated cloud save read & HEAD health probe
		if i % 3 == 0 {
			rh, ok_h := host.http_request(ctx.addr, "HEAD", "/api/v1/universe/health", "", context.temp_allocator)
			ctx.total_reqs += 1
			if !ok_h || rh.status != 200 || len(rh.body) != 0 { ctx.failures += 1 }

			rm, ok_m := host.http_request_auth(ctx.addr, "GET", "/api/v1/account/me", "", ctx.token, context.temp_allocator)
			ctx.total_reqs += 1
			if !ok_m || rm.status != 200 { ctx.failures += 1 }
		}

		// Static WASM check (sample once per worker)
		if i == 0 {
			rw, ok_w := host.http_request_headers(ctx.addr, "GET", "/terminal/0rb1t-core.wasm", "", "", "", context.temp_allocator)
			ctx.total_reqs += 1
			if !ok_w || rw.status != 200 || rw.content_type != "application/wasm" || len(rw.body) < 100_000 {
				ctx.failures += 1
			} else {
				ctx.wasm_hits += 1
			}
		}

		free_all(context.temp_allocator)
	}
}

@(private="file")
send_raw_http :: proc(addr, raw_req: string, allocator := context.temp_allocator) -> (string, bool) {
	sock, err := net.dial_tcp_from_hostname_and_port_string(addr)
	if err != nil { return "", false }
	defer net.close(sock)
	_ = net.set_option(sock, .Receive_Timeout, 5 * time.Second)
	_ = net.set_option(sock, .Send_Timeout, 5 * time.Second)
	data := transmute([]byte)raw_req
	sent := 0
	for sent < len(data) {
		n, serr := net.send_tcp(sock, data[sent:])
		if n <= 0 || serr != nil { return "", false }
		sent += n
	}
	buf: [dynamic]byte
	defer delete(buf)
	chunk: [4096]byte
	for {
		n, rerr := net.recv_tcp(sock, chunk[:])
		if n > 0 { append(&buf, ..chunk[:n]) }
		if n <= 0 || rerr != nil { break }
	}
	return strings.clone(string(buf[:]), allocator), true
}

@(private="file")
send_expect_100_continue :: proc(addr, headers, body: string, allocator := context.temp_allocator) -> (got_100: bool, final_resp: string, ok: bool) {
	sock, err := net.dial_tcp_from_hostname_and_port_string(addr)
	if err != nil { return false, "", false }
	defer net.close(sock)
	_ = net.set_option(sock, .Receive_Timeout, 5 * time.Second)
	_ = net.set_option(sock, .Send_Timeout, 5 * time.Second)

	h_bytes := transmute([]byte)headers
	if n, serr := net.send_tcp(sock, h_bytes); n != len(h_bytes) || serr != nil {
		return false, "", false
	}

	// Read interim HTTP/1.1 100 Continue response before streaming body
	pre: [256]byte
	pn, perr := net.recv_tcp(sock, pre[:])
	if pn <= 0 || perr != nil { return false, "", false }
	got_100 = strings.contains(string(pre[:pn]), "100 Continue")

	b_bytes := transmute([]byte)body
	if n, serr := net.send_tcp(sock, b_bytes); n != len(b_bytes) || serr != nil {
		return got_100, "", false
	}

	buf: [dynamic]byte
	defer delete(buf)
	chunk: [4096]byte
	for {
		n, rerr := net.recv_tcp(sock, chunk[:])
		if n > 0 { append(&buf, ..chunk[:n]) }
		if n <= 0 || rerr != nil { break }
	}
	return got_100, strings.clone(string(buf[:]), allocator), true
}

@(test)
v6_server_hardening_and_concurrent_soak :: proc(t: ^testing.T) {
	db_path := "test_v6_server_soak.db"
	bak_path := "test_v6_server_soak_bak.db"
	rst_path := "test_v6_server_soak_restored.db"
	rs_path := "test_v6_realsky.json"
	cleanup_db(db_path)
	cleanup_db(bak_path)
	cleanup_db(rst_path)
	_ = os.remove(rs_path)
	defer {
		cleanup_db(db_path)
		cleanup_db(bak_path)
		cleanup_db(rst_path)
		_ = os.remove(rs_path)
	}

	_ = os.write_entire_file(rs_path, string(sim.REALSKY_BAKED_JSON))

	store, serr := host.store_open(db_path)
	testing.expect_value(t, serr, host.Store_Error.None)
	defer host.store_close(store)

	srv, ok := host.server_start(store, 0, host.fixed_clock(1_785_000_000), rs_path, "web")
	testing.expect(t, ok, "server_start failed")
	defer host.server_stop(srv)
	addr := fmt.tprintf("127.0.0.1:%d", srv.port)

	// 1. Verify HTTP/1.1 hardening: HEAD /health, 301 /terminal -> /terminal/, malformed Content-Length
	{
		rh, ok_h := host.http_request_headers(addr, "HEAD", "/health", "", "", "", context.temp_allocator)
		testing.expect(t, ok_h && rh.status == 200 && len(rh.body) == 0, "HEAD /health must return 200 with empty body")

		rd, ok_d := host.http_request_headers(addr, "GET", "/terminal", "", "", "", context.temp_allocator)
		testing.expect(t, ok_d && rd.status == 301 && rd.location == "/terminal/", "GET /terminal must 301 redirect to /terminal/")

		bad_cl, ok_b := send_raw_http(addr, "POST /api/v1/universe/action HTTP/1.1\r\nHost: localhost\r\nContent-Length: -5\r\nConnection: close\r\n\r\n")
		testing.expect(t, ok_b && strings.contains(bad_cl, "400 Bad Request"), "negative Content-Length must return 400")
	}

	// 2. Seed owner relay + test account + verify two-phase Expect: 100-continue cloud save PUT
	relay_key := "SOAK-OWNER:JOVE-RELAY-1"
	{
		r_rel, ok_r := host.http_request(addr, "POST", "/api/v1/universe/action",
			`{"action":"deploy_relay","agency_id":"SOAK-OWNER","request_key":"seed-rel-1","sync_key":"SOAK-OWNER:JOVE-RELAY-1","designation":"JOVE-RELAY-1","parent":"Jupiter","a_km":900000,"is_relay":1,"relay_disc":35}`,
			context.temp_allocator)
		testing.expect(t, ok_r && r_rel.status == 200, "deploy_relay seed failed")
	}

	r_reg, ok_reg := host.http_request(addr, "POST", "/api/v1/auth/register",
		`{"handle":"SoakDirector","password":"super-secret-password-99"}`, context.temp_allocator)
	testing.expect(t, ok_reg && r_reg.status == 201, "register failed")
	tok, ok_tok := host.json_extract_string(r_reg.body, "token")
	testing.expect(t, ok_tok && len(tok) >= 32, "expected session token")

	{
		save_body := `{"app_version":"v6","sim_now_s":1785000000,"funds_usd":4900000,"expected_revision":0,"save":{"schema":6,"seed":2026,"nowS":1785000000}}`
		hdrs_100 := fmt.tprintf(
			"PUT /api/v1/account/save HTTP/1.1\r\nHost: %s\r\nAuthorization: Bearer %s\r\nExpect: 100-continue\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n",
			addr, tok, len(save_body))
		got_100, resp_100, ok_100 := send_expect_100_continue(addr, hdrs_100, save_body)
		testing.expect(t, ok_100 && got_100 && strings.contains(resp_100, "200 OK"),
			"Expect: 100-continue PUT must reply 100 Continue then 200 OK")
	}

	// Fetch live Real-Sky ETag once
	r_rs, ok_rs := host.http_request_headers(addr, "GET", "/api/v1/realsky", "", "", "", context.temp_allocator)
	testing.expect(t, ok_rs && r_rs.status == 200 && len(r_rs.etag) > 0, "GET /api/v1/realsky failed")
	realsky_etag := strings.clone(r_rs.etag)
	defer delete(realsky_etag)

	// 3. Launch 8 concurrent soak threads + run live online SQLite WAL backup mid-flight!
	N_WORKERS :: 8
	ctxs: [N_WORKERS]Soak_Worker_Ctx
	thrs: [N_WORKERS]^thread.Thread
	for i in 0 ..< N_WORKERS {
		ctxs[i] = Soak_Worker_Ctx{
			worker_id    = i,
			addr         = addr,
			realsky_etag = realsky_etag,
			relay_key    = relay_key,
			token        = tok,
		}
		thrs[i] = thread.create_and_start_with_data(&ctxs[i], server_soak_worker)
	}

	// Trigger live online SQLite VACUUM INTO backup WHILE all 8 HTTP workers are hammering SQLite!
	time.sleep(20 * time.Millisecond)
	bak_err := host.store_backup(store, bak_path)
	testing.expect_value(t, bak_err, host.Store_Error.None)

	total_reqs := 0
	total_failures := 0
	total_claims_won := 0
	total_tolls_paid: i64 = 0
	total_304 := 0
	total_wasm := 0
	for i in 0 ..< N_WORKERS {
		thread.join(thrs[i])
		thread.destroy(thrs[i])
		total_reqs += ctxs[i].total_reqs
		total_failures += ctxs[i].failures
		total_claims_won += ctxs[i].claims_won
		total_tolls_paid += ctxs[i].tolls_paid
		total_304 += ctxs[i].not_mods
		total_wasm += ctxs[i].wasm_hits
	}

	testing.expect_value(t, total_failures, 0)
	testing.expect_value(t, total_claims_won, 12) // Exactly 1 winner per contended UNID!
	testing.expect_value(t, total_304, N_WORKERS * 12)
	testing.expect_value(t, total_wasm, N_WORKERS)

	// 4. Verify strict cross-agency USD conservation on relay tolls
	r_fin, ok_f := host.http_request(addr, "GET", "/api/v1/universe/state?agency_id=SOAK-OWNER", "", context.temp_allocator)
	testing.expect(t, ok_f && r_fin.status == 200, "final universe state failed")
	owner_pending, ok_p := host.json_extract_i64(r_fin.body, "my_pending_tolls_usd")
	testing.expect(t, ok_p && owner_pending == total_tolls_paid,
		fmt.tprintf("USD toll conservation failed: expected %d, got %d", total_tolls_paid, owner_pending))

	// 5. Verify live health metrics incremented accurately
	r_hlth, ok_hl := host.http_request(addr, "GET", "/api/v1/universe/health", "", context.temp_allocator)
	testing.expect(t, ok_hl && r_hlth.status == 200, "final health check failed")
	served_cnt, ok_sc := host.json_extract_i64(r_hlth.body, "requests_served")
	testing.expect(t, ok_sc && int(served_cnt) >= total_reqs, "requests_served counter mismatch")

	// 6. Verify isolated restore + PRAGMA integrity_check on the live online backup!
	rst_err := host.store_restore_isolated(bak_path, rst_path)
	testing.expect_value(t, rst_err, host.Store_Error.None)

	fmt.printf("V6 SERVER SOAK OK: %d concurrent HTTP reqs across %d workers | 0 failures | 12/12 atomic discoveries | $%d exact relay tolls | %d stat-only 304s | online VACUUM backup verified\n",
		total_reqs, N_WORKERS, total_tolls_paid, total_304)
}
