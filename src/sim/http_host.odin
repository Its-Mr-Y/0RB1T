package sim

import "core:fmt"
import "core:net"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"

HTTP_Response :: struct {
    status: int,
    body:   string,
}

Station_Server :: struct {
    store:      ^Station_Store,
    listener:   net.TCP_Socket,
    port:       int,
    clk_mu:     sync.Mutex,
    clk:        Clock,
    running:    bool,
    worker:     ^thread.Thread,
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

// Tiny flat JSON string/int field extractors for simple HTTP command bodies (no external deps).
json_extract_string :: proc(body, key: string, allocator := context.temp_allocator) -> (string, bool) {
    needle := fmt.tprintf(`"%s"`, key)
    idx := strings.index(body, needle)
    if idx < 0 { return "", false }
    rest := body[idx + len(needle):]
    colon := strings.index_byte(rest, ':')
    if colon < 0 { return "", false }
    rest = strings.trim_left_space(rest[colon + 1:])
    if len(rest) == 0 || rest[0] != '"' { return "", false }
    rest = rest[1:]
    end := strings.index_byte(rest, '"')
    if end < 0 { return "", false }
    return strings.clone(rest[:end], allocator), true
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
    if end == 0 { return 0, false }
    return strconv.parse_i64_of_base(rest[:end], 10)
}

@(private)
status_reason :: proc(code: int) -> string {
    switch code {
    case 200: return "OK"
    case 201: return "Created"
    case 400: return "Bad Request"
    case 404: return "Not Found"
    case 409: return "Conflict"
    case 422: return "Unprocessable Entity"
    case:     return "Internal Server Error"
    }
}

@(private)
dispatch_http :: proc(srv: ^Station_Server, method, target, body: string, allocator := context.temp_allocator) -> HTTP_Response {
    path := target
    query := ""
    if q := strings.index_byte(target, '?'); q >= 0 {
        path = target[:q]
        query = target[q + 1:]
    }
    now := server_now(srv)

    if method == "GET" && path == "/health" {
        return HTTP_Response{200, fmt.aprintf(`{{"ok":true,"sqlite":"%s"}}`, sqlite_version_string(), allocator = allocator)}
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
        err := store_create_station(srv.store, sid, callsign, epoch, ins, probes)
        if err == .Already_Exists {
            return HTTP_Response{409, strings.clone(`{"error":"station_already_exists"}`, allocator)}
        }
        if err != .None {
            return HTTP_Response{500, strings.clone(`{"error":"create_failed"}`, allocator)}
        }
        return HTTP_Response{201, fmt.aprintf(`{{"ok":true,"station_id":"%s","epoch":%d}}`, json_escape(sid), epoch, allocator = allocator)}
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
    }

    return HTTP_Response{404, strings.clone(`{"error":"not_found"}`, allocator)}
}

@(private)
handle_client :: proc(srv: ^Station_Server, client: net.TCP_Socket) {
    defer net.close(client)
    defer free_all(context.temp_allocator)

    buf: [8192]byte
    total := 0
    header_end := -1
    content_len := 0

    for total < len(buf) {
        n, rerr := net.recv_tcp(client, buf[total:])
        if n <= 0 || rerr != nil { break }
        total += n
        if header_end < 0 {
            if idx := strings.index(string(buf[:total]), "\r\n\r\n"); idx >= 0 {
                header_end = idx + 4
                hdrs := string(buf[:idx])
                for line in strings.split_lines(hdrs, context.temp_allocator) {
                    lower := strings.to_lower(line, context.temp_allocator)
                    if strings.has_prefix(lower, "content-length:") {
                        if v, ok := strconv.parse_int(strings.trim_space(line[15:]), 10); ok && v > 0 {
                            content_len = v
                        }
                    }
                }
            }
        }
        if header_end >= 0 && total - header_end >= content_len {
            break
        }
    }
    if header_end < 0 { return }

    req_head := string(buf[:header_end])
    first_nl := strings.index(req_head, "\r\n")
    if first_nl <= 0 { return }
    parts := strings.fields(req_head[:first_nl], context.temp_allocator)
    if len(parts) < 2 { return }
    method := parts[0]
    target := parts[1]
    body_end := min(total, header_end + content_len)
    body := string(buf[header_end:body_end])

    res := dispatch_http(srv, method, target, body, context.temp_allocator)
    wire := fmt.tprintf(
        "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s",
        res.status, status_reason(res.status), len(res.body), res.body)
    _, _ = net.send_tcp(client, transmute([]byte)wire)
}

@(private)
server_loop :: proc(data: rawptr) {
    srv := cast(^Station_Server)data
    for sync.atomic_load(&srv.running) {
        client, _, err := net.accept_tcp(srv.listener)
        if err != nil {
            if !sync.atomic_load(&srv.running) { break }
            continue
        }
        handle_client(srv, client)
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
    net.close(srv.listener)
    if srv.worker != nil {
        thread.join(srv.worker)
        thread.destroy(srv.worker)
        srv.worker = nil
    }
    free(srv)
}

// Blocking single-threaded serve helper for `telemetry serve`.
server_run_blocking :: proc(store: ^Station_Store, port: int, clk: Clock) -> bool {
    ep := net.Endpoint{address = net.IP4_Loopback, port = port}
    sock, err := net.listen_tcp(ep)
    if err != nil { return false }
    defer net.close(sock)
    srv := Station_Server{store = store, listener = sock, port = port, clk = clk, running = true}
    fmt.printf("TELEMETRY HOST listening on http://127.0.0.1:%d  (SQLite %s)\n", port, sqlite_version_string())
    for {
        client, _, aerr := net.accept_tcp(sock)
        if aerr != nil { break }
        handle_client(&srv, client)
    }
    return true
}

// Simple HTTP/1.1 client for remote CLI commands and end-to-end tests.
http_request :: proc(host_port, method, path, body: string, allocator := context.allocator) -> (resp: HTTP_Response, ok: bool) {
    sock, err := net.dial_tcp_from_hostname_and_port_string(host_port)
    if err != nil { return {}, false }
    defer net.close(sock)

    req := fmt.tprintf(
        "%s %s HTTP/1.1\r\nHost: %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s",
        method, path, host_port, len(body), body)
    sent_total := 0
    raw_req := transmute([]byte)req
    for sent_total < len(raw_req) {
        n, serr := net.send_tcp(sock, raw_req[sent_total:])
        if n <= 0 || serr != nil { return {}, false }
        sent_total += n
    }

    raw: [dynamic]byte
    defer delete(raw)
    chunk: [4096]byte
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
