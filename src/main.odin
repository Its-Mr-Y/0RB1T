package orbit

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "host"
import "sim"

// =========================================================================
// 0RB1T CLI & PERSISTENT HOST
// Single binary for Proxmox Shared Sky + Accounts server, headless Solar
// System simulation, online SQLite backup/restore, and local desktop launch.
// =========================================================================

fail :: proc(message: string) -> ! {
	fmt.eprintln(message)
	os.exit(1)
}

parse_port :: proc(s: string) -> int {
	value, ok := strconv.parse_int(s, 10)
	if !ok || value < 1 || value > 65535 {
		fail("Port must be a decimal integer from 1 through 65535 (port 0 is not allowed).")
	}
	return value
}

parse_nonneg_int :: proc(s: string) -> int {
	value, ok := strconv.parse_int(s, 10)
	if !ok || value < 0 { fail("Expected a nonnegative decimal integer.") }
	return value
}

parse_clock_and_args :: proc(raw_args: []string, allocator := context.temp_allocator) -> (args: [dynamic]string, clk: host.Clock) {
	env_clk, ok := host.env_or_wall_clock()
	if !ok {
		fail("TELEMETRY_CLOCK must be a nonnegative Unix timestamp.")
	}
	clk = env_clk
	args = make([dynamic]string, 0, len(raw_args), allocator)
	append(&args, raw_args[0])
	i := 1
	for i < len(raw_args) {
		if raw_args[i] == "--at" {
			if i + 1 >= len(raw_args) { fail("Expected a nonnegative Unix timestamp after --at.") }
			v, ok_v := strconv.parse_i64_of_base(raw_args[i + 1], 10)
			if !ok_v || v < 0 { fail("Expected a nonnegative Unix timestamp after --at.") }
			clk = host.fixed_clock(v)
			i += 2
			continue
		}
		append(&args, raw_args[i])
		i += 1
	}
	return args, clk
}

// Opens the unified 0RB1T WASM workstation in an OS app-mode window when available,
// falling back cleanly to the user's default browser.
launch_desktop_window :: proc(url: string) -> bool {
	when ODIN_OS == .Windows {
		candidates := [?][]string{
			{"msedge", fmt.tprintf("--app=%s", url)},
			{"chrome", fmt.tprintf("--app=%s", url)},
			{"cmd", "/c", "start", "", url},
		}
	} else when ODIN_OS == .Darwin {
		candidates := [?][]string{
			{"open", url},
		}
	} else {
		candidates := [?][]string{
			{"chromium", fmt.tprintf("--app=%s", url)},
			{"google-chrome", fmt.tprintf("--app=%s", url)},
			{"brave-browser", fmt.tprintf("--app=%s", url)},
			{"xdg-open", url},
		}
	}
	for cmd in candidates {
		if _, err := os.process_start({command = cmd}); err == nil {
			return true
		}
	}
	return false
}

desk_ready :: proc(url: string) {
	fmt.printf("Launching 0RB1T Workstation -> %s\n", url)
	if !launch_desktop_window(url) {
		fmt.eprintln(fmt.tprintf("Browser auto-launch failed. Open this URL manually: %s", url))
	}
}

print_usage :: proc() {
	fmt.println("Persistent Solar System orbital workstation & Shared Sky host.")
	fmt.println("  0rb1t version                              (print monotonic release version)")
	fmt.println("  0rb1t desk [WEB_DIR] [PORT]                (launch unified WASM workstation locally)")
	fmt.println("  0rb1t sim [DAYS] [SEED]                    (simulate 1,540+ Solar System objects)")
	fmt.println("  0rb1t serve [DB] [PORT] [--bind ADDR] [--realsky PATH] [--web DIR]")
	fmt.println("  0rb1t backup SOURCE_DB BACKUP_FILE         (online SQLite WAL backup)")
	fmt.println("  0rb1t restore BACKUP_FILE NEW_TARGET_DB    (isolated restore + integrity check)")
	fmt.println("  Optional: --at UNIX or TELEMETRY_CLOCK=UNIX for deterministic clock replay.")
}

main :: proc() {
	args, clk := parse_clock_and_args(os.args, context.temp_allocator)
	a := args[:]
	fmt.printf("0 R B 1 T  %s   /   0RB1T.MR-Y.DEV   /   Precision Orbital Systems\n", sim.ORBIT_VERSION)
	if len(a) == 1 {
		print_usage()
		return
	}

	switch a[1] {
	case "version", "-v", "--version":
		fmt.printf("0RB1T %s\n", sim.ORBIT_VERSION)

	case "sim":
		if len(a) > 4 { fail("Usage: 0rb1t sim [DAYS] [SEED]") }
		days := len(a) >= 3 ? parse_nonneg_int(a[2]) : 1
		seed := len(a) >= 4 ? u64(parse_nonneg_int(a[3])) : u64(2026)
		u := sim.universe_seed(seed, sim.SOLAR_EPOCH, "POS-ALPHA")
		defer sim.universe_destroy(&u)
		es := sim.emergent_init()
		defer sim.emergent_destroy(&es)
		for d in 1 ..= days {
			sim.universe_advance(&u, &es, sim.SOLAR_EPOCH + i64(d) * 86_400, "POS-ALPHA")
		}
		counts: [sim.Object_Kind]int
		alive := 0
		for obj in u.objects {
			if obj.alive {
				counts[obj.kind] += 1
				alive += 1
			}
		}
		fmt.printf("SOLAR SYSTEM NETWORK   Seed %d   Elapsed %d day(s)   %d active objects (%d total)\n",
			seed, days, alive, len(u.objects))
		fmt.printf("  SAT:%d  AST:%d  COM:%d  DEB:%d  DER:%d  STN:%d  UNID:%d  PRB:%d  MOON:%d\n",
			counts[.Artificial_Satellite], counts[.Asteroid], counts[.Comet], counts[.Space_Debris],
			counts[.Derelict_Spacecraft], counts[.Space_Station], counts[.Unidentified_Object],
			counts[.Player_Probe], counts[.Natural_Moon])
		fmt.printf("  Emergent events (%d): collisions=%d (+%d debris), gravity_perturbations=%d, arrivals=%d\n",
			len(u.events), es.collisions_triggered, es.fragments_spawned, es.perturbations_logged, es.arrivals_logged)
		for ev in u.events {
			fmt.printf("  [EV #%d] %s -- %s\n", ev.seq, ev.headline, ev.detail)
		}

	case "desk":
		if len(a) > 4 { fail("Usage: 0rb1t desk [WEB_DIR] [PORT]") }
		web_dir := len(a) >= 3 ? a[2] : "web"
		port    := len(a) >= 4 ? parse_port(a[3]) : 8086
		db_path := "0rb1t-local.db"
		if !os.is_dir(web_dir) {
			fail(fmt.tprintf("Web workstation directory not found: %s", web_dir))
		}
		store, serr := host.store_open(db_path)
		if serr != .None {
			fail(fmt.tprintf("Cannot open local database %s (%v).", db_path, serr))
		}
		defer host.store_close(store)
		if !host.server_run_blocking(store, port, clk, false, "", web_dir, desk_ready) {
			fail(fmt.tprintf("Unable to listen on 127.0.0.1:%d; choose another port.", port))
		}

	case "serve":
		db_path      := "0rb1t.db"
		realsky_path := ""
		web_root     := ""
		port         := 8085
		bind_all     := false
		pos_idx      := 0
		for i := 2; i < len(a); i += 1 {
			if a[i] == "--bind" {
				if i + 1 >= len(a) { fail("--bind requires an address.") }
				if a[i + 1] != "0.0.0.0" && a[i + 1] != "*" && a[i + 1] != "127.0.0.1" { fail("--bind expects 127.0.0.1, 0.0.0.0, or *.") }
				bind_all = a[i + 1] == "0.0.0.0" || a[i + 1] == "*"
				i += 1
				continue
			}
			if a[i] == "--realsky" || a[i] == "--web" {
				if i + 1 >= len(a) { fail(fmt.tprintf("%s requires a path.", a[i])) }
				if a[i] == "--realsky" { realsky_path = a[i + 1] } else { web_root = a[i + 1] }
				i += 1
				continue
			}
			if strings.has_prefix(a[i], "-") { fail(fmt.tprintf("Unrecognized serve option: %s", a[i])) }
			if pos_idx == 0 {
				db_path = a[i]
				pos_idx += 1
			} else if pos_idx == 1 {
				port = parse_port(a[i])
				pos_idx += 1
			} else { fail("Too many positional arguments for serve.") }
		}
		store, serr := host.store_open(db_path)
		if serr != .None { fail(fmt.tprintf("Cannot open database %s (%v).", db_path, serr)) }
		defer host.store_close(store)
		if !host.server_run_blocking(store, port, clk, bind_all, realsky_path, web_root) {
			fail(fmt.tprintf("Unable to listen on %s:%d.", bind_all ? "0.0.0.0" : "127.0.0.1", port))
		}

	case "backup":
		if len(a) != 4 { fail("Usage: 0rb1t backup SOURCE_DB BACKUP_FILE") }
		store, serr := host.store_open(a[2])
		if serr != .None { fail(fmt.tprintf("Cannot open %s (%v).", a[2], serr)) }
		defer host.store_close(store)
		if berr := host.store_backup(store, a[3]); berr != .None {
			fail(fmt.tprintf("Backup failed (%v).", berr))
		}
		fmt.printf("BACKUP COMPLETE   %s -> %s\n", a[2], a[3])

	case "restore":
		if len(a) != 4 { fail("Usage: 0rb1t restore BACKUP_FILE NEW_TARGET_DB") }
		rerr := host.store_restore_isolated(a[2], a[3])
		if rerr == .Already_Exists { fail("Refusing to overwrite existing database. Choose a fresh target path.") }
		if rerr != .None { fail(fmt.tprintf("Isolated restore failed (%v).", rerr)) }
		fmt.printf("RESTORE VERIFIED   %s -> %s (PRAGMA integrity_check: ok)\n", a[2], a[3])

	case:
		print_usage()
		os.exit(1)
	}
}
