-- 0RB1T Shared Universe Schema (Cloudflare D1 / SQLite)
-- Identical contract to src/sim/universe_store.odin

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
