package telemetry

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "sim"

SAVE :: sim.SAVE_FILE

fail :: proc(message: string) -> ! {
    fmt.eprintln(message)
    os.exit(1)
}

instrument :: proc(name: string) -> Instrument {
    switch name {
    case "camera": return .Camera
    case "radio": return .Radio
    case "burst": return .Burst
    }
    fail("Choose camera, radio or burst.")
}

number :: proc(s: string) -> int {
    value, ok := strconv.parse_int(s, 10)
    if !ok || value < 0 { fail("Expected a nonnegative decimal integer.") }
    return value
}

order_args :: proc(sensor_arg, send_arg: string) -> (Instrument, int) {
    sensor, sent := instrument(sensor_arg), number(send_arg)
    if sent > MAX_SEND { fail("Send within the first 100 seconds.") }
    return sensor, sent
}

format_forecast :: proc(f: Forecast, allocator := context.allocator) -> string {
    b: strings.Builder
    strings.builder_init(&b, allocator)
    fmt.sbprintf(&b, "PREVIEW   T+%02d:%02d (%d s)   %v   %v\n", f.sent/60, f.sent%60, f.sent, f.sensor, f.result)
    switch f.result {
    case .Viable:
        if f.ack_pending {
            fmt.sbprintf(&b, "Uplink arrives %d s. Acknowledgment held through blackout (pending until reacquisition). Capture planned %d s.\n", f.arrival, f.capture)
        } else {
            fmt.sbprintf(&b, "Uplink arrives %d s. Expected acknowledgment %d s. Capture planned %d s.\n", f.arrival, f.ack, f.capture)
        }
        fmt.sbprintf(&b, "Projected %d Wh (%d Wh used of %d Wh; %d Wh reserve).\n", f.projected_charge, f.cost, INITIAL_CHARGE, RESERVE_CHARGE)
        fmt.sbprintf(&b, "Expected return: header %d s, complete %d s (%d MiB). Forecast only; awaits delivered telemetry.\n", f.header, f.complete, f.size)
    case .Missed:
        fmt.sbprintf(&b, "Arrival %d s misses contact. Latest valid send %d s.\n", f.arrival, f.latest_send)
        fmt.sbprintf(&b, "Projected %d Wh (no charge spent). No download promised.\n", f.projected_charge)
        fmt.sbprintf(&b, "Recovery: send by %d s (T+%02d:%02d) before blackout at %d s.\n", f.latest_send, f.latest_send/60, f.latest_send%60, BLACKOUT_START)
    case .Reserve:
        fmt.sbprintf(&b, "Would leave %d Wh, %d Wh below the %d Wh reserve. Refuse before sending.\n", f.would_leave, f.reserve_deficit, RESERVE_CHARGE)
        fmt.sbprintf(&b, "Projected %d Wh (no charge spent). No download promised.\n", f.projected_charge)
        fmt.sbprintf(&b, "Recovery: choose camera (%d Wh) or radio (%d Wh) to protect reserve.\n", instrument_cost(.Camera), instrument_cost(.Radio))
    }
    return strings.to_string(b)
}

evidence :: proc(sensor: Instrument) {
    if sensor == .Camera {
        fmt.println("FRAME 43   North Notch / bright return above the ridge")
        fmt.println("     .        *          .   ")
        fmt.println("  ___/\\_____/\\___/\\___    ")
        fmt.println(" /          /         \\___ ")
    } else {
        fmt.println("CHANNEL 7   |.................|.................|")
        fmt.println("A pulse repeats every 17 seconds. The transmitter is still running.")
    }
}

report :: proc(sensor: Instrument, sent, now: int) {
    p := observe(sensor, sent, now)
    fmt.printf("T+%02d:%02d   %v   %v   Last confirmed %d Wh\n", now/60, now%60, sensor, p.phase, p.charge)
    #partial switch p.phase {
    case .Missed: fmt.printf("Uplink misses contact. Send by T+%d s.\n", LATEST_SEND)
    case .Reserve: fmt.printf("Rejected. %d Wh would remain, below the %d Wh reserve.\n", INITIAL_CHARGE - instrument_cost(sensor), RESERVE_CHARGE)
    case .Blackout: fmt.println("No carrier. Capture scheduled for 03:00. Awaiting confirmation.")
    case .Contact: fmt.println("Carrier acquired. No header yet.")
    case .Receiving: fmt.printf("Capture confirmed. %d / %d MiB received.\n", p.received, p.size)
    case .Delivered: evidence(sensor)
    }
}

parse_clock_and_args :: proc(raw_args: []string, allocator := context.temp_allocator) -> (args: [dynamic]string, clk: sim.Clock) {
    env_clk, ok := sim.env_or_wall_clock()
    if !ok { fail("TELEMETRY_CLOCK must be a nonnegative Unix timestamp.") }
    clk = env_clk
    args = make([dynamic]string, 0, len(raw_args), allocator)
    append(&args, raw_args[0])
    i := 1
    for i < len(raw_args) {
        if raw_args[i] == "--at" {
            if i + 1 >= len(raw_args) { fail("Expected a nonnegative Unix timestamp after --at.") }
            v, ok_v := strconv.parse_i64_of_base(raw_args[i + 1], 10)
            if !ok_v || v < 0 { fail("Expected a nonnegative Unix timestamp after --at.") }
            clk = sim.fixed_clock(v)
            i += 2
            continue
        }
        append(&args, raw_args[i])
        i += 1
    }
    return args, clk
}

format_offset :: proc(seconds: i64, allocator := context.temp_allocator) -> string {
    return fmt.aprintf("T+%02d:%02d", seconds/60, seconds%60, allocator = allocator)
}

main :: proc() {
    args, clk := parse_clock_and_args(os.args, context.temp_allocator)
    a := args[:]
    fmt.printf("0 R B 1 T  %s   /   0RB1T.MR-Y.DEV   /   Precision Orbital Systems\n", sim.ORBIT_VERSION)
    if len(a) == 1 {
        fmt.println("Persistent Solar System tracking network & orbital workstation.")
        fmt.println("  0rb1t version                    (print monotonic release version)")
        fmt.println("  0rb1t sim [DAYS] [SEED]          (simulate 1,540+ Solar System objects)")
        fmt.println("  0rb1t preview camera 87          (forecast timing and energy)")
        fmt.println("  0rb1t rehearse camera 60 [STOP]  (instant orbital pass rehearsal)")
        fmt.println("  0rb1t launch camera              (or radio, one flight per folder)")
        fmt.println("  0rb1t plan [camera|radio]        (view or override next orbit)")
        fmt.println("  0rb1t status                     (live orbit & telemetry report)")
        fmt.println("  0rb1t journal                    (durable log of delivered passes)")
        fmt.println("  0rb1t geometry [ST_DEG SUN_DEG]  (line-of-sight & sunlight windows)")
        fmt.println("  0rb1t maneuver DV_MS [WH]        (before/after bounded burn forecast)")
        fmt.println("  0rb1t serve [DB] [PORT]          (persistent SQLite + HTTP host)")
        fmt.println("  0rb1t backup DB DEST             (online SQLite backup)")
        fmt.println("  0rb1t restore BAK TARGET_DB      (isolated restore + integrity check)")
        fmt.println("  0rb1t remote HOST CMD ...        (health|create|snapshot|events|plan)")
        fmt.println("  Optional: --at UNIX or TELEMETRY_CLOCK=UNIX for controlled-clock replay.")
        return
    }
    switch a[1] {
    case "version", "-v", "--version":
        fmt.printf("0RB1T %s\n", sim.ORBIT_VERSION)
    case "preview":
        if len(a) != 4 { fail("Usage: telemetry preview camera|radio|burst SEND") }
        sensor, sent := order_args(a[2], a[3])
        fmt.print(format_forecast(forecast(sensor, sent), context.temp_allocator))
    case "rehearse":
        if len(a) != 4 && len(a) != 5 { fail("Usage: telemetry rehearse camera|radio|burst SEND [STOP]") }
        sensor, sent := order_args(a[2], a[3])
        end := observe(sensor, sent, sent).complete
        if len(a) == 5 {
            stop := number(a[4])
            if stop > 360 { fail("Stop must be within 360 seconds.") }
            report(sensor, sent, stop)
            return
        }
        report(sensor, sent, sent)
        if order_result(sensor, sent) != .Viable { return }
        if sent + ACK_DELAY < BLACKOUT_START { report(sensor, sent, sent + ACK_DELAY) }
        for t in ([]int{BLACKOUT_START, CAPTURE_TIME, BLACKOUT_END, HEADER_TIME, end}) { report(sensor, sent, t) }
    case "launch":
        if len(a) != 3 { fail("Usage: telemetry launch camera|radio") }
        sensor := instrument(a[2])
        if sensor == .Burst { fail("Burst exceeds the flight energy budget.") }
        now := sim.read_clock(clk)
        err := sim.create_launch_record_v1(SAVE, now, sensor)
        if err == .Already_Exists { fail("Cannot create wren.flight. If already launched, use status.") }
        if err != .None { fail("Incomplete launch record. Inspect wren.flight.") }
        fmt.println("Wren deployed. Alternating instruments each orbit. You may close the console.")
        report(sensor, 0, 0)
    case "plan":
        if len(a) != 2 && len(a) != 3 && len(a) != 4 {
            fail("Usage: telemetry plan [camera|radio|burst [SEND]]")
        }
        now := sim.read_clock(clk)
        rec, load_err := sim.load_flight_record(SAVE)
        if load_err == .Not_Found { fail("No readable wren.flight here. Launch first.") }
        if load_err != .None { fail("Unrecognized flight record.") }
        defer sim.destroy_flight_record(&rec)
        if now < rec.epoch { fail("Invalid flight or system clock before launch.") }
        if rec.last_clock > 0 && now < rec.last_clock {
            fail(fmt.tprintf("Mission clock moved backward (%d < last recorded %d). Save untouched.", now, rec.last_clock))
        }
        age := int(now - rec.epoch)
        summary := evaluate_flight(rec.first, rec.overrides[:], age)
        if len(a) == 2 {
            fmt.printf("SCHEDULE   Current Orbit %d (%v)   Next Orbit %d: %v (%s, send %d s)\n",
                summary.orbit, summary.current.sensor,
                summary.next_orbit.orbit, summary.next_orbit.sensor,
                summary.next_orbit.overridden ? "override" : "auto",
                summary.next_orbit.sent)
            fmt.printf("Following Orbit %d: %v (%s)\n",
                summary.following_orbit.orbit, summary.following_orbit.sensor,
                summary.following_orbit.overridden ? "override" : "auto")
            return
        }
        sensor := instrument(a[2])
        sent := 0
        if len(a) == 4 {
            sent = number(a[3])
            if sent > MAX_SEND { fail("Send within the first 100 seconds.") }
        }
        target_orbit := summary.orbit + 1
        fc, plan_err := sim.plan_orbit_override(&rec, now, target_orbit, sensor, sent)
        if plan_err != .None {
            fmt.eprint(format_forecast(fc, context.temp_allocator))
            fail("Plan rejected. Existing schedule in wren.flight unchanged.")
        }
        if save_err := sim.save_flight_record_atomic(SAVE, &rec); save_err != .None {
            fail("Failed to update wren.flight. Existing schedule preserved.")
        }
        updated := evaluate_flight(rec.first, rec.overrides[:], age)
        fmt.printf("PLAN SAVED   Orbit %d override: %v (send %d s)\n", target_orbit, sensor, sent)
        fmt.print(format_forecast(fc, context.temp_allocator))
        fmt.printf("Orbit %d returns to scheduled %v (%s).\n",
            updated.following_orbit.orbit, updated.following_orbit.sensor,
            updated.following_orbit.overridden ? "override" : "auto")
    case "journal":
        if len(a) != 2 { fail("Usage: telemetry journal") }
        now := sim.read_clock(clk)
        rec, load_err := sim.load_flight_record(SAVE)
        if load_err == .Not_Found { fail("No readable wren.flight here. Launch first.") }
        if load_err != .None { fail("Unrecognized flight record.") }
        defer sim.destroy_flight_record(&rec)
        added, sync_err := sim.sync_journal(&rec, now)
        #partial switch sync_err {
        case .Clock_Before_Launch:
            fail("Invalid flight or system clock before launch.")
        case .Clock_Moved_Backward:
            fail(fmt.tprintf("Mission clock moved backward (%d < last recorded %d). Journal preserved.", now, rec.last_clock))
        case .None:
        case:
            fail("Unable to synchronize flight journal.")
        }
        if added > 0 || rec.version == 1 || rec.last_clock == now {
            if save_err := sim.save_flight_record_atomic(SAVE, &rec); save_err != .None {
                fail("Failed to persist flight journal.")
            }
        }
        fmt.printf("JOURNAL   %d delivered observation(s)   (%d new)\n", len(rec.journal), added)
        for e in rec.journal {
            orbit_epoch := rec.epoch + i64(orbit_start(e.orbit))
            acq_rel := e.acquired_at - orbit_epoch
            rcv_rel := e.received_at - orbit_epoch
            fmt.printf("  %s   Orbit %d   %-6v   Acquired %d (%s)   Received %d (%s)   %d MiB   %d Wh   [%s]\n",
                e.id, e.orbit, e.sensor,
                e.acquired_at, format_offset(acq_rel),
                e.received_at, format_offset(rcv_rel),
                e.size_mib, e.charge_after, e.finding_code)
        }
        mr := sim.build_morning_report(rec)
        fmt.printf("MORNING REPORT / %s\n", mr.headline)
        fmt.printf("  Finding: %s\n", mr.finding)
        fmt.printf("  Next:    %s\n", mr.next_action)
    case "status":
        if len(a) != 2 { fail("Usage: telemetry status") }
        now := sim.read_clock(clk)
        rec, load_err := sim.load_flight_record(SAVE)
        if load_err == .Not_Found { fail("No readable wren.flight here. Launch first.") }
        if load_err != .None { fail("Unrecognized flight record.") }
        defer sim.destroy_flight_record(&rec)
        if now < rec.epoch { fail("Invalid flight or system clock before launch.") }
        if rec.last_clock > 0 && now < rec.last_clock {
            fail(fmt.tprintf("Mission clock moved backward (%d < last recorded %d). Check system clock.", now, rec.last_clock))
        }
        age := int(now - rec.epoch)
        x, y := position(f64(age))
        s := evaluate_flight(rec.first, rec.overrides[:], age)
        fmt.printf("Orbit %d   Predicted (%.1f, %.1f) km   Reports %d\n", s.orbit, x, y, s.reports)
        report(s.current.sensor, s.current.sent, s.elapsed)
        if s.prior_delivered_camera > 0 || s.prior_delivered_radio > 0 {
            fmt.println("ARCHIVE / First observations")
            if rec.first == .Camera {
                if s.prior_delivered_camera > 0 { evidence(.Camera) }
                if s.prior_delivered_radio > 0  { evidence(.Radio) }
            } else {
                if s.prior_delivered_radio > 0  { evidence(.Radio) }
                if s.prior_delivered_camera > 0 { evidence(.Camera) }
            }
        }
        if s.delivered_camera > 0 && s.delivered_radio > 0 {
            fmt.println("ATLAS / North Notch: the glint and the 17-second beacon coincide.")
        }
        fmt.printf("Next pass in %d s.   Orbit %d: %v (%s).\n",
            s.next_pass_in, s.next_orbit.orbit, s.next_orbit.sensor,
            s.next_orbit.overridden ? "override" : "auto")
    case "serve":
        db_path := "0rb1t.db"
        realsky_path := ""
        port := 8085
        bind_all := false
        pos_idx := 0
        for i := 2; i < len(a); i += 1 {
            if a[i] == "--bind" && i + 1 < len(a) {
                bind_all = a[i + 1] == "0.0.0.0" || a[i + 1] == "*"
                i += 1
                continue
            }
            if a[i] == "--realsky" && i + 1 < len(a) {
                realsky_path = a[i + 1]
                i += 1
                continue
            }
            if pos_idx == 0 {
                db_path = a[i]
                pos_idx += 1
            } else if pos_idx == 1 {
                port = number(a[i])
                pos_idx += 1
            }
        }
        store, serr := sim.store_open(db_path)
        if serr != .None { fail(fmt.tprintf("Cannot open station database %s (%v).", db_path, serr)) }
        defer sim.store_close(store)
        if !sim.server_run_blocking(store, port, clk, bind_all, realsky_path) {
            fail(fmt.tprintf("Unable to listen on %s:%d.", bind_all ? "0.0.0.0" : "127.0.0.1", port))
        }
    case "backup":
        if len(a) != 4 { fail("Usage: telemetry backup SOURCE_DB BACKUP_FILE") }
        store, serr := sim.store_open(a[2])
        if serr != .None { fail(fmt.tprintf("Cannot open %s (%v).", a[2], serr)) }
        defer sim.store_close(store)
        if berr := sim.store_backup(store, a[3]); berr != .None {
            fail(fmt.tprintf("Backup failed (%v).", berr))
        }
        fmt.printf("BACKUP COMPLETE   %s -> %s\n", a[2], a[3])
    case "restore":
        if len(a) != 4 { fail("Usage: telemetry restore BACKUP_FILE NEW_TARGET_DB") }
        rerr := sim.store_restore_isolated(a[2], a[3])
        if rerr == .Already_Exists { fail("Refusing to overwrite existing database. Choose a fresh target path.") }
        if rerr != .None { fail(fmt.tprintf("Isolated restore failed (%v).", rerr)) }
        fmt.printf("RESTORE VERIFIED   %s -> %s (PRAGMA integrity_check: ok)\n", a[2], a[3])
    case "remote":
        if len(a) < 4 { fail("Usage: telemetry remote HOST:PORT health|create|snapshot|events|plan ...") }
        host := a[2]
        sub := a[3]
        switch sub {
        case "health":
            resp, ok := sim.http_request(host, "GET", "/health", "", context.temp_allocator)
            if !ok { fail("Failed to reach host.") }
            fmt.println(resp.body)
            if resp.status >= 400 { os.exit(1) }
        case "create":
            if len(a) != 6 { fail("Usage: telemetry remote HOST:PORT create STATION_ID camera|radio") }
            sensor := instrument(a[5])
            if sensor == .Burst { fail("Burst exceeds the flight energy budget.") }
            body := fmt.tprintf(`{{"station_id":"%s","first":"%s"}}`, sim.json_escape(a[4]), a[5])
            resp, ok := sim.http_request(host, "POST", "/v1/stations", body, context.temp_allocator)
            if !ok { fail("Failed to reach host.") }
            fmt.println(resp.body)
            if resp.status >= 400 { os.exit(1) }
        case "snapshot":
            if len(a) != 5 { fail("Usage: telemetry remote HOST:PORT snapshot STATION_ID") }
            resp, ok := sim.http_request(host, "GET", fmt.tprintf("/v1/stations/%s/snapshot", a[4]), "", context.temp_allocator)
            if !ok { fail("Failed to reach host.") }
            fmt.println(resp.body)
            if resp.status >= 400 { os.exit(1) }
        case "events":
            if len(a) != 5 && len(a) != 6 { fail("Usage: telemetry remote HOST:PORT events STATION_ID [AFTER_CURSOR]") }
            after := len(a) == 6 ? number(a[5]) : 0
            resp, ok := sim.http_request(host, "GET", fmt.tprintf("/v1/stations/%s/events?after=%d", a[4], after), "", context.temp_allocator)
            if !ok { fail("Failed to reach host.") }
            fmt.println(resp.body)
            if resp.status >= 400 { os.exit(1) }
        case "plan":
            if len(a) != 8 && len(a) != 9 { fail("Usage: telemetry remote HOST:PORT plan STATION_ID REQ_KEY ORBIT camera|radio|burst [SEND]") }
            orb := number(a[6])
            _ = instrument(a[7])
            sent := len(a) == 9 ? number(a[8]) : 0
            body := fmt.tprintf(`{{"request_key":"%s","orbit":%d,"instrument":"%s","send":%d}}`, sim.json_escape(a[5]), orb, a[7], sent)
            resp, ok := sim.http_request(host, "POST", fmt.tprintf("/v1/stations/%s/plans", a[4]), body, context.temp_allocator)
            if !ok { fail("Failed to reach host.") }
            fmt.println(resp.body)
            if resp.status >= 400 { os.exit(1) }
        case:
            fail("Unknown remote subcommand. Use health, create, snapshot, events, or plan.")
        }
    case "geometry":
        st_deg := 0.0
        sun_deg := 102.0
        if len(a) >= 3 {
            v, ok := strconv.parse_f64(a[2])
            if !ok { fail("Station angle must be numeric degrees.") }
            st_deg = v
        }
        if len(a) >= 4 {
            v, ok := strconv.parse_f64(a[3])
            if !ok { fail("Sun angle must be numeric degrees.") }
            sun_deg = v
        }
        g := sim.compute_orbit_geometry(sim.BASE_ORBIT_R, st_deg, sun_deg)
        en := sim.project_orbit_energy(g, f64(INITIAL_CHARGE), .Camera)
        fmt.printf("GEOMETRY   r=%.1f km   Period %.2f s   Station %.1f deg   Sun %.1f deg\n",
            g.radius_km, g.period_s, g.station_angle_deg, g.sun_angle_deg)
        fmt.printf("  Radio blackout:  %.1f s .. %.1f s (duration %.1f s)\n", g.blackout_start_s, g.blackout_end_s, g.blackout_duration_s)
        fmt.printf("  Solar eclipse:   %.1f s .. %.1f s (sunlight %.1f s)\n", g.eclipse_start_s, g.eclipse_end_s, g.sunlight_duration_s)
        fmt.printf("  North Notch sun: %.1f deg (%s)\n", g.sun_elevation_notch_deg, sim.is_low_sun_lighting(g) ? "LOW SUN WINDOW" : "standard angle")
        fmt.printf("  Solar budget:    +%.1f Wh sun, -%.1f Wh bus, -%.0f Wh camera -> min %.1f Wh (%s)\n",
            en.solar_gain_wh, en.avionics_draw_wh, en.instrument_wh, en.min_wh,
            en.respects_reserve ? "ABOVE 20 Wh RESERVE" : "RESERVE BREACH")
    case "maneuver":
        if len(a) != 3 && len(a) != 4 { fail("Usage: telemetry maneuver DV_MS [CURRENT_WH]") }
        dv, ok_d := strconv.parse_f64(a[2])
        if !ok_d { fail("Expected numeric delta-v in m/s (e.g. 15 or -12).") }
        charge := len(a) == 4 ? number(a[3]) : INITIAL_CHARGE
        mf := sim.forecast_maneuver(sim.BASE_ORBIT_R, charge, dv)
        fmt.printf("MANEUVER FORECAST   dv %+.1f m/s   Status: %v\n", mf.dv_ms, mf.status)
        fmt.printf("  Before: r=%.1f km   T=%.2f s   Blackout=%.1f s   Charge=%d Wh\n",
            mf.before_radius_km, mf.before_period_s, mf.before_blackout_s, mf.before_charge_wh)
        fmt.printf("  After:  r=%.1f km   T=%.2f s (%+.2f s/orbit)   Blackout=%.1f s   Projected=%d Wh\n",
            mf.after_radius_km, mf.after_period_s, mf.phase_shift_per_orbit_s, mf.after_blackout_s, mf.projected_charge_wh)
        fmt.printf("  Recovery: %s (trim %+.1f m/s)\n", mf.recovery_note, mf.recovery_dv_ms)
    case "sim":
        days := len(a) >= 3 ? number(a[2]) : 1
        seed := len(a) >= 4 ? u64(number(a[3])) : u64(2026)
        u := sim.universe_seed(seed, sim.SOLAR_EPOCH, "POS-ALPHA")
        defer sim.universe_destroy(&u)
        es := sim.emergent_init()
        defer sim.emergent_destroy(&es)
        for d in 1..=days {
            sim.universe_advance(&u, &es, sim.SOLAR_EPOCH + i64(d) * 86400, "POS-ALPHA")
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
    case: fail("Run telemetry without arguments for help.")
    }
}
