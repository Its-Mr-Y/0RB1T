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

Desk_Theme :: enum {
    Dark,
    Light,
    Paper,
}

Accent_Preset :: struct {
    name: string,
    hex:  string,
    col:  Color,
}

ACCENT_PRESETS := [8]Accent_Preset{
    {"Signal Orange",    "#E27D4C", Color{226, 125, 76, 255}},
    {"Apollo Vermilion", "#E05532", Color{224, 85, 50, 255}},
    {"Solar Amber",      "#E5A43B", Color{229, 164, 59, 255}},
    {"Phosphor Mint",    "#4ECB90", Color{78, 203, 144, 255}},
    {"Orbital Cyan",     "#3CB4D8", Color{60, 180, 216, 255}},
    {"Telemetry Cobalt", "#5C8CF5", Color{92, 140, 245, 255}},
    {"Ion Violet",       "#A67DF2", Color{166, 125, 242, 255}},
    {"Pulsar Rose",      "#E66D98", Color{230, 109, 152, 255}},
}

// Live Style 04 theme palette (Dark Signature 04A / Light Hybrid 04B / Daylight Blueprint Paper 04C + Custom Accent)
CUR_THEME: Desk_Theme = .Dark
CUR_ACCENT_IDX: int   = 0

COL_BG        := Color{10, 12, 13, 255}
COL_VP_BG     := Color{10, 12, 13, 255}
COL_PANEL     := Color{22, 25, 27, 255}
COL_PANEL_ALT := Color{28, 32, 35, 255}
COL_HEADER    := Color{16, 18, 20, 255}
COL_BORDER    := Color{75, 80, 84, 255}
COL_BORDER_HI := Color{124, 129, 133, 255}
COL_TEXT      := Color{232, 230, 224, 255}
COL_VP_TEXT   := Color{232, 230, 224, 255}
COL_DIM       := Color{124, 129, 133, 255}
COL_VP_DIM    := Color{138, 144, 149, 255}
COL_AMBER     := Color{226, 125, 76, 255}   // Active Highlight Accent Color
COL_ACCENT_INK:= Color{17, 19, 21, 255}
COL_CYAN      := Color{208, 209, 205, 255}
COL_GREEN     := Color{136, 181, 148, 255}
COL_RED       := Color{216, 90, 74, 255}
COL_PURPLE    := Color{168, 171, 174, 255}
COL_GRID      := Color{46, 50, 54, 255}
COL_VP_GRID   := Color{46, 50, 54, 255}
COL_REAL_SAT  := Color{60, 180, 216, 255}
COL_REAL_NEO  := Color{229, 164, 59, 255}
COL_REAL_L2   := Color{184, 146, 255, 255}

theme_label :: proc(t: Desk_Theme) -> string {
    switch t {
    case .Dark:  return "DARK"
    case .Light: return "LIGHT"
    case .Paper: return "PAPER"
    }
    return "DARK"
}

apply_desk_theme :: proc(t: Desk_Theme, accent_idx: int) {
    CUR_THEME = t
    CUR_ACCENT_IDX = ((accent_idx % len(ACCENT_PRESETS)) + len(ACCENT_PRESETS)) % len(ACCENT_PRESETS)
    acc := ACCENT_PRESETS[CUR_ACCENT_IDX].col
    COL_AMBER = acc
    lum := (0.299 * f64(acc.r) + 0.587 * f64(acc.g) + 0.114 * f64(acc.b)) / 255.0
    COL_ACCENT_INK = lum > 0.52 ? Color{17, 19, 21, 255} : Color{250, 249, 245, 255}

    switch t {
    case .Dark:
        COL_BG        = Color{10, 12, 13, 255}
        COL_VP_BG     = Color{10, 12, 13, 255}
        COL_PANEL     = Color{22, 25, 27, 255}
        COL_PANEL_ALT = Color{28, 32, 35, 255}
        COL_HEADER    = Color{16, 18, 20, 255}
        COL_BORDER    = Color{75, 80, 84, 255}
        COL_BORDER_HI = Color{124, 129, 133, 255}
        COL_TEXT      = Color{232, 230, 224, 255}
        COL_VP_TEXT   = Color{232, 230, 224, 255}
        COL_DIM       = Color{124, 129, 133, 255}
        COL_VP_DIM    = Color{138, 144, 149, 255}
        COL_CYAN      = Color{208, 209, 205, 255}
        COL_GREEN     = Color{136, 181, 148, 255}
        COL_RED       = Color{216, 90, 74, 255}
        COL_PURPLE    = Color{168, 171, 174, 255}
        COL_GRID      = Color{46, 50, 54, 255}
        COL_VP_GRID   = Color{46, 50, 54, 255}
        COL_REAL_SAT  = Color{60, 180, 216, 255}
        COL_REAL_NEO  = Color{229, 164, 59, 255}
        COL_REAL_L2   = Color{184, 146, 255, 255}
    case .Light:
        // Style 04B Archival Light Hybrid: crisp parchment chrome + deep-space dark 3D viewport!
        COL_BG        = Color{235, 232, 224, 255}
        COL_VP_BG     = Color{11, 13, 16, 255}
        COL_PANEL     = Color{251, 250, 247, 255}
        COL_PANEL_ALT = Color{239, 236, 227, 255}
        COL_HEADER    = Color{244, 242, 236, 255}
        COL_BORDER    = Color{196, 191, 178, 255}
        COL_BORDER_HI = Color{138, 134, 124, 255}
        COL_TEXT      = Color{20, 22, 24, 255}
        COL_VP_TEXT   = Color{232, 230, 224, 255}
        COL_DIM       = Color{100, 108, 115, 255}
        COL_VP_DIM    = Color{154, 160, 166, 255}
        COL_CYAN      = Color{48, 56, 64, 255}
        COL_GREEN     = Color{45, 122, 83, 255}
        COL_RED       = Color{201, 64, 53, 255}
        COL_PURPLE    = Color{96, 102, 108, 255}
        COL_GRID      = Color{210, 206, 195, 255}
        COL_VP_GRID   = Color{52, 58, 64, 255}
        COL_REAL_SAT  = Color{60, 180, 216, 255}
        COL_REAL_NEO  = Color{229, 164, 59, 255}
        COL_REAL_L2   = Color{184, 146, 255, 255}
    case .Paper:
        // Style 04C Daylight Blueprint Paper: warm archival paper throughout including 3D viewport!
        COL_BG        = Color{236, 233, 224, 255}
        COL_VP_BG     = Color{246, 244, 238, 255}
        COL_PANEL     = Color{251, 250, 246, 255}
        COL_PANEL_ALT = Color{239, 236, 226, 255}
        COL_HEADER    = Color{246, 244, 238, 255}
        COL_BORDER    = Color{192, 188, 176, 255}
        COL_BORDER_HI = Color{130, 126, 116, 255}
        COL_TEXT      = Color{20, 22, 24, 255}
        COL_VP_TEXT   = Color{20, 22, 24, 255}
        COL_DIM       = Color{102, 110, 117, 255}
        COL_VP_DIM    = Color{105, 112, 118, 255}
        COL_CYAN      = Color{40, 48, 56, 255}
        COL_GREEN     = Color{36, 110, 72, 255}
        COL_RED       = Color{201, 64, 53, 255}
        COL_PURPLE    = Color{96, 102, 108, 255}
        COL_GRID      = Color{206, 202, 190, 255}
        COL_VP_GRID   = Color{206, 202, 190, 255}
        COL_REAL_SAT  = Color{15, 110, 140, 255}
        COL_REAL_NEO  = Color{158, 98, 20, 255}
        COL_REAL_L2   = Color{106, 63, 181, 255}
    }
}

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
    clean := text
    if strings.contains(clean, "\u2014") || strings.contains(clean, "\u2013") || strings.contains(clean, "\u00b7") || strings.contains(clean, "\u00b0") {
        b: strings.Builder
        strings.builder_init(&b, context.temp_allocator)
        for ch in clean {
            switch ch {
            case '\u2014', '\u2013': strings.write_byte(&b, '-')
            case '\u00b7':           strings.write_byte(&b, '.')
            case '\u00b0':           strings.write_string(&b, "deg")
            case:
                if ch >= 32 && ch <= 126 { strings.write_byte(&b, u8(ch)) } else { strings.write_byte(&b, ' ') }
            }
        }
        clean = strings.to_string(b)
    }
    cs := strings.clone_to_cstring(clean, context.temp_allocator)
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

draw_panel :: proc(r: ^sdl.Renderer, x, y, w, h: f32, title: string, accent := Color{}) {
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

// High-contrast monochrome sunlit/shadowed sphere (adapts cleanly to Dark / Light / Blueprint Paper!)
draw_shaded_sphere :: proc(r: ^sdl.Renderer, cx, cy, rad: f32) {
    if rad < 2.0 {
        draw_filled_circle(r, cx, cy, rad, COL_VP_TEXT)
        return
    }
    if CUR_THEME == .Paper {
        draw_filled_circle(r, cx, cy, rad, Color{236, 232, 222, 255})
        if rad >= 12.0 {
            draw_ellipse(r, cx, cy, rad * 0.45, rad, Color{190, 186, 174, 255}, false, 36)
            draw_ellipse(r, cx, cy, rad, rad * 0.25, Color{190, 186, 174, 255}, false, 36)
        }
        draw_circle(r, cx, cy, rad, Color{28, 32, 36, 255}, false, 64)
        return
    }
    ri := int(rad)
    for dy := -ri; dy <= ri; dy += 1 {
        fy := f32(dy)
        dx := math.sqrt(max(0.0, rad*rad - fy*fy))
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

draw_triangle :: proc(r: ^sdl.Renderer, cx, cy, rad: f32, col: Color) {
    set_col(r, col)
    sdl.RenderLine(r, cx, cy - rad, cx + rad, cy + rad * 0.8)
    sdl.RenderLine(r, cx + rad, cy + rad * 0.8, cx - rad, cy + rad * 0.8)
    sdl.RenderLine(r, cx - rad, cy + rad * 0.8, cx, cy - rad)
}

draw_bar :: proc(r: ^sdl.Renderer, x, y, w, h, frac: f32, fill_col: Color, label: string) {
    fill_rect(r, x, y, w, h, COL_BG)
    stroke_rect(r, x, y, w, h, COL_BORDER)
    fw := clamp(frac, 0.0, 1.0) * (w - 2)
    if fw > 1 {
        bar_c: Color
        if CUR_THEME == .Dark {
            bar_c = Color{u8(int(fill_col.r) / 3), u8(int(fill_col.g) / 3), u8(int(fill_col.b) / 3), 255}
        } else {
            bar_c = Color{
                u8(min(255, (int(fill_col.r) + 510) / 3)),
                u8(min(255, (int(fill_col.g) + 510) / 3)),
                u8(min(255, (int(fill_col.b) + 510) / 3)),
                255,
            }
        }
        fill_rect(r, x + 1, y + 1, fw, h - 2, bar_c)
    }
    draw_text(r, x + 6, y + (h - 8) * 0.5, label, COL_TEXT)
}

add_btn :: proc(btns: ^[dynamic]Button, x, y, w, h: f32, label, id: string, active := false, accent := Color{}) {
    append(btns, Button{rect = {x, y, w, h}, label = label, active = active, accent = accent, id = id})
}

draw_button :: proc(r: ^sdl.Renderer, b: Button) {
    if len(b.label) == 0 { return }
    bg := b.active ? COL_TEXT : COL_PANEL
    fg := b.active ? COL_BG : COL_TEXT
    bdr := b.active ? COL_TEXT : (b.accent.a > 0 ? b.accent : COL_BORDER)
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
