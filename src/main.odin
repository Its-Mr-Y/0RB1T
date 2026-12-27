package telemetry

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:time"
import "core:strings"

SAVE :: "wren.flight"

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

main :: proc() {
    a := os.args
    fmt.println("T E L E M E T R Y   /   WREN-01   /   Precision Orbital Systems")
    if len(a) == 1 {
        fmt.println("Recover frame 43. Contact closes at 90 s. Uplink takes 2 s.")
        fmt.println("  telemetry preview camera 87      (forecast timing and energy)")
        fmt.println("  telemetry rehearse camera 60     (instrument, send second)")
        fmt.println("  telemetry rehearse radio 87 180  (optional stop second)")
        fmt.println("  telemetry launch camera          (or radio, one flight per folder)")
        fmt.println("  telemetry status                 (return after 6 minutes)")
        return
    }
    switch a[1] {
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
        now := int(time.time_to_unix(time.now()))
        f, err := os.open(SAVE, {.Write, .Create, .Excl})
        if err != nil { fail("Cannot create wren.flight. If already launched, use status.") }
        data := fmt.tprintf("v1 %d %s", now, a[2])
        n, write_err := os.write(f, transmute([]byte)data)
        os.close(f)
        if write_err != nil || n != len(data) { fail("Incomplete launch record. Inspect wren.flight.") }
        fmt.println("Wren deployed. Alternating instruments each orbit. You may close the console.")
        report(sensor, 0, 0)
    case "status":
        if len(a) != 2 { fail("Usage: telemetry status") }
        now := int(time.time_to_unix(time.now()))
        data, err := os.read_entire_file(SAVE, context.temp_allocator)
        if err != nil { fail("No readable wren.flight here. Launch first.") }
        fields := strings.split(string(data), " ", context.temp_allocator)
        if len(fields) != 3 || fields[0] != "v1" { fail("Unrecognized flight record.") }
        first, epoch := instrument(fields[2]), number(fields[1])
        if first == .Burst || epoch > now { fail("Invalid flight or system clock before launch.") }
        age := now - epoch
        x,y := position(f64(age))
        f := flight(first, age)
        fmt.printf("Orbit %d   Predicted (%.1f, %.1f) km   Reports %d\n", f.orbit, x, y, f.reports)
        report(f.sensor, 0, f.elapsed)
        if f.orbit > 1 {
            fmt.println("ARCHIVE / First observations")
            evidence(first)
            if f.orbit > 2 { evidence(first == .Camera ? .Radio : .Camera) }
        }
        if f.reports >= 2 {
            fmt.println("ATLAS / North Notch: the glint and the 17-second beacon coincide.")
        }
        fmt.printf("Next pass in %d s.\n", int(math.ceil(f64(f.orbit)*period())) - age)
    case: fail("Run telemetry without arguments for help.")
    }
}
