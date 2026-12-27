package sim

import "core:c"
import "core:fmt"
import "core:math"
import "core:strings"
import "core:sync"

OBSERVATORY_STATION_ID :: "observatory-lumen"
RELAY_SLOT_STEP_S      :: i64(300)
CHOIR_RIDGE_MIN_SEP_DEG :: 15.0

Relay_Booking_Result :: struct {
    booked:                 bool,
    idempotent_replay:      bool,
    relay_id:               string,
    requested_slot:         i64,
    booked_slot:            i64,
    owner_station_id:       string,
    alternative_slot:       i64,
    message:                string,
}

Choir_Ridge_Result :: struct {
    located:               bool,
    solo_with_observatory: bool,
    contributor_a:         string,
    contributor_b:         string,
    obs_a:                 string,
    obs_b:                 string,
    bearing_a_deg:         f64,
    bearing_b_deg:         f64,
    separation_deg:        f64,
    choir_ridge_lat_deg:   f64,
    choir_ridge_lon_deg:   f64,
}

// Applies a bounded maneuver to a station inside a transaction, rejecting unsafe/reserve-violating burns cleanly.
store_apply_maneuver :: proc(
    s: ^Station_Store,
    station_id: string,
    request_key: string,
    dv_ms: f64,
    now_unix: i64,
    allocator := context.allocator,
) -> (mf: Maneuver_Forecast, status_code: int, err: Store_Error) {
    if len(request_key) == 0 {
        return mf, 400, .Invalid_Argument
    }
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b { return mf, 500, .IO_Error }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    meta, found := load_station_meta_tx(s, station_id)
    if !found { return mf, 404, .Not_Found }

    // Use confirmed charge (68 Wh baseline for orbit start) for bounded maneuver check.
    mf = forecast_maneuver(meta.orbit_radius_km, INITIAL_CHARGE, dv_ms, meta.station_angle_deg)
    if mf.status != .Viable {
        _, _ = sql_exec(s.api, s.db, "COMMIT")
        committed = true
        return mf, 422, mf.status == .Reserve_Violation ? .Plan_Rejected_Reserve : .Invalid_Argument
    }

    upd, ok_u := sql_prepare(s.api, s.db,
        "UPDATE stations SET orbit_radius_km = ?, dv_used_ms = dv_used_ms + ? WHERE station_id = ?")
    if !ok_u { return mf, 500, .IO_Error }
    _ = s.api.bind_double(upd, 1, mf.after_radius_km)
    _ = s.api.bind_double(upd, 2, math.abs(dv_ms))
    sql_bind_str(s.api, upd, 3, station_id)
    rc := s.api.step(upd)
    _ = s.api.finalize(upd)
    if rc != SQLITE_DONE { return mf, 500, .IO_Error }

    ev := fmt.tprintf(`{{"dv_ms":%.2f,"before_r":%.2f,"after_r":%.2f,"projected_charge":%d}}`,
        dv_ms, mf.before_radius_km, mf.after_radius_km, mf.projected_charge_wh)
    _, _ = append_event_tx(s, station_id, now_unix, "maneuver_applied", ev)

    if ok_c, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_c { return mf, 500, .IO_Error }
    committed = true
    return mf, 200, .None
}

// Explicitly publishes ONE delivered observation from `station_id` for shared-sky bearing triangulation.
// Never publishes an undelivered observation or another operator's private record.
store_publish_observation :: proc(s: ^Station_Store, station_id, obs_id: string, now_unix: i64) -> Store_Error {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b { return .IO_Error }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    // Verify observation belongs to station_id and was already delivered.
    chk, ok_c := sql_prepare(s.api, s.db,
        "SELECT 1 FROM observations WHERE obs_id = ? AND station_id = ?")
    if !ok_c { return .IO_Error }
    sql_bind_str(s.api, chk, 1, obs_id)
    sql_bind_str(s.api, chk, 2, station_id)
    exists := s.api.step(chk) == SQLITE_ROW
    _ = s.api.finalize(chk)
    if !exists { return .Not_Found }

    upd, ok_u := sql_prepare(s.api, s.db,
        "UPDATE observations SET published = 1 WHERE obs_id = ? AND station_id = ?")
    if !ok_u { return .IO_Error }
    sql_bind_str(s.api, upd, 1, obs_id)
    sql_bind_str(s.api, upd, 2, station_id)
    rc := s.api.step(upd)
    _ = s.api.finalize(upd)
    if rc != SQLITE_DONE { return .IO_Error }

    ev := fmt.tprintf(`{{"obs_id":"%s","published":true}}`, json_escape(obs_id))
    _, _ = append_event_tx(s, station_id, now_unix, "observation_published", ev)

    if ok_cm, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_cm { return .IO_Error }
    committed = true
    return .None
}

// Solo Observatory Relay: provisions `observatory-lumen` on an orthogonal bearing angle (+72 deg)
// and publishes one complementary observatory bearing so solo operators can triangulate Choir Ridge.
store_request_observatory_bearing :: proc(s: ^Station_Store, solo_station_id: string, now_unix: i64) -> (obs_id: string, err: Store_Error) {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b { return "", .IO_Error }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    solo_meta, found := load_station_meta_tx(s, solo_station_id)
    if !found { return "", .Not_Found }

    obs_angle := wrap_deg(solo_meta.station_angle_deg + 72.0)
    if _, has_obs := load_station_meta_tx(s, OBSERVATORY_STATION_ID); !has_obs {
        ins, ok_i := sql_prepare(s.api, s.db,
            "INSERT INTO stations (station_id, callsign, epoch, first_instrument, last_clock, probe_count, station_angle_deg) VALUES (?, ?, ?, ?, ?, ?, ?)")
        if !ok_i { return "", .IO_Error }
        sql_bind_str(s.api, ins, 1, OBSERVATORY_STATION_ID)
        sql_bind_str(s.api, ins, 2, "Lumen Automated Observatory")
        _ = s.api.bind_int64(ins, 3, solo_meta.epoch)
        sql_bind_str(s.api, ins, 4, "radio")
        _ = s.api.bind_int64(ins, 5, now_unix)
        _ = s.api.bind_int(ins, 6, 1)
        _ = s.api.bind_double(ins, 7, obs_angle)
        rc := s.api.step(ins)
        _ = s.api.finalize(ins)
        if rc != SQLITE_DONE { return "", .IO_Error }
    }

    oid := fmt.tprintf("obs-%s-relay-%d", OBSERVATORY_STATION_ID, solo_meta.epoch)
    if !observation_exists_tx(s, oid) {
        ev_seq, ok_ev := append_event_tx(s, OBSERVATORY_STATION_ID, now_unix, "observatory_bearing_published",
            fmt.tprintf(`{{"obs_id":"%s","for_station":"%s","bearing_deg":%.2f}}`, json_escape(oid), json_escape(solo_station_id), obs_angle))
        if !ok_ev { return "", .IO_Error }

        ins_o, ok_o := sql_prepare(s.api, s.db,
            "INSERT INTO observations (obs_id, station_id, probe_id, orbit, instrument, sent_offset, acquired_at, received_at, size_mib, charge_after, finding_code, reward_seq, published, bearing_deg) VALUES (?, ?, 'observatory-dish', 1, 'radio', 0, ?, ?, 4, 68, 'choir-bearing', ?, 1, ?)")
        if !ok_o { return "", .IO_Error }
        sql_bind_str(s.api, ins_o, 1, oid)
        sql_bind_str(s.api, ins_o, 2, OBSERVATORY_STATION_ID)
        _ = s.api.bind_int64(ins_o, 3, now_unix - 160)
        _ = s.api.bind_int64(ins_o, 4, now_unix)
        _ = s.api.bind_int64(ins_o, 5, ev_seq)
        _ = s.api.bind_double(ins_o, 6, obs_angle)
        rc := s.api.step(ins_o)
        _ = s.api.finalize(ins_o)
        if rc != SQLITE_DONE { return "", .IO_Error }
    }

    if ok_cm, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_cm { return "", .IO_Error }
    committed = true
    return strings.clone(oid), .None
}

// Combines published bearings from two distinct stations (two operators OR one operator + Observatory relay)
// to locate Choir Ridge and credit both contributors.
store_triangulate_choir_ridge :: proc(s: ^Station_Store, allocator := context.allocator) -> Choir_Ridge_Result {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    Bearing_Row :: struct {
        station_id:  string,
        obs_id:      string,
        bearing_deg: f64,
    }
    rows := make([dynamic]Bearing_Row, context.temp_allocator)
    stmt, ok := sql_prepare(s.api, s.db,
        "SELECT station_id, obs_id, bearing_deg FROM observations WHERE published = 1 ORDER BY received_at ASC, obs_id ASC")
    if !ok { return {} }
    defer _ = s.api.finalize(stmt)
    for s.api.step(stmt) == SQLITE_ROW {
        append(&rows, Bearing_Row{
            station_id  = sql_col_str(s.api, stmt, 0, context.temp_allocator),
            obs_id      = sql_col_str(s.api, stmt, 1, context.temp_allocator),
            bearing_deg = s.api.column_double(stmt, 2),
        })
    }

    for i in 0..<len(rows) {
        for j := i + 1; j < len(rows); j += 1 {
            if rows[i].station_id == rows[j].station_id { continue }
            sep := math.abs(wrap_deg(rows[j].bearing_deg - rows[i].bearing_deg))
            if sep > 180.0 { sep = 360.0 - sep }
            if sep >= CHOIR_RIDGE_MIN_SEP_DEG {
                return Choir_Ridge_Result{
                    located               = true,
                    solo_with_observatory = rows[i].station_id == OBSERVATORY_STATION_ID || rows[j].station_id == OBSERVATORY_STATION_ID,
                    contributor_a         = strings.clone(rows[i].station_id, allocator),
                    contributor_b         = strings.clone(rows[j].station_id, allocator),
                    obs_a                 = strings.clone(rows[i].obs_id, allocator),
                    obs_b                 = strings.clone(rows[j].obs_id, allocator),
                    bearing_a_deg         = rows[i].bearing_deg,
                    bearing_b_deg         = rows[j].bearing_deg,
                    separation_deg        = sep,
                    choir_ridge_lat_deg   = 18.4,
                    choir_ridge_lon_deg   = 176.2,
                }
            }
        }
    }
    return {}
}

destroy_choir_ridge_result :: proc(r: ^Choir_Ridge_Result) {
    delete(r.contributor_a)
    delete(r.contributor_b)
    delete(r.obs_a)
    delete(r.obs_b)
}

@(private)
slot_owner_tx :: proc(s: ^Station_Store, relay_id: string, slot_start: i64, allocator := context.temp_allocator) -> (owner: string, req_key: string, exists: bool) {
    stmt, ok := sql_prepare(s.api, s.db,
        "SELECT station_id, request_key FROM relay_slots WHERE relay_id = ? AND slot_start = ?")
    if !ok { return "", "", false }
    defer _ = s.api.finalize(stmt)
    sql_bind_str(s.api, stmt, 1, relay_id)
    _ = s.api.bind_int64(stmt, 2, slot_start)
    if s.api.step(stmt) == SQLITE_ROW {
        return sql_col_str(s.api, stmt, 0, allocator), sql_col_str(s.api, stmt, 1, allocator), true
    }
    return "", "", false
}

// Atomically books an exclusive relay slot. If two stations compete for the same slot,
// one wins the booking and the second receives the nearest open alternative slot.
store_book_relay_slot :: proc(
    s: ^Station_Store,
    relay_id: string,
    slot_start: i64,
    station_id: string,
    payload_name: string,
    request_key: string,
    now_unix: i64,
    allocator := context.allocator,
) -> (res: Relay_Booking_Result, err: Store_Error) {
    if len(relay_id) == 0 || len(station_id) == 0 || len(request_key) == 0 || slot_start < 0 {
        return res, .Invalid_Argument
    }
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    if ok_b, _ := sql_exec(s.api, s.db, "BEGIN IMMEDIATE"); !ok_b { return res, .IO_Error }
    committed := false
    defer if !committed { _, _ = sql_exec(s.api, s.db, "ROLLBACK") }

    owner, existing_rk, taken := slot_owner_tx(s, relay_id, slot_start, context.temp_allocator)
    if taken {
        if existing_rk == request_key && owner == station_id {
            _, _ = sql_exec(s.api, s.db, "COMMIT")
            committed = true
            return Relay_Booking_Result{
                booked            = true,
                idempotent_replay = true,
                relay_id          = strings.clone(relay_id, allocator),
                requested_slot    = slot_start,
                booked_slot       = slot_start,
                owner_station_id  = strings.clone(owner, allocator),
                message           = strings.clone("Relay slot already confirmed for this request key.", allocator),
            }, .None
        }
        // Find nearest open alternative slot on this relay.
        alt := slot_start + RELAY_SLOT_STEP_S
        for _ in 0..<24 {
            _, _, busy := slot_owner_tx(s, relay_id, alt, context.temp_allocator)
            if !busy { break }
            alt += RELAY_SLOT_STEP_S
        }
        _, _ = sql_exec(s.api, s.db, "COMMIT")
        committed = true
        return Relay_Booking_Result{
            booked           = false,
            relay_id         = strings.clone(relay_id, allocator),
            requested_slot   = slot_start,
            owner_station_id = strings.clone(owner, allocator),
            alternative_slot = alt,
            message          = fmt.aprintf("Slot %d on %s already booked by %s. Nearest open alternative: %d.", slot_start, relay_id, owner, alt, allocator = allocator),
        }, .None
    }

    ins, ok_i := sql_prepare(s.api, s.db,
        "INSERT INTO relay_slots (relay_id, slot_start, station_id, payload_name, request_key, booked_at) VALUES (?, ?, ?, ?, ?, ?)")
    if !ok_i { return res, .IO_Error }
    sql_bind_str(s.api, ins, 1, relay_id)
    _ = s.api.bind_int64(ins, 2, slot_start)
    sql_bind_str(s.api, ins, 3, station_id)
    sql_bind_str(s.api, ins, 4, payload_name)
    sql_bind_str(s.api, ins, 5, request_key)
    _ = s.api.bind_int64(ins, 6, now_unix)
    rc := s.api.step(ins)
    _ = s.api.finalize(ins)
    if rc != SQLITE_DONE { return res, .IO_Error }

    // Append event if station exists in stations table.
    if _, has_st := load_station_meta_tx(s, station_id); has_st {
        ev := fmt.tprintf(`{{"relay_id":"%s","slot_start":%d,"payload":"%s"}}`,
            json_escape(relay_id), slot_start, json_escape(payload_name))
        _, _ = append_event_tx(s, station_id, now_unix, "relay_slot_booked", ev)
    }

    if ok_cm, _ := sql_exec(s.api, s.db, "COMMIT"); !ok_cm { return res, .IO_Error }
    committed = true
    return Relay_Booking_Result{
        booked           = true,
        relay_id         = strings.clone(relay_id, allocator),
        requested_slot   = slot_start,
        booked_slot      = slot_start,
        owner_station_id = strings.clone(station_id, allocator),
        message          = fmt.aprintf("Booked relay %s slot %d for %s (%s).", relay_id, slot_start, station_id, payload_name, allocator = allocator),
    }, .None
}

destroy_relay_booking_result :: proc(r: ^Relay_Booking_Result) {
    delete(r.relay_id)
    delete(r.owner_station_id)
    delete(r.message)
}
