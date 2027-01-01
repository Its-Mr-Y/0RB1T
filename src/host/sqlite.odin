package host

import "core:c"
import "core:dynlib"
import "core:fmt"
import "core:strings"
import "core:sync"

SQLITE_OK        :: 0
SQLITE_BUSY      :: 5
SQLITE_ROW       :: 100
SQLITE_DONE      :: 101
SQLITE_OPEN_READONLY  :: 0x00000001
SQLITE_OPEN_READWRITE :: 0x00000002
SQLITE_OPEN_CREATE    :: 0x00000004
SQLITE_TRANSIENT :: rawptr(~uintptr(0))

SQLite_DB   :: struct {}
SQLite_Stmt :: struct {}

SQLite_API :: struct {
    __handle:         dynlib.Library,
    open_v2:          proc "c" (filename: cstring, ppDb: ^^SQLite_DB, flags: c.int, zVfs: cstring) -> c.int,
    close:            proc "c" (db: ^SQLite_DB) -> c.int,
    exec:             proc "c" (db: ^SQLite_DB, sql: cstring, cb: rawptr, arg: rawptr, errmsg: ^cstring) -> c.int,
    free:             proc "c" (ptr: rawptr),
    prepare_v2:       proc "c" (db: ^SQLite_DB, zSql: cstring, nByte: c.int, ppStmt: ^^SQLite_Stmt, pzTail: ^cstring) -> c.int,
    step:             proc "c" (stmt: ^SQLite_Stmt) -> c.int,
    finalize:         proc "c" (stmt: ^SQLite_Stmt) -> c.int,
    reset:            proc "c" (stmt: ^SQLite_Stmt) -> c.int,
    clear_bindings:   proc "c" (stmt: ^SQLite_Stmt) -> c.int,
    bind_text:        proc "c" (stmt: ^SQLite_Stmt, idx: c.int, val: cstring, nByte: c.int, destructor: rawptr) -> c.int,
    bind_int:         proc "c" (stmt: ^SQLite_Stmt, idx: c.int, val: c.int) -> c.int,
    bind_int64:       proc "c" (stmt: ^SQLite_Stmt, idx: c.int, val: i64) -> c.int,
    bind_double:      proc "c" (stmt: ^SQLite_Stmt, idx: c.int, val: f64) -> c.int,
    column_int:       proc "c" (stmt: ^SQLite_Stmt, col: c.int) -> c.int,
    column_int64:     proc "c" (stmt: ^SQLite_Stmt, col: c.int) -> i64,
    column_double:    proc "c" (stmt: ^SQLite_Stmt, col: c.int) -> f64,
    column_text:      proc "c" (stmt: ^SQLite_Stmt, col: c.int) -> [^]u8,
    column_bytes:     proc "c" (stmt: ^SQLite_Stmt, col: c.int) -> c.int,
    busy_timeout:     proc "c" (db: ^SQLite_DB, ms: c.int) -> c.int,
    libversion:       proc "c" () -> cstring,
    last_insert_rowid: proc "c" (db: ^SQLite_DB) -> i64,
    changes:           proc "c" (db: ^SQLite_DB) -> c.int,
}

@(private)
g_sqlite_mu: sync.Mutex
@(private)
g_sqlite: SQLite_API
@(private)
g_sqlite_loaded: bool

sqlite_load :: proc() -> (^SQLite_API, bool) {
    sync.mutex_lock(&g_sqlite_mu)
    defer sync.mutex_unlock(&g_sqlite_mu)
    if g_sqlite_loaded {
        return &g_sqlite, true
    }
    candidates: []string
    when ODIN_OS == .Windows {
        candidates = []string{"winsqlite3.dll", "sqlite3.dll"}
    } else when ODIN_OS == .Darwin {
        candidates = []string{"libsqlite3.dylib"}
    } else {
        candidates = []string{"libsqlite3.so.0", "libsqlite3.so"}
    }
    for lib_name in candidates {
        api: SQLite_API
        _, ok := dynlib.initialize_symbols(&api, lib_name, "sqlite3_", "__handle")
        if ok && api.open_v2 != nil && api.prepare_v2 != nil && api.step != nil {
            g_sqlite = api
            g_sqlite_loaded = true
            return &g_sqlite, true
        }
        if api.__handle != nil {
            _ = dynlib.unload_library(api.__handle)
        }
    }
    return nil, false
}

sqlite_version_string :: proc() -> string {
    api, ok := sqlite_load()
    if !ok || api.libversion == nil { return "unavailable" }
    return string(api.libversion())
}

sql_exec :: proc(api: ^SQLite_API, db: ^SQLite_DB, query: string) -> (ok: bool, err_msg: string) {
    cquery := strings.clone_to_cstring(query, context.temp_allocator)
    cerrmsg: cstring
    rc := api.exec(db, cquery, nil, nil, &cerrmsg)
    if rc != SQLITE_OK {
        msg := cerrmsg != nil ? strings.clone(string(cerrmsg), context.temp_allocator) : fmt.tprintf("sqlite error %d", rc)
        if cerrmsg != nil && api.free != nil {
            api.free(rawptr(cerrmsg))
        }
        return false, msg
    }
    return true, ""
}

sql_prepare :: proc(api: ^SQLite_API, db: ^SQLite_DB, query: string) -> (^SQLite_Stmt, bool) {
    cquery := strings.clone_to_cstring(query, context.temp_allocator)
    stmt: ^SQLite_Stmt
    rc := api.prepare_v2(db, cquery, c.int(len(query)), &stmt, nil)
    if rc != SQLITE_OK || stmt == nil {
        return nil, false
    }
    return stmt, true
}

sql_bind_str :: proc(api: ^SQLite_API, stmt: ^SQLite_Stmt, idx: int, val: string) -> c.int {
    cs := strings.clone_to_cstring(val, context.temp_allocator)
    return api.bind_text(stmt, c.int(idx), cs, c.int(len(val)), SQLITE_TRANSIENT)
}

sql_col_str :: proc(api: ^SQLite_API, stmt: ^SQLite_Stmt, col: int, allocator := context.temp_allocator) -> string {
    ptr := api.column_text(stmt, c.int(col))
    n := int(api.column_bytes(stmt, c.int(col)))
    if ptr == nil || n <= 0 { return "" }
    raw := string(ptr[:n])
    return strings.clone(raw, allocator)
}

sql_quote_literal :: proc(s: string, allocator := context.temp_allocator) -> string {
    b: strings.Builder
    strings.builder_init(&b, allocator)
    strings.write_byte(&b, '\'')
    for i in 0..<len(s) {
        if s[i] == '\'' {
            strings.write_string(&b, "''")
        } else {
            strings.write_byte(&b, s[i])
        }
    }
    strings.write_byte(&b, '\'')
    return strings.to_string(b)
}
