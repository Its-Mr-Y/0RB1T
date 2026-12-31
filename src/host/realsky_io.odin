package host

import "core:fmt"
import "core:os"
import "core:strings"
import sim "../sim"

// Fast metadata-only ETag check so 304 Not Modified responses avoid reading real-sky.json off disk.
realsky_etag_for_file :: proc(file_path: string, allocator := context.temp_allocator) -> (etag: string, from_file: bool) {
	if len(file_path) > 0 {
		if fi, serr := os.stat(file_path, context.temp_allocator); serr == nil && fi.size > 100 {
			et := fmt.aprintf(`"realsky-%d-%d"`, fi.modification_time._nsec, fi.size, allocator = allocator)
			return et, true
		}
	}
	et := fmt.aprintf(`"realsky-baked-%d-%d"`, sim.REALSKY_BAKED_GENERATED_S, len(sim.REALSKY_BAKED_JSON), allocator = allocator)
	return et, false
}

// Loads live real-sky.json from disk (refreshed daily by 0rb1t-realsky.timer) with a stable ETag,
// falling back seamlessly to the verified baked catalog compiled into src/sim.
realsky_read_json_with_etag :: proc(file_path: string, allocator := context.temp_allocator) -> (json_body: string, etag: string, from_file: bool) {
	if len(file_path) > 0 && os.exists(file_path) {
		if raw, rerr := os.read_entire_file(file_path, allocator); rerr == nil {
			s := strings.trim_space(string(raw))
			if len(s) > 100 && s[0] == '{' && strings.contains(s, `"objects"`) {
				mtime_ns: i64 = 0
				file_size := len(raw)
				if fi, serr := os.stat(file_path, context.temp_allocator); serr == nil {
					mtime_ns = fi.modification_time._nsec
					file_size = int(fi.size)
				}
				et := fmt.aprintf(`"realsky-%d-%d"`, mtime_ns, file_size, allocator = allocator)
				return s, et, true
			}
			delete(raw, allocator)
		}
	}
	et := fmt.aprintf(`"realsky-baked-%d-%d"`, sim.REALSKY_BAKED_GENERATED_S, len(sim.REALSKY_BAKED_JSON), allocator = allocator)
	return strings.clone(sim.REALSKY_BAKED_JSON, allocator), et, false
}
