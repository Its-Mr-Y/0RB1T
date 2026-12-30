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
    // Interactive 3D camera + target follow-zoom state
    focus_obj_id:      u64,
    cam_yaw:           f64,
    cam_pitch:         f64,
    cam_dist_km:       f64,
    grid_on:           bool,
    orbits_on:         bool,
    dragging:          bool,
    drag_moved:        bool,
    last_mx:           f32,
    last_my:           f32,
    catlog_filter:     int, // -1 = ALL, 0..8 = Object_Kind
    catlog_page:       int,
    archive_filter:    int, // -1 = ALL, else Emergent_Event_Kind
    traject_dest:        sim.Body_ID,
    traject_aerocapture: bool,
    traject_peri_alt_km: f64,
    traject_assist_body: sim.Body_ID,
    clock_policy:        sim.Sim_Clock_Policy,
    porkchop_dest:       sim.Body_ID,
    porkchop_day:        i64,
    porkchop_cache:      sim.Porkchop_Grid,
    launch_bp:           sim.Spacecraft_Blueprint,
    launch_target:       sim.Body_ID,
    last_message:        string,
    // Hit targets for clicking plotted objects in TRACK or rows in CATLOG
    map_hits:            [dynamic]struct{ x, y: f32, obj_id: u64 },
}

kind_color :: proc(k: sim.Object_Kind) -> Color {
    // Strictly monochrome with surgical signal-orange ONLY for anomalies/UNIDs
    switch k {
    case .Unidentified_Object:  return COL_AMBER
    case .Space_Debris:         return COL_DIM
    case .Artificial_Satellite, .Asteroid, .Comet, .Derelict_Spacecraft,
         .Space_Station, .Player_Probe, .Natural_Moon:
        return COL_TEXT
    }
    return COL_TEXT
}

track_preset_defaults :: proc(v: Track_View) -> (body: sim.Body_ID, dist_km: f64, local_only: bool) {
    switch v {
    case .Solar_Full:     return .Sun,     48.0 * sim.AU_KM, false
    case .Inner_System:   return .Sun,     3.1 * sim.AU_KM,  false
    case .Belt_Jupiter:   return .Sun,     10.5 * sim.AU_KM, false
    case .Earth_LEO:      return .Earth,   24_000.0,         true
    case .Luna_System:    return .Moon,    10_500.0,         true
    case .Mars_System:    return .Mars,    32_000.0,         true
    case .Jupiter_System: return .Jupiter, 2_700_000.0,      true
    }
    return .Earth, 24_000.0, true
}

ws_set_track_view :: proc(ws: ^Workstation, v: Track_View) {
    ws.track_view = v
    ws.focus_obj_id = 0
    _, d, _ := track_preset_defaults(v)
    ws.cam_dist_km = d
    ws.cam_yaw = 0.72
    ws.cam_pitch = 0.44
}

ws_focus_object :: proc(ws: ^Workstation, obj_id: u64) {
    obj, ok := sim.universe_find_object(&ws.u, obj_id)
    if !ok || !obj.alive { return }
    ws.selected_obj_id = obj.id
    ws.focus_obj_id = obj.id
    if obj.kind == .Natural_Moon {
        ws.cam_dist_km = sim.SOLAR_BODIES[obj.moon_body].radius_km * 3.8
        ws.cam_yaw = -1.2
        ws.cam_pitch = 0.24
    } else if obj.kind == .Asteroid || obj.kind == .Comet {
        ws.cam_dist_km = clamp(max(0.5, obj.radius_m / 1000.0) * 6.5, 3.0, 180.0)
        ws.cam_yaw = -1.35
        ws.cam_pitch = 0.22
    } else if obj.kind == .Space_Station {
        ws.cam_dist_km = 0.72
        ws.cam_yaw = -math.PI * 0.5
        ws.cam_pitch = 0.30
    } else {
        ws.cam_dist_km = 0.28
        ws.cam_yaw = -math.PI * 0.5
        ws.cam_pitch = 0.34
    }
    ws.last_message = fmt.tprintf("3D follow-cam locked to %s. Drag to rotate 3D · Scroll to zoom · ESC to release.",
        sim.universe_visible_name(&ws.u, ws.ag.id, obj^))
}

v3_dot_l :: proc(a, b: sim.Vec3) -> f64 { return a.x*b.x + a.y*b.y + a.z*b.z }
v3_cross_l :: proc(a, b: sim.Vec3) -> sim.Vec3 {
    return {a.y*b.z - a.z*b.y, a.z*b.x - a.x*b.z, a.x*b.y - a.y*b.x}
}
v3_norm_l :: proc(a: sim.Vec3) -> sim.Vec3 {
    l := sim.v3_len(a)
    if l < 1e-12 { return {1, 0, 0} }
    return {a.x / l, a.y / l, a.z / l}
}

// =========================================================================
// APP 1: TRACK -- True 3D Orbital Visualization + Target Follow-Zoom
// =========================================================================
render_track :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    clear(&ws.map_hits)
    // Left 3D Space Viewport (16..956, y 78..732)
    mx :: f32(16)
    my :: f32(78)
    mw :: f32(940)
    mh :: f32(652)
    fill_rect(r, mx, my, mw, mh, COL_BG)
    stroke_rect(r, mx, my, mw, mh, COL_BORDER)

    // Viewport top-left title & top-right Grid / Orbits / Reset 3D / Exit Follow buttons
    focus_obj, has_focus := sim.universe_find_object(&ws.u, ws.focus_obj_id)
    if has_focus && !focus_obj.alive {
        ws.focus_obj_id = 0
        has_focus = false
    }
    vp_hdr := has_focus ? fmt.tprintf("%s  /  LIVE 3D FOLLOW", sim.universe_visible_name(&ws.u, ws.ag.id, focus_obj^)) : fmt.tprintf("%v  /  3D PASS PROFILE", ws.track_view)
    draw_text(r, mx + 12, my + 10, vp_hdr, COL_TEXT)
    wx_lbl := fmt.tprintf("KP %.1f %s | CONJ %d",
        ws.es.weather.kp_index,
        ws.es.weather.storm_active ? "STORM" : "QUIET",
        len(ws.es.warnings))
    draw_text(r, mx + 365, my + 10, wx_lbl, ws.es.weather.storm_active || len(ws.es.warnings) > 0 ? COL_AMBER : COL_DIM)

    add_btn(btns, mx + mw - 76,  my + 6, 68, 22, ws.grid_on ? "Grid on" : "Grid off", "toggle_grid", ws.grid_on)
    add_btn(btns, mx + mw - 166, my + 6, 86, 22, ws.orbits_on ? "Orbits on" : "Orbits", "toggle_orbits", ws.orbits_on)
    add_btn(btns, mx + mw - 248, my + 6, 78, 22, "Reset 3D", "reset_3d", false)
    if has_focus {
        add_btn(btns, mx + mw - 348, my + 6, 96, 22, "Exit Follow", "exit_focus", true)
    }

    // Calibrated ruler ticks across viewport top (reference signature)
    set_col(r, COL_BORDER)
    for tx := mx + 12; tx < mx + mw - 12; tx += 10 {
        tick_h := int(tx - mx - 12) % 50 == 0 ? f32(7) : f32(4)
        sdl.RenderLine(r, tx, my + 32, tx, my + 32 + tick_h)
    }

    // Camera preset buttons inside upper-left below ruler
    views := []struct{ v: Track_View, lbl, id: string }{
        {.Earth_LEO,      "EARTH LEO", "tv_earth"},
        {.Luna_System,    "LUNA",      "tv_luna"},
        {.Mars_System,    "MARS",      "tv_mars"},
        {.Jupiter_System, "JUPITER",   "tv_jup"},
        {.Inner_System,   "INNER",     "tv_inner"},
        {.Belt_Jupiter,   "BELT+JUP",  "tv_belt"},
        {.Solar_Full,     "SOLAR",     "tv_solar"},
    }
    vx := mx + 12
    for v in views {
        add_btn(btns, vx, my + 44, 84, 20, v.lbl, v.id, !has_focus && ws.track_view == v.v)
        vx += 88
    }

    // Subtle `+` crosshair registration grid when Grid on
    if ws.grid_on {
        set_col(r, COL_GRID)
        for gx := mx + 28; gx < mx + mw - 16; gx += 46 {
            for gy := my + 74; gy < my + mh - 36; gy += 46 {
                sdl.RenderLine(r, gx - 3, gy, gx + 3, gy)
                sdl.RenderLine(r, gx, gy - 3, gx, gy + 3)
            }
        }
    }

    // Precompute all 19 Solar System body positions ONCE per frame (avoids 1,540+ redundant Kepler solves!)
    body_pos: [sim.Body_ID]sim.Vec3
    for b_id in sim.Body_ID {
        body_pos[b_id], _ = sim.body_heliocentric_state(b_id, ws.u.now_s)
    }

    // 3D Camera Basis
    center_body, _, local_only := track_preset_defaults(ws.track_view)
    pivot_helio: sim.Vec3
    ux := sim.Vec3{1, 0, 0}
    uy := sim.Vec3{0, 1, 0}
    uz := sim.Vec3{0, 0, 1}
    focus_rel_p, focus_rel_v: sim.Vec3

    if has_focus {
        center_body = focus_obj.orbit.parent
        local_only = center_body != .Sun
        focus_rel_p, focus_rel_v = sim.kepler_to_state(focus_obj.orbit, ws.u.now_s)
        pivot_helio = sim.v3_add(body_pos[center_body], focus_rel_p)
        if focus_obj.orbit.parent != .Sun && focus_obj.kind != .Natural_Moon {
            uz = v3_norm_l(focus_rel_p)
            v_tan := sim.v3_sub(focus_rel_v, sim.v3_scale(uz, v3_dot_l(focus_rel_v, uz)))
            ux = v3_norm_l(v_tan)
            uy = v3_cross_l(uz, ux)
        }
    } else {
        pivot_helio = body_pos[center_body]
    }

    cp := math.cos(ws.cam_pitch)
    sp := math.sin(ws.cam_pitch)
    cy := math.cos(ws.cam_yaw)
    sy := math.sin(ws.cam_yaw)
    lx := ws.cam_dist_km * cp * cy
    ly := ws.cam_dist_km * cp * sy
    lz := ws.cam_dist_km * sp
    cam_off := sim.Vec3{
        lx*ux.x + ly*uy.x + lz*uz.x,
        lx*ux.y + ly*uy.y + lz*uz.y,
        lx*ux.z + ly*uy.z + lz*uz.z,
    }
    fwd := v3_norm_l(sim.v3_scale(cam_off, -1.0))
    right := v3_norm_l(v3_cross_l(fwd, uz))
    up := v3_cross_l(right, fwd)
    focal := f64(min(mw, mh) * 0.5) / math.tan(22.0 * sim.DEG2RAD)
    near_clip := max(0.001, ws.cam_dist_km * 0.002)
    vcx := mx + mw * 0.5
    vcy := my + mh * 0.5

    project_3d :: proc(rel, cam_off, fwd, right, up: sim.Vec3, focal, near_clip: f64, vcx, vcy: f32) -> (sx, sy: f32, z: f64, ok: bool) {
        d := sim.v3_sub(rel, cam_off)
        cz := v3_dot_l(d, fwd)
        if cz <= near_clip { return 0, 0, 0, false }
        cx := v3_dot_l(d, right)
        cyv := v3_dot_l(d, up)
        return vcx + f32((cx / cz) * focal), vcy - f32((cyv / cz) * focal), cz, true
    }

    // Draw planetary/moon bodies in 3D
    for b_id in sim.Body_ID {
        b := sim.SOLAR_BODIES[b_id]
        if local_only && b_id != center_body && b.parent != center_body { continue }
        bp := body_pos[b_id]
        rel := sim.v3_sub(bp, pivot_helio)
        // Draw 3D orbital ellipse around center_body
        if ws.orbits_on && b_id != center_body && b.parent == center_body && (!has_focus || ws.cam_dist_km > 80.0) {
            per := sim.kepler_period_s(b.orbit)
            par_p := body_pos[center_body]
            set_col(r, Color{48, 52, 56, 255})
            prev_ok := false
            px0, py0: f32
            for seg in 0..=64 {
                ts := ws.u.now_s + i64(f64(seg) / 64.0 * per)
                rp, _ := sim.kepler_to_state(b.orbit, ts)
                sx, sy, _, ok := project_3d(sim.v3_sub(sim.v3_add(par_p, rp), pivot_helio), cam_off, fwd, right, up, focal, near_clip, vcx, vcy)
                if ok && prev_ok && sx >= mx && sx <= mx + mw && sy >= my + 40 && sy <= my + mh - 24 {
                    sdl.RenderLine(r, px0, py0, sx, sy)
                }
                px0, py0, prev_ok = sx, sy, ok
            }
        }
        // Project body sphere (or sweeping planetary horizon arc when in close focus!)
        d_vec := sim.v3_sub(rel, cam_off)
        dist := sim.v3_len(d_vec)
        if dist <= b.radius_km * 1.001 { continue }
        sx, sy, cz, ok := project_3d(rel, cam_off, fwd, right, up, focal, near_clip, vcx, vcy)
        if ok && dist > b.radius_km * 2.1 {
            rad_px := f32((b.radius_km / cz) * focal)
            draw_r := clamp(rad_px, b_id == .Sun ? 5.0 : 3.5, 220.0)
            if sx >= mx - draw_r && sx <= mx + mw + draw_r && sy >= my + 34 - draw_r && sy <= my + mh + draw_r {
                draw_shaded_sphere(r, sx, sy, draw_r)
                if sx > mx + 10 && sx < mx + mw - 70 && sy > my + 42 && sy < my + mh - 32 && draw_r < 110 {
                    draw_text(r, sx + min(draw_r, 26) + 6, sy - 4, b.name, COL_DIM)
                }
            }
        } else if has_focus && b_id == center_body {
            // Sweeping low-orbit horizon limb across lower viewport!
            fill_rect(r, mx + 1, my + mh * 0.68, mw - 2, mh * 0.32 - 24, Color{42, 45, 47, 255})
            draw_circle(r, vcx, my + mh + 260, 440, COL_TEXT, false, 96)
            draw_text(r, mx + mw * 0.44, my + mh * 0.78, fmt.tprintf("[%s HORIZON LIMB]", b.name), COL_TEXT)
        }
    }

    // Plot key Lagrange points (Sun-Earth L4/L5 in heliocentric views, Earth-Moon L2 in cislunar views)
    lag_markers := [3]struct{ p, s: sim.Body_ID, lid: sim.Lagrange_ID, lbl: string }{
        {.Sun,   .Earth, .L4, "SE-L4"},
        {.Sun,   .Earth, .L5, "SE-L5"},
        {.Earth, .Moon,  .L2, "EM-L2"},
    }
    for lm in lag_markers {
        if local_only && lm.p != center_body && lm.s != center_body { continue }
        if !local_only && lm.p != .Sun { continue }
        if ls, ok_ls := sim.compute_lagrange_state(lm.p, lm.s, lm.lid, ws.u.now_s); ok_ls {
            sx, sy, _, ok_p := project_3d(sim.v3_sub(ls.pos_helio_km, pivot_helio), cam_off, fwd, right, up, focal, near_clip, vcx, vcy)
            if ok_p && sx >= mx + 12 && sx <= mx + mw - 48 && sy >= my + 70 && sy <= my + mh - 30 {
                draw_diamond(r, sx, sy, 4, COL_DIM, false)
                draw_text(r, sx + 7, sy - 4, lm.lbl, COL_DIM)
            }
        }
    }

    // Selected object's 3D past solid ivory arc (LAST FIX) + future dashed signal-orange arc + growing uncertainty search arc
    if sel_obj, ok_sel := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok_sel && sel_obj.alive && ws.orbits_on {
        per := sim.kepler_period_s(sel_obj.orbit)
        par_p, _ := sim.body_heliocentric_state(sel_obj.orbit.parent, ws.u.now_s)
        _, sv := sim.kepler_to_state(sel_obj.orbit, ws.u.now_s)
        spd := max(0.05, sim.v3_len(sv))
        arc_span := (has_focus && focus_obj.id == sel_obj.id && ws.cam_dist_km < 2500.0) ? clamp((ws.cam_dist_km * 4.5) / spd, 20.0, max(60.0, per * 0.4)) : (per > 0 ? per * 0.45 : 86400.0 * 10.0)

        // Past solid warm ivory
        set_col(r, COL_TEXT)
        prev_ok := false
        px0, py0: f32
        for i := -40; i <= 0; i += 1 {
            ts := ws.u.now_s + i64(f64(i) / 40.0 * arc_span)
            rp, _ := sim.kepler_to_state(sel_obj.orbit, ts)
            sx, sy, _, ok := project_3d(sim.v3_sub(sim.v3_add(par_p, rp), pivot_helio), cam_off, fwd, right, up, focal, near_clip, vcx, vcy)
            if ok && prev_ok && sx >= mx + 2 && sx <= mx + mw - 2 && sy >= my + 38 && sy <= my + mh - 26 {
                sdl.RenderLine(r, px0, py0, sx, sy)
            }
            px0, py0, prev_ok = sx, sy, ok
        }
        // Future dashed signal orange (#E27D4C)
        set_col(r, COL_AMBER)
        prev_ok = false
        for i := 0; i <= 40; i += 1 {
            ts := ws.u.now_s + i64(f64(i) / 40.0 * arc_span)
            rp, _ := sim.kepler_to_state(sel_obj.orbit, ts)
            sx, sy, _, ok := project_3d(sim.v3_sub(sim.v3_add(par_p, rp), pivot_helio), cam_off, fwd, right, up, focal, near_clip, vcx, vcy)
            if ok && prev_ok && (i % 2 == 1) && sx >= mx + 2 && sx <= mx + mw - 2 && sy >= my + 38 && sy <= my + mh - 26 {
                sdl.RenderLine(r, px0, py0, sx, sy)
            }
            px0, py0, prev_ok = sx, sy, ok
        }

        // Growing orbit uncertainty search ribbon ([-2sigma .. +2sigma]) when track has drifted
        know_sel := sim.universe_get_knowledge(&ws.u, ws.ag.id, sel_obj.id)
        if know_sel.along_track_sigma_km > 20.0 || know_sel.sigma_km > 25.0 {
            sarc := sim.compute_search_arc(sel_obj^, know_sel, ws.u.now_s)
            if sarc.point_count >= 2 {
                set_col(r, sarc.is_lost_track ? COL_RED : COL_AMBER)
                prev_ok = false
                for si in 0..<sarc.point_count {
                    sx, sy, _, ok := project_3d(sim.v3_sub(sarc.points_helio[si], pivot_helio), cam_off, fwd, right, up, focal, near_clip, vcx, vcy)
                    if ok && prev_ok && sx >= mx + 4 && sx <= mx + mw - 4 && sy >= my + 68 && sy <= my + mh - 30 {
                        sdl.RenderLine(r, px0, py0 - 2, sx, sy - 2)
                        sdl.RenderLine(r, px0, py0 + 2, sx, sy + 2)
                    }
                    px0, py0, prev_ok = sx, sy, ok
                }
            }
        }
    }

    // Plot all tracked 3D objects using cached parent positions
    plotted := 0
    for obj in ws.u.objects {
        if !obj.alive { continue }
        if local_only && obj.orbit.parent != center_body && obj.id != ws.selected_obj_id { continue }
        rp_obj, _ := sim.kepler_to_state(obj.orbit, ws.u.now_s)
        op := sim.v3_add(body_pos[obj.orbit.parent], rp_obj)
        sx, sy, _, ok := project_3d(sim.v3_sub(op, pivot_helio), cam_off, fwd, right, up, focal, near_clip, vcx, vcy)
        if !ok || sx < mx + 4 || sx > mx + mw - 4 || sy < my + 68 || sy > my + mh - 30 { continue }
        plotted += 1
        col := kind_color(obj.kind)
        is_sel := obj.id == ws.selected_obj_id

        if has_focus && obj.id == focus_obj.id && ws.cam_dist_km < 120.0 {
            // 3D wireframe close-up spacecraft / station silhouette
            stroke_rect(r, sx - 16, sy - 10, 32, 20, COL_TEXT)
            stroke_rect(r, sx - 44, sy - 6, 26, 12, COL_DIM)
            stroke_rect(r, sx + 18, sy - 6, 26, 12, COL_DIM)
            set_col(r, COL_AMBER)
            sdl.RenderLine(r, sx + 16, sy, sx + 64, sy)
            draw_text(r, sx + 68, sy - 4, fmt.tprintf("+V %.2f km/s", sim.v3_len(focus_rel_v)), COL_AMBER)
            draw_text(r, sx - 28, sy - 24, sim.universe_visible_name(&ws.u, ws.ag.id, obj), COL_TEXT)
        } else {
            #partial switch obj.kind {
            case .Player_Probe:
                draw_diamond(r, sx, sy, 4, obj.in_safe_mode || obj.rad_fault ? COL_AMBER : col, true)
                if obj.owner_agency == ws.ag.id && !is_sel {
                    draw_text(r, sx + 7, sy - 4, obj.designation, COL_TEXT)
                }
            case .Space_Station:
                fill_rect(r, sx - 2, sy - 2, 4, 4, col)
                stroke_rect(r, sx - 5, sy - 5, 10, 10, col)
            case .Unidentified_Object:
                draw_diamond(r, sx, sy, 4, COL_AMBER, false)
            case .Derelict_Spacecraft:
                draw_diamond(r, sx, sy, 3.5, COL_DIM, false)
            case .Comet:
                set_col(r, col)
                sdl.RenderLine(r, sx, sy, sx + 6, sy - 4)
                fill_rect(r, sx - 1.5, sy - 1.5, 3, 3, col)
            case .Artificial_Satellite:
                fill_rect(r, sx - 1.5, sy - 1.5, 3, 3, obj.health_pct < 70 ? COL_AMBER : col)
            case .Space_Debris:
                fill_rect(r, sx - 1, sy - 1, 2, 2, COL_DIM)
            case .Asteroid:
                fill_rect(r, sx - 1, sy - 1, 2.5, 2.5, col)
            case .Natural_Moon:
                draw_circle(r, sx, sy, 5, COL_DIM, false, 16)
            }
            if is_sel {
                stroke_rect(r, sx - 7, sy - 7, 14, 14, COL_TEXT)
                vis := sim.universe_visible_name(&ws.u, ws.ag.id, obj)
                draw_text(r, clamp(sx + 10, mx + 8, mx + mw - 120), clamp(sy - 14, my + 70, my + mh - 34), vis, COL_TEXT)
            }
        }
        if len(ws.map_hits) < 800 {
            append(&ws.map_hits, struct{ x, y: f32, obj_id: u64 }{sx, sy, obj.id})
        }
    }

    // Bottom viewport legend bar (exact match to reference: [] LAST FIX  |  - - PREDICTED  |  3D SCALE)
    fill_rect(r, mx + 1, my + mh - 24, mw - 2, 23, COL_HEADER)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, mx, my + mh - 24, mx + mw, my + mh - 24)
    draw_text(r, mx + 12, my + mh - 16, "[] LAST FIX", COL_TEXT)
    draw_text(r, mx + 260, my + mh - 16, "- - PREDICTED / 2-SIGMA ARC", COL_AMBER)
    draw_text(r, mx + mw - 328, my + mh - 16, fmt.tprintf("3D TRACKS: %d  DRAG=ORBIT  SCROLL=ZOOM", plotted), COL_DIM)

    // Right Technical Telemetry Inspector Pane (964..1344, y 78..732)
    draw_panel(r, 964, 78, 380, 652, "TELEMETRY INSPECTOR", COL_BORDER)
    if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
        vis_name := sim.universe_visible_name(&ws.u, ws.ag.id, obj^)
        know := sim.universe_get_knowledge(&ws.u, ws.ag.id, obj.id)
        e_pos, _ := sim.body_heliocentric_state(.Earth, ws.u.now_s)
        o_pos, _ := sim.resolve_object_heliocentric_pos(obj^, ws.u.now_s)
        o_rp, o_rv := sim.kepler_to_state(obj.orbit, ws.u.now_s)
        par := sim.SOLAR_BODIES[obj.orbit.parent]
        alt_km := max(0.0, sim.v3_len(o_rp) - par.radius_km)
        lt_s := sim.light_time_seconds(e_pos, o_pos)
        per_h := sim.kepler_period_s(obj.orbit) / 3600.0
        j2r := sim.compute_j2_rates(obj.orbit)
        spin := sim.analyze_object_spin(obj^)
        tier := sim.classify_mission_tier(obj.orbit)
        pt := sim.evaluate_power_thermal(obj^, ws.u.now_s)

        draw_text(r, 978, 112, vis_name[:min(len(vis_name), 20)], COL_TEXT, 1.25)
        st_lbl := obj.rad_fault ? "RAD FAULT" : (obj.in_safe_mode ? "SAFE MODE" : (has_focus && focus_obj.id == obj.id ? "3D LOCK" : (obj.health_pct < 70 ? "DEGRADED" : "LINK UP")))
        draw_text(r, 1252, 116, st_lbl, obj.rad_fault || obj.in_safe_mode || obj.health_pct < 70 ? COL_AMBER : COL_TEXT)
        set_col(r, COL_BORDER)
        sdl.RenderLine(r, 978, 134, 1330, 134)

        draw_text(r, 978, 144, "Class / Tier", COL_DIM)
        draw_text(r, 1122, 144, fmt.tprintf("%s | %s", know.level >= .Identified ? sim.object_kind_label(obj.kind) : "UNID", sim.mission_tier_label(tier)[:min(len(sim.mission_tier_label(tier)), 15)]), COL_TEXT)
        draw_text(r, 978, 162, "Parent / Alt", COL_DIM)
        draw_text(r, 1122, 162, fmt.tprintf("%s / %s", par.name, alt_km >= 1e6 ? fmt.tprintf("%.2f AU", alt_km / sim.AU_KM) : fmt.tprintf("%.0f km", alt_km)), COL_TEXT)
        draw_text(r, 978, 180, "Speed / 1-Way", COL_DIM)
        draw_text(r, 1122, 180, fmt.tprintf("%.2f km/s | %s", sim.v3_len(o_rv), lt_s < 120 ? fmt.tprintf("%.1fs", lt_s) : fmt.tprintf("%.1fm", lt_s / 60.0)), COL_TEXT)
        draw_text(r, 978, 198, "Period / Sigma", COL_DIM)
        draw_text(r, 1122, 198, fmt.tprintf("%.1fh | +/-%.1f km", per_h, max(know.sigma_km, know.along_track_sigma_km)), know.along_track_sigma_km > 500.0 ? COL_AMBER : COL_TEXT)
        draw_text(r, 978, 216, "J2 Nodal Drift", COL_DIM)
        draw_text(r, 1122, 216, fmt.tprintf("%+.2f deg/d (J2)", j2r.d_lan_deg_day), COL_TEXT)
        draw_text(r, 978, 234, "Power / Shadow", COL_DIM)
        draw_text(r, 1122, 234, fmt.tprintf("%.0fW %s | %.0fK", pt.generated_w, pt.in_eclipse ? "ECLIPSE" : "SUNLIT", pt.eq_temp_k), pt.in_eclipse ? COL_AMBER : COL_TEXT)
        draw_text(r, 978, 252, "Spin / Attitude", COL_DIM)
        spin_txt := spin.is_tumbling ? fmt.tprintf("TUMBLING (%.0fs)", spin.period_s) : (spin.period_s > 0.0 ? fmt.tprintf("SPIN %.0fs %s", spin.period_s, spin.equator_shedding ? "SHED" : "") : "3-AXIS STABLE")
        draw_text(r, 1122, 252, spin_txt, spin.is_tumbling || spin.equator_shedding ? COL_AMBER : COL_TEXT)
        draw_text(r, 978, 270, "Health / Rad", COL_DIM)
        draw_text(r, 1122, 270, fmt.tprintf("%.0f%% | %.1f krad", obj.health_pct, obj.rad_dose_krad), obj.health_pct < 70 || obj.rad_fault ? COL_AMBER : COL_TEXT)

        set_col(r, COL_BORDER)
        sdl.RenderLine(r, 978, 290, 1330, 290)
        draw_text(r, 978, 298, fmt.tprintf("ACQUISITION LVL %d/4  |  CONJ WARNINGS: %d", int(know.level), len(ws.es.warnings)), COL_TEXT)

        // Primary inverted-ivory CTA button matching SIMULATE UPLINK
        is_f := has_focus && focus_obj.id == obj.id
        add_btn(btns, 978, 320, 352, 32, is_f ? "RELEASE 3D FOLLOW" : "ZOOM TO TARGET IN 3D", "toggle_focus", true)
        add_btn(btns, 978, 360, 172, 28, "OBSERVE / FIX",     "act_observe",  false)
        add_btn(btns, 1158, 360, 172, 28, "CLASSIFY / ASSAY", "act_survey",   false)
        add_btn(btns, 978, 396, 112, 26, "SPECTRA",           "jump_spectra", false)
        add_btn(btns, 1098, 396, 112, 26, "TRAJECT",          "jump_traject", false)
        add_btn(btns, 1218, 396, 112, 26, "DOSSIER",          "jump_catlog",  false)

        // Station Log below
        set_col(r, COL_BORDER)
        sdl.RenderLine(r, 978, 434, 1330, 434)
        draw_text(r, 978, 444, fmt.tprintf("STATION LOG  (%d EVENTS)", len(ws.u.events)), COL_DIM)
        if len(ws.u.events) == 0 {
            draw_wrapped(r, 978, 466, "No anomalies logged yet. Click Step forward (+12h) below to observe collisions, solar storms, and gravity encounters.", COL_DIM, 42, 15.0, 4)
        } else {
            start := max(0, len(ws.u.events) - 5)
            ey := f32(466)
            for i := len(ws.u.events) - 1; i >= start; i -= 1 {
                ev := ws.u.events[i]
                ec := ev.kind == .Satellite_Collision || ev.kind == .Radiation_Fault ? COL_RED : (ev.kind == .Gravity_Perturbation || ev.kind == .Solar_Storm || ev.kind == .Missed_Capture ? COL_AMBER : COL_TEXT)
                draw_text(r, 978, ey, fmt.tprintf("#%d %s", ev.seq, ev.headline[:min(len(ev.headline), 39)]), ec)
                draw_text(r, 978, ey + 14, ev.detail[:min(len(ev.detail), 42)], COL_DIM)
                ey += 46
            }
        }
    }
}

// =========================================================================
// APP 2: CATLOG -- Searchable Celestial Object Database (All 9 Classes)
// =========================================================================
render_catlog :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 78, 860, 652, "CATLOG // SOLAR SYSTEM OBJECT DATABASE (ALL 9 TRACKED CLASSES)", COL_CYAN)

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

    per_page :: 19
    max_page := max(0, (len(matched) - 1) / per_page)
    ws.catlog_page = clamp(ws.catlog_page, 0, max_page)
    start := ws.catlog_page * per_page
    end := min(len(matched), start + per_page)

    ry := f32(178)
    for mi := start; mi < end; mi += 1 {
        obj := ws.u.objects[matched[mi]]
        is_sel := obj.id == ws.selected_obj_id
        if is_sel {
            fill_rect(r, 26, ry - 2, 840, 24, COL_TEXT)
            stroke_rect(r, 26, ry - 2, 840, 24, COL_TEXT)
        } else if (mi - start) % 2 == 1 {
            fill_rect(r, 26, ry - 2, 840, 24, Color{16, 19, 21, 255})
        }
        vis := sim.universe_visible_name(&ws.u, ws.ag.id, obj)
        know := sim.universe_get_knowledge(&ws.u, ws.ag.id, obj.id)
        cls := know.level >= .Identified ? sim.object_kind_label(obj.kind) : "UNID"
        row := fmt.tprintf("%-5d  %-15s  %-4s  %-8s  %13.0f  %.4f  %-16v  %3.0f%%",
            obj.id, vis[:min(len(vis), 15)], cls,
            sim.SOLAR_BODIES[obj.orbit.parent].name[:min(len(sim.SOLAR_BODIES[obj.orbit.parent].name), 8)],
            obj.orbit.a_km, obj.orbit.e, know.level, obj.health_pct)
        draw_text(r, 34, ry + 5, row, is_sel ? COL_BG : kind_color(obj.kind))
        add_btn(btns, 780, ry, 78, 20, "SELECT", fmt.tprintf("sel_%d", obj.id), is_sel, COL_BORDER_HI)
        ry += 26
    }

    draw_text(r, 34, 706, fmt.tprintf("MATCHING OBJECTS: %d   |   PAGE %d / %d   |   200 ASTRA-6.3 DOSSIERS LOADED",
        len(matched), ws.catlog_page + 1, max_page + 1), COL_DIM)

    // Right Dossier & Direct Action Panel
    draw_panel(r, 888, 78, 456, 652, "INTELLIGENCE DOSSIER & OBJECT OPERATIONS", COL_AMBER)
    if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
        vis := sim.universe_visible_name(&ws.u, ws.ag.id, obj^)
        know := sim.universe_get_knowledge(&ws.u, ws.ag.id, obj.id)
        tier := sim.classify_mission_tier(obj.orbit)
        spin := sim.analyze_object_spin(obj^)
        access := sim.check_physical_operation_access(&ws.u, ws.ag.id, obj^, ws.u.now_s)

        draw_text(r, 902, 114, fmt.tprintf("%s  (ID #%d)", vis[:min(len(vis), 20)], obj.id), COL_AMBER, 1.2)
        draw_text(r, 902, 136, fmt.tprintf("CLASS: %v | TIER: %s", obj.kind, sim.mission_tier_label(tier)), COL_CYAN)
        draw_text(r, 902, 154, fmt.tprintf("KNOW: %v | SIGMA: %.1f km | SPIN: %s",
            know.level, max(know.sigma_km, know.along_track_sigma_km),
            spin.is_tumbling ? "TUMBLING" : (spin.equator_shedding ? "FAST/POLE-ONLY" : "NOMINAL")),
            spin.is_tumbling || spin.equator_shedding ? COL_AMBER : COL_TEXT)
        acc_txt := access.allowed ? (access.via_leo_tug ? "OPS ACCESS: LEO COMMERCIAL TUG ($140k)" : fmt.tprintf("OPS ACCESS: LOCAL CRAFT #%d ON-STATION", access.craft_id)) : "OPS ACCESS: NO CRAFT IN ZONE (LAUNCH REQ)"
        draw_text(r, 902, 172, acc_txt, access.allowed ? COL_GREEN : COL_AMBER)
        draw_text(r, 902, 190, fmt.tprintf("DISCOVERED: %s", len(obj.discovered_by) > 0 ? obj.discovered_by : "UNCLAIMED (FIRST-TO-CATALOG BONUS)"), COL_DIM)

        // Show matching Astra-6.3 dossier!
        fill_rect(r, 900, 210, 432, 184, COL_BG)
        stroke_rect(r, 900, 210, 432, 184, COL_BORDER_HI)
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
            draw_wrapped(r, 910, 240, "Tracked continuously by Solar System surveillance radar. Use operations below to observe, salvage, mine, service, detumble, or intercept.", COL_TEXT, 50, 15.0, 4)
        }

        // Action matrix covering all 9 object verbs + detumble + cooperative triangulation!
        draw_text(r, 902, 404, "DIRECT WORKSTATION COMMANDS (PHYSICAL PRESENCE):", COL_CYAN)
        add_btn(btns, 902,  424, 210, 28, "OBSERVE / TRACK",        "act_observe",     false, COL_CYAN)
        add_btn(btns, 1120, 424, 210, 28, "CLASSIFY / SURVEY",      "act_survey",      false, COL_GREEN)
        add_btn(btns, 902,  458, 210, 28, "SERVICE SAT / MINE",     "act_service",     false, COL_AMBER)
        add_btn(btns, 1120, 458, 210, 28, "KINETIC DEFLECT",        "act_redirect",    false, COL_RED)
        add_btn(btns, 902,  492, 210, 28, "SALVAGE / SAMPLE",       "act_salvage",     false, COL_AMBER)
        add_btn(btns, 1120, 492, 210, 28, "REPURPOSE / MAP+BUILD",  "act_repurpose",   false, COL_PURPLE)
        add_btn(btns, 902,  526, 210, 28, "DETUMBLE TARGET",        "act_detumble",    false, COL_AMBER)
        add_btn(btns, 1120, 526, 210, 28, "COOP TRIANGULATE",       "act_triangulate", false, COL_CYAN)
        add_btn(btns, 902,  562, 210, 26, "LOCATE IN TRACK",        "jump_track",      false, COL_BORDER_HI)
        add_btn(btns, 1120, 562, 210, 26, "OPEN IN SPECTRA",        "jump_spectra",    false, COL_BORDER_HI)

        draw_text(r, 902, 604, "LAST COMMAND RESPONSE:", COL_DIM)
        draw_wrapped(r, 902, 622, ws.last_message, COL_GREEN, 52, 15.0, 6)
    }
}

// =========================================================================
// APP 3: FLIGHT -- Active Fleet Command, Light-Time Telemetry & Autonomy
// =========================================================================
render_flight :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 78, 460, 652, "FLIGHT // AGENCY SPACECRAFT FLEET", COL_GREEN)
    y := f32(114)
    for obj in ws.u.objects {
        if !obj.alive || obj.owner_agency != ws.ag.id { continue }
        is_sel := obj.id == ws.selected_probe_id
        fill_rect(r, 28, y, 436, 62, is_sel ? COL_PANEL_ALT : COL_BG)
        stroke_rect(r, 28, y, 436, 62, is_sel ? COL_TEXT : (obj.rad_fault || obj.in_safe_mode ? COL_AMBER : COL_BORDER))
        badge := obj.rad_fault ? " [RAD FAULT]" : (obj.in_safe_mode ? " [SAFE]" : "")
        draw_text(r, 38, y + 8, fmt.tprintf("%s [%s] %s%s", obj.designation, sim.object_kind_label(obj.kind), sim.SOLAR_BODIES[obj.orbit.parent].name, badge), obj.rad_fault || obj.in_safe_mode ? COL_AMBER : COL_TEXT)
        bat_pct := obj.battery_cap_wh > 0.0 ? (obj.battery_wh / obj.battery_cap_wh) * 100.0 : 100.0
        draw_text(r, 38, y + 26, fmt.tprintf("dv=%.0fm/s  Bat=%.0f%%  Rad=%.1fkrad  HP=%.0f%%", obj.dv_budget_ms, bat_pct, obj.rad_dose_krad, obj.health_pct), COL_DIM)
        draw_text(r, 38, y + 44, fmt.tprintf("Prop: %v  Pwr: %v  Relay: %s", obj.propulsion, obj.power_source, obj.is_relay ? "ON" : "OFF"), COL_DIM)
        add_btn(btns, 382, y + 18, 72, 24, "CMD", fmt.tprintf("prb_%d", obj.id), is_sel, COL_GREEN)
        y += 70
        if y > 650 { break }
    }

    draw_panel(r, 488, 78, 856, 352, "LIGHT-TIME TELEMETRY, HAZARDS & PROGRAMMABLE AUTONOMY", COL_CYAN)
    if prb, ok := sim.universe_find_object(&ws.u, ws.selected_probe_id); ok {
        e_p, _ := sim.body_heliocentric_state(.Earth, ws.u.now_s)
        p_p, _ := sim.resolve_object_heliocentric_pos(prb^, ws.u.now_s)
        _, p_rel_v := sim.kepler_to_state(prb.orbit, ws.u.now_s)
        lt := sim.light_time_seconds(e_p, p_p)
        pt := sim.evaluate_power_thermal(prb^, ws.u.now_s)
        bat_pct := prb.battery_cap_wh > 0.0 ? clamp(prb.battery_wh / prb.battery_cap_wh, 0.0, 1.0) : 1.0

        draw_text(r, 504, 112, fmt.tprintf("VEHICLE: %s (%v / %v)", prb.designation, prb.propulsion, prb.power_source), COL_AMBER, 1.15)
        draw_text(r, 504, 134, fmt.tprintf("1-WAY LT: %.1fs (%.1fm) | FLUX: %.0f W/m2 | %s | T_eq: %.0fK | RAD: %.1f krad %s",
            lt, lt / 60.0, pt.solar_flux_w_m2, pt.in_eclipse ? "ECLIPSE" : "SUNLIT", pt.eq_temp_k, prb.rad_dose_krad,
            prb.rad_fault ? "[FAULT]" : (prb.in_safe_mode ? "[SAFE]" : "")),
            prb.rad_fault || prb.in_safe_mode || pt.in_eclipse ? COL_AMBER : COL_CYAN)
        draw_text(r, 504, 154, fmt.tprintf("ORBIT: %s a=%.0f km e=%.4f v=%.2f km/s | Prop: %.0f/%.0f kg%s",
            sim.SOLAR_BODIES[prb.orbit.parent].name, prb.orbit.a_km, prb.orbit.e, sim.v3_len(p_rel_v),
            prb.propellant_kg, prb.propellant_cap_kg, prb.cryo_propellant ? " [CRYO BOIL-OFF]" : ""), COL_TEXT)

        draw_bar(r, 504, 176, 264, 22, f32(prb.dv_budget_ms / 12000.0), COL_GREEN, fmt.tprintf("DV: %.0f m/s", prb.dv_budget_ms))
        draw_bar(r, 778, 176, 264, 22, f32(bat_pct), bat_pct < 0.25 ? COL_AMBER : COL_CYAN, fmt.tprintf("BAT: %.0f/%.0f Wh", prb.battery_wh, prb.battery_cap_wh))
        draw_bar(r, 1052, 176, 276, 22, f32(prb.health_pct / 100.0), prb.health_pct < 60 ? COL_AMBER : COL_GREEN, fmt.tprintf("HP: %.0f%% | TPS: %.0fkg", prb.health_pct, prb.heat_shield_kg))

        draw_text(r, 504, 210, "CLICK TO ARM / DISARM AUTONOMOUS FLIGHT RULES (RUNS OFFLINE ACROSS LIGHT-TIME):", COL_AMBER)
        rule_items := [5]struct{ flag: sim.Autonomy_Rule, lbl, id: string }{
            {.Auto_Capture_Burn,           "AUTO CAPTURE BURN (SOI Orbit Insertion)",   "aut_0"},
            {.Auto_Survey_On_Arrival,      "AUTO SURVEY ON ARRIVAL (Spectra + Fix)",    "aut_1"},
            {.Auto_Mine_And_Flag_Platinum, "AUTO MINE & FLAG PLATINUM (>=100 ppm)",     "aut_2"},
            {.Auto_Evade_Conjunction,      "AUTO EVADE CONJUNCTION (Pc >= 1e-4)",       "aut_3"},
            {.Auto_Low_Power_Safe_Mode,    "AUTO SAFE MODE & STORM REBOOST",            "aut_4"},
        }
        ry := f32(230)
        for ri in rule_items {
            armed := ri.flag in prb.autonomy_rules
            add_btn(btns, 504, ry, 58, 22, armed ? "ON" : "OFF", ri.id, armed)
            draw_text(r, 572, ry + 7, ri.lbl, armed ? COL_TEXT : COL_DIM)
            ry += 26
        }

        add_btn(btns, 504, 374, 200, 30, "PLOT IN TRAJECT",    "jump_traject",     false, COL_AMBER)
        add_btn(btns, 714, 374, 200, 30, "SEND RF MCC BURN",   "act_send_mcc",     false, COL_CYAN)
        add_btn(btns, 924, 374, 200, 30, "REFUEL AT DEPOT",    "act_refuel_depot", false, COL_GREEN)
        add_btn(btns, 1134, 374, 194, 30, "PING RIVAL PROBE",  "act_coop",         false, COL_CYAN)
    }

    // Bottom-Right split: Active Transfers & Signals (left) + Pre-Commit Offline Risk Forecaster (right)
    draw_panel(r, 488, 440, 444, 290, "TRANSFERS & RF LIGHT-TIME QUEUE", COL_AMBER)
    pending_cmds := 0
    for cmd in ws.es.cmd_queue { if !cmd.executed { pending_cmds += 1 } }
    if len(ws.es.transfers) == 0 && pending_cmds == 0 {
        draw_wrapped(r, 502, 476, "No transfers or in-flight RF commands. Open TRAJECT to plot a Lambert flight or click SEND RF MCC BURN above.", COL_DIM, 48, 15.0, 4)
    } else {
        ty := f32(474)
        for cmd in ws.es.cmd_queue {
            if cmd.executed { continue }
            rem_s := max(0, cmd.deliver_at_s - ws.u.now_s)
            draw_text(r, 500, ty, fmt.tprintf("[RF#%d->#%d] %v ETA %ds", cmd.id, cmd.probe_id, cmd.kind, rem_s), COL_AMBER)
            ty += 18
            if ty > 550 { break }
        }
        for tr in ws.es.transfers {
            rem_d := max(0.0, f64(tr.arrive_s - ws.u.now_s) / sim.DAY_S)
            tot_d := max(0.01, f64(tr.arrive_s - tr.depart_s) / sim.DAY_S)
            prog := tr.completed ? f32(1.0) : f32(clamp(1.0 - rem_d / tot_d, 0.0, 1.0))
            st := tr.missed_capture ? "MISSED" : (tr.completed ? "ARRIVED" : (tr.target_aerocapture ? "AERO" : "TRANSIT"))
            lbl := fmt.tprintf("TR#%d -> %s [%s %.1fd]", tr.id, sim.SOLAR_BODIES[tr.dest_body].name, st, rem_d)
            draw_bar(r, 500, ty, 420, 22, prog, tr.missed_capture ? COL_RED : (tr.completed ? COL_GREEN : COL_AMBER), lbl)
            ty += 28
            if ty > 696 { break }
        }
    }

    risks := sim.forecast_offline_risks(&ws.u, &ws.es, ws.ag.id, 24.0)
    draw_panel(r, 940, 440, 404, 290, "PRE-COMMIT OFFLINE RISK FORECAST (24h)", COL_AMBER)
    hdr_col := risks.safe_to_commit ? COL_GREEN : (risks.max_severity == .Critical ? COL_RED : COL_AMBER)
    draw_text(r, 954, 474, risks.safe_to_commit ? "STATUS: NOMINAL -- SAFE TO STEP OFFLINE" : fmt.tprintf("STATUS: %d RISK(S) FLAGGED (%v)", risks.count, risks.max_severity), hdr_col)
    if risks.count == 0 {
        draw_wrapped(r, 954, 502, "No critical conjunctions, capture shortfalls, eclipse blackouts, or radiation faults forecast in the next 24h.", COL_DIM, 44, 15.0, 4)
    } else {
        ry := f32(498)
        for i in 0..<min(6, risks.count) {
            it := risks.items[i]
            ic := it.severity == .Critical ? COL_RED : (it.severity == .Warning ? COL_AMBER : COL_TEXT)
            draw_text(r, 954, ry, fmt.tprintf("[%v] %s (#%d)", it.severity, it.category[:min(len(it.category), 18)], it.object_id), ic)
            draw_text(r, 954, ry + 14, it.summary[:min(len(it.summary), 42)], COL_DIM)
            ry += 36
        }
    }
}

// =========================================================================
// APP 4: TRAJECT -- Orbital Maneuver & Interplanetary Transfer Planner
// =========================================================================
render_traject :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 78, 760, 652, "TRAJECT // 3D LAMBERT PORKCHOP, AEROCAPTURE & GRAVITY ASSIST", COL_AMBER)
    fill_rect(r, 28, 114, 736, 354, COL_BG)
    stroke_rect(r, 28, 114, 736, 354, COL_BORDER)

    r1 := sim.SOLAR_BODIES[.Earth].orbit.a_km
    r2 := ws.traject_dest == .Moon ? 384_400.0 : sim.SOLAR_BODIES[ws.traject_dest].orbit.a_km
    parent := ws.traject_dest == .Moon ? sim.Body_ID.Earth : sim.Body_ID.Sun
    if ws.traject_dest == .Moon { r1 = 6_820.0 }
    if ws.traject_dest == .Earth { r1 = 6_820.0; r2 = 42_164.0; parent = .Earth }

    plan := sim.plan_hohmann_transfer(parent, r1, r2)

    // Refresh cached 3D Lambert Porkchop Grid when destination or simulation day changes
    cur_day := ws.u.now_s / 86400
    is_helio_dest := ws.traject_dest != .Earth && ws.traject_dest != .Moon
    if is_helio_dest && (ws.porkchop_dest != ws.traject_dest || ws.porkchop_day != cur_day) {
        ws.porkchop_cache = sim.compute_porkchop_grid(.Earth, ws.traject_dest, ws.u.now_s, 780.0)
        ws.porkchop_dest = ws.traject_dest
        ws.porkchop_day = cur_day
    }

    // Upper-left transfer diagram
    cx :: f32(396)
    cy :: f32(292)
    max_r := max(r1, r2)
    scale := 148.0 / max(1.0, max_r)
    p_r1 := f32(r1 * scale)
    p_r2 := f32(r2 * scale)

    draw_filled_circle(r, cx, cy, 8, parent == .Sun ? COL_AMBER : COL_CYAN)
    draw_circle(r, cx, cy, max(16.0, p_r1), COL_CYAN, false, 64)
    draw_circle(r, cx, cy, max(24.0, p_r2), COL_GREEN, false, 72)

    a_px := 0.5 * (max(16.0, p_r1) + max(24.0, p_r2))
    c_off := a_px - max(16.0, p_r1)
    b_px := math.sqrt(max(64.0, a_px*a_px - c_off*c_off))
    draw_ellipse(r, cx - c_off, cy, a_px, b_px, COL_AMBER, true, 72)

    draw_diamond(r, cx + max(16.0, p_r1), cy, 6, COL_CYAN, true)
    draw_text(r, cx + max(16.0, p_r1) + 8, cy - 6, "DEPART", COL_CYAN)
    draw_diamond(r, cx - max(24.0, p_r2), cy, 6, COL_GREEN, true)
    draw_text(r, cx - max(24.0, p_r2) - 86, cy - 16, ws.traject_aerocapture ? "AEROCAP" : "CAPTURE", COL_GREEN)

    draw_text(r, 40, 126, fmt.tprintf("TRANSFER: %s -> %s  (PARENT: %s)",
        parent == .Earth ? "EARTH LEO" : "EARTH",
        ws.traject_dest == .Earth ? "GEO (42164 km)" : sim.SOLAR_BODIES[ws.traject_dest].name,
        sim.SOLAR_BODIES[parent].name), COL_AMBER)

    // Lower-left: 3D Lambert Porkchop Heatmap (12x10 departure x TOF grid) OR Earth J2 Phasing / Spiral Panel
    fill_rect(r, 28, 476, 736, 240, COL_BG)
    stroke_rect(r, 28, 476, 736, 240, COL_BORDER)
    if is_helio_dest {
        pg := ws.porkchop_cache
        syn_d := sim.synodic_period_days(.Earth, ws.traject_dest)
        opt_wait_d := f64(pg.best_depart_s - ws.u.now_s) / sim.DAY_S
        draw_text(r, 40, 486, fmt.tprintf("3D LAMBERT PORKCHOP (SYNODIC %.0fd) | OPTIMAL: T+%.0fd (%.0f m/s, TOF %.0fd)",
            syn_d, max(0.0, opt_wait_d), pg.best_dv_ms < 500_000.0 ? pg.best_dv_ms : plan.total_dv_ms,
            pg.best_sol.ok ? pg.best_sol.tof_s / sim.DAY_S : plan.transfer_time_s / sim.DAY_S), COL_AMBER)

        gx0 :: f32(44)
        gy0 :: f32(510)
        cw :: f32(46)
        ch :: f32(17)
        min_dv := pg.best_dv_ms < 500_000.0 ? pg.best_dv_ms : 4000.0
        for row in 0..<sim.PORKCHOP_H {
            for col in 0..<sim.PORKCHOP_W {
                dv := pg.total_dv_ms[row][col]
                cell_col := Color{18, 21, 24, 255}
                if dv < 500_000.0 {
                    ratio := clamp((dv - min_dv) / max(1_500.0, min_dv * 1.4), 0.0, 1.0)
                    if ratio < 0.20 {
                        cell_col = Color{84, 138, 98, 255}
                    } else if ratio < 0.45 {
                        cell_col = Color{130, 132, 126, 255}
                    } else if ratio < 0.72 {
                        cell_col = Color{168, 96, 62, 255}
                    } else {
                        cell_col = Color{72, 42, 40, 255}
                    }
                }
                cxp := gx0 + f32(col) * cw
                cyp := gy0 + f32(row) * ch
                fill_rect(r, cxp + 1, cyp + 1, cw - 2, ch - 2, cell_col)
            }
        }
        draw_text(r, 608, 514, "LEGEND (DV):", COL_TEXT)
        fill_rect(r, 608, 534, 14, 12, Color{84, 138, 98, 255}); draw_text(r, 628, 536, "OPTIMAL", COL_GREEN)
        fill_rect(r, 608, 554, 14, 12, Color{130, 132, 126, 255}); draw_text(r, 628, 556, "NOMINAL", COL_TEXT)
        fill_rect(r, 608, 574, 14, 12, Color{168, 96, 62, 255}); draw_text(r, 628, 576, "HIGH DV", COL_AMBER)
        fill_rect(r, 608, 594, 14, 12, Color{72, 42, 40, 255}); draw_text(r, 628, 596, "OFF-WINDOW", COL_RED)
        draw_text(r, 44, 688, "DEPARTURE DATE -> (0 .. +780d)    |    VERTICAL AXIS: TIME OF FLIGHT", COL_DIM)
    } else {
        draw_text(r, 40, 488, "EARTH / CISLUNAR J2 NODAL PHASING & LAUNCH WINDOWS", COL_AMBER)
        if prb, ok_p := sim.universe_find_object(&ws.u, ws.selected_probe_id); ok_p && prb.orbit.parent == .Earth {
            j2p := sim.plan_j2_phasing_wait(prb.orbit, prb.orbit.lan_rad + 0.52, -150.0)
            j2r := sim.compute_j2_rates(prb.orbit)
            sso_inc, ok_sso := sim.compute_sso_inclination_rad(.Earth, prb.orbit.a_km, prb.orbit.e)
            draw_text(r, 40, 516, fmt.tprintf("SELECTED CRAFT J2 NODAL PRECESSION: %+.2f deg/day  |  APSIDAL: %+.2f deg/day", j2r.d_lan_deg_day, j2r.d_argp_deg_day), COL_TEXT)
            draw_text(r, 40, 540, fmt.tprintf("30-DEG PLANE MATCH VIA J2 WAIT: %.1f days, %.0f m/s (SAVES %.0f m/s vs direct crank!)",
                j2p.wait_days, j2p.phasing_transfer_dv_ms, j2p.dv_saved_ms), j2p.viable ? COL_GREEN : COL_DIM)
            if ok_sso {
                draw_text(r, 40, 564, fmt.tprintf("SUN-SYNCHRONOUS INCLINATION AT THIS ALTITUDE: %.2f deg", sso_inc * sim.RAD2DEG), COL_CYAN)
            }
        }
        draw_wrapped(r, 40, 604, "Select Mars, Main Belt, Jupiter, or Saturn on the right to compute a live 3D Universal-Variable Lambert Porkchop Grid with real planetary phase angles.", COL_DIM, 84, 16.0, 3)
    }

    // Right Planner Controls
    draw_panel(r, 788, 78, 556, 652, "MANEUVER PARAMETERS, AEROCAPTURE & ASSIST", COL_CYAN)
    draw_text(r, 804, 114, "DESTINATION TARGET:", COL_AMBER)
    dests := []struct{ b: sim.Body_ID, lbl, id: string }{
        {.Earth,   "EARTH GEO", "td_geo"},
        {.Moon,    "LUNA",      "td_moon"},
        {.Mars,    "MARS",      "td_mars"},
        {.Ceres,   "MAIN BELT", "td_ceres"},
        {.Jupiter, "JUPITER",   "td_jup"},
        {.Saturn,  "SATURN",    "td_sat"},
    }
    dx := f32(804)
    dy := f32(134)
    for ds, i in dests {
        add_btn(btns, dx, dy, 166, 26, ds.lbl, ds.id, ws.traject_dest == ds.b, COL_CYAN)
        dx += 176
        if (i + 1) % 3 == 0 { dx = 804; dy += 32 }
    }

    eff_dv1 := plan.dv1_ms
    eff_dv2 := ws.traject_aerocapture ? 0.0 : plan.dv2_ms
    eff_tof_d := plan.transfer_time_s / sim.DAY_S
    if is_helio_dest && ws.porkchop_cache.best_sol.ok {
        eff_dv1 = ws.porkchop_cache.best_sol.dv_depart_ms
        eff_dv2 = ws.traject_aerocapture ? 0.0 : ws.porkchop_cache.best_sol.dv_arrive_ms
        eff_tof_d = ws.porkchop_cache.best_sol.tof_s / sim.DAY_S
    }
    eff_tot := eff_dv1 + eff_dv2

    draw_text(r, 804, 210, fmt.tprintf("DEPART DV1: %7.0f m/s | CAPTURE DV2: %7.0f m/s%s", eff_dv1, eff_dv2, ws.traject_aerocapture ? " (AERO)" : ""), COL_CYAN)
    draw_text(r, 804, 228, fmt.tprintf("TOTAL DV:   %7.0f m/s | FLIGHT TIME: %.1f days", eff_tot, eff_tof_d), COL_AMBER)

    // Aerocapture & Atmospheric Entry Corridor Controls
    atmo_ok := sim.SOLAR_BODIES[ws.traject_dest].atmo_top_km > 0.0
    add_btn(btns, 804,  252, 232, 26, ws.traject_aerocapture ? "AEROCAPTURE: ARMED" : "AEROCAPTURE: OFF", "toggle_aero", ws.traject_aerocapture)
    add_btn(btns, 1046, 252, 134, 26, "PERI -10km", "aero_m10", false)
    add_btn(btns, 1188, 252, 136, 26, "PERI +10km", "aero_p10", false)
    if atmo_ok {
        ap := sim.plan_aerobraking_corridor(ws.traject_dest, 3.2, 1_800.0, 20.0, 350.0)
        draw_text(r, 804, 286, fmt.tprintf("AERO CORRIDOR: Target %.0fkm | Rec %.0fkm | Save %.0fm/s | TPS >=%.0fkg",
            ws.traject_peri_alt_km, ap.recommended_peri_alt_km, ap.total_dv_saved_ms, ap.required_shield_kg),
            ap.viable ? COL_GREEN : COL_AMBER)
    } else {
        draw_text(r, 804, 286, "AERO CORRIDOR: Target body is airless (propulsive capture required).", COL_DIM)
    }

    // Gravity Assist / Slingshot Preview
    assist_b := ws.traject_dest == .Saturn ? sim.Body_ID.Jupiter : (ws.traject_dest == .Jupiter ? sim.Body_ID.Mars : sim.Body_ID.Venus)
    if is_helio_dest {
        sl := sim.evaluate_slingshot_route(.Earth, assist_b, ws.traject_dest)
        draw_text(r, 804, 308, fmt.tprintf("GRAVITY ASSIST via %s: %.0f vs %.0f m/s (Save %+.0f m/s, +%.0fd)",
            sim.SOLAR_BODIES[assist_b].name, sl.assisted_dv_ms, sl.direct_dv_ms, sl.dv_saved_ms, sl.extra_days),
            sl.recommended ? COL_GREEN : COL_DIM)
    }

    if prb, ok := sim.universe_find_object(&ws.u, ws.selected_probe_id); ok {
        can_cap := prb.dv_budget_ms >= eff_tot
        can_fly := prb.dv_budget_ms >= eff_dv1
        draw_bar(r, 804, 336, 520, 24, f32(prb.dv_budget_ms / max(1.0, eff_tot)),
            can_cap ? COL_GREEN : (can_fly ? COL_AMBER : COL_RED),
            fmt.tprintf("%s BUDGET: %.0f / %.0f m/s (%s)", prb.designation, prb.dv_budget_ms, eff_tot,
                can_cap ? "CAPTURE VIABLE" : (can_fly ? "FLYBY ONLY" : "INSUFFICIENT DV")))
        add_btn(btns, 804,  372, 254, 32, ws.traject_aerocapture ? "LAUNCH AEROCAPTURE" : "EXECUTE ORBIT CAPTURE", "exec_transfer_cap", can_cap, COL_GREEN)
        add_btn(btns, 1070, 372, 254, 32, "EXECUTE HIGH-ENERGY FLYBY", "exec_transfer_flyby", can_fly, COL_AMBER)

        // Hall-Ion Low-Thrust Spiral + 1/r^2 Solar Throttling Advisor
        if prb.propulsion == .Hall_Ion_Drive {
            sp := sim.plan_low_thrust_spiral(parent, r1, r2, 0.0, max(500.0, prb.mass_kg), max(200.0, prb.dry_mass_kg), prb.propulsion, prb.power_source, max(1000.0, prb.power_w))
            draw_text(r, 804, 422, "LOW-THRUST HALL ION SPIRAL (EDELBAUM + 1/r^2 SOLAR THROTTLE):", COL_AMBER)
            draw_text(r, 804, 442, fmt.tprintf("Spiral DV: %.0f m/s | Time: %.0f d | Avg Solar Throttle: %.0f%% (%s)",
                sp.edelbaum_dv_ms, sp.spiral_time_s / sim.DAY_S, sp.avg_solar_throttle * 100.0, sp.viable ? "VIABLE" : "LOW PROP/PWR"),
                sp.viable ? COL_CYAN : COL_AMBER)
        } else {
            bp := sim.compute_burn_profile(prb.propulsion, eff_dv1, max(500.0, prb.mass_kg), max(200.0, prb.dry_mass_kg), max(1000.0, prb.power_w))
            draw_text(r, 804, 422, "FINITE-BURN ENGINE PROFILE:", COL_AMBER)
            draw_text(r, 804, 442, fmt.tprintf("Burn1 Duration: %.0f s | Accel: %.2f m/s2 | Grav Loss: %.2fx",
                bp.burn_duration_s, bp.initial_accel_ms2, bp.gravity_loss_factor), COL_CYAN)
        }
    }

    draw_text(r, 804, 478, "CONJUNCTION AVOIDANCE & BOUNDED TRIM (v0.4 ENGINE):", COL_AMBER)
    mf := sim.forecast_maneuver(sim.BASE_ORBIT_R, 68, 20.0)
    draw_wrapped(r, 804, 498, fmt.tprintf("+20 m/s trim: r %.1f -> %.1f km, period %+.1f s/orbit, projected %d Wh. %s",
        mf.before_radius_km, mf.after_radius_km, mf.phase_shift_per_orbit_s, mf.projected_charge_wh, mf.recovery_note),
        COL_TEXT, 62, 16.0, 4)
    draw_wrapped(r, 804, 620, ws.last_message, COL_GREEN, 62, 16.0, 4)
}

// =========================================================================
// APP 5: SPECTRA -- Signal Decoding, Lightcurves & Optical/Radar Visibility
// =========================================================================
render_spectra :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 78, 820, 652, "SPECTRA // REFLECTANCE, SPIN LIGHTCURVE & VISIBILITY ANALYZER", COL_PURPLE)

    gx :: f32(34)
    gy :: f32(110)
    gw :: f32(784)
    gh :: f32(196)
    fill_rect(r, gx, gy, gw, gh, COL_BG)
    stroke_rect(r, gx, gy, gw, gh, COL_BORDER_HI)

    if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
        vis := sim.universe_visible_name(&ws.u, ws.ag.id, obj^)
        know := sim.universe_get_knowledge(&ws.u, ws.ag.id, obj.id)
        prof := sim.SPECTRAL_PROFILES[int(obj.id) % len(sim.SPECTRAL_PROFILES)]
        obs_v := sim.evaluate_observation_visibility(&ws.u, &ws.ag, obj^, ws.u.now_s)
        spin := sim.analyze_object_spin(obj^)
        lc := sim.generate_lightcurve(obj^, ws.u.now_s, 14_400.0)

        draw_text(r, gx + 10, gy + 8, fmt.tprintf("TARGET: %s  |  MAG V=%.1f  ELONG %.0fdeg  RADAR %.0fdB (%v)",
            vis[:min(len(vis), 16)], obs_v.apparent_mag, obs_v.solar_elongation_deg, obs_v.radar_snr_db, obs_v.channel),
            obs_v.observable ? COL_CYAN : COL_AMBER)

        // Top chart: Optical Reflectance Spectrum
        bins :: 64
        bw := (gw - 24) / f32(bins)
        base_y := gy + gh - 22
        for b in 0..<bins {
            bx := gx + 12 + f32(b) * bw
            phase := f64(b) * 0.25 + f64(obj.id % 13)
            h := 22.0 + 14.0 * math.sin(phase)
            if know.level >= .Spectral_Assayed {
                if b == 18 || b == 19 { h += obj.assay.platinum_ppm * 0.75 }
                if b == 34 || b == 35 { h += obj.assay.water_ice_pct * 1.4 }
                if b == 48 || b == 49 { h += obj.assay.iron_pct * 1.3 }
                if len(obj.transponder_sig) > 0 && (b == 56 || b == 57) { h += 110.0 }
            } else {
                h = 16.0 + math.mod(f64((b * 37 + int(obj.id) * 13) % 53), 34.0)
            }
            bh := clamp(f32(h), 6.0, gh - 46)
            col := know.level >= .Spectral_Assayed ? (b >= 54 ? COL_GREEN : (b >= 30 && b <= 38 ? COL_CYAN : COL_AMBER)) : COL_DIM
            fill_rect(r, bx, base_y - bh, max(2.0, bw - 2), bh, col)
        }
        draw_text(r, gx + 14, gy + gh - 14, "0.4um UV      Pt-GROUP (0.9um)      H2O ICE (1.5um)      Fe-Ni (2.2um)      RF CARRIER", COL_DIM)

        // Middle chart: Synthetic Optical/Radar Spin & Tumbling Lightcurve Waveform!
        ly :: f32(314)
        lh :: f32(128)
        fill_rect(r, gx, ly, gw, lh, COL_BG)
        stroke_rect(r, gx, ly, gw, lh, COL_BORDER_HI)
        spin_hdr := lc.is_tumbling_beat ? fmt.tprintf("LIGHTCURVE: TUMBLING NUTATION BEAT (P=%.0fs, Detumble %.1fm/s)", spin.period_s, spin.detumble_dv_ms) :
            (spin.equator_shedding ? fmt.tprintf("LIGHTCURVE: FAST ROTATOR (P=%.0fs) -- EQUATOR SHEDDING, POLE ANCHOR ONLY!", spin.period_s) :
            (spin.period_s > 0.0 ? fmt.tprintf("LIGHTCURVE: ROTATING BODY (P=%.0fs, Amp %.2f mag)", spin.period_s, lc.amplitude_mag) :
            "LIGHTCURVE: 3-AXIS ATTITUDE STABILIZED (FLAT RETURN)"))
        draw_text(r, gx + 10, ly + 8, spin_hdr, lc.is_tumbling_beat || spin.equator_shedding ? COL_AMBER : COL_TEXT)

        max_f: f64 = 0.1
        min_f: f64 = 1.0e9
        for i in 0..<sim.LIGHTCURVE_SAMPLES {
            if lc.flux[i] > max_f { max_f = lc.flux[i] }
            if lc.flux[i] < min_f { min_f = lc.flux[i] }
        }
        span_f := max(0.05, max_f - min_f)
        set_col(r, lc.is_tumbling_beat ? COL_AMBER : COL_CYAN)
        for i in 0..<(sim.LIGHTCURVE_SAMPLES - 1) {
            x0 := gx + 14 + (f32(i) / f32(sim.LIGHTCURVE_SAMPLES - 1)) * (gw - 28)
            x1 := gx + 14 + (f32(i + 1) / f32(sim.LIGHTCURVE_SAMPLES - 1)) * (gw - 28)
            y0 := ly + lh - 18 - f32((lc.flux[i] - min_f) / span_f) * (lh - 46)
            y1 := ly + lh - 18 - f32((lc.flux[i + 1] - min_f) / span_f) * (lh - 46)
            sdl.RenderLine(r, x0, y0, x1, y1)
        }
        draw_text(r, gx + 14, ly + lh - 14, "T+0h                  4-HOUR PHOTOMETRIC / RADAR RETURN                  T+4h", COL_DIM)

        // Material Assay Breakdown
        draw_text(r, 34, 452, fmt.tprintf("SPECTRAL CLASS: %s   (VALUE %.2fx)",
            know.level >= .Spectral_Assayed ? sim.spectral_label(obj.spectral) : "UNASSAYED -- RUN ASSAY", prof.value_mult), COL_AMBER)

        if know.level >= .Spectral_Assayed {
            draw_bar(r, 34, 474, 780, 22, f32(obj.assay.platinum_ppm / 200.0), COL_GREEN, fmt.tprintf("PLATINUM-GROUP METALS: %.1f ppm", obj.assay.platinum_ppm))
            draw_bar(r, 34, 502, 780, 22, f32(obj.assay.water_ice_pct / 100.0), COL_CYAN,  fmt.tprintf("WATER ICE / VOLATILES: %.1f %%", obj.assay.water_ice_pct))
            draw_bar(r, 34, 530, 780, 22, f32(obj.assay.iron_pct / 100.0),     COL_AMBER, fmt.tprintf("IRON-NICKEL / ALLOYS:  %.1f %%", obj.assay.iron_pct))
            draw_bar(r, 34, 558, 780, 22, f32(obj.assay.rare_earth_ppm / 200.0), COL_PURPLE, fmt.tprintf("RARE EARTH ELEMENTS:   %.1f ppm", obj.assay.rare_earth_ppm))
            draw_wrapped(r, 34, 592, fmt.tprintf("DIAGNOSTIC: %s | VIS: %s", prof.diagnostic, obs_v.reason), COL_TEXT, 94, 15.0, 4)
        } else {
            draw_text(r, 34, 484, "[RAW UNCALIBRATED SPECTRUM -- OBSERVE & RUN ASSAY TO DECODE COMPOSITION]", COL_RED)
            draw_wrapped(r, 34, 512, fmt.tprintf("OPTICAL/RADAR VISIBILITY: %s", obs_v.reason), obs_v.observable ? COL_TEXT : COL_AMBER, 94, 15.0, 3)
        }

        add_btn(btns, 34,  682, 250, 32, "RUN SPECTRAL ASSAY / CLASSIFY", "act_survey", false, COL_GREEN)
        broker_lbl := ws.ag.unsold_science_usd > 0 ? fmt.tprintf("BROKER SCIENCE (+%s)", fmt_money(ws.ag.unsold_science_usd)) : "NO QUEUED SCIENCE"
        add_btn(btns, 298, 682, 250, 32, broker_lbl, "act_sell_sci", ws.ag.unsold_science_usd > 0, COL_AMBER)
        add_btn(btns, 562, 682, 250, 32, "EXTRACT ORE (24h MINE)", "act_mine", false, COL_CYAN)
    }

    draw_panel(r, 848, 78, 496, 652, "SIGNAL & TRANSPONDER LIBRARY (30 ASTRA-6.3 PROFILES)", COL_CYAN)
    sy := f32(114)
    for i in 0..<min(13, len(sim.SPECTRAL_PROFILES)) {
        sp := sim.SPECTRAL_PROFILES[i]
        draw_text(r, 860, sy, fmt.tprintf("%-16s  %-19s  %.2fx", sp.signature_code[:min(len(sp.signature_code), 16)], sp.band[:min(len(sp.band), 19)], sp.value_mult), COL_AMBER)
        draw_text(r, 860, sy + 14, sp.diagnostic[:min(len(sp.diagnostic), 54)], COL_DIM)
        sy += 46
    }
}

// =========================================================================
// APP 6: LAUNCH -- Modular Spacecraft Assembly & Deployment Bay
// =========================================================================
render_launch :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    m := sim.evaluate_blueprint(&ws.u, ws.ag.id, ws.launch_bp, ws.launch_target)
    draw_panel(r, 16, 78, 820, 652, "LAUNCH // MODULAR SPACECRAFT ASSEMBLY BAY (P.O.S. CERTIFIED)", COL_GREEN)

    draw_text(r, 32, 112, "1. SPACECRAFT BUS CHASSIS:", COL_AMBER)
    buses := []struct{ b: sim.Bus_Class, lbl, id: string }{
        {.MicroSat_Bus,     "MICROSAT 180kg",  "lb_0"},
        {.Explorer_Bus,     "EXPLORER 620kg",  "lb_1"},
        {.DeepSpace_Bus,    "DEEPSPACE 1.4t",  "lb_2"},
        {.Mining_Rig_Bus,   "MINING RIG 2.6t", "lb_3"},
        {.Station_Core_Bus, "STATION 6.5t",    "lb_4"},
    }
    bx := f32(32)
    for bs in buses {
        add_btn(btns, bx, 130, 152, 26, bs.lbl, bs.id, ws.launch_bp.bus == bs.b, COL_CYAN)
        bx += 158
    }

    draw_text(r, 32, 166, "2. PROPULSION SYSTEM (ISP & REAL THRUST):", COL_AMBER)
    props := []struct{ p: sim.Propulsion_Type, lbl, id: string }{
        {.Hydrazine_RCS,     "HYDRAZINE 230s", "lp_0"},
        {.Biprop_Hypergolic, "BIPROP 320s",    "lp_1"},
        {.Hall_Ion_Drive,    "HALL ION 2800s", "lp_2"},
        {.Nuclear_Thermal,   "NTR 850s CRYO",  "lp_3"},
    }
    px := f32(32)
    for pr in props {
        add_btn(btns, px, 184, 190, 26, pr.lbl, pr.id, ws.launch_bp.propulsion == pr.p, COL_GREEN)
        px += 198
    }

    draw_text(r, 32, 220, fmt.tprintf("3. PROPELLANT LOAD: %.0f kg", ws.launch_bp.propellant_kg), COL_AMBER)
    add_btn(btns, 32,  238, 120, 26, "-500 kg", "lprop_m500", false, COL_BORDER_HI)
    add_btn(btns, 160, 238, 120, 26, "-100 kg", "lprop_m100", false, COL_BORDER_HI)
    add_btn(btns, 288, 238, 120, 26, "+100 kg", "lprop_p100", false, COL_BORDER_HI)
    add_btn(btns, 416, 238, 120, 26, "+500 kg", "lprop_p500", false, COL_BORDER_HI)
    add_btn(btns, 550, 238, 268, 26, ws.launch_bp.cryo_tank ? "CRYO TANK: YES (BOIL-OFF)" : "STORABLE TANK (ZERO BOIL)", "lcryo_tog", ws.launch_bp.cryo_tank, COL_AMBER)

    draw_text(r, 32, 274, "4. POWER SOURCE, HEAT SHIELD (TPS) & RADIATION HARDENING:", COL_AMBER)
    add_btn(btns, 32,  292, 134, 26, "SOLAR 5kW",   "lpw_0", ws.launch_bp.power_source == .Solar_Array, COL_CYAN)
    add_btn(btns, 172, 292, 134, 26, "RTG 950W",    "lpw_1", ws.launch_bp.power_source == .RTG_Nuclear, COL_AMBER)
    add_btn(btns, 312, 292, 146, 26, "FISSION 12kW","lpw_2", ws.launch_bp.power_source == .Fission_Reactor, COL_GREEN)
    add_btn(btns, 466, 292, 172, 26, fmt.tprintf("TPS: %.0f kg", ws.launch_bp.heat_shield_kg), "ltps_cyc", ws.launch_bp.heat_shield_kg > 0.0, COL_AMBER)
    add_btn(btns, 646, 292, 172, 26, fmt.tprintf("RAD: %.0f%%", ws.launch_bp.rad_hardening * 100.0), "lrad_cyc", ws.launch_bp.rad_hardening > 0.0, COL_GREEN)

    draw_text(r, 32, 328, "5. SCIENTIFIC & INDUSTRIAL INSTRUMENTS (TOGGLE):", COL_AMBER)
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
    iy := f32(346)
    for ins, idx in insts {
        add_btn(btns, ix, iy, 190, 26, ins.lbl, ins.id, ins.f in ws.launch_bp.instruments, COL_PURPLE)
        ix += 198
        if (idx + 1) % 4 == 0 { ix = 32; iy += 32 }
    }

    draw_text(r, 32, 420, "6. LAUNCH VEHICLE CLASS:", COL_AMBER)
    add_btn(btns, 32,  438, 254, 28, "SMALL LEO (1.2t / $1.4M)",      "ll_0", ws.launch_bp.launcher == .Small_LEO_Rocket, COL_AMBER)
    add_btn(btns, 298, 438, 254, 28, "MEDIUM GTO (5.5t / $3.2M)",     "ll_1", ws.launch_bp.launcher == .Medium_GTO_Rocket, COL_AMBER)
    add_btn(btns, 564, 438, 254, 28, "HEAVY INTERPLAN (18t / $6.8M)", "ll_2", ws.launch_bp.launcher == .Heavy_Interplanetary, COL_AMBER)

    // Blueprint Engineering Metrics
    draw_bar(r, 32, 480, 786, 24, f32(m.wet_mass_kg / m.max_payload_kg), m.fits_launcher ? COL_GREEN : COL_RED,
        fmt.tprintf("WET MASS: %.0f / %.0f kg  (DRY %.0f kg)  %s", m.wet_mass_kg, m.max_payload_kg, m.dry_mass_kg, m.fits_launcher ? "FITS FAIRING" : "OVERWEIGHT!"))
    draw_bar(r, 32, 510, 786, 24, f32(m.delta_v_ms / 15000.0), COL_CYAN,
        fmt.tprintf("TSIOLKOVSKY DV: %.0f m/s | Isp %.0fs | Thrust %.1f N | Pwr@1AU %.0f W", m.delta_v_ms, m.isp_s, m.thrust_n, m.power_1au_w))

    draw_text(r, 32, 548, fmt.tprintf("HARDWARE + LAUNCH + DSN OPS: %s", fmt_money(m.base_cost_usd)), COL_TEXT)
    draw_text(r, 32, 568, fmt.tprintf("RELAY DSN OPS SAVINGS: -%s (%.0f%% DSN) -> FINAL COST: %s  (FUNDS: %s)",
        fmt_money(m.dsn_ops_savings_usd), m.relay_discount_pct, fmt_money(m.final_cost_usd), fmt_money(ws.ag.funds_usd)), COL_GREEN)
    draw_wrapped(r, 32, 588, "NOTE: Shared relays save ground DSN ops & bridge solar blackouts; rocket hardware is priced at Earth launch cost.", COL_DIM, 94, 14.0, 2)

    can_launch := m.fits_launcher && ws.ag.funds_usd >= m.final_cost_usd
    add_btn(btns, 32, 622, 360, 38, "DEPLOY SPACECRAFT TO EARTH LEO", "exec_launch", can_launch, COL_GREEN)
    draw_wrapped(r, 32, 672, ws.last_message, COL_DIM, 94, 14.0, 3)

    // Right Blueprint Schematic Wireframe
    draw_panel(r, 848, 78, 496, 652, "VEHICLE SCHEMATIC & READINESS", COL_CYAN)
    scx :: f32(1096)
    scy :: f32(340)
    fill_rect(r, 864, 124, 464, 420, COL_BG)
    stroke_rect(r, 864, 124, 464, 420, COL_BORDER)
    stroke_rect(r, scx - 42, scy - 60, 84, 120, COL_CYAN)
    draw_text(r, scx - 28, scy - 6, "BUS CORE", COL_TEXT)
    if ws.launch_bp.power_source == .Solar_Array {
        stroke_rect(r, scx - 168, scy - 26, 120, 52, COL_AMBER)
        stroke_rect(r, scx + 48,  scy - 26, 120, 52, COL_AMBER)
    } else {
        stroke_rect(r, scx - 110, scy - 14, 62, 28, COL_GREEN)
        draw_text(r, scx - 102, scy - 4, ws.launch_bp.power_source == .RTG_Nuclear ? "RTG" : "NUC", COL_GREEN)
    }
    if ws.launch_bp.heat_shield_kg > 0.0 {
        draw_ellipse(r, scx, scy + 118, 56, 12, COL_AMBER, false, 32)
        draw_text(r, scx - 28, scy + 134, "TPS SHIELD", COL_AMBER)
    }
    set_col(r, COL_GREEN)
    sdl.RenderLine(r, scx - 22, scy + 60, scx - 36, scy + 104)
    sdl.RenderLine(r, scx + 22, scy + 60, scx + 36, scy + 104)
    sdl.RenderLine(r, scx - 36, scy + 104, scx + 36, scy + 104)
    draw_circle(r, scx, scy - 94, 30, COL_PURPLE, true, 24)

    draw_text(r, 880, 566, fmt.tprintf("DESIGNATION: %s", ws.launch_bp.name), COL_AMBER)
    draw_text(r, 880, 588, fmt.tprintf("POWER: %v (%.0f W @1AU) | RAD: %.0f%%", ws.launch_bp.power_source, m.power_1au_w, ws.launch_bp.rad_hardening * 100.0), COL_TEXT)
    outer_ok := ws.launch_bp.power_source != .Solar_Array
    draw_text(r, 880, 610, fmt.tprintf("OUTER SYSTEM POWER: %s", outer_ok ? "NUCLEAR CERTIFIED (5+ AU OK)" : "SOLAR 1/r^2 WARNING (>3 AU DIM!)"), outer_ok ? COL_GREEN : COL_AMBER)
    draw_text(r, 880, 632, fmt.tprintf("AEROCAPTURE READY:  %s", ws.launch_bp.heat_shield_kg >= 120.0 ? fmt.tprintf("YES (%.0f kg TPS)", ws.launch_bp.heat_shield_kg) : "NO HEAT SHIELD"), ws.launch_bp.heat_shield_kg >= 120.0 ? COL_GREEN : COL_DIM)
}

// =========================================================================
// APP 7: NETWORK -- Ground Stations, RF Geometry, Light-Time & Relays
// =========================================================================
render_network :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 78, 650, 652, "NETWORK // RF GEOMETRY, LIGHT-TIME & LAGRANGE RELAYS", COL_CYAN)
    // Ground stations with real Lat/Lon horizon geometry
    draw_text(r, 30, 112, "AGENCY GROUND STATIONS (ROTATING EARTH HORIZON):", COL_AMBER)
    gy := f32(130)
    for gs in ws.ag.ground_stations {
        draw_text(r, 30, gy, fmt.tprintf("[GND] %-22s Lat%+.0f Lon%+.0f  %.0fm",
            gs.name[:min(len(gs.name), 22)], gs.latitude_deg, gs.longitude_deg, gs.dish_m), COL_GREEN)
        gy += 16
        if gy > 186 { break }
    }

    // Live RF Route Inspector for Selected Target / Probe (Relays NEVER reduce light-time!)
    fill_rect(r, 28, 198, 624, 82, COL_BG)
    stroke_rect(r, 28, 198, 624, 82, COL_BORDER_HI)
    if obj, ok_o := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok_o {
        t_pos, _ := sim.resolve_object_heliocentric_pos(obj^, ws.u.now_s)
        rt := sim.find_best_comm_route(&ws.u, &ws.ag, t_pos, obj.orbit.parent, ws.u.now_s, ws.es.weather.rf_attenuation_db)
        st := rt.connected ? (rt.via_relay ? fmt.tprintf("CONNECTED VIA RELAY #%d", rt.relay_id) : "CONNECTED DIRECT (FASTEST c)") :
              (rt.solar_conjunction ? "SOLAR CONJUNCTION BLACKOUT" : "OCCULTED / BELOW HORIZON")
        disp_kbps := min(rt.data_rate_kbps, 250_000.0)
        rate_txt := disp_kbps >= 1000.0 ? fmt.tprintf("%.1f Mbps", disp_kbps / 1000.0) : fmt.tprintf("%.1f kbps", disp_kbps)
        draw_text(r, 38, 208, fmt.tprintf("LIVE RF LINK TO %s: %s", obj.designation[:min(len(obj.designation), 16)], st), rt.connected ? COL_GREEN : COL_AMBER)
        draw_text(r, 38, 228, fmt.tprintf("1-WAY LT: %.1fs (DIR %.1fs) | RATE: %s | SNR: %.1fdB",
            rt.total_light_time_s, rt.direct_light_time_s, rate_txt, rt.snr_db), COL_TEXT)
        draw_text(r, 38, 248, fmt.tprintf("TOLL: $%.0f/MB | STORM: -%.1fdB | RELAYS OBEY SPEED OF LIGHT c",
            rt.toll_usd_per_mb, ws.es.weather.rf_attenuation_db), COL_DIM)
    }

    // Live Light-Time table across Solar System bodies
    draw_text(r, 30, 290, "LIVE 1-WAY LIGHT-TIME LATENCY FROM EARTH (SPEED OF LIGHT c):", COL_AMBER)
    e_pos, _ := sim.body_heliocentric_state(.Earth, ws.u.now_s)
    bodies := []sim.Body_ID{.Moon, .Venus, .Mars, .Ceres, .Jupiter, .Saturn, .Uranus, .Neptune}
    ly := f32(310)
    for bid in bodies {
        bp, _ := sim.body_heliocentric_state(bid, ws.u.now_s)
        lt := sim.light_time_seconds(e_pos, bp)
        au := sim.v3_dist(e_pos, bp) / sim.AU_KM
        draw_bar(r, 30, ly, 620, 20, f32(min(1.0, lt / 16000.0)), COL_CYAN,
            fmt.tprintf("%-8s  %6.3f AU   1-Way: %7.1f s (%5.1f min)   RTT: %5.1f min",
                sim.SOLAR_BODIES[bid].name, au, lt, lt / 60.0, lt / 30.0))
        ly += 24
    }

    disc, prov := sim.best_relay_discount_pct(&ws.u, ws.ag.id, .Jupiter)
    draw_text(r, 30, 512, fmt.tprintf("JUPITER DSN OPS SAVINGS: %.0f%% (VIA %s)", disc, len(prov) > 0 ? prov : "NONE"), COL_GREEN)
    add_btn(btns, 30,  538, 296, 30, "DEPLOY PARTNER JOVE RELAY", "act_deploy_relay", false, COL_AMBER)
    add_btn(btns, 338, 538, 304, 30, "BUILD 70m DSN DISH ($18M)", "act_build_dish", ws.ag.funds_usd >= 18_000_000, COL_TEXT)
    add_btn(btns, 30,  576, 612, 28, "COOPERATIVE MULTI-BASELINE TRIANGULATE SELECTED TARGET", "act_triangulate", false, COL_CYAN)
    draw_wrapped(r, 30, 616, fmt.tprintf("70m DSN Dishes: %d (+%d%% science & +12.5dB radar SNR). Sun-Earth L4/L5 & Earth-Moon L2 relays route around solar conjunctions and lunar farside blackouts without violating speed of light c.", ws.ag.deep_dishes_built, ws.ag.deep_dishes_built * 25), COL_DIM, 74, 15.0, 4)

    // Right Pane: Active Relay Directory (Player + NPC + Lagrange Bridges)
    draw_panel(r, 678, 78, 666, 652, "ACTIVE PUBLIC, AGENCY & LAGRANGE BRIDGE RELAYS", COL_GREEN)
    ry := f32(114)
    draw_text(r, 690, ry, "RELAY DESIGNATION   OWNER         ZONE/LAG    BW kbps   TOLL   DSN%", COL_AMBER)
    ry += 22
    shown := 0
    for obj in ws.u.objects {
        if !obj.alive || !obj.is_relay { continue }
        zone := obj.lagrange_point != .None ? fmt.tprintf("%v", obj.lagrange_point) : sim.SOLAR_BODIES[obj.orbit.parent].name[:min(len(sim.SOLAR_BODIES[obj.orbit.parent].name), 8)]
        draw_text(r, 690, ry, fmt.tprintf("%-18s  %-12s  %-10s  %6.0f   $%3.0f  %3.0f%%",
            obj.designation[:min(len(obj.designation), 18)],
            obj.owner_agency[:min(len(obj.owner_agency), 12)],
            zone[:min(len(zone), 10)],
            obj.relay_bandwidth_kbps, obj.relay_toll_usd_per_mb, obj.relay_fee_discount_pct),
            obj.owner_agency == ws.ag.id ? COL_GREEN : (obj.lagrange_point != .None ? COL_AMBER : COL_TEXT))
        ry += 20
        shown += 1
        if shown >= 26 { break }
    }
}

// =========================================================================
// APP 8: AGENCY -- Treasury, Contracts, Personnel & ISRU Orbital Stations
// =========================================================================
render_agency :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 78, 520, 352, "AGENCY // FINANCES & PERSONNEL", COL_GREEN)
    draw_text(r, 30, 114, fmt.tprintf("%s  [%s]", ws.ag.name, ws.ag.id), COL_AMBER, 1.2)
    draw_text(r, 30, 138, fmt.tprintf("TREASURY:        %s   (BURN -%s/d)", fmt_money(ws.ag.funds_usd), fmt_money(ws.ag.daily_burn_usd)), COL_GREEN)
    draw_text(r, 30, 158, fmt.tprintf("SCIENCE REVENUE: %s   |  ORE: %s", fmt_money(ws.ag.science_sold_usd), fmt_money(ws.ag.ore_revenue_usd)), COL_CYAN)
    draw_text(r, 30, 178, fmt.tprintf("RELAY TOLL REV:  %s   |  ISRU PRODUCED: %.0f kg", fmt_money(ws.ag.relay_toll_revenue_usd), ws.es.isru_propellant_kg), COL_AMBER)

    draw_text(r, 30, 212, "ENGINEERING DEPARTMENTS ($250k HIRE):", COL_CYAN)
    roles := []struct{ r: sim.Staff_Role, lbl, id: string }{
        {.Flight_Dynamics,  "Flight Dynamics",  "hire_0"},
        {.Deep_Space_Comms, "Deep Space Comms", "hire_1"},
        {.Spectroscopy,     "Spectroscopy",     "hire_2"},
        {.Propulsion_Eng,   "Propulsion Eng",   "hire_3"},
        {.Autonomy_AI,      "Autonomy Systems", "hire_4"},
    }
    hy := f32(236)
    for rl in roles {
        draw_text(r, 30, hy + 6, fmt.tprintf("%-18s : %d staff", rl.lbl, ws.ag.staff[rl.r]), COL_TEXT)
        add_btn(btns, 360, hy, 156, 24, "HIRE +1 ($250k)", rl.id, false, COL_GREEN)
        hy += 34
    }

    // Bottom-Left: Space Stations Infrastructure & ISRU Propellant Depots
    draw_panel(r, 16, 440, 520, 290, "ORBITAL STATIONS & ISRU FUEL DEPOTS", COL_CYAN)
    sy := f32(474)
    for obj in ws.u.objects {
        if !obj.alive || obj.kind != .Space_Station { continue }
        draw_text(r, 28, sy, fmt.tprintf("%-13s %-7s R:%d D:%4.0fkg I:%4.0fkg",
            obj.designation[:min(len(obj.designation), 13)],
            sim.SOLAR_BODIES[obj.orbit.parent].name[:min(len(sim.SOLAR_BODIES[obj.orbit.parent].name), 7)],
            obj.modules.refinery, obj.modules.propellant_depot_kg, obj.modules.water_ice_stock_kg),
            obj.owner_agency == ws.ag.id ? COL_GREEN : COL_TEXT)
        sy += 18
        if sy > 626 { break }
    }
    add_btn(btns, 28,  652, 160, 26, "BUILD STATION ($2M)",   "act_build_stn",   ws.ag.funds_usd >= 2_000_000, COL_CYAN)
    add_btn(btns, 194, 652, 152, 26, "SOLAR ($600k)",         "act_add_solar",   ws.ag.funds_usd >= 600_000, COL_GREEN)
    add_btn(btns, 352, 652, 168, 26, "REFINERY ($1.5M)",      "act_expand_stn",  ws.ag.funds_usd >= 1_500_000, COL_AMBER)
    add_btn(btns, 28,  686, 240, 28, "INSTALL SHIPYARD ($28M)",   "act_build_yard",  ws.ag.funds_usd >= 28_000_000, COL_TEXT)
    add_btn(btns, 280, 686, 240, 28, "CAPTURE ASTEROID ($35M)",   "act_capture_ast", ws.ag.funds_usd >= 35_000_000, COL_TEXT)

    // Right Pane: Government & Commercial Contract Board (Layered Mission Tiers + Real Verification!)
    draw_panel(r, 548, 78, 796, 652, "CONTRACT BOARD (LAYERED TIMESCALES & REAL OBJECTIVE VERIFICATION)", COL_AMBER)
    cy := f32(114)
    for c, idx in ws.ag.contracts {
        if c.completed { continue }
        ready := sim.contract_is_fulfilled(&ws.u, &ws.ag, c)
        tier_lbl := sim.mission_tier_label(c.tier)
        fill_rect(r, 562, cy, 768, 90, COL_BG)
        stroke_rect(r, 562, cy, 768, 90, ready ? COL_GREEN : (c.accepted ? COL_TEXT : COL_BORDER))
        draw_text(r, 574, cy + 10, fmt.tprintf("#%d %s  [%s]  <%s>", c.id, c.title[:min(len(c.title), 28)], c.client[:min(len(c.client), 22)], tier_lbl), COL_TEXT)
        draw_text(r, 574, cy + 30, c.brief[:min(len(c.brief), 88)], COL_DIM)
        st_txt := ready ? "OBJECTIVE VERIFIED" : (c.accepted ? "IN PROGRESS" : "OPEN")
        draw_text(r, 574, cy + 52, fmt.tprintf("REWARD: %s   |   TARGET #%d   |   %s",
            fmt_money(c.reward_usd), c.target_id, st_txt), ready ? COL_GREEN : COL_DIM)
        btn_lbl := c.accepted ? (ready ? "CLAIM PAYOUT" : "FOCUS TARGET") : "ACCEPT CONTRACT"
        add_btn(btns, 1140, cy + 48, 176, 28, btn_lbl, fmt.tprintf("ctr_%d", idx), ready, ready ? COL_GREEN : COL_BORDER)
        cy += 98
        if cy > 650 { break }
    }
}

// =========================================================================
// APP 9: ARCHIVE -- Filterable Forensic Log, Click-to-Focus & Rival Agencies
// =========================================================================
render_archive :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    draw_panel(r, 16, 78, 820, 652, "ARCHIVE // FORENSIC EVENT LOG (CLICK ENTRY TO JUMP 3D CAMERA)", COL_AMBER)
    add_btn(btns, 28,  108, 56, 22, "ALL",       "af_all", ws.archive_filter == -1)
    add_btn(btns, 88,  108, 74, 22, "COLLISN",   fmt.tprintf("af_%d", int(sim.Emergent_Event_Kind.Satellite_Collision)), ws.archive_filter == int(sim.Emergent_Event_Kind.Satellite_Collision))
    add_btn(btns, 166, 108, 66, 22, "STORM",     fmt.tprintf("af_%d", int(sim.Emergent_Event_Kind.Solar_Storm)), ws.archive_filter == int(sim.Emergent_Event_Kind.Solar_Storm))
    add_btn(btns, 236, 108, 70, 22, "GRAVITY",   fmt.tprintf("af_%d", int(sim.Emergent_Event_Kind.Gravity_Perturbation)), ws.archive_filter == int(sim.Emergent_Event_Kind.Gravity_Perturbation))
    add_btn(btns, 310, 108, 70, 22, "ARRIVAL",   fmt.tprintf("af_%d", int(sim.Emergent_Event_Kind.Deep_Space_Arrival)), ws.archive_filter == int(sim.Emergent_Event_Kind.Deep_Space_Arrival))
    add_btn(btns, 384, 108, 64, 22, "AERO",      fmt.tprintf("af_%d", int(sim.Emergent_Event_Kind.Aerobraking_Event)), ws.archive_filter == int(sim.Emergent_Event_Kind.Aerobraking_Event))
    add_btn(btns, 452, 108, 72, 22, "RAD/MISS",  fmt.tprintf("af_%d", int(sim.Emergent_Event_Kind.Radiation_Fault)), ws.archive_filter == int(sim.Emergent_Event_Kind.Radiation_Fault))
    add_btn(btns, 528, 108, 74, 22, "DEFENSE",   fmt.tprintf("af_%d", int(sim.Emergent_Event_Kind.Planetary_Defense)), ws.archive_filter == int(sim.Emergent_Event_Kind.Planetary_Defense))
    add_btn(btns, 606, 108, 74, 22, "TRIANG",    fmt.tprintf("af_%d", int(sim.Emergent_Event_Kind.Triangulation_Lock)), ws.archive_filter == int(sim.Emergent_Event_Kind.Triangulation_Lock))
    add_btn(btns, 686, 108, 136, 22, "SAVE SQLITE", "act_save_db", false)

    ey := f32(142)
    shown := 0
    for i := len(ws.u.events) - 1; i >= 0 && shown < 11; i -= 1 {
        ev := ws.u.events[i]
        if ws.archive_filter >= 0 && int(ev.kind) != ws.archive_filter { continue }
        ec := ev.kind == .Satellite_Collision || ev.kind == .Radiation_Fault || ev.kind == .Missed_Capture ? COL_RED :
              (ev.kind == .Gravity_Perturbation || ev.kind == .Interstellar_Visitor || ev.kind == .Solar_Storm || ev.kind == .Aerobraking_Event || ev.kind == .Planetary_Defense ? COL_AMBER : COL_TEXT)
        fill_rect(r, 28, ey, 796, 44, COL_BG)
        stroke_rect(r, 28, ey, 796, 44, COL_BORDER)
        draw_text(r, 38, ey + 6, fmt.tprintf("EV#%03d T+%dd [%v] %s",
            ev.seq, (ev.occurred_s - ws.u.epoch_s) / 86400, ev.kind, ev.headline[:min(len(ev.headline), 46)]), ec)
        draw_text(r, 38, ey + 24, ev.detail[:min(len(ev.detail), 78)], COL_DIM)
        if ev.object_id != 0 {
            add_btn(btns, 726, ey + 10, 88, 22, "3D FOCUS", fmt.tprintf("foc_%d", ev.object_id), false)
        }
        ey += 50
        shown += 1
    }
    if shown == 0 {
        draw_text(r, 32, ey, "No matching events logged yet. Advance simulation time or perform operations.", COL_DIM)
    }

    // Right Pane: Rival & Cooperative Space Agencies (from Astra 6.3 dossiers!)
    draw_panel(r, 848, 78, 496, 652, "KNOWN SPACE AGENCIES & RELAY CONSORTIA (0RB1T.MR-Y.DEV)", COL_CYAN)
    ay := f32(114)
    for ag_p in sim.RIVAL_AGENCIES {
        draw_text(r, 860, ay, fmt.tprintf("%-10s %s", ag_p.callsign[:min(len(ag_p.callsign), 10)], ag_p.full_name[:min(len(ag_p.full_name), 36)]), COL_TEXT)
        draw_text(r, 860, ay + 14, fmt.tprintf(" Focus: %s", ag_p.specialty[:min(len(ag_p.specialty), 44)]), COL_DIM)
        draw_text(r, 860, ay + 28, fmt.tprintf(" Relay: %s", ag_p.relay_policy[:min(len(ag_p.relay_policy), 44)]), COL_DIM)
        ay += 52
        if ay > 680 { break }
    }
}
