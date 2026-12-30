package desk

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import sdl "vendor:sdl3"
import sim "../src/sim"

workstation_init :: proc(load_cfg := true) -> Workstation {
    ws := Workstation{
        active_app          = .TRACK,
        track_view          = .Earth_LEO,
        u                   = sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA"),
        es                  = sim.emergent_init(),
        ag                  = sim.agency_init("POS-ALPHA", "Meridian Orbital Dynamics", 4_500_000),
        cam_yaw             = 0.72,
        cam_pitch           = 0.44,
        cam_dist_km         = 24_000.0,
        grid_on             = true,
        orbits_on           = true,
        catlog_filter       = -1,
        archive_filter      = -1,
        traject_dest        = .Jupiter,
        traject_peri_alt_km = 50.0,
        clock_policy        = .Solo_Sandbox,
        porkchop_day        = -1,
        launch_target       = .Earth,
        launch_bp           = sim.Spacecraft_Blueprint{
            name           = "0RB1T-SAT-1",
            bus            = .MicroSat_Bus,
            propulsion     = .Hydrazine_RCS,
            power_source   = .Solar_Array,
            heat_shield_kg = 0.0,
            rad_hardening  = 0.25,
            propellant_kg  = 400.0,
            instruments    = {.Optical_Imager, .Deep_Relay_Dish},
            launcher       = .Small_LEO_Rocket,
            autonomy       = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Mine_And_Flag_Platinum, .Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode},
        },
        last_message      = "0RB1T // RESTRICTED ACCESS GRANTED. 1,540+ tracks + Real-World Sky + Shared Sky ready.",
        map_hits          = make([dynamic]struct{ x, y: f32, obj_id: u64 }),
        selected_real_idx = -1,
        focus_real_idx    = -1,
        real_hits         = make([dynamic]struct{ x, y: f32, idx: int }),
    }
    ws.realsky, _ = sim.realsky_load_baked()
    if load_cfg {
        desk_config_load(&ws)
    } else {
        ws.cloud.server_url = strings.clone(DEFAULT_SERVER_URL)
        ws.cloud.sync_status = "GUEST"
        ws.cloud.shared_status = "SOLO"
        set_buf_str(ws.cloud.input_url[:], &ws.cloud.input_url_len, DEFAULT_SERVER_URL)
        apply_desk_theme(.Dark, 0)
    }
    if ws.cloud.shared_sky_on {
        ws.clock_policy = .Multiplayer_Realtime
    }
    sim.agency_refresh_contracts(&ws.u, &ws.ag)
    if wren, ok := sim.universe_find_by_designation(&ws.u, "WREN-01"); ok {
        ws.selected_probe_id = wren.id
        ws.selected_obj_id = wren.id
    }
    return ws
}

workstation_destroy :: proc(ws: ^Workstation) {
    sim.universe_destroy(&ws.u)
    sim.emergent_destroy(&ws.es)
    sim.agency_destroy(&ws.ag)
    sim.realsky_destroy(&ws.realsky)
    delete(ws.map_hits)
    delete(ws.real_hits)
    delete(ws.cloud.server_url)
    delete(ws.cloud.handle)
    delete(ws.cloud.token)
    delete(ws.cloud.recovery_key)
}

render_workstation :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    clear(btns)
    fill_rect(r, 0, 0, WIN_W, WIN_H, COL_BG)
    stroke_rect(r, 0, 0, WIN_W, WIN_H, COL_BORDER)

    // 1. Top archival micro-strip with Style 04 Theme / Accent / ORBI / Real Sky / Shared Sky / Account controls (y: 0..24)
    fill_rect(r, 1, 1, WIN_W - 2, 23, COL_HEADER)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, 0, 24, WIN_W, 24)
    draw_text(r, 12, 8, fmt.tprintf("0RB1T %s  //  TRACKS %d  .  FUNDS %s",
        sim.ORBIT_VERSION, len(ws.u.objects), fmt_money(ws.ag.funds_usd)), COL_DIM)

    // Interactive v5 workstation toolbar buttons in top-right micro-strip
    add_btn(btns, 702,  3, 74,  18, theme_label(ws.theme), "cycle_theme", false)
    add_btn(btns, 780,  3, 88,  18, "  ACCENT",            "toggle_accent_picker", ws.cloud.accent_picker_open, COL_AMBER)
    add_btn(btns, 872,  3, 64,  18, "ORBI",                "toggle_orbi", !ws.orbi_tucked)
    add_btn(btns, 940,  3, 98,  18, realsky_mode_label(ws.realsky_mode), "cycle_realsky", ws.realsky_mode != .Off, COL_REAL_SAT)
    sky_lbl := ws.cloud.shared_sky_on ? fmt.tprintf("SHARED:%d", max(1, ws.cloud.shared_agencies)) : "SOLO SKY"
    add_btn(btns, 1042, 3, 108, 18, sky_lbl, "toggle_shared_sky", ws.cloud.shared_sky_on, COL_GREEN)
    acct_lbl := len(ws.cloud.handle) > 0 ? fmt.tprintf("@%s", ws.cloud.handle[:min(len(ws.cloud.handle), 12)]) : "CLOUD ACCOUNT"
    add_btn(btns, 1154, 3, 194, 18, acct_lbl, "open_account_modal", len(ws.cloud.token) >= 16, COL_AMBER)

    // 2. Console header bar with stepped 3-bar glyph + MISSION CTRL toggle + 9-app dock (y: 24..68)
    fill_rect(r, 1, 25, WIN_W - 2, 43, COL_PANEL)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, 0, 68, WIN_W, 68)
    fill_rect(r, 14, 36, 22, 3, COL_TEXT)
    fill_rect(r, 18, 43, 14, 3, COL_TEXT)
    fill_rect(r, 22, 50, 6,  3, COL_TEXT)
    draw_text(r, 44, 38, "0RB1T", COL_TEXT, 1.45)

    is_mc := ws.layout == .Mission_Control
    add_btn(btns, 142, 34, 126, 24, is_mc ? "MISSION CTRL" : "9-APP SUITE", "toggle_layout", is_mc, COL_AMBER)
    draw_text(r, 278, 42, is_mc ? "ALL-IN-ONE COCKPIT (ZERO-TAB)" : "SOLAR NETWORK / STN 01", COL_DIM)

    // 9-App monochrome segmented dock in header right
    ax := f32(512)
    for app_id in App_ID {
        add_btn(btns, ax, 33, 88, 25, APP_NAMES[app_id][2:], fmt.tprintf("app_%d", int(app_id)), !is_mc && ws.active_app == app_id)
        ax += 92
    }

    // 3. ORBI Companion Ribbon (tuckable) + Active Application or Zero-Tab Mission Control Viewport
    top_y := render_orbi_ribbon(r, ws, btns)
    if ws.layout == .Mission_Control {
        render_mission_control(r, ws, btns, top_y)
    } else {
        switch ws.active_app {
        case .TRACK:   render_track(r, ws, btns, top_y)
        case .CATLOG:  render_catlog(r, ws, btns, top_y)
        case .FLIGHT:  render_flight(r, ws, btns, top_y)
        case .TRAJECT: render_traject(r, ws, btns, top_y)
        case .SPECTRA: render_spectra(r, ws, btns, top_y)
        case .LAUNCH:  render_launch(r, ws, btns, top_y)
        case .NETWORK: render_network(r, ws, btns, top_y)
        case .AGENCY:  render_agency(r, ws, btns, top_y)
        case .ARCHIVE: render_archive(r, ws, btns, top_y)
        }
    }

    // 4. Bottom Tape Replay / Mission Clock Deck (y: 740..840)
    fill_rect(r, 1, 740, WIN_W - 2, 99, COL_HEADER)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, 0, 740, WIN_W, 740)
    elapsed_s := ws.u.now_s - ws.u.epoch_s
    days := elapsed_s / 86400
    hrs := (elapsed_s % 86400) / 3600
    mins := (elapsed_s % 3600) / 60
    secs := elapsed_s % 60
    draw_text(r, 16, 754, "TAPE REPLAY", COL_DIM)
    draw_text(r, 118, 752, fmt.tprintf("T+ %02dd %02d:%02d:%02d", days, hrs, mins, secs), COL_AMBER, 1.25)
    draw_text(r, 316, 754, ws.last_message[:min(len(ws.last_message), 60)], COL_DIM)

    is_mp := ws.clock_policy == .Multiplayer_Realtime
    add_btn(btns, 818,  748, 138, 26, is_mp ? "CLOCK: LIVE 1:1" : "CLOCK: SOLO", "toggle_clock_policy", is_mp)
    add_btn(btns, 962,  748, 76, 26, "+1h",            "step_1h",  false)
    add_btn(btns, 1044, 748, 152, 26, "Step forward >", "step_12h", false)
    add_btn(btns, 1202, 748, 74, 26, "+90d >>",        "step_90d", false)
    add_btn(btns, 1282, 748, 62, 26, "Reset",          "reset_3d", false)

    // Timeline rule + diagonal hatched occultation zone + accent playhead
    tx0 :: f32(16)
    txw :: f32(1328)
    ty0 :: f32(790)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, tx0, ty0, tx0 + txw, ty0)
    sdl.RenderLine(r, tx0, ty0 + 16, tx0 + txw, ty0 + 16)
    hx0 := tx0 + txw * 0.26
    hxw := txw * 0.60
    set_col(r, COL_GRID)
    for hx := hx0; hx < hx0 + hxw; hx += 8 {
        sdl.RenderLine(r, hx, ty0 + 16, min(hx0 + hxw, hx + 8), ty0)
    }
    draw_text(r, hx0 + hxw * 0.42, ty0 + 4, "NO CONTACT / DEEP-SPACE WINDOW", COL_DIM)
    cycle := f32((elapsed_s % 21600 + 21600) % 21600) / 21600.0
    phx := tx0 + cycle * txw
    set_col(r, COL_AMBER)
    sdl.RenderLine(r, phx, ty0 - 6, phx, ty0 + 22)
    fill_rect(r, phx - 4, ty0 - 8, 9, 4, COL_AMBER)
    draw_text(r, tx0, 816, "00:00", COL_DIM)
    draw_text(r, tx0 + txw * 0.25, 816, "01:30", COL_DIM)
    draw_text(r, tx0 + txw * 0.50, 816, "03:00", COL_DIM)
    draw_text(r, tx0 + txw * 0.75, 816, "04:30", COL_DIM)
    draw_text(r, tx0 + txw - 40, 816, "06:00", COL_DIM)

    // Draw base workstation buttons first, plus live color swatch dot on ACCENT button
    base_cnt := len(btns^)
    for i in 0..<base_cnt {
        draw_button(r, btns[i])
    }
    fill_rect(r, 785, 7, 10, 10, ACCENT_PRESETS[ws.accent_idx].col)
    stroke_rect(r, 785, 7, 10, 10, COL_BORDER)

    // Render overlays (accent popover + Proxmox Account modal) and draw their buttons on top
    render_overlays(r, ws, btns)
    for i in base_cnt..<len(btns^) {
        draw_button(r, btns[i])
    }
}

handle_ws_button :: proc(id: string, ws: ^Workstation) {
    // v5 Theme, Accent, Layout, ORBI, Real Sky, Shared Sky, Proxmox Account handlers
    if strings.has_prefix(id, "pick_acc_") {
        if v, ok := strconv.parse_int(id[9:], 10); ok && v >= 0 && v < len(ACCENT_PRESETS) {
            ws.accent_idx = v
            apply_desk_theme(ws.theme, ws.accent_idx)
            ws.cloud.accent_picker_open = false
            desk_config_save(ws)
            ws.last_message = fmt.tprintf("Highlight accent set to %s (%s).", ACCENT_PRESETS[v].name, ACCENT_PRESETS[v].hex)
        }
        return
    }
    if strings.has_prefix(id, "real_jump_") {
        if v, ok := strconv.parse_int(id[10:], 10); ok {
            ws_focus_real_object(ws, v)
        }
        return
    }
    if strings.has_prefix(id, "acct_tab_") {
        if v, ok := strconv.parse_int(id[9:], 10); ok && v >= 0 && v <= 2 {
            ws.cloud.modal_tab = Account_Modal_Tab(v)
            ws.cloud.modal_msg = ""
        }
        return
    }
    if strings.has_prefix(id, "acct_fld_") {
        if v, ok := strconv.parse_int(id[9:], 10); ok && v >= 0 && v <= 3 {
            ws.cloud.focus_field = Account_Focus_Field(v)
        }
        return
    }

    // App switcher (automatically returns from Mission Control to the chosen app)
    if strings.has_prefix(id, "app_") {
        if v, ok := strconv.parse_int(id[4:], 10); ok && v >= 0 && v < len(App_ID) {
            ws.layout = .Classic_9App
            ws.active_app = App_ID(v)
        }
        return
    }
    // Catalog filters & row select
    if id == "cf_all" { ws.catlog_filter = -1; ws.catlog_page = 0; return }
    if strings.has_prefix(id, "cf_") {
        if v, ok := strconv.parse_int(id[3:], 10); ok { ws.catlog_filter = v; ws.catlog_page = 0 }
        return
    }
    if strings.has_prefix(id, "sel_") {
        if v, ok := strconv.parse_u64_of_base(id[4:], 10); ok {
            ws.selected_obj_id = v
            ws.selected_real_idx = -1
        }
        return
    }
    if strings.has_prefix(id, "prb_") {
        if v, ok := strconv.parse_u64_of_base(id[4:], 10); ok { ws.selected_probe_id = v; ws.selected_obj_id = v }
        return
    }
    if strings.has_prefix(id, "aut_") {
        if v, ok := strconv.parse_int(id[4:], 10); ok && v >= 0 && v < 5 {
            if prb, ok_p := sim.universe_find_object(&ws.u, ws.selected_probe_id); ok_p {
                flags := [5]sim.Autonomy_Rule{
                    .Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Mine_And_Flag_Platinum,
                    .Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode,
                }
                prb.autonomy_rules ~= {flags[v]}
                ws.last_message = fmt.tprintf("Updated autonomy rule %v on %s.", flags[v], prb.designation)
            }
        }
        return
    }
    if strings.has_prefix(id, "hire_") {
        if v, ok := strconv.parse_int(id[5:], 10); ok && v >= 0 && v < len(sim.Staff_Role) {
            if sim.agency_hire_staff(&ws.ag, sim.Staff_Role(v)) {
                ws.last_message = "Hired +1 specialist engineer (-$250k)."
            } else {
                ws.last_message = "Insufficient funds to hire personnel."
            }
        }
        return
    }
    if id == "af_all" { ws.archive_filter = -1; return }
    if strings.has_prefix(id, "af_") {
        if v, ok := strconv.parse_int(id[3:], 10); ok { ws.archive_filter = v }
        return
    }
    if strings.has_prefix(id, "foc_") {
        if v, ok := strconv.parse_u64_of_base(id[4:], 10); ok {
            ws.active_app = .TRACK
            ws_focus_object(ws, v)
        }
        return
    }
    if strings.has_prefix(id, "ctr_") {
        if idx, ok := strconv.parse_int(id[4:], 10); ok && idx >= 0 && idx < len(ws.ag.contracts) {
            c := ws.ag.contracts[idx]
            if c.accepted && !sim.contract_is_fulfilled(&ws.u, &ws.ag, c) {
                ws.active_app = .TRACK
                ws_focus_object(ws, c.target_id)
                ws.last_message = fmt.tprintf("Focused contract target #%d -- complete objective before claiming.", c.target_id)
            } else {
                _, msg := sim.agency_claim_contract(&ws.u, &ws.ag, idx, ws.u.now_s)
                ws.last_message = msg
            }
        }
        return
    }

    switch id {
    case "cycle_theme":
        ws.theme = Desk_Theme((int(ws.theme) + 1) % 3)
        apply_desk_theme(ws.theme, ws.accent_idx)
        desk_config_save(ws)
        ws.last_message = fmt.tprintf("Style 04 theme switched to %s (persisted).", theme_label(ws.theme))
    case "toggle_accent_picker":
        ws.cloud.accent_picker_open = !ws.cloud.accent_picker_open
    case "toggle_layout":
        ws.layout = ws.layout == .Classic_9App ? .Mission_Control : .Classic_9App
        desk_config_save(ws)
        ws.last_message = ws.layout == .Mission_Control ? "Zero-Tab MISSION CONTROL cockpit active." : "Classic 9-App workstation suite active."
    case "toggle_orbi":
        ws.orbi_tucked = !ws.orbi_tucked
        desk_config_save(ws)
    case "orbi_guide":
        handle_orbi_guide(ws)
    case "cycle_realsky":
        ws.realsky_mode = Real_Sky_Mode((int(ws.realsky_mode) + 1) % 3)
        if ws.realsky_mode != .Off && !ws.realsky_live_fetched {
            desk_realsky_refresh(ws)
        }
        if ws.realsky_mode == .Off {
            ws.selected_real_idx = -1
            ws.focus_real_idx = -1
        } else if ws.selected_real_idx < 0 {
            if iss := desk_find_realsky_idx(ws, "ISS"); iss >= 0 { ws.selected_real_idx = iss }
        }
        desk_config_save(ws)
        ws.last_message = fmt.tprintf("Real-World Sky mode: %s (%d live spacecraft & NEOs).", realsky_mode_label(ws.realsky_mode), len(ws.realsky.objects))
    case "realsky_refresh":
        desk_realsky_refresh(ws)
    case "real_focus":
        if ws.focus_real_idx == ws.selected_real_idx && ws.focus_real_idx >= 0 {
            ws.focus_real_idx = -1
            ws_set_track_view(ws, ws.track_view)
        } else if ws.selected_real_idx >= 0 {
            ws_focus_real_object(ws, ws.selected_real_idx)
        }
    case "real_clear":
        ws.selected_real_idx = -1
        ws.focus_real_idx = -1
    case "toggle_shared_sky":
        if ws.cloud.shared_sky_on {
            ws.cloud.shared_sky_on = false
            ws.clock_policy = .Solo_Sandbox
            ws.cloud.shared_status = "SOLO"
            desk_config_save(ws)
            ws.last_message = "Switched to SOLO SANDBOX mode (time-warp unlocked)."
        } else {
            ws.cloud.shared_sky_on = true
            ws.clock_policy = .Multiplayer_Realtime
            if !desk_shared_sky_sync(ws, true) {
                ws.cloud.shared_sky_on = false
                ws.clock_policy = .Solo_Sandbox
            }
            desk_config_save(ws)
        }
    case "open_account_modal":
        ws.cloud.modal_open = !ws.cloud.modal_open
        ws.cloud.accent_picker_open = false
        if ws.cloud.modal_open { ws.cloud.focus_field = .Handle }
    case "acct_close":
        ws.cloud.modal_open = false
    case "acct_submit":
        desk_account_submit(ws)
    case "acct_push":
        desk_account_push_save(ws)
    case "acct_pull":
        desk_account_pull_save(ws)
    case "acct_logout":
        delete(ws.cloud.token); ws.cloud.token = ""
        delete(ws.cloud.handle); ws.cloud.handle = ""
        delete(ws.cloud.recovery_key); ws.cloud.recovery_key = ""
        ws.cloud.sync_status = "GUEST"
        ws.cloud.modal_msg = "Signed out cleanly."
        desk_config_save(ws)
    case "tv_solar": ws_set_track_view(ws, .Solar_Full)
    case "tv_inner": ws_set_track_view(ws, .Inner_System)
    case "tv_belt":  ws_set_track_view(ws, .Belt_Jupiter)
    case "tv_earth": ws_set_track_view(ws, .Earth_LEO)
    case "tv_luna":  ws_set_track_view(ws, .Luna_System)
    case "tv_mars":  ws_set_track_view(ws, .Mars_System)
    case "tv_jup":   ws_set_track_view(ws, .Jupiter_System)
    case "toggle_grid":   ws.grid_on = !ws.grid_on
    case "toggle_orbits": ws.orbits_on = !ws.orbits_on
    case "toggle_clock_policy":
        if ws.clock_policy == .Solo_Sandbox {
            ws.clock_policy = .Multiplayer_Realtime
            ws.last_message = "Clock locked to LIVE 1:1 MULTIPLAYER mode (manual time-warp disabled; 1:1 realtime only)."
        } else {
            ws.clock_policy = .Solo_Sandbox
            ws.last_message = "Clock set to SOLO SANDBOX mode (+1h / +12h / +90d forward steps enabled)."
        }
    case "reset_3d":
        if ws.focus_obj_id != 0 { ws_focus_object(ws, ws.focus_obj_id) } else { ws_set_track_view(ws, ws.track_view) }
    case "exit_focus":
        ws_set_track_view(ws, ws.track_view)
    case "toggle_focus":
        if ws.focus_obj_id == ws.selected_obj_id && ws.focus_obj_id != 0 {
            ws_set_track_view(ws, ws.track_view)
        } else {
            ws_focus_object(ws, ws.selected_obj_id)
        }
    case "step_1h", "step_12h", "step_90d":
        step_s := id == "step_1h" ? i64(3600) : (id == "step_12h" ? i64(12 * 3600) : i64(90 * 86400))
        chk := sim.validate_clock_step(ws.clock_policy, step_s)
        if !chk.allowed {
            ws.last_message = chk.reason
            return
        }
        prev := ws.u.now_s
        sim.universe_advance(&ws.u, &ws.es, prev + chk.effective_step_s, ws.ag.id)
        net, _, _ := sim.agency_advance_economy(&ws.u, &ws.ag, prev, ws.u.now_s)
        sim.agency_refresh_contracts(&ws.u, &ws.ag)
        lbl := id == "step_1h" ? "+1h" : (id == "step_12h" ? "+12h" : "+90d")
        ws.last_message = fmt.tprintf("Advanced %s (net %s, events %d, Kp %.1f).", lbl, fmt_money(net), len(ws.u.events), ws.es.weather.kp_index)
    case "cat_prev": ws.catlog_page = max(0, ws.catlog_page - 1)
    case "cat_next": ws.catlog_page += 1
    case "jump_track":   ws.active_app = .TRACK
    case "jump_catlog":  ws.active_app = .CATLOG
    case "jump_spectra": ws.active_app = .SPECTRA
    case "jump_traject": ws.active_app = .TRAJECT
    case "act_observe":
        res := sim.act_observe_object_with_agency(&ws.u, &ws.ag, ws.selected_obj_id, ws.u.now_s)
        if res.ok {
            sim.agency_sell_science(&ws.ag, res.reward_usd)
            if obj, ok_o := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok_o {
                desk_shared_claim_discovery(ws, obj)
            }
        }
        ws.last_message = res.summary
    case "act_survey":
        if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
            res: sim.Action_Result
            if obj.kind == .Unidentified_Object {
                _ = sim.act_observe_object_with_agency(&ws.u, &ws.ag, obj.id, ws.u.now_s)
                _ = sim.act_observe_object_with_agency(&ws.u, &ws.ag, obj.id, ws.u.now_s)
                res = sim.act_classify_unidentified(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            } else if obj.kind == .Asteroid {
                res = sim.act_survey_asteroid(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            } else if obj.kind == .Derelict_Spacecraft {
                res = sim.act_investigate_derelict(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            } else {
                res = sim.act_observe_object_with_agency(&ws.u, &ws.ag, obj.id, ws.u.now_s)
            }
            if res.ok {
                desk_shared_claim_discovery(ws, obj)
            }
            if res.ok && res.reward_usd > 0 {
                queued := sim.agency_queue_science(&ws.ag, res.reward_usd)
                ws.last_message = fmt.tprintf("%s (Queued +%s science for brokering).", res.summary, fmt_money(queued))
            } else {
                ws.last_message = res.summary
            }
        }
    case "act_service", "act_mine":
        if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
            access := sim.check_physical_operation_access(&ws.u, ws.ag.id, obj^, ws.u.now_s)
            if !access.allowed {
                ws.last_message = access.reason
                return
            }
            if access.via_leo_tug {
                if ws.ag.funds_usd < access.tug_fee_usd {
                    ws.last_message = fmt.tprintf("Need $%d for commercial LEO tug.", access.tug_fee_usd)
                    return
                }
                ws.ag.funds_usd -= access.tug_fee_usd
            }
            res: sim.Action_Result
            if obj.kind == .Artificial_Satellite || obj.kind == .Player_Probe {
                res = sim.act_service_satellite(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            } else {
                res = sim.act_mine_asteroid(&ws.u, ws.ag.id, obj.id, 24.0, ws.u.now_s)
            }
            if res.ok { ws.ag.funds_usd += res.reward_usd; ws.ag.ore_revenue_usd += res.reward_usd }
            ws.last_message = res.summary
        }
    case "act_redirect":
        if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
            access := sim.check_physical_operation_access(&ws.u, ws.ag.id, obj^, ws.u.now_s)
            if !access.allowed {
                ws.last_message = access.reason
                return
            }
            res: sim.Action_Result
            if access.craft_id != 0 {
                res = sim.act_redirect_asteroid_physical(&ws.u, ws.ag.id, access.craft_id, obj.id, 8.5, ws.u.now_s)
            } else {
                res = sim.act_redirect_asteroid(&ws.u, ws.ag.id, obj.id, 15.0, ws.u.now_s)
            }
            ws.last_message = res.summary
        }
    case "act_detumble":
        if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
            access := sim.check_physical_operation_access(&ws.u, ws.ag.id, obj^, ws.u.now_s)
            if !access.allowed {
                ws.last_message = access.reason
                return
            }
            if access.craft_id != 0 {
                if tug, ok_t := sim.universe_find_object(&ws.u, access.craft_id); ok_t {
                    _, dv_used, msg := sim.detumble_object(tug, obj, ws.u.now_s)
                    ws.last_message = fmt.tprintf("%s (%.1f m/s spent by %s)", msg, dv_used, tug.designation)
                }
            } else if access.via_leo_tug {
                ws.ag.funds_usd -= access.tug_fee_usd
                obj.is_tumbling = false
                obj.spin_period_s = 0.0
                ws.last_message = fmt.tprintf("Commercial LEO tug detumbled %s (-$%d).", obj.designation, access.tug_fee_usd)
            }
        }
    case "act_triangulate":
        if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
            obs_a := len(ws.ag.ground_stations) > 0 ? sim.ground_station_helio_pos(ws.ag.ground_stations[0], ws.u.now_s) : sim.Vec3{}
            partner_gs := sim.Ground_Station{name = "CANBERRA-COOP", latitude_deg = -35.4, longitude_deg = 148.98, dish_m = 34.0}
            obs_b := sim.ground_station_helio_pos(partner_gs, ws.u.now_s)
            // Use a deep-space Sun-Earth L4/L5 relay as baseline B if available for huge AU-scale parallax!
            for rel in ws.u.objects {
                if rel.alive && rel.is_relay && (rel.lagrange_point == .L4 || rel.lagrange_point == .L5) {
                    obs_b, _ = sim.resolve_object_heliocentric_pos(rel, ws.u.now_s)
                    break
                }
            }
            tres := sim.apply_cooperative_triangulation(&ws.u, ws.ag.id, "COOP-DSN", obs_a, obs_b, obj.id, ws.u.now_s)
            if tres.ok {
                ws.ag.funds_usd += tres.split_bonus_usd
                ws.last_message = fmt.tprintf("Triangulated %s: baseline %.0f km, sigma -> %.2f km (+%s split).",
                    obj.designation, tres.baseline_km, tres.combined_sigma_km, fmt_money(tres.split_bonus_usd))
            } else {
                ws.last_message = "Triangulation geometry degenerate for selected target."
            }
        }
    case "act_send_mcc":
        _, _, _, msg := sim.queue_probe_command_rf(&ws.u, &ws.es, &ws.ag, ws.selected_probe_id, .Midcourse_Correction, 0, .Sun, 15.0, 0.0, 0, ws.u.now_s)
        ws.last_message = msg
    case "act_refuel_depot":
        if prb, ok_p := sim.universe_find_object(&ws.u, ws.selected_probe_id); ok_p {
            refueled := false
            for &stn in ws.u.objects {
                if stn.alive && stn.kind == .Space_Station && stn.orbit.parent == prb.orbit.parent {
                    rres := sim.refuel_craft_at_station(prb, &stn, ws.u.now_s)
                    ws.last_message = rres.summary
                    refueled = true
                    break
                }
            }
            if !refueled {
                ws.last_message = "No orbital fuel depot station in selected craft's parent zone."
            }
        }
    case "act_salvage":
        if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
            access := sim.check_physical_operation_access(&ws.u, ws.ag.id, obj^, ws.u.now_s)
            if !access.allowed {
                ws.last_message = access.reason
                return
            }
            if access.via_leo_tug { ws.ag.funds_usd -= access.tug_fee_usd }
            res: sim.Action_Result
            if obj.kind == .Comet {
                res = sim.act_collect_comet_sample(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            } else {
                res = sim.act_salvage_debris(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            }
            if res.ok { ws.ag.funds_usd += res.reward_usd }
            ws.last_message = res.summary
        }
    case "act_repurpose":
        if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
            res: sim.Action_Result
            if obj.kind == .Natural_Moon {
                res = sim.act_explore_and_build_moon(&ws.u, ws.ag.id, obj.id, true, ws.u.now_s)
            } else {
                res = sim.act_repurpose_derelict(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            }
            ws.last_message = res.summary
        }
    case "act_coop":
        for obj in ws.u.objects {
            if obj.alive && obj.kind == .Player_Probe && obj.owner_agency != ws.ag.id {
                res := sim.act_communicate_and_cooperate(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
                if res.ok { ws.ag.funds_usd += res.reward_usd }
                ws.last_message = res.summary
                break
            }
        }
    case "act_sell_sci":
        _, _, msg := sim.agency_broker_science(&ws.ag)
        ws.last_message = msg
    case "td_geo":   ws.traject_dest = .Earth
    case "td_moon":  ws.traject_dest = .Moon
    case "td_mars":  ws.traject_dest = .Mars
    case "td_ceres": ws.traject_dest = .Ceres
    case "td_jup":   ws.traject_dest = .Jupiter
    case "td_sat":   ws.traject_dest = .Saturn
    case "toggle_aero":
        ws.traject_aerocapture = !ws.traject_aerocapture
        ws.last_message = ws.traject_aerocapture ? "Aerocapture armed (saves capture burn dv; requires heat shield!)." : "Aerocapture disarmed (propulsive orbit insertion)."
    case "aero_m10": ws.traject_peri_alt_km = max(15.0, ws.traject_peri_alt_km - 10.0)
    case "aero_p10": ws.traject_peri_alt_km = min(400.0, ws.traject_peri_alt_km + 10.0)
    case "exec_transfer_cap", "exec_transfer_flyby":
        r1 := ws.traject_dest == .Moon || ws.traject_dest == .Earth ? 6_820.0 : sim.SOLAR_BODIES[.Earth].orbit.a_km
        r2 := ws.traject_dest == .Moon ? 384_400.0 : (ws.traject_dest == .Earth ? 42_164.0 : sim.SOLAR_BODIES[ws.traject_dest].orbit.a_km)
        parent := ws.traject_dest == .Moon || ws.traject_dest == .Earth ? sim.Body_ID.Earth : sim.Body_ID.Sun
        p := sim.plan_hohmann_transfer(parent, r1, r2)
        dv1 := p.dv1_ms
        dv2 := p.dv2_ms
        tof_s := i64(p.transfer_time_s)
        if ws.traject_dest != .Earth && ws.traject_dest != .Moon && ws.porkchop_dest == ws.traject_dest && ws.porkchop_cache.best_sol.ok {
            dv1 = ws.porkchop_cache.best_sol.dv_depart_ms
            dv2 = ws.porkchop_cache.best_sol.dv_arrive_ms
            tof_s = i64(ws.porkchop_cache.best_sol.tof_s)
        }
        rules: sim.Autonomy_Rules
        if id == "exec_transfer_cap" {
            rules = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode}
        } else {
            rules = {.Auto_Survey_On_Arrival, .Auto_Low_Power_Safe_Mode}
        }
        use_aero := id == "exec_transfer_cap" && ws.traject_aerocapture
        _, _, msg := sim.schedule_probe_transfer(&ws.u, &ws.es, ws.ag.id, ws.selected_probe_id, ws.traject_dest, 0,
            ws.u.now_s, tof_s, dv1, dv2, rules, use_aero, ws.traject_peri_alt_km)
        ws.last_message = msg
    case "lb_0": ws.launch_bp.bus = .MicroSat_Bus
    case "lb_1": ws.launch_bp.bus = .Explorer_Bus
    case "lb_2": ws.launch_bp.bus = .DeepSpace_Bus
    case "lb_3": ws.launch_bp.bus = .Mining_Rig_Bus
    case "lb_4": ws.launch_bp.bus = .Station_Core_Bus
    case "lp_0": ws.launch_bp.propulsion = .Hydrazine_RCS
    case "lp_1": ws.launch_bp.propulsion = .Biprop_Hypergolic
    case "lp_2": ws.launch_bp.propulsion = .Hall_Ion_Drive
    case "lp_3": ws.launch_bp.propulsion = .Nuclear_Thermal; ws.launch_bp.cryo_tank = true
    case "lpw_0": ws.launch_bp.power_source = .Solar_Array
    case "lpw_1": ws.launch_bp.power_source = .RTG_Nuclear
    case "lpw_2": ws.launch_bp.power_source = .Fission_Reactor
    case "lcryo_tog": ws.launch_bp.cryo_tank = !ws.launch_bp.cryo_tank
    case "ltps_cyc":
        if ws.launch_bp.heat_shield_kg < 10.0 { ws.launch_bp.heat_shield_kg = 120.0 }
        else if ws.launch_bp.heat_shield_kg < 200.0 { ws.launch_bp.heat_shield_kg = 350.0 }
        else if ws.launch_bp.heat_shield_kg < 500.0 { ws.launch_bp.heat_shield_kg = 700.0 }
        else { ws.launch_bp.heat_shield_kg = 0.0 }
    case "lrad_cyc":
        if ws.launch_bp.rad_hardening < 0.1 { ws.launch_bp.rad_hardening = 0.50 }
        else if ws.launch_bp.rad_hardening < 0.7 { ws.launch_bp.rad_hardening = 0.85 }
        else { ws.launch_bp.rad_hardening = 0.0 }
    case "lprop_m500": ws.launch_bp.propellant_kg = max(0.0, ws.launch_bp.propellant_kg - 500.0)
    case "lprop_m100": ws.launch_bp.propellant_kg = max(0.0, ws.launch_bp.propellant_kg - 100.0)
    case "lprop_p100": ws.launch_bp.propellant_kg = min(12_000.0, ws.launch_bp.propellant_kg + 100.0)
    case "lprop_p500": ws.launch_bp.propellant_kg = min(12_000.0, ws.launch_bp.propellant_kg + 500.0)
    case "li_0": ws.launch_bp.instruments ~= {.Optical_Imager}
    case "li_1": ws.launch_bp.instruments ~= {.Synthetic_Radar}
    case "li_2": ws.launch_bp.instruments ~= {.Mass_Spectrometer}
    case "li_3": ws.launch_bp.instruments ~= {.Mining_Drill}
    case "li_4": ws.launch_bp.instruments ~= {.Servicing_Arm}
    case "li_5": ws.launch_bp.instruments ~= {.Sample_Capsule}
    case "li_6": ws.launch_bp.instruments ~= {.Deep_Relay_Dish}
    case "ll_0": ws.launch_bp.launcher = .Small_LEO_Rocket
    case "ll_1": ws.launch_bp.launcher = .Medium_GTO_Rocket
    case "ll_2": ws.launch_bp.launcher = .Heavy_Interplanetary
    case "exec_launch":
        m_pre := sim.evaluate_blueprint(&ws.u, ws.ag.id, ws.launch_bp, ws.launch_target)
        grant: i64 = !ws.orbi.first_grant_used ? min(i64(1_000_000), max(i64(0), m_pre.final_cost_usd - 450_000)) : 0
        if grant > 0 { ws.ag.funds_usd += grant }
        pid, _, ok_l, msg := sim.agency_launch_spacecraft(&ws.u, &ws.ag, ws.launch_bp, ws.launch_target, ws.u.now_s)
        if ok_l {
            ws.selected_probe_id = pid
            ws.selected_obj_id = pid
            if grant > 0 { ws.orbi.first_grant_used = true }
            ws.orbi.launch_sat = true
            ws.orbi.first_sat_name = ws.launch_bp.name
            if ws.cloud.shared_sky_on { _ = desk_shared_sky_sync(ws, true) }
        } else if grant > 0 {
            ws.ag.funds_usd -= grant
        }
        ws.last_message = msg
    case "act_deploy_relay":
        _ = sim.deploy_player_relay(&ws.u, "COOP-PARTNER", "JOVE-RELAY-ALPHA",
            sim.Kepler_Elements{.Jupiter, 920_000.0, 0.01, 2.0 * sim.DEG2RAD, 0, 0, 0, ws.u.now_s}, 38.0, ws.u.now_s)
        ws.last_message = "Partner agency relay online around Jupiter (38% DSN ops savings & blackout coverage)."
    case "act_build_stn":
        if ws.ag.funds_usd >= 2_000_000 {
            ws.ag.funds_usd -= 2_000_000
            sid, res := sim.act_construct_station(&ws.u, ws.ag.id, "STN-MERIDIAN-2",
                sim.Kepler_Elements{.Earth, 7_020.0, 0.001, 28.5 * sim.DEG2RAD, 0.4, 0, 0, ws.u.now_s}, ws.u.now_s)
            ws.selected_obj_id = sid
            ws.last_message = res.summary
        }
    case "act_add_solar":
        for obj in ws.u.objects {
            if obj.alive && obj.kind == .Space_Station && obj.owner_agency == ws.ag.id {
                _, msg := sim.agency_add_solar_array(&ws.u, &ws.ag, obj.id, ws.u.now_s)
                ws.last_message = msg
                break
            }
        }
    case "act_expand_stn":
        for obj in ws.u.objects {
            if obj.alive && obj.kind == .Space_Station && obj.owner_agency == ws.ag.id {
                _, msg := sim.agency_add_refinery(&ws.u, &ws.ag, obj.id, ws.u.now_s)
                ws.last_message = msg
                break
            }
        }
    case "act_build_dish":
        _, msg := sim.agency_build_deep_dish(&ws.ag, fmt.tprintf("DSN-70M-%d", ws.ag.deep_dishes_built + 1), -116.8 + f64(ws.ag.deep_dishes_built + 1) * 120.0)
        ws.last_message = msg
    case "act_build_yard":
        for obj in ws.u.objects {
            if obj.alive && obj.kind == .Space_Station && obj.owner_agency == ws.ag.id {
                _, msg := sim.agency_build_shipyard(&ws.u, &ws.ag, obj.id, ws.u.now_s)
                ws.last_message = msg
                break
            }
        }
    case "act_capture_ast":
        for obj in ws.u.objects {
            if obj.alive && obj.kind == .Asteroid && obj.orbit.parent == .Sun {
                _, msg := sim.agency_capture_asteroid(&ws.u, &ws.ag, obj.id, ws.u.now_s)
                ws.last_message = msg
                break
            }
        }
    case "act_save_db":
        if st, err := sim.store_open("0rb1t_universe.db"); err == .None {
            defer sim.store_close(st)
            if sim.universe_store_save(st, &ws.u, &ws.ag) == .None {
                ws.last_message = fmt.tprintf("Saved %d objects and %d events to 0rb1t_universe.db.", len(ws.u.objects), len(ws.u.events))
            }
        }
    }
}

// Offscreen visual verification: renders ALL 9 classic apps + Mission Control + Light Hybrid + Blueprint Paper Real Sky!
run_snapshot_suite :: proc(out_dir: string) -> bool {
    _ = os.make_directory(out_dir)
    surf := sdl.CreateSurface(WIN_W, WIN_H, .RGBA32)
    if surf == nil { return false }
    defer sdl.DestroySurface(surf)
    rend := sdl.CreateSoftwareRenderer(surf)
    if rend == nil { return false }
    defer sdl.DestroyRenderer(rend)

    ws := workstation_init(false)
    defer workstation_destroy(&ws)

    // Advance 12h overnight so TRACK & ARCHIVE showcase real collision debris + Jupiter perturbation!
    sim.universe_advance(&ws.u, &ws.es, ws.u.now_s + 12 * 3600, ws.ag.id)
    pid, _, ok_l, _ := sim.agency_launch_spacecraft(&ws.u, &ws.ag, ws.launch_bp, .Jupiter, ws.u.now_s)
    if ok_l {
        ws.selected_probe_id = pid
        _, _, _ = sim.schedule_probe_transfer(&ws.u, &ws.es, ws.ag.id, pid, .Jupiter, 0, ws.u.now_s, 90 * 86400, 6_200.0, 2_100.0)
    }
    if ps, ok_ps := sim.universe_find_by_designation(&ws.u, "16-Psyche-B"); ok_ps {
        _ = sim.act_survey_asteroid(&ws.u, ws.ag.id, ps.id, ws.u.now_s)
        ws.selected_obj_id = ps.id
    }

    btns := make([dynamic]Button)
    defer delete(btns)

    names := [App_ID]string{
        .TRACK   = "01_track.bmp",
        .CATLOG  = "02_catlog.bmp",
        .FLIGHT  = "03_flight.bmp",
        .TRAJECT = "04_traject.bmp",
        .SPECTRA = "05_spectra.bmp",
        .LAUNCH  = "06_launch.bmp",
        .NETWORK = "07_network.bmp",
        .AGENCY  = "08_agency.bmp",
        .ARCHIVE = "09_archive.bmp",
    }

    for app_id in App_ID {
        ws.layout = .Classic_9App
        ws.active_app = app_id
        if app_id == .TRACK { ws.track_view = .Earth_LEO }
        if app_id == .CATLOG { ws.catlog_filter = int(sim.Object_Kind.Derelict_Spacecraft) }
        render_workstation(rend, &ws, &btns)
        sdl.RenderPresent(rend)
        path := fmt.tprintf("%s/%s", out_dir, names[app_id])
        cs := strings.clone_to_cstring(path, context.temp_allocator)
        if !sdl.SaveBMP(surf, cs) { return false }
        free_all(context.temp_allocator)
    }

    // 10. Zero-Tab Mission Control (Dark Signature + ORBI visible)
    ws.layout = .Mission_Control
    ws.orbi_tucked = false
    ws.track_view = .Earth_LEO
    render_workstation(rend, &ws, &btns)
    sdl.RenderPresent(rend)
    if !sdl.SaveBMP(surf, strings.clone_to_cstring(fmt.tprintf("%s/10_mission_ctrl.bmp", out_dir), context.temp_allocator)) { return false }
    free_all(context.temp_allocator)

    // 11. Style 04B Light Hybrid + Orbital Cyan Accent
    ws.theme = .Light
    ws.accent_idx = 4
    apply_desk_theme(ws.theme, ws.accent_idx)
    ws.layout = .Classic_9App
    ws.active_app = .TRACK
    render_workstation(rend, &ws, &btns)
    sdl.RenderPresent(rend)
    if !sdl.SaveBMP(surf, strings.clone_to_cstring(fmt.tprintf("%s/11_light_theme.bmp", out_dir), context.temp_allocator)) { return false }
    free_all(context.temp_allocator)

    // 12. Style 04C Daylight Blueprint Paper + Real-World Sky OVERLAY (ISS Selected)
    ws.theme = .Paper
    ws.accent_idx = 0
    apply_desk_theme(ws.theme, ws.accent_idx)
    ws.realsky_mode = .Overlay
    if iss := desk_find_realsky_idx(&ws, "ISS"); iss >= 0 { ws.selected_real_idx = iss }
    ws.track_view = .Earth_LEO
    render_workstation(rend, &ws, &btns)
    sdl.RenderPresent(rend)
    if !sdl.SaveBMP(surf, strings.clone_to_cstring(fmt.tprintf("%s/12_paper_realsky.bmp", out_dir), context.temp_allocator)) { return false }
    free_all(context.temp_allocator)
    return true
}

main :: proc() {
    if len(os.args) == 3 && (os.args[1] == "--snapshot" || os.args[1] == "--snapshot-all") {
        if !run_snapshot_suite(os.args[2]) {
            fmt.eprintln("Snapshot suite failed.")
            os.exit(1)
        }
        fmt.println("12-view v5 workstation snapshots written to", os.args[2])
        return
    }

    if !sdl.Init(sdl.INIT_VIDEO) {
        fmt.eprintln("SDL_Init failed:", sdl.GetError())
        os.exit(1)
    }
    defer sdl.Quit()

    win: ^sdl.Window
    rend: ^sdl.Renderer
    win_title := strings.clone_to_cstring(fmt.tprintf("0RB1T %s // Orbital Tracking Workstation (0RB1T.MR-Y.DEV)", sim.ORBIT_VERSION), context.temp_allocator)
    if !sdl.CreateWindowAndRenderer(win_title, WIN_W, WIN_H, {}, &win, &rend) {
        fmt.eprintln("CreateWindowAndRenderer failed:", sdl.GetError())
        os.exit(1)
    }
    defer sdl.DestroyRenderer(rend)
    defer sdl.DestroyWindow(win)

    ws := workstation_init(true)
    defer workstation_destroy(&ws)

    btns := make([dynamic]Button)
    defer delete(btns)

    running := true
    text_input_on := false
    last_ticks := sdl.GetTicks()
    accum_s := 0.0
    for running {
        if ws.cloud.modal_open != text_input_on {
            text_input_on = ws.cloud.modal_open
            if text_input_on { _ = sdl.StartTextInput(win) } else { _ = sdl.StopTextInput(win) }
        }

        now_ticks := sdl.GetTicks()
        dt := f64(now_ticks - last_ticks) / 1000.0
        last_ticks = now_ticks
        accum_s += dt
        if accum_s >= 1.0 {
            sec := i64(math.floor(accum_s))
            accum_s -= f64(sec)
            ws.u.now_s += sec
        }

        in_3d := ws.layout == .Mission_Control || ws.active_app == .TRACK
        ev: sdl.Event
        for sdl.PollEvent(&ev) {
            #partial switch ev.type {
            case .QUIT: running = false
            case .TEXT_INPUT:
                if ws.cloud.modal_open && len(ws.cloud.token) < 16 {
                    txt := string(ev.text.text)
                    switch ws.cloud.focus_field {
                    case .Server_URL:   buf_append_text(ws.cloud.input_url[:],    &ws.cloud.input_url_len,    txt)
                    case .Handle:       buf_append_text(ws.cloud.input_handle[:], &ws.cloud.input_handle_len, txt)
                    case .Password:     buf_append_text(ws.cloud.input_pass[:],   &ws.cloud.input_pass_len,   txt)
                    case .Recovery_Key: buf_append_text(ws.cloud.input_rec[:],    &ws.cloud.input_rec_len,    txt)
                    }
                }
            case .KEY_DOWN:
                if ws.cloud.modal_open {
                    switch ev.key.key {
                    case sdl.K_ESCAPE: ws.cloud.modal_open = false
                    case sdl.K_BACKSPACE:
                        if len(ws.cloud.token) < 16 {
                            switch ws.cloud.focus_field {
                            case .Server_URL:   buf_backspace(&ws.cloud.input_url_len)
                            case .Handle:       buf_backspace(&ws.cloud.input_handle_len)
                            case .Password:     buf_backspace(&ws.cloud.input_pass_len)
                            case .Recovery_Key: buf_backspace(&ws.cloud.input_rec_len)
                            }
                        }
                    case sdl.K_TAB:
                        max_f := ws.cloud.modal_tab == .Recover ? 4 : 3
                        ws.cloud.focus_field = Account_Focus_Field((int(ws.cloud.focus_field) + 1) % max_f)
                    case sdl.K_RETURN, sdl.K_KP_ENTER:
                        if len(ws.cloud.token) < 16 { desk_account_submit(&ws) }
                    }
                    continue
                }
                switch ev.key.key {
                case sdl.K_ESCAPE:
                    if ws.cloud.accent_picker_open {
                        ws.cloud.accent_picker_open = false
                    } else if ws.focus_obj_id != 0 || ws.focus_real_idx >= 0 {
                        ws_set_track_view(&ws, ws.track_view)
                    } else {
                        running = false
                    }
                case sdl.K_F:
                    if in_3d {
                        if ws.selected_real_idx >= 0 { ws_focus_real_object(&ws, ws.selected_real_idx) } else { ws_focus_object(&ws, ws.selected_obj_id) }
                    }
                case sdl.K_G: ws.grid_on = !ws.grid_on
                case sdl.K_M: handle_ws_button("toggle_layout", &ws)
                case sdl.K_T: handle_ws_button("cycle_theme", &ws)
                case sdl.K_R: handle_ws_button("cycle_realsky", &ws)
                case sdl.K_1: ws.layout = .Classic_9App; ws.active_app = .TRACK
                case sdl.K_2: ws.layout = .Classic_9App; ws.active_app = .CATLOG
                case sdl.K_3: ws.layout = .Classic_9App; ws.active_app = .FLIGHT
                case sdl.K_4: ws.layout = .Classic_9App; ws.active_app = .TRAJECT
                case sdl.K_5: ws.layout = .Classic_9App; ws.active_app = .SPECTRA
                case sdl.K_6: ws.layout = .Classic_9App; ws.active_app = .LAUNCH
                case sdl.K_7: ws.layout = .Classic_9App; ws.active_app = .NETWORK
                case sdl.K_8: ws.layout = .Classic_9App; ws.active_app = .AGENCY
                case sdl.K_9: ws.layout = .Classic_9App; ws.active_app = .ARCHIVE
                case sdl.K_LEFT:  ws.catlog_page = max(0, ws.catlog_page - 1)
                case sdl.K_RIGHT: ws.catlog_page += 1
                case sdl.K_UP:
                    if ws.selected_obj_id > 1 { ws.selected_obj_id -= 1; ws.selected_real_idx = -1 }
                case sdl.K_DOWN:
                    if ws.selected_obj_id + 1 < ws.u.next_obj_id { ws.selected_obj_id += 1; ws.selected_real_idx = -1 }
                }
            case .MOUSE_WHEEL:
                if !ws.cloud.modal_open && in_3d {
                    factor := ev.wheel.y > 0 ? 0.82 : 1.22
                    min_d := (ws.focus_obj_id != 0 || ws.focus_real_idx >= 0) ? 0.05 : 650.0
                    ws.cam_dist_km = clamp(ws.cam_dist_km * factor, min_d, 85.0 * sim.AU_KM)
                }
            case .MOUSE_MOTION:
                if ws.dragging && in_3d {
                    dx := f64(ev.motion.x - ws.last_mx)
                    dy := f64(ev.motion.y - ws.last_my)
                    ws.last_mx = ev.motion.x
                    ws.last_my = ev.motion.y
                    if math.abs(dx) > 1.0 || math.abs(dy) > 1.0 { ws.drag_moved = true }
                    ws.cam_yaw -= dx * 0.008
                    ws.cam_pitch = clamp(ws.cam_pitch + dy * 0.008, -1.48, 1.48)
                }
            case .MOUSE_BUTTON_UP:
                if ws.dragging && !ws.drag_moved && in_3d {
                    mx := ev.button.x
                    my := ev.button.y
                    // Check Real-World Sky hits first when Real Sky is active
                    best_rd := f32(14.0)
                    best_ridx := -1
                    for rh in ws.real_hits {
                        d := math.hypot(mx - rh.x, my - rh.y)
                        if d < best_rd { best_rd = d; best_ridx = rh.idx }
                    }
                    if best_ridx >= 0 {
                        if ev.button.clicks >= 2 || best_ridx == ws.selected_real_idx {
                            ws_focus_real_object(&ws, best_ridx)
                        } else {
                            ws.selected_real_idx = best_ridx
                        }
                    } else {
                        best_d := f32(16.0)
                        best_id: u64 = 0
                        for h in ws.map_hits {
                            d := math.hypot(mx - h.x, my - h.y)
                            if d < best_d {
                                best_d = d
                                best_id = h.obj_id
                            }
                        }
                        if best_id != 0 {
                            ws.selected_real_idx = -1
                            if ev.button.clicks >= 2 || best_id == ws.selected_obj_id {
                                ws_focus_object(&ws, best_id)
                            } else {
                                ws.selected_obj_id = best_id
                            }
                        }
                    }
                }
                ws.dragging = false
            case .MOUSE_BUTTON_DOWN:
                mx := ev.button.x
                my := ev.button.y
                handled := false
                for i := len(btns) - 1; i >= 0; i -= 1 {
                    b := btns[i]
                    if point_in_rect(mx, my, b.rect) {
                        handle_ws_button(b.id, &ws)
                        handled = true
                        break
                    }
                }
                if !handled && ws.cloud.accent_picker_open {
                    ws.cloud.accent_picker_open = false
                }
                if !handled && !ws.cloud.modal_open && in_3d && point_in_rect(mx, my, ws.vp_rect) {
                    ws.dragging = true
                    ws.drag_moved = false
                    ws.last_mx = mx
                    ws.last_my = my
                }
            }
        }

        render_workstation(rend, &ws, &btns)
        sdl.RenderPresent(rend)
        free_all(context.temp_allocator)
        sdl.Delay(16)
    }
}
