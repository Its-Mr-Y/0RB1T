package orbit

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "host"

cleanup_db :: proc(path: string) {
	_ = os.remove(path)
	_ = os.remove(strings.concatenate({path, "-wal"}, context.temp_allocator))
	_ = os.remove(strings.concatenate({path, "-shm"}, context.temp_allocator))
}

@(test)
shared_universe_multi_agency_sync_cors_and_static_wasm :: proc(t: ^testing.T) {
	db_path := "test_shared_universe_v6.db"
	cleanup_db(db_path)
	defer cleanup_db(db_path)

	epoch := i64(1750000000)
	store, serr := host.store_open(db_path)
	testing.expect_value(t, serr, host.Store_Error.None)
	defer host.store_close(store)

	srv, ok_srv := host.server_start(store, 0, host.fixed_clock(epoch), "", "web")
	testing.expect(t, ok_srv)
	defer host.server_stop(srv)
	addr := fmt.tprintf("127.0.0.1:%d", srv.port)

	// 1. CORS preflight succeeds with 204
	opt, ok_opt := host.http_request(addr, "OPTIONS", "/api/v1/universe/action", "")
	testing.expect(t, ok_opt)
	defer delete(opt.body)
	testing.expect_value(t, opt.status, 204)

	// 2. Shared universe health advertises wasm_core + shared_sky + realsky
	uh, ok_uh := host.http_request(addr, "GET", "/api/v1/universe/health", "")
	testing.expect(t, ok_uh)
	defer delete(uh.body)
	testing.expect_value(t, uh.status, 200)
	testing.expect(t, strings.contains(uh.body, `"service":"0rb1t-universe"`))
	testing.expect(t, strings.contains(uh.body, `"wasm_core":true`))

	// 3. Static workstation UI hosting + path traversal guard
	idx, ok_idx := host.http_request_headers(addr, "GET", "/terminal/", "", "", "", context.temp_allocator, true)
	testing.expect(t, ok_idx && idx.status == 200)
	testing.expect(t, strings.contains(idx.content_type, "text/html"))
	trav, ok_tr := host.http_request(addr, "GET", "/../VERSION", "", context.temp_allocator)
	testing.expect(t, ok_tr && trav.status == 400)

	// 4. Agency A deploys a shared Jupiter relay (idempotent on retry)
	rel_body := `{"action":"deploy_relay","agency_id":"POS-ALPHA","name":"Meridian Dynamics","request_key":"rk-rel-1","designation":"ALPHA-JOVE-REL","kind":"PRB","parent":"Jupiter","a_km":920000,"e":0.01,"is_relay":1,"relay_disc":34,"dv_ms":3800}`
	r1, ok_r1 := host.http_request(addr, "POST", "/api/v1/universe/action", rel_body)
	testing.expect(t, ok_r1)
	defer delete(r1.body)
	testing.expect_value(t, r1.status, 200)
	testing.expect(t, strings.contains(r1.body, `"is_relay":true`))

	r1_dup, ok_r1d := host.http_request(addr, "POST", "/api/v1/universe/action", rel_body)
	testing.expect(t, ok_r1d)
	defer delete(r1_dup.body)
	testing.expect_value(t, r1_dup.body, r1.body)

	// 5. Agency A claims first discovery on UNID-1042; Agency B loses race cleanly
	d1, ok_d1 := host.http_request(addr, "POST", "/api/v1/universe/action",
		`{"action":"claim_discovery","agency_id":"POS-ALPHA","request_key":"rk-disc-a","object_key":"UNID-1042","unid_code":"UNID-1042","true_name":"16-Psyche-B"}`)
	testing.expect(t, ok_d1)
	defer delete(d1.body)
	testing.expect_value(t, d1.status, 200)
	testing.expect(t, strings.contains(d1.body, `"claimed":true`))

	d2, ok_d2 := host.http_request(addr, "POST", "/api/v1/universe/action",
		`{"action":"claim_discovery","agency_id":"KRONOS-OPS","name":"Kronos Orbital","request_key":"rk-disc-b","object_key":"UNID-1042","unid_code":"UNID-1042","true_name":"16-Psyche-B"}`)
	testing.expect(t, ok_d2)
	defer delete(d2.body)
	testing.expect_value(t, d2.status, 200)
	testing.expect(t, strings.contains(d2.body, `"claimed":false`))
	testing.expect(t, strings.contains(d2.body, `"owner":"POS-ALPHA"`))

	// 6. Agency B syncs craft and combined state returns both; profane designation is rejected with HTTP 400
	p_bad, ok_pb := host.http_request(addr, "POST", "/api/v1/universe/action",
		`{"action":"sync_craft","agency_id":"KRONOS-OPS","name":"Kronos Orbital","request_key":"rk-prb-bad","designation":"F.U.C.K-1","kind":"PRB","parent":"Mars","a_km":6400,"e":0.02,"is_relay":0,"dv_ms":4200}`)
	testing.expect(t, ok_pb)
	defer delete(p_bad.body)
	testing.expect_value(t, p_bad.status, 400)
	testing.expect(t, strings.contains(p_bad.body, `"ok":false`))

	p2, ok_p2 := host.http_request(addr, "POST", "/api/v1/universe/action",
		`{"action":"sync_craft","agency_id":"KRONOS-OPS","name":"Kronos Orbital","request_key":"rk-prb-b","designation":"KRONOS-VANGUARD","kind":"PRB","parent":"Mars","a_km":6400,"e":0.02,"is_relay":0,"dv_ms":4200}`)
	testing.expect(t, ok_p2)
	defer delete(p2.body)
	testing.expect_value(t, p2.status, 200)

	st_resp, ok_st := host.http_request(addr, "GET", "/api/v1/universe/state", "")
	testing.expect(t, ok_st)
	defer delete(st_resp.body)
	testing.expect_value(t, st_resp.status, 200)
	testing.expect(t, strings.contains(st_resp.body, `"POS-ALPHA"`))
	testing.expect(t, strings.contains(st_resp.body, `"KRONOS-OPS"`))
	testing.expect(t, strings.contains(st_resp.body, `"ALPHA-JOVE-REL"`))
	testing.expect(t, strings.contains(st_resp.body, `"KRONOS-VANGUARD"`))
	testing.expect(t, strings.contains(st_resp.body, `"UNID-1042"`))
}
