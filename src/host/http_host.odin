package host

import "core:fmt"
import "core:net"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import sim "../sim"

// =========================================================================
// 0RB1T NATIVE HTTP/1.1 HOST
// Serves Shared Sky multiplayer, player accounts/cloud saves, live
// Real-World Sky ephemerides (ETag/304), and optional local workstation UI.
// =========================================================================

MAX_HTTP_HEADER_BYTES :: 16_384
MAX_HTTP_BODY_BYTES   :: 4_194_304 // 4 MiB cap for full Solar System cloud saves
MAX_STATIC_FILE_BYTES :: 33_554_432 // 32 MiB cap for buffered static assets
HTTP_REQUEST_DEADLINE :: 10 * time.Second
AUTH_RATE_LIMIT_MAX   :: 25
AUTH_RATE_WINDOW_S    :: i64(300)  // 25 auth attempts per 5 min per IP
SERVER_WORKER_COUNT   :: 8
SERVER_QUEUE_CAP      :: 256

HTTP_Response :: struct {
	status:        int,
	content_type:  string,
	body:          string,
	etag:          string,
	cache_control: string,
	location:      string,
}

@(private="file")
Rate_Entry :: struct {
	ip_buf:   [64]byte,
	ip_len:   int,
	window_s: i64,
	count:    int,
}

@(private="file")
Queued_Client :: struct {
	sock:   net.TCP_Socket,
	ip_buf: [64]byte,
	ip_len: int,
}

Server :: struct {
	store:           ^Store,
	listener:        net.TCP_Socket,
	port:            int,
	realsky_path:    string,
	web_root:        string,
	started_s:       i64,
	requests_served: u64,
	clk_mu:          sync.Mutex,
	clk:             Clock,
	running:         bool,
	accept_thr:      ^thread.Thread,
	pool_thrs:       [SERVER_WORKER_COUNT]^thread.Thread,
	q_mu:            sync.Mutex,
	q_cond:          sync.Cond,
	q_buf:           [SERVER_QUEUE_CAP]Queued_Client,
	q_head:          int,
	q_tail:          int,
	q_count:         int,
	rl_mu:           sync.Mutex,
	rate_ring:       [64]Rate_Entry,
	rate_next:       int,
}

server_now :: proc(srv: ^Server) -> i64 {
	sync.mutex_lock(&srv.clk_mu)
	c := srv.clk
	sync.mutex_unlock(&srv.clk_mu)
	return read_clock(c)
}

@(private="file")
default_realsky_path :: proc(allocator := context.allocator) -> string {
	if env, ok := os.lookup_env("ORBIT_REALSKY_PATH", context.temp_allocator); ok && len(env) > 0 {
		return strings.clone(env, allocator)
	}
	return strings.clone("/var/lib/0rb1t/real-sky.json", allocator)
}

@(private="file")
check_auth_rate_limit :: proc(srv: ^Server, client_ip: string, now_s: i64) -> bool {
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

@(private="file")
query_param :: proc(query, key: string) -> string {
	if len(query) == 0 { return "" }
	prefix := fmt.tprintf("%s=", key)
	rem := query
	for len(rem) > 0 {
		amp := strings.index_byte(rem, '&')
		part := amp >= 0 ? rem[:amp] : rem
		if strings.has_prefix(part, prefix) {
			return part[len(prefix):]
		}
		if amp < 0 { break }
		rem = rem[amp + 1:]
	}
	return ""
}

@(private="file")
status_reason :: proc(code: int) -> string {
	switch code {
	case 200: return "OK"
	case 201: return "Created"
	case 204: return "No Content"
	case 301: return "Moved Permanently"
	case 304: return "Not Modified"
	case 400: return "Bad Request"
	case 401: return "Unauthorized"
	case 404: return "Not Found"
	case 409: return "Conflict"
	case 413: return "Payload Too Large"
	case 422: return "Unprocessable Entity"
	case 429: return "Too Many Requests"
	case 503: return "Service Unavailable"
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
	if strings.has_prefix(path, "/api/v1/auth/") || strings.has_prefix(path, "/api/v1/account/") {
		return "https://0rb1t.mr-y.dev"
	}
	return "*"
}

@(private="file")
mime_type_for :: proc(path: string) -> string {
	lower := strings.to_lower(path, context.temp_allocator)
	switch {
	case strings.has_suffix(lower, ".html"): return "text/html; charset=utf-8"
	case strings.has_suffix(lower, ".js"), strings.has_suffix(lower, ".mjs"): return "application/javascript; charset=utf-8"
	case strings.has_suffix(lower, ".css"):  return "text/css; charset=utf-8"
	case strings.has_suffix(lower, ".wasm"): return "application/wasm"
	case strings.has_suffix(lower, ".json"): return "application/json; charset=utf-8"
	case strings.has_suffix(lower, ".svg"):  return "image/svg+xml"
	case strings.has_suffix(lower, ".png"):  return "image/png"
	case strings.has_suffix(lower, ".jpg"), strings.has_suffix(lower, ".jpeg"): return "image/jpeg"
	case strings.has_suffix(lower, ".txt"):  return "text/plain; charset=utf-8"
	case strings.has_suffix(lower, ".xml"):  return "application/xml; charset=utf-8"
	}
	return "application/octet-stream"
}

// Safely serves static workstation assets (HTML, ES modules, 0rb1t-core.wasm) when --web is configured.
@(private="file")
serve_static_asset :: proc(web_root, req_path: string, allocator := context.temp_allocator) -> (HTTP_Response, bool) {
	if len(web_root) == 0 { return {}, false }
	if strings.contains(req_path, "..") || strings.contains(req_path, "\\") {
		return HTTP_Response{status = 400, content_type = "application/json", body = strings.clone(`{"error":"invalid_path"}`, allocator)}, true
	}

	rel := strings.trim_left(req_path, "/")
	if len(rel) == 0 {
		rel = "index.html"
	} else if strings.has_suffix(rel, "/") {
		rel = fmt.tprintf("%sindex.html", rel)
	}

	// Reject any symlinked segment beneath web_root so static files cannot escape root.
	root_clean := strings.trim_right(web_root, "/\\")
	walk := root_clean
	for seg in strings.split(rel, "/", context.temp_allocator) {
		if len(seg) == 0 { continue }
		walk = fmt.tprintf("%s/%s", walk, seg)
		if linfo, lerr := os.lstat(walk, context.temp_allocator); lerr == nil && linfo.type == .Symlink {
			return HTTP_Response{status = 403, content_type = "application/json", body = strings.clone(`{"error":"forbidden_symlink"}`, allocator)}, true
		}
	}

	full := fmt.tprintf("%s/%s", root_clean, rel)
	if os.is_dir(full) {
		// Redirect bare directory URLs (e.g. /terminal -> /terminal/) so relative ./src/ and ./0rb1t-core.wasm paths resolve cleanly.
		if !strings.has_suffix(req_path, "/") {
			return HTTP_Response{
				status        = 301,
				content_type  = "text/plain; charset=utf-8",
				location      = fmt.aprintf("%s/", req_path, allocator = allocator),
				cache_control = "no-cache",
			}, true
		}
		full = fmt.tprintf("%s/index.html", strings.trim_right(full, "/\\"))
	}
	if !os.exists(full) || os.is_dir(full) {
		return {}, false
	}
	info, ierr := os.stat(full, context.temp_allocator)
	if ierr != nil || info.size < 0 || info.size > MAX_STATIC_FILE_BYTES {
		return HTTP_Response{status = 413, body = `{"error":"static_file_too_large"}`}, true
	}
	data, err := os.read_entire_file(full, allocator)
	if err != nil { return {}, false }
	// Stable content-derived validator without relying on filesystem timestamps.
	hash: u64 = 14695981039346656037
	for b in data { hash = (hash ~ u64(b)) * 1099511628211 }
	etag := fmt.tprintf(`"static-%016x"`, hash)
	return HTTP_Response{
		status        = 200,
		content_type  = mime_type_for(full),
		body          = string(data),
		etag          = etag,
		cache_control = "no-cache",
	}, true
}

@(private="file")
dispatch_http :: proc(
	srv: ^Server,
	method, target, body, bearer_token, client_ip: string,
	if_none_match := "",
	allocator := context.temp_allocator,
) -> HTTP_Response {
	path := target
	query := ""
	if q := strings.index_byte(target, '?'); q >= 0 {
		path = target[:q]
		query = target[q + 1:]
	}
	now := server_now(srv)
	is_get := method == "GET" || method == "HEAD"

	if method == "OPTIONS" {
		return HTTP_Response{status = 204, body = strings.clone("", allocator)}
	}

	if is_get && path == "/health" {
		reqs := sync.atomic_load(&srv.requests_served)
		uptime := max(i64(0), now - srv.started_s)
		return HTTP_Response{
			status = 200,
			body   = fmt.aprintf(`{{"ok":true,"version":"%s","sqlite":"%s","uptime_s":%d,"requests_served":%d}}`,
				sim.ORBIT_VERSION, sqlite_version_string(), uptime, reqs, allocator = allocator),
		}
	}

	// Shared Sky persistent multiplayer universe routes
	if is_get && path == "/api/v1/universe/health" {
		reqs := sync.atomic_load(&srv.requests_served)
		uptime := max(i64(0), now - srv.started_s)
		_, rs_live := realsky_etag_for_file(srv.realsky_path, context.temp_allocator)
		return HTTP_Response{
			status = 200,
			body   = fmt.aprintf(`{{"ok":true,"service":"0rb1t-universe","version":"%s","sqlite":"%s","accounts":true,"shared_sky":true,"realsky":true,"realsky_live_file":%s,"wasm_core":true,"uptime_s":%d,"requests_served":%d,"serverTimeS":%d}}`,
				sim.ORBIT_VERSION, sqlite_version_string(), rs_live ? "true" : "false", uptime, reqs, now, allocator = allocator),
		}
	}
	if is_get && path == "/api/v1/universe/state" {
		ag_filter := query_param(query, "agency_id")
		code, resp, _ := shared_universe_state_json(srv.store, now, ag_filter, allocator)
		return HTTP_Response{status = code, body = resp}
	}
	if method == "POST" && path == "/api/v1/universe/action" {
		act, _  := json_extract_string(body, "action")
		aid, _  := json_extract_string(body, "agency_id")
		rkey, _ := json_extract_string(body, "request_key")
		code, resp, _ := shared_universe_apply_action(srv.store, act, aid, rkey, body, now, allocator)
		return HTTP_Response{status = code, body = resp}
	}

	// Real-World Sky Layer (fast stat-only ETag/304 check, falling back to full read or baked baseline)
	if is_get && path == "/api/v1/realsky" {
		if len(if_none_match) > 0 {
			fast_etag, _ := realsky_etag_for_file(srv.realsky_path, allocator)
			if strings.trim_space(if_none_match) == fast_etag {
				return HTTP_Response{
					status        = 304,
					body          = "",
					etag          = fast_etag,
					cache_control = "public, max-age=1800",
				}
			}
		}
		rs_json, etag, _ := realsky_read_json_with_etag(srv.realsky_path, allocator)
		if len(if_none_match) > 0 && strings.trim_space(if_none_match) == etag {
			return HTTP_Response{
				status        = 304,
				body          = "",
				etag          = etag,
				cache_control = "public, max-age=1800",
			}
		}
		return HTTP_Response{
			status        = 200,
			body          = rs_json,
			etag          = etag,
			cache_control = "public, max-age=1800",
		}
	}

	// Player Accounts & Cloud Progress Sync routes (self-hosted Proxmox SQLite WAL)
	if strings.has_prefix(path, "/api/v1/auth/") {
		if method == "POST" && path == "/api/v1/auth/logout" {
			code, resp := account_logout_json(srv.store, bearer_token, allocator)
			return HTTP_Response{status = code, body = resp}
		}
		if !check_auth_rate_limit(srv, client_ip, now) {
			return HTTP_Response{status = 429, body = strings.clone(`{"ok":false,"error":"rate_limited","message":"Too many auth attempts. Wait a few minutes and try again."}`, allocator)}
		}
		if method == "POST" && path == "/api/v1/auth/register" {
			code, resp := account_register_json(srv.store, body, now, allocator)
			return HTTP_Response{status = code, body = resp}
		}
		if method == "POST" && path == "/api/v1/auth/login" {
			code, resp := account_login_json(srv.store, body, now, allocator)
			return HTTP_Response{status = code, body = resp}
		}
		if method == "POST" && path == "/api/v1/auth/recover" {
			code, resp := account_recover_json(srv.store, body, now, allocator)
			return HTTP_Response{status = code, body = resp}
		}
	}

	if path == "/api/v1/account/me" && is_get {
		code, resp := account_me_json(srv.store, bearer_token, now, allocator)
		return HTTP_Response{status = code, body = resp}
	}
	if path == "/api/v1/account/save" && is_get {
		code, resp := account_get_save_json(srv.store, bearer_token, now, allocator)
		return HTTP_Response{status = code, body = resp}
	}
	if path == "/api/v1/account/save" && (method == "PUT" || method == "POST") {
		code, resp := account_put_save_json(srv.store, bearer_token, body, now, allocator)
		return HTTP_Response{status = code, body = resp}
	}

	// Optional static workstation UI hosting (for `0rb1t desk` and `--web DIR`)
	if is_get && len(srv.web_root) > 0 && !strings.has_prefix(path, "/api/") {
		if resp, found := serve_static_asset(srv.web_root, path, allocator); found {
			if resp.status == 200 && len(if_none_match) > 0 && strings.trim_space(if_none_match) == resp.etag {
				resp.status = 304
				resp.body = ""
			}
			return resp
		}
	}

	return HTTP_Response{status = 404, body = strings.clone(`{"error":"not_found"}`, allocator)}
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

@(private="file")
is_trusted_proxy_ip :: proc(ip: string) -> bool {
	return ip == "127.0.0.1" || ip == "::1"
}

@(private="file")
handle_client :: proc(srv: ^Server, client: net.TCP_Socket, remote_ip := "127.0.0.1") {
	defer net.close(client)
	defer free_all(context.temp_allocator)

	_ = net.set_option(client, .Receive_Timeout, 5 * time.Second)
	_ = net.set_option(client, .Send_Timeout, 5 * time.Second)

	started := time.now()
	raw := make([dynamic]byte, 0, 4096)
	defer delete(raw)
	chunk: [8192]byte

	header_end := -1
	content_len := 0
	bearer_token := ""
	req_origin := ""
	fwd_ip := ""
	if_none_match := ""
	want_continue := false

	for len(raw) < MAX_HTTP_HEADER_BYTES + MAX_HTTP_BODY_BYTES {
		rem := HTTP_REQUEST_DEADLINE - time.diff(started, time.now())
		if rem <= 0 { break }
		_ = net.set_option(client, .Receive_Timeout, min(rem, 5 * time.Second))
		n, rerr := net.recv_tcp(client, chunk[:])
		if n <= 0 || rerr != nil { break }
		append(&raw, ..chunk[:n])
		if header_end < 0 {
			if len(raw) > MAX_HTTP_HEADER_BYTES {
				wire := "HTTP/1.1 431 Request Header Fields Too Large\r\nContent-Type: application/json\r\nX-Content-Type-Options: nosniff\r\nContent-Length: 31\r\nConnection: close\r\n\r\n{\"error\":\"headers_too_large\"}"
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
					switch hkey {
					case "content-length":
						v, ok := strconv.parse_int(hval, 10)
						if !ok || v < 0 {
							wire := "HTTP/1.1 400 Bad Request\r\nContent-Type: application/json\r\nX-Content-Type-Options: nosniff\r\nContent-Length: 34\r\nConnection: close\r\n\r\n{\"error\":\"invalid_content_length\"}"
							send_all_tcp(client, transmute([]byte)wire)
							return
						}
						content_len = v
					case "expect":
						if strings.equal_fold(hval, "100-continue") {
							want_continue = true
						}
					case "authorization":
						if len(hval) > 7 && strings.to_lower(hval[:7], context.temp_allocator) == "bearer " {
							bearer_token = strings.clone(strings.trim_space(hval[7:]), context.temp_allocator)
						}
					case "origin":
						req_origin = strings.clone(hval, context.temp_allocator)
					case "if-none-match":
						if_none_match = strings.clone(hval, context.temp_allocator)
					case "x-real-ip":
						if is_trusted_proxy_ip(remote_ip) && len(fwd_ip) == 0 {
							fwd_ip = strings.clone(hval, context.temp_allocator)
						}
					case "x-forwarded-for":
						if is_trusted_proxy_ip(remote_ip) && len(fwd_ip) == 0 {
							first_ip := hval
							if comma := strings.index_byte(hval, ','); comma > 0 {
								first_ip = strings.trim_space(hval[:comma])
							}
							fwd_ip = strings.clone(first_ip, context.temp_allocator)
						}
					}
				}
				if content_len > MAX_HTTP_BODY_BYTES {
					wire := "HTTP/1.1 413 Payload Too Large\r\nContent-Type: application/json\r\nX-Content-Type-Options: nosniff\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: 32\r\nConnection: close\r\n\r\n{\"error\":\"payload_too_large\"}"
					send_all_tcp(client, transmute([]byte)wire)
					return
				}
				if want_continue && len(raw) - header_end < content_len {
					cont := "HTTP/1.1 100 Continue\r\n\r\n"
					send_all_tcp(client, transmute([]byte)cont)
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
	if len(raw) - header_end < content_len {
		payload := `{"error":"incomplete_body"}`
		wire := fmt.tprintf("HTTP/1.1 400 Bad Request\r\nContent-Type: application/json\r\nX-Content-Type-Options: nosniff\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s", len(payload), payload)
		send_all_tcp(client, transmute([]byte)wire)
		return
	}

	req_head := string(raw[:header_end])
	first_nl := strings.index(req_head, "\r\n")
	if first_nl <= 0 { return }
	parts := strings.fields(req_head[:first_nl], context.temp_allocator)
	if len(parts) < 2 { return }
	method := parts[0]
	target := parts[1]
	body_end := min(len(raw), header_end + content_len)
	body := string(raw[header_end:body_end])

	sync.atomic_add(&srv.requests_served, 1)
	eff_ip := len(fwd_ip) > 0 ? fwd_ip : remote_ip
	res := dispatch_http(srv, method, target, body, bearer_token, eff_ip, if_none_match, context.temp_allocator)
	cors_org := cors_origin_for(req_origin, target)
	vary_hdr := cors_org != "*" ? "Vary: Origin\r\n" : ""
	etag_hdr := len(res.etag) > 0 ? fmt.tprintf("ETag: %s\r\n", res.etag) : ""
	loc_hdr  := len(res.location) > 0 ? fmt.tprintf("Location: %s\r\n", res.location) : ""
	cc_hdr   := len(res.cache_control) > 0 ? res.cache_control : "no-store"
	ct_hdr   := len(res.content_type) > 0 ? res.content_type : "application/json"

	if res.status == 204 || res.status == 304 {
		head := fmt.tprintf(
			"HTTP/1.1 %d %s\r\nX-Content-Type-Options: nosniff\r\nAccess-Control-Allow-Origin: %s\r\n%sAccess-Control-Allow-Methods: GET, HEAD, POST, PUT, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type, Authorization, If-None-Match\r\nAccess-Control-Expose-Headers: ETag\r\n%s%sCache-Control: %s\r\nConnection: close\r\n\r\n",
			res.status, status_reason(res.status), cors_org, vary_hdr, etag_hdr, loc_hdr, cc_hdr)
		send_all_tcp(client, transmute([]byte)head)
	} else {
		head := fmt.tprintf(
			"HTTP/1.1 %d %s\r\nContent-Type: %s\r\nX-Content-Type-Options: nosniff\r\nAccess-Control-Allow-Origin: %s\r\n%sAccess-Control-Allow-Methods: GET, HEAD, POST, PUT, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type, Authorization, If-None-Match\r\nAccess-Control-Expose-Headers: ETag\r\n%s%sCache-Control: %s\r\nContent-Length: %d\r\nConnection: close\r\n\r\n",
			res.status, status_reason(res.status), ct_hdr, cors_org, vary_hdr, etag_hdr, loc_hdr, cc_hdr, len(res.body))
		send_all_tcp(client, transmute([]byte)head)
		if method != "HEAD" && len(res.body) > 0 {
			send_all_tcp(client, transmute([]byte)res.body)
		}
	}
}

@(private="file")
enqueue_client :: proc(srv: ^Server, client: net.TCP_Socket, ip_str: string) {
	sync.mutex_lock(&srv.q_mu)
	if srv.q_count >= SERVER_QUEUE_CAP {
		sync.mutex_unlock(&srv.q_mu)
		wire := "HTTP/1.1 503 Service Unavailable\r\nContent-Type: application/json\r\nX-Content-Type-Options: nosniff\r\nContent-Length: 25\r\nConnection: close\r\n\r\n{\"error\":\"server_busy\"}"
		send_all_tcp(client, transmute([]byte)wire)
		net.close(client)
		return
	}
	item := Queued_Client{sock = client}
	n := min(len(ip_str), len(item.ip_buf))
	copy(item.ip_buf[:n], transmute([]byte)ip_str[:n])
	item.ip_len = n
	srv.q_buf[srv.q_tail] = item
	srv.q_tail = (srv.q_tail + 1) % SERVER_QUEUE_CAP
	srv.q_count += 1
	sync.cond_signal(&srv.q_cond)
	sync.mutex_unlock(&srv.q_mu)
}

@(private="file")
pool_worker_loop :: proc(data: rawptr) {
	srv := cast(^Server)data
	for {
		sync.mutex_lock(&srv.q_mu)
		for srv.q_count == 0 && sync.atomic_load(&srv.running) {
			sync.cond_wait(&srv.q_cond, &srv.q_mu)
		}
		if srv.q_count == 0 {
			sync.mutex_unlock(&srv.q_mu)
			break
		}
		item := srv.q_buf[srv.q_head]
		srv.q_head = (srv.q_head + 1) % SERVER_QUEUE_CAP
		srv.q_count -= 1
		sync.mutex_unlock(&srv.q_mu)

		handle_client(srv, item.sock, string(item.ip_buf[:item.ip_len]))
	}
}

@(private="file")
start_worker_pool :: proc(srv: ^Server) {
	for i in 0 ..< SERVER_WORKER_COUNT {
		srv.pool_thrs[i] = thread.create_and_start_with_data(srv, pool_worker_loop)
	}
}

@(private="file")
stop_worker_pool :: proc(srv: ^Server) {
	sync.mutex_lock(&srv.q_mu)
	sync.cond_broadcast(&srv.q_cond)
	sync.mutex_unlock(&srv.q_mu)
	for i in 0 ..< SERVER_WORKER_COUNT {
		if srv.pool_thrs[i] != nil {
			thread.join(srv.pool_thrs[i])
			thread.destroy(srv.pool_thrs[i])
			srv.pool_thrs[i] = nil
		}
	}
	sync.mutex_lock(&srv.q_mu)
	for srv.q_count > 0 {
		item := srv.q_buf[srv.q_head]
		srv.q_head = (srv.q_head + 1) % SERVER_QUEUE_CAP
		srv.q_count -= 1
		net.close(item.sock)
	}
	sync.mutex_unlock(&srv.q_mu)
}

@(private="file")
server_loop :: proc(data: rawptr) {
	srv := cast(^Server)data
	for sync.atomic_load(&srv.running) {
		client, client_ep, err := net.accept_tcp(srv.listener)
		if err != nil {
			if !sync.atomic_load(&srv.running) { break }
			time.sleep(5 * time.Millisecond)
			continue
		}
		if !sync.atomic_load(&srv.running) {
			net.close(client)
			break
		}
		ip_str := net.address_to_string(client_ep.address, context.temp_allocator)
		enqueue_client(srv, client, ip_str)
		free_all(context.temp_allocator)
	}
}

server_start :: proc(store: ^Store, port: int, clk: Clock, realsky_path := "", web_root := "") -> (^Server, bool) {
	ep := net.Endpoint{address = net.IP4_Loopback, port = port}
	sock, err := net.listen_tcp(ep)
	if err != nil { return nil, false }
	bound, berr := net.bound_endpoint(sock)
	if berr != nil {
		net.close(sock)
		return nil, false
	}
	srv := new(Server)
	srv.store        = store
	srv.listener     = sock
	srv.port         = bound.port
	srv.realsky_path = len(realsky_path) > 0 ? strings.clone(realsky_path) : default_realsky_path()
	srv.web_root     = len(web_root) > 0 ? strings.clone(web_root) : ""
	srv.started_s    = read_clock(clk)
	srv.clk          = clk
	sync.atomic_store(&srv.running, true)
	start_worker_pool(srv)
	srv.accept_thr = thread.create_and_start_with_data(srv, server_loop)
	return srv, true
}

server_stop :: proc(srv: ^Server) {
	if srv == nil { return }
	sync.atomic_store(&srv.running, false)
	if wake, werr := net.dial_tcp(net.Endpoint{address = net.IP4_Loopback, port = srv.port}); werr == nil {
		net.close(wake)
	}
	net.shutdown(srv.listener, .Both)
	net.close(srv.listener)
	if srv.accept_thr != nil {
		thread.join(srv.accept_thr)
		thread.destroy(srv.accept_thr)
		srv.accept_thr = nil
	}
	stop_worker_pool(srv)
	delete(srv.realsky_path)
	delete(srv.web_root)
	free(srv)
}

server_run_blocking :: proc(store: ^Store, port: int, clk: Clock, bind_all := false, realsky_path := "", web_root := "", on_ready: proc(string) = nil) -> bool {
	addr: net.Address = bind_all ? net.IP4_Any : net.IP4_Loopback
	ep := net.Endpoint{address = addr, port = port}
	sock, err := net.listen_tcp(ep)
	if err != nil {
		fmt.eprintln(fmt.tprintf("Listener bind failed: %v", err))
		return false
	}
	bound, berr := net.bound_endpoint(sock)
	if berr != nil { fmt.eprintln(fmt.tprintf("Listener endpoint lookup failed: %v", berr)); net.close(sock); return false }
	defer net.close(sock)

	srv := new(Server)
	defer {
		sync.atomic_store(&srv.running, false)
		stop_worker_pool(srv)
		delete(srv.realsky_path)
		delete(srv.web_root)
		free(srv)
	}
	srv.store        = store
	srv.listener     = sock
	srv.port         = bound.port
	srv.realsky_path = len(realsky_path) > 0 ? strings.clone(realsky_path) : default_realsky_path()
	srv.web_root     = len(web_root) > 0 ? strings.clone(web_root) : ""
	srv.started_s    = read_clock(clk)
	srv.clk          = clk
	sync.atomic_store(&srv.running, true)
	start_worker_pool(srv)
	if on_ready != nil { on_ready(fmt.tprintf("http://%s:%d/terminal/", bind_all ? "0.0.0.0" : "127.0.0.1", srv.port)) }

	fmt.printf("0RB1T HOST (%s) listening on http://%s:%d  (SQLite %s, %d workers%s)\n",
		sim.ORBIT_VERSION, bind_all ? "0.0.0.0" : "127.0.0.1", srv.port, sqlite_version_string(), SERVER_WORKER_COUNT,
		len(srv.web_root) > 0 ? fmt.tprintf(", web=%s", srv.web_root) : "")
	for sync.atomic_load(&srv.running) {
		client, client_ep, aerr := net.accept_tcp(sock)
		if aerr != nil {
			if !sync.atomic_load(&srv.running) { break }
			time.sleep(5 * time.Millisecond)
			continue
		}
		ip_str := net.address_to_string(client_ep.address, context.temp_allocator)
		enqueue_client(srv, client, ip_str)
		free_all(context.temp_allocator)
	}
	return true
}

// Lightweight HTTP/1.1 client for end-to-end host tests.
http_request :: proc(host_port, method, path, body: string, allocator := context.allocator) -> (resp: HTTP_Response, ok: bool) {
	return http_request_auth(host_port, method, path, body, "", allocator)
}

http_request_auth :: proc(host_port, method, path, body, bearer_token: string, allocator := context.allocator) -> (resp: HTTP_Response, ok: bool) {
	return http_request_headers(host_port, method, path, body, bearer_token, "", allocator, false)
}

http_request_headers :: proc(host_port, method, path, body, bearer_token, if_none_match: string, allocator := context.allocator, include_headers := true) -> (resp: HTTP_Response, ok: bool) {
	sock, err := net.dial_tcp_from_hostname_and_port_string(host_port)
	if err != nil { return {}, false }
	defer net.close(sock)
	_ = net.set_option(sock, .Receive_Timeout, 10 * time.Second)
	_ = net.set_option(sock, .Send_Timeout, 10 * time.Second)

	auth_hdr := len(bearer_token) > 0 ? fmt.tprintf("Authorization: Bearer %s\r\n", bearer_token) : ""
	inm_hdr  := len(if_none_match) > 0 ? fmt.tprintf("If-None-Match: %s\r\n", if_none_match) : ""
	req := fmt.tprintf(
		"%s %s HTTP/1.1\r\nHost: %s\r\n%s%sContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s",
		method, path, host_port, auth_hdr, inm_hdr, len(body), body)
	send_all_tcp(sock, transmute([]byte)req)

	raw: [dynamic]byte
	defer delete(raw)
	chunk: [8192]byte
	for {
		n, rerr := net.recv_tcp(sock, chunk[:])
		if n > 0 { append(&raw, ..chunk[:n]) }
		if n <= 0 || rerr != nil { break }
	}
	full := string(raw[:])
	sep := strings.index(full, "\r\n\r\n")
	if sep < 0 { return {}, false }
	hdr_block := full[:sep]
	first_nl := strings.index(hdr_block, "\r\n")
	if first_nl <= 0 { return {}, false }
	parts := strings.fields(hdr_block[:first_nl], context.temp_allocator)
	if len(parts) < 2 { return {}, false }
	code, ok_c := strconv.parse_int(parts[1], 10)
	if !ok_c { return {}, false }

	etag_out := ""
	cc_out := ""
	ct_out := ""
	loc_out := ""
	if include_headers {
		for line in strings.split_lines(hdr_block[first_nl + 2:], context.temp_allocator) {
			colon := strings.index_byte(line, ':')
			if colon <= 0 { continue }
			hk := strings.to_lower(strings.trim_space(line[:colon]), context.temp_allocator)
			hv := strings.trim_space(line[colon + 1:])
			switch hk {
			case "etag":          etag_out = strings.clone(hv, allocator)
			case "cache-control": cc_out = strings.clone(hv, allocator)
			case "content-type":  ct_out = strings.clone(hv, allocator)
			case "location":      loc_out = strings.clone(hv, allocator)
			}
		}
	}

	return HTTP_Response{
		status        = code,
		content_type  = ct_out,
		body          = strings.clone(full[sep + 4:], allocator),
		etag          = etag_out,
		cache_control = cc_out,
		location      = loc_out,
	}, true
}
