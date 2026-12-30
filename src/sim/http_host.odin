package sim

import "core:fmt"
import "core:net"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"

MAX_HTTP_HEADER_BYTES :: 16_384
MAX_HTTP_BODY_BYTES   :: 4_194_304 // 4 MiB cap for full 1,540+ object cloud saves
AUTH_RATE_LIMIT_MAX   :: 25
AUTH_RATE_WINDOW_S    :: i64(300)  // 25 auth requests per 5 minutes per IP

HTTP_Response :: struct {
    status: int,
    body:   string,
}

@(private="file")
Rate_Entry :: struct {
    ip_buf:   [64]byte,
    ip_len:   int,
    window_s: i64,
    count:    int,
}

Station_Server :: struct {
    store:      ^Station_Store,
    listener:   net.TCP_Socket,
    port:       int,
    clk_mu:     sync.Mutex,
    clk:        Clock,
    running:    bool,
    worker:     ^thread.Thread,
    rl_mu:      sync.Mutex,
    rate_ring:  [64]Rate_Entry,
    rate_next:  int,
}

server_set_clock :: proc(srv: ^Station_Server, clk: Clock) {
    sync.mutex_lock(&srv.clk_mu)
    srv.clk = clk
    sync.mutex_unlock(&srv.clk_mu)
}

server_now :: proc(srv: ^Station_Server) -> i64 {
    sync.mutex_lock(&srv.clk_mu)
    c := srv.clk
    sync.mutex_unlock(&srv.clk_mu)
    return read_clock(c)
}

@(private="file")
check_auth_rate_limit :: proc(srv: ^Station_Server, client_ip: string, now_s: i64) -> bool {
    if srv == nil || len(client_ip) == 0 { return true }
    sync.mutex_lock(&srv.rl_mu)
    defer sync.mutex_unlock(&srv.rl_mu)

    for &e in srv.rate_ring {
        if e.ip_len > 0 && string(e.ip_buf[:e.ip_len]) == client_ip {
            if now_s - e.window_s >= AUTH_RATE_WINDOW_S {
                e.window_s = now_s
                e.count = 1
                return true
            }
            if e.count >= AUTH_RATE_LIMIT_MAX {
                return false
            }
            e.count += 1
            return true
        }
    }
    slot := srv.rate_next % len(srv.rate_ring)
    srv.rate_next += 1
    entry := Rate_Entry{
        window_s = now_s,
        count    = 1,
    }
    n := min(len(client_ip), len(entry.ip_buf))
    copy(entry.ip_buf[:n], transmute([]byte)client_ip[:n])
    entry.ip_len = n
    srv.rate_ring[slot] = entry
    return true
}

// JSON string extractor supporting backslash escapes (`\"`, `\\`, `\n`, `\r`, `\t`).
json_extract_string :: proc(body, key: string, allocator := context.temp_allocator) -> (string, bool) {
    needle := fmt.tprintf(`"%s"`, key)
    search_off := 0
    for search_off < len(body) {
        rel := strings.index(body[search_off:], needle)
        if rel < 0 { return "", false }
        pos := search_off + rel + len(needle)
        for pos < len(body) && (body[pos] == ' ' || body[pos] == '\t' || body[pos] == '\r' || body[pos] == '\n') {
            pos += 1
        }
        if pos >= len(body) || body[pos] != ':' {
            search_off = search_off + rel + len(needle)
            continue
        }
        pos += 1
        for pos < len(body) && (body[pos] == ' ' || body[pos] == '\t' || body[pos] == '\r' || body[pos] == '\n') {
            pos += 1
        }
        if pos >= len(body) || body[pos] != '"' { return "", false }
        pos += 1
        b: strings.Builder
        strings.builder_init(&b, allocator)
        for pos < len(body) {
            ch := body[pos]
            if ch == '\\' && pos + 1 < len(body) {
                nxt := body[pos + 1]
                switch nxt {
                case '"':  strings.write_byte(&b, '"')
                case '\\': strings.write_byte(&b, '\\')
                case '/':  strings.write_byte(&b, '/')
                case 'n':  strings.write_byte(&b, '\n')
                case 'r':  strings.write_byte(&b, '\r')
                case 't':  strings.write_byte(&b, '\t')
                case:      strings.write_byte(&b, nxt)
                }
                pos += 2
                continue
            }
            if ch == '"' {
                return strings.to_string(b), true
            }
            strings.write_byte(&b, ch)
            pos += 1
        }
        strings.builder_destroy(&b)
        return "", false
    }
    return "", false
}

json_extract_i64 :: proc(body, key: string) -> (i64, bool) {
    needle := fmt.tprintf(`"%s"`, key)
    idx := strings.index(body, needle)
    if idx < 0 { return 0, false }
    rest := body[idx + len(needle):]
    colon := strings.index_byte(rest, ':')
    if colon < 0 { return 0, false }
    rest = strings.trim_left_space(rest[colon + 1:])
    end := 0
    if end < len(rest) && rest[end] == '-' { end += 1 }
    for end < len(rest) && rest[end] >= '0' && rest[end] <= '9' { end += 1 }
    if end == 0 || (end == 1 && rest[0] == '-') { return 0, false }
    if end < len(rest) {
        ch := rest[end]
        if ch != ',' && ch != '}' && ch != ']' && ch != ' ' && ch != '\t' && ch != '\r' && ch != '\n' {
            return 0, false
        }
    }
    return strconv.parse_i64_of_base(rest[:end], 10)
}

json_extract_f64 :: proc(body, key: string) -> (f64, bool) {
    needle := fmt.tprintf(`"%s"`, key)
    idx := strings.index(body, needle)
    if idx < 0 { return 0, false }
    rest := body[idx + len(needle):]
    colon := strings.index_byte(rest, ':')
    if colon < 0 { return 0, false }
    rest = strings.trim_left_space(rest[colon + 1:])
    end := 0
    for end < len(rest) {
        ch := rest[end]
        if (ch >= '0' && ch <= '9') || ch == '-' || ch == '+' || ch == '.' || ch == 'e' || ch == 'E' {
            end += 1
        } else {
            break
        }
    }
    if end == 0 { return 0, false }
    return strconv.parse_f64(rest[:end])
}

@(private)
status_reason :: proc(code: int) -> string {
    switch code {
    case 200: return "OK"
    case 201: return "Created"
    case 204: return "No Content"
    case 400: return "Bad Request"
    case 401: return "Unauthorized"
    case 404: return "Not Found"
    case 409: return "Conflict"
    case 413: return "Payload Too Large"
    case 422: return "Unprocessable Entity"
    case 429: return "Too Many Requests"
    case:     return "Internal Server Error"
    }
}

@(private="file")
cors_origin_for :: proc(req_origin, path: string) -> string {
    if len(req_origin) > 0 {
        if req_origin == "https://0rb1t.mr-y.dev" ||
           req_origin == "https://app.0rb1t.mr-y.dev" ||
           req_origin == "https://opengame.io" ||
           strings.has_prefix(req_origin, "http://127.0.0.1:") ||
           strings.has_prefix(req_origin, "http://localhost:") ||
           (strings.has_prefix(req_origin, "https://") && strings.has_suffix(req_origin, ".opengame.io")) ||
           (strings.has_prefix(req_origin, "https://") && strings.has_suffix(req_origin, ".opengame.dev")) {
            return req_origin
        }
    }
    // Keep wildcard for public non-account routes so legacy clients keep working
    if strings.has_prefix(path, "/api/v1/auth/") || strings.has_prefix(path, "/api/v1/account/") {
        return "https://0rb1t.mr-y.dev"
    }
    return "*"
}

@(private)
dispatch_http :: proc(srv: ^Station_Server, method, target, body, bearer_token, client_ip: string, allocator := context.temp_allocator) -> HTTP_Response {
    path := target
    query := ""
    if q := strings.index_byte(target, '?'); q >= 0 {
        path = target[:q]
        query = target[q + 1:]
    }
    now := server_now(srv)

    if method == "OPTIONS" {
        return HTTP_Response{204, strings.clone("", allocator)}
    }

    if method == "GET" && path == "/health" {
        return HTTP_Response{200, fmt.aprintf(`{{"ok":true,"version":"%s","sqlite":"%s"}}`, ORBIT_VERSION, sqlite_version_string(), allocator = allocator)}
    }

    // Shared 0RB1T multiplayer universe routes (CORS-enabled for 0RB1T.MR-Y.DEV & local terminal)
    if method == "GET" && path == "/api/v1/universe/health" {
        return HTTP_Response{200, fmt.aprintf(`{{"ok":true,"service":"0rb1t-universe","version":"%s","sqlite":"%s","accounts":true,"serverTimeS":%d}}`,
            ORBIT_VERSION, sqlite_version_string(), now, allocator = allocator)}
    }
    if method == "GET" && path == "/api/v1/universe/state" {
        code, resp, _ := shared_universe_state_json(srv.store, now, allocator)
        return HTTP_Response{code, resp}
    }
    if method == "POST" && path == "/api/v1/universe/action" {
        act, _ := json_extract_string(body, "action")
        aid, _ := json_extract_string(body, "agency_id")
        rkey, _ := json_extract_string(body, "request_key")
        code, resp, _ := shared_universe_apply_action(srv.store, act, aid, rkey, body, now, allocator)
        return HTTP_Response{code, resp}
    }

    // Player Accounts & Cloud Progress Sync routes (self-hosted Proxmox SQLite WAL)
    if strings.has_prefix(path, "/api/v1/auth/") {
        if method == "POST" && path == "/api/v1/auth/logout" {
            code, resp := account_logout_json(srv.store, bearer_token, allocator)
            return HTTP_Response{code, resp}
        }
        if !check_auth_rate_limit(srv, client_ip, now) {
            return HTTP_Response{429, strings.clone(`{"ok":false,"error":"rate_limited","message":"Too many auth attempts. Wait a few minutes and try again."}`, allocator)}
        }
        if method == "POST" && path == "/api/v1/auth/register" {
            code, resp := account_register_json(srv.store, body, now, allocator)
            return HTTP_Response{code, resp}
        }
        if method == "POST" && path == "/api/v1/auth/login" {
            code, resp := account_login_json(srv.store, body, now, allocator)
            return HTTP_Response{code, resp}
        }
        if method == "POST" && path == "/api/v1/auth/recover" {
            code, resp := account_recover_json(srv.store, body, now, allocator)
            return HTTP_Response{code, resp}
        }
    }

    if path == "/api/v1/account/me" && method == "GET" {
        code, resp := account_me_json(srv.store, bearer_token, now, allocator)
        return HTTP_Response{code, resp}
    }
    if path == "/api/v1/account/save" && method == "GET" {
        code, resp := account_get_save_json(srv.store, bearer_token, now, allocator)
        return HTTP_Response{code, resp}
    }
    if path == "/api/v1/account/save" && (method == "PUT" || method == "POST") {
        code, resp := account_put_save_json(srv.store, bearer_token, body, now, allocator)
        return HTTP_Response{code, resp}
    }

    // POST /v1/stations -> create station
    if method == "POST" && path == "/v1/stations" {
        sid, ok_s := json_extract_string(body, "station_id")
        ins_str, ok_i := json_extract_string(body, "first")
        if !ok_s || !ok_i {
            return HTTP_Response{400, strings.clone(`{"error":"station_id and first required"}`, allocator)}
        }
        ins, ok_p := parse_instrument(ins_str)
        if !ok_p || ins == .Burst {
            return HTTP_Response{400, strings.clone(`{"error":"first must be camera or radio"}`, allocator)}
        }
        callsign, _ := json_extract_string(body, "callsign")
        epoch, has_ep := json_extract_i64(body, "epoch")
        if !has_ep { epoch = now }
        probes_i64, has_pr := json_extract_i64(body, "probes")
        probes := has_pr ? int(probes_i64) : 1
        ang_i64, has_ang := json_extract_i64(body, "station_angle_deg")
        angle := has_ang ? f64(ang_i64) : 0.0
        err := store_create_station(srv.store, sid, callsign, epoch, ins, probes, angle)
        if err == .Already_Exists {
            return HTTP_Response{409, strings.clone(`{"error":"station_already_exists"}`, allocator)}
        }
        if err != .None {
            return HTTP_Response{500, strings.clone(`{"error":"create_failed"}`, allocator)}
        }
        return HTTP_Response{201, fmt.aprintf(`{{"ok":true,"station_id":"%s","epoch":%d}}`, json_escape(sid), epoch, allocator = allocator)}
    }

    // POST /v1/relays/book -> exclusive relay slot reservation with conflict alternative
    if method == "POST" && path == "/v1/relays/book" {
        rid, ok_r := json_extract_string(body, "relay_id")
        sid, ok_s := json_extract_string(body, "station_id")
        pld, ok_p := json_extract_string(body, "payload")
        rk, ok_k  := json_extract_string(body, "request_key")
        slot, ok_sl := json_extract_i64(body, "slot_start")
        if !ok_r || !ok_s || !ok_p || !ok_k || !ok_sl {
            return HTTP_Response{400, strings.clone(`{"error":"relay_id, station_id, payload, request_key, slot_start required"}`, allocator)}
        }
        res, berr := store_book_relay_slot(srv.store, rid, slot, sid, pld, rk, now, context.temp_allocator)
        if berr != .None {
            return HTTP_Response{500, strings.clone(`{"error":"relay_booking_failed"}`, allocator)}
        }
        code := res.booked ? 200 : 409
        resp := fmt.aprintf(
            `{{"booked":%s,"relay_id":"%s","requested_slot":%d,"booked_slot":%d,"owner":"%s","alternative_slot":%d,"message":"%s"}}`,
            res.booked ? "true" : "false", json_escape(res.relay_id), res.requested_slot, res.booked_slot,
            json_escape(res.owner_station_id), res.alternative_slot, json_escape(res.message), allocator = allocator)
        return HTTP_Response{code, resp}
    }

    // GET /v1/shared/choir-ridge -> triangulation status across published bearings
    if method == "GET" && path == "/v1/shared/choir-ridge" {
        cr := store_triangulate_choir_ridge(srv.store, context.temp_allocator)
        resp := fmt.aprintf(
            `{{"located":%s,"solo_with_observatory":%s,"contributor_a":"%s","contributor_b":"%s","separation_deg":%.2f,"lat":%.2f,"lon":%.2f}}`,
            cr.located ? "true" : "false", cr.solo_with_observatory ? "true" : "false",
            json_escape(cr.contributor_a), json_escape(cr.contributor_b),
            cr.separation_deg, cr.choir_ridge_lat_deg, cr.choir_ridge_lon_deg, allocator = allocator)
        return HTTP_Response{200, resp}
    }

    // Routes under /v1/stations/{id}/...
    if strings.has_prefix(path, "/v1/stations/") {
        rest := path[len("/v1/stations/"):]
        slash := strings.index_byte(rest, '/')
        if slash <= 0 {
            return HTTP_Response{404, strings.clone(`{"error":"not_found"}`, allocator)}
        }
        sid := rest[:slash]
        sub := rest[slash + 1:]

        if method == "GET" && sub == "snapshot" {
            code, resp, _ := store_snapshot_json(srv.store, sid, now, allocator)
            return HTTP_Response{code, resp}
        }
        if method == "GET" && sub == "events" {
            after_seq: i64 = 0
            if strings.has_prefix(query, "after=") {
                if v, ok := strconv.parse_i64_of_base(query[6:], 10); ok && v >= 0 {
                    after_seq = v
                }
            }
            code, resp, _ := store_poll_events_json(srv.store, sid, after_seq, now, allocator)
            return HTTP_Response{code, resp}
        }
        if method == "POST" && sub == "plans" {
            rkey, ok_k := json_extract_string(body, "request_key")
            ins_str, ok_i := json_extract_string(body, "instrument")
            orb_i64, ok_o := json_extract_i64(body, "orbit")
            send_i64, has_s := json_extract_i64(body, "send")
            if !ok_k || !ok_i || !ok_o {
                return HTTP_Response{400, strings.clone(`{"error":"request_key, orbit, instrument required"}`, allocator)}
            }
            ins, ok_p := parse_instrument(ins_str)
            if !ok_p {
                return HTTP_Response{400, strings.clone(`{"error":"invalid_instrument"}`, allocator)}
            }
            send_val := has_s ? int(send_i64) : 0
            code, resp, _ := store_submit_plan(srv.store, sid, rkey, int(orb_i64), ins, send_val, now, "wren-01", allocator)
            return HTTP_Response{code, resp}
        }
        if method == "POST" && sub == "preview" {
            ins_str, ok_i := json_extract_string(body, "instrument")
            send_i64, ok_s := json_extract_i64(body, "send")
            if !ok_i || !ok_s {
                return HTTP_Response{400, strings.clone(`{"error":"instrument and send required"}`, allocator)}
            }
            ins, ok_p := parse_instrument(ins_str)
            if !ok_p || send_i64 < 0 || send_i64 > MAX_SEND {
                return HTTP_Response{400, strings.clone(`{"error":"invalid_preview_args"}`, allocator)}
            }
            fc := forecast(ins, int(send_i64))
            resp := fmt.aprintf(
                `{{"instrument":"%s","send":%d,"result":"%v","arrival":%d,"ack":%d,"ack_pending":%s,"projected_charge":%d,"header":%d,"complete":%d,"latest_send":%d}}`,
                instrument_name(fc.sensor), fc.sent, fc.result, fc.arrival, fc.ack,
                fc.ack_pending ? "true" : "false", fc.projected_charge, fc.header, fc.complete, fc.latest_send,
                allocator = allocator)
            return HTTP_Response{200, resp}
        }
        if method == "POST" && sub == "publish" {
            oid, ok_o := json_extract_string(body, "obs_id")
            if !ok_o {
                return HTTP_Response{400, strings.clone(`{"error":"obs_id required"}`, allocator)}
            }
            perr := store_publish_observation(srv.store, sid, oid, now)
            if perr == .Not_Found {
                return HTTP_Response{404, strings.clone(`{"error":"observation_not_delivered_or_not_owned"}`, allocator)}
            }
            if perr != .None {
                return HTTP_Response{500, strings.clone(`{"error":"publish_failed"}`, allocator)}
            }
            return HTTP_Response{200, fmt.aprintf(`{{"ok":true,"published":"%s"}}`, json_escape(oid), allocator = allocator)}
        }
        if method == "POST" && sub == "observatory" {
            oid, oerr := store_request_observatory_bearing(srv.store, sid, now)
            if oerr == .Not_Found {
                return HTTP_Response{404, strings.clone(`{"error":"station_not_found"}`, allocator)}
            }
            if oerr != .None {
                return HTTP_Response{500, strings.clone(`{"error":"observatory_failed"}`, allocator)}
            }
            defer delete(oid)
            return HTTP_Response{200, fmt.aprintf(`{{"ok":true,"observatory_obs_id":"%s"}}`, json_escape(oid), allocator = allocator)}
        }
        if method == "POST" && sub == "maneuver" {
            rk, ok_k := json_extract_string(body, "request_key")
            dv_i64, ok_d := json_extract_i64(body, "dv_ms")
            if !ok_k || !ok_d {
                return HTTP_Response{400, strings.clone(`{"error":"request_key and dv_ms required"}`, allocator)}
            }
            mf, code, _ := store_apply_maneuver(srv.store, sid, rk, f64(dv_i64), now, allocator)
            resp := fmt.aprintf(
                `{{"status":"%v","before_radius_km":%.2f,"after_radius_km":%.2f,"before_period_s":%.2f,"after_period_s":%.2f,"projected_charge":%d,"recovery_dv_ms":%.2f}}`,
                mf.status, mf.before_radius_km, mf.after_radius_km, mf.before_period_s, mf.after_period_s,
                mf.projected_charge_wh, mf.recovery_dv_ms, allocator = allocator)
            return HTTP_Response{code, resp}
        }
    }

    return HTTP_Response{404, strings.clone(`{"error":"not_found"}`, allocator)}
}

@(private="file")
send_all_tcp :: proc(sock: net.TCP_Socket, data: []byte) {
    sent := 0
    for sent < len(data) {
        n, serr := net.send_tcp(sock, data[sent:])
        if n <= 0 || serr != nil { break }
        sent += n
    }
}

@(private)
handle_client :: proc(srv: ^Station_Server, client: net.TCP_Socket, remote_ip := "127.0.0.1") {
    defer net.close(client)
    defer free_all(context.temp_allocator)

    _ = net.set_option(client, .Receive_Timeout, 5 * time.Second)
    _ = net.set_option(client, .Send_Timeout, 5 * time.Second)

    raw := make([dynamic]byte, 0, 4096)
    defer delete(raw)
    chunk: [8192]byte

    header_end := -1
    content_len := 0
    bearer_token := ""
    req_origin := ""
    fwd_ip := ""

    for len(raw) < MAX_HTTP_HEADER_BYTES + MAX_HTTP_BODY_BYTES {
        n, rerr := net.recv_tcp(client, chunk[:])
        if n <= 0 || rerr != nil { break }
        append(&raw, ..chunk[:n])
        if header_end < 0 {
            if len(raw) > MAX_HTTP_HEADER_BYTES {
                wire := "HTTP/1.1 431 Request Header Fields Too Large\r\nContent-Type: application/json\r\nContent-Length: 31\r\nConnection: close\r\n\r\n{\"error\":\"headers_too_large\"}"
                send_all_tcp(client, transmute([]byte)wire)
                return
            }
            if idx := strings.index(string(raw[:]), "\r\n\r\n"); idx >= 0 {
                header_end = idx + 4
                hdrs := string(raw[:idx])
                for line in strings.split_lines(hdrs, context.temp_allocator) {
                    colon := strings.index_byte(line, ':')
                    if colon <= 0 { continue }
                    hkey := strings.to_lower(strings.trim_space(line[:colon]), context.temp_allocator)
                    hval := strings.trim_space(line[colon + 1:])
                    if hkey == "content-length" {
                        if v, ok := strconv.parse_int(hval, 10); ok && v > 0 {
                            content_len = v
                        }
                    } else if hkey == "authorization" {
                        if len(hval) > 7 && strings.to_lower(hval[:7], context.temp_allocator) == "bearer " {
                            bearer_token = strings.clone(strings.trim_space(hval[7:]), context.temp_allocator)
                        }
                    } else if hkey == "origin" {
                        req_origin = strings.clone(hval, context.temp_allocator)
                    } else if hkey == "x-real-ip" && len(fwd_ip) == 0 {
                        fwd_ip = strings.clone(hval, context.temp_allocator)
                    } else if hkey == "x-forwarded-for" && len(fwd_ip) == 0 {
                        first_ip := hval
                        if comma := strings.index_byte(hval, ','); comma > 0 {
                            first_ip = strings.trim_space(hval[:comma])
                        }
                        fwd_ip = strings.clone(first_ip, context.temp_allocator)
                    }
                }
                if content_len > MAX_HTTP_BODY_BYTES {
                    wire := "HTTP/1.1 413 Payload Too Large\r\nContent-Type: application/json\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: 32\r\nConnection: close\r\n\r\n{\"error\":\"payload_too_large\"}"
                    send_all_tcp(client, transmute([]byte)wire)
                    return
                }
                if header_end + content_len > cap(raw) {
                    reserve(&raw, header_end + content_len)
                }
            }
        }
        if header_end >= 0 && len(raw) - header_end >= content_len {
            break
        }
    }
    if header_end < 0 { return }

    req_head := string(raw[:header_end])
    first_nl := strings.index(req_head, "\r\n")
    if first_nl <= 0 { return }
    parts := strings.fields(req_head[:first_nl], context.temp_allocator)
    if len(parts) < 2 { return }
    method := parts[0]
    target := parts[1]
    body_end := min(len(raw), header_end + content_len)
    body := string(raw[header_end:body_end])

    eff_ip := len(fwd_ip) > 0 ? fwd_ip : remote_ip
    res := dispatch_http(srv, method, target, body, bearer_token, eff_ip, context.temp_allocator)
    cors_org := cors_origin_for(req_origin, target)
    vary_hdr := cors_org != "*" ? "Vary: Origin\r\n" : ""
    wire := fmt.tprintf(
        "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nAccess-Control-Allow-Origin: %s\r\n%sAccess-Control-Allow-Methods: GET, POST, PUT, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type, Authorization\r\nCache-Control: no-store\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s",
        res.status, status_reason(res.status), cors_org, vary_hdr, len(res.body), res.body)
    send_all_tcp(client, transmute([]byte)wire)
}

@(private)
server_loop :: proc(data: rawptr) {
    srv := cast(^Station_Server)data
    for sync.atomic_load(&srv.running) {
        client, client_ep, err := net.accept_tcp(srv.listener)
        if err != nil {
            if !sync.atomic_load(&srv.running) { break }
            continue
        }
        if !sync.atomic_load(&srv.running) {
            net.close(client)
            break
        }
        ip_str := net.address_to_string(client_ep.address, context.temp_allocator)
        handle_client(srv, client, ip_str)
    }
}

server_start :: proc(store: ^Station_Store, port: int, clk: Clock) -> (^Station_Server, bool) {
    ep := net.Endpoint{address = net.IP4_Loopback, port = port}
    sock, err := net.listen_tcp(ep)
    if err != nil { return nil, false }
    bound, berr := net.bound_endpoint(sock)
    if berr != nil {
        net.close(sock)
        return nil, false
    }
    srv := new(Station_Server)
    srv.store = store
    srv.listener = sock
    srv.port = bound.port
    srv.clk = clk
    sync.atomic_store(&srv.running, true)
    srv.worker = thread.create_and_start_with_data(srv, server_loop)
    return srv, true
}

server_stop :: proc(srv: ^Station_Server) {
    if srv == nil { return }
    sync.atomic_store(&srv.running, false)
    // On Linux/POSIX, close(fd) alone does not unblock a thread stuck inside accept().
    // Connect a loopback wakeup socket first so accept_tcp wakes and exits cleanly on all OSes.
    if wake, werr := net.dial_tcp(net.Endpoint{address = net.IP4_Loopback, port = srv.port}); werr == nil {
        net.close(wake)
    }
    net.shutdown(srv.listener, .Both)
    net.close(srv.listener)
    if srv.worker != nil {
        thread.join(srv.worker)
        thread.destroy(srv.worker)
        srv.worker = nil
    }
    free(srv)
}

// Blocking serve helper for `0rb1t serve [DB] [PORT] [--bind 127.0.0.1|0.0.0.0]`.
server_run_blocking :: proc(store: ^Station_Store, port: int, clk: Clock, bind_all := false) -> bool {
    addr: net.Address = bind_all ? net.IP4_Any : net.IP4_Loopback
    ep := net.Endpoint{address = addr, port = port}
    sock, err := net.listen_tcp(ep)
    if err != nil { return false }
    defer net.close(sock)
    srv := Station_Server{store = store, listener = sock, port = port, clk = clk, running = true}
    fmt.printf("0RB1T UNIVERSE & ACCOUNTS HOST (%s) listening on http://%s:%d  (SQLite %s)\n",
        ORBIT_VERSION, bind_all ? "0.0.0.0" : "127.0.0.1", port, sqlite_version_string())
    for {
        client, client_ep, aerr := net.accept_tcp(sock)
        if aerr != nil { break }
        ip_str := net.address_to_string(client_ep.address, context.temp_allocator)
        handle_client(&srv, client, ip_str)
    }
    return true
}

// Simple HTTP/1.1 client for remote CLI commands and end-to-end tests.
http_request :: proc(host_port, method, path, body: string, allocator := context.allocator) -> (resp: HTTP_Response, ok: bool) {
    return http_request_auth(host_port, method, path, body, "", allocator)
}

http_request_auth :: proc(host_port, method, path, body, bearer_token: string, allocator := context.allocator) -> (resp: HTTP_Response, ok: bool) {
    sock, err := net.dial_tcp_from_hostname_and_port_string(host_port)
    if err != nil { return {}, false }
    defer net.close(sock)

    auth_hdr := len(bearer_token) > 0 ? fmt.tprintf("Authorization: Bearer %s\r\n", bearer_token) : ""
    req := fmt.tprintf(
        "%s %s HTTP/1.1\r\nHost: %s\r\n%sContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s",
        method, path, host_port, auth_hdr, len(body), body)
    sent_total := 0
    raw_req := transmute([]byte)req
    for sent_total < len(raw_req) {
        n, serr := net.send_tcp(sock, raw_req[sent_total:])
        if n <= 0 || serr != nil { return {}, false }
        sent_total += n
    }

    raw: [dynamic]byte
    defer delete(raw)
    chunk: [8192]byte
    for {
        n, rerr := net.recv_tcp(sock, chunk[:])
        if n > 0 {
            append(&raw, ..chunk[:n])
        }
        if n <= 0 || rerr != nil { break }
    }
    full := string(raw[:])
    sep := strings.index(full, "\r\n\r\n")
    if sep < 0 { return {}, false }
    first_nl := strings.index(full[:sep], "\r\n")
    if first_nl <= 0 { return {}, false }
    parts := strings.fields(full[:first_nl], context.temp_allocator)
    if len(parts) < 2 { return {}, false }
    code, ok_c := strconv.parse_int(parts[1], 10)
    if !ok_c { return {}, false }
    return HTTP_Response{status = code, body = strings.clone(full[sep + 4:], allocator)}, true
}
