package desk

import "core:fmt"
import "core:math"
import "core:strings"
import sdl "vendor:sdl3"

WIN_W :: 1360
WIN_H :: 840

Color :: struct {
    r, g, b, a: u8,
}

// Austere archival aerospace monochrome palette (warm charcoal + paper ivory + surgical signal orange #E27D4C).
// Color is retained strictly where functionally necessary (predicted trajectory, playhead, critical alerts).
COL_BG        :: Color{10, 12, 13, 255}
COL_PANEL     :: Color{22, 25, 27, 255}
COL_PANEL_ALT :: Color{28, 32, 35, 255}
COL_HEADER    :: Color{16, 18, 20, 255}
COL_BORDER    :: Color{75, 80, 84, 255}
COL_BORDER_HI :: Color{124, 129, 133, 255}
COL_TEXT      :: Color{232, 230, 224, 255}
COL_DIM       :: Color{124, 129, 133, 255}
COL_AMBER     :: Color{226, 125, 76, 255}   // Surgical signal orange (#E27D4C)
COL_CYAN      :: Color{208, 209, 205, 255}  // Archival silver-ivory
COL_GREEN     :: Color{136, 181, 148, 255}  // Restrained muted sage (minimal functional use)
COL_RED       :: Color{216, 90, 74, 255}    // Critical alert coral-red
COL_PURPLE    :: Color{168, 171, 174, 255}  // Neutral mid-grey
COL_GRID      :: Color{46, 50, 54, 255}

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
    rc := sdl.FRect{x, y, w, h}
    sdl.RenderFillRect(r, &rc)
}

stroke_rect :: proc(r: ^sdl.Renderer, x, y, w, h: f32, col: Color) {
    set_col(r, col)
    rc := sdl.FRect{x, y, w, h}
    sdl.RenderRect(r, &rc)
}

draw_text :: proc(r: ^sdl.Renderer, x, y: f32, text: string, col: Color, scale: f32 = 1.0) {
    if len(text) == 0 || scale <= 0.0 || math.is_nan(scale) || math.is_inf(scale, 0) { return }
    set_col(r, col)
    prev_sx, prev_sy: f32 = 1.0, 1.0
    if scale != 1.0 {
        sdl.GetRenderScale(r, &prev_sx, &prev_sy)
        sdl.SetRenderScale(r, scale, scale)
    }
    cs := strings.clone_to_cstring(text, context.temp_allocator)
    sdl.RenderDebugText(r, x / scale, y / scale, cs)
    if scale != 1.0 {
        sdl.SetRenderScale(r, prev_sx, prev_sy)
    }
}

draw_wrapped :: proc(r: ^sdl.Renderer, x, y: f32, text: string, col: Color, max_chars: int, line_h: f32 = 14.0, max_lines := 4) {
    if max_chars <= 0 || max_lines <= 0 { return }
    rem := text
    cy := y
    lines := 0
    for len(rem) > 0 && lines < max_lines {
        if len(rem) <= max_chars {
            draw_text(r, x, cy, rem, col)
            return
        }
        cut := max_chars
        for cut > 0 && rem[cut] != ' ' { cut -= 1 }
        if cut == 0 { cut = max_chars }
        draw_text(r, x, cy, strings.trim_right_space(rem[:cut]), col)
        rem = strings.trim_left_space(rem[cut:])
        cy += line_h
        lines += 1
    }
}

draw_panel :: proc(r: ^sdl.Renderer, x, y, w, h: f32, title: string, accent := COL_BORDER) {
    _ = accent
    fill_rect(r, x, y, w, h, COL_PANEL)
    stroke_rect(r, x, y, w, h, COL_BORDER)
    fill_rect(r, x, y, w, 24, COL_HEADER)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, x, y + 24, x + w, y + 24)
    draw_text(r, x + 10, y + 8, title, COL_TEXT)
}

draw_circle :: proc(r: ^sdl.Renderer, cx, cy, rad: f32, col: Color, dashed := false, segs := 56) {
    if rad < 1.0 { return }
    set_col(r, col)
    for i in 0..<segs {
        if dashed && (i % 2 == 1) { continue }
        a0 := f32(i) * 2.0 * math.PI / f32(segs)
        a1 := f32(i + 1) * 2.0 * math.PI / f32(segs)
        sdl.RenderLine(r, cx + rad * math.cos(a0), cy + rad * math.sin(a0), cx + rad * math.cos(a1), cy + rad * math.sin(a1))
    }
}

draw_ellipse :: proc(r: ^sdl.Renderer, cx, cy, rx, ry: f32, col: Color, dashed := false, segs := 64) {
    set_col(r, col)
    for i in 0..<segs {
        if dashed && (i % 2 == 1) { continue }
        a0 := f32(i) * 2.0 * math.PI / f32(segs)
        a1 := f32(i + 1) * 2.0 * math.PI / f32(segs)
        sdl.RenderLine(r, cx + rx * math.cos(a0), cy + ry * math.sin(a0), cx + rx * math.cos(a1), cy + ry * math.sin(a1))
    }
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

// High-contrast monochrome sunlit/shadowed sphere (Voyager / Apollo archival aesthetic)
draw_shaded_sphere :: proc(r: ^sdl.Renderer, cx, cy, rad: f32) {
    if rad < 2.0 {
        draw_filled_circle(r, cx, cy, rad, COL_TEXT)
        return
    }
    ri := int(rad)
    for dy := -ri; dy <= ri; dy += 1 {
        fy := f32(dy)
        dx := math.sqrt(max(0.0, rad*rad - fy*fy))
        // 3 tonal vertical bands across horizontal scanline: lit limb -> mid regolith -> terminator shadow
        x0 := cx - dx
        x1 := cx + dx
        span := x1 - x0
        if span < 1.0 { continue }
        m1 := x0 + span * 0.42
        m2 := x0 + span * 0.70
        set_col(r, Color{196, 195, 190, 255})
        sdl.RenderLine(r, x0, cy + fy, m1, cy + fy)
        set_col(r, Color{118, 121, 122, 255})
        sdl.RenderLine(r, m1, cy + fy, m2, cy + fy)
        set_col(r, Color{24, 27, 29, 255})
        sdl.RenderLine(r, m2, cy + fy, x1, cy + fy)
    }
    // Subtle monochrome crater rings on the lit hemisphere
    if rad >= 18.0 {
        draw_circle(r, cx - rad * 0.28, cy - rad * 0.14, rad * 0.18, Color{72, 76, 78, 255}, false, 20)
        draw_circle(r, cx - rad * 0.08, cy + rad * 0.24, rad * 0.24, Color{58, 62, 64, 255}, false, 24)
        draw_circle(r, cx - rad * 0.42, cy + rad * 0.16, rad * 0.12, Color{88, 92, 94, 255}, false, 16)
    }
    draw_circle(r, cx, cy, rad, Color{150, 152, 148, 255}, false, 64)
}

draw_diamond :: proc(r: ^sdl.Renderer, cx, cy, rad: f32, col: Color, filled := true) {
    set_col(r, col)
    if filled {
        ri := int(rad)
        for dy := -ri; dy <= ri; dy += 1 {
            span := rad - math.abs(f32(dy))
            sdl.RenderLine(r, cx - span, cy + f32(dy), cx + span, cy + f32(dy))
        }
    } else {
        sdl.RenderLine(r, cx, cy - rad, cx + rad, cy)
        sdl.RenderLine(r, cx + rad, cy, cx, cy + rad)
        sdl.RenderLine(r, cx, cy + rad, cx - rad, cy)
        sdl.RenderLine(r, cx - rad, cy, cx, cy - rad)
    }
}

draw_bar :: proc(r: ^sdl.Renderer, x, y, w, h, frac: f32, fill_col: Color, label: string) {
    fill_rect(r, x, y, w, h, COL_BG)
    stroke_rect(r, x, y, w, h, COL_BORDER)
    fw := clamp(frac, 0.0, 1.0) * (w - 2)
    if fw > 1 {
        bar_c := Color{u8(int(fill_col.r) / 3), u8(int(fill_col.g) / 3), u8(int(fill_col.b) / 3), 255}
        fill_rect(r, x + 1, y + 1, fw, h - 2, bar_c)
    }
    draw_text(r, x + 6, y + (h - 8) * 0.5, label, COL_TEXT)
}

add_btn :: proc(btns: ^[dynamic]Button, x, y, w, h: f32, label, id: string, active := false, accent := COL_BORDER) {
    append(btns, Button{rect = {x, y, w, h}, label = label, active = active, accent = accent, id = id})
}

draw_button :: proc(r: ^sdl.Renderer, b: Button) {
    // Reference monochrome style: active / CTA buttons are inverted warm ivory; inactive are crisp dark bordered
    bg := b.active ? COL_TEXT : COL_PANEL
    fg := b.active ? COL_BG : COL_TEXT
    bdr := b.active ? COL_TEXT : COL_BORDER
    fill_rect(r, b.rect.x, b.rect.y, b.rect.w, b.rect.h, bg)
    stroke_rect(r, b.rect.x, b.rect.y, b.rect.w, b.rect.h, bdr)
    tx := b.rect.x + max(5.0, (b.rect.w - f32(len(b.label)) * 8.0) * 0.5)
    ty := b.rect.y + (b.rect.h - 8.0) * 0.5
    draw_text(r, tx, ty, b.label, fg)
}

point_in_rect :: proc(x, y: f32, rc: sdl.FRect) -> bool {
    return x >= rc.x && x <= rc.x + rc.w && y >= rc.y && y <= rc.y + rc.h
}

fmt_money :: proc(usd: i64, allocator := context.temp_allocator) -> string {
    if usd >= 1_000_000 || usd <= -1_000_000 {
        return fmt.aprintf("$%.2fM", f64(usd) / 1_000_000.0, allocator = allocator)
    }
    if usd >= 1_000 || usd <= -1_000 {
        return fmt.aprintf("$%.1fk", f64(usd) / 1_000.0, allocator = allocator)
    }
    return fmt.aprintf("$%d", usd, allocator = allocator)
}
