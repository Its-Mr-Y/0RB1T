package sim

import "core:c"
import "core:fmt"
import "core:strings"
import "core:sync"

// =========================================================================
// PERSISTENT SOLAR SYSTEM UNIVERSE STORE (SQLite WAL, Multi-Agency)
// =========================================================================

universe_store_ensure_schema :: proc(s: ^Station_Store) -> Store_Error {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    schema := `
CREATE TABLE IF NOT EXISTS universe_meta (
    id             INTEGER PRIMARY KEY CHECK (id = 1),
    seed           INTEGER NOT NULL,
    epoch_s        INTEGER NOT NULL,
    now_s          INTEGER NOT NULL,
    next_obj_id    INTEGER NOT NULL,
    next_event_seq INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS universe_objects (
    obj_id            INTEGER PRIMARY KEY,
    designation       TEXT NOT NULL,
    unid_code         TEXT NOT NULL,
    kind              INTEGER NOT NULL,
    true_kind         INTEGER NOT NULL,
    parent_body       INTEGER NOT NULL,
    a_km              REAL NOT NULL,
    e                 REAL NOT NULL,
    i_rad             REAL NOT NULL,
    lan_rad           REAL NOT NULL,
    argp_rad          REAL NOT NULL,
    m0_rad            REAL NOT NULL,
    orbit_epoch_s     INTEGER NOT NULL,
    mass_kg           REAL NOT NULL,
    radius_m          REAL NOT NULL,
    spectral          INTEGER NOT NULL,
    platinum_ppm      REAL NOT NULL,
    water_ice_pct     REAL NOT NULL,
    health_pct        REAL NOT NULL,
    owner_agency      TEXT NOT NULL,
    is_relay          INTEGER NOT NULL,
    relay_discount    REAL NOT NULL,
    discovered_by     TEXT NOT NULL,
    discovered_at     INTEGER NOT NULL,
    dv_budget_ms      REAL NOT NULL,
    alive             INTEGER NOT NULL,
    propulsion        INTEGER NOT NULL DEFAULT 0,
    power_source      INTEGER NOT NULL DEFAULT 0,
    battery_wh        REAL NOT NULL DEFAULT 0,
    propellant_kg     REAL NOT NULL DEFAULT 0,
    rad_dose_krad     REAL NOT NULL DEFAULT 0,
    rad_fault         INTEGER NOT NULL DEFAULT 0,
    spin_period_s     REAL NOT NULL DEFAULT 0,
    is_tumbling       INTEGER NOT NULL DEFAULT 0,
    lagrange_point    INTEGER NOT NULL DEFAULT 0,
    in_safe_mode      INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS agency_accounts (
    agency_id        TEXT PRIMARY KEY,
    name             TEXT NOT NULL,
    funds_usd        INTEGER NOT NULL,
    daily_burn_usd   INTEGER NOT NULL,
    science_sold_usd INTEGER NOT NULL,
    ore_revenue_usd  INTEGER NOT NULL,
    discoveries      INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS agency_catalog (
    agency_id            TEXT NOT NULL,
    obj_id               INTEGER NOT NULL,
    knowledge_level      INTEGER NOT NULL,
    sigma_km             REAL NOT NULL,
    along_track_sigma_km REAL NOT NULL DEFAULT 0,
    last_observed_s      INTEGER NOT NULL,
    observation_count    INTEGER NOT NULL,
    catalogued           INTEGER NOT NULL,
    notes                TEXT NOT NULL,
    PRIMARY KEY (agency_id, obj_id)
);
CREATE TABLE IF NOT EXISTS universe_events (
    seq         INTEGER PRIMARY KEY,
    occurred_s  INTEGER NOT NULL,
    kind        INTEGER NOT NULL,
    agency_id   TEXT NOT NULL,
    obj_id      INTEGER NOT NULL,
    headline    TEXT NOT NULL,
    detail      TEXT NOT NULL
);
`
    if ok, _ := sql_exec(s.api, s.db, schema); !ok {
        return .Schema_Failed
    }
    // Idempotent column migrations for existing pre-physics databases (ignore duplicate column errors).
    migrations := [?]string{
        "ALTER TABLE universe_objects ADD COLUMN propulsion INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE universe_objects ADD COLUMN power_source INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE universe_objects ADD COLUMN battery_wh REAL NOT NULL DEFAULT 0;",
        "ALTER TABLE universe_objects ADD COLUMN propellant_kg REAL NOT NULL DEFAULT 0;",
        "ALTER TABLE universe_objects ADD COLUMN rad_dose_krad REAL NOT NULL DEFAULT 0;",
        "ALTER TABLE universe_objects ADD COLUMN rad_fault INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE universe_objects ADD COLUMN spin_period_s REAL NOT NULL DEFAULT 0;",
        "ALTER TABLE universe_objects ADD COLUMN is_tumbling INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE universe_objects ADD COLUMN lagrange_point INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE universe_objects ADD COLUMN in_safe_mode INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE agency_catalog ADD COLUMN along_track_sigma_km REAL NOT NULL DEFAULT 0;",
    }
    for m in migrations {
        _, _ = sql_exec(s.api, s.db, m)
    }
    return .None
}

// Saves the full Solar System state, all 1,500+ objects, agency knowledge, and emergent events atomically.
universe_store_save :: proc(s: ^Station_Store, u: ^Universe, ag: ^Agency) -> Store_Error {
    if err := universe_store_ensure_schema(s); err != .None { return err }
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b { return .IO_Error }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    // Meta
    m_stmt, ok_m := sql_prepare(s.api, s.db,
        "INSERT OR REPLACE INTO universe_meta (id, seed, epoch_s, now_s, next_obj_id, next_event_seq) VALUES (1, ?, ?, ?, ?, ?)")
    if !ok_m { return .IO_Error }
    _ = s.api.bind_int64(m_stmt, 1, i64(u.seed))
    _ = s.api.bind_int64(m_stmt, 2, u.epoch_s)
    _ = s.api.bind_int64(m_stmt, 3, u.now_s)
    _ = s.api.bind_int64(m_stmt, 4, i64(u.next_obj_id))
    _ = s.api.bind_int64(m_stmt, 5, i64(u.next_event_seq))
    rc_m := s.api.step(m_stmt)
    _ = s.api.finalize(m_stmt)
    if rc_m != SQLITE_DONE { return .IO_Error }

    // Agency account
    if ag != nil {
        a_stmt, ok_a := sql_prepare(s.api, s.db,
            "INSERT OR REPLACE INTO agency_accounts (agency_id, name, funds_usd, daily_burn_usd, science_sold_usd, ore_revenue_usd, discoveries) VALUES (?, ?, ?, ?, ?, ?, ?)")
        if !ok_a { return .IO_Error }
        sql_bind_str(s.api, a_stmt, 1, ag.id)
        sql_bind_str(s.api, a_stmt, 2, ag.name)
        _ = s.api.bind_int64(a_stmt, 3, ag.funds_usd)
        _ = s.api.bind_int64(a_stmt, 4, ag.daily_burn_usd)
        _ = s.api.bind_int64(a_stmt, 5, ag.science_sold_usd)
        _ = s.api.bind_int64(a_stmt, 6, ag.ore_revenue_usd)
        _ = s.api.bind_int(a_stmt, 7, c.int(ag.discoveries))
        rc_a := s.api.step(a_stmt)
        _ = s.api.finalize(a_stmt)
        if rc_a != SQLITE_DONE { return .IO_Error }
    }

    // Batch-upsert all simulated objects inside the single transaction (very fast in SQLite WAL!)
    o_stmt, ok_o := sql_prepare(s.api, s.db,
        `INSERT OR REPLACE INTO universe_objects
        (obj_id, designation, unid_code, kind, true_kind, parent_body, a_km, e, i_rad, lan_rad, argp_rad, m0_rad, orbit_epoch_s,
         mass_kg, radius_m, spectral, platinum_ppm, water_ice_pct, health_pct, owner_agency, is_relay, relay_discount,
         discovered_by, discovered_at, dv_budget_ms, alive,
         propulsion, power_source, battery_wh, propellant_kg, rad_dose_krad, rad_fault, spin_period_s, is_tumbling, lagrange_point, in_safe_mode)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`)
    if !ok_o { return .IO_Error }
    defer _ = s.api.finalize(o_stmt)

    for obj in u.objects {
        _ = s.api.reset(o_stmt)
        _ = s.api.clear_bindings(o_stmt)
        _ = s.api.bind_int64(o_stmt, 1, i64(obj.id))
        sql_bind_str(s.api, o_stmt, 2, obj.designation)
        sql_bind_str(s.api, o_stmt, 3, obj.unid_code)
        _ = s.api.bind_int(o_stmt, 4, c.int(obj.kind))
        _ = s.api.bind_int(o_stmt, 5, c.int(obj.true_kind))
        _ = s.api.bind_int(o_stmt, 6, c.int(obj.orbit.parent))
        _ = s.api.bind_double(o_stmt, 7, obj.orbit.a_km)
        _ = s.api.bind_double(o_stmt, 8, obj.orbit.e)
        _ = s.api.bind_double(o_stmt, 9, obj.orbit.i_rad)
        _ = s.api.bind_double(o_stmt, 10, obj.orbit.lan_rad)
        _ = s.api.bind_double(o_stmt, 11, obj.orbit.argp_rad)
        _ = s.api.bind_double(o_stmt, 12, obj.orbit.m0_rad)
        _ = s.api.bind_int64(o_stmt, 13, obj.orbit.epoch_s)
        _ = s.api.bind_double(o_stmt, 14, obj.mass_kg)
        _ = s.api.bind_double(o_stmt, 15, obj.radius_m)
        _ = s.api.bind_int(o_stmt, 16, c.int(obj.spectral))
        _ = s.api.bind_double(o_stmt, 17, obj.assay.platinum_ppm)
        _ = s.api.bind_double(o_stmt, 18, obj.assay.water_ice_pct)
        _ = s.api.bind_double(o_stmt, 19, obj.health_pct)
        sql_bind_str(s.api, o_stmt, 20, obj.owner_agency)
        _ = s.api.bind_int(o_stmt, 21, obj.is_relay ? 1 : 0)
        _ = s.api.bind_double(o_stmt, 22, obj.relay_fee_discount_pct)
        sql_bind_str(s.api, o_stmt, 23, obj.discovered_by)
        _ = s.api.bind_int64(o_stmt, 24, obj.discovered_at)
        _ = s.api.bind_double(o_stmt, 25, obj.dv_budget_ms)
        _ = s.api.bind_int(o_stmt, 26, obj.alive ? 1 : 0)
        _ = s.api.bind_int(o_stmt, 27, c.int(obj.propulsion))
        _ = s.api.bind_int(o_stmt, 28, c.int(obj.power_source))
        _ = s.api.bind_double(o_stmt, 29, obj.battery_wh)
        _ = s.api.bind_double(o_stmt, 30, obj.propellant_kg)
        _ = s.api.bind_double(o_stmt, 31, obj.rad_dose_krad)
        _ = s.api.bind_int(o_stmt, 32, obj.rad_fault ? 1 : 0)
        _ = s.api.bind_double(o_stmt, 33, obj.spin_period_s)
        _ = s.api.bind_int(o_stmt, 34, obj.is_tumbling ? 1 : 0)
        _ = s.api.bind_int(o_stmt, 35, c.int(obj.lagrange_point))
        _ = s.api.bind_int(o_stmt, 36, obj.in_safe_mode ? 1 : 0)
        if s.api.step(o_stmt) != SQLITE_DONE { return .IO_Error }
    }

    // Emergent events
    e_stmt, ok_e := sql_prepare(s.api, s.db,
        "INSERT OR IGNORE INTO universe_events (seq, occurred_s, kind, agency_id, obj_id, headline, detail) VALUES (?, ?, ?, ?, ?, ?, ?)")
    if !ok_e { return .IO_Error }
    defer _ = s.api.finalize(e_stmt)
    for ev in u.events {
        _ = s.api.reset(e_stmt)
        _ = s.api.clear_bindings(e_stmt)
        _ = s.api.bind_int64(e_stmt, 1, i64(ev.seq))
        _ = s.api.bind_int64(e_stmt, 2, ev.occurred_s)
        _ = s.api.bind_int(e_stmt, 3, c.int(ev.kind))
        sql_bind_str(s.api, e_stmt, 4, ev.agency_id)
        _ = s.api.bind_int64(e_stmt, 5, i64(ev.object_id))
        sql_bind_str(s.api, e_stmt, 6, ev.headline)
        sql_bind_str(s.api, e_stmt, 7, ev.detail)
        if s.api.step(e_stmt) != SQLITE_DONE { return .IO_Error }
    }

    if ok_cm, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_cm { return .IO_Error }
    committed = true
    return .None
}

universe_store_counts :: proc(s: ^Station_Store) -> (objects_cnt, events_cnt: int) {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)
    if st1, ok1 := sql_prepare(s.api, s.db, "SELECT COUNT(*) FROM universe_objects"); ok1 {
        if s.api.step(st1) == SQLITE_ROW { objects_cnt = int(s.api.column_int(st1, 0)) }
        _ = s.api.finalize(st1)
    }
    if st2, ok2 := sql_prepare(s.api, s.db, "SELECT COUNT(*) FROM universe_events"); ok2 {
        if s.api.step(st2) == SQLITE_ROW { events_cnt = int(s.api.column_int(st2, 0)) }
        _ = s.api.finalize(st2)
    }
    return objects_cnt, events_cnt
}

// =========================================================================
// LIVE SHARED MULTIPLAYER UNIVERSE API STORE (SQLite WAL, Idempotent)
// =========================================================================

shared_universe_ensure_schema :: proc(s: ^Station_Store) -> Store_Error {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    schema := `
CREATE TABLE IF NOT EXISTS shared_agencies (
    agency_id   TEXT PRIMARY KEY,
    name        TEXT NOT NULL,
    last_seen_s INTEGER NOT NULL,
    funds_usd   INTEGER NOT NULL DEFAULT 18000000
);
CREATE TABLE IF NOT EXISTS shared_objects (
    sync_key       TEXT PRIMARY KEY,
    owner_agency   TEXT NOT NULL,
    designation    TEXT NOT NULL,
    kind           TEXT NOT NULL,
    parent         TEXT NOT NULL,
    a_km           REAL NOT NULL,
    e              REAL NOT NULL,
    i_rad          REAL NOT NULL,
    lan_rad        REAL NOT NULL,
    argp_rad       REAL NOT NULL,
    m0_rad         REAL NOT NULL,
    orbit_epoch_s  INTEGER NOT NULL,
    is_relay       INTEGER NOT NULL DEFAULT 0,
    relay_disc     REAL NOT NULL DEFAULT 0,
    dv_ms          REAL NOT NULL DEFAULT 0,
    updated_s      INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS shared_discoveries (
    object_key    TEXT PRIMARY KEY,
    unid_code     TEXT NOT NULL,
    true_name     TEXT NOT NULL,
    discovered_by TEXT NOT NULL,
    discovered_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS shared_events (
    seq        INTEGER PRIMARY KEY AUTOINCREMENT,
    occurred_s INTEGER NOT NULL,
    kind       TEXT NOT NULL,
    agency_id  TEXT NOT NULL,
    headline   TEXT NOT NULL,
    detail     TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS shared_requests (
    request_key   TEXT PRIMARY KEY,
    status_code   INTEGER NOT NULL,
    response_json TEXT NOT NULL,
    created_at    INTEGER NOT NULL
);
`
    if ok, _ := sql_exec(s.api, s.db, schema); !ok {
        return .Schema_Failed
    }
    return .None
}

shared_universe_state_json :: proc(s: ^Station_Store, now_s: i64, allocator := context.temp_allocator) -> (int, string, Store_Error) {
    if err := shared_universe_ensure_schema(s); err != .None {
        return 500, strings.clone(`{"error":"schema_failed"}`, allocator), err
    }
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    b: strings.Builder
    strings.builder_init(&b, allocator)
    fmt.sbprintf(&b, `{{"ok":true,"serverTimeS":%d,"agencies":[`, now_s)

    first := true
    if st, ok := sql_prepare(s.api, s.db, "SELECT agency_id, name, last_seen_s, funds_usd FROM shared_agencies ORDER BY last_seen_s DESC LIMIT 100"); ok {
        defer _ = s.api.finalize(st)
        for s.api.step(st) == SQLITE_ROW {
            if !first { strings.write_byte(&b, ',') }
            first = false
            aid := sql_col_str(s.api, st, 0, context.temp_allocator)
            nm  := sql_col_str(s.api, st, 1, context.temp_allocator)
            ls  := s.api.column_int64(st, 2)
            fn  := s.api.column_int64(st, 3)
            fmt.sbprintf(&b, `{{"agency_id":"%s","name":"%s","last_seen_s":%d,"funds_usd":%d}}`,
                json_escape(aid), json_escape(nm), ls, fn)
        }
    }

    strings.write_string(&b, `],"objects":[`)
    first = true
    if st, ok := sql_prepare(s.api, s.db,
        "SELECT sync_key, owner_agency, designation, kind, parent, a_km, e, i_rad, lan_rad, argp_rad, m0_rad, orbit_epoch_s, is_relay, relay_disc, dv_ms, updated_s FROM shared_objects ORDER BY updated_s DESC LIMIT 400"); ok {
        defer _ = s.api.finalize(st)
        for s.api.step(st) == SQLITE_ROW {
            if !first { strings.write_byte(&b, ',') }
            first = false
            sk   := sql_col_str(s.api, st, 0, context.temp_allocator)
            own  := sql_col_str(s.api, st, 1, context.temp_allocator)
            des  := sql_col_str(s.api, st, 2, context.temp_allocator)
            knd  := sql_col_str(s.api, st, 3, context.temp_allocator)
            par  := sql_col_str(s.api, st, 4, context.temp_allocator)
            a_km := s.api.column_double(st, 5)
            ecc  := s.api.column_double(st, 6)
            inc  := s.api.column_double(st, 7)
            lan  := s.api.column_double(st, 8)
            argp := s.api.column_double(st, 9)
            m0   := s.api.column_double(st, 10)
            ep   := s.api.column_int64(st, 11)
            rel  := s.api.column_int(st, 12) != 0
            disc := s.api.column_double(st, 13)
            dv   := s.api.column_double(st, 14)
            upd  := s.api.column_int64(st, 15)
            fmt.sbprintf(&b,
                `{{"sync_key":"%s","owner_agency":"%s","designation":"%s","kind":"%s","parent":"%s","a_km":%.4f,"e":%.6f,"i_rad":%.6f,"lan_rad":%.6f,"argp_rad":%.6f,"m0_rad":%.6f,"orbit_epoch_s":%d,"is_relay":%s,"relay_disc":%.2f,"dv_ms":%.1f,"updated_s":%d}}`,
                json_escape(sk), json_escape(own), json_escape(des), json_escape(knd), json_escape(par),
                a_km, ecc, inc, lan, argp, m0, ep, rel ? "true" : "false", disc, dv, upd)
        }
    }

    strings.write_string(&b, `],"discoveries":[`)
    first = true
    if st, ok := sql_prepare(s.api, s.db,
        "SELECT object_key, unid_code, true_name, discovered_by, discovered_at FROM shared_discoveries ORDER BY discovered_at DESC LIMIT 300"); ok {
        defer _ = s.api.finalize(st)
        for s.api.step(st) == SQLITE_ROW {
            if !first { strings.write_byte(&b, ',') }
            first = false
            okey := sql_col_str(s.api, st, 0, context.temp_allocator)
            uc   := sql_col_str(s.api, st, 1, context.temp_allocator)
            tn   := sql_col_str(s.api, st, 2, context.temp_allocator)
            by   := sql_col_str(s.api, st, 3, context.temp_allocator)
            at   := s.api.column_int64(st, 4)
            fmt.sbprintf(&b, `{{"object_key":"%s","unid_code":"%s","true_name":"%s","discovered_by":"%s","discovered_at":%d}}`,
                json_escape(okey), json_escape(uc), json_escape(tn), json_escape(by), at)
        }
    }

    strings.write_string(&b, `],"events":[`)
    first = true
    if st, ok := sql_prepare(s.api, s.db,
        "SELECT seq, occurred_s, kind, agency_id, headline, detail FROM shared_events ORDER BY seq DESC LIMIT 80"); ok {
        defer _ = s.api.finalize(st)
        for s.api.step(st) == SQLITE_ROW {
            if !first { strings.write_byte(&b, ',') }
            first = false
            seq := s.api.column_int64(st, 0)
            occ := s.api.column_int64(st, 1)
            knd := sql_col_str(s.api, st, 2, context.temp_allocator)
            aid := sql_col_str(s.api, st, 3, context.temp_allocator)
            hl  := sql_col_str(s.api, st, 4, context.temp_allocator)
            dt  := sql_col_str(s.api, st, 5, context.temp_allocator)
            fmt.sbprintf(&b, `{{"seq":%d,"occurred_s":%d,"kind":"%s","agency_id":"%s","headline":"%s","detail":"%s"}}`,
                seq, occ, json_escape(knd), json_escape(aid), json_escape(hl), json_escape(dt))
        }
    }

    strings.write_string(&b, `]}`)
    return 200, strings.to_string(b), .None
}

@(private)
shared_insert_event_locked :: proc(s: ^Station_Store, now_s: i64, kind, agency_id, headline, detail: string) {
    if st, ok := sql_prepare(s.api, s.db,
        "INSERT INTO shared_events (occurred_s, kind, agency_id, headline, detail) VALUES (?, ?, ?, ?, ?)"); ok {
        _ = s.api.bind_int64(st, 1, now_s)
        sql_bind_str(s.api, st, 2, kind)
        sql_bind_str(s.api, st, 3, agency_id)
        sql_bind_str(s.api, st, 4, headline)
        sql_bind_str(s.api, st, 5, detail)
        _ = s.api.step(st)
        _ = s.api.finalize(st)
    }
}

shared_universe_apply_action :: proc(
    s: ^Station_Store,
    action, agency_id, request_key, body: string,
    now_s: i64,
    allocator := context.temp_allocator,
) -> (int, string, Store_Error) {
    if len(action) == 0 || len(agency_id) == 0 {
        return 400, strings.clone(`{"error":"action and agency_id required"}`, allocator), .Invalid_Argument
    }
    if err := shared_universe_ensure_schema(s); err != .None {
        return 500, strings.clone(`{"error":"schema_failed"}`, allocator), err
    }

    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    // Idempotency check if request_key supplied
    if len(request_key) > 0 {
        if st, ok := sql_prepare(s.api, s.db, "SELECT status_code, response_json FROM shared_requests WHERE request_key = ?"); ok {
            sql_bind_str(s.api, st, 1, request_key)
            if s.api.step(st) == SQLITE_ROW {
                code := int(s.api.column_int(st, 0))
                resp := sql_col_str(s.api, st, 1, allocator)
                _ = s.api.finalize(st)
                return code, resp, .None
            }
            _ = s.api.finalize(st)
        }
    }

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b {
        return 500, strings.clone(`{"error":"db_busy"}`, allocator), .IO_Error
    }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    // Always heartbeat agency row
    ag_name, has_name := json_extract_string(body, "name")
    if !has_name || len(ag_name) == 0 { ag_name = agency_id }
    funds, has_funds := json_extract_i64(body, "funds_usd")
    if !has_funds { funds = 18_000_000 }
    if st_ag, ok_ag := sql_prepare(s.api, s.db,
        "INSERT INTO shared_agencies (agency_id, name, last_seen_s, funds_usd) VALUES (?, ?, ?, ?) ON CONFLICT(agency_id) DO UPDATE SET name=excluded.name, last_seen_s=excluded.last_seen_s, funds_usd=excluded.funds_usd"); ok_ag {
        sql_bind_str(s.api, st_ag, 1, agency_id)
        sql_bind_str(s.api, st_ag, 2, ag_name)
        _ = s.api.bind_int64(st_ag, 3, now_s)
        _ = s.api.bind_int64(st_ag, 4, funds)
        _ = s.api.step(st_ag)
        _ = s.api.finalize(st_ag)
    }

    status := 200
    resp_json := ""

    switch action {
    case "register_agency":
        resp_json = fmt.aprintf(`{{"ok":true,"action":"register_agency","agency_id":"%s","serverTimeS":%d}}`,
            json_escape(agency_id), now_s, allocator = allocator)

    case "sync_craft", "deploy_relay":
        des, ok_d := json_extract_string(body, "designation")
        if !ok_d || len(des) == 0 {
            return 400, strings.clone(`{"error":"designation required"}`, allocator), .Invalid_Argument
        }
        sync_key, has_sk := json_extract_string(body, "sync_key")
        if !has_sk || len(sync_key) == 0 {
            sync_key = fmt.tprintf("%s:%s", agency_id, des)
        }
        kind, has_k := json_extract_string(body, "kind")
        if !has_k || len(kind) == 0 { kind = "PRB" }
        parent, has_p := json_extract_string(body, "parent")
        if !has_p || len(parent) == 0 { parent = "Earth" }
        a_km, has_a := json_extract_f64(body, "a_km")
        if !has_a || a_km <= 0 { a_km = 7000.0 }
        ecc, _ := json_extract_f64(body, "e")
        inc, _ := json_extract_f64(body, "i_rad")
        lan, _ := json_extract_f64(body, "lan_rad")
        argp, _ := json_extract_f64(body, "argp_rad")
        m0, _ := json_extract_f64(body, "m0_rad")
        o_ep, has_ep := json_extract_i64(body, "orbit_epoch_s")
        if !has_ep { o_ep = now_s }
        rel_i, has_rel := json_extract_i64(body, "is_relay")
        is_relay := action == "deploy_relay" || (has_rel && rel_i != 0)
        disc, has_disc := json_extract_f64(body, "relay_disc")
        if !has_disc { disc = is_relay ? 28.0 : 0.0 }
        dv_ms, _ := json_extract_f64(body, "dv_ms")

        existed := false
        if st_chk, ok_c := sql_prepare(s.api, s.db, "SELECT 1 FROM shared_objects WHERE sync_key = ?"); ok_c {
            sql_bind_str(s.api, st_chk, 1, sync_key)
            if s.api.step(st_chk) == SQLITE_ROW { existed = true }
            _ = s.api.finalize(st_chk)
        }

        if st_o, ok_o := sql_prepare(s.api, s.db,
            `INSERT OR REPLACE INTO shared_objects
             (sync_key, owner_agency, designation, kind, parent, a_km, e, i_rad, lan_rad, argp_rad, m0_rad, orbit_epoch_s, is_relay, relay_disc, dv_ms, updated_s)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`); ok_o {
            sql_bind_str(s.api, st_o, 1, sync_key)
            sql_bind_str(s.api, st_o, 2, agency_id)
            sql_bind_str(s.api, st_o, 3, des)
            sql_bind_str(s.api, st_o, 4, kind)
            sql_bind_str(s.api, st_o, 5, parent)
            _ = s.api.bind_double(st_o, 6, a_km)
            _ = s.api.bind_double(st_o, 7, ecc)
            _ = s.api.bind_double(st_o, 8, inc)
            _ = s.api.bind_double(st_o, 9, lan)
            _ = s.api.bind_double(st_o, 10, argp)
            _ = s.api.bind_double(st_o, 11, m0)
            _ = s.api.bind_int64(st_o, 12, o_ep)
            _ = s.api.bind_int(st_o, 13, is_relay ? 1 : 0)
            _ = s.api.bind_double(st_o, 14, disc)
            _ = s.api.bind_double(st_o, 15, dv_ms)
            _ = s.api.bind_int64(st_o, 16, now_s)
            _ = s.api.step(st_o)
            _ = s.api.finalize(st_o)
        }
        if action == "deploy_relay" || (!existed && is_relay) {
            shared_insert_event_locked(s, now_s, "RELAY", agency_id,
                fmt.tprintf("%s brought relay %s online (%s, %.0f%% savings)", agency_id, des, parent, disc),
                fmt.tprintf("Shared deep-space relay transponder synchronized across the 0RB1T network."))
        } else if !existed {
            shared_insert_event_locked(s, now_s, "RIVAL", agency_id,
                fmt.tprintf("%s launched %s into %s orbit", agency_id, des, parent),
                fmt.tprintf("Live telemetry beacon synced (a=%.0f km, e=%.3f).", a_km, ecc))
        }
        resp_json = fmt.aprintf(`{{"ok":true,"action":"%s","sync_key":"%s","is_relay":%s}}`,
            json_escape(action), json_escape(sync_key), is_relay ? "true" : "false", allocator = allocator)

    case "claim_discovery":
        okey, ok_k := json_extract_string(body, "object_key")
        if !ok_k || len(okey) == 0 {
            return 400, strings.clone(`{"error":"object_key required"}`, allocator), .Invalid_Argument
        }
        uc, has_u := json_extract_string(body, "unid_code")
        if !has_u || len(uc) == 0 { uc = okey }
        tn, has_t := json_extract_string(body, "true_name")
        if !has_t || len(tn) == 0 { tn = uc }

        existing_owner := ""
        if st_f, ok_f := sql_prepare(s.api, s.db, "SELECT discovered_by FROM shared_discoveries WHERE object_key = ?"); ok_f {
            sql_bind_str(s.api, st_f, 1, okey)
            if s.api.step(st_f) == SQLITE_ROW {
                existing_owner = sql_col_str(s.api, st_f, 0, context.temp_allocator)
            }
            _ = s.api.finalize(st_f)
        }

        claimed := false
        owner := existing_owner
        if len(existing_owner) == 0 {
            if st_i, ok_i := sql_prepare(s.api, s.db,
                "INSERT OR IGNORE INTO shared_discoveries (object_key, unid_code, true_name, discovered_by, discovered_at) VALUES (?, ?, ?, ?, ?)"); ok_i {
                sql_bind_str(s.api, st_i, 1, okey)
                sql_bind_str(s.api, st_i, 2, uc)
                sql_bind_str(s.api, st_i, 3, tn)
                sql_bind_str(s.api, st_i, 4, agency_id)
                _ = s.api.bind_int64(st_i, 5, now_s)
                _ = s.api.step(st_i)
                _ = s.api.finalize(st_i)
            }
            claimed = true
            owner = agency_id
            shared_insert_event_locked(s, now_s, "DISCOVERY", agency_id,
                fmt.tprintf("%s claimed first discovery on %s (%s)", agency_id, uc, tn),
                "Shared catalog discovery priority locked across all participating stations.")
        }
        resp_json = fmt.aprintf(`{{"ok":true,"action":"claim_discovery","object_key":"%s","claimed":%s,"owner":"%s"}}`,
            json_escape(okey), claimed ? "true" : "false", json_escape(owner), allocator = allocator)

    case "broadcast_event":
        hl, ok_h := json_extract_string(body, "headline")
        if !ok_h || len(hl) == 0 {
            return 400, strings.clone(`{"error":"headline required"}`, allocator), .Invalid_Argument
        }
        dt, _ := json_extract_string(body, "detail")
        ek, has_ek := json_extract_string(body, "kind")
        if !has_ek || len(ek) == 0 { ek = "RIVAL" }
        shared_insert_event_locked(s, now_s, ek, agency_id, hl, dt)
        resp_json = fmt.aprintf(`{{"ok":true,"action":"broadcast_event","agency_id":"%s"}}`,
            json_escape(agency_id), allocator = allocator)

    case:
        return 400, strings.clone(`{"error":"unknown_action"}`, allocator), .Invalid_Argument
    }

    if len(request_key) > 0 {
        if st_r, ok_r := sql_prepare(s.api, s.db,
            "INSERT OR REPLACE INTO shared_requests (request_key, status_code, response_json, created_at) VALUES (?, ?, ?, ?)"); ok_r {
            sql_bind_str(s.api, st_r, 1, request_key)
            _ = s.api.bind_int(st_r, 2, c.int(status))
            sql_bind_str(s.api, st_r, 3, resp_json)
            _ = s.api.bind_int64(st_r, 4, now_s)
            _ = s.api.step(st_r)
            _ = s.api.finalize(st_r)
        }
    }

    if ok_cm, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_cm {
        delete(resp_json, allocator)
        return 500, strings.clone(`{"error":"commit_failed"}`, allocator), .IO_Error
    }
    committed = true
    return status, resp_json, .None
}
