package host

import "core:c"
import "core:fmt"
import "core:strings"
import "core:sync"
import sim "../sim"

// =========================================================================
// PERSISTENT SOLAR SYSTEM UNIVERSE STORE (SQLite WAL, Multi-Agency)
// =========================================================================

universe_store_ensure_schema :: proc(s: ^Store) -> Store_Error {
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
universe_store_save :: proc(s: ^Store, u: ^sim.Universe, ag: ^sim.Agency) -> Store_Error {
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

    // Clear stale rows from recycled dead slots before batch-upserting live universe objects inside this transaction.
    if ok_del, _ := sql_exec(s.api, s.db, "DELETE FROM universe_objects"); !ok_del { return .IO_Error }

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

universe_store_counts :: proc(s: ^Store) -> (objects_cnt, events_cnt: int) {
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
// Pillar 1 (v5): Authoritative First-Discoveries, Cross-Agency Relay Tolls,
// Live Agency Leaderboard, Shared Events & Backwards-Compatible v4 Migration.
// =========================================================================

SHARED_FIRST_DISCOVERY_BONUS_USD :: i64(150_000)
SHARED_TOLL_MIN_USD              :: i64(1_000)
SHARED_TOLL_MAX_USD              :: i64(250_000)
SHARED_TOLL_RATE_LIMIT_MAX       :: 20
SHARED_TOLL_RATE_WINDOW_S        :: i64(300)

shared_universe_ensure_schema :: proc(s: ^Store) -> Store_Error {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)
    if s.shared_schema_ready {
        return .None
    }

    schema := `
CREATE TABLE IF NOT EXISTS shared_agencies (
    agency_id         TEXT PRIMARY KEY,
    name              TEXT NOT NULL,
    last_seen_s       INTEGER NOT NULL,
    funds_usd         INTEGER NOT NULL DEFAULT 4500000,
    discoveries_count INTEGER NOT NULL DEFAULT 0,
    tolls_earned_usd  INTEGER NOT NULL DEFAULT 0,
    tolls_paid_usd    INTEGER NOT NULL DEFAULT 0,
    pending_tolls_usd INTEGER NOT NULL DEFAULT 0,
    relays_online     INTEGER NOT NULL DEFAULT 0,
    fleet_count       INTEGER NOT NULL DEFAULT 0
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
    object_key     TEXT PRIMARY KEY,
    unid_code      TEXT NOT NULL,
    true_name      TEXT NOT NULL,
    discovered_by  TEXT NOT NULL,
    discovered_at  INTEGER NOT NULL,
    bonus_usd      INTEGER NOT NULL DEFAULT 150000,
    spectral_class TEXT NOT NULL DEFAULT '',
    parent_body    TEXT NOT NULL DEFAULT 'Sun'
);
CREATE TABLE IF NOT EXISTS shared_relay_tolls (
    toll_id           INTEGER PRIMARY KEY AUTOINCREMENT,
    request_key       TEXT NOT NULL UNIQUE,
    payer_agency      TEXT NOT NULL,
    owner_agency      TEXT NOT NULL,
    relay_sync_key    TEXT NOT NULL,
    relay_designation TEXT NOT NULL,
    op_kind           TEXT NOT NULL,
    amount_usd        INTEGER NOT NULL,
    created_s         INTEGER NOT NULL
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
CREATE INDEX IF NOT EXISTS idx_shared_tolls_payer_time ON shared_relay_tolls(payer_agency, created_s);
CREATE INDEX IF NOT EXISTS idx_shared_tolls_owner      ON shared_relay_tolls(owner_agency);
CREATE INDEX IF NOT EXISTS idx_shared_objects_updated ON shared_objects(updated_s DESC);
CREATE INDEX IF NOT EXISTS idx_shared_discoveries_order ON shared_discoveries(discovered_at DESC);
`
    if ok, _ := sql_exec(s.api, s.db, schema); !ok {
        return .Schema_Failed
    }
    // Safe idempotent migrations for existing v4 CT 101 databases (ignore duplicate-column errors).
    migrations := [?]string{
        "ALTER TABLE shared_agencies ADD COLUMN discoveries_count INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE shared_agencies ADD COLUMN tolls_earned_usd INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE shared_agencies ADD COLUMN tolls_paid_usd INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE shared_agencies ADD COLUMN pending_tolls_usd INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE shared_agencies ADD COLUMN relays_online INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE shared_agencies ADD COLUMN fleet_count INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE shared_discoveries ADD COLUMN bonus_usd INTEGER NOT NULL DEFAULT 150000;",
        "ALTER TABLE shared_discoveries ADD COLUMN spectral_class TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE shared_discoveries ADD COLUMN parent_body TEXT NOT NULL DEFAULT 'Sun';",
    }
    for m in migrations {
        _, _ = sql_exec(s.api, s.db, m)
    }
    s.shared_schema_ready = true
    return .None
}

shared_universe_state_json :: proc(s: ^Store, now_s: i64, agency_filter := "", allocator := context.temp_allocator) -> (int, string, Store_Error) {
    if err := shared_universe_ensure_schema(s); err != .None {
        return 500, strings.clone(`{"error":"schema_failed"}`, allocator), err
    }
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    my_pending_tolls: i64 = 0
    if len(agency_filter) > 0 {
        if st_p, ok_p := sql_prepare(s.api, s.db, "SELECT pending_tolls_usd FROM shared_agencies WHERE agency_id = ?"); ok_p {
            sql_bind_str(s.api, st_p, 1, agency_filter)
            if s.api.step(st_p) == SQLITE_ROW {
                my_pending_tolls = s.api.column_int64(st_p, 0)
            }
            _ = s.api.finalize(st_p)
        }
    }

    b: strings.Builder
    strings.builder_init(&b, allocator)
    fmt.sbprintf(&b, `{{"ok":true,"version":"%s","serverTimeS":%d,"my_pending_tolls_usd":%d,"agencies":[`,
        sim.ORBIT_VERSION, now_s, my_pending_tolls)

    first := true
    if st, ok := sql_prepare(s.api, s.db,
        `SELECT agency_id, name, last_seen_s, funds_usd, discoveries_count, tolls_earned_usd, tolls_paid_usd, pending_tolls_usd, relays_online, fleet_count
         FROM shared_agencies ORDER BY last_seen_s DESC LIMIT 100`); ok {
        defer _ = s.api.finalize(st)
        for s.api.step(st) == SQLITE_ROW {
            if !first { strings.write_byte(&b, ',') }
            first = false
            aid := sql_col_str(s.api, st, 0, context.temp_allocator)
            nm  := sql_col_str(s.api, st, 1, context.temp_allocator)
            ls  := s.api.column_int64(st, 2)
            fn  := s.api.column_int64(st, 3)
            dc  := s.api.column_int64(st, 4)
            te  := s.api.column_int64(st, 5)
            tp  := s.api.column_int64(st, 6)
            pt  := s.api.column_int64(st, 7)
            ro  := s.api.column_int64(st, 8)
            fc  := s.api.column_int64(st, 9)
            fmt.sbprintf(&b,
                `{{"agency_id":"%s","name":"%s","last_seen_s":%d,"funds_usd":%d,"discoveries_count":%d,"tolls_earned_usd":%d,"tolls_paid_usd":%d,"pending_tolls_usd":%d,"relays_online":%d,"fleet_count":%d}}`,
                json_escape(aid), json_escape(nm), ls, fn, dc, te, tp, pt, ro, fc)
        }
    }

    strings.write_string(&b, `],"leaderboard":[`)
    first = true
    if st, ok := sql_prepare(s.api, s.db,
        `SELECT agency_id, name, discoveries_count, relays_online, tolls_earned_usd, fleet_count,
                (discoveries_count * 250000 + tolls_earned_usd + relays_online * 150000 + fleet_count * 25000) AS score
         FROM shared_agencies
         ORDER BY score DESC, discoveries_count DESC, tolls_earned_usd DESC, last_seen_s DESC
         LIMIT 25`); ok {
        defer _ = s.api.finalize(st)
        for s.api.step(st) == SQLITE_ROW {
            if !first { strings.write_byte(&b, ',') }
            first = false
            aid := sql_col_str(s.api, st, 0, context.temp_allocator)
            nm  := sql_col_str(s.api, st, 1, context.temp_allocator)
            dc  := s.api.column_int64(st, 2)
            ro  := s.api.column_int64(st, 3)
            te  := s.api.column_int64(st, 4)
            fc  := s.api.column_int64(st, 5)
            sc  := s.api.column_int64(st, 6)
            fmt.sbprintf(&b,
                `{{"agency_id":"%s","name":"%s","discoveries_count":%d,"relays_online":%d,"tolls_earned_usd":%d,"fleet_count":%d,"score":%d}}`,
                json_escape(aid), json_escape(nm), dc, ro, te, fc, sc)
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
        "SELECT object_key, unid_code, true_name, discovered_by, discovered_at, bonus_usd, spectral_class, parent_body FROM shared_discoveries ORDER BY discovered_at DESC LIMIT 300"); ok {
        defer _ = s.api.finalize(st)
        for s.api.step(st) == SQLITE_ROW {
            if !first { strings.write_byte(&b, ',') }
            first = false
            okey := sql_col_str(s.api, st, 0, context.temp_allocator)
            uc   := sql_col_str(s.api, st, 1, context.temp_allocator)
            tn   := sql_col_str(s.api, st, 2, context.temp_allocator)
            by   := sql_col_str(s.api, st, 3, context.temp_allocator)
            at   := s.api.column_int64(st, 4)
            bon  := s.api.column_int64(st, 5)
            sp   := sql_col_str(s.api, st, 6, context.temp_allocator)
            pb   := sql_col_str(s.api, st, 7, context.temp_allocator)
            fmt.sbprintf(&b,
                `{{"object_key":"%s","unid_code":"%s","true_name":"%s","discovered_by":"%s","discovered_at":%d,"bonus_usd":%d,"spectral_class":"%s","parent_body":"%s"}}`,
                json_escape(okey), json_escape(uc), json_escape(tn), json_escape(by), at, bon, json_escape(sp), json_escape(pb))
        }
    }

    strings.write_string(&b, `],"tolls":[`)
    first = true
    if st, ok := sql_prepare(s.api, s.db,
        "SELECT toll_id, payer_agency, owner_agency, relay_sync_key, relay_designation, op_kind, amount_usd, created_s FROM shared_relay_tolls ORDER BY toll_id DESC LIMIT 40"); ok {
        defer _ = s.api.finalize(st)
        for s.api.step(st) == SQLITE_ROW {
            if !first { strings.write_byte(&b, ',') }
            first = false
            tid  := s.api.column_int64(st, 0)
            pay  := sql_col_str(s.api, st, 1, context.temp_allocator)
            own  := sql_col_str(s.api, st, 2, context.temp_allocator)
            rsk  := sql_col_str(s.api, st, 3, context.temp_allocator)
            rdes := sql_col_str(s.api, st, 4, context.temp_allocator)
            opk  := sql_col_str(s.api, st, 5, context.temp_allocator)
            amt  := s.api.column_int64(st, 6)
            crs  := s.api.column_int64(st, 7)
            fmt.sbprintf(&b,
                `{{"toll_id":%d,"payer_agency":"%s","owner_agency":"%s","relay_sync_key":"%s","relay_designation":"%s","op_kind":"%s","amount_usd":%d,"created_s":%d}}`,
                tid, json_escape(pay), json_escape(own), json_escape(rsk), json_escape(rdes), json_escape(opk), amt, crs)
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
shared_insert_event_locked :: proc(s: ^Store, now_s: i64, kind, agency_id, headline, detail: string) {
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

@(private)
shared_refresh_agency_fleet_counts_locked :: proc(s: ^Store, agency_id: string) {
    if st, ok := sql_prepare(s.api, s.db,
        `UPDATE shared_agencies
         SET fleet_count   = (SELECT COUNT(*) FROM shared_objects WHERE owner_agency = ?),
             relays_online = (SELECT COUNT(*) FROM shared_objects WHERE owner_agency = ? AND is_relay != 0)
         WHERE agency_id = ?`); ok {
        sql_bind_str(s.api, st, 1, agency_id)
        sql_bind_str(s.api, st, 2, agency_id)
        sql_bind_str(s.api, st, 3, agency_id)
        _ = s.api.step(st)
        _ = s.api.finalize(st)
    }
}

shared_universe_apply_action :: proc(
    s: ^Store,
    action, agency_id, request_key, body: string,
    now_s: i64,
    allocator := context.temp_allocator,
) -> (int, string, Store_Error) {
    if len(action) == 0 || len(agency_id) == 0 || len(agency_id) > 48 {
        return 400, strings.clone(`{"ok":false,"error":"action and valid agency_id required"}`, allocator), .Invalid_Argument
    }
    if err := shared_universe_ensure_schema(s); err != .None {
        return 500, strings.clone(`{"ok":false,"error":"schema_failed"}`, allocator), err
    }

    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b {
        return 500, strings.clone(`{"ok":false,"error":"db_busy"}`, allocator), .IO_Error
    }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    // Atomic idempotency check inside BEGIN IMMEDIATE so concurrent retries with the same request_key never double-apply!
    if len(request_key) > 0 {
        if st, ok := sql_prepare(s.api, s.db, "SELECT status_code, response_json FROM shared_requests WHERE request_key = ?"); ok {
            sql_bind_str(s.api, st, 1, request_key)
            if s.api.step(st) == SQLITE_ROW {
                code := int(s.api.column_int(st, 0))
                resp := sql_col_str(s.api, st, 1, allocator)
                _ = s.api.finalize(st)
                _, _ = sql_exec(s.api, s.db, "COMMIT")
                committed = true
                return code, resp, .None
            }
            _ = s.api.finalize(st)
        }
    }

    // Always heartbeat agency row (preserves discoveries_count, tolls_earned_usd, pending_tolls_usd, name & funds when omitted!)
    ag_name, has_name := json_extract_string(body, "name")
    has_real_name := has_name && len(ag_name) > 0
    if !has_real_name { ag_name = agency_id }
    if len(ag_name) > 64 { ag_name = ag_name[:64] }
    funds, has_funds := json_extract_i64(body, "funds_usd")
    if !has_funds { funds = 4_500_000 }
    if st_ag, ok_ag := sql_prepare(s.api, s.db,
        `INSERT INTO shared_agencies (agency_id, name, last_seen_s, funds_usd) VALUES (?, ?, ?, ?)
         ON CONFLICT(agency_id) DO UPDATE SET
            name = CASE WHEN ? != 0 THEN excluded.name ELSE shared_agencies.name END,
            last_seen_s = excluded.last_seen_s,
            funds_usd = CASE WHEN ? != 0 THEN excluded.funds_usd ELSE shared_agencies.funds_usd END`); ok_ag {
        sql_bind_str(s.api, st_ag, 1, agency_id)
        sql_bind_str(s.api, st_ag, 2, ag_name)
        _ = s.api.bind_int64(st_ag, 3, now_s)
        _ = s.api.bind_int64(st_ag, 4, funds)
        _ = s.api.bind_int(st_ag, 5, has_real_name ? 1 : 0)
        _ = s.api.bind_int(st_ag, 6, has_funds ? 1 : 0)
        _ = s.api.step(st_ag)
        _ = s.api.finalize(st_ag)
    }

    status := 200
    resp_json := ""
    cache_request := true

    switch action {
    case "register_agency":
        pending_t: i64 = 0
        earned_t: i64 = 0
        disc_c: i64 = 0
        if st_q, ok_q := sql_prepare(s.api, s.db,
            "SELECT pending_tolls_usd, tolls_earned_usd, discoveries_count FROM shared_agencies WHERE agency_id = ?"); ok_q {
            sql_bind_str(s.api, st_q, 1, agency_id)
            if s.api.step(st_q) == SQLITE_ROW {
                pending_t = s.api.column_int64(st_q, 0)
                earned_t  = s.api.column_int64(st_q, 1)
                disc_c    = s.api.column_int64(st_q, 2)
            }
            _ = s.api.finalize(st_q)
        }
        resp_json = fmt.aprintf(
            `{{"ok":true,"action":"register_agency","agency_id":"%s","pending_tolls_usd":%d,"tolls_earned_usd":%d,"discoveries_count":%d,"serverTimeS":%d}}`,
            json_escape(agency_id), pending_t, earned_t, disc_c, now_s, allocator = allocator)

    case "sync_craft", "deploy_relay":
        des, ok_d := json_extract_string(body, "designation")
        if !ok_d || len(des) == 0 {
            return 400, strings.clone(`{"ok":false,"error":"designation required"}`, allocator), .Invalid_Argument
        }
        clean_des, des_ok, des_err := sim.validate_craft_designation(des)
        if !des_ok {
            return 400, fmt.aprintf(`{{"ok":false,"error":"%s"}}`, json_escape(des_err), allocator = allocator), .Invalid_Argument
        }
        des = clean_des
        sync_key, has_sk := json_extract_string(body, "sync_key")
        if !has_sk || len(sync_key) == 0 {
            sync_key = fmt.tprintf("%s:%s", agency_id, des)
        }
        kind, has_k := json_extract_string(body, "kind")
        if !has_k || len(kind) == 0 { kind = "PRB" }
        parent, has_p := json_extract_string(body, "parent")
        if !has_p || len(parent) == 0 { parent = "Earth" }
        a_km, has_a := json_extract_f64(body, "a_km")
        if !has_a || a_km <= 100.0 { a_km = 7000.0 }
        ecc, _ := json_extract_f64(body, "e")
        ecc = clamp(ecc, 0.0, 0.99)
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
        disc = clamp(disc, 0.0, 45.0)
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
        shared_refresh_agency_fleet_counts_locked(s, agency_id)

        if !existed && is_relay {
            shared_insert_event_locked(s, now_s, "RELAY", agency_id,
                fmt.tprintf("@%s brought public relay %s online (%s, %.0f%% DSN savings)", agency_id, des, parent, disc),
                "Shared deep-space relay transponder live across Shared Sky — cross-agency routing & passive tolls enabled.")
        } else if !existed {
            shared_insert_event_locked(s, now_s, "RIVAL", agency_id,
                fmt.tprintf("@%s launched %s into %s orbit", agency_id, des, parent),
                fmt.tprintf("Live telemetry beacon synced (a=%.0f km, e=%.3f).", a_km, ecc))
        }
        resp_json = fmt.aprintf(`{{"ok":true,"action":"%s","sync_key":"%s","is_relay":%s,"relay_disc":%.2f}}`,
            json_escape(action), json_escape(sync_key), is_relay ? "true" : "false", disc, allocator = allocator)

    case "claim_discovery":
        okey, ok_k := json_extract_string(body, "object_key")
        if !ok_k || len(okey) == 0 || len(okey) > 64 {
            return 400, strings.clone(`{"ok":false,"error":"object_key required"}`, allocator), .Invalid_Argument
        }
        uc, has_u := json_extract_string(body, "unid_code")
        if !has_u || len(uc) == 0 { uc = okey }
        tn, has_t := json_extract_string(body, "true_name")
        if !has_t || len(tn) == 0 { tn = uc }
        sp_cls, _ := json_extract_string(body, "spectral_class")
        par_b, has_pb := json_extract_string(body, "parent_body")
        if !has_pb || len(par_b) == 0 { par_b = "Sun" }

        existing_owner := ""
        existing_at: i64 = 0
        if st_f, ok_f := sql_prepare(s.api, s.db, "SELECT discovered_by, discovered_at FROM shared_discoveries WHERE object_key = ?"); ok_f {
            sql_bind_str(s.api, st_f, 1, okey)
            if s.api.step(st_f) == SQLITE_ROW {
                existing_owner = sql_col_str(s.api, st_f, 0, context.temp_allocator)
                existing_at    = s.api.column_int64(st_f, 1)
            }
            _ = s.api.finalize(st_f)
        }

        claimed := false
        owner := existing_owner
        bonus: i64 = 0
        disc_at := existing_at
        if len(existing_owner) == 0 {
            st_i, ok_i := sql_prepare(s.api, s.db,
                "INSERT OR IGNORE INTO shared_discoveries (object_key, unid_code, true_name, discovered_by, discovered_at, bonus_usd, spectral_class, parent_body) VALUES (?, ?, ?, ?, ?, ?, ?, ?)")
            if !ok_i { return 500, strings.clone(`{"ok":false,"error":"discovery_write_failed"}`, allocator), .IO_Error }
            sql_bind_str(s.api, st_i, 1, okey)
            sql_bind_str(s.api, st_i, 2, uc)
            sql_bind_str(s.api, st_i, 3, tn)
            sql_bind_str(s.api, st_i, 4, agency_id)
            _ = s.api.bind_int64(st_i, 5, now_s)
            _ = s.api.bind_int64(st_i, 6, SHARED_FIRST_DISCOVERY_BONUS_USD)
            sql_bind_str(s.api, st_i, 7, sp_cls)
            sql_bind_str(s.api, st_i, 8, par_b)
            rc_i := s.api.step(st_i)
            inserted := s.api.changes(s.db) == 1
            _ = s.api.finalize(st_i)
            if rc_i != SQLITE_DONE { return 500, strings.clone(`{"ok":false,"error":"discovery_write_failed"}`, allocator), .IO_Error }
            if !inserted {
                return 500, strings.clone(`{"ok":false,"error":"discovery_claim_race"}`, allocator), .IO_Error
            }
            st_u, ok_u := sql_prepare(s.api, s.db,
                "UPDATE shared_agencies SET discoveries_count = discoveries_count + 1 WHERE agency_id = ?")
            if !ok_u { return 500, strings.clone(`{"ok":false,"error":"discovery_counter_failed"}`, allocator), .IO_Error }
            sql_bind_str(s.api, st_u, 1, agency_id)
            rc_u := s.api.step(st_u)
            _ = s.api.finalize(st_u)
            if rc_u != SQLITE_DONE { return 500, strings.clone(`{"ok":false,"error":"discovery_counter_failed"}`, allocator), .IO_Error }
            claimed = true
            owner = agency_id
            bonus = SHARED_FIRST_DISCOVERY_BONUS_USD
            disc_at = now_s
            shared_insert_event_locked(s, now_s, "DISCOVERY", agency_id,
                fmt.tprintf("FIRST OBSERVED BY @%s: %s (%s)", agency_id, uc, tn),
                fmt.tprintf("Permanent Shared Sky discovery credit locked (+$%dk First-Discovery Bonus).", bonus / 1000))
        }
        resp_json = fmt.aprintf(
            `{{"ok":true,"action":"claim_discovery","object_key":"%s","claimed":%s,"owner":"%s","discovered_at":%d,"bonus_usd":%d}}`,
            json_escape(okey), claimed ? "true" : "false", json_escape(owner), disc_at, bonus, allocator = allocator)

    case "pay_relay_toll":
        if len(request_key) == 0 {
            return 400, strings.clone(`{"ok":false,"error":"request_key_required","message":"Idempotent request_key required for relay tolls."}`, allocator), .Invalid_Argument
        }
        rsk, ok_rsk := json_extract_string(body, "relay_sync_key")
        amt, ok_amt := json_extract_i64(body, "amount_usd")
        op_kind, has_op := json_extract_string(body, "op_kind")
        if !has_op || len(op_kind) == 0 { op_kind = "RELAY_ROUTING" }
        if len(op_kind) > 32 { op_kind = op_kind[:32] }

        if !ok_rsk || len(rsk) == 0 {
            return 400, strings.clone(`{"ok":false,"error":"relay_sync_key_required"}`, allocator), .Invalid_Argument
        }
        if !ok_amt || amt < SHARED_TOLL_MIN_USD || amt > SHARED_TOLL_MAX_USD {
            return 400, strings.clone(`{"ok":false,"error":"invalid_toll_amount","message":"Toll must be between $1,000 and $250,000."}`, allocator), .Invalid_Argument
        }

        // Verify relay exists & is public
        owner_ag := ""
        relay_des := ""
        found_relay := false
        if st_rl, ok_rl := sql_prepare(s.api, s.db,
            "SELECT owner_agency, designation FROM shared_objects WHERE sync_key = ? AND is_relay != 0"); ok_rl {
            sql_bind_str(s.api, st_rl, 1, rsk)
            if s.api.step(st_rl) == SQLITE_ROW {
                found_relay = true
                owner_ag  = sql_col_str(s.api, st_rl, 0, context.temp_allocator)
                relay_des = sql_col_str(s.api, st_rl, 1, context.temp_allocator)
            }
            _ = s.api.finalize(st_rl)
        }
        if !found_relay {
            status = 404
            resp_json = strings.clone(`{"ok":false,"error":"relay_not_found"}`, allocator)
            break
        }
        // Reject self-tolls cleanly (case-insensitive)
        if strings.equal_fold(owner_ag, agency_id) {
            status = 400
            resp_json = strings.clone(`{"ok":false,"error":"self_toll_rejected","message":"Cannot pay relay tolls to your own agency."}`, allocator)
            break
        }
        // Per-payer rolling rate limit (anti-spam / wash-trading guard)
        recent_cnt := 0
        if st_cnt, ok_cnt := sql_prepare(s.api, s.db,
            "SELECT COUNT(*) FROM shared_relay_tolls WHERE payer_agency = ? AND created_s > ?"); ok_cnt {
            sql_bind_str(s.api, st_cnt, 1, agency_id)
            _ = s.api.bind_int64(st_cnt, 2, now_s - SHARED_TOLL_RATE_WINDOW_S)
            if s.api.step(st_cnt) == SQLITE_ROW {
                recent_cnt = int(s.api.column_int(st_cnt, 0))
            }
            _ = s.api.finalize(st_cnt)
        }
        if recent_cnt >= SHARED_TOLL_RATE_LIMIT_MAX {
            status = 429
            cache_request = false
            resp_json = strings.clone(`{"ok":false,"error":"toll_rate_limited","message":"Relay toll rate limit reached; retry shortly."}`, allocator)
            break
        }

        // Record toll row + atomically credit owner & debit payer ledger
        toll_id: i64 = 0
        st_ins, ok_ins := sql_prepare(s.api, s.db,
            `INSERT INTO shared_relay_tolls (request_key, payer_agency, owner_agency, relay_sync_key, relay_designation, op_kind, amount_usd, created_s)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?)`)
        if !ok_ins { return 500, strings.clone(`{"ok":false,"error":"toll_write_failed"}`, allocator), .IO_Error }
        {
            sql_bind_str(s.api, st_ins, 1, request_key)
            sql_bind_str(s.api, st_ins, 2, agency_id)
            sql_bind_str(s.api, st_ins, 3, owner_ag)
            sql_bind_str(s.api, st_ins, 4, rsk)
            sql_bind_str(s.api, st_ins, 5, relay_des)
            sql_bind_str(s.api, st_ins, 6, op_kind)
            _ = s.api.bind_int64(st_ins, 7, amt)
            _ = s.api.bind_int64(st_ins, 8, now_s)
            rc_t := s.api.step(st_ins)
            _ = s.api.finalize(st_ins)
            if rc_t != SQLITE_DONE {
                return 500, strings.clone(`{"ok":false,"error":"toll_write_failed"}`, allocator), .IO_Error
            }
            toll_id = s.api.last_insert_rowid(s.db)
        }

        // Ensure owner agency exists, then credit tolls_earned_usd + pending_tolls_usd
        st_own, ok_own := sql_prepare(s.api, s.db,
            `INSERT INTO shared_agencies (agency_id, name, last_seen_s, funds_usd, tolls_earned_usd, pending_tolls_usd)
             VALUES (?, ?, ?, 4500000, ?, ?)
             ON CONFLICT(agency_id) DO UPDATE SET
                tolls_earned_usd = tolls_earned_usd + excluded.tolls_earned_usd,
                pending_tolls_usd = pending_tolls_usd + excluded.pending_tolls_usd`)
        if !ok_own { return 500, strings.clone(`{"ok":false,"error":"toll_owner_credit_failed"}`, allocator), .IO_Error }
        {
            sql_bind_str(s.api, st_own, 1, owner_ag)
            sql_bind_str(s.api, st_own, 2, owner_ag)
            _ = s.api.bind_int64(st_own, 3, now_s)
            _ = s.api.bind_int64(st_own, 4, amt)
            _ = s.api.bind_int64(st_own, 5, amt)
            rc_own := s.api.step(st_own)
            _ = s.api.finalize(st_own)
            if rc_own != SQLITE_DONE { return 500, strings.clone(`{"ok":false,"error":"toll_owner_credit_failed"}`, allocator), .IO_Error }
        }
        st_pay, ok_pay := sql_prepare(s.api, s.db,
            "UPDATE shared_agencies SET funds_usd = funds_usd - ?, tolls_paid_usd = tolls_paid_usd + ? WHERE agency_id = ? AND funds_usd >= ?")
        if !ok_pay { return 500, strings.clone(`{"ok":false,"error":"toll_payer_debit_failed"}`, allocator), .IO_Error }
        _ = s.api.bind_int64(st_pay, 1, amt)
        _ = s.api.bind_int64(st_pay, 2, amt)
        sql_bind_str(s.api, st_pay, 3, agency_id)
        _ = s.api.bind_int64(st_pay, 4, amt)
        rc_pay := s.api.step(st_pay)
        debited := s.api.changes(s.db) == 1
        _ = s.api.finalize(st_pay)
        if rc_pay != SQLITE_DONE { return 500, strings.clone(`{"ok":false,"error":"toll_payer_debit_failed"}`, allocator), .IO_Error }
        if !debited { return 409, strings.clone(`{"ok":false,"error":"insufficient_funds","message":"Agency treasury cannot cover this relay toll."}`, allocator), .Invalid_Argument }

        shared_insert_event_locked(s, now_s, "TOLL", agency_id,
            fmt.tprintf("@%s routed via @%s's %s (+$%dk toll)", agency_id, owner_ag, relay_des, amt / 1000),
            fmt.tprintf("Cross-agency %s traffic credited to @%s pending relay balance.", op_kind, owner_ag))

        resp_json = fmt.aprintf(
            `{{"ok":true,"action":"pay_relay_toll","toll_id":%d,"payer":"%s","owner":"%s","relay":"%s","amount_usd":%d}}`,
            toll_id, json_escape(agency_id), json_escape(owner_ag), json_escape(relay_des), amt, allocator = allocator)

    case "claim_pending_tolls":
        pending_amt: i64 = 0
        if st_q, ok_q := sql_prepare(s.api, s.db, "SELECT pending_tolls_usd FROM shared_agencies WHERE agency_id = ?"); ok_q {
            sql_bind_str(s.api, st_q, 1, agency_id)
            if s.api.step(st_q) == SQLITE_ROW {
                pending_amt = s.api.column_int64(st_q, 0)
            }
            _ = s.api.finalize(st_q)
        }
        if pending_amt > 0 {
            if st_z, ok_z := sql_prepare(s.api, s.db, "UPDATE shared_agencies SET pending_tolls_usd = 0 WHERE agency_id = ?"); ok_z {
                sql_bind_str(s.api, st_z, 1, agency_id)
                _ = s.api.step(st_z)
                _ = s.api.finalize(st_z)
            }
        }
        resp_json = fmt.aprintf(
            `{{"ok":true,"action":"claim_pending_tolls","agency_id":"%s","claimed_usd":%d,"serverTimeS":%d}}`,
            json_escape(agency_id), pending_amt, now_s, allocator = allocator)

    case "broadcast_event":
        hl, ok_h := json_extract_string(body, "headline")
        if !ok_h || len(hl) == 0 {
            return 400, strings.clone(`{"ok":false,"error":"headline required"}`, allocator), .Invalid_Argument
        }
        if len(hl) > 160 { hl = hl[:160] }
        dt, _ := json_extract_string(body, "detail")
        if len(dt) > 320 { dt = dt[:320] }
        ek, has_ek := json_extract_string(body, "kind")
        if !has_ek || len(ek) == 0 { ek = "RIVAL" }
        if len(ek) > 24 { ek = ek[:24] }
        shared_insert_event_locked(s, now_s, ek, agency_id, hl, dt)
        resp_json = fmt.aprintf(`{{"ok":true,"action":"broadcast_event","agency_id":"%s","kind":"%s"}}`,
            json_escape(agency_id), json_escape(ek), allocator = allocator)

    case:
        return 400, strings.clone(`{"ok":false,"error":"unknown_action"}`, allocator), .Invalid_Argument
    }

    if cache_request && len(request_key) > 0 {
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

    s.shared_action_count += 1
    if (s.shared_action_count & 0xFF) == 0 {
        // Bounded retention: expire >7d idempotency records and keep latest 2,000 shared events.
        if st_p, ok_p := sql_prepare(s.api, s.db, "DELETE FROM shared_requests WHERE created_at < ?"); ok_p {
            _ = s.api.bind_int64(st_p, 1, now_s - 7 * 86_400)
            _ = s.api.step(st_p)
            _ = s.api.finalize(st_p)
        }
        _, _ = sql_exec(s.api, s.db,
            "DELETE FROM shared_events WHERE seq NOT IN (SELECT seq FROM shared_events ORDER BY seq DESC LIMIT 2000);")
    }

    if ok_cm, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_cm {
        delete(resp_json, allocator)
        return 500, strings.clone(`{"ok":false,"error":"commit_failed"}`, allocator), .IO_Error
    }
    committed = true
    return status, resp_json, .None
}
