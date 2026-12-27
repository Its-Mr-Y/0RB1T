package desk

import "core:c"
import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import sdl "vendor:sdl3"
import sim "../src/sim"

WIN_W :: 1280
WIN_H :: 800

Color :: struct {
    r, g, b, a: u8,
}

// High-contrast mission-control palette (all state also encoded via shape, dash pattern, and text).
COL_BG        :: Color{14, 18, 24, 255}
COL_PANEL     :: Color{22, 28, 37, 255}
COL_PANEL_ALT :: Color{28, 36, 48, 255}
COL_BORDER    :: Color{74, 92, 114, 255}
COL_BORDER_HI :: Color{150, 188, 224, 255}
COL_TEXT      :: Color{232, 238, 245, 255}
COL_DIM       :: Color{148, 164, 182, 255}
COL_AMBER     :: Color{240, 186, 74, 255}
COL_CYAN      :: Color{102, 212, 228, 255}
COL_GREEN     :: Color{118, 224, 154, 255}
COL_RED       :: Color{238, 108, 102, 255}
COL_BLACKOUT  :: Color{54, 42, 56, 255}
COL_VESPER    :: Color{62, 70, 84, 255}
COL_VESPER_DK :: Color{30, 35, 44, 255}

Button :: struct {
    rect:   sdl.FRect,
    label:  string,
    active: bool,
    accent: Color,
    id:     string,
}

set_col :: proc(r: ^sdl.Renderer, col: Color) {
    sdl.SetRenderDrawColor(r, col.r, col.g, col.b, col.a)
}

fill_rect :: proc(r: ^sdl.Renderer, x, y, w, h: f32, col: Color) {
    set_col(r, col)
    rect := sdl.FRect{x, y, w, h}
    sdl.RenderFillRect(r, &rect)
}

stroke_rect :: proc(r: ^sdl.Renderer, x, y, w, h: f32, col: Color) {
    set_col(r, col)
    rect := sdl.FRect{x, y, w, h}
    sdl.RenderRect(r, &rect)
}

draw_text :: proc(r: ^sdl.Renderer, x, y: f32, text: string, col: Color, scale: f32 = 1.0) {
    set_col(r, col)
    if scale != 1.0 {
        sdl.SetRenderScale(r, scale, scale)
    }
    cs := strings.clone_to_cstring(text, context.temp_allocator)
    sdl.RenderDebugText(r, x / scale, y / scale, cs)
    if scale != 1.0 {
        sdl.SetRenderScale(r, 1.0, 1.0)
    }
}

draw_panel :: proc(r: ^sdl.Renderer, x, y, w, h: f32, title: string) {
    fill_rect(r, x, y, w, h, COL_PANEL)
    stroke_rect(r, x, y, w, h, COL_BORDER)
    fill_rect(r, x, y, w, 24, COL_PANEL_ALT)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, x, y + 24, x + w, y + 24)
    draw_text(r, x + 10, y + 8, title, COL_TEXT)
}

draw_circle :: proc(r: ^sdl.Renderer, cx, cy, rad: f32, col: Color, dashed := false, segs := 64) {
    set_col(r, col)
    for i in 0..<segs {
        if dashed && (i % 2 == 1) { continue }
        a0 := f32(i) * 2.0 * math.PI / f32(segs)
        a1 := f32(i + 1) * 2.0 * math.PI / f32(segs)
        sdl.RenderLine(r, cx + rad * math.cos(a0), cy + rad * math.sin(a0), cx + rad * math.cos(a1), cy + rad * math.sin(a1))
    }
}

draw_wrapped_text :: proc(r: ^sdl.Renderer, x, y: f32, text: string, col: Color, max_chars: int, line_h: f32 = 14.0) {
    rem := text
    cy := y
    for len(rem) > 0 {
        if len(rem) <= max_chars {
            draw_text(r, x, cy, rem, col)
            return
        }
        cut := max_chars
        for cut > 0 && rem[cut] != ' ' {
            cut -= 1
        }
        if cut == 0 { cut = max_chars }
        draw_text(r, x, cy, strings.trim_right_space(rem[:cut]), col)
        rem = strings.trim_left_space(rem[cut:])
        cy += line_h
    }
}

draw_filled_half_circle_right :: proc(r: ^sdl.Renderer, cx, cy, rad: f32, col: Color) {
    set_col(r, col)
    ri := int(rad)
    for dy := -ri; dy <= ri; dy += 1 {
        fy := f32(dy)
        dx := math.sqrt(max(0.0, rad*rad - fy*fy))
        sdl.RenderLine(r, cx, cy + fy, cx + dx, cy + fy)
    }
}

draw_dashed_line :: proc(r: ^sdl.Renderer, x0, y0, x1, y1: f32, col: Color, dash: f32 = 6.0) {
    set_col(r, col)
    dx := x1 - x0
    dy := y1 - y0
    dist := math.sqrt(dx*dx + dy*dy)
    if dist <= 0.1 { return }
    steps := int(dist / dash)
    for i := 0; i < steps; i += 2 {
        t0 := f32(i) / f32(max(steps, 1))
        t1 := min(1.0, f32(i + 1) / f32(max(steps, 1)))
        sdl.RenderLine(r, x0 + dx*t0, y0 + dy*t0, x0 + dx*t1, y0 + dy*t1)
    }
}

draw_diamond_filled :: proc(r: ^sdl.Renderer, cx, cy, rad: f32, col: Color) {
    set_col(r, col)
    ri := int(rad)
    for dy := -ri; dy <= ri; dy += 1 {
        span := rad - math.abs(f32(dy))
        sdl.RenderLine(r, cx - span, cy + f32(dy), cx + span, cy + f32(dy))
    }
}

draw_hatched_rect :: proc(r: ^sdl.Renderer, x, y, w, h: f32, bg, stripe: Color) {
    fill_rect(r, x, y, w, h, bg)
    set_col(r, stripe)
    for off := f32(-h); off < w; off += 10.0 {
        x0 := max(x, x + off)
        y0 := y + max(0.0, -off)
        x1 := min(x + w, x + off + h)
        y1 := y + min(h, w - off)
        if x1 > x0 && y1 > y0 {
            sdl.RenderLine(r, x0, y0, x1, y1)
        }
    }
    stroke_rect(r, x, y, w, h, stripe)
}

draw_button :: proc(r: ^sdl.Renderer, b: Button) {
    bg := b.active ? b.accent : COL_PANEL_ALT
    fg := b.active ? COL_BG : COL_TEXT
    fill_rect(r, b.rect.x, b.rect.y, b.rect.w, b.rect.h, bg)
    stroke_rect(r, b.rect.x, b.rect.y, b.rect.w, b.rect.h, b.active ? COL_TEXT : b.accent)
    tx := b.rect.x + max(6.0, (b.rect.w - f32(len(b.label)) * 8.0) * 0.5)
    ty := b.rect.y + (b.rect.h - 8.0) * 0.5
    draw_text(r, tx, ty, b.label, fg)
}

point_in_rect :: proc(x, y: f32, rc: sdl.FRect) -> bool {
    return x >= rc.x && x <= rc.x + rc.w && y >= rc.y && y <= rc.y + rc.h
}

draw_filled_circle :: proc(r: ^sdl.Renderer, cx, cy, rad: f32, col: Color) {
    set_col(r, col)
    ri := int(rad)
    for dy := -ri; dy <= ri; dy += 1 {
        fy := f32(dy)
        dx := math.sqrt(max(0.0, rad*rad - fy*fy))
        sdl.RenderLine(r, cx - dx, cy + fy, cx + dx, cy + fy)
    }
}

// Maps pass second 0..360 so 0..90 is front-right (Lumen view), 90..330 arcs across TOP behind Vesper (blackout),
// 180 s is directly behind Vesper at +90 deg, and 330..360 emerges front-left back into contact.
pass_angle :: proc(pass_sec: int) -> f32 {
    clamped := clamp(f32(pass_sec), 0.0, 360.0)
    deg: f32
    if clamped <= 90.0 {
        // -45 deg (lower-right, Lumen view) up to +62 deg (entering blackout behind Vesper)
        deg = -45.0 + (clamped / 90.0) * 107.0
    } else if clamped <= 330.0 {
        // +62 deg across +90 deg (top behind Vesper at 180s) to +118 deg (exiting blackout)
        deg = 62.0 + ((clamped - 90.0) / 240.0) * 56.0
    } else {
        // +118 deg down to +225 deg (lower-left, reacquired in Lumen view)
        deg = 118.0 + ((clamped - 330.0) / 30.0) * 107.0
    }
    return deg * (math.PI / 180.0)
}

build_buttons :: proc(st: ^sim.Desk_State, fc: sim.Forecast, buttons: ^[dynamic]Button) {
    clear(buttons)
    // Top mode toggles
    append(buttons, Button{{560, 10, 128, 26}, "REHEARSAL", st.mode == .Rehearsal, COL_CYAN, "mode_rehearsal"})
    append(buttons, Button{{696, 10, 128, 26}, "LIVE FLIGHT", st.mode == .Live, COL_AMBER, "mode_live"})

    // Instrument selector
    append(buttons, Button{{510, 274, 152, 28}, "[1] CAMERA 32Wh", st.selected_sensor == .Camera, COL_CYAN, "ins_camera"})
    append(buttons, Button{{668, 274, 144, 28}, "[2] RADIO 12Wh", st.selected_sensor == .Radio, COL_GREEN, "ins_radio"})
    append(buttons, Button{{818, 274, 144, 28}, "[3] BURST 54Wh", st.selected_sensor == .Burst, COL_RED, "ins_burst"})

    // Send time fine + edge presets
    append(buttons, Button{{510, 308, 42, 26}, "-5", false, COL_BORDER_HI, "send_m5"})
    append(buttons, Button{{556, 308, 42, 26}, "-1", false, COL_BORDER_HI, "send_m1"})
    append(buttons, Button{{692, 308, 42, 26}, "+1", false, COL_BORDER_HI, "send_p1"})
    append(buttons, Button{{738, 308, 42, 26}, "+5", false, COL_BORDER_HI, "send_p5"})
    append(buttons, Button{{794, 308, 46, 26}, "60s", st.send_second == 60, COL_DIM, "preset_60"})
    append(buttons, Button{{844, 308, 46, 26}, "85s", st.send_second == 85, COL_DIM, "preset_85"})
    append(buttons, Button{{894, 308, 46, 26}, "86s", st.send_second == 86, COL_DIM, "preset_86"})
    append(buttons, Button{{944, 308, 46, 26}, "87s", st.send_second == 87, COL_AMBER, "preset_87"})
    append(buttons, Button{{994, 308, 46, 26}, "88s", st.send_second == 88, COL_RED, "preset_88"})

    // Primary order actions
    tx_label := st.mode == .Rehearsal ? "TRANSMIT [SPC]" : (st.has_live_flight ? "PLAN NEXT [SPC]" : "LAUNCH [SPC]")
    append(buttons, Button{{974, 274, 144, 28}, tx_label, fc.result == .Viable, COL_GREEN, "transmit"})
    append(buttons, Button{{1124, 274, 126, 28}, "RECOVER [R]", fc.result != .Viable, COL_AMBER, "recover"})

    // Rehearsal speed buttons (explicitly locked in Live mode)
    if st.mode == .Rehearsal {
        append(buttons, Button{{1054, 308, 46, 26}, "0x", st.rehearsal_speed == 0, COL_DIM, "spd_0"})
        append(buttons, Button{{1104, 308, 46, 26}, "1x", st.rehearsal_speed == 1, COL_CYAN, "spd_1"})
        append(buttons, Button{{1154, 308, 46, 26}, "5x", st.rehearsal_speed == 5, COL_CYAN, "spd_5"})
        append(buttons, Button{{1204, 308, 46, 26}, "20x", st.rehearsal_speed == 20, COL_AMBER, "spd_20"})
    }

    // Alignment & North Notch atlas controls
    append(buttons, Button{{510, 742, 114, 28}, "< SHIFT [A]", false, COL_CYAN, "align_left"})
    append(buttons, Button{{748, 742, 114, 28}, "SHIFT [D] >", false, COL_CYAN, "align_right"})
    append(buttons, Button{{878, 742, 232, 28}, st.north_notch_marked ? "NORTH NOTCH MARKED" : "MARK NORTH NOTCH [M]", st.north_notch_marked, COL_GREEN, "mark_atlas"})
}

render_desk :: proc(r: ^sdl.Renderer, st: ^sim.Desk_State, now_unix: i64, buttons: ^[dynamic]Button) {
    fc := sim.forecast(st.selected_sensor, st.send_second)
    snap := sim.desk_snapshot(st, now_unix)
    mr := sim.desk_morning_report(st, now_unix)
    build_buttons(st, fc, buttons)

    fill_rect(r, 0, 0, WIN_W, WIN_H, COL_BG)

    // 1. Top title bar
    fill_rect(r, 0, 0, WIN_W, 46, COL_PANEL_ALT)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, 0, 46, WIN_W, 46)
    draw_text(r, 16, 10, "T E L E M E T R Y   /   WREN-01", COL_TEXT, 1.5)
    draw_text(r, 16, 29, "Precision Orbital Systems | Flight Desk v0.2 | Shape+Text UI", COL_DIM)

    clock_badge: string
    if st.mode == .Rehearsal {
        clock_badge = fmt.tprintf("REHEARSAL T+%02d:%02d  [%.0fx]", snap.pass_second/60, snap.pass_second%60, st.rehearsal_speed)
    } else {
        clock_badge = fmt.tprintf("LIVE CLOCK (1:1 ONLY)  Orbit %d  T+%02d:%02d", snap.orbit, snap.pass_second/60, snap.pass_second%60)
    }
    fill_rect(r, 844, 10, 420, 26, COL_PANEL)
    stroke_rect(r, 844, 10, 420, 26, st.mode == .Live ? COL_AMBER : COL_CYAN)
    draw_text(r, 856, 19, clock_badge, st.mode == .Live ? COL_AMBER : COL_CYAN)

    // 2. Left Pane: Vesper Orbital View (solid last-confirmed vs dashed predicted)
    draw_panel(r, 16, 56, 464, 464, "ORBITAL VIEW / SOLID=CONFIRMED, DASHED=PREDICTED")
    cx :: f32(248)
    cy :: f32(244)
    orbit_r :: f32(132)
    moon_r :: f32(54)

    // Hatched radio occultation shadow behind Vesper (top occultation cylinder matching +-28 deg)
    draw_hatched_rect(r, cx - moon_r - 10, 88, (moon_r + 10) * 2, cy - 88, COL_BLACKOUT, Color{110, 82, 114, 255})
    draw_text(r, cx - 64, 93, "BLACKOUT 90-330s", COL_DIM)

    // Orbit ring + distance ticks
    draw_circle(r, cx, cy, orbit_r, COL_BORDER, false, 72)

    // Moon Vesper with crisp semicircular terminator shading
    draw_filled_circle(r, cx, cy, moon_r, COL_VESPER)
    draw_filled_half_circle_right(r, cx, cy, moon_r, COL_VESPER_DK)
    draw_circle(r, cx, cy, moon_r, COL_BORDER_HI, false, 48)
    draw_text(r, cx - 24, cy - 8, "VESPER", COL_TEXT)
    draw_text(r, cx - 32, cy + 6, "r=1840km", COL_DIM)

    // Lumen listening station vector at bottom
    draw_dashed_line(r, cx, cy + moon_r + 10, cx, cy + orbit_r + 14, COL_CYAN, 5.0)
    draw_text(r, cx - 80, cy + orbit_r + 18, "^ LUMEN STATION LOS ^", COL_CYAN)

    // Confirmed vs Predicted markers on orbit
    conf_ang := pass_angle(snap.confirmed_second)
    pred_ang := pass_angle(snap.predicted_second)
    conf_x := cx + orbit_r * math.cos(conf_ang)
    conf_y := cy - orbit_r * math.sin(conf_ang)
    pred_x := cx + orbit_r * math.cos(pred_ang)
    pred_y := cy - orbit_r * math.sin(pred_ang)

    // Dashed predicted arc connecting last-confirmed to predicted during uncertainty
    if snap.is_uncertain && snap.predicted_second > snap.confirmed_second {
        steps :: 24
        for i := 0; i < steps; i += 2 {
            t0 := f32(i) / f32(steps)
            t1 := f32(min(i + 1, steps)) / f32(steps)
            a0 := conf_ang + (pred_ang - conf_ang) * t0
            a1 := conf_ang + (pred_ang - conf_ang) * t1
            set_col(r, COL_AMBER)
            sdl.RenderLine(r,
                cx + orbit_r * math.cos(a0), cy - orbit_r * math.sin(a0),
                cx + orbit_r * math.cos(a1), cy - orbit_r * math.sin(a1))
        }
    }

    // Solid filled diamond = LAST CONFIRMED
    draw_diamond_filled(r, conf_x, conf_y, 8, COL_GREEN)
    stroke_rect(r, conf_x - 11, conf_y - 11, 22, 22, COL_GREEN)
    conf_lbl_x := conf_x >= cx ? clamp(conf_x + 14, 26, 366) : clamp(conf_x - 112, 26, 366)
    draw_text(r, conf_lbl_x, clamp(conf_y - 4, 108, 386),
        fmt.tprintf("CONF T+%02d:%02d", snap.confirmed_second/60, snap.confirmed_second%60), COL_GREEN)

    // Hollow dashed circle + X crosshair = PREDICTED
    draw_circle(r, pred_x, pred_y, 10, COL_AMBER, true, 16)
    set_col(r, COL_AMBER)
    sdl.RenderLine(r, pred_x - 5, pred_y - 5, pred_x + 5, pred_y + 5)
    sdl.RenderLine(r, pred_x - 5, pred_y + 5, pred_x + 5, pred_y - 5)
    if snap.is_uncertain {
        draw_text(r, clamp(pred_x - 48, 26, 354), clamp(pred_y + 14, 108, 386),
            fmt.tprintf("PRED T+%02d:%02d ?", snap.predicted_second/60, snap.predicted_second%60), COL_AMBER)
    }

    // Text equivalent block (accessible without color or sight of orbit graphic)
    fill_rect(r, 26, 412, 444, 98, COL_BG)
    stroke_rect(r, 26, 412, 444, 98, snap.is_uncertain ? COL_AMBER : COL_BORDER)
    draw_text(r, 34, 420, fmt.tprintf("[SOLID]  (%.1f, %.1f) km  T+%02d:%02d  %d Wh",
        snap.confirmed_x, snap.confirmed_y, snap.confirmed_second/60, snap.confirmed_second%60, snap.pass.charge), COL_GREEN)
    draw_text(r, 34, 436, fmt.tprintf("[DASHED] (%.1f, %.1f) km  T+%02d:%02d  %v",
        snap.predicted_x, snap.predicted_y, snap.predicted_second/60, snap.predicted_second%60, snap.pass.phase), COL_AMBER)
    draw_text(r, 34, 456, snap.is_uncertain ? "UNCERTAINTY: UNCONFIRMED TELEMETRY" : "TELEMETRY STATUS: CONFIRMED",
        snap.is_uncertain ? COL_AMBER : COL_CYAN)
    draw_wrapped_text(r, 34, 474, snap.uncertainty_note, COL_TEXT, 52, 15.0)

    // 3. Top-Right Pane: Unified Timeline (Contact, Acquisition, Energy, Download) + Controls
    draw_panel(r, 496, 56, 768, 376, "UNIFIED PASS TIMELINE (0..360 s)  /  PREVIEW, TRANSMIT & RECOVER")
    tl_x :: f32(604)
    tl_w :: f32(640)
    sec_to_x :: proc(s: f32) -> f32 {
        return tl_x + clamp(s, 0.0, 360.0) * (tl_w / 360.0)
    }

    // Time axis header
    for mark in ([]int{0, 60, 87, 90, 180, 330, 332, 360}) {
        mx := sec_to_x(f32(mark))
        set_col(r, mark == 87 ? COL_AMBER : COL_BORDER)
        sdl.RenderLine(r, mx, 96, mx, 252)
        if mark != 90 && mark != 332 {
            draw_text(r, mx - 10, 86, fmt.tprintf("%ds", mark), mark == 87 ? COL_AMBER : COL_DIM)
        }
    }

    // Track 1: CONTACT
    draw_text(r, 508, 110, "CONTACT", COL_TEXT)
    fill_rect(r, sec_to_x(0), 104, sec_to_x(90) - sec_to_x(0), 22, Color{34, 88, 66, 255})
    stroke_rect(r, sec_to_x(0), 104, sec_to_x(90) - sec_to_x(0), 22, COL_GREEN)
    draw_hatched_rect(r, sec_to_x(90), 104, sec_to_x(330) - sec_to_x(90), 22, COL_BLACKOUT, Color{130, 92, 134, 255})
    draw_text(r, sec_to_x(165), 111, "RADIO BLACKOUT 90-330s", COL_TEXT)
    fill_rect(r, sec_to_x(330), 104, sec_to_x(360) - sec_to_x(330), 22, Color{34, 88, 66, 255})
    stroke_rect(r, sec_to_x(330), 104, sec_to_x(360) - sec_to_x(330), 22, COL_GREEN)
    // Cutoff tick at 87s
    set_col(r, COL_AMBER)
    sdl.RenderLine(r, sec_to_x(87), 100, sec_to_x(87), 130)

    // Track 2: ACQUISITION & UPLINK
    draw_text(r, 508, 148, "ACQUIRE", COL_TEXT)
    fill_rect(r, tl_x, 142, tl_w, 22, COL_BG)
    stroke_rect(r, tl_x, 142, tl_w, 22, COL_BORDER)
    sx := sec_to_x(f32(st.send_second))
    ax := sec_to_x(f32(min(360, st.send_second + sim.UPLINK_DELAY)))
    fill_rect(r, sx - 2, 144, max(4.0, ax - sx + 2), 18, fc.result == .Viable ? COL_CYAN : COL_RED)
    uplink_lbl: string
    if fc.result == .Viable {
        uplink_lbl = fc.ack_pending ? "UPLINK (ACK HELD)" : "UPLINK + ACK"
    } else if fc.result == .Missed {
        uplink_lbl = "MISSES 90s!"
    } else {
        uplink_lbl = "RESERVE REFUSED!"
    }
    draw_text(r, clamp(sx + 6, tl_x + 4, tl_x + tl_w - 110), 149, uplink_lbl, fc.result == .Viable ? COL_CYAN : COL_RED)
    // Acquisition diamond at 180 s (filled only after header confirms it)
    cap_x := sec_to_x(180)
    if snap.pass.phase == .Receiving || snap.pass.phase == .Delivered {
        draw_diamond_filled(r, cap_x, 153, 8, COL_GREEN)
        draw_text(r, cap_x + 12, 149, "180s CONFIRMED", COL_GREEN)
    } else if fc.result == .Viable {
        draw_circle(r, cap_x, 153, 7, COL_AMBER, true, 12)
        draw_text(r, cap_x + 12, 149, "180s PLANNED", COL_AMBER)
    }

    // Track 3: ENERGY (Wh)
    draw_text(r, 508, 186, "ENERGY", COL_TEXT)
    fill_rect(r, tl_x, 178, tl_w, 28, COL_BG)
    stroke_rect(r, tl_x, 178, tl_w, 28, COL_BORDER)
    // 20 Wh protected reserve threshold bar
    res_x := tl_x + tl_w * (f32(sim.RESERVE_CHARGE) / f32(sim.INITIAL_CHARGE))
    draw_hatched_rect(r, tl_x, 179, res_x - tl_x, 26, Color{64, 28, 30, 255}, COL_RED)
    // Projected charge fill (dashed outline) vs Confirmed charge fill (solid)
    proj_w := tl_w * (f32(fc.projected_charge) / f32(sim.INITIAL_CHARGE))
    conf_w := tl_w * (f32(snap.pass.charge) / f32(sim.INITIAL_CHARGE))
    fill_rect(r, tl_x, 182, proj_w, 10, fc.result == .Reserve ? COL_RED : COL_AMBER)
    fill_rect(r, tl_x, 194, conf_w, 9, COL_GREEN)
    draw_text(r, tl_x + 6, 183, fmt.tprintf("PROJ %dWh", fc.projected_charge), COL_BG)
    draw_text(r, tl_x + 196, 194, fmt.tprintf("CONFIRMED %dWh (20Wh RESERVE)", snap.pass.charge), COL_TEXT)

    // Track 4: DOWNLINK (MiB)
    draw_text(r, 508, 224, "DOWNLINK", COL_TEXT)
    fill_rect(r, tl_x, 218, tl_w, 22, COL_BG)
    stroke_rect(r, tl_x, 218, tl_w, 22, COL_BORDER)
    if fc.result == .Viable {
        hx := sec_to_x(f32(fc.header))
        ex := sec_to_x(f32(fc.complete))
        stroke_rect(r, hx, 220, max(12.0, ex - hx), 18, COL_CYAN)
        if snap.pass.received > 0 && snap.pass.size > 0 {
            rw := max(4.0, (ex - hx) * (f32(snap.pass.received) / f32(snap.pass.size)))
            fill_rect(r, hx, 220, rw, 18, COL_GREEN)
        }
        draw_text(r, sec_to_x(132), 225, fmt.tprintf("HEADER 332s -> COMPLETE %ds (%d/%d MiB)", fc.complete, snap.pass.received, snap.pass.size), COL_CYAN)
    } else {
        draw_text(r, sec_to_x(190), 225, "NO DOWNLOAD PROMISED", COL_RED)
    }

    // Playhead vertical line
    ph_x := sec_to_x(f32(snap.pass_second))
    set_col(r, COL_TEXT)
    sdl.RenderLine(r, ph_x, 96, ph_x, 246)
    draw_diamond_filled(r, ph_x, 96, 4, COL_TEXT)

    // Send second readout between -1 and +1 buttons
    fill_rect(r, 602, 308, 86, 26, COL_BG)
    stroke_rect(r, 602, 308, 86, 26, COL_BORDER_HI)
    draw_text(r, 610, 317, fmt.tprintf("SEND %3ds", st.send_second), COL_TEXT)
    if st.mode == .Live {
        draw_text(r, 1054, 317, "LIVE: NO FAST-FWD", COL_AMBER)
    }

    // Live Preview Forecast Box
    fill_rect(r, 510, 342, 740, 80, COL_BG)
    stroke_rect(r, 510, 342, 740, 80, fc.result == .Viable ? COL_CYAN : COL_RED)
    draw_text(r, 520, 350, fmt.tprintf("FORECAST [%v @ %d s]: %v   |   Projected %d Wh (Reserve 20 Wh)",
        fc.sensor, fc.sent, fc.result, fc.projected_charge), fc.result == .Viable ? COL_CYAN : COL_RED)
    switch fc.result {
    case .Viable:
        ack_str: string
        if fc.ack_pending {
            ack_str = fmt.tprintf("Uplink arrives %d s. Ack pending until reacquisition. Capture planned 180 s.", fc.arrival)
        } else {
            ack_str = fmt.tprintf("Uplink arrives %d s. Expected ack %d s. Capture planned 180 s.", fc.arrival, fc.ack)
        }
        draw_text(r, 520, 368, ack_str, COL_TEXT)
        draw_text(r, 520, 386, fmt.tprintf("Expected return: header %d s, complete %d s (%d MiB). Forecast only.", fc.header, fc.complete, fc.size), COL_DIM)
    case .Missed:
        draw_text(r, 520, 368, fmt.tprintf("Arrival %d s misses 90 s blackout. Latest valid send %d s. No charge spent.", fc.arrival, fc.latest_send), COL_AMBER)
        draw_text(r, 520, 386, "Recovery: click RECOVER [R] or pull send back to 87 s.", COL_TEXT)
    case .Reserve:
        draw_text(r, 520, 368, fmt.tprintf("Would leave %d Wh, %d Wh below 20 Wh reserve. Refuse before sending.", fc.would_leave, fc.reserve_deficit), COL_AMBER)
        draw_text(r, 520, 386, "Recovery: click RECOVER [R] to choose Camera (32 Wh) or Radio (12 Wh).", COL_TEXT)
    }
    draw_text(r, 520, 404, st.status_note, COL_GREEN)

    // 4. Bottom-Left Pane: Morning Report & Journal
    draw_panel(r, 16, 532, 464, 252, "MORNING REPORT  /  ONE FINDING & ONE NEXT ACTION")
    draw_text(r, 28, 566, mr.headline, COL_AMBER)
    draw_text(r, 28, 588, "FINDING:", COL_CYAN)
    draw_wrapped_text(r, 28, 602, mr.finding, COL_TEXT, 54, 14.0)
    draw_text(r, 28, 638, "NEXT ACTION:", COL_GREEN)
    draw_wrapped_text(r, 28, 652, mr.next_action, COL_TEXT, 54, 14.0)

    // Mini Journal list
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, 26, 688, 470, 688)
    draw_text(r, 28, 696, "DELIVERED LOG (CONFIRMED ONLY):", COL_DIM)
    if st.mode == .Live && st.has_live_flight && len(st.live_record.journal) > 0 {
        start_idx := max(0, len(st.live_record.journal) - 4)
        for j := start_idx; j < len(st.live_record.journal); j += 1 {
            e := st.live_record.journal[j]
            row_y := f32(714 + (j - start_idx) * 16)
            draw_text(r, 28, row_y, fmt.tprintf("Orb %d %-6v %2dMiB %2dWh [%s]", e.orbit, e.sensor, e.size_mib, e.charge_after, e.finding_code), COL_TEXT)
        }
    } else {
        y_log := f32(716)
        if snap.camera_strips == 12 {
            draw_text(r, 28, y_log, "[CONFIRMED] Frame 43  Camera  12 MiB  36 Wh", COL_GREEN)
            y_log += 18
        }
        if snap.radio_segments == 4 {
            draw_text(r, 28, y_log, "[CONFIRMED] Channel 7 Radio    4 MiB  56 Wh", COL_GREEN)
            y_log += 18
        }
        if snap.camera_strips < 12 && snap.radio_segments < 4 {
            draw_text(r, 28, y_log, "(No completed packets in log yet.)", COL_DIM)
        }
    }

    // 5. Bottom-Right Pane: Strip-by-Strip Image Reveal + Pulse Alignment & North Notch Atlas
    draw_panel(r, 496, 442, 768, 342, "EVIDENCE STRIPS & PULSE ALIGNMENT  /  VESPER ATLAS (NORTH NOTCH)")

    // Frame 43 image box (12 strips, each 12 px tall = 144 px high, 432 px wide)
    img_x :: f32(510)
    img_y :: f32(476)
    img_w :: f32(432)
    strip_h :: f32(12)
    draw_text(r, img_x, img_y - 12, fmt.tprintf("FRAME 43 CAMERA STRIPS: %d / 12", snap.camera_strips), COL_CYAN)
    for s in 0..<12 {
        sy := img_y + f32(s) * strip_h
        if s < snap.camera_strips {
            // Sky gradient & stars in upper strips, North Notch ridge silhouette in strips 6..11, bright glint in strip 4!
            sky := Color{u8(16 + s * 2), u8(22 + s * 2), u8(34 + s * 3), 255}
            fill_rect(r, img_x, sy, img_w, strip_h, sky)
            if s == 2 {
                fill_rect(r, img_x + 70, sy + 4, 3, 3, COL_DIM)
                fill_rect(r, img_x + 350, sy + 5, 3, 3, COL_DIM)
            }
            if s == 4 || s == 5 {
                // Bright glint directly above North Notch peak (x = img_x + 216)
                gx := img_x + 216
                fill_rect(r, gx - 5, sy + 2, 10, 8, COL_AMBER)
                if s == 4 {
                    set_col(r, COL_TEXT)
                    sdl.RenderLine(r, gx - 14, sy + 6, gx + 14, sy + 6)
                    sdl.RenderLine(r, gx, sy - 2, gx, sy + 12)
                }
            }
            if s >= 6 {
                // Crisp mountain ridge silhouette with dramatic North Notch V-cleft centered at img_x + 216
                depth := f32(s - 6)
                ridge_l_start := img_x + max(0.0, 96.0 - depth * 22.0)
                notch_left    := img_x + 178.0 + depth * 8.0
                notch_rgt     := img_x + 254.0 - depth * 8.0
                ridge_r_end   := img_x + min(img_w, 336.0 + depth * 22.0)
                ridge_col := Color{u8(62 + s * 2), u8(74 + s * 2), u8(90 + s * 2), 255}
                if notch_left > ridge_l_start {
                    fill_rect(r, ridge_l_start, sy, notch_left - ridge_l_start, strip_h, ridge_col)
                }
                if ridge_r_end > notch_rgt {
                    fill_rect(r, notch_rgt, sy, ridge_r_end - notch_rgt, strip_h, ridge_col)
                }
                if s >= 10 {
                    fill_rect(r, img_x, sy, img_w, strip_h, Color{48, 58, 72, 255})
                }
            }
        } else {
            fill_rect(r, img_x, sy, img_w, strip_h, COL_BG)
            draw_dashed_line(r, img_x + 8, sy + 6, img_x + img_w - 8, sy + 6, COL_BORDER, 10.0)
        }
    }
    stroke_rect(r, img_x, img_y, img_w, 12 * strip_h, COL_BORDER_HI)
    if snap.camera_strips >= 5 {
        draw_dashed_line(r, img_x + 216, img_y, img_x + 216, img_y + 12*strip_h + 94, COL_AMBER, 4.0)
    }

    // Channel 7 Pulse Trace below Frame 43 (4 segments, aligned horizontally by pulse_align_offset)
    tr_y :: f32(638)
    tr_h :: f32(82)
    draw_text(r, img_x, tr_y - 12, fmt.tprintf("CH 7 RADIO TRACE: %d/4 SEGMENTS (17s PULSE)  OFF %+d", snap.radio_segments, st.pulse_align_offset), COL_GREEN)
    fill_rect(r, img_x, tr_y, img_w, tr_h, COL_BG)
    stroke_rect(r, img_x, tr_y, img_w, tr_h, COL_BORDER_HI)
    seg_w := img_w / 4.0
    mid_y := tr_y + tr_h - 18
    for seg in 0..<4 {
        sx0 := img_x + f32(seg) * seg_w
        if seg >= snap.radio_segments {
            draw_hatched_rect(r, sx0 + 2, tr_y + 2, seg_w - 4, tr_h - 4, COL_BG, COL_BORDER)
        }
    }
    if snap.radio_segments > 0 {
        rev_end := img_x + f32(snap.radio_segments) * seg_w
        set_col(r, COL_GREEN)
        sdl.RenderLine(r, img_x + 2, mid_y, rev_end - 2, mid_y)
        // Repeating 17 s pulses shifted by pulse_align_offset * 10 px; offset 0 aligns center peak at img_x + 216!
        for p_idx in -2..=2 {
            px := img_x + 216.0 + f32(p_idx) * 108.0 + f32(st.pulse_align_offset) * 10.0
            if px >= img_x + 10.0 && px <= rev_end - 10.0 {
                set_col(r, COL_GREEN)
                sdl.RenderLine(r, px - 8, mid_y, px, tr_y + 16)
                sdl.RenderLine(r, px, tr_y + 16, px + 8, mid_y)
                sdl.RenderLine(r, px - 1, mid_y, px - 1, tr_y + 18)
                sdl.RenderLine(r, px + 1, mid_y, px + 1, tr_y + 18)
                draw_diamond_filled(r, px, tr_y + 16, 4, COL_AMBER)
                draw_text(r, px - 12, tr_y + 4, "17s", COL_AMBER)
            }
        }
    }

    // Mini Vesper Atlas Card (right side of evidence pane)
    at_x :: f32(958)
    at_y :: f32(476)
    at_w :: f32(290)
    at_h :: f32(244)
    fill_rect(r, at_x, at_y, at_w, at_h, COL_BG)
    stroke_rect(r, at_x, at_y, at_w, at_h, st.north_notch_marked ? COL_GREEN : COL_BORDER)
    draw_text(r, at_x + 10, at_y + 10, "VESPER SURVEY ATLAS", COL_TEXT)
    // Simple latitude/longitude grid
    for gx := at_x + 24; gx < at_x + at_w - 16; gx += 48 {
        set_col(r, Color{34, 42, 54, 255})
        sdl.RenderLine(r, gx, at_y + 30, gx, at_y + 188)
    }
    for gy := at_y + 36; gy < at_y + 188; gy += 36 {
        set_col(r, Color{34, 42, 54, 255})
        sdl.RenderLine(r, at_x + 14, gy, at_x + at_w - 14, gy)
    }
    // North Notch pin
    pin_x := at_x + 145
    pin_y := at_y + 92
    if st.north_notch_marked {
        draw_diamond_filled(r, pin_x, pin_y, 9, COL_GREEN)
        draw_circle(r, pin_x, pin_y, 18, COL_GREEN, false, 24)
        draw_text(r, at_x + 20, at_y + 198, "[X] NORTH NOTCH VERIFIED", COL_GREEN)
        draw_text(r, at_x + 20, at_y + 216, "Glint + 17s beacon locked", COL_TEXT)
    } else {
        draw_circle(r, pin_x, pin_y, 12, COL_DIM, true, 16)
        draw_text(r, at_x + 20, at_y + 198, "[ ] NORTH NOTCH UNMARKED", COL_DIM)
        draw_text(r, at_x + 20, at_y + 216, "Align strips & pulse -> [M]", COL_AMBER)
    }

    // Offset badge between alignment buttons
    fill_rect(r, 630, 742, 112, 28, COL_BG)
    stroke_rect(r, 630, 742, 112, 28, math.abs(st.pulse_align_offset) <= 1 ? COL_GREEN : COL_BORDER)
    draw_text(r, 642, 752, fmt.tprintf("ALIGN: %+d", st.pulse_align_offset),
        math.abs(st.pulse_align_offset) <= 1 ? COL_GREEN : COL_TEXT)

    // Render all interactive buttons
    for b in buttons^ {
        draw_button(r, b)
    }
}

handle_button :: proc(id: string, st: ^sim.Desk_State, now_unix: i64) {
    switch id {
    case "mode_rehearsal": st.mode = .Rehearsal
    case "mode_live":      st.mode = .Live
    case "ins_camera":     st.selected_sensor = .Camera
    case "ins_radio":      st.selected_sensor = .Radio
    case "ins_burst":      st.selected_sensor = .Burst
    case "send_m5":        sim.desk_set_send_second(st, st.send_second - 5)
    case "send_m1":        sim.desk_set_send_second(st, st.send_second - 1)
    case "send_p1":        sim.desk_set_send_second(st, st.send_second + 1)
    case "send_p5":        sim.desk_set_send_second(st, st.send_second + 5)
    case "preset_60":      sim.desk_set_send_second(st, 60)
    case "preset_85":      sim.desk_set_send_second(st, 85)
    case "preset_86":      sim.desk_set_send_second(st, 86)
    case "preset_87":      sim.desk_set_send_second(st, 87)
    case "preset_88":      sim.desk_set_send_second(st, 88)
    case "transmit":       _ = sim.desk_transmit(st, now_unix)
    case "recover":        _ = sim.desk_recover_order(st)
    case "spd_0":          _ = sim.desk_set_speed(st, 0)
    case "spd_1":          _ = sim.desk_set_speed(st, 1)
    case "spd_5":          _ = sim.desk_set_speed(st, 5)
    case "spd_20":         _ = sim.desk_set_speed(st, 20)
    case "align_left":     sim.desk_shift_alignment(st, -1)
    case "align_right":    sim.desk_shift_alignment(st, 1)
    case "mark_atlas":     _, _ = sim.desk_try_mark_north_notch(st, now_unix)
    }
}

// Offscreen software-rendered snapshot generator for automated visual verification.
run_snapshots :: proc(out_dir: string) -> bool {
    _ = os.make_directory(out_dir)
    surf := sdl.CreateSurface(WIN_W, WIN_H, .RGBA32)
    if surf == nil {
        fmt.eprintln("CreateSurface failed:", sdl.GetError())
        return false
    }
    defer sdl.DestroySurface(surf)
    rend := sdl.CreateSoftwareRenderer(surf)
    if rend == nil {
        fmt.eprintln("CreateSoftwareRenderer failed:", sdl.GetError())
        return false
    }
    defer sdl.DestroyRenderer(rend)

    buttons := make([dynamic]Button)
    defer delete(buttons)

    save_frame :: proc(surf: ^sdl.Surface, path: string) -> bool {
        cs := strings.clone_to_cstring(path, context.temp_allocator)
        return sdl.SaveBMP(surf, cs)
    }

    st := sim.desk_init("nonexistent_snapshot.flight")
    defer sim.desk_destroy(&st)
    now := i64(1700000000)

    // Frame 1: Missed 88 s preview with recovery highlight
    st.selected_sensor = .Camera
    sim.desk_set_send_second(&st, 88)
    render_desk(rend, &st, now, &buttons)
    sdl.RenderPresent(rend)
    if !save_frame(surf, fmt.tprintf("%s/01_preview_missed_88s.bmp", out_dir)) { return false }

    // Frame 2: Mid-blackout uncertainty (T+180 s)
    sim.desk_set_send_second(&st, 60)
    _ = sim.desk_transmit(&st, now)
    st.rehearsal_time = 180.0
    render_desk(rend, &st, now, &buttons)
    sdl.RenderPresent(rend)
    if !save_frame(surf, fmt.tprintf("%s/02_blackout_uncertain_180s.bmp", out_dir)) { return false }

    // Frame 3: Strip-by-strip reveal during downlink (T+338 s -> 6/12 strips)
    st.rehearsal_time = 338.0
    render_desk(rend, &st, now, &buttons)
    sdl.RenderPresent(rend)
    if !save_frame(surf, fmt.tprintf("%s/03_receiving_strips_338s.bmp", out_dir)) { return false }

    // Frame 4: Both passes delivered, pulse aligned, North Notch marked on Atlas
    st.rehearsal_time = 344.0
    st.rehearsal_camera_done = true
    st.rehearsal_radio_done = true
    st.pulse_align_offset = 0
    _, _ = sim.desk_try_mark_north_notch(&st, now)
    render_desk(rend, &st, now, &buttons)
    sdl.RenderPresent(rend)
    if !save_frame(surf, fmt.tprintf("%s/04_aligned_north_notch.bmp", out_dir)) { return false }

    free_all(context.temp_allocator)
    return true
}

main :: proc() {
    if len(os.args) == 3 && os.args[1] == "--snapshot" {
        if !run_snapshots(os.args[2]) {
            os.exit(1)
        }
        fmt.println("Snapshots written to", os.args[2])
        return
    }

    if !sdl.Init(sdl.INIT_VIDEO) {
        fmt.eprintln("SDL_Init failed:", sdl.GetError())
        os.exit(1)
    }
    defer sdl.Quit()

    win: ^sdl.Window
    rend: ^sdl.Renderer
    if !sdl.CreateWindowAndRenderer("Telemetry / Wren-01 Flight Desk (P.O.S.)", WIN_W, WIN_H, {}, &win, &rend) {
        fmt.eprintln("CreateWindowAndRenderer failed:", sdl.GetError())
        os.exit(1)
    }
    defer sdl.DestroyRenderer(rend)
    defer sdl.DestroyWindow(win)

    st := sim.desk_init(sim.SAVE_FILE)
    defer sim.desk_destroy(&st)
    clk, ok_clk := sim.env_or_wall_clock()
    if !ok_clk { clk = sim.wall_clock() }

    buttons := make([dynamic]Button)
    defer delete(buttons)

    last_ticks := sdl.GetTicks()
    running := true
    for running {
        now_ticks := sdl.GetTicks()
        dt := f64(now_ticks - last_ticks) / 1000.0
        last_ticks = now_ticks
        now_unix := sim.read_clock(clk)

        ev: sdl.Event
        for sdl.PollEvent(&ev) {
            #partial switch ev.type {
            case .QUIT:
                running = false
            case .KEY_DOWN:
                switch ev.key.key {
                case sdl.K_ESCAPE: running = false
                case sdl.K_1:      st.selected_sensor = .Camera
                case sdl.K_2:      st.selected_sensor = .Radio
                case sdl.K_3:      st.selected_sensor = .Burst
                case sdl.K_LEFT:   sim.desk_set_send_second(&st, st.send_second - 1)
                case sdl.K_RIGHT:  sim.desk_set_send_second(&st, st.send_second + 1)
                case sdl.K_SPACE:  _ = sim.desk_transmit(&st, now_unix)
                case sdl.K_R:      _ = sim.desk_recover_order(&st)
                case sdl.K_A:      sim.desk_shift_alignment(&st, -1)
                case sdl.K_D:      sim.desk_shift_alignment(&st, 1)
                case sdl.K_M:      _, _ = sim.desk_try_mark_north_notch(&st, now_unix)
                case sdl.K_TAB:    st.mode = st.mode == .Rehearsal ? .Live : .Rehearsal
                case sdl.K_F:
                    if st.rehearsal_speed < 1.0 { _ = sim.desk_set_speed(&st, 1.0) }
                    else if st.rehearsal_speed < 5.0 { _ = sim.desk_set_speed(&st, 5.0) }
                    else if st.rehearsal_speed < 20.0 { _ = sim.desk_set_speed(&st, 20.0) }
                    else { _ = sim.desk_set_speed(&st, 1.0) }
                }
            case .MOUSE_BUTTON_DOWN:
                mx := ev.button.x
                my := ev.button.y
                for b in buttons {
                    if point_in_rect(mx, my, b.rect) {
                        handle_button(b.id, &st, now_unix)
                        break
                    }
                }
            }
        }

        sim.desk_step(&st, dt)
        render_desk(rend, &st, now_unix, &buttons)
        sdl.RenderPresent(rend)
        free_all(context.temp_allocator)
        sdl.Delay(16)
    }
}
