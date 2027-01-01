package host

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import sim "../sim"

// =========================================================================
// NATIVE SQLITE3 WAL STORE (Proxmox Persistence, Online Backup & Restore)
// =========================================================================

Store :: struct {
	api:                  ^SQLite_API,
	db:                   ^SQLite_DB,
	db_path:              string,
	mu:                   sync.Mutex,
	account_schema_ready: bool,
	shared_schema_ready:  bool,
	shared_action_count:  u64,
}

Store_Error :: enum {
	None,
	SQLite_Unavailable,
	Open_Failed,
	Schema_Failed,
	Not_Found,
	Already_Exists,
	Invalid_Argument,
	IO_Error,
	Integrity_Failed,
}

write_file_atomic :: proc(path: string, data: []byte) -> Store_Error {
	tmp_path := fmt.tprintf("%s.tmp", path)
	if os.write_entire_file(tmp_path, data) != nil {
		return .IO_Error
	}
	if os.exists(path) {
		_ = os.remove(path)
	}
	if os.rename(tmp_path, path) != nil {
		_ = os.remove(tmp_path)
		return .IO_Error
	}
	return .None
}

store_open :: proc(db_path: string) -> (^Store, Store_Error) {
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
PRAGMA temp_store = MEMORY;
PRAGMA cache_size = -16000;
PRAGMA wal_autocheckpoint = 1000;
`
	if ok_p, _ := sql_exec(api, db, pragmas); !ok_p {
		_ = api.close(db)
		return nil, .Schema_Failed
	}

	s := new(Store)
	s.api     = api
	s.db      = db
	s.db_path = strings.clone(db_path)
	return s, .None
}

store_close :: proc(s: ^Store) {
	if s == nil { return }
	sync.mutex_lock(&s.mu)
	if s.db != nil && s.api != nil {
		rc := s.api.close(s.db)
		if rc != SQLITE_OK {
			sync.mutex_unlock(&s.mu)
			return
		}
		s.db = nil
	}
	sync.mutex_unlock(&s.mu)
	delete(s.db_path)
	free(s)
}

// Online SQLite backup via VACUUM INTO (consistent even while WAL writers are active).
store_backup :: proc(s: ^Store, backup_path: string) -> Store_Error {
	sync.mutex_lock(&s.mu)
	defer sync.mutex_unlock(&s.mu)
	tmp_path := fmt.tprintf("%s.tmp", backup_path)
	_ = os.remove(tmp_path)
	query := fmt.tprintf("VACUUM INTO %s;", sql_quote_literal(tmp_path))
	if ok, _ := sql_exec(s.api, s.db, query); !ok || !os.exists(tmp_path) {
		_ = os.remove(tmp_path)
		return .IO_Error
	}
	// POSIX rename replaces atomically; retain the old backup if replacement fails.
	if os.rename(tmp_path, backup_path) != nil {
		_ = os.remove(tmp_path)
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
	restore_ok := false
	defer {
		store_close(restored)
		if !restore_ok {
			_ = os.remove(target_db_path)
			_ = os.remove(fmt.tprintf("%s-wal", target_db_path))
			_ = os.remove(fmt.tprintf("%s-shm", target_db_path))
		}
	}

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
	restore_ok = true
	return .None
}

// Re-export sim.json_escape / json_extract_* for convenience in host callers.
json_escape             :: sim.json_escape
json_extract_string     :: sim.json_extract_string
json_extract_i64        :: sim.json_extract_i64
json_extract_f64        :: sim.json_extract_f64
json_extract_bool       :: sim.json_extract_bool
json_extract_raw_object :: sim.json_extract_raw_object
