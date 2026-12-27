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
        catlog_filter = -1,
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
        last_message = "0RB1T.DEV // RESTRICTED ACCESS GRANTED. 1,540+ Solar System tracks live. Select any app [1-9].",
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

    // Top Restricted-Access OS Header Bar (y: 0..42)
    fill_rect(r, 0, 0, WIN_W, 42, COL_HEADER)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, 0, 42, WIN_W, 42)
    draw_text(r, 16, 8, "0 R B 1 T   //   GLOBAL ORBITAL TRACKING NETWORK", COL_TEXT, 1.35)
    draw_text(r, 16, 26, "0RB1T.DEV  |  PRECISION ORBITAL SYSTEMS  |  RESTRICTED-ACCESS WORKSTATION OS v2.0", COL_DIM)

    days_elapsed := f64(ws.u.now_s - ws.u.epoch_s) / sim.DAY_S
    status_str := fmt.tprintf("T+%.2fd | FUNDS %s | TRACKS %d | ALERTS %d",
        days_elapsed, fmt_money(ws.ag.funds_usd), len(ws.u.objects), len(ws.u.events))
    fill_rect(r, 856, 8, 488, 26, COL_PANEL)
    stroke_rect(r, 856, 8, 488, 26, COL_GREEN)
    draw_text(r, 868, 17, status_str, COL_GREEN)

    // 9-Application Suite Dock (y: 48..78)
    ax := f32(16)
    for app_id in App_ID {
        add_btn(btns, ax, 48, 142, 28, APP_NAMES[app_id], fmt.tprintf("app_%d", int(app_id)), ws.active_app == app_id, COL_AMBER)
        ax += 148
    }

    // Active Application Viewport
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

    // Bottom Restricted-Access Status Footer (y: 804..840)
    fill_rect(r, 0, 804, WIN_W, 36, COL_HEADER)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, 0, 804, WIN_W, 804)
    draw_text(r, 16, 816, fmt.tprintf("0RB1T> %s", ws.last_message[:min(len(ws.last_message), 126)]), COL_GREEN)
    draw_text(r, 1138, 816, "[1-9] APPS  [ESC] QUIT", COL_DIM)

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
    if strings.has_prefix(id, "ctr_") {
        if idx, ok := strconv.parse_int(id[4:], 10); ok && idx >= 0 && idx < len(ws.ag.contracts) {
            c := &ws.ag.contracts[idx]
            if !c.accepted {
                c.accepted = true
                ws.selected_obj_id = c.target_id
                ws.last_message = fmt.tprintf("Accepted contract #%d: %s.", c.id, c.title)
            } else if !c.completed {
                c.completed = true
                ws.ag.funds_usd += c.reward_usd
                sim.universe_push_event(&ws.u, ws.u.now_s, .Contract_Completed, ws.ag.id, c.target_id,
                    fmt.tprintf("Contract paid: %s (+%s)", c.title, fmt_money(c.reward_usd)), c.brief)
                ws.last_message = fmt.tprintf("Contract completed! Paid +%s.", fmt_money(c.reward_usd))
            }
        }
        return
    }

    switch id {
    case "tv_solar": ws.track_view = .Solar_Full
    case "tv_inner": ws.track_view = .Inner_System
    case "tv_belt":  ws.track_view = .Belt_Jupiter
    case "tv_earth": ws.track_view = .Earth_LEO
    case "tv_luna":  ws.track_view = .Luna_System
    case "tv_mars":  ws.track_view = .Mars_System
    case "tv_jup":   ws.track_view = .Jupiter_System
    case "step_1h":
        sim.universe_advance(&ws.u, &ws.es, ws.u.now_s + 3600, ws.ag.id)
        ws.last_message = "Advanced Solar System +1 hour."
    case "step_12h":
        sim.universe_advance(&ws.u, &ws.es, ws.u.now_s + 12 * 3600, ws.ag.id)
        ws.last_message = fmt.tprintf("Advanced +12h overnight. Total emergent events: %d.", len(ws.u.events))
    case "step_90d":
        sim.universe_advance(&ws.u, &ws.es, ws.u.now_s + 90 * 86400, ws.ag.id)
        ws.last_message = fmt.tprintf("Advanced +90 days (3 months). Active tracks: %d.", len(ws.u.objects))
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
    if !sdl.CreateWindowAndRenderer("0RB1T // Orbital Tracking Workstation (0RB1T.DEV)", WIN_W, WIN_H, {}, &win, &rend) {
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
                case sdl.K_ESCAPE: running = false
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
                if !handled && ws.active_app == .TRACK {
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
                        ws.selected_obj_id = best_id
                    }
                }
            }
        }

        render_workstation(rend, &ws, &btns)
        sdl.RenderPresent(rend)
        free_all(context.temp_allocator)
        sdl.Delay(16)
    }
}
