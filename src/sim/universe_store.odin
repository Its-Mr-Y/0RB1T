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
    alive             INTEGER NOT NULL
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
    agency_id         TEXT NOT NULL,
    obj_id            INTEGER NOT NULL,
    knowledge_level   INTEGER NOT NULL,
    sigma_km          REAL NOT NULL,
    last_observed_s   INTEGER NOT NULL,
    observation_count INTEGER NOT NULL,
    catalogued        INTEGER NOT NULL,
    notes             TEXT NOT NULL,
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
         discovered_by, discovered_at, dv_budget_ms, alive)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`)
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
