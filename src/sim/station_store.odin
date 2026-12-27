package sim

import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"

Station_Store :: struct {
    api:     ^SQLite_API,
    db:      ^SQLite_DB,
    db_path: string,
    mu:      sync.Mutex,
}

Station_Meta :: struct {
    station_id:        string,
    callsign:          string,
    epoch:             i64,
    first:             Instrument,
    last_clock:        i64,
    atlas_north_notch: bool,
    probe_count:       int,
    orbit_radius_km:   f64,
    dv_used_ms:        f64,
    station_angle_deg: f64,
    expedition_stage:  int,
    ending:            string,
}

Station_Event :: struct {
    seq:          i64,
    station_id:   string,
    occurred_at:  i64,
    kind:         string,
    payload_json: string,
}

Store_Error :: enum {
    None,
    SQLite_Unavailable,
    Open_Failed,
    Schema_Failed,
    Not_Found,
    Already_Exists,
    Clock_Before_Launch,
    Clock_Moved_Backward,
    Invalid_Argument,
    Plan_Rejected_Reserve,
    Plan_Rejected_Missed,
    Plan_Rejected_Orbit,
    IO_Error,
    Integrity_Failed,
}

json_escape :: proc(s: string, allocator := context.temp_allocator) -> string {
    b: strings.Builder
    strings.builder_init(&b, allocator)
    for i in 0..<len(s) {
        ch := s[i]
        switch ch {
        case '"':  strings.write_string(&b, `\"`)
        case '\\': strings.write_string(&b, `\\`)
        case '\n': strings.write_string(&b, `\n`)
        case '\r': strings.write_string(&b, `\r`)
        case '\t': strings.write_string(&b, `\t`)
        case:      strings.write_byte(&b, ch)
        }
    }
    return strings.to_string(b)
}

store_open :: proc(db_path: string) -> (^Station_Store, Store_Error) {
    api, ok := sqlite_load()
    if !ok {
        return nil, .SQLite_Unavailable
    }
    cpath := strings.clone_to_cstring(db_path, context.temp_allocator)
    db: ^SQLite_DB
    rc := api.open_v2(cpath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
    if rc != SQLITE_OK || db == nil {
        if db != nil { _ = api.close(db) }
        return nil, .Open_Failed
    }
    _ = api.busy_timeout(db, 5000)

    pragmas := `
PRAGMA journal_mode = WAL;
PRAGMA synchronous = FULL;
PRAGMA foreign_keys = ON;
`
    if ok_p, _ := sql_exec(api, db, pragmas); !ok_p {
        _ = api.close(db)
        return nil, .Schema_Failed
    }

    schema := `
CREATE TABLE IF NOT EXISTS stations (
    station_id        TEXT PRIMARY KEY,
    callsign          TEXT NOT NULL,
    epoch             INTEGER NOT NULL,
    first_instrument  TEXT NOT NULL,
    last_clock        INTEGER NOT NULL,
    atlas_north_notch INTEGER NOT NULL DEFAULT 0,
    probe_count       INTEGER NOT NULL DEFAULT 1,
    orbit_radius_km   REAL NOT NULL DEFAULT 1840.0,
    dv_used_ms        REAL NOT NULL DEFAULT 0.0,
    station_angle_deg REAL NOT NULL DEFAULT 0.0,
    expedition_stage  INTEGER NOT NULL DEFAULT 1,
    ending            TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS orbit_plans (
    station_id  TEXT NOT NULL,
    probe_id    TEXT NOT NULL DEFAULT 'wren-01',
    orbit       INTEGER NOT NULL,
    instrument  TEXT NOT NULL,
    send_second INTEGER NOT NULL,
    created_at  INTEGER NOT NULL,
    PRIMARY KEY (station_id, probe_id, orbit),
    FOREIGN KEY (station_id) REFERENCES stations(station_id)
);
CREATE TABLE IF NOT EXISTS observations (
    obs_id       TEXT PRIMARY KEY,
    station_id   TEXT NOT NULL,
    probe_id     TEXT NOT NULL DEFAULT 'wren-01',
    orbit        INTEGER NOT NULL,
    instrument   TEXT NOT NULL,
    sent_offset  INTEGER NOT NULL,
    acquired_at  INTEGER NOT NULL,
    received_at  INTEGER NOT NULL,
    size_mib     INTEGER NOT NULL,
    charge_after INTEGER NOT NULL,
    finding_code TEXT NOT NULL,
    reward_seq   INTEGER NOT NULL,
    published    INTEGER NOT NULL DEFAULT 0,
    bearing_deg  REAL NOT NULL DEFAULT 0.0,
    FOREIGN KEY (station_id) REFERENCES stations(station_id)
);
CREATE TABLE IF NOT EXISTS events (
    seq          INTEGER PRIMARY KEY AUTOINCREMENT,
    station_id   TEXT NOT NULL,
    occurred_at  INTEGER NOT NULL,
    kind         TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    FOREIGN KEY (station_id) REFERENCES stations(station_id)
);
CREATE TABLE IF NOT EXISTS commands (
    request_key   TEXT PRIMARY KEY,
    station_id    TEXT NOT NULL,
    kind          TEXT NOT NULL,
    status_code   INTEGER NOT NULL,
    response_json TEXT NOT NULL,
    created_at    INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS relay_slots (
    relay_id     TEXT NOT NULL,
    slot_start   INTEGER NOT NULL,
    station_id   TEXT NOT NULL,
    payload_name TEXT NOT NULL,
    request_key  TEXT NOT NULL,
    booked_at    INTEGER NOT NULL,
    PRIMARY KEY (relay_id, slot_start)
);
`
    if ok_s, _ := sql_exec(api, db, schema); !ok_s {
        _ = api.close(db)
        return nil, .Schema_Failed
    }

    s := new(Station_Store)
    s.api = api
    s.db = db
    s.db_path = strings.clone(db_path)
    return s, .None
}

store_close :: proc(s: ^Station_Store) {
    if s == nil { return }
    sync.mutex_lock(&s.mu)
    if s.db != nil {
        _ = s.api.close(s.db)
        s.db = nil
    }
    sync.mutex_unlock(&s.mu)
    delete(s.db_path)
    free(s)
}

@(private)
append_event_tx :: proc(s: ^Station_Store, station_id: string, occurred_at: i64, kind, payload_json: string) -> (i64, bool) {
    stmt, ok := sql_prepare(s.api, s.db, "INSERT INTO events (station_id, occurred_at, kind, payload_json) VALUES (?, ?, ?, ?)")
    if !ok { return 0, false }
    defer _ = s.api.finalize(stmt)
    sql_bind_str(s.api, stmt, 1, station_id)
    _ = s.api.bind_int64(stmt, 2, occurred_at)
    sql_bind_str(s.api, stmt, 3, kind)
    sql_bind_str(s.api, stmt, 4, payload_json)
    if s.api.step(stmt) != SQLITE_DONE { return 0, false }
    return s.api.last_insert_rowid(s.db), true
}

@(private)
load_station_meta_tx :: proc(s: ^Station_Store, station_id: string, allocator := context.temp_allocator) -> (Station_Meta, bool) {
    stmt, ok := sql_prepare(s.api, s.db,
        "SELECT station_id, callsign, epoch, first_instrument, last_clock, atlas_north_notch, probe_count, orbit_radius_km, dv_used_ms, station_angle_deg, expedition_stage, ending FROM stations WHERE station_id = ?")
    if !ok { return {}, false }
    defer _ = s.api.finalize(stmt)
    sql_bind_str(s.api, stmt, 1, station_id)
    if s.api.step(stmt) != SQLITE_ROW {
        return {}, false
    }
    first_str := sql_col_str(s.api, stmt, 3, context.temp_allocator)
    first_ins, _ := parse_instrument(first_str)
    meta := Station_Meta{
        station_id        = sql_col_str(s.api, stmt, 0, allocator),
        callsign          = sql_col_str(s.api, stmt, 1, allocator),
        epoch             = s.api.column_int64(stmt, 2),
        first             = first_ins,
        last_clock        = s.api.column_int64(stmt, 4),
        atlas_north_notch = s.api.column_int(stmt, 5) != 0,
        probe_count       = int(s.api.column_int(stmt, 6)),
        orbit_radius_km   = s.api.column_double(stmt, 7),
        dv_used_ms        = s.api.column_double(stmt, 8),
        station_angle_deg = s.api.column_double(stmt, 9),
        expedition_stage  = int(s.api.column_int(stmt, 10)),
        ending            = sql_col_str(s.api, stmt, 11, allocator),
    }
    return meta, true
}

@(private)
load_plans_tx :: proc(s: ^Station_Store, station_id, probe_id: string, allocator := context.temp_allocator) -> [dynamic]Orbit_Override {
    plans := make([dynamic]Orbit_Override, allocator)
    stmt, ok := sql_prepare(s.api, s.db,
        "SELECT orbit, instrument, send_second FROM orbit_plans WHERE station_id = ? AND probe_id = ? ORDER BY orbit ASC")
    if !ok { return plans }
    defer _ = s.api.finalize(stmt)
    sql_bind_str(s.api, stmt, 1, station_id)
    sql_bind_str(s.api, stmt, 2, probe_id)
    for s.api.step(stmt) == SQLITE_ROW {
        orb := int(s.api.column_int(stmt, 0))
        ins_str := sql_col_str(s.api, stmt, 1, context.temp_allocator)
        ins, ok_i := parse_instrument(ins_str)
        sent := int(s.api.column_int(stmt, 2))
        if ok_i {
            append(&plans, Orbit_Override{orbit = orb, sensor = ins, sent = sent})
        }
    }
    return plans
}

@(private)
observation_exists_tx :: proc(s: ^Station_Store, obs_id: string) -> bool {
    stmt, ok := sql_prepare(s.api, s.db, "SELECT 1 FROM observations WHERE obs_id = ?")
    if !ok { return false }
    defer _ = s.api.finalize(stmt)
    sql_bind_str(s.api, stmt, 1, obs_id)
    return s.api.step(stmt) == SQLITE_ROW
}

@(private)
latest_cursor_tx :: proc(s: ^Station_Store, station_id: string) -> i64 {
    stmt, ok := sql_prepare(s.api, s.db, "SELECT COALESCE(MAX(seq), 0) FROM events WHERE station_id = ?")
    if !ok { return 0 }
    defer _ = s.api.finalize(stmt)
    sql_bind_str(s.api, stmt, 1, station_id)
    if s.api.step(stmt) == SQLITE_ROW {
        return s.api.column_int64(stmt, 0)
    }
    return 0
}

store_create_station :: proc(
    s: ^Station_Store,
    station_id: string,
    callsign: string,
    epoch: i64,
    first: Instrument,
    probe_count := 1,
    station_angle_deg := 0.0,
) -> Store_Error {
    if len(station_id) == 0 || first == .Burst || epoch < 0 || probe_count < 1 {
        return .Invalid_Argument
    }
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b { return .IO_Error }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    if _, exists := load_station_meta_tx(s, station_id); exists {
        return .Already_Exists
    }
    stmt, ok := sql_prepare(s.api, s.db,
        "INSERT INTO stations (station_id, callsign, epoch, first_instrument, last_clock, probe_count, station_angle_deg) VALUES (?, ?, ?, ?, ?, ?, ?)")
    if !ok { return .IO_Error }
    defer _ = s.api.finalize(stmt)
    sql_bind_str(s.api, stmt, 1, station_id)
    sql_bind_str(s.api, stmt, 2, len(callsign) > 0 ? callsign : station_id)
    _ = s.api.bind_int64(stmt, 3, epoch)
    sql_bind_str(s.api, stmt, 4, instrument_name(first))
    _ = s.api.bind_int64(stmt, 5, epoch)
    _ = s.api.bind_int(stmt, 6, c.int(probe_count))
    _ = s.api.bind_double(stmt, 7, station_angle_deg)
    if s.api.step(stmt) != SQLITE_DONE { return .IO_Error }

    ev_payload := fmt.tprintf(`{{"station_id":"%s","first":"%s","epoch":%d,"probes":%d}}`,
        json_escape(station_id), instrument_name(first), epoch, probe_count)
    if _, ok_ev := append_event_tx(s, station_id, epoch, "station_launched", ev_payload); !ok_ev {
        return .IO_Error
    }
    if ok_c, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_c { return .IO_Error }
    committed = true
    return .None
}

// Authoritative chronological catch-up inside an active BEGIN IMMEDIATE transaction.
// Never records or reveals an undelivered observation!
@(private)
catch_up_tx :: proc(s: ^Station_Store, meta: ^Station_Meta, now_unix: i64) -> (added: int, err: Store_Error) {
    if now_unix < meta.epoch { return 0, .Clock_Before_Launch }
    if now_unix < meta.last_clock { return 0, .Clock_Moved_Backward }

    age := int(now_unix - meta.epoch)
    current_orbit, elapsed := orbit_at_age(age)
    probes := max(1, meta.probe_count)

    for k in 1..=current_orbit {
        start_sec := orbit_start(k)
        pass_elapsed := k < current_orbit ? orbit_start(k + 1) - start_sec : elapsed
        for p_idx in 1..=probes {
            probe_id := fmt.tprintf("wren-%02d", p_idx)
            plans := load_plans_tx(s, meta.station_id, probe_id, context.temp_allocator)
            probe_first := p_idx % 2 == 1 ? meta.first : alternate_instrument(meta.first)
            ord := scheduled_order(probe_first, k, plans[:])
            pass := observe(ord.sensor, ord.sent, pass_elapsed)
            if pass.phase != .Delivered {
                continue
            }
            obs_id := fmt.tprintf("obs-%s-%s-%d-o%03d-%s",
                meta.station_id, probe_id, meta.epoch, k, instrument_name(ord.sensor))
            if observation_exists_tx(s, obs_id) {
                continue
            }
            acq_at := meta.epoch + i64(start_sec + CAPTURE_TIME)
            rcv_at := meta.epoch + i64(start_sec + pass.complete)
            finding := default_finding_code(ord.sensor)
            ev_payload := fmt.tprintf(
                `{{"obs_id":"%s","probe_id":"%s","orbit":%d,"instrument":"%s","acquired_at":%d,"received_at":%d,"size_mib":%d,"charge_after":%d,"finding":"%s"}}`,
                json_escape(obs_id), json_escape(probe_id), k, instrument_name(ord.sensor),
                acq_at, rcv_at, pass.size, pass.charge, finding)
            ev_seq, ok_ev := append_event_tx(s, meta.station_id, rcv_at, "observation_delivered", ev_payload)
            if !ok_ev { return added, .IO_Error }

            stmt, ok_ins := sql_prepare(s.api, s.db,
                "INSERT INTO observations (obs_id, station_id, probe_id, orbit, instrument, sent_offset, acquired_at, received_at, size_mib, charge_after, finding_code, reward_seq, bearing_deg) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)")
            if !ok_ins { return added, .IO_Error }
            sql_bind_str(s.api, stmt, 1, obs_id)
            sql_bind_str(s.api, stmt, 2, meta.station_id)
            sql_bind_str(s.api, stmt, 3, probe_id)
            _ = s.api.bind_int(stmt, 4, c.int(k))
            sql_bind_str(s.api, stmt, 5, instrument_name(ord.sensor))
            _ = s.api.bind_int(stmt, 6, c.int(ord.sent))
            _ = s.api.bind_int64(stmt, 7, acq_at)
            _ = s.api.bind_int64(stmt, 8, rcv_at)
            _ = s.api.bind_int(stmt, 9, c.int(pass.size))
            _ = s.api.bind_int(stmt, 10, c.int(pass.charge))
            sql_bind_str(s.api, stmt, 11, finding)
            _ = s.api.bind_int64(stmt, 12, ev_seq)
            // Bearing depends on station angle & orbit geometry
            bearing := meta.station_angle_deg + f64((k * 17) % 360) * 0.1
            _ = s.api.bind_double(stmt, 13, bearing)
            rc := s.api.step(stmt)
            _ = s.api.finalize(stmt)
            if rc != SQLITE_DONE { return added, .IO_Error }
            added += 1
        }
    }

    if now_unix > meta.last_clock {
        upd, ok_u := sql_prepare(s.api, s.db, "UPDATE stations SET last_clock = ? WHERE station_id = ?")
        if !ok_u { return added, .IO_Error }
        _ = s.api.bind_int64(upd, 1, now_unix)
        sql_bind_str(s.api, upd, 2, meta.station_id)
        rc := s.api.step(upd)
        _ = s.api.finalize(upd)
        if rc != SQLITE_DONE { return added, .IO_Error }
        meta.last_clock = now_unix
    }
    return added, .None
}

store_catch_up :: proc(s: ^Station_Store, station_id: string, now_unix: i64) -> (added: int, err: Store_Error) {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b { return 0, .IO_Error }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    meta, found := load_station_meta_tx(s, station_id)
    if !found { return 0, .Not_Found }
    added, err = catch_up_tx(s, &meta, now_unix)
    if err != .None { return added, err }

    if ok_c, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_c { return added, .IO_Error }
    committed = true
    return added, .None
}

// Idempotent plan submission keyed by request_key.
store_submit_plan :: proc(
    s: ^Station_Store,
    station_id: string,
    request_key: string,
    target_orbit: int,
    sensor: Instrument,
    sent: int,
    now_unix: i64,
    probe_id := "wren-01",
    allocator := context.allocator,
) -> (status_code: int, response_json: string, err: Store_Error) {
    if len(request_key) == 0 {
        return 400, strings.clone(`{"error":"request_key is required"}`, allocator), .Invalid_Argument
    }
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b { return 500, strings.clone(`{"error":"db_busy"}`, allocator), .IO_Error }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    // Check idempotency table first!
    if chk, ok_c := sql_prepare(s.api, s.db, "SELECT status_code, response_json FROM commands WHERE request_key = ?"); ok_c {
        defer _ = s.api.finalize(chk)
        sql_bind_str(s.api, chk, 1, request_key)
        if s.api.step(chk) == SQLITE_ROW {
            code := int(s.api.column_int(chk, 0))
            body := sql_col_str(s.api, chk, 1, allocator)
            _, _ = sql_exec(s.api, s.db, "COMMIT")
            committed = true
            return code, body, .None
        }
    }

    meta, found := load_station_meta_tx(s, station_id)
    if !found {
        return 404, strings.clone(`{"error":"station_not_found"}`, allocator), .Not_Found
    }
    if _, cerr := catch_up_tx(s, &meta, now_unix); cerr != .None {
        return 409, strings.clone(`{"error":"clock_error"}`, allocator), cerr
    }

    current_orbit, _ := orbit_at_age(int(now_unix - meta.epoch))
    fc := forecast(sensor, sent)
    if target_orbit <= current_orbit {
        body := fmt.aprintf(`{{"ok":false,"error":"orbit_not_future","current_orbit":%d,"requested_orbit":%d}}`, current_orbit, target_orbit, allocator = allocator)
        status_code = 422
        err = .Plan_Rejected_Orbit
        save_cmd_tx(s, request_key, station_id, "plan", status_code, body, now_unix)
        _, _ = sql_exec(s.api, s.db, "COMMIT")
        committed = true
        return status_code, body, err
    }
    if sent < 0 || sent > MAX_SEND || fc.result != .Viable {
        reason := fc.result == .Reserve ? "reserve_violation" : "missed_contact"
        body := fmt.aprintf(`{{"ok":false,"error":"%s","projected_charge":%d,"latest_send":%d}}`, reason, fc.projected_charge, fc.latest_send, allocator = allocator)
        status_code = 422
        err = fc.result == .Reserve ? .Plan_Rejected_Reserve : .Plan_Rejected_Missed
        save_cmd_tx(s, request_key, station_id, "plan", status_code, body, now_unix)
        _, _ = sql_exec(s.api, s.db, "COMMIT")
        committed = true
        return status_code, body, err
    }

    // Upsert orbit override
    ins, ok_i := sql_prepare(s.api, s.db,
        "INSERT INTO orbit_plans (station_id, probe_id, orbit, instrument, send_second, created_at) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(station_id, probe_id, orbit) DO UPDATE SET instrument=excluded.instrument, send_second=excluded.send_second, created_at=excluded.created_at")
    if !ok_i { return 500, strings.clone(`{"error":"plan_insert_failed"}`, allocator), .IO_Error }
    sql_bind_str(s.api, ins, 1, station_id)
    sql_bind_str(s.api, ins, 2, probe_id)
    _ = s.api.bind_int(ins, 3, c.int(target_orbit))
    sql_bind_str(s.api, ins, 4, instrument_name(sensor))
    _ = s.api.bind_int(ins, 5, c.int(sent))
    _ = s.api.bind_int64(ins, 6, now_unix)
    rc := s.api.step(ins)
    _ = s.api.finalize(ins)
    if rc != SQLITE_DONE { return 500, strings.clone(`{"error":"plan_write_failed"}`, allocator), .IO_Error }

    ev_payload := fmt.tprintf(`{{"probe_id":"%s","orbit":%d,"instrument":"%s","send":%d,"projected_charge":%d}}`,
        json_escape(probe_id), target_orbit, instrument_name(sensor), sent, fc.projected_charge)
    seq, _ := append_event_tx(s, station_id, now_unix, "plan_saved", ev_payload)

    body := fmt.aprintf(
        `{{"ok":true,"station_id":"%s","probe_id":"%s","orbit":%d,"instrument":"%s","send":%d,"projected_charge":%d,"event_cursor":%d}}`,
        json_escape(station_id), json_escape(probe_id), target_orbit, instrument_name(sensor), sent, fc.projected_charge, seq,
        allocator = allocator)
    save_cmd_tx(s, request_key, station_id, "plan", 200, body, now_unix)

    if ok_cm, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_cm {
        delete(body, allocator)
        return 500, strings.clone(`{"error":"commit_failed"}`, allocator), .IO_Error
    }
    committed = true
    return 200, body, .None
}

@(private)
save_cmd_tx :: proc(s: ^Station_Store, request_key, station_id, kind: string, status_code: int, response_json: string, now_unix: i64) {
    stmt, ok := sql_prepare(s.api, s.db,
        "INSERT OR IGNORE INTO commands (request_key, station_id, kind, status_code, response_json, created_at) VALUES (?, ?, ?, ?, ?, ?)")
    if !ok { return }
    defer _ = s.api.finalize(stmt)
    sql_bind_str(s.api, stmt, 1, request_key)
    sql_bind_str(s.api, stmt, 2, station_id)
    sql_bind_str(s.api, stmt, 3, kind)
    _ = s.api.bind_int(stmt, 4, c.int(status_code))
    sql_bind_str(s.api, stmt, 5, response_json)
    _ = s.api.bind_int64(stmt, 6, now_unix)
    _ = s.api.step(stmt)
}

// Knowledge-filtered HTTP snapshot JSON. Never reveals undelivered observations, findings, or counts!
store_snapshot_json :: proc(s: ^Station_Store, station_id: string, now_unix: i64, allocator := context.allocator) -> (status_code: int, json_body: string, err: Store_Error) {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b {
        return 500, strings.clone(`{"error":"db_busy"}`, allocator), .IO_Error
    }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    meta, found := load_station_meta_tx(s, station_id)
    if !found {
        return 404, strings.clone(`{"error":"station_not_found"}`, allocator), .Not_Found
    }
    if _, cerr := catch_up_tx(s, &meta, now_unix); cerr != .None {
        return 409, strings.clone(`{"error":"clock_error"}`, allocator), cerr
    }

    age := int(now_unix - meta.epoch)
    plans := load_plans_tx(s, station_id, "wren-01", context.temp_allocator)
    summary := evaluate_flight(meta.first, plans[:], age)
    cursor := latest_cursor_tx(s, station_id)

    // Read ONLY delivered observations stored in observations table.
    b: strings.Builder
    strings.builder_init(&b, allocator)
    fmt.sbprintf(&b,
        `{{"station_id":"%s","callsign":"%s","orbit":%d,"elapsed":%d,"next_pass_in":%d,"instrument":"%s","phase":"%v","last_confirmed_charge":%d,"received_mib":%d,"size_mib":%d,"event_cursor":%d,"next_orbit":{{"orbit":%d,"instrument":"%s","overridden":%s}},"journal":[`,
        json_escape(meta.station_id), json_escape(meta.callsign),
        summary.orbit, summary.elapsed, summary.next_pass_in,
        instrument_name(summary.current.sensor), summary.current_pass.phase,
        summary.current_pass.charge, summary.current_pass.received, summary.current_pass.size,
        cursor,
        summary.next_orbit.orbit, instrument_name(summary.next_orbit.sensor),
        summary.next_orbit.overridden ? "true" : "false")

    delivered_count := 0
    if stmt, ok_q := sql_prepare(s.api, s.db,
        "SELECT obs_id, probe_id, orbit, instrument, acquired_at, received_at, size_mib, charge_after, finding_code, reward_seq FROM observations WHERE station_id = ? ORDER BY received_at ASC, obs_id ASC"); ok_q {
        defer _ = s.api.finalize(stmt)
        sql_bind_str(s.api, stmt, 1, station_id)
        for s.api.step(stmt) == SQLITE_ROW {
            if delivered_count > 0 { strings.write_byte(&b, ',') }
            oid := sql_col_str(s.api, stmt, 0, context.temp_allocator)
            pid := sql_col_str(s.api, stmt, 1, context.temp_allocator)
            orb := int(s.api.column_int(stmt, 2))
            ins := sql_col_str(s.api, stmt, 3, context.temp_allocator)
            acq := s.api.column_int64(stmt, 4)
            rcv := s.api.column_int64(stmt, 5)
            sz  := int(s.api.column_int(stmt, 6))
            chg := int(s.api.column_int(stmt, 7))
            fnd := sql_col_str(s.api, stmt, 8, context.temp_allocator)
            rseq := s.api.column_int64(stmt, 9)
            fmt.sbprintf(&b,
                `{{"obs_id":"%s","probe_id":"%s","orbit":%d,"instrument":"%s","acquired_at":%d,"received_at":%d,"size_mib":%d,"charge_after":%d,"finding":"%s","reward_seq":%d}}`,
                json_escape(oid), json_escape(pid), orb, json_escape(ins), acq, rcv, sz, chg, json_escape(fnd), rseq)
            delivered_count += 1
        }
    }
    fmt.sbprintf(&b, `],"delivered_count":%d}}`, delivered_count)

    if ok_c, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_c {
        strings.builder_destroy(&b)
        return 500, strings.clone(`{"error":"commit_failed"}`, allocator), .IO_Error
    }
    committed = true
    return 200, strings.to_string(b), .None
}

store_poll_events_json :: proc(s: ^Station_Store, station_id: string, after_seq: i64, now_unix: i64, allocator := context.allocator) -> (status_code: int, json_body: string, err: Store_Error) {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b {
        return 500, strings.clone(`{"error":"db_busy"}`, allocator), .IO_Error
    }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    meta, found := load_station_meta_tx(s, station_id)
    if !found {
        return 404, strings.clone(`{"error":"station_not_found"}`, allocator), .Not_Found
    }
    if _, cerr := catch_up_tx(s, &meta, now_unix); cerr != .None {
        return 409, strings.clone(`{"error":"clock_error"}`, allocator), cerr
    }

    cursor := latest_cursor_tx(s, station_id)
    b: strings.Builder
    strings.builder_init(&b, allocator)
    fmt.sbprintf(&b, `{{"station_id":"%s","cursor":%d,"events":[`, json_escape(station_id), cursor)

    count := 0
    if stmt, ok_q := sql_prepare(s.api, s.db,
        "SELECT seq, occurred_at, kind, payload_json FROM events WHERE station_id = ? AND seq > ? ORDER BY seq ASC"); ok_q {
        defer _ = s.api.finalize(stmt)
        sql_bind_str(s.api, stmt, 1, station_id)
        _ = s.api.bind_int64(stmt, 2, after_seq)
        for s.api.step(stmt) == SQLITE_ROW {
            if count > 0 { strings.write_byte(&b, ',') }
            seq := s.api.column_int64(stmt, 0)
            occ := s.api.column_int64(stmt, 1)
            knd := sql_col_str(s.api, stmt, 2, context.temp_allocator)
            pld := sql_col_str(s.api, stmt, 3, context.temp_allocator)
            fmt.sbprintf(&b, `{{"seq":%d,"occurred_at":%d,"kind":"%s","payload":%s}}`, seq, occ, json_escape(knd), pld)
            count += 1
        }
    }
    strings.write_string(&b, "]}")

    if ok_c, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_c {
        strings.builder_destroy(&b)
        return 500, strings.clone(`{"error":"commit_failed"}`, allocator), .IO_Error
    }
    committed = true
    return 200, strings.to_string(b), .None
}

store_observation_count :: proc(s: ^Station_Store, station_id: string) -> int {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)
    stmt, ok := sql_prepare(s.api, s.db, "SELECT COUNT(*) FROM observations WHERE station_id = ?")
    if !ok { return -1 }
    defer _ = s.api.finalize(stmt)
    sql_bind_str(s.api, stmt, 1, station_id)
    if s.api.step(stmt) == SQLITE_ROW {
        return int(s.api.column_int(stmt, 0))
    }
    return 0
}

// Online SQLite backup via VACUUM INTO (consistent even with WAL active).
store_backup :: proc(s: ^Station_Store, backup_path: string) -> Store_Error {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)
    if os.exists(backup_path) {
        _ = os.remove(backup_path)
    }
    query := fmt.tprintf("VACUUM INTO %s;", sql_quote_literal(backup_path))
    if ok, _ := sql_exec(s.api, s.db, query); !ok {
        return .IO_Error
    }
    return .None
}

// Restores a SQLite backup into an isolated destination path and verifies PRAGMA integrity_check.
store_restore_isolated :: proc(backup_path, target_db_path: string) -> Store_Error {
    if os.exists(target_db_path) {
        return .Already_Exists
    }
    bytes, rerr := os.read_entire_file(backup_path, context.temp_allocator)
    if rerr != nil {
        return .Not_Found
    }
    if write_file_atomic(target_db_path, bytes) != .None {
        return .IO_Error
    }
    restored, oerr := store_open(target_db_path)
    if oerr != .None {
        _ = os.remove(target_db_path)
        return oerr
    }
    defer store_close(restored)

    stmt, ok := sql_prepare(restored.api, restored.db, "PRAGMA integrity_check;")
    if !ok { return .Integrity_Failed }
    defer _ = restored.api.finalize(stmt)
    if restored.api.step(stmt) != SQLITE_ROW {
        return .Integrity_Failed
    }
    result := sql_col_str(restored.api, stmt, 0, context.temp_allocator)
    if result != "ok" {
        return .Integrity_Failed
    }
    return .None
}
