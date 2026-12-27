package desk

import "core:fmt"
import "core:math"
import "core:strings"
import sdl "vendor:sdl3"
import sim "../src/sim"

App_ID :: enum {
    TRACK,
    CATLOG,
    FLIGHT,
    TRAJECT,
    SPECTRA,
    LAUNCH,
    NETWORK,
    AGENCY,
    ARCHIVE,
}

Track_View :: enum {
    Solar_Full,
    Inner_System,
    Belt_Jupiter,
    Earth_LEO,
    Luna_System,
    Mars_System,
    Jupiter_System,
}

APP_NAMES := [App_ID]string{
    .TRACK   = "1:TRACK",
    .CATLOG  = "2:CATLOG",
    .FLIGHT  = "3:FLIGHT",
    .TRAJECT = "4:TRAJECT",
    .SPECTRA = "5:SPECTRA",
    .LAUNCH  = "6:LAUNCH",
    .NETWORK = "7:NETWORK",
    .AGENCY  = "8:AGENCY",
    .ARCHIVE = "9:ARCHIVE",
}

Workstation :: struct {
    active_app:        App_ID,
    track_view:        Track_View,
    u:                 sim.Universe,
    es:                sim.Emergent_Sim_State,
    ag:                sim.Agency,
    selected_obj_id:   u64,
    selected_probe_id: u64,
    catlog_filter:     int, // -1 = ALL, 0..8 = Object_Kind
    catlog_page:       int,
    traject_dest:      sim.Body_ID,
    launch_bp:         sim.Spacecraft_Blueprint,
    launch_target:     sim.Body_ID,
    last_message:      string,
    // Hit targets for clicking plotted objects in TRACK or rows in CATLOG
    map_hits:          [dynamic]struct{ x, y: f32, obj_id: u64 },
}

kind_color :: proc(k: sim.Object_Kind) -> Color {
    switch k {
    case .Artificial_Satellite: return COL_CYAN
    case .Asteroid:             return COL_AMBER
    case .Comet:                return Color{124, 232, 255, 255}
    case .Space_Debris:         return COL_DIM
    case .Derelict_Spacecraft:  return Color{240, 146, 76, 255}
    case .Space_Station:        return COL_GREEN
    case .Unidentified_Object:  return COL_RED
    case .Player_Probe:         return Color{128, 250, 170, 255}
    case .Natural_Moon:         return COL_PURPLE
    }
    return COL_TEXT
}

// =========================================================================
// APP 1: TRACK -- Live Solar System & Planetary Orbital Visualization
// =========================================================================
render_track :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    clear(&ws.map_hits)
    // Left main radar viewport (16..920, y 86..796)
    draw_panel(r, 16, 86, 904, 710, "TRACK // LIVE ORBITAL VISUALIZATION NETWORK  (CLICK ANY OBJECT TO SELECT)", COL_CYAN)

    // Camera view selector buttons
    views := []struct{ v: Track_View, lbl, id: string }{
        {.Solar_Full,     "SOLAR",    "tv_solar"},
        {.Inner_System,   "INNER",    "tv_inner"},
        {.Belt_Jupiter,   "BELT+JUP", "tv_belt"},
        {.Earth_LEO,      "EARTH LEO","tv_earth"},
        {.Luna_System,    "LUNA",     "tv_luna"},
        {.Mars_System,    "MARS",     "tv_mars"},
        {.Jupiter_System, "JUPITER",  "tv_jup"},
    }
    vx := f32(28)
    for v in views {
        add_btn(btns, vx, 118, 92, 24, v.lbl, v.id, ws.track_view == v.v, COL_CYAN)
        vx += 98
    }

    // Time advance buttons on right side of radar toolbar (offline/real-time simulation control)
    add_btn(btns, 728, 118, 56, 24, "+1H",  "step_1h",  false, COL_AMBER)
    add_btn(btns, 788, 118, 62, 24, "+12H", "step_12h", false, COL_AMBER)
    add_btn(btns, 854, 118, 56, 24, "+90D", "step_90d", false, COL_RED)

    // Radar canvas
    mx :: f32(26)
    my :: f32(150)
    mw :: f32(884)
    mh :: f32(636)
    cx := mx + mw * 0.5
    cy := my + mh * 0.5
    fill_rect(r, mx, my, mw, mh, COL_BG)
    stroke_rect(r, mx, my, mw, mh, COL_BORDER)

    // Concentric range graticule
    for ring in 1..=4 {
        draw_circle(r, cx, cy, f32(ring) * 74.0, COL_GRID, true, 64)
    }
    set_col(r, COL_GRID)
    sdl.RenderLine(r, mx, cy, mx + mw, cy)
    sdl.RenderLine(r, cx, my, cx, my + mh)

    // Determine center body & scale (km per pixel)
    center_body := sim.Body_ID.Sun
    km_per_px: f64
    local_only := false
    switch ws.track_view {
    case .Solar_Full:     center_body = .Sun;     km_per_px = (31.5 * sim.AU_KM) / 300.0
    case .Inner_System:   center_body = .Sun;     km_per_px = (1.75 * sim.AU_KM) / 290.0
    case .Belt_Jupiter:   center_body = .Sun;     km_per_px = (5.80 * sim.AU_KM) / 300.0
    case .Earth_LEO:      center_body = .Earth;   km_per_px = 45_000.0 / 295.0;  local_only = true
    case .Luna_System:    center_body = .Moon;    km_per_px = 12_000.0 / 290.0;  local_only = true
    case .Mars_System:    center_body = .Mars;    km_per_px = 28_000.0 / 290.0;  local_only = true
    case .Jupiter_System: center_body = .Jupiter; km_per_px = 2_100_000.0 / 295.0; local_only = true
    }

    c_pos, _ := sim.body_heliocentric_state(center_body, ws.u.now_s)

    // Draw central body
    center_col := center_body == .Sun ? COL_AMBER : (center_body == .Earth ? COL_CYAN : (center_body == .Mars ? COL_RED : COL_PURPLE))
    center_r := f32(center_body == .Earth ? 28.0 : (center_body == .Sun ? 10.0 : 18.0))
    draw_filled_circle(r, cx, cy, center_r, center_col)
    draw_text(r, cx + center_r + 6, cy - 4, sim.SOLAR_BODIES[center_body].name, COL_TEXT)

    // Draw planetary/moon orbital rings & markers when in heliocentric or planetary view
    for b_id in sim.Body_ID {
        if b_id == center_body { continue }
        b := sim.SOLAR_BODIES[b_id]
        if b.parent != center_body { continue }
        rad_px := f32(b.orbit.a_km / km_per_px)
        if rad_px >= 6.0 && rad_px <= 420.0 {
            draw_circle(r, cx, cy, rad_px, Color{38, 52, 68, 255}, false, 72)
        }
        bp, _ := sim.body_heliocentric_state(b_id, ws.u.now_s)
        rel := sim.v3_sub(bp, c_pos)
        sx := cx + f32(rel.x / km_per_px)
        sy := cy - f32(rel.y / km_per_px)
        if sx >= mx + 6 && sx <= mx + mw - 6 && sy >= my + 6 && sy <= my + mh - 6 {
            pcol := b.is_moon ? COL_PURPLE : COL_CYAN
            draw_filled_circle(r, sx, sy, b.is_moon ? 4.0 : 5.0, pcol)
            draw_text(r, sx + 7, sy - 4, b.name, COL_TEXT)
        }
    }

    // Plot all alive simulated objects inside viewport!
    plotted := 0
    for obj in ws.u.objects {
        if !obj.alive { continue }
        if local_only && obj.orbit.parent != center_body { continue }
        op, _ := sim.kepler_heliocentric_state(obj.orbit, ws.u.now_s)
        rel := sim.v3_sub(op, c_pos)
        sx := cx + f32(rel.x / km_per_px)
        sy := cy - f32(rel.y / km_per_px)
        if sx < mx + 4 || sx > mx + mw - 4 || sy < my + 4 || sy > my + mh - 4 { continue }
        plotted += 1
        col := kind_color(obj.kind)
        is_sel := obj.id == ws.selected_obj_id

        #partial switch obj.kind {
        case .Player_Probe:
            draw_diamond(r, sx, sy, 5, col, true)
            if obj.owner_agency == ws.ag.id {
                draw_text(r, sx + 7, sy - 4, obj.designation, COL_GREEN)
            }
        case .Space_Station:
            fill_rect(r, sx - 3, sy - 3, 6, 6, col)
            stroke_rect(r, sx - 5, sy - 5, 10, 10, col)
        case .Unidentified_Object:
            draw_diamond(r, sx, sy, 4, COL_RED, false)
        case .Derelict_Spacecraft:
            draw_diamond(r, sx, sy, 4, col, false)
        case .Comet:
            set_col(r, col)
            sdl.RenderLine(r, sx, sy, sx + 6, sy - 5)
            fill_rect(r, sx - 2, sy - 2, 4, 4, col)
        case .Artificial_Satellite:
            fill_rect(r, sx - 2, sy - 2, 4, 4, col)
        case .Space_Debris:
            set_col(r, col)
            sdl.RenderLine(r, sx - 1, sy, sx + 1, sy)
            sdl.RenderLine(r, sx, sy - 1, sx, sy + 1)
        case .Asteroid:
            sz := obj.assay.platinum_ppm >= 100.0 ? f32(4.0) : f32(2.0)
            fill_rect(r, sx - sz*0.5, sy - sz*0.5, sz, sz, obj.assay.platinum_ppm >= 100.0 ? COL_GREEN : col)
        case .Natural_Moon:
            draw_circle(r, sx, sy, 6, col, false, 16)
        }

        if is_sel {
            stroke_rect(r, sx - 9, sy - 9, 18, 18, COL_AMBER)
            vis := sim.universe_visible_name(&ws.u, ws.ag.id, obj)
            draw_text(r, clamp(sx + 12, mx + 8, mx + mw - 110), clamp(sy - 6, my + 8, my + mh - 18), vis, COL_AMBER)
        }
        if len(ws.map_hits) < 600 {
            append(&ws.map_hits, struct{ x, y: f32, obj_id: u64 }{sx, sy, obj.id})
        }
    }

    // Legend & plotted telemetry counter
    draw_text(r, mx + 10, my + 8, fmt.tprintf("VIEW: %v  |  PLOTTED: %d / %d OBJECTS  |  SCALE: %.0f km/px",
        ws.track_view, plotted, len(ws.u.objects), km_per_px), COL_DIM)
    draw_text(r, mx + 10, my + mh - 16, "[SQ]=SAT  [DOT]=AST  [DIAMOND]=PRB/DER  [?]=UNID  [+]=DEB  [DBL-SQ]=STN", COL_DIM)

    // Right Inspector Pane (932..1344, y 86..796)
    draw_panel(r, 932, 86, 412, 420, "SELECTED TRACK INSPECTOR (FOG-OF-KNOWLEDGE)", COL_AMBER)
    if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
        vis_name := sim.universe_visible_name(&ws.u, ws.ag.id, obj^)
        know := sim.universe_get_knowledge(&ws.u, ws.ag.id, obj.id)
        e_pos, _ := sim.body_heliocentric_state(.Earth, ws.u.now_s)
        o_pos, o_vel := sim.kepler_heliocentric_state(obj.orbit, ws.u.now_s)
        dist_km := sim.v3_dist(e_pos, o_pos)
        lt_s := sim.light_time_seconds(e_pos, o_pos)
        per_s := sim.kepler_period_s(obj.orbit)

        draw_text(r, 944, 122, fmt.tprintf("%s  [%s]", vis_name, know.level >= .Identified ? sim.object_kind_label(obj.kind) : "UNID"), COL_AMBER, 1.25)
        draw_text(r, 944, 144, fmt.tprintf("KNOWLEDGE: %v   SIGMA: %.1f km", know.level, know.sigma_km), COL_CYAN)
        draw_text(r, 944, 162, fmt.tprintf("PARENT:    %s   STATUS: %s", sim.SOLAR_BODIES[obj.orbit.parent].name, obj.alive ? "ACTIVE" : "DESTROYED"), COL_TEXT)
        draw_text(r, 944, 180, fmt.tprintf("SEMI-MAJ:  %.1f km (%.3f AU)", obj.orbit.a_km, obj.orbit.a_km / sim.AU_KM), COL_TEXT)
        draw_text(r, 944, 198, fmt.tprintf("ECC / INC: e=%.4f   i=%.2f deg", obj.orbit.e, obj.orbit.i_rad * sim.RAD2DEG), COL_TEXT)
        draw_text(r, 944, 216, fmt.tprintf("PERIOD:    %.2f h (%.1f d)", per_s / 3600.0, per_s / sim.DAY_S), COL_TEXT)
        draw_text(r, 944, 234, fmt.tprintf("EARTH RNG: %.0f km", dist_km), COL_TEXT)
        draw_text(r, 944, 252, fmt.tprintf("1-WAY LT:  %.2f s (%.2f min)", lt_s, lt_s / 60.0), COL_CYAN)
        draw_text(r, 944, 270, fmt.tprintf("SPEED:     %.2f km/s   MASS: %.0f kg", sim.v3_len(o_vel), obj.mass_kg), COL_DIM)
        draw_text(r, 944, 288, fmt.tprintf("OWNER:     %s   HEALTH: %.0f%%", len(obj.owner_agency) > 0 ? obj.owner_agency : "UNCLAIMED", obj.health_pct), COL_DIM)
        if know.level >= .Spectral_Assayed {
            draw_text(r, 944, 308, fmt.tprintf("SPECTRA:   %s", sim.spectral_label(obj.spectral)), COL_GREEN)
            draw_text(r, 944, 326, fmt.tprintf("ASSAY:     Pt %.1fppm | H2O %.1f%% | Fe %.1f%%", obj.assay.platinum_ppm, obj.assay.water_ice_pct, obj.assay.iron_pct), COL_GREEN)
        } else {
            draw_text(r, 944, 308, "SPECTRA:   [UNSURVEYED -- RUN OBSERVE/SPECTRA]", COL_DIM)
        }

        // Quick action buttons right inside TRACK
        add_btn(btns, 944, 356, 188, 28, "OBSERVE / REFINE",   "act_observe",  false, COL_CYAN)
        add_btn(btns, 1140, 356, 192, 28, "CLASSIFY / SURVEY", "act_survey",   false, COL_GREEN)
        add_btn(btns, 944, 392, 188, 28, "OPEN IN SPECTRA",    "jump_spectra", false, COL_PURPLE)
        add_btn(btns, 1140, 392, 192, 28, "PLAN IN TRAJECT",   "jump_traject", false, COL_AMBER)
        add_btn(btns, 944, 428, 388, 28, "INSPECT FULL DOSSIER IN CATLOG", "jump_catlog", false, COL_BORDER_HI)
    }

    // Bottom-Right Live Overnight Event Feed
    draw_panel(r, 932, 516, 412, 280, "UNSCRIPTED ANOMALY & TELEMETRY FEED", COL_GREEN)
    if len(ws.u.events) == 0 {
        draw_text(r, 944, 554, "No overnight anomalies yet.", COL_DIM)
        draw_wrapped(r, 944, 574, "Click +12H or +90D above to watch collisions, asteroid gravity encounters, and transfers unfold.", COL_TEXT, 48, 15.0)
    } else {
        start := max(0, len(ws.u.events) - 5)
        ey := f32(550)
        for i := len(ws.u.events) - 1; i >= start; i -= 1 {
            ev := ws.u.events[i]
            ec := ev.kind == .Satellite_Collision ? COL_RED : (ev.kind == .Platinum_Discovery ? COL_GREEN : COL_AMBER)
            draw_text(r, 944, ey, fmt.tprintf("#%d %s", ev.seq, ev.headline[:min(len(ev.headline), 43)]), ec)
            draw_text(r, 944, ey + 14, ev.detail[:min(len(ev.detail), 46)], COL_DIM)
            ey += 44
        }
    }
}

// =========================================================================
// APP 2: CATLOG -- Searchable Celestial Object Database (All 9 Classes)
// =========================================================================
render_catlog :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 86, 860, 710, "CATLOG // SOLAR SYSTEM OBJECT DATABASE (ALL 9 TRACKED CLASSES)", COL_CYAN)

    // Filter pills
    filters := []struct{ f: int, lbl, id: string }{
        {-1, "ALL", "cf_all"}, {0, "SAT", "cf_0"}, {1, "AST", "cf_1"}, {2, "COM", "cf_2"},
        {3, "DEB", "cf_3"}, {4, "DER", "cf_4"}, {5, "STN", "cf_5"}, {6, "UNID", "cf_6"},
        {7, "PRB", "cf_7"}, {8, "MOON", "cf_8"},
    }
    fx := f32(28)
    for fl in filters {
        add_btn(btns, fx, 118, 66, 24, fl.lbl, fl.id, ws.catlog_filter == fl.f, COL_CYAN)
        fx += 71
    }
    add_btn(btns, 748, 118, 56, 24, "PREV", "cat_prev", false, COL_AMBER)
    add_btn(btns, 808, 118, 56, 24, "NEXT", "cat_next", false, COL_AMBER)

    // Table header
    fill_rect(r, 26, 150, 840, 22, COL_PANEL_ALT)
    draw_text(r, 34, 157, "ID     DESIGNATION      CLS   PARENT    SEMI-MAJ (km)   ECC     KNOWLEDGE         STATUS", COL_AMBER)

    // Collect filtered objects
    matched := make([dynamic]int, context.temp_allocator)
    for obj, idx in ws.u.objects {
        if !obj.alive { continue }
        if ws.catlog_filter >= 0 && int(obj.kind) != ws.catlog_filter { continue }
        append(&matched, idx)
    }

    per_page :: 22
    max_page := max(0, (len(matched) - 1) / per_page)
    ws.catlog_page = clamp(ws.catlog_page, 0, max_page)
    start := ws.catlog_page * per_page
    end := min(len(matched), start + per_page)

    ry := f32(178)
    for mi := start; mi < end; mi += 1 {
        obj := ws.u.objects[matched[mi]]
        is_sel := obj.id == ws.selected_obj_id
        if is_sel {
            fill_rect(r, 26, ry - 2, 840, 24, Color{34, 52, 68, 255})
            stroke_rect(r, 26, ry - 2, 840, 24, COL_AMBER)
        } else if (mi - start) % 2 == 1 {
            fill_rect(r, 26, ry - 2, 840, 24, Color{14, 19, 26, 255})
        }
        vis := sim.universe_visible_name(&ws.u, ws.ag.id, obj)
        know := sim.universe_get_knowledge(&ws.u, ws.ag.id, obj.id)
        cls := know.level >= .Identified ? sim.object_kind_label(obj.kind) : "UNID"
        row := fmt.tprintf("%-5d  %-15s  %-4s  %-8s  %13.0f  %.4f  %-16v  %3.0f%%",
            obj.id, vis[:min(len(vis), 15)], cls,
            sim.SOLAR_BODIES[obj.orbit.parent].name[:min(len(sim.SOLAR_BODIES[obj.orbit.parent].name), 8)],
            obj.orbit.a_km, obj.orbit.e, know.level, obj.health_pct)
        draw_text(r, 34, ry + 5, row, is_sel ? COL_AMBER : kind_color(obj.kind))
        add_btn(btns, 780, ry, 78, 20, "SELECT", fmt.tprintf("sel_%d", obj.id), is_sel, COL_BORDER_HI)
        ry += 26
    }

    draw_text(r, 34, 768, fmt.tprintf("MATCHING OBJECTS: %d   |   PAGE %d / %d   |   200 ASTRA-6.3 DOSSIERS LOADED",
        len(matched), ws.catlog_page + 1, max_page + 1), COL_DIM)

    // Right Dossier & Direct Action Panel
    draw_panel(r, 888, 86, 456, 710, "INTELLIGENCE DOSSIER & OBJECT OPERATIONS", COL_AMBER)
    if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
        vis := sim.universe_visible_name(&ws.u, ws.ag.id, obj^)
        know := sim.universe_get_knowledge(&ws.u, ws.ag.id, obj.id)
        draw_text(r, 902, 124, fmt.tprintf("%s  (ID #%d)", vis, obj.id), COL_AMBER, 1.25)
        draw_text(r, 902, 148, fmt.tprintf("CLASS: %v   |   KNOWLEDGE: %v", obj.kind, know.level), COL_CYAN)
        draw_text(r, 902, 166, fmt.tprintf("DISCOVERED BY: %s", len(obj.discovered_by) > 0 ? obj.discovered_by : "UNCLAIMED (FIRST-TO-CATALOG BONUS!)"), COL_GREEN)
        draw_text(r, 902, 184, fmt.tprintf("TRANSPONDER:   %s", len(obj.transponder_sig) > 0 ? obj.transponder_sig : "NONE / PASSIVE"), COL_TEXT)

        // Show matching Astra-6.3 dossier!
        fill_rect(r, 900, 210, 432, 196, COL_BG)
        stroke_rect(r, 900, 210, 432, 196, COL_BORDER_HI)
        draw_text(r, 910, 218, "FIELD INTELLIGENCE BRIEF (P.O.S. ARCHIVE):", COL_AMBER)
        idx := int(obj.id)
        #partial switch obj.kind {
        case .Derelict_Spacecraft:
            d := sim.DERELICT_DOSSIERS[idx % len(sim.DERELICT_DOSSIERS)]
            draw_text(r, 910, 238, fmt.tprintf("FORMER: %s (%s, lost %d)", d.former_name, d.operator, d.year_lost), COL_CYAN)
            draw_wrapped(r, 910, 258, fmt.tprintf("FAULT: %s", d.failure_mode), COL_TEXT, 50, 15.0, 3)
            draw_wrapped(r, 910, 314, fmt.tprintf("RECOVERY: %s", d.repurpose_note), COL_GREEN, 50, 15.0, 3)
        case .Unidentified_Object:
            d := sim.UNID_DOSSIERS[idx % len(sim.UNID_DOSSIERS)]
            draw_wrapped(r, 910, 240, fmt.tprintf("TRACKING: %s", d.initial_sig), COL_RED, 50, 15.0, 3)
            draw_wrapped(r, 910, 294, fmt.tprintf("SPECTRA: %s", d.spectral_hint), COL_AMBER, 50, 15.0, 3)
            if know.level >= .Spectral_Assayed {
                draw_wrapped(r, 910, 344, d.classified_note, COL_GREEN, 50, 15.0, 3)
            } else {
                draw_text(r, 910, 348, "[OBSERVE TWICE THEN CLASSIFY TO DECODE]", COL_DIM)
            }
        case .Asteroid, .Comet:
            want := obj.kind == .Comet ? "comet" : "asteroid"
            d := sim.SMALL_BODY_DOSSIERS[0]
            matched_k := 0
            for cand in sim.SMALL_BODY_DOSSIERS {
                if cand.kind == want {
                    if matched_k == (idx % 10) { d = cand; break }
                    d = cand
                    matched_k += 1
                }
            }
            draw_text(r, 910, 238, fmt.tprintf("CATALOG ALIAS: %s (%s)", d.nickname, d.kind), COL_AMBER)
            draw_wrapped(r, 910, 258, fmt.tprintf("SURVEY: %s", d.survey_note), COL_TEXT, 50, 15.0, 3)
            draw_wrapped(r, 910, 316, fmt.tprintf("DYNAMICS: %s", d.hazard_note), COL_CYAN, 50, 15.0, 3)
        case .Artificial_Satellite:
            d := sim.SATELLITE_DOSSIERS[idx % len(sim.SATELLITE_DOSSIERS)]
            draw_text(r, 910, 238, fmt.tprintf("MISSION: %s   BUS: %s", d.mission, d.bus_tag), COL_CYAN)
            draw_wrapped(r, 910, 260, fmt.tprintf("DIAGNOSTIC: %s", d.service_note), COL_TEXT, 50, 15.0, 4)
        case .Space_Station, .Natural_Moon:
            d := sim.INFRA_DOSSIERS[idx % len(sim.INFRA_DOSSIERS)]
            draw_text(r, 910, 238, fmt.tprintf("FACILITY: %s (%s)", d.site_name, d.body), COL_GREEN)
            draw_wrapped(r, 910, 260, fmt.tprintf("ISRU/OPS: %s", d.resource_note), COL_TEXT, 50, 15.0, 4)
        case:
            draw_wrapped(r, 910, 240, "Tracked continuously by Solar System surveillance radar. Use operations below to observe, salvage, mine, service, or intercept.", COL_TEXT, 50, 15.0, 4)
        }

        // Action matrix covering all 9 object verbs!
        draw_text(r, 902, 424, "DIRECT WORKSTATION COMMANDS:", COL_CYAN)
        add_btn(btns, 902, 444, 210, 30, "OBSERVE / TRACK",        "act_observe",  false, COL_CYAN)
        add_btn(btns, 1120, 444, 210, 30, "CLASSIFY / SURVEY",     "act_survey",   false, COL_GREEN)
        add_btn(btns, 902, 482, 210, 30, "SERVICE SAT / MINE",     "act_service",  false, COL_AMBER)
        add_btn(btns, 1120, 482, 210, 30, "REDIRECT (+15 m/s)",    "act_redirect", false, COL_RED)
        add_btn(btns, 902, 520, 210, 30, "SALVAGE / SAMPLE",       "act_salvage",  false, COL_AMBER)
        add_btn(btns, 1120, 520, 210, 30, "REPURPOSE / MAP+BUILD", "act_repurpose",false, COL_PURPLE)
        add_btn(btns, 902, 566, 210, 30, "LOCATE IN TRACK",        "jump_track",   false, COL_BORDER_HI)
        add_btn(btns, 1120, 566, 210, 30, "OPEN IN SPECTRA",       "jump_spectra", false, COL_BORDER_HI)

        draw_text(r, 902, 620, "LAST COMMAND RESPONSE:", COL_DIM)
        draw_wrapped(r, 902, 638, ws.last_message, COL_GREEN, 52, 15.0, 6)
    }
}

// =========================================================================
// APP 3: FLIGHT -- Active Fleet Command, Light-Time Telemetry & Autonomy
// =========================================================================
render_flight :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 86, 460, 710, "FLIGHT // AGENCY SPACECRAFT FLEET", COL_GREEN)
    y := f32(124)
    for obj in ws.u.objects {
        if !obj.alive || obj.owner_agency != ws.ag.id { continue }
        is_sel := obj.id == ws.selected_probe_id
        fill_rect(r, 28, y, 436, 62, is_sel ? Color{26, 48, 38, 255} : COL_BG)
        stroke_rect(r, 28, y, 436, 62, is_sel ? COL_GREEN : COL_BORDER)
        draw_text(r, 38, y + 8, fmt.tprintf("%s  [%s]  Parent: %s", obj.designation, sim.object_kind_label(obj.kind), sim.SOLAR_BODIES[obj.orbit.parent].name), COL_GREEN)
        draw_text(r, 38, y + 26, fmt.tprintf("a=%.0f km   dv=%.0f m/s   Health=%.0f%%", obj.orbit.a_km, obj.dv_budget_ms, obj.health_pct), COL_TEXT)
        draw_text(r, 38, y + 44, fmt.tprintf("Relay: %s   Transponder: %s", obj.is_relay ? "ACTIVE" : "NONE", obj.transponder_sig), COL_DIM)
        add_btn(btns, 382, y + 18, 72, 24, "CMD", fmt.tprintf("prb_%d", obj.id), is_sel, COL_GREEN)
        y += 70
        if y > 720 { break }
    }

    draw_panel(r, 488, 86, 856, 360, "LIGHT-TIME TELEMETRY & AUTONOMOUS FLIGHT RULES", COL_CYAN)
    if prb, ok := sim.universe_find_object(&ws.u, ws.selected_probe_id); ok {
        e_p, _ := sim.body_heliocentric_state(.Earth, ws.u.now_s)
        p_p, p_v := sim.kepler_heliocentric_state(prb.orbit, ws.u.now_s)
        lt := sim.light_time_seconds(e_p, p_p)
        draw_text(r, 504, 122, fmt.tprintf("ACTIVE VEHICLE: %s   (OWNER: %s)", prb.designation, prb.owner_agency), COL_AMBER, 1.25)
        draw_text(r, 504, 148, fmt.tprintf("ONE-WAY LIGHT-TIME: %.2f s (%.2f min)  |  ROUND-TRIP ACK: %.2f s", lt, lt/60.0, lt*2.0), COL_CYAN)
        draw_text(r, 504, 168, fmt.tprintf("CONFIRMED ORBIT: %s  a=%.1f km  e=%.4f  v=%.2f km/s",
            sim.SOLAR_BODIES[prb.orbit.parent].name, prb.orbit.a_km, prb.orbit.e, sim.v3_len(p_v)), COL_TEXT)
        draw_bar(r, 504, 194, 400, 24, f32(prb.dv_budget_ms / 12000.0), COL_GREEN, fmt.tprintf("PROPELLANT DELTA-V: %.0f m/s", prb.dv_budget_ms))
        draw_bar(r, 920, 194, 400, 24, f32(prb.health_pct / 100.0), COL_CYAN, fmt.tprintf("BUS INTEGRITY: %.0f%%", prb.health_pct))

        draw_text(r, 504, 236, "ARMED AUTONOMOUS FLIGHT RULES (EXECUTE OFFLINE ACROSS LIGHT-TIME):", COL_AMBER)
        draw_text(r, 504, 256, "[X] AUTO_CAPTURE_BURN           -- Execute orbit insertion burn on planetary SOI arrival", COL_GREEN)
        draw_text(r, 504, 274, "[X] AUTO_SURVEY_ON_ARRIVAL      -- Run mass spectrometer & optical scan at rendezvous", COL_GREEN)
        draw_text(r, 504, 292, "[X] AUTO_MINE_AND_FLAG_PLATINUM -- Extract ore & log anomaly if Pt >= 100 ppm", COL_GREEN)
        draw_text(r, 504, 310, "[X] AUTO_EVADE_CONJUNCTION      -- Autonomous 12 m/s avoidance burn if miss < 5 km", COL_GREEN)
        draw_text(r, 504, 328, "[X] AUTO_LOW_POWER_SAFE_MODE    -- Shed instruments to protect 20 Wh reserve in eclipse", COL_GREEN)

        add_btn(btns, 504, 360, 240, 32, "PLAN TRANSFER IN TRAJECT", "jump_traject", false, COL_AMBER)
        add_btn(btns, 758, 360, 240, 32, "MINE / SURVEY TARGET",     "act_service",  false, COL_GREEN)
        add_btn(btns, 1012, 360, 240, 32, "PING OTHER PLAYER PROBE", "act_coop",     false, COL_CYAN)
    }

    draw_panel(r, 488, 458, 856, 338, "ACTIVE INTERPLANETARY & ORBITAL TRANSFERS (REAL-TIME OFFLINE QUEUE)", COL_AMBER)
    if len(ws.es.transfers) == 0 {
        draw_text(r, 504, 498, "No transfers scheduled yet. Open 4:TRAJECT to plot a Lunar, Mars, Belt, or Jupiter transfer.", COL_DIM)
    } else {
        ty := f32(496)
        for tr in ws.es.transfers {
            rem_d := max(0.0, f64(tr.arrive_s - ws.u.now_s) / sim.DAY_S)
            tot_d := max(0.01, f64(tr.arrive_s - tr.depart_s) / sim.DAY_S)
            prog := tr.completed ? f32(1.0) : f32(clamp(1.0 - rem_d / tot_d, 0.0, 1.0))
            lbl := fmt.tprintf("TR#%d  Probe #%d -> %s  (%s | ETA %.1f d | dv %.0f+%.0f m/s)",
                tr.id, tr.probe_id, sim.SOLAR_BODIES[tr.dest_body].name,
                tr.completed ? "ARRIVED" : "IN TRANSIT", rem_d, tr.dv_depart_ms, tr.dv_capture_ms)
            draw_bar(r, 504, ty, 824, 24, prog, tr.completed ? COL_GREEN : COL_AMBER, lbl)
            ty += 32
            if ty > 760 { break }
        }
    }
}

// =========================================================================
// APP 4: TRAJECT -- Orbital Maneuver & Interplanetary Transfer Planner
// =========================================================================
render_traject :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 86, 760, 710, "TRAJECT // HOHMANN & PATCHED-CONIC TRANSFER VISUALIZER", COL_AMBER)
    cx :: f32(396)
    cy :: f32(436)
    fill_rect(r, 28, 122, 736, 660, COL_BG)
    stroke_rect(r, 28, 122, 736, 660, COL_BORDER)

    r1 := sim.SOLAR_BODIES[.Earth].orbit.a_km
    r2 := ws.traject_dest == .Moon ? 384_400.0 : sim.SOLAR_BODIES[ws.traject_dest].orbit.a_km
    parent := ws.traject_dest == .Moon ? sim.Body_ID.Earth : sim.Body_ID.Sun
    if ws.traject_dest == .Moon { r1 = 6_820.0 }
    if ws.traject_dest == .Earth { r1 = 6_820.0; r2 = 42_164.0; parent = .Earth }

    plan := sim.plan_hohmann_transfer(parent, r1, r2)
    max_r := max(r1, r2)
    scale := 260.0 / max(1.0, max_r)
    p_r1 := f32(r1 * scale)
    p_r2 := f32(r2 * scale)

    // Draw central body, origin orbit, destination orbit, and dashed Hohmann transfer ellipse!
    draw_filled_circle(r, cx, cy, 10, parent == .Sun ? COL_AMBER : COL_CYAN)
    draw_circle(r, cx, cy, max(16.0, p_r1), COL_CYAN, false, 64)
    draw_circle(r, cx, cy, max(24.0, p_r2), COL_GREEN, false, 72)

    a_px := 0.5 * (max(16.0, p_r1) + max(24.0, p_r2))
    c_off := a_px - max(16.0, p_r1)
    b_px := math.sqrt(max(100.0, a_px*a_px - c_off*c_off))
    draw_ellipse(r, cx - c_off, cy, a_px, b_px, COL_AMBER, true, 72)

    // Departure & Arrival nodes
    draw_diamond(r, cx + max(16.0, p_r1), cy, 7, COL_CYAN, true)
    draw_text(r, cx + max(16.0, p_r1) + 10, cy - 6, "BURN 1: DEPART", COL_CYAN)
    draw_diamond(r, cx - max(24.0, p_r2), cy, 7, COL_GREEN, true)
    draw_text(r, cx - max(24.0, p_r2) - 118, cy - 18, "BURN 2: CAPTURE", COL_GREEN)

    draw_text(r, 42, 134, fmt.tprintf("TRANSFER FRAME: %s -> %s (PARENT: %s)",
        parent == .Earth ? "EARTH LEO" : "EARTH ORBIT",
        ws.traject_dest == .Earth ? "GEO (42164 km)" : sim.SOLAR_BODIES[ws.traject_dest].name,
        sim.SOLAR_BODIES[parent].name), COL_AMBER)

    // Right Planner Controls
    draw_panel(r, 788, 86, 556, 710, "MANEUVER PARAMETERS & PROPELLANT CHECK", COL_CYAN)
    draw_text(r, 804, 124, "SELECT DESTINATION TARGET:", COL_AMBER)
    dests := []struct{ b: sim.Body_ID, lbl, id: string }{
        {.Earth,   "EARTH GEO", "td_geo"},
        {.Moon,    "LUNA",      "td_moon"},
        {.Mars,    "MARS",      "td_mars"},
        {.Ceres,   "MAIN BELT", "td_ceres"},
        {.Jupiter, "JUPITER",   "td_jup"},
        {.Saturn,  "SATURN",    "td_sat"},
    }
    dx := f32(804)
    dy := f32(146)
    for ds, i in dests {
        add_btn(btns, dx, dy, 166, 28, ds.lbl, ds.id, ws.traject_dest == ds.b, COL_CYAN)
        dx += 176
        if (i + 1) % 3 == 0 { dx = 804; dy += 36 }
    }

    draw_text(r, 804, 238, fmt.tprintf("DEPARTURE BURN (DV1):  %8.1f m/s", plan.dv1_ms), COL_CYAN)
    draw_text(r, 804, 258, fmt.tprintf("CAPTURE BURN   (DV2):  %8.1f m/s", plan.dv2_ms), COL_GREEN)
    draw_text(r, 804, 278, fmt.tprintf("TOTAL DELTA-V:         %8.1f m/s", plan.total_dv_ms), COL_AMBER)
    draw_text(r, 804, 298, fmt.tprintf("TRANSFER SEMI-MAJOR:   %12.0f km", plan.transfer_a_km), COL_TEXT)
    draw_text(r, 804, 318, fmt.tprintf("TRANSFER ECCENTRICITY: %.4f", plan.transfer_e), COL_TEXT)
    draw_text(r, 804, 338, fmt.tprintf("REAL-TIME FLIGHT TIME: %.1f days (%.1f hours)", plan.transfer_time_s / sim.DAY_S, plan.transfer_time_s / 3600.0), COL_TEXT)

    if prb, ok := sim.universe_find_object(&ws.u, ws.selected_probe_id); ok {
        can_cap := prb.dv_budget_ms >= plan.total_dv_ms
        can_fly := prb.dv_budget_ms >= plan.dv1_ms
        draw_bar(r, 804, 372, 520, 26, f32(prb.dv_budget_ms / max(1.0, plan.total_dv_ms)),
            can_cap ? COL_GREEN : (can_fly ? COL_AMBER : COL_RED),
            fmt.tprintf("%s BUDGET: %.0f / %.0f m/s (%s)", prb.designation, prb.dv_budget_ms, plan.total_dv_ms,
                can_cap ? "CAPTURE VIABLE" : (can_fly ? "FLYBY ONLY" : "INSUFFICIENT DV")))
        add_btn(btns, 804, 416, 254, 34, "EXECUTE ORBIT CAPTURE", "exec_transfer_cap", can_cap, COL_GREEN)
        add_btn(btns, 1070, 416, 254, 34, "EXECUTE HIGH-ENERGY FLYBY", "exec_transfer_flyby", can_fly, COL_AMBER)
    }

    draw_text(r, 804, 480, "CONJUNCTION AVOIDANCE & BOUNDED TRIM (v0.4 ENGINE):", COL_AMBER)
    mf := sim.forecast_maneuver(sim.BASE_ORBIT_R, 68, 20.0)
    draw_wrapped(r, 804, 502, fmt.tprintf("+20 m/s orbital trim: r %.1f -> %.1f km, period %+.1f s/orbit, projected %d Wh. %s",
        mf.before_radius_km, mf.after_radius_km, mf.phase_shift_per_orbit_s, mf.projected_charge_wh, mf.recovery_note),
        COL_TEXT, 62, 16.0, 5)
    draw_wrapped(r, 804, 620, ws.last_message, COL_GREEN, 62, 16.0, 4)
}

// =========================================================================
// APP 5: SPECTRA -- Signal Decoding & Material Assay Workbench
// =========================================================================
render_spectra :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 86, 820, 710, "SPECTRA // OPTICAL REFLECTANCE & RF TRANSPONDER ANALYZER", COL_PURPLE)

    gx :: f32(34)
    gy :: f32(130)
    gw :: f32(784)
    gh :: f32(310)
    fill_rect(r, gx, gy, gw, gh, COL_BG)
    stroke_rect(r, gx, gy, gw, gh, COL_BORDER_HI)

    if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
        vis := sim.universe_visible_name(&ws.u, ws.ag.id, obj^)
        know := sim.universe_get_knowledge(&ws.u, ws.ag.id, obj.id)
        prof := sim.SPECTRAL_PROFILES[int(obj.id) % len(sim.SPECTRAL_PROFILES)]
        draw_text(r, gx + 10, gy + 10, fmt.tprintf("TARGET: %s   BAND: %s   SIG: %s", vis, prof.band, prof.signature_code), COL_CYAN)

        // Draw spectral curve (noisy baseline if unsurveyed; clear absorption/emission spikes once assayed!)
        bins :: 64
        bw := (gw - 24) / f32(bins)
        base_y := gy + gh - 26
        for b in 0..<bins {
            bx := gx + 12 + f32(b) * bw
            phase := f64(b) * 0.25 + f64(obj.id % 13)
            h := 28.0 + 18.0 * math.sin(phase)
            if know.level >= .Spectral_Assayed {
                // Distinct physical peaks: Platinum (b=18), Water Ice (b=34), Iron/Alloy (b=48), RF carrier (b=56)
                if b == 18 || b == 19 { h += obj.assay.platinum_ppm * 1.1 }
                if b == 34 || b == 35 { h += obj.assay.water_ice_pct * 2.2 }
                if b == 48 || b == 49 { h += obj.assay.iron_pct * 2.0 }
                if len(obj.transponder_sig) > 0 && (b == 56 || b == 57) { h += 165.0 }
            } else {
                h = 20.0 + math.mod(f64((b * 37 + int(obj.id) * 13) % 53), 45.0)
            }
            bh := clamp(f32(h), 8.0, gh - 56)
            col := know.level >= .Spectral_Assayed ? (b >= 54 ? COL_GREEN : (b >= 30 && b <= 38 ? COL_CYAN : COL_AMBER)) : COL_DIM
            fill_rect(r, bx, base_y - bh, max(2.0, bw - 2), bh, col)
        }
        draw_text(r, gx + 14, gy + gh - 16, "0.4um UV      Pt-GROUP (0.9um)      H2O ICE (1.5um)      Fe-Ni (2.2um)      RF CARRIER", COL_DIM)

        // Material Assay Breakdown
        draw_text(r, 34, 462, fmt.tprintf("SPECTRAL CLASS: %s   (VALUE MULTIPLIER %.2fx)",
            know.level >= .Spectral_Assayed ? sim.spectral_label(obj.spectral) : "UNASSAYED -- CLICK RUN SPECTRAL ASSAY", prof.value_mult), COL_AMBER)

        if know.level >= .Spectral_Assayed {
            draw_bar(r, 34, 490, 780, 24, f32(obj.assay.platinum_ppm / 200.0), COL_GREEN, fmt.tprintf("PLATINUM-GROUP METALS: %.1f ppm", obj.assay.platinum_ppm))
            draw_bar(r, 34, 522, 780, 24, f32(obj.assay.water_ice_pct / 100.0), COL_CYAN,  fmt.tprintf("WATER ICE / VOLATILES: %.1f %%", obj.assay.water_ice_pct))
            draw_bar(r, 34, 554, 780, 24, f32(obj.assay.iron_pct / 100.0),     COL_AMBER, fmt.tprintf("IRON-NICKEL / ALLOYS:  %.1f %%", obj.assay.iron_pct))
            draw_bar(r, 34, 586, 780, 24, f32(obj.assay.rare_earth_ppm / 200.0), COL_PURPLE, fmt.tprintf("RARE EARTH ELEMENTS:   %.1f ppm", obj.assay.rare_earth_ppm))
            draw_wrapped(r, 34, 628, fmt.tprintf("ANALYST DIAGNOSTIC: %s", prof.diagnostic), COL_TEXT, 94, 15.0, 3)
        } else {
            draw_text(r, 34, 502, "[RAW UNCALIBRATED SPECTRUM -- OBSERVE & RUN ASSAY TO DECODE COMPOSITION]", COL_RED)
        }

        add_btn(btns, 34, 728, 250, 34, "RUN SPECTRAL ASSAY / CLASSIFY", "act_survey", false, COL_GREEN)
        add_btn(btns, 298, 728, 250, 34, "SELL SCIENCE PACKAGE (+$120k)", "act_sell_sci", false, COL_AMBER)
        add_btn(btns, 562, 728, 250, 34, "EXTRACT ORE (24h MINE)", "act_mine", false, COL_CYAN)
    }

    draw_panel(r, 848, 86, 496, 710, "SIGNAL & TRANSPONDER LIBRARY (30 ASTRA-6.3 PROFILES)", COL_CYAN)
    sy := f32(124)
    for i in 0..<min(14, len(sim.SPECTRAL_PROFILES)) {
        sp := sim.SPECTRAL_PROFILES[i]
        draw_text(r, 860, sy, fmt.tprintf("%-16s  %-22s  %.2fx", sp.signature_code[:min(len(sp.signature_code), 16)], sp.band[:min(len(sp.band), 22)], sp.value_mult), COL_AMBER)
        draw_text(r, 860, sy + 14, sp.diagnostic[:min(len(sp.diagnostic), 58)], COL_DIM)
        sy += 46
    }
}

// =========================================================================
// APP 6: LAUNCH -- Modular Spacecraft Assembly & Deployment Bay
// =========================================================================
render_launch :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    m := sim.evaluate_blueprint(&ws.u, ws.ag.id, ws.launch_bp, ws.launch_target)
    draw_panel(r, 16, 86, 820, 710, "LAUNCH // MODULAR SPACECRAFT ASSEMBLY BAY (P.O.S. CERTIFIED)", COL_GREEN)

    draw_text(r, 32, 122, "1. SPACECRAFT BUS CHASSIS:", COL_AMBER)
    buses := []struct{ b: sim.Bus_Class, lbl, id: string }{
        {.MicroSat_Bus,     "MICROSAT 180kg",  "lb_0"},
        {.Explorer_Bus,     "EXPLORER 620kg",  "lb_1"},
        {.DeepSpace_Bus,    "DEEPSPACE 1.4t",  "lb_2"},
        {.Mining_Rig_Bus,   "MINING RIG 2.6t", "lb_3"},
        {.Station_Core_Bus, "STATION 6.5t",    "lb_4"},
    }
    bx := f32(32)
    for bs in buses {
        add_btn(btns, bx, 142, 152, 28, bs.lbl, bs.id, ws.launch_bp.bus == bs.b, COL_CYAN)
        bx += 158
    }

    draw_text(r, 32, 188, "2. PROPULSION SYSTEM (TSIOLKOVSKY ISP):", COL_AMBER)
    props := []struct{ p: sim.Propulsion_Type, lbl, id: string }{
        {.Hydrazine_RCS,     "HYDRAZINE 230s", "lp_0"},
        {.Biprop_Hypergolic, "BIPROP 320s",    "lp_1"},
        {.Hall_Ion_Drive,    "HALL ION 2800s", "lp_2"},
        {.Nuclear_Thermal,   "NTR 850s",       "lp_3"},
    }
    px := f32(32)
    for pr in props {
        add_btn(btns, px, 208, 190, 28, pr.lbl, pr.id, ws.launch_bp.propulsion == pr.p, COL_GREEN)
        px += 198
    }

    draw_text(r, 32, 256, fmt.tprintf("3. PROPELLANT LOAD: %.0f kg", ws.launch_bp.propellant_kg), COL_AMBER)
    add_btn(btns, 32,  276, 120, 28, "-500 kg", "lprop_m500", false, COL_BORDER_HI)
    add_btn(btns, 160, 276, 120, 28, "-100 kg", "lprop_m100", false, COL_BORDER_HI)
    add_btn(btns, 288, 276, 120, 28, "+100 kg", "lprop_p100", false, COL_BORDER_HI)
    add_btn(btns, 416, 276, 120, 28, "+500 kg", "lprop_p500", false, COL_BORDER_HI)

    draw_text(r, 32, 324, "4. SCIENTIFIC & INDUSTRIAL INSTRUMENTS (TOGGLE):", COL_AMBER)
    insts := []struct{ f: sim.Instrument_Flag, lbl, id: string }{
        {.Optical_Imager,    "OPTICAL IMAGER",    "li_0"},
        {.Synthetic_Radar,   "SYNTHETIC RADAR",   "li_1"},
        {.Mass_Spectrometer, "MASS SPECTROMETER", "li_2"},
        {.Mining_Drill,      "MINING DRILL",      "li_3"},
        {.Servicing_Arm,     "SERVICING ARM",     "li_4"},
        {.Sample_Capsule,    "SAMPLE CAPSULE",    "li_5"},
        {.Deep_Relay_Dish,   "DEEP RELAY DISH",   "li_6"},
    }
    ix := f32(32)
    iy := f32(344)
    for ins, idx in insts {
        add_btn(btns, ix, iy, 190, 28, ins.lbl, ins.id, ins.f in ws.launch_bp.instruments, COL_PURPLE)
        ix += 198
        if (idx + 1) % 4 == 0 { ix = 32; iy += 36 }
    }

    draw_text(r, 32, 434, "5. LAUNCH VEHICLE CLASS:", COL_AMBER)
    add_btn(btns, 32,  454, 254, 30, "SMALL LEO (1.2t / $1.4M)",      "ll_0", ws.launch_bp.launcher == .Small_LEO_Rocket, COL_AMBER)
    add_btn(btns, 298, 454, 254, 30, "MEDIUM GTO (5.5t / $3.2M)",     "ll_1", ws.launch_bp.launcher == .Medium_GTO_Rocket, COL_AMBER)
    add_btn(btns, 564, 454, 254, 30, "HEAVY INTERPLAN (18t / $6.8M)", "ll_2", ws.launch_bp.launcher == .Heavy_Interplanetary, COL_AMBER)

    // Blueprint Engineering Metrics
    draw_bar(r, 32, 512, 786, 26, f32(m.wet_mass_kg / m.max_payload_kg), m.fits_launcher ? COL_GREEN : COL_RED,
        fmt.tprintf("WET MASS: %.0f / %.0f kg  (DRY %.0f kg)  %s", m.wet_mass_kg, m.max_payload_kg, m.dry_mass_kg, m.fits_launcher ? "FITS FAIRING" : "OVERWEIGHT!"))
    draw_bar(r, 32, 548, 786, 26, f32(m.delta_v_ms / 15000.0), COL_CYAN,
        fmt.tprintf("TSIOLKOVSKY DELTA-V: %.0f m/s   (Isp %.0f s)", m.delta_v_ms, m.isp_s))

    draw_text(r, 32, 596, fmt.tprintf("BASE BUILD + LAUNCH: %s", fmt_money(m.base_cost_usd)), COL_TEXT)
    draw_text(r, 32, 616, fmt.tprintf("SHARED RELAY DISCOUNT: -%.0f%%   ->   FINAL COST: %s   (AGENCY FUNDS: %s)",
        m.relay_discount_pct, fmt_money(m.final_cost_usd), fmt_money(ws.ag.funds_usd)), COL_GREEN)

    can_launch := m.fits_launcher && ws.ag.funds_usd >= m.final_cost_usd
    add_btn(btns, 32, 656, 360, 42, "DEPLOY SPACECRAFT TO EARTH LEO", "exec_launch", can_launch, COL_GREEN)
    draw_wrapped(r, 32, 718, ws.last_message, COL_AMBER, 94, 15.0, 4)

    // Right Blueprint Schematic Wireframe
    draw_panel(r, 848, 86, 496, 710, "VEHICLE SCHEMATIC & READINESS", COL_CYAN)
    scx :: f32(1096)
    scy :: f32(360)
    fill_rect(r, 864, 124, 464, 440, COL_BG)
    stroke_rect(r, 864, 124, 464, 440, COL_BORDER)
    // Wireframe spacecraft schematic
    stroke_rect(r, scx - 42, scy - 60, 84, 120, COL_CYAN)
    draw_text(r, scx - 28, scy - 6, "BUS CORE", COL_TEXT)
    // Solar wings
    stroke_rect(r, scx - 168, scy - 26, 120, 52, COL_AMBER)
    stroke_rect(r, scx + 48,  scy - 26, 120, 52, COL_AMBER)
    // Thruster nozzle
    set_col(r, COL_GREEN)
    sdl.RenderLine(r, scx - 22, scy + 60, scx - 36, scy + 108)
    sdl.RenderLine(r, scx + 22, scy + 60, scx + 36, scy + 108)
    sdl.RenderLine(r, scx - 36, scy + 108, scx + 36, scy + 108)
    // Dish antenna on top
    draw_circle(r, scx, scy - 94, 30, COL_PURPLE, true, 24)
    draw_text(r, 880, 588, fmt.tprintf("DESIGNATION: %s", ws.launch_bp.name), COL_AMBER)
    draw_text(r, 880, 610, fmt.tprintf("CAPABLE RANGE: %s", m.delta_v_ms > 9000 ? "OUTER SOLAR SYSTEM (JUPITER/SATURN)" : (m.delta_v_ms > 4500 ? "MARS / MAIN BELT" : "EARTH / LUNA")), COL_GREEN)
}

// =========================================================================
// APP 7: NETWORK -- Ground Stations, Light-Time & Shared Player Relays
// =========================================================================
render_network :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 86, 650, 710, "NETWORK // SOLAR SYSTEM RELAY TOPOLOGY & LIGHT-TIME", COL_CYAN)
    // Ground stations
    draw_text(r, 30, 122, "AGENCY GROUND STATIONS:", COL_AMBER)
    gy := f32(142)
    for gs in ws.ag.ground_stations {
        draw_text(r, 30, gy, fmt.tprintf("[GND] %-28s Lon %+.0fdeg  %.0fm  %.0fk km",
            gs.name[:min(len(gs.name), 28)], gs.longitude_deg, gs.dish_m, gs.radar_range_km / 1000.0), COL_GREEN)
        gy += 18
    }

    // Live Light-Time table across Solar System bodies
    draw_text(r, 30, 210, "LIVE 1-WAY LIGHT-TIME LATENCY FROM EARTH (SPEED OF LIGHT c):", COL_AMBER)
    e_pos, _ := sim.body_heliocentric_state(.Earth, ws.u.now_s)
    bodies := []sim.Body_ID{.Moon, .Venus, .Mars, .Ceres, .Jupiter, .Saturn, .Uranus, .Neptune}
    ly := f32(232)
    for bid in bodies {
        bp, _ := sim.body_heliocentric_state(bid, ws.u.now_s)
        lt := sim.light_time_seconds(e_pos, bp)
        au := sim.v3_dist(e_pos, bp) / sim.AU_KM
        draw_bar(r, 30, ly, 620, 22, f32(min(1.0, lt / 16000.0)), COL_CYAN,
            fmt.tprintf("%-8s  %6.3f AU   1-Way: %7.1f s (%5.1f min)   RTT: %5.1f min",
                sim.SOLAR_BODIES[bid].name, au, lt, lt / 60.0, lt / 30.0))
        ly += 28
    }

    disc, prov := sim.best_relay_discount_pct(&ws.u, ws.ag.id, .Jupiter)
    draw_text(r, 30, 480, fmt.tprintf("BEST ACTIVE DEEP-SPACE RELAY DISCOUNT: %.0f%% (VIA %s)", disc, len(prov) > 0 ? prov : "NONE"), COL_GREEN)
    add_btn(btns, 30, 512, 300, 34, "DEPLOY PUBLIC RELAY (+$0 / RIVAL SIM)", "act_deploy_relay", false, COL_AMBER)
    draw_wrapped(r, 30, 560, "Deploying or linking into shared player relays cuts mission launch & telemetry costs across the Solar System.", COL_DIM, 72, 15.0, 3)

    // Right Pane: Active Relay Directory (Player + NPC + Stations)
    draw_panel(r, 678, 86, 666, 710, "ACTIVE PUBLIC & AGENCY RELAY DIRECTORY", COL_GREEN)
    ry := f32(124)
    draw_text(r, 690, ry, "RELAY DESIGNATION   OWNER AGENCY      ZONE      DISCOUNT   RANGE", COL_AMBER)
    ry += 22
    shown := 0
    for obj in ws.u.objects {
        if !obj.alive || !obj.is_relay { continue }
        draw_text(r, 690, ry, fmt.tprintf("%-18s  %-16s  %-8s  %4.0f%%      %.0fM km",
            obj.designation[:min(len(obj.designation), 18)],
            obj.owner_agency[:min(len(obj.owner_agency), 16)],
            sim.SOLAR_BODIES[obj.orbit.parent].name[:min(len(sim.SOLAR_BODIES[obj.orbit.parent].name), 8)],
            obj.relay_fee_discount_pct, obj.relay_range_km / 1e6),
            obj.owner_agency == ws.ag.id ? COL_GREEN : COL_CYAN)
        ry += 20
        shown += 1
        if shown >= 29 { break }
    }
}

// =========================================================================
// APP 8: AGENCY -- Treasury, Contracts, Personnel & Orbital Stations
// =========================================================================
render_agency :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 86, 520, 360, "AGENCY // FINANCES & PERSONNEL", COL_GREEN)
    draw_text(r, 30, 124, fmt.tprintf("%s  [%s]", ws.ag.name, ws.ag.id), COL_AMBER, 1.25)
    draw_text(r, 30, 152, fmt.tprintf("TREASURY:        %s", fmt_money(ws.ag.funds_usd)), COL_GREEN)
    draw_text(r, 30, 172, fmt.tprintf("DAILY BURN:     -%s / day", fmt_money(ws.ag.daily_burn_usd)), COL_RED)
    draw_text(r, 30, 192, fmt.tprintf("SCIENCE REVENUE: %s", fmt_money(ws.ag.science_sold_usd)), COL_CYAN)
    draw_text(r, 30, 212, fmt.tprintf("ORE REVENUE:     %s", fmt_money(ws.ag.ore_revenue_usd)), COL_AMBER)

    draw_text(r, 30, 244, "ENGINEERING DEPARTMENTS ($250k HIRE):", COL_CYAN)
    roles := []struct{ r: sim.Staff_Role, lbl, id: string }{
        {.Flight_Dynamics,  "Flight Dynamics",  "hire_0"},
        {.Deep_Space_Comms, "Deep Space Comms", "hire_1"},
        {.Spectroscopy,     "Spectroscopy",     "hire_2"},
        {.Propulsion_Eng,   "Propulsion Eng",   "hire_3"},
        {.Autonomy_AI,      "Autonomy Systems", "hire_4"},
    }
    hy := f32(266)
    for rl in roles {
        draw_text(r, 30, hy + 6, fmt.tprintf("%-18s : %d staff", rl.lbl, ws.ag.staff[rl.r]), COL_TEXT)
        add_btn(btns, 360, hy, 156, 24, "HIRE +1 ($250k)", rl.id, false, COL_GREEN)
        hy += 32
    }

    // Bottom-Left: Space Stations Infrastructure
    draw_panel(r, 16, 458, 520, 338, "ORBITAL STATIONS & MANUFACTURING", COL_CYAN)
    sy := f32(494)
    for obj in ws.u.objects {
        if !obj.alive || obj.kind != .Space_Station { continue }
        draw_text(r, 28, sy, fmt.tprintf("%-16s %-7s H:%d F:%d R:%d C:%d Sup:%3.0f%%",
            obj.designation[:min(len(obj.designation), 16)],
            sim.SOLAR_BODIES[obj.orbit.parent].name[:min(len(sim.SOLAR_BODIES[obj.orbit.parent].name), 7)],
            obj.modules.hab, obj.modules.fuel_depot, obj.modules.refinery, obj.modules.comms_hub, obj.modules.supply_pct),
            obj.owner_agency == ws.ag.id ? COL_GREEN : COL_TEXT)
        sy += 18
        if sy > 720 { break }
    }
    add_btn(btns, 28, 744, 240, 32, "BUILD LEO STATION ($2M)", "act_build_stn", ws.ag.funds_usd >= 2_000_000, COL_CYAN)
    add_btn(btns, 280, 744, 240, 32, "EXPAND STATION REFINERY", "act_expand_stn", false, COL_AMBER)

    // Right Pane: Government & Commercial Contract Board
    draw_panel(r, 548, 86, 796, 710, "GOVERNMENT & COMMERCIAL CONTRACT BOARD", COL_AMBER)
    cy := f32(124)
    for c, idx in ws.ag.contracts {
        fill_rect(r, 562, cy, 768, 92, COL_BG)
        stroke_rect(r, 562, cy, 768, 92, c.completed ? COL_GREEN : (c.accepted ? COL_CYAN : COL_BORDER))
        draw_text(r, 574, cy + 10, fmt.tprintf("#%d  %s   [%s]", c.id, c.title, c.client), COL_AMBER)
        draw_text(r, 574, cy + 30, c.brief[:min(len(c.brief), 88)], COL_TEXT)
        draw_text(r, 574, cy + 52, fmt.tprintf("REWARD: %s   |   TARGET OBJ #%d   |   STATUS: %s",
            fmt_money(c.reward_usd), c.target_id, c.completed ? "PAID" : (c.accepted ? "ACTIVE" : "OPEN")), COL_GREEN)
        if !c.completed {
            add_btn(btns, 1140, cy + 48, 176, 28, c.accepted ? "COMPLETE & CLAIM" : "ACCEPT CONTRACT",
                fmt.tprintf("ctr_%d", idx), c.accepted, c.accepted ? COL_GREEN : COL_CYAN)
        }
        cy += 102
        if cy > 720 { break }
    }
}

// =========================================================================
// APP 9: ARCHIVE -- Unscripted Overnight Events, Discoveries & Rival Agencies
// =========================================================================
render_archive :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 86, 820, 710, "ARCHIVE // UNSCRIPTED UNIVERSE EVENT LOG & MISSION RECORDS", COL_AMBER)
    add_btn(btns, 30, 118, 190, 26, "SAVE UNIVERSE TO SQLITE", "act_save_db", false, COL_GREEN)
    add_btn(btns, 232, 118, 180, 26, "SIMULATE +12H OVERNIGHT", "step_12h", false, COL_AMBER)
    add_btn(btns, 424, 118, 180, 26, "SIMULATE +90D TRANSIT",   "step_90d", false, COL_RED)

    ey := f32(158)
    if len(ws.u.events) == 0 {
        draw_text(r, 32, ey, "No emergent events logged yet. Advance simulation time or perform operations.", COL_DIM)
    } else {
        start := max(0, len(ws.u.events) - 12)
        for i := len(ws.u.events) - 1; i >= start; i -= 1 {
            ev := ws.u.events[i]
            ec := ev.kind == .Satellite_Collision ? COL_RED : (ev.kind == .Platinum_Discovery || ev.kind == .Deep_Space_Arrival ? COL_GREEN : COL_AMBER)
            fill_rect(r, 28, ey, 796, 44, COL_BG)
            stroke_rect(r, 28, ey, 796, 44, COL_BORDER)
            draw_text(r, 38, ey + 6, fmt.tprintf("EV#%03d T+%dd [%v] %s",
                ev.seq, (ev.occurred_s - ws.u.epoch_s) / 86400, ev.kind, ev.headline[:min(len(ev.headline), 54)]), ec)
            draw_text(r, 38, ey + 24, ev.detail[:min(len(ev.detail), 90)], COL_TEXT)
            ey += 50
        }
    }

    // Right Pane: Rival & Cooperative Space Agencies (from Astra 6.3 dossiers!)
    draw_panel(r, 848, 86, 496, 710, "KNOWN SPACE AGENCIES & RELAY CONSORTIA (0RB1T.DEV)", COL_CYAN)
    ay := f32(124)
    for ag_p in sim.RIVAL_AGENCIES {
        draw_text(r, 860, ay, fmt.tprintf("%-10s %s", ag_p.callsign[:min(len(ag_p.callsign), 10)], ag_p.full_name[:min(len(ag_p.full_name), 38)]), COL_AMBER)
        draw_text(r, 860, ay + 14, fmt.tprintf(" Focus: %s", ag_p.specialty[:min(len(ag_p.specialty), 48)]), COL_CYAN)
        draw_text(r, 860, ay + 28, fmt.tprintf(" Relay: %s", ag_p.relay_policy[:min(len(ag_p.relay_policy), 48)]), COL_DIM)
        ay += 52
        if ay > 750 { break }
    }
}
