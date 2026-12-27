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

// Wonderfully outdated, restricted-access aerospace workstation palette (phosphor amber/cyan/green on deep slate).
// Every status is also dual-encoded with distinct shapes, brackets, and text for full colorblind accessibility.
COL_BG        :: Color{11, 15, 20, 255}
COL_PANEL     :: Color{17, 23, 30, 255}
COL_PANEL_ALT :: Color{24, 32, 42, 255}
COL_HEADER    :: Color{15, 20, 27, 255}
COL_BORDER    :: Color{62, 82, 102, 255}
COL_BORDER_HI :: Color{122, 168, 206, 255}
COL_TEXT      :: Color{226, 236, 244, 255}
COL_DIM       :: Color{134, 154, 174, 255}
COL_AMBER     :: Color{244, 188, 68, 255}
COL_CYAN      :: Color{92, 214, 232, 255}
COL_GREEN     :: Color{102, 226, 148, 255}
COL_RED       :: Color{240, 104, 98, 255}
COL_PURPLE    :: Color{186, 142, 236, 255}
COL_GRID      :: Color{28, 38, 49, 255}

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
    fill_rect(r, x, y, w, h, COL_PANEL)
    stroke_rect(r, x, y, w, h, accent)
    fill_rect(r, x, y, w, 24, COL_PANEL_ALT)
    set_col(r, accent)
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
        fill_rect(r, x + 1, y + 1, fw, h - 2, fill_col)
    }
    draw_text(r, x + 6, y + (h - 8) * 0.5, label, COL_TEXT)
}

add_btn :: proc(btns: ^[dynamic]Button, x, y, w, h: f32, label, id: string, active := false, accent := COL_CYAN) {
    append(btns, Button{rect = {x, y, w, h}, label = label, active = active, accent = accent, id = id})
}

draw_button :: proc(r: ^sdl.Renderer, b: Button) {
    bg := b.active ? b.accent : COL_PANEL_ALT
    fg := b.active ? COL_BG : COL_TEXT
    fill_rect(r, b.rect.x, b.rect.y, b.rect.w, b.rect.h, bg)
    stroke_rect(r, b.rect.x, b.rect.y, b.rect.w, b.rect.h, b.active ? COL_TEXT : b.accent)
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
