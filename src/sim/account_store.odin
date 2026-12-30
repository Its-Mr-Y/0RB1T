package sim

import "core:c"
import "core:crypto"
import "core:crypto/hash"
import "core:crypto/pbkdf2"
import "core:encoding/hex"
import "core:fmt"
import "core:strings"
import "core:sync"

// =========================================================================
// SELF-HOSTED PROXMOX PLAYER ACCOUNTS, SESSIONS, CLOUD SAVES & PROGRESSION
// Native Odin + SQLite3 WAL + core:crypto PBKDF2-HMAC-SHA256
// =========================================================================

ACCOUNT_PBKDF2_ITERS :: #config(ORBIT_PBKDF2_ITERS, u32(100_000))
SESSION_TTL_SECONDS  :: i64(30 * 86_400) // 30-day rolling session
MAX_SAVE_JSON_BYTES  :: 3_500_000        // 3.5 MB cap per full Solar System cloud save

Account_Session_Info :: struct {
    account_id:     string,
    display_handle: string,
    agency_id:      string,
}

account_store_ensure_schema :: proc(s: ^Station_Store) -> Store_Error {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    schema := `
CREATE TABLE IF NOT EXISTS accounts (
    account_id    TEXT PRIMARY KEY,
    handle_lower  TEXT NOT NULL UNIQUE,
    display_handle TEXT NOT NULL,
    agency_id     TEXT NOT NULL,
    pw_salt       TEXT NOT NULL,
    pw_hash       TEXT NOT NULL,
    recovery_salt TEXT NOT NULL,
    recovery_hash TEXT NOT NULL,
    discord_id    TEXT NOT NULL DEFAULT '',
    created_s     INTEGER NOT NULL,
    last_login_s  INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS account_sessions (
    token_hash  TEXT PRIMARY KEY,
    account_id  TEXT NOT NULL,
    created_s   INTEGER NOT NULL,
    expires_s   INTEGER NOT NULL,
    last_used_s INTEGER NOT NULL,
    FOREIGN KEY (account_id) REFERENCES accounts(account_id) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS account_saves (
    account_id   TEXT PRIMARY KEY,
    app_version  TEXT NOT NULL,
    sim_now_s    INTEGER NOT NULL,
    funds_usd    INTEGER NOT NULL DEFAULT 4500000,
    revision     INTEGER NOT NULL DEFAULT 1,
    payload_json TEXT NOT NULL,
    updated_s    INTEGER NOT NULL,
    FOREIGN KEY (account_id) REFERENCES accounts(account_id) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS account_progress (
    account_id      TEXT PRIMARY KEY,
    rank_level      INTEGER NOT NULL DEFAULT 1,
    milestones_json TEXT NOT NULL DEFAULT '{}',
    stats_json      TEXT NOT NULL DEFAULT '{}',
    first_sat_name  TEXT NOT NULL DEFAULT '',
    daily_net_usd   INTEGER NOT NULL DEFAULT 0,
    updated_s       INTEGER NOT NULL,
    FOREIGN KEY (account_id) REFERENCES accounts(account_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_account_sessions_acct ON account_sessions(account_id);
CREATE INDEX IF NOT EXISTS idx_account_sessions_exp  ON account_sessions(expires_s);
`
    if ok, _ := sql_exec(s.api, s.db, schema); !ok {
        return .Schema_Failed
    }
    return .None
}

@(private="file")
bytes_to_hex :: proc(src: []byte, allocator := context.temp_allocator) -> string {
    enc := hex.encode(src, allocator)
    return string(enc)
}

@(private="file")
random_hex :: proc(num_bytes: int, allocator := context.temp_allocator) -> string {
    raw := make([]byte, num_bytes, context.temp_allocator)
    defer crypto.zero_explicit(raw_data(raw), len(raw))
    crypto.rand_bytes(raw)
    return bytes_to_hex(raw, allocator)
}

@(private="file")
sha256_hex :: proc(data: string, allocator := context.temp_allocator) -> string {
    digest: [32]byte
    _ = hash.hash_string_to_buffer(.SHA256, data, digest[:])
    defer crypto.zero_explicit(&digest, size_of(digest))
    return bytes_to_hex(digest[:], allocator)
}

@(private="file")
derive_password_hex :: proc(secret, salt_hex: string, allocator := context.temp_allocator) -> string {
    dk: [32]byte
    defer crypto.zero_explicit(&dk, size_of(dk))
    pbkdf2.derive(.SHA256, transmute([]byte)secret, transmute([]byte)salt_hex, ACCOUNT_PBKDF2_ITERS, dk[:])
    return bytes_to_hex(dk[:], allocator)
}

@(private="file")
verify_secret_hash :: proc(secret, salt_hex, expected_hex: string) -> bool {
    got := derive_password_hex(secret, salt_hex, context.temp_allocator)
    return crypto.compare_constant_time(transmute([]byte)got, transmute([]byte)expected_hex) == 1
}

@(private="file")
generate_recovery_key :: proc(allocator := context.temp_allocator) -> string {
    // 10 random bytes = 80 bits of entropy formatted as 0RB1T-XXXX-XXXX-XXXX-XXXX-XXXX
    raw: [10]byte
    crypto.rand_bytes(raw[:])
    defer crypto.zero_explicit(&raw, size_of(raw))
    hx := strings.to_upper(bytes_to_hex(raw[:], context.temp_allocator), context.temp_allocator)
    return fmt.aprintf("0RB1T-%s-%s-%s-%s-%s", hx[0:4], hx[4:8], hx[8:12], hx[12:16], hx[16:20], allocator = allocator)
}

@(private="file")
validate_handle :: proc(raw_handle: string, allocator := context.temp_allocator) -> (display: string, lower: string, agency_id: string, ok: bool) {
    trimmed := strings.trim_space(raw_handle)
    if len(trimmed) < 3 || len(trimmed) > 24 {
        return "", "", "", false
    }
    for i in 0..<len(trimmed) {
        ch := trimmed[i]
        is_alpha := (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')
        is_num   := (ch >= '0' && ch <= '9')
        is_sym   := ch == '_' || ch == '-'
        if !is_alpha && !is_num && !is_sym {
            return "", "", "", false
        }
    }
    display = strings.clone(trimmed, allocator)
    lower = strings.to_lower(trimmed, allocator)
    agency_id = strings.to_upper(trimmed, allocator)
    return display, lower, agency_id, true
}

@(private="file")
validate_password :: proc(pw: string) -> bool {
    return len(pw) >= 8 && len(pw) <= 128
}

// Extracts a raw JSON object or array value (`{...}` or `[...]`) for a top-level or nested key.
// Properly tracks string literals and backslash escapes so embedded saves never break parsing.
json_extract_raw_object :: proc(body, key: string, allocator := context.temp_allocator) -> (string, bool) {
    needle := fmt.tprintf(`"%s"`, key)
    search_off := 0
    for search_off < len(body) {
        rel := strings.index(body[search_off:], needle)
        if rel < 0 { return "", false }
        pos := search_off + rel + len(needle)
        // Skip whitespace and ensure this is an object key followed by ':'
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
        if pos >= len(body) || (body[pos] != '{' && body[pos] != '[') {
            return "", false
        }
        open_ch := body[pos]
        close_ch := open_ch == '{' ? byte('}') : byte(']')
        depth := 0
        in_str := false
        escaped := false
        start := pos
        for i := start; i < len(body); i += 1 {
            ch := body[i]
            if in_str {
                if escaped {
                    escaped = false
                } else if ch == '\\' {
                    escaped = true
                } else if ch == '"' {
                    in_str = false
                }
                continue
            }
            if ch == '"' {
                in_str = true
            } else if ch == open_ch {
                depth += 1
            } else if ch == close_ch {
                depth -= 1
                if depth == 0 {
                    return strings.clone(body[start:i + 1], allocator), true
                }
            }
        }
        return "", false
    }
    return "", false
}

@(private="file")
create_session_locked :: proc(s: ^Station_Store, account_id: string, now_s: i64, allocator := context.temp_allocator) -> (token: string, ok: bool) {
    // Prune expired sessions opportunistically
    if p_stmt, ok_p := sql_prepare(s.api, s.db, "DELETE FROM account_sessions WHERE expires_s < ?"); ok_p {
        _ = s.api.bind_int64(p_stmt, 1, now_s)
        _ = s.api.step(p_stmt)
        _ = s.api.finalize(p_stmt)
    }

    tok := random_hex(32, allocator)
    tok_hash := sha256_hex(tok, context.temp_allocator)
    stmt, ok_s := sql_prepare(s.api, s.db,
        "INSERT INTO account_sessions (token_hash, account_id, created_s, expires_s, last_used_s) VALUES (?, ?, ?, ?, ?)")
    if !ok_s { return "", false }
    defer _ = s.api.finalize(stmt)
    sql_bind_str(s.api, stmt, 1, tok_hash)
    sql_bind_str(s.api, stmt, 2, account_id)
    _ = s.api.bind_int64(stmt, 3, now_s)
    _ = s.api.bind_int64(stmt, 4, now_s + SESSION_TTL_SECONDS)
    _ = s.api.bind_int64(stmt, 5, now_s)
    if s.api.step(stmt) != SQLITE_DONE { return "", false }
    return tok, true
}

@(private="file")
resolve_session_locked :: proc(s: ^Station_Store, bearer_token: string, now_s: i64, allocator := context.temp_allocator) -> (Account_Session_Info, bool) {
    if len(bearer_token) < 16 { return {}, false }
    tok_hash := sha256_hex(bearer_token, context.temp_allocator)

    stmt, ok_q := sql_prepare(s.api, s.db,
        `SELECT a.account_id, a.display_handle, a.agency_id, s.expires_s
         FROM account_sessions s
         JOIN accounts a ON a.account_id = s.account_id
         WHERE s.token_hash = ?`)
    if !ok_q { return {}, false }
    sql_bind_str(s.api, stmt, 1, tok_hash)
    found := false
    info: Account_Session_Info
    exp_s: i64 = 0
    if s.api.step(stmt) == SQLITE_ROW {
        found = true
        info = Account_Session_Info{
            account_id     = sql_col_str(s.api, stmt, 0, allocator),
            display_handle = sql_col_str(s.api, stmt, 1, allocator),
            agency_id      = sql_col_str(s.api, stmt, 2, allocator),
        }
        exp_s = s.api.column_int64(stmt, 3)
    }
    _ = s.api.finalize(stmt)
    if !found || exp_s < now_s {
        return {}, false
    }

    // Extend rolling session TTL on active use
    if u_stmt, ok_u := sql_prepare(s.api, s.db,
        "UPDATE account_sessions SET last_used_s = ?, expires_s = ? WHERE token_hash = ?"); ok_u {
        _ = s.api.bind_int64(u_stmt, 1, now_s)
        _ = s.api.bind_int64(u_stmt, 2, now_s + SESSION_TTL_SECONDS)
        sql_bind_str(s.api, u_stmt, 3, tok_hash)
        _ = s.api.step(u_stmt)
        _ = s.api.finalize(u_stmt)
    }
    return info, true
}

@(private="file")
cloud_summary_json_locked :: proc(s: ^Station_Store, account_id: string, allocator := context.temp_allocator) -> (has_save: bool, summary_json: string, progress_json: string) {
    save_s := "null"
    if st, ok := sql_prepare(s.api, s.db,
        "SELECT app_version, sim_now_s, funds_usd, revision, updated_s FROM account_saves WHERE account_id = ?"); ok {
        sql_bind_str(s.api, st, 1, account_id)
        if s.api.step(st) == SQLITE_ROW {
            has_save = true
            ver := sql_col_str(s.api, st, 0, context.temp_allocator)
            sim_s := s.api.column_int64(st, 1)
            funds := s.api.column_int64(st, 2)
            rev := s.api.column_int64(st, 3)
            upd := s.api.column_int64(st, 4)
            save_s = fmt.aprintf(`{{"app_version":"%s","sim_now_s":%d,"funds_usd":%d,"revision":%d,"updated_s":%d}}`,
                json_escape(ver), sim_s, funds, rev, upd, allocator = allocator)
        }
        _ = s.api.finalize(st)
    }

    prog_s := `{"rank_level":1,"milestones":{},"stats":{},"first_sat_name":"","daily_net_usd":0,"updated_s":0}`
    if ps, ok := sql_prepare(s.api, s.db,
        "SELECT rank_level, milestones_json, stats_json, first_sat_name, daily_net_usd, updated_s FROM account_progress WHERE account_id = ?"); ok {
        sql_bind_str(s.api, ps, 1, account_id)
        if s.api.step(ps) == SQLITE_ROW {
            rk := s.api.column_int(ps, 0)
            ms := sql_col_str(s.api, ps, 1, context.temp_allocator)
            ss := sql_col_str(s.api, ps, 2, context.temp_allocator)
            fs := sql_col_str(s.api, ps, 3, context.temp_allocator)
            dn := s.api.column_int64(ps, 4)
            up := s.api.column_int64(ps, 5)
            if len(ms) == 0 || ms[0] != '{' { ms = "{}" }
            if len(ss) == 0 || ss[0] != '{' { ss = "{}" }
            prog_s = fmt.aprintf(`{{"rank_level":%d,"milestones":%s,"stats":%s,"first_sat_name":"%s","daily_net_usd":%d,"updated_s":%d}}`,
                rk, ms, ss, json_escape(fs), dn, up, allocator = allocator)
        }
        _ = s.api.finalize(ps)
    }
    return has_save, save_s, prog_s
}

// POST /api/v1/auth/register
account_register_json :: proc(s: ^Station_Store, body: string, now_s: i64, allocator := context.temp_allocator) -> (int, string) {
    if err := account_store_ensure_schema(s); err != .None {
        return 500, strings.clone(`{"ok":false,"error":"schema_error"}`, allocator)
    }

    raw_handle, _ := json_extract_string(body, "handle")
    password, _   := json_extract_string(body, "password")
    display, lower, agency_id, ok_h := validate_handle(raw_handle, context.temp_allocator)
    if !ok_h {
        return 400, strings.clone(`{"ok":false,"error":"invalid_handle","message":"Handle must be 3-24 characters (letters, numbers, _ or -)."}`, allocator)
    }
    if !validate_password(password) {
        return 400, strings.clone(`{"ok":false,"error":"invalid_password","message":"Password must be 8-128 characters."}`, allocator)
    }

    // Optional initial guest save + progress ingested atomically during signup
    init_save, has_init_save := json_extract_raw_object(body, "save", context.temp_allocator)
    if has_init_save && len(init_save) > MAX_SAVE_JSON_BYTES {
        return 413, strings.clone(`{"ok":false,"error":"save_too_large","message":"Save payload exceeds 900 KB cap."}`, allocator)
    }
    init_ms, has_ms := json_extract_raw_object(body, "milestones", context.temp_allocator)
    if !has_ms || len(init_ms) > 32_768 { init_ms = "{}" }
    init_st, has_st := json_extract_raw_object(body, "stats", context.temp_allocator)
    if !has_st || len(init_st) > 32_768 { init_st = "{}" }
    app_ver, ok_v := json_extract_string(body, "app_version")
    if !ok_v || len(app_ver) == 0 { app_ver = ORBIT_VERSION }
    sim_now_s, _ := json_extract_i64(body, "sim_now_s")
    funds_usd, ok_f := json_extract_i64(body, "funds_usd")
    if !ok_f { funds_usd = 4_500_000 }
    rank_lvl, ok_r := json_extract_i64(body, "rank_level")
    if !ok_r || rank_lvl < 1 { rank_lvl = 1 }
    first_sat, _ := json_extract_string(body, "first_sat_name")
    daily_net, _ := json_extract_i64(body, "daily_net_usd")

    // Derive PBKDF2 digests OUTSIDE the SQLite mutex so concurrent requests stay responsive!
    acct_id := fmt.tprintf("acct_%s", random_hex(8, context.temp_allocator))
    pw_salt := random_hex(16, context.temp_allocator)
    pw_hash := derive_password_hex(password, pw_salt, context.temp_allocator)
    rec_key := generate_recovery_key(context.temp_allocator)
    rec_salt := random_hex(16, context.temp_allocator)
    rec_hash := derive_password_hex(rec_key, rec_salt, context.temp_allocator)

    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b {
        return 500, strings.clone(`{"ok":false,"error":"db_busy"}`, allocator)
    }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    // Check duplicate handle
    if c_stmt, ok_c := sql_prepare(s.api, s.db, "SELECT 1 FROM accounts WHERE handle_lower = ?"); ok_c {
        sql_bind_str(s.api, c_stmt, 1, lower)
        exists := s.api.step(c_stmt) == SQLITE_ROW
        _ = s.api.finalize(c_stmt)
        if exists {
            return 409, strings.clone(`{"ok":false,"error":"handle_taken","message":"That agency handle is already registered."}`, allocator)
        }
    }

    i_stmt, ok_i := sql_prepare(s.api, s.db,
        `INSERT INTO accounts (account_id, handle_lower, display_handle, agency_id, pw_salt, pw_hash, recovery_salt, recovery_hash, discord_id, created_s, last_login_s)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, '', ?, ?)`)
    if !ok_i { return 500, strings.clone(`{"ok":false,"error":"insert_failed"}`, allocator) }
    sql_bind_str(s.api, i_stmt, 1, acct_id)
    sql_bind_str(s.api, i_stmt, 2, lower)
    sql_bind_str(s.api, i_stmt, 3, display)
    sql_bind_str(s.api, i_stmt, 4, agency_id)
    sql_bind_str(s.api, i_stmt, 5, pw_salt)
    sql_bind_str(s.api, i_stmt, 6, pw_hash)
    sql_bind_str(s.api, i_stmt, 7, rec_salt)
    sql_bind_str(s.api, i_stmt, 8, rec_hash)
    _ = s.api.bind_int64(i_stmt, 9, now_s)
    _ = s.api.bind_int64(i_stmt, 10, now_s)
    rc_i := s.api.step(i_stmt)
    _ = s.api.finalize(i_stmt)
    if rc_i != SQLITE_DONE {
        return 409, strings.clone(`{"ok":false,"error":"handle_taken","message":"That agency handle is already registered."}`, allocator)
    }

    rev_out: i64 = 0
    if has_init_save {
        rev_out = 1
        sv_stmt, ok_sv := sql_prepare(s.api, s.db,
            `INSERT INTO account_saves (account_id, app_version, sim_now_s, funds_usd, revision, payload_json, updated_s)
             VALUES (?, ?, ?, ?, 1, ?, ?)`)
        if !ok_sv { return 500, strings.clone(`{"ok":false,"error":"save_insert_failed"}`, allocator) }
        sql_bind_str(s.api, sv_stmt, 1, acct_id)
        sql_bind_str(s.api, sv_stmt, 2, app_ver)
        _ = s.api.bind_int64(sv_stmt, 3, sim_now_s)
        _ = s.api.bind_int64(sv_stmt, 4, funds_usd)
        sql_bind_str(s.api, sv_stmt, 5, init_save)
        _ = s.api.bind_int64(sv_stmt, 6, now_s)
        rc_sv := s.api.step(sv_stmt)
        _ = s.api.finalize(sv_stmt)
        if rc_sv != SQLITE_DONE { return 500, strings.clone(`{"ok":false,"error":"save_insert_failed"}`, allocator) }
    }

    if pr_stmt, ok_pr := sql_prepare(s.api, s.db,
        `INSERT INTO account_progress (account_id, rank_level, milestones_json, stats_json, first_sat_name, daily_net_usd, updated_s)
         VALUES (?, ?, ?, ?, ?, ?, ?)`); ok_pr {
        sql_bind_str(s.api, pr_stmt, 1, acct_id)
        _ = s.api.bind_int(pr_stmt, 2, c.int(rank_lvl))
        sql_bind_str(s.api, pr_stmt, 3, init_ms)
        sql_bind_str(s.api, pr_stmt, 4, init_st)
        sql_bind_str(s.api, pr_stmt, 5, first_sat)
        _ = s.api.bind_int64(pr_stmt, 6, daily_net)
        _ = s.api.bind_int64(pr_stmt, 7, now_s)
        _ = s.api.step(pr_stmt)
        _ = s.api.finalize(pr_stmt)
    }

    token, ok_tok := create_session_locked(s, acct_id, now_s, context.temp_allocator)
    if !ok_tok { return 500, strings.clone(`{"ok":false,"error":"session_failed"}`, allocator) }

    if ok_cm, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_cm {
        return 500, strings.clone(`{"ok":false,"error":"commit_failed"}`, allocator)
    }
    committed = true

    resp := fmt.aprintf(
        `{{"ok":true,"token":"%s","recovery_key":"%s","account":{{"account_id":"%s","handle":"%s","agency_id":"%s"}},"revision":%d,"serverTimeS":%d}}`,
        token, rec_key, acct_id, json_escape(display), json_escape(agency_id), rev_out, now_s, allocator = allocator)
    return 201, resp
}

// POST /api/v1/auth/login
account_login_json :: proc(s: ^Station_Store, body: string, now_s: i64, allocator := context.temp_allocator) -> (int, string) {
    if err := account_store_ensure_schema(s); err != .None {
        return 500, strings.clone(`{"ok":false,"error":"schema_error"}`, allocator)
    }

    raw_handle, _ := json_extract_string(body, "handle")
    password, _   := json_extract_string(body, "password")
    _, lower, _, ok_h := validate_handle(raw_handle, context.temp_allocator)
    if !ok_h || len(password) == 0 {
        return 401, strings.clone(`{"ok":false,"error":"invalid_credentials","message":"Invalid handle or password."}`, allocator)
    }

    // Fetch stored salt/hash under short lock, then run PBKDF2 outside lock!
    acct_id, display, agency_id, pw_salt, pw_hash: string
    found := false
    {
        sync.mutex_lock(&s.mu)
        defer sync.mutex_unlock(&s.mu)
        if st, ok := sql_prepare(s.api, s.db,
            "SELECT account_id, display_handle, agency_id, pw_salt, pw_hash FROM accounts WHERE handle_lower = ?"); ok {
            sql_bind_str(s.api, st, 1, lower)
            if s.api.step(st) == SQLITE_ROW {
                found = true
                acct_id   = sql_col_str(s.api, st, 0, context.temp_allocator)
                display   = sql_col_str(s.api, st, 1, context.temp_allocator)
                agency_id = sql_col_str(s.api, st, 2, context.temp_allocator)
                pw_salt   = sql_col_str(s.api, st, 3, context.temp_allocator)
                pw_hash   = sql_col_str(s.api, st, 4, context.temp_allocator)
            }
            _ = s.api.finalize(st)
        }
    }

    if !found || !verify_secret_hash(password, pw_salt, pw_hash) {
        return 401, strings.clone(`{"ok":false,"error":"invalid_credentials","message":"Invalid handle or password."}`, allocator)
    }

    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)
    if u_stmt, ok_u := sql_prepare(s.api, s.db, "UPDATE accounts SET last_login_s = ? WHERE account_id = ?"); ok_u {
        _ = s.api.bind_int64(u_stmt, 1, now_s)
        sql_bind_str(s.api, u_stmt, 2, acct_id)
        _ = s.api.step(u_stmt)
        _ = s.api.finalize(u_stmt)
    }

    token, ok_tok := create_session_locked(s, acct_id, now_s, context.temp_allocator)
    if !ok_tok { return 500, strings.clone(`{"ok":false,"error":"session_failed"}`, allocator) }

    has_save, save_sum, prog_sum := cloud_summary_json_locked(s, acct_id, context.temp_allocator)
    resp := fmt.aprintf(
        `{{"ok":true,"token":"%s","account":{{"account_id":"%s","handle":"%s","agency_id":"%s"}},"has_save":%s,"cloud":%s,"progress":%s,"serverTimeS":%d}}`,
        token, acct_id, json_escape(display), json_escape(agency_id),
        has_save ? "true" : "false", save_sum, prog_sum, now_s, allocator = allocator)
    return 200, resp
}

// POST /api/v1/auth/recover
account_recover_json :: proc(s: ^Station_Store, body: string, now_s: i64, allocator := context.temp_allocator) -> (int, string) {
    if err := account_store_ensure_schema(s); err != .None {
        return 500, strings.clone(`{"ok":false,"error":"schema_error"}`, allocator)
    }

    raw_handle, _   := json_extract_string(body, "handle")
    raw_rec, _      := json_extract_string(body, "recovery_key")
    new_password, _ := json_extract_string(body, "new_password")
    _, lower, _, ok_h := validate_handle(raw_handle, context.temp_allocator)
    rec_clean := strings.to_upper(strings.trim_space(raw_rec), context.temp_allocator)
    if !ok_h || len(rec_clean) < 12 {
        return 401, strings.clone(`{"ok":false,"error":"invalid_recovery","message":"Invalid handle or recovery key."}`, allocator)
    }
    if !validate_password(new_password) {
        return 400, strings.clone(`{"ok":false,"error":"invalid_password","message":"New password must be 8-128 characters."}`, allocator)
    }

    acct_id, display, agency_id, rec_salt, rec_hash: string
    found := false
    {
        sync.mutex_lock(&s.mu)
        defer sync.mutex_unlock(&s.mu)
        if st, ok := sql_prepare(s.api, s.db,
            "SELECT account_id, display_handle, agency_id, recovery_salt, recovery_hash FROM accounts WHERE handle_lower = ?"); ok {
            sql_bind_str(s.api, st, 1, lower)
            if s.api.step(st) == SQLITE_ROW {
                found = true
                acct_id   = sql_col_str(s.api, st, 0, context.temp_allocator)
                display   = sql_col_str(s.api, st, 1, context.temp_allocator)
                agency_id = sql_col_str(s.api, st, 2, context.temp_allocator)
                rec_salt  = sql_col_str(s.api, st, 3, context.temp_allocator)
                rec_hash  = sql_col_str(s.api, st, 4, context.temp_allocator)
            }
            _ = s.api.finalize(st)
        }
    }

    if !found || !verify_secret_hash(rec_clean, rec_salt, rec_hash) {
        return 401, strings.clone(`{"ok":false,"error":"invalid_recovery","message":"Invalid handle or recovery key."}`, allocator)
    }

    // Rotate password, rotate recovery key, and revoke all existing sessions!
    new_pw_salt := random_hex(16, context.temp_allocator)
    new_pw_hash := derive_password_hex(new_password, new_pw_salt, context.temp_allocator)
    new_rec_key := generate_recovery_key(context.temp_allocator)
    new_rec_salt := random_hex(16, context.temp_allocator)
    new_rec_hash := derive_password_hex(new_rec_key, new_rec_salt, context.temp_allocator)

    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)
    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b {
        return 500, strings.clone(`{"ok":false,"error":"db_busy"}`, allocator)
    }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    if u_stmt, ok_u := sql_prepare(s.api, s.db,
        "UPDATE accounts SET pw_salt = ?, pw_hash = ?, recovery_salt = ?, recovery_hash = ?, last_login_s = ? WHERE account_id = ?"); ok_u {
        sql_bind_str(s.api, u_stmt, 1, new_pw_salt)
        sql_bind_str(s.api, u_stmt, 2, new_pw_hash)
        sql_bind_str(s.api, u_stmt, 3, new_rec_salt)
        sql_bind_str(s.api, u_stmt, 4, new_rec_hash)
        _ = s.api.bind_int64(u_stmt, 5, now_s)
        sql_bind_str(s.api, u_stmt, 6, acct_id)
        _ = s.api.step(u_stmt)
        _ = s.api.finalize(u_stmt)
    }
    if d_stmt, ok_d := sql_prepare(s.api, s.db, "DELETE FROM account_sessions WHERE account_id = ?"); ok_d {
        sql_bind_str(s.api, d_stmt, 1, acct_id)
        _ = s.api.step(d_stmt)
        _ = s.api.finalize(d_stmt)
    }
    token, ok_tok := create_session_locked(s, acct_id, now_s, context.temp_allocator)
    if !ok_tok { return 500, strings.clone(`{"ok":false,"error":"session_failed"}`, allocator) }
    if ok_cm, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_cm {
        return 500, strings.clone(`{"ok":false,"error":"commit_failed"}`, allocator)
    }
    committed = true

    resp := fmt.aprintf(
        `{{"ok":true,"token":"%s","recovery_key":"%s","account":{{"account_id":"%s","handle":"%s","agency_id":"%s"}},"serverTimeS":%d}}`,
        token, new_rec_key, acct_id, json_escape(display), json_escape(agency_id), now_s, allocator = allocator)
    return 200, resp
}

// POST /api/v1/auth/logout
account_logout_json :: proc(s: ^Station_Store, bearer_token: string, allocator := context.temp_allocator) -> (int, string) {
    if err := account_store_ensure_schema(s); err != .None {
        return 500, strings.clone(`{"ok":false,"error":"schema_error"}`, allocator)
    }
    if len(bearer_token) >= 16 {
        tok_hash := sha256_hex(bearer_token, context.temp_allocator)
        sync.mutex_lock(&s.mu)
        if st, ok := sql_prepare(s.api, s.db, "DELETE FROM account_sessions WHERE token_hash = ?"); ok {
            sql_bind_str(s.api, st, 1, tok_hash)
            _ = s.api.step(st)
            _ = s.api.finalize(st)
        }
        sync.mutex_unlock(&s.mu)
    }
    return 200, strings.clone(`{"ok":true}`, allocator)
}

// GET /api/v1/account/me
account_me_json :: proc(s: ^Station_Store, bearer_token: string, now_s: i64, allocator := context.temp_allocator) -> (int, string) {
    if err := account_store_ensure_schema(s); err != .None {
        return 500, strings.clone(`{"ok":false,"error":"schema_error"}`, allocator)
    }
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    info, ok := resolve_session_locked(s, bearer_token, now_s, context.temp_allocator)
    if !ok {
        return 401, strings.clone(`{"ok":false,"error":"unauthorized"}`, allocator)
    }
    has_save, save_sum, prog_sum := cloud_summary_json_locked(s, info.account_id, context.temp_allocator)
    resp := fmt.aprintf(
        `{{"ok":true,"account":{{"account_id":"%s","handle":"%s","agency_id":"%s"}},"has_save":%s,"cloud":%s,"progress":%s,"serverTimeS":%d}}`,
        info.account_id, json_escape(info.display_handle), json_escape(info.agency_id),
        has_save ? "true" : "false", save_sum, prog_sum, now_s, allocator = allocator)
    return 200, resp
}

// GET /api/v1/account/save
account_get_save_json :: proc(s: ^Station_Store, bearer_token: string, now_s: i64, allocator := context.temp_allocator) -> (int, string) {
    if err := account_store_ensure_schema(s); err != .None {
        return 500, strings.clone(`{"ok":false,"error":"schema_error"}`, allocator)
    }
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    info, ok := resolve_session_locked(s, bearer_token, now_s, context.temp_allocator)
    if !ok {
        return 401, strings.clone(`{"ok":false,"error":"unauthorized"}`, allocator)
    }
    _, _, prog_sum := cloud_summary_json_locked(s, info.account_id, context.temp_allocator)

    stmt, ok_q := sql_prepare(s.api, s.db,
        "SELECT app_version, sim_now_s, funds_usd, revision, payload_json, updated_s FROM account_saves WHERE account_id = ?")
    if !ok_q {
        return 500, strings.clone(`{"ok":false,"error":"query_failed"}`, allocator)
    }
    defer _ = s.api.finalize(stmt)
    sql_bind_str(s.api, stmt, 1, info.account_id)
    if s.api.step(stmt) != SQLITE_ROW {
        return 404, fmt.aprintf(`{{"ok":false,"error":"no_cloud_save","progress":%s,"serverTimeS":%d}}`, prog_sum, now_s, allocator = allocator)
    }
    ver := sql_col_str(s.api, stmt, 0, context.temp_allocator)
    sim_s := s.api.column_int64(stmt, 1)
    funds := s.api.column_int64(stmt, 2)
    rev := s.api.column_int64(stmt, 3)
    payload := sql_col_str(s.api, stmt, 4, context.temp_allocator)
    upd := s.api.column_int64(stmt, 5)
    if len(payload) == 0 || payload[0] != '{' { payload = "{}" }

    resp := fmt.aprintf(
        `{{"ok":true,"app_version":"%s","sim_now_s":%d,"funds_usd":%d,"revision":%d,"updated_s":%d,"progress":%s,"save":%s,"serverTimeS":%d}}`,
        json_escape(ver), sim_s, funds, rev, upd, prog_sum, payload, now_s, allocator = allocator)
    return 200, resp
}

// PUT /api/v1/account/save (optimistic revision check -> 409 Conflict if another device synced ahead)
account_put_save_json :: proc(s: ^Station_Store, bearer_token, body: string, now_s: i64, allocator := context.temp_allocator) -> (int, string) {
    if err := account_store_ensure_schema(s); err != .None {
        return 500, strings.clone(`{"ok":false,"error":"schema_error"}`, allocator)
    }

    save_obj, ok_save := json_extract_raw_object(body, "save", context.temp_allocator)
    if !ok_save || len(save_obj) < 2 || save_obj[0] != '{' {
        return 400, strings.clone(`{"ok":false,"error":"save_required","message":"Missing valid save JSON object."}`, allocator)
    }
    if len(save_obj) > MAX_SAVE_JSON_BYTES {
        return 413, strings.clone(`{"ok":false,"error":"save_too_large","message":"Save payload exceeds 900 KB cap."}`, allocator)
    }

    app_ver, ok_v := json_extract_string(body, "app_version")
    if !ok_v || len(app_ver) == 0 { app_ver = ORBIT_VERSION }
    sim_now_s, _ := json_extract_i64(body, "sim_now_s")
    funds_usd, ok_f := json_extract_i64(body, "funds_usd")
    if !ok_f { funds_usd = 4_500_000 }
    exp_rev, has_exp := json_extract_i64(body, "expected_revision")
    force_val, _ := json_extract_i64(body, "force")
    force_overwrite := force_val == 1 || strings.contains(body, `"force":true`) || strings.contains(body, `"force": true`)

    rank_lvl, ok_r := json_extract_i64(body, "rank_level")
    if !ok_r || rank_lvl < 1 { rank_lvl = 1 }
    first_sat, _ := json_extract_string(body, "first_sat_name")
    daily_net, _ := json_extract_i64(body, "daily_net_usd")
    ms_json, ok_ms := json_extract_raw_object(body, "milestones", context.temp_allocator)
    if !ok_ms || len(ms_json) > 32_768 { ms_json = "{}" }
    st_json, ok_st := json_extract_raw_object(body, "stats", context.temp_allocator)
    if !ok_st || len(st_json) > 32_768 { st_json = "{}" }

    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    info, ok_sess := resolve_session_locked(s, bearer_token, now_s, context.temp_allocator)
    if !ok_sess {
        return 401, strings.clone(`{"ok":false,"error":"unauthorized"}`, allocator)
    }

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b {
        return 500, strings.clone(`{"ok":false,"error":"db_busy"}`, allocator)
    }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    cur_rev: i64 = 0
    has_existing := false
    if r_stmt, ok_q := sql_prepare(s.api, s.db, "SELECT revision FROM account_saves WHERE account_id = ?"); ok_q {
        sql_bind_str(s.api, r_stmt, 1, info.account_id)
        if s.api.step(r_stmt) == SQLITE_ROW {
            has_existing = true
            cur_rev = s.api.column_int64(r_stmt, 0)
        }
        _ = s.api.finalize(r_stmt)
    }

    if has_existing && !force_overwrite && has_exp && exp_rev != cur_rev {
        _, cloud_sum, prog_sum := cloud_summary_json_locked(s, info.account_id, context.temp_allocator)
        return 409, fmt.aprintf(
            `{{"ok":false,"error":"revision_conflict","cloud":%s,"progress":%s,"serverTimeS":%d}}`,
            cloud_sum, prog_sum, now_s, allocator = allocator)
    }

    new_rev := cur_rev + 1
    sv_stmt, ok_sv := sql_prepare(s.api, s.db,
        `INSERT INTO account_saves (account_id, app_version, sim_now_s, funds_usd, revision, payload_json, updated_s)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(account_id) DO UPDATE SET
            app_version=excluded.app_version, sim_now_s=excluded.sim_now_s, funds_usd=excluded.funds_usd,
            revision=excluded.revision, payload_json=excluded.payload_json, updated_s=excluded.updated_s`)
    if !ok_sv { return 500, strings.clone(`{"ok":false,"error":"save_write_failed"}`, allocator) }
    sql_bind_str(s.api, sv_stmt, 1, info.account_id)
    sql_bind_str(s.api, sv_stmt, 2, app_ver)
    _ = s.api.bind_int64(sv_stmt, 3, sim_now_s)
    _ = s.api.bind_int64(sv_stmt, 4, funds_usd)
    _ = s.api.bind_int64(sv_stmt, 5, new_rev)
    sql_bind_str(s.api, sv_stmt, 6, save_obj)
    _ = s.api.bind_int64(sv_stmt, 7, now_s)
    rc_sv := s.api.step(sv_stmt)
    _ = s.api.finalize(sv_stmt)
    if rc_sv != SQLITE_DONE { return 500, strings.clone(`{"ok":false,"error":"save_write_failed"}`, allocator) }

    if pr_stmt, ok_pr := sql_prepare(s.api, s.db,
        `INSERT INTO account_progress (account_id, rank_level, milestones_json, stats_json, first_sat_name, daily_net_usd, updated_s)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(account_id) DO UPDATE SET
            rank_level=excluded.rank_level, milestones_json=excluded.milestones_json, stats_json=excluded.stats_json,
            first_sat_name=excluded.first_sat_name, daily_net_usd=excluded.daily_net_usd, updated_s=excluded.updated_s`); ok_pr {
        sql_bind_str(s.api, pr_stmt, 1, info.account_id)
        _ = s.api.bind_int(pr_stmt, 2, c.int(rank_lvl))
        sql_bind_str(s.api, pr_stmt, 3, ms_json)
        sql_bind_str(s.api, pr_stmt, 4, st_json)
        sql_bind_str(s.api, pr_stmt, 5, first_sat)
        _ = s.api.bind_int64(pr_stmt, 6, daily_net)
        _ = s.api.bind_int64(pr_stmt, 7, now_s)
        _ = s.api.step(pr_stmt)
        _ = s.api.finalize(pr_stmt)
    }

    if ok_cm, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_cm {
        return 500, strings.clone(`{"ok":false,"error":"commit_failed"}`, allocator)
    }
    committed = true

    return 200, fmt.aprintf(`{{"ok":true,"revision":%d,"updated_s":%d,"serverTimeS":%d}}`, new_rev, now_s, now_s, allocator = allocator)
}
