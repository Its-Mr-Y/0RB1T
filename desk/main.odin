package desk

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import sdl "vendor:sdl3"
import sim "../src/sim"

workstation_init :: proc() -> Workstation {
    ws := Workstation{
        active_app    = .TRACK,
        track_view    = .Earth_LEO,
        u             = sim.universe_seed(2026, sim.SOLAR_EPOCH, "POS-ALPHA"),
        es            = sim.emergent_init(),
        ag            = sim.agency_init("POS-ALPHA", "Meridian Orbital Dynamics", 18_000_000),
        cam_yaw       = 0.72,
        cam_pitch     = 0.44,
        cam_dist_km   = 24_000.0,
        grid_on       = true,
        orbits_on     = true,
        catlog_filter = -1,
        archive_filter = -1,
        traject_dest  = .Jupiter,
        launch_target = .Jupiter,
        launch_bp     = sim.Spacecraft_Blueprint{
            name          = "JOVE-CLIPPER-1",
            bus           = .DeepSpace_Bus,
            propulsion    = .Hall_Ion_Drive,
            propellant_kg = 2_400.0,
            instruments   = {.Optical_Imager, .Mass_Spectrometer, .Deep_Relay_Dish},
            launcher      = .Medium_GTO_Rocket,
            autonomy      = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival, .Auto_Mine_And_Flag_Platinum},
        },
        last_message = "0RB1T.MR-Y.DEV // RESTRICTED ACCESS GRANTED. 1,540+ Solar System tracks live. Select any app [1-9].",
        map_hits     = make([dynamic]struct{ x, y: f32, obj_id: u64 }),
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
    delete(ws.map_hits)
}

render_workstation :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    clear(btns)
    fill_rect(r, 0, 0, WIN_W, WIN_H, COL_BG)
    stroke_rect(r, 0, 0, WIN_W, WIN_H, COL_BORDER)

    // 1. Top archival micro-strip (y: 0..22)
    fill_rect(r, 1, 1, WIN_W - 2, 21, COL_HEADER)
    set_col(r, COL_GRID)
    sdl.RenderLine(r, 0, 22, WIN_W, 22)
    draw_text(r, 14, 7, "0RB1T DEEP SPACE NETWORK  //  OPERATIONS", COL_DIM)
    draw_text(r, 804, 7, fmt.tprintf("TRACKS %d  .  FUNDS %s  .  INTERNAL DISTRIBUTION  .  COPY 03",
        len(ws.u.objects), fmt_money(ws.ag.funds_usd)), COL_DIM)

    // 2. Console header bar with stepped 3-bar glyph + monochrome app switcher (y: 22..68)
    fill_rect(r, 1, 23, WIN_W - 2, 45, COL_PANEL)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, 0, 68, WIN_W, 68)
    // Stepped 3-bar telemetry mark (reference icon)
    fill_rect(r, 16, 35, 22, 3, COL_TEXT)
    fill_rect(r, 20, 42, 14, 3, COL_TEXT)
    fill_rect(r, 24, 49, 6, 3, COL_TEXT)
    draw_text(r, 48, 38, "0RB1T", COL_TEXT, 1.5)
    draw_text(r, 152, 41, "SOLAR NETWORK  /  STN 01  /  SHIFT B", COL_DIM)

    // 9-App monochrome segmented dock in header right
    ax := f32(512)
    for app_id in App_ID {
        add_btn(btns, ax, 32, 88, 26, APP_NAMES[app_id][2:], fmt.tprintf("app_%d", int(app_id)), ws.active_app == app_id)
        ax += 92
    }

    // 3. Active Application Viewport
    switch ws.active_app {
    case .TRACK:   render_track(r, ws, btns)
    case .CATLOG:  render_catlog(r, ws, btns)
    case .FLIGHT:  render_flight(r, ws, btns)
    case .TRAJECT: render_traject(r, ws, btns)
    case .SPECTRA: render_spectra(r, ws, btns)
    case .LAUNCH:  render_launch(r, ws, btns)
    case .NETWORK: render_network(r, ws, btns)
    case .AGENCY:  render_agency(r, ws, btns)
    case .ARCHIVE: render_archive(r, ws, btns)
    }

    // 4. Bottom Tape Replay / Mission Clock Deck (y: 740..840, direct tribute to reference)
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
    draw_text(r, 322, 754, ws.last_message[:min(len(ws.last_message), 72)], COL_DIM)

    add_btn(btns, 962,  748, 76, 26, "+1h",          "step_1h",  false)
    add_btn(btns, 1044, 748, 152, 26, "Step forward >", "step_12h", false)
    add_btn(btns, 1202, 748, 74, 26, "+90d >>",      "step_90d", false)
    add_btn(btns, 1282, 748, 62, 26, "Reset",        "reset_3d", false)

    // Timeline rule + diagonal hatched occultation zone + orange playhead
    tx0 :: f32(16)
    txw :: f32(1328)
    ty0 :: f32(790)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, tx0, ty0, tx0 + txw, ty0)
    sdl.RenderLine(r, tx0, ty0 + 16, tx0 + txw, ty0 + 16)
    // Hatched window
    hx0 := tx0 + txw * 0.26
    hxw := txw * 0.60
    set_col(r, COL_GRID)
    for hx := hx0; hx < hx0 + hxw; hx += 8 {
        sdl.RenderLine(r, hx, ty0 + 16, min(hx0 + hxw, hx + 8), ty0)
    }
    draw_text(r, hx0 + hxw * 0.42, ty0 + 4, "NO CONTACT / DEEP-SPACE WINDOW", COL_DIM)
    // Orange playhead needle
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

    // Draw all interactive buttons on top
    for b in btns^ {
        draw_button(r, b)
    }
}

handle_ws_button :: proc(id: string, ws: ^Workstation) {
    // App switcher
    if strings.has_prefix(id, "app_") {
        if v, ok := strconv.parse_int(id[4:], 10); ok && v >= 0 && v < len(App_ID) {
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
        if v, ok := strconv.parse_u64_of_base(id[4:], 10); ok { ws.selected_obj_id = v }
        return
    }
    if strings.has_prefix(id, "prb_") {
        if v, ok := strconv.parse_u64_of_base(id[4:], 10); ok { ws.selected_probe_id = v; ws.selected_obj_id = v }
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
    case "tv_solar": ws_set_track_view(ws, .Solar_Full)
    case "tv_inner": ws_set_track_view(ws, .Inner_System)
    case "tv_belt":  ws_set_track_view(ws, .Belt_Jupiter)
    case "tv_earth": ws_set_track_view(ws, .Earth_LEO)
    case "tv_luna":  ws_set_track_view(ws, .Luna_System)
    case "tv_mars":  ws_set_track_view(ws, .Mars_System)
    case "tv_jup":   ws_set_track_view(ws, .Jupiter_System)
    case "toggle_grid":   ws.grid_on = !ws.grid_on
    case "toggle_orbits": ws.orbits_on = !ws.orbits_on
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
    case "step_1h":
        prev := ws.u.now_s
        sim.universe_advance(&ws.u, &ws.es, prev + 3600, ws.ag.id)
        _, _, _ = sim.agency_advance_economy(&ws.u, &ws.ag, prev, ws.u.now_s)
        sim.agency_refresh_contracts(&ws.u, &ws.ag)
        ws.last_message = "Advanced Solar System +1 hour."
    case "step_12h":
        prev := ws.u.now_s
        sim.universe_advance(&ws.u, &ws.es, prev + 12 * 3600, ws.ag.id)
        net, _, _ := sim.agency_advance_economy(&ws.u, &ws.ag, prev, ws.u.now_s)
        sim.agency_refresh_contracts(&ws.u, &ws.ag)
        ws.last_message = fmt.tprintf("Advanced +12h overnight (net %s, events %d).", fmt_money(net), len(ws.u.events))
    case "step_90d":
        prev := ws.u.now_s
        sim.universe_advance(&ws.u, &ws.es, prev + 90 * 86400, ws.ag.id)
        net, _, _ := sim.agency_advance_economy(&ws.u, &ws.ag, prev, ws.u.now_s)
        sim.agency_refresh_contracts(&ws.u, &ws.ag)
        ws.last_message = fmt.tprintf("Advanced +90 days (net %s, tracks %d).", fmt_money(net), len(ws.u.objects))
    case "cat_prev": ws.catlog_page = max(0, ws.catlog_page - 1)
    case "cat_next": ws.catlog_page += 1
    case "jump_track":   ws.active_app = .TRACK
    case "jump_catlog":  ws.active_app = .CATLOG
    case "jump_spectra": ws.active_app = .SPECTRA
    case "jump_traject": ws.active_app = .TRAJECT
    case "act_observe":
        res := sim.act_observe_object(&ws.u, ws.ag.id, ws.selected_obj_id, ws.u.now_s)
        if res.ok { sim.agency_sell_science(&ws.ag, res.reward_usd) }
        ws.last_message = res.summary
    case "act_survey":
        if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
            res: sim.Action_Result
            if obj.kind == .Unidentified_Object {
                _ = sim.act_observe_object(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
                _ = sim.act_observe_object(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
                res = sim.act_classify_unidentified(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            } else if obj.kind == .Asteroid {
                res = sim.act_survey_asteroid(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            } else if obj.kind == .Derelict_Spacecraft {
                res = sim.act_investigate_derelict(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            } else {
                res = sim.act_observe_object(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            }
            if res.ok { sim.agency_sell_science(&ws.ag, res.reward_usd) }
            ws.last_message = res.summary
        }
    case "act_service", "act_mine":
        if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
            res: sim.Action_Result
            if obj.kind == .Artificial_Satellite {
                res = sim.act_service_satellite(&ws.u, ws.ag.id, obj.id, ws.u.now_s)
            } else {
                res = sim.act_mine_asteroid(&ws.u, ws.ag.id, obj.id, 24.0, ws.u.now_s)
            }
            if res.ok { ws.ag.funds_usd += res.reward_usd; ws.ag.ore_revenue_usd += res.reward_usd }
            ws.last_message = res.summary
        }
    case "act_redirect":
        res := sim.act_redirect_asteroid(&ws.u, ws.ag.id, ws.selected_obj_id, 15.0, ws.u.now_s)
        ws.last_message = res.summary
    case "act_salvage":
        if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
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
        sim.agency_sell_science(&ws.ag, 120_000)
        ws.last_message = "Sold calibrated spectral science package (+$120k)."
    case "td_geo":   ws.traject_dest = .Earth
    case "td_moon":  ws.traject_dest = .Moon
    case "td_mars":  ws.traject_dest = .Mars
    case "td_ceres": ws.traject_dest = .Ceres
    case "td_jup":   ws.traject_dest = .Jupiter
    case "td_sat":   ws.traject_dest = .Saturn
    case "exec_transfer_cap", "exec_transfer_flyby":
        r1 := ws.traject_dest == .Moon || ws.traject_dest == .Earth ? 6_820.0 : sim.SOLAR_BODIES[.Earth].orbit.a_km
        r2 := ws.traject_dest == .Moon ? 384_400.0 : (ws.traject_dest == .Earth ? 42_164.0 : sim.SOLAR_BODIES[ws.traject_dest].orbit.a_km)
        parent := ws.traject_dest == .Moon || ws.traject_dest == .Earth ? sim.Body_ID.Earth : sim.Body_ID.Sun
        p := sim.plan_hohmann_transfer(parent, r1, r2)
        rules: sim.Autonomy_Rules
        if id == "exec_transfer_cap" {
            rules = {.Auto_Capture_Burn, .Auto_Survey_On_Arrival}
        } else {
            rules = {.Auto_Survey_On_Arrival}
        }
        _, _, msg := sim.schedule_probe_transfer(&ws.u, &ws.es, ws.ag.id, ws.selected_probe_id, ws.traject_dest, 0,
            ws.u.now_s, i64(p.transfer_time_s), p.dv1_ms, p.dv2_ms, rules)
        ws.last_message = msg
    case "lb_0": ws.launch_bp.bus = .MicroSat_Bus
    case "lb_1": ws.launch_bp.bus = .Explorer_Bus
    case "lb_2": ws.launch_bp.bus = .DeepSpace_Bus
    case "lb_3": ws.launch_bp.bus = .Mining_Rig_Bus
    case "lb_4": ws.launch_bp.bus = .Station_Core_Bus
    case "lp_0": ws.launch_bp.propulsion = .Hydrazine_RCS
    case "lp_1": ws.launch_bp.propulsion = .Biprop_Hypergolic
    case "lp_2": ws.launch_bp.propulsion = .Hall_Ion_Drive
    case "lp_3": ws.launch_bp.propulsion = .Nuclear_Thermal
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
        pid, _, ok_l, msg := sim.agency_launch_spacecraft(&ws.u, &ws.ag, ws.launch_bp, ws.launch_target, ws.u.now_s)
        if ok_l { ws.selected_probe_id = pid; ws.selected_obj_id = pid }
        ws.last_message = msg
    case "act_deploy_relay":
        _ = sim.deploy_player_relay(&ws.u, "COOP-PARTNER", "JOVE-RELAY-ALPHA",
            sim.Kepler_Elements{.Jupiter, 920_000.0, 0.01, 2.0 * sim.DEG2RAD, 0, 0, 0, ws.u.now_s}, 38.0, ws.u.now_s)
        ws.last_message = "Partner agency relay online around Jupiter (38% mission cost savings)."
    case "act_build_stn":
        if ws.ag.funds_usd >= 2_000_000 {
            ws.ag.funds_usd -= 2_000_000
            sid, res := sim.act_construct_station(&ws.u, ws.ag.id, "STN-MERIDIAN-2",
                sim.Kepler_Elements{.Earth, 7_020.0, 0.001, 28.5 * sim.DEG2RAD, 0.4, 0, 0, ws.u.now_s}, ws.u.now_s)
            ws.selected_obj_id = sid
            ws.last_message = res.summary
        }
    case "act_expand_stn":
        for obj in ws.u.objects {
            if obj.alive && obj.kind == .Space_Station && obj.owner_agency == ws.ag.id {
                res := sim.act_supply_and_expand_station(&ws.u, ws.ag.id, obj.id, "refinery", ws.u.now_s)
                ws.last_message = res.summary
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

// Offscreen visual verification: renders ALL 9 restricted-access workstation applications to BMP!
run_snapshot_suite :: proc(out_dir: string) -> bool {
    _ = os.make_directory(out_dir)
    surf := sdl.CreateSurface(WIN_W, WIN_H, .RGBA32)
    if surf == nil { return false }
    defer sdl.DestroySurface(surf)
    rend := sdl.CreateSoftwareRenderer(surf)
    if rend == nil { return false }
    defer sdl.DestroyRenderer(rend)

    ws := workstation_init()
    defer workstation_destroy(&ws)

    // Advance 12h overnight so TRACK & ARCHIVE showcase real collision debris + Jupiter perturbation!
    sim.universe_advance(&ws.u, &ws.es, ws.u.now_s + 12 * 3600, ws.ag.id)
    // Launch JOVE-CLIPPER-1 & plot a real 90-day Jupiter transfer so FLIGHT & TRAJECT are rich!
    pid, _, ok_l, _ := sim.agency_launch_spacecraft(&ws.u, &ws.ag, ws.launch_bp, .Jupiter, ws.u.now_s)
    if ok_l {
        ws.selected_probe_id = pid
        _, _, _ = sim.schedule_probe_transfer(&ws.u, &ws.es, ws.ag.id, pid, .Jupiter, 0, ws.u.now_s, 90 * 86400, 6_200.0, 2_100.0)
    }
    // Survey 16-Psyche-B so SPECTRA showcases a real Platinum-rich M-type spectral assay!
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
    return true
}

main :: proc() {
    if len(os.args) == 3 && (os.args[1] == "--snapshot" || os.args[1] == "--snapshot-all") {
        if !run_snapshot_suite(os.args[2]) {
            fmt.eprintln("Snapshot suite failed.")
            os.exit(1)
        }
        fmt.println("9-app workstation snapshots written to", os.args[2])
        return
    }

    if !sdl.Init(sdl.INIT_VIDEO) {
        fmt.eprintln("SDL_Init failed:", sdl.GetError())
        os.exit(1)
    }
    defer sdl.Quit()

    win: ^sdl.Window
    rend: ^sdl.Renderer
    if !sdl.CreateWindowAndRenderer("0RB1T // Orbital Tracking Workstation (0RB1T.MR-Y.DEV)", WIN_W, WIN_H, {}, &win, &rend) {
        fmt.eprintln("CreateWindowAndRenderer failed:", sdl.GetError())
        os.exit(1)
    }
    defer sdl.DestroyRenderer(rend)
    defer sdl.DestroyWindow(win)

    ws := workstation_init()
    defer workstation_destroy(&ws)

    btns := make([dynamic]Button)
    defer delete(btns)

    running := true
    last_ticks := sdl.GetTicks()
    accum_s := 0.0
    for running {
        now_ticks := sdl.GetTicks()
        dt := f64(now_ticks - last_ticks) / 1000.0
        last_ticks = now_ticks
        accum_s += dt
        if accum_s >= 1.0 {
            sec := i64(math.floor(accum_s))
            accum_s -= f64(sec)
            ws.u.now_s += sec
        }

        ev: sdl.Event
        for sdl.PollEvent(&ev) {
            #partial switch ev.type {
            case .QUIT: running = false
            case .KEY_DOWN:
                switch ev.key.key {
                case sdl.K_ESCAPE:
                    if ws.focus_obj_id != 0 {
                        ws_set_track_view(&ws, ws.track_view)
                    } else {
                        running = false
                    }
                case sdl.K_F:
                    if ws.active_app == .TRACK { ws_focus_object(&ws, ws.selected_obj_id) }
                case sdl.K_G:
                    ws.grid_on = !ws.grid_on
                case sdl.K_1: ws.active_app = .TRACK
                case sdl.K_2: ws.active_app = .CATLOG
                case sdl.K_3: ws.active_app = .FLIGHT
                case sdl.K_4: ws.active_app = .TRAJECT
                case sdl.K_5: ws.active_app = .SPECTRA
                case sdl.K_6: ws.active_app = .LAUNCH
                case sdl.K_7: ws.active_app = .NETWORK
                case sdl.K_8: ws.active_app = .AGENCY
                case sdl.K_9: ws.active_app = .ARCHIVE
                case sdl.K_LEFT:  ws.catlog_page = max(0, ws.catlog_page - 1)
                case sdl.K_RIGHT: ws.catlog_page += 1
                case sdl.K_UP:
                    if ws.selected_obj_id > 1 { ws.selected_obj_id -= 1 }
                case sdl.K_DOWN:
                    if ws.selected_obj_id + 1 < ws.u.next_obj_id { ws.selected_obj_id += 1 }
                }
            case .MOUSE_WHEEL:
                if ws.active_app == .TRACK {
                    factor := ev.wheel.y > 0 ? 0.82 : 1.22
                    min_d := ws.focus_obj_id != 0 ? 0.05 : 650.0
                    ws.cam_dist_km = clamp(ws.cam_dist_km * factor, min_d, 85.0 * sim.AU_KM)
                }
            case .MOUSE_MOTION:
                if ws.dragging && ws.active_app == .TRACK {
                    dx := f64(ev.motion.x - ws.last_mx)
                    dy := f64(ev.motion.y - ws.last_my)
                    ws.last_mx = ev.motion.x
                    ws.last_my = ev.motion.y
                    if math.abs(dx) > 1.0 || math.abs(dy) > 1.0 { ws.drag_moved = true }
                    ws.cam_yaw -= dx * 0.008
                    ws.cam_pitch = clamp(ws.cam_pitch + dy * 0.008, -1.48, 1.48)
                }
            case .MOUSE_BUTTON_UP:
                if ws.dragging && !ws.drag_moved && ws.active_app == .TRACK {
                    mx := ev.button.x
                    my := ev.button.y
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
                        if ev.button.clicks >= 2 || best_id == ws.selected_obj_id {
                            ws_focus_object(&ws, best_id)
                        } else {
                            ws.selected_obj_id = best_id
                        }
                    }
                }
                ws.dragging = false
            case .MOUSE_BUTTON_DOWN:
                mx := ev.button.x
                my := ev.button.y
                handled := false
                for b in btns {
                    if point_in_rect(mx, my, b.rect) {
                        handle_ws_button(b.id, &ws)
                        handled = true
                        break
                    }
                }
                if !handled && ws.active_app == .TRACK && point_in_rect(mx, my, sdl.FRect{16, 78, 940, 652}) {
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
