package sim

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

// =========================================================================
// UNIFIED CROSS-PLATFORM HTTP / HTTPS CLIENT (Windows & Linux)
// Uses pure Odin TCP sockets for plain http:// URLs, and OS-provided curl
// with strict timeouts for https:// URLs (so 0rb1t-desk talks cleanly to
// https://0rb1t.mr-y.dev as well as local http://127.0.0.1:8085 servers).
// =========================================================================

@(private="file")
parse_http_url :: proc(full_url: string) -> (is_https: bool, host_port: string, path: string, ok: bool) {
    u := strings.trim_space(full_url)
    rest := ""
    if strings.has_prefix(u, "https://") {
        is_https = true
        rest = u[8:]
    } else if strings.has_prefix(u, "http://") {
        is_https = false
        rest = u[7:]
    } else {
        return false, "", "", false
    }
    slash := strings.index_byte(rest, '/')
    if slash < 0 {
        host_port = rest
        path = "/"
    } else {
        host_port = rest[:slash]
        path = rest[slash:]
    }
    if len(host_port) == 0 { return false, "", "", false }
    if !is_https && strings.index_byte(host_port, ':') < 0 {
        host_port = fmt.tprintf("%s:80", host_port)
    }
    return is_https, host_port, path, true
}

http_url_request :: proc(
    base_url, method, path, body, bearer_token: string,
    allocator := context.allocator,
) -> (resp: HTTP_Response, ok: bool) {
    clean_base := strings.trim_right(strings.trim_space(base_url), "/")
    if len(clean_base) == 0 { return {}, false }
    full_url := fmt.tprintf("%s%s", clean_base, path)
    is_https, host_port, req_path, ok_u := parse_http_url(full_url)
    if !ok_u { return {}, false }

    if !is_https {
        return http_request_auth(host_port, method, req_path, body, bearer_token, allocator)
    }

    // HTTPS via OS-bundled curl (Windows 10/11 System32 curl.exe & Linux /usr/bin/curl).
    args := make([dynamic]string, 0, 16, context.temp_allocator)
    when ODIN_OS == .Windows {
        append(&args, "curl.exe")
    } else {
        append(&args, "curl")
    }
    append(&args, "-sS", "--max-time", "8", "-X", method, "-H", "Content-Type: application/json")
    if len(bearer_token) > 0 {
        append(&args, "-H", fmt.tprintf("Authorization: Bearer %s", bearer_token))
    }
    if len(body) > 0 && (method == "POST" || method == "PUT" || method == "PATCH") {
        append(&args, "--data-raw", body)
    }
    append(&args, "-w", "\n__ORBIT_HTTP_STATUS__:%{http_code}", full_url)

    state, stdout, stderr, perr := os.process_exec(os.Process_Desc{command = args[:]}, context.temp_allocator)
    defer delete(stdout, context.temp_allocator)
    defer delete(stderr, context.temp_allocator)
    if perr != nil || !state.exited || state.exit_code != 0 {
        return {}, false
    }

    out_str := string(stdout)
    marker := "\n__ORBIT_HTTP_STATUS__:"
    idx := strings.last_index(out_str, marker)
    if idx < 0 { return {}, false }
    code_str := strings.trim_space(out_str[idx + len(marker):])
    code, ok_c := strconv.parse_int(code_str, 10)
    if !ok_c { return {}, false }
    return HTTP_Response{
        status = code,
        body   = strings.clone(out_str[:idx], allocator),
    }, true
}
