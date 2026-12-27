package sim

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

SAVE_FILE :: "wren.flight"

Save_Error :: enum {
    None,
    Not_Found,
    Already_Exists,
    Invalid_Format,
    Invalid_Instrument,
    Invalid_Number,
    IO_Error,
    Plan_Rejected_Reserve,
    Plan_Rejected_Missed,
    Plan_Rejected_Orbit,
    Plan_Rejected_Send,
    Clock_Before_Launch,
    Clock_Moved_Backward,
}

Flight_Record :: struct {
    version:           int,
    epoch:             i64,
    first:             Instrument,
    migrated_from_v1:  bool,
    last_clock:        i64,
    atlas_north_notch: bool,
    overrides:         [dynamic]Orbit_Override,
    journal:           [dynamic]Journal_Entry,
}

destroy_flight_record :: proc(rec: ^Flight_Record) {
    delete(rec.overrides)
    rec.overrides = nil
    for e in rec.journal {
        delete(e.id)
    }
    delete(rec.journal)
    rec.journal = nil
}

parse_flight_record :: proc(text: string, allocator := context.allocator) -> (rec: Flight_Record, err: Save_Error) {
    trimmed := strings.trim_space(text)
    if len(trimmed) == 0 {
        return rec, .Invalid_Format
    }

    // Legacy v1 single-line format: "v1 UNIX_SECONDS camera|radio"
    if strings.has_prefix(trimmed, "v1 ") && !strings.contains(trimmed, "\n") {
        fields := strings.fields(trimmed, context.temp_allocator)
        if len(fields) != 3 || fields[0] != "v1" {
            return rec, .Invalid_Format
        }
        epoch, ok_num := strconv.parse_i64_of_base(fields[1], 10)
        if !ok_num || epoch < 0 {
            return rec, .Invalid_Number
        }
        sensor, ok_ins := parse_instrument(fields[2])
        if !ok_ins || sensor == .Burst {
            return rec, .Invalid_Instrument
        }
        rec = Flight_Record{
            version   = 1,
            epoch     = epoch,
            first     = sensor,
            overrides = make([dynamic]Orbit_Override, allocator),
            journal   = make([dynamic]Journal_Entry, allocator),
        }
        return rec, .None
    }

    // Versioned v2 multi-line format
    lines := strings.split_lines(trimmed, context.temp_allocator)
    if len(lines) < 3 || strings.trim_space(lines[0]) != "v2" {
        return rec, .Invalid_Format
    }

    has_epoch := false
    has_first := false
    rec.version = 2
    rec.overrides = make([dynamic]Orbit_Override, allocator)
    rec.journal = make([dynamic]Journal_Entry, allocator)

    for line in lines[1:] {
        clean := strings.trim_space(line)
        if len(clean) == 0 { continue }
        fields := strings.fields(clean, context.temp_allocator)
        if len(fields) == 0 { continue }
        switch fields[0] {
        case "epoch":
            if len(fields) != 2 || has_epoch {
                destroy_flight_record(&rec)
                return {}, .Invalid_Format
            }
            v, ok := strconv.parse_i64_of_base(fields[1], 10)
            if !ok || v < 0 {
                destroy_flight_record(&rec)
                return {}, .Invalid_Number
            }
            rec.epoch = v
            has_epoch = true
        case "first":
            if len(fields) != 2 || has_first {
                destroy_flight_record(&rec)
                return {}, .Invalid_Format
            }
            s, ok := parse_instrument(fields[1])
            if !ok || s == .Burst {
                destroy_flight_record(&rec)
                return {}, .Invalid_Instrument
            }
            rec.first = s
            has_first = true
        case "migrated_from":
            if len(fields) != 2 {
                destroy_flight_record(&rec)
                return {}, .Invalid_Format
            }
            switch fields[1] {
            case "v1":   rec.migrated_from_v1 = true
            case "none": rec.migrated_from_v1 = false
            case:
                destroy_flight_record(&rec)
                return {}, .Invalid_Format
            }
        case "last_clock":
            if len(fields) != 2 {
                destroy_flight_record(&rec)
                return {}, .Invalid_Format
            }
            v, ok := strconv.parse_i64_of_base(fields[1], 10)
            if !ok || v < 0 {
                destroy_flight_record(&rec)
                return {}, .Invalid_Number
            }
            rec.last_clock = v
        case "atlas_north_notch":
            if len(fields) != 2 {
                destroy_flight_record(&rec)
                return {}, .Invalid_Format
            }
            switch fields[1] {
            case "1": rec.atlas_north_notch = true
            case "0": rec.atlas_north_notch = false
            case:
                destroy_flight_record(&rec)
                return {}, .Invalid_Format
            }
        case "override":
            if len(fields) != 4 {
                destroy_flight_record(&rec)
                return {}, .Invalid_Format
            }
            orb, ok_o := strconv.parse_int(fields[1], 10)
            sen, ok_s := parse_instrument(fields[2])
            sent, ok_t := strconv.parse_int(fields[3], 10)
            if !ok_o || orb < 1 || !ok_t || sent < 0 || sent > MAX_SEND {
                destroy_flight_record(&rec)
                return {}, .Invalid_Number
            }
            if !ok_s || sen == .Burst {
                destroy_flight_record(&rec)
                return {}, .Invalid_Instrument
            }
            for existing in rec.overrides {
                if existing.orbit == orb {
                    destroy_flight_record(&rec)
                    return {}, .Invalid_Format
                }
            }
            append(&rec.overrides, Orbit_Override{orbit = orb, sensor = sen, sent = sent})
        case "journal":
            // journal <id> <orbit> <sensor> <sent_offset> <acquired_at> <received_at> <size_mib> <charge_after> <finding_code>
            if len(fields) != 10 {
                destroy_flight_record(&rec)
                return {}, .Invalid_Format
            }
            orb, ok_o := strconv.parse_int(fields[2], 10)
            sen, ok_s := parse_instrument(fields[3])
            sent, ok_t := strconv.parse_int(fields[4], 10)
            acq, ok_a := strconv.parse_i64_of_base(fields[5], 10)
            rcv, ok_r := strconv.parse_i64_of_base(fields[6], 10)
            sz, ok_sz := strconv.parse_int(fields[7], 10)
            chg, ok_c := strconv.parse_int(fields[8], 10)
            if !ok_o || orb < 1 || !ok_t || sent < 0 || sent > MAX_SEND || !ok_a || acq < 0 || !ok_r || rcv < acq || !ok_sz || sz < 0 || !ok_c || chg < 0 {
                destroy_flight_record(&rec)
                return {}, .Invalid_Number
            }
            if !ok_s || sen == .Burst {
                destroy_flight_record(&rec)
                return {}, .Invalid_Instrument
            }
            if !journal_contains(rec.journal[:], fields[1]) {
                finding := default_finding_code(sen)
                if fields[9] == "frame-43" { finding = "frame-43" }
                if fields[9] == "pulse-17s" { finding = "pulse-17s" }
                append(&rec.journal, Journal_Entry{
                    id           = strings.clone(fields[1], allocator),
                    orbit        = orb,
                    sensor       = sen,
                    sent_offset  = sent,
                    acquired_at  = acq,
                    received_at  = rcv,
                    size_mib     = sz,
                    charge_after = chg,
                    finding_code = finding,
                })
            }
        case:
            destroy_flight_record(&rec)
            return {}, .Invalid_Format
        }
    }

    if !has_epoch || !has_first {
        destroy_flight_record(&rec)
        return {}, .Invalid_Format
    }

    slice.sort_by(rec.overrides[:], proc(a, b: Orbit_Override) -> bool {
        return a.orbit < b.orbit
    })
    slice.sort_by(rec.journal[:], proc(a, b: Journal_Entry) -> bool {
        if a.orbit != b.orbit { return a.orbit < b.orbit }
        return a.received_at < b.received_at
    })
    return rec, .None
}

serialize_flight_record_v2 :: proc(rec: Flight_Record, allocator := context.allocator) -> string {
    b: strings.Builder
    strings.builder_init(&b, allocator)
    fmt.sbprintln(&b, "v2")
    fmt.sbprintf(&b, "epoch %d\n", rec.epoch)
    fmt.sbprintf(&b, "first %s\n", instrument_name(rec.first))
    fmt.sbprintf(&b, "migrated_from %s\n", rec.migrated_from_v1 ? "v1" : "none")
    if rec.last_clock > 0 {
        fmt.sbprintf(&b, "last_clock %d\n", rec.last_clock)
    }
    if rec.atlas_north_notch {
        fmt.sbprintln(&b, "atlas_north_notch 1")
    }
    for ov in rec.overrides {
        fmt.sbprintf(&b, "override %d %s %d\n", ov.orbit, instrument_name(ov.sensor), ov.sent)
    }
    for e in rec.journal {
        fmt.sbprintf(&b, "journal %s %d %s %d %d %d %d %d %s\n",
            e.id, e.orbit, instrument_name(e.sensor), e.sent_offset,
            e.acquired_at, e.received_at, e.size_mib, e.charge_after, e.finding_code)
    }
    return strings.to_string(b)
}

plan_orbit_override :: proc(
    rec: ^Flight_Record,
    now: i64,
    target_orbit: int,
    sensor: Instrument,
    sent: int,
) -> (f: Forecast, err: Save_Error) {
    if now < rec.epoch {
        return f, .Clock_Before_Launch
    }
    if rec.last_clock > 0 && now < rec.last_clock {
        return f, .Clock_Moved_Backward
    }
    if sent < 0 || sent > MAX_SEND {
        return f, .Plan_Rejected_Send
    }
    current_orbit, _ := orbit_at_age(int(now - rec.epoch))
    if target_orbit <= current_orbit {
        return f, .Plan_Rejected_Orbit
    }
    f = forecast(sensor, sent)
    switch f.result {
    case .Reserve:
        return f, .Plan_Rejected_Reserve
    case .Missed:
        return f, .Plan_Rejected_Missed
    case .Viable:
    }
    for &ov in rec.overrides {
        if ov.orbit == target_orbit {
            ov.sensor = sensor
            ov.sent = sent
            return f, .None
        }
    }
    append(&rec.overrides, Orbit_Override{orbit = target_orbit, sensor = sensor, sent = sent})
    slice.sort_by(rec.overrides[:], proc(a, b: Orbit_Override) -> bool {
        return a.orbit < b.orbit
    })
    return f, .None
}

v1_backup_path :: proc(path: string, allocator := context.temp_allocator) -> string {
    return fmt.aprintf("%s.v1.bak", path, allocator = allocator)
}

temp_save_path :: proc(path: string, allocator := context.temp_allocator) -> string {
    return fmt.aprintf("%s.tmp", path, allocator = allocator)
}

write_file_atomic :: proc(path: string, data: []byte) -> Save_Error {
    tmp := temp_save_path(path, context.temp_allocator)
    f, open_err := os.open(tmp, {.Write, .Create, .Trunc})
    if open_err != nil {
        return .IO_Error
    }
    written, write_err := os.write(f, data)
    sync_err := os.sync(f)
    close_err := os.close(f)
    if write_err != nil || written != len(data) || sync_err != nil || close_err != nil {
        _ = os.remove(tmp)
        return .IO_Error
    }
    if ren_err := os.rename(tmp, path); ren_err != nil {
        _ = os.remove(tmp)
        return .IO_Error
    }
    return .None
}

create_launch_record_v1 :: proc(path: string, epoch: i64, first: Instrument) -> Save_Error {
    if first == .Burst {
        return .Invalid_Instrument
    }
    f, open_err := os.open(path, {.Write, .Create, .Excl})
    if open_err != nil {
        return .Already_Exists
    }
    data := fmt.tprintf("v1 %d %s", epoch, instrument_name(first))
    n, write_err := os.write(f, transmute([]byte)data)
    sync_err := os.sync(f)
    close_err := os.close(f)
    if write_err != nil || n != len(data) || sync_err != nil || close_err != nil {
        return .IO_Error
    }
    return .None
}

load_flight_record :: proc(path: string, allocator := context.allocator) -> (Flight_Record, Save_Error) {
    bytes, read_err := os.read_entire_file(path, context.temp_allocator)
    if read_err != nil {
        return {}, .Not_Found
    }
    return parse_flight_record(string(bytes), allocator)
}

// Preserves original v1 bytes in <path>.v1.bak before writing v2 atomically.
save_flight_record_atomic :: proc(path: string, rec: ^Flight_Record) -> Save_Error {
    if existing, read_err := os.read_entire_file(path, context.temp_allocator); read_err == nil {
        trimmed := strings.trim_space(string(existing))
        if strings.has_prefix(trimmed, "v1 ") && !strings.contains(trimmed, "\n") {
            bak := v1_backup_path(path, context.temp_allocator)
            if !os.exists(bak) {
                if bf, berr := os.open(bak, {.Write, .Create, .Excl}); berr == nil {
                    bn, bwerr := os.write(bf, existing)
                    bserr := os.sync(bf)
                    bcerr := os.close(bf)
                    if bwerr != nil || bn != len(existing) || bserr != nil || bcerr != nil {
                        _ = os.remove(bak)
                        return .IO_Error
                    }
                } else {
                    return .IO_Error
                }
            }
            rec.migrated_from_v1 = true
        }
    }
    rec.version = 2
    serialized := serialize_flight_record_v2(rec^, context.temp_allocator)
    return write_file_atomic(path, transmute([]byte)serialized)
}

rollback_v1_migration :: proc(path: string) -> Save_Error {
    bak := v1_backup_path(path, context.temp_allocator)
    bytes, read_err := os.read_entire_file(bak, context.temp_allocator)
    if read_err != nil {
        return .Not_Found
    }
    // Validate backup parses cleanly as v1 before restoring
    parsed, parse_err := parse_flight_record(string(bytes), context.temp_allocator)
    if parse_err != .None || parsed.version != 1 {
        return .Invalid_Format
    }
    return write_file_atomic(path, bytes)
}
