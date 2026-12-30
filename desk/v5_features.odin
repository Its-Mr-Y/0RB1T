package desk

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import sdl "vendor:sdl3"
import sim "../src/sim"

// =========================================================================
// 0RB1T v5 DESKTOP PARITY:
// - Persistent Style 04 Dark/Light/Paper theme + Custom Highlight Accent
// - ORBI Companion (Dockbot-Series Orbital Division) + 5-Step Guided Arc
// - Zero-Tab All-in-One MISSION CTRL Cockpit Layout
// - Proxmox Account Login / Cloud Save Sync + Shared Sky Live Uplink
// - Real-World Sky Layer (CelesTrak GP + NASA/JPL NEOs + JWST SE-L2)
// =========================================================================

DESK_CFG_FILE :: "0rb1t-desk.cfg"
DEFAULT_SERVER_URL :: "https://0rb1t.mr-y.dev"

Desk_Layout :: enum {
    Classic_9App,
    Mission_Control,
}

Real_Sky_Mode :: enum {
    Off,
    Overlay,
    Real_Only,
}

Account_Modal_Tab :: enum {
    Sign_In,
    Register,
    Recover,
}

Account_Focus_Field :: enum {
    Server_URL,
    Handle,
    Password,
    Recovery_Key,
}

ORBI_Progress :: struct {
    observe:    bool,
    assay:      bool,
    contract:   bool,
    launch_sat: bool,
    profitable: bool,
    first_grant_used: bool,
    first_sat_name:   string,
}

Desktop_Cloud_State :: struct {
    server_url:        string,
    handle:            string,
    token:             string,
    recovery_key:      string,
    save_revision:     i64,
    sync_status:       string,
    shared_sky_on:     bool,
    shared_agencies:   int,
    shared_tolls_usd:  i64,
    shared_status:     string,
    // Modal state
    modal_open:        bool,
    modal_tab:         Account_Modal_Tab,
    focus_field:       Account_Focus_Field,
    input_url:         [128]byte,
    input_url_len:     int,
    input_handle:      [32]byte,
    input_handle_len:  int,
    input_pass:        [64]byte,
    input_pass_len:    int,
    input_rec:         [48]byte,
    input_rec_len:     int,
    modal_msg:         string,
    accent_picker_open: bool,
}

set_buf_str :: proc(buf: []byte, out_len: ^int, s: string) {
    n := min(len(s), len(buf))
    copy(buf[:n], transmute([]byte)s[:n])
    out_len^ = n
}

get_buf_str :: proc(buf: []byte, cur_len: int) -> string {
    return string(buf[:clamp(cur_len, 0, len(buf))])
}

buf_append_text :: proc(buf: []byte, cur_len: ^int, txt: string) {
    for i in 0..<len(txt) {
        ch := txt[i]
        if ch < 32 || ch > 126 { continue }
        if cur_len^ >= len(buf) { break }
        buf[cur_len^] = ch
        cur_len^ += 1
    }
}

buf_backspace :: proc(cur_len: ^int) {
    if cur_len^ > 0 { cur_len^ -= 1 }
}

realsky_mode_label :: proc(m: Real_Sky_Mode) -> string {
    switch m {
    case .Off:       return "REAL:OFF"
    case .Overlay:   return "REAL:OVR"
    case .Real_Only: return "REAL:ONLY"
    }
    return "REAL:OFF"
}

desk_config_save :: proc(ws: ^Workstation) {
    b: strings.Builder
    strings.builder_init(&b, context.temp_allocator)
    fmt.sbprintf(&b, "theme=%d\n", int(ws.theme))
    fmt.sbprintf(&b, "accent=%d\n", ws.accent_idx)
    fmt.sbprintf(&b, "layout=%d\n", int(ws.layout))
    fmt.sbprintf(&b, "orbi_tucked=%d\n", ws.orbi_tucked ? 1 : 0)
    fmt.sbprintf(&b, "realsky_mode=%d\n", int(ws.realsky_mode))
    fmt.sbprintf(&b, "server_url=%s\n", ws.cloud.server_url)
    fmt.sbprintf(&b, "handle=%s\n", ws.cloud.handle)
    fmt.sbprintf(&b, "token=%s\n", ws.cloud.token)
    fmt.sbprintf(&b, "save_revision=%d\n", ws.cloud.save_revision)
    fmt.sbprintf(&b, "shared_sky_on=%d\n", ws.cloud.shared_sky_on ? 1 : 0)
    _ = sim.write_file_atomic(DESK_CFG_FILE, transmute([]byte)strings.to_string(b))
}

desk_config_load :: proc(ws: ^Workstation) {
    ws.theme = .Dark
    ws.accent_idx = 0
    ws.layout = .Classic_9App
    ws.orbi_tucked = false
    ws.realsky_mode = .Off
    ws.cloud.server_url = strings.clone(DEFAULT_SERVER_URL)
    ws.cloud.sync_status = "GUEST"
    ws.cloud.shared_status = "SOLO"
    set_buf_str(ws.cloud.input_url[:], &ws.cloud.input_url_len, DEFAULT_SERVER_URL)

    raw, err := os.read_entire_file(DESK_CFG_FILE, context.temp_allocator)
    if err != nil {
        apply_desk_theme(ws.theme, ws.accent_idx)
        return
    }
    for line in strings.split_lines(string(raw), context.temp_allocator) {
        eq := strings.index_byte(line, '=')
        if eq <= 0 { continue }
        k := strings.trim_space(line[:eq])
        v := strings.trim_space(line[eq + 1:])
        switch k {
        case "theme":
            if iv, ok := strconv.parse_int(v, 10); ok && iv >= 0 && iv <= int(Desk_Theme.Paper) {
                ws.theme = Desk_Theme(iv)
            }
        case "accent":
            if iv, ok := strconv.parse_int(v, 10); ok {
                ws.accent_idx = ((iv % len(ACCENT_PRESETS)) + len(ACCENT_PRESETS)) % len(ACCENT_PRESETS)
            }
        case "layout":
            if iv, ok := strconv.parse_int(v, 10); ok && iv >= 0 && iv <= int(Desk_Layout.Mission_Control) {
                ws.layout = Desk_Layout(iv)
            }
        case "orbi_tucked":
            ws.orbi_tucked = v == "1"
        case "realsky_mode":
            if iv, ok := strconv.parse_int(v, 10); ok && iv >= 0 && iv <= int(Real_Sky_Mode.Real_Only) {
                ws.realsky_mode = Real_Sky_Mode(iv)
            }
        case "server_url":
            if len(v) > 0 {
                delete(ws.cloud.server_url)
                ws.cloud.server_url = strings.clone(v)
                set_buf_str(ws.cloud.input_url[:], &ws.cloud.input_url_len, v)
            }
        case "handle":
            if len(v) > 0 {
                delete(ws.cloud.handle)
                ws.cloud.handle = strings.clone(v)
                set_buf_str(ws.cloud.input_handle[:], &ws.cloud.input_handle_len, v)
                ws.cloud.sync_status = "CLOUD"
            }
        case "token":
            if len(v) >= 16 {
                delete(ws.cloud.token)
                ws.cloud.token = strings.clone(v)
            }
        case "save_revision":
            if iv, ok := strconv.parse_i64_of_base(v, 10); ok && iv >= 0 {
                ws.cloud.save_revision = iv
            }
        case "shared_sky_on":
            ws.cloud.shared_sky_on = v == "1"
        }
    }
    apply_desk_theme(ws.theme, ws.accent_idx)
}

// =========================================================================
// ORBI 5-STEP PROGRESSION & ANIMATED PROCEDURAL PORTRAIT RIBBON
// =========================================================================

desk_daily_cashflow :: proc(ws: ^Workstation) -> (income_daily, burn_daily, net_daily: i64, relays, refineries: int) {
    probes := 0
    stations := 0
    for obj in ws.u.objects {
        if !obj.alive || obj.owner_agency != ws.ag.id { continue }
        if obj.kind == .Player_Probe { probes += 1 }
        if obj.kind == .Space_Station {
            stations += 1
            if obj.modules.refinery > 0 && obj.modules.supply_pct > 10.0 {
                refineries += obj.modules.refinery
            }
        }
        if obj.is_relay && !obj.in_safe_mode { relays += 1 }
    }
    burn_daily = max(i64(45_000), ws.ag.daily_burn_usd) + i64(probes) * 15_000 + i64(stations) * 45_000
    income_daily = i64(refineries) * 65_000 + i64(relays) * 22_000
    net_daily = income_daily - burn_daily
    return
}

desk_evaluate_orbi :: proc(ws: ^Workstation) -> (done_count: int, rank: string, title: string, guidance: string, cta: string) {
    p := &ws.orbi
    if ws.ag.discoveries > 0 || ws.ag.science_sold_usd > 0 || ws.ag.unsold_science_usd > 0 {
        p.observe = true
    }
    if ws.ag.science_sold_usd >= 100_000 {
        p.observe = true
        p.assay = true
    }
    for c in ws.ag.contracts {
        if c.completed { p.contract = true; break }
    }
    for obj in ws.u.objects {
        if obj.alive && obj.owner_agency == ws.ag.id && strings.has_prefix(obj.designation, "0RB1T-") {
            p.launch_sat = true
            if len(p.first_sat_name) == 0 { p.first_sat_name = obj.designation }
            break
        }
    }
    _, _, net_d, relays, refs := desk_daily_cashflow(ws)
    if p.launch_sat && (net_d >= 0 || ws.ag.relay_toll_revenue_usd >= 120_000 || (relays >= 2 && refs >= 1)) {
        p.profitable = true
    }

    done_count = (p.observe ? 1 : 0) + (p.assay ? 1 : 0) + (p.contract ? 1 : 0) + (p.launch_sat ? 1 : 0) + (p.profitable ? 1 : 0)
    ranks := [6]string{"CADET", "OBSERVER", "ANALYST", "CONTRACTOR", "DIRECTOR", "ORBITAL MAGNATE"}
    rank = ranks[clamp(done_count, 0, 5)]

    if !p.observe {
        return done_count, rank,
            "STEP 1/5: OBSERVE & CLASSIFY AN UNIDENTIFIED TRACK",
            "ORBI online (Dockbot-Series Orbital Division)! Let's lock onto a nearby UNID contact and run your first observation.",
            "GUIDE: OBSERVE >"
    }
    if !p.assay {
        if ws.ag.unsold_science_usd > 0 {
            return done_count, rank,
                "STEP 2/5: BROKER CALIBRATED SCIENCE IN SPECTRA",
                fmt.tprintf("You have %s in calibrated science ready to sell! Open SPECTRA to broker it for cash.", fmt_money(ws.ag.unsold_science_usd)),
                "GUIDE: SELL SCI >"
        }
        return done_count, rank,
            "STEP 2/5: RUN A SPECTRAL ASSAY",
            "Great fix! Run CLASSIFY / ASSAY on an asteroid or UNID track, then broker the science package in SPECTRA.",
            "GUIDE: ASSAY >"
    }
    if !p.contract {
        return done_count, rank,
            "STEP 3/5: ACCEPT & CLAIM YOUR FIRST CONTRACT",
            "Open AGENCY to accept a quick Earth-orbit contract and claim your payout to fund your first satellite launch.",
            "GUIDE: AGENCY >"
    }
    if !p.launch_sat {
        return done_count, rank,
            "STEP 4/5: LAUNCH YOUR FIRST EARNING RELAY SATELLITE",
            "Your -$1.00M First-Launch Grant is active! Open LAUNCH to deploy a Relay Sat earning +$22k/day in passive tolls.",
            "GUIDE: LAUNCH >"
    }
    if !p.profitable {
        return done_count, rank,
            "STEP 5/5: REACH A PROFITABLE ORBITAL NETWORK",
            fmt.tprintf("Daily net cashflow is %s/d. Add a Refinery (+$65k/d) on STN-ORBITAL-1 in AGENCY or deploy another relay!", fmt_money(net_d)),
            "GUIDE: GROW >"
    }
    return done_count, rank,
        "ADVISOR MODE: ALL 5 ORBI MILESTONES COMPLETE",
        fmt.tprintf("Self-sustaining orbital network online (%s/d net). Explore Shared Sky, Real Sky, or deep-space Jupiter flights!", fmt_money(net_d)),
        "TUCK ORBI"
}

draw_orbi_portrait :: proc(r: ^sdl.Renderer, x, y: f32, ticks_ms: u64, celebrating: bool) {
    bob := f32(math.sin(f64(ticks_ms) * 0.004)) * 1.5
    cy := y + bob
    blink := (ticks_ms % 4800) > 4620
    // Compact 38x32 frame
    fill_rect(r, x, y, 38, 32, COL_BG)
    stroke_rect(r, x, y, 38, 32, COL_BORDER)
    // Parabolic dish & beacon
    set_col(r, COL_TEXT)
    sdl.RenderLine(r, x + 19, cy + 5, x + 19, cy + 9)
    sdl.RenderLine(r, x + 14, cy + 4, x + 19, cy + 7)
    sdl.RenderLine(r, x + 19, cy + 7, x + 24, cy + 4)
    fill_rect(r, x + 17.5, cy + 2, 3, 3, celebrating ? COL_GREEN : COL_AMBER)
    // Left & right solar wing ears
    stroke_rect(r, x + 3,  cy + 12, 7, 10, COL_TEXT)
    stroke_rect(r, x + 28, cy + 12, 7, 10, COL_TEXT)
    // Cube-sat body + visor
    fill_rect(r, x + 11, cy + 9, 16, 15, COL_PANEL)
    stroke_rect(r, x + 11, cy + 9, 16, 15, COL_TEXT)
    fill_rect(r, x + 13, cy + 11, 12, 9, Color{10, 12, 14, 255})
    eye_col := celebrating ? COL_GREEN : COL_AMBER
    eh := blink ? f32(1) : f32(3)
    ey := blink ? cy + 15 : cy + 14
    fill_rect(r, x + 15, ey, 3, eh, eye_col)
    fill_rect(r, x + 20, ey, 3, eh, eye_col)
    if (ticks_ms / 220) % 2 == 0 {
        fill_rect(r, x + 17, cy + 25, 4, 3, celebrating ? COL_GREEN : COL_AMBER)
    }
}

render_orbi_ribbon :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) -> f32 {
    if ws.orbi_tucked { return 74.0 }
    ry :: f32(69)
    rh :: f32(38)
    done_c, rank, title, guidance, cta := desk_evaluate_orbi(ws)
    fill_rect(r, 1, ry, WIN_W - 2, rh, COL_HEADER)
    fill_rect(r, 1, ry, 4, rh, done_c >= 5 ? COL_GREEN : COL_AMBER)
    set_col(r, COL_BORDER)
    sdl.RenderLine(r, 0, ry + rh, WIN_W, ry + rh)

    draw_orbi_portrait(r, 12, ry + 3, sdl.GetTicks(), done_c >= 5)
    draw_text(r, 58, ry + 6, fmt.tprintf("ORBI [%s %d/5]", rank, done_c), done_c >= 5 ? COL_GREEN : COL_AMBER)

    // 5 milestone progress dots
    dx := f32(250)
    ms := [5]bool{ws.orbi.observe, ws.orbi.assay, ws.orbi.contract, ws.orbi.launch_sat, ws.orbi.profitable}
    for i in 0..<5 {
        c := ms[i] ? COL_GREEN : (i == done_c ? COL_AMBER : COL_BORDER)
        if ms[i] || i == done_c { fill_rect(r, dx, ry + 7, 7, 7, c) } else { stroke_rect(r, dx, ry + 7, 7, 7, c) }
        dx += 11
    }
    draw_text(r, 314, ry + 6, title[:min(len(title), 68)], COL_TEXT)
    draw_text(r, 58, ry + 22, guidance[:min(len(guidance), 116)], COL_DIM)

    _, _, net_d, _, _ := desk_daily_cashflow(ws)
    draw_text(r, 1012, ry + 15, fmt.tprintf("NET %s%s/d", net_d >= 0 ? "+" : "", fmt_money(net_d)), net_d >= 0 ? COL_GREEN : COL_DIM)
    add_btn(btns, 1136, ry + 6, 148, 26, cta, "orbi_guide", true)
    add_btn(btns, 1290, ry + 6, 56, 26, "TUCK", "toggle_orbi", false)
    return ry + rh + 4.0
}

desk_find_realsky_idx :: proc(ws: ^Workstation, query: string) -> int {
    q := strings.to_upper(query, context.temp_allocator)
    for ro, i in ws.realsky.objects {
        nm := strings.to_upper(ro.name, context.temp_allocator)
        id := strings.to_upper(ro.id, context.temp_allocator)
        if strings.contains(nm, q) || strings.contains(id, q) {
            return i
        }
    }
    return -1
}

ws_focus_real_object :: proc(ws: ^Workstation, idx: int) {
    if idx < 0 || idx >= len(ws.realsky.objects) { return }
    ro := ws.realsky.objects[idx]
    if ws.realsky_mode == .Off { ws.realsky_mode = .Overlay }
    ws.selected_real_idx = idx
    ws.focus_real_idx = idx
    ws.focus_obj_id = 0
    if ro.lagrange == "SE-L2" {
        ws.track_view = .Inner_System
        ws.cam_dist_km = 2_600_000.0
    } else if ro.parent == .Earth {
        ws.track_view = .Earth_LEO
        ws.cam_dist_km = ro.orbit.a_km > 20_000.0 ? 28_000.0 : 12_500.0
    } else {
        ws.track_view = .Inner_System
        ws.cam_dist_km = 0.65 * sim.AU_KM
    }
    ws.cam_yaw = 0.68
    ws.cam_pitch = 0.36
    ws.last_message = fmt.tprintf("Real-World Sky 3D lock: %s (%s, %s).", ro.name, ro.category, ro.source)
}

handle_orbi_guide :: proc(ws: ^Workstation) {
    done_c, _, _, _, _ := desk_evaluate_orbi(ws)
    if done_c >= 5 {
        ws.orbi_tucked = true
        desk_config_save(ws)
        ws.last_message = "ORBI tucked into the top bar. Click ORBI anytime to summon."
        return
    }
    if !ws.orbi.observe {
        for obj in ws.u.objects {
            if obj.alive && obj.kind == .Unidentified_Object {
                ws.layout = .Classic_9App
                ws.active_app = .TRACK
                ws_focus_object(ws, obj.id)
                ws.last_message = fmt.tprintf("ORBI focused %s -- click OBSERVE / FIX or CLASSIFY / ASSAY on the right!", obj.unid_code)
                return
            }
        }
    } else if !ws.orbi.assay {
        ws.layout = .Classic_9App
        ws.active_app = .SPECTRA
        ws.last_message = ws.ag.unsold_science_usd > 0 ? "ORBI opened SPECTRA -- click BROKER SCIENCE to cash out!" : "ORBI opened SPECTRA -- click RUN SPECTRAL ASSAY, then BROKER SCIENCE!"
    } else if !ws.orbi.contract {
        ws.layout = .Classic_9App
        ws.active_app = .AGENCY
        ws.last_message = "ORBI opened AGENCY -- accept & complete an Earth-orbit contract!"
    } else if !ws.orbi.launch_sat {
        ws.layout = .Classic_9App
        ws.active_app = .LAUNCH
        ws.launch_target = .Earth
        ws.launch_bp = sim.Spacecraft_Blueprint{
            name = "0RB1T-SAT-1", bus = .MicroSat_Bus, propulsion = .Hydrazine_RCS,
            power_source = .Solar_Array, propellant_kg = 400.0, rad_hardening = 0.25,
            instruments = {.Optical_Imager, .Deep_Relay_Dish}, launcher = .Small_LEO_Rocket,
            autonomy = {.Auto_Capture_Burn, .Auto_Evade_Conjunction, .Auto_Low_Power_Safe_Mode},
        }
        ws.last_message = "ORBI loaded starter Relay Sat preset (-$1.00M First-Launch Grant active) -- click DEPLOY!"
    } else {
        ws.layout = .Classic_9App
        ws.active_app = .AGENCY
        ws.last_message = "ORBI opened AGENCY -- install a Refinery (+$65k/d) or launch another Relay Sat (+$22k/d)!"
    }
}

// =========================================================================
// PROXMOX ACCOUNTS, CLOUD SAVES, SHARED SKY & REAL SKY LIVE UPLINK
// =========================================================================

desk_realsky_refresh :: proc(ws: ^Workstation) {
    base := len(ws.cloud.server_url) > 0 ? ws.cloud.server_url : DEFAULT_SERVER_URL
    resp, ok := sim.http_url_request(base, "GET", "/api/v1/realsky", "", "", context.temp_allocator)
    if ok && resp.status == 200 && len(resp.body) > 100 {
        if parsed, ok_p := sim.realsky_parse_json(resp.body); ok_p {
            sim.realsky_destroy(&ws.realsky)
            ws.realsky = parsed
            ws.realsky_live_fetched = true
            ws.last_message = fmt.tprintf("Real-World Sky refreshed live (%d objects from %s).", len(ws.realsky.objects), base)
            return
        }
    }
    ws.last_message = fmt.tprintf("Real-World Sky using verified baked baseline (%d real spacecraft & NEOs).", len(ws.realsky.objects))
}

desk_shared_sky_sync :: proc(ws: ^Workstation, push_fleet := false) -> bool {
    base := len(ws.cloud.server_url) > 0 ? ws.cloud.server_url : DEFAULT_SERVER_URL
    cs := len(ws.cloud.handle) > 0 ? strings.to_upper(ws.cloud.handle, context.temp_allocator) : ws.ag.id
    if cs != ws.ag.id {
        old := ws.ag.id
        ws.ag.id = strings.clone(cs)
        for &o in ws.u.objects { if o.owner_agency == old { o.owner_agency = ws.ag.id } }
    }

    reg_body := fmt.tprintf(`{{"action":"register_agency","agency_id":"%s","name":"%s","funds_usd":%d}}`,
        sim.json_escape(ws.ag.id), sim.json_escape(ws.ag.name), ws.ag.funds_usd)
    r_reg, ok_r := sim.http_url_request(base, "POST", "/api/v1/universe/action", reg_body, "", context.temp_allocator)
    if !ok_r || r_reg.status >= 400 {
        ws.cloud.shared_status = "OFFLINE"
        ws.last_message = "Shared Sky server unreachable — staying in Solo Sandbox."
        return false
    }

    if push_fleet {
        pushed := 0
        for obj in ws.u.objects {
            if !obj.alive || obj.owner_agency != ws.ag.id || pushed >= 8 { continue }
            act := obj.is_relay ? "deploy_relay" : "sync_craft"
            par := sim.SOLAR_BODIES[obj.orbit.parent].name
            if obj.orbit.parent == .Moon { par = "Moon" }
            body := fmt.tprintf(
                `{{"action":"%s","agency_id":"%s","name":"%s","sync_key":"%s:%s","designation":"%s","kind":"%s","parent":"%s","a_km":%.2f,"e":%.5f,"i_rad":%.5f,"lan_rad":%.5f,"argp_rad":%.5f,"m0_rad":%.5f,"orbit_epoch_s":%d,"is_relay":%d,"relay_disc":%.1f,"dv_ms":%.1f}}`,
                act, sim.json_escape(ws.ag.id), sim.json_escape(ws.ag.name),
                sim.json_escape(ws.ag.id), sim.json_escape(obj.designation),
                sim.json_escape(obj.designation), obj.kind == .Space_Station ? "STN" : "PRB", par,
                obj.orbit.a_km, obj.orbit.e, obj.orbit.i_rad, obj.orbit.lan_rad, obj.orbit.argp_rad, obj.orbit.m0_rad,
                obj.orbit.epoch_s, obj.is_relay ? 1 : 0, obj.relay_fee_discount_pct, obj.dv_budget_ms)
            _, _ = sim.http_url_request(base, "POST", "/api/v1/universe/action", body, "", context.temp_allocator)
            pushed += 1
        }
    }

    st_path := fmt.tprintf("/api/v1/universe/state?agency_id=%s", ws.ag.id)
    r_st, ok_st := sim.http_url_request(base, "GET", st_path, "", "", context.temp_allocator)
    if !ok_st || r_st.status != 200 {
        ws.cloud.shared_status = "ERR"
        return false
    }

    // Count agencies and claim pending tolls if any accrued!
    ag_cnt := strings.count(r_st.body, `"last_seen_s":`)
    ws.cloud.shared_agencies = max(1, ag_cnt)
    ws.cloud.shared_status = fmt.tprintf("LIVE:%d", ws.cloud.shared_agencies)

    if pend, ok_p := sim.json_extract_i64(r_st.body, "my_pending_tolls_usd"); ok_p && pend > 0 {
        cl_body := fmt.tprintf(`{{"action":"claim_pending_tolls","agency_id":"%s","request_key":"desk-claim-%s-%d-%d"}}`,
            sim.json_escape(ws.ag.id), sim.json_escape(ws.ag.id), time.to_unix_seconds(time.now()), pend)
        if r_cl, ok_cl := sim.http_url_request(base, "POST", "/api/v1/universe/action", cl_body, "", context.temp_allocator); ok_cl && r_cl.status == 200 {
            if amt, ok_a := sim.json_extract_i64(r_cl.body, "claimed_usd"); ok_a && amt > 0 {
                ws.ag.funds_usd += amt
                ws.ag.relay_toll_revenue_usd += amt
                ws.cloud.shared_tolls_usd += amt
                ws.last_message = fmt.tprintf("Shared Sky synced (%d live) & credited +%s relay tolls!", ws.cloud.shared_agencies, fmt_money(amt))
                return true
            }
        }
    }
    ws.last_message = fmt.tprintf("Shared Sky 1:1 Live synced (%d active agency/ies on %s).", ws.cloud.shared_agencies, base)
    return true
}

desk_shared_claim_discovery :: proc(ws: ^Workstation, obj: ^sim.Space_Object) {
    if !ws.cloud.shared_sky_on || obj == nil { return }
    base := len(ws.cloud.server_url) > 0 ? ws.cloud.server_url : DEFAULT_SERVER_URL
    body := fmt.tprintf(
        `{{"action":"claim_discovery","agency_id":"%s","name":"%s","request_key":"desk-disc-%s-%s","object_key":"%s","unid_code":"%s","true_name":"%s","parent_body":"%s"}}`,
        sim.json_escape(ws.ag.id), sim.json_escape(ws.ag.name),
        sim.json_escape(ws.ag.id), sim.json_escape(obj.unid_code),
        sim.json_escape(obj.unid_code), sim.json_escape(obj.unid_code), sim.json_escape(obj.designation),
        sim.SOLAR_BODIES[obj.orbit.parent].name)
    if r, ok := sim.http_url_request(base, "POST", "/api/v1/universe/action", body, "", context.temp_allocator); ok && r.status == 200 {
        if owner, ok_o := sim.json_extract_string(r.body, "owner"); ok_o && len(owner) > 0 {
            obj.discovered_by = strings.clone(owner)
        }
        if strings.contains(r.body, `"claimed":true`) {
            if bonus, ok_b := sim.json_extract_i64(r.body, "bonus_usd"); ok_b && bonus > 0 {
                ws.ag.funds_usd += bonus
                ws.last_message = fmt.tprintf("FIRST OBSERVED BY @%s! Shared Sky bonus +%s.", ws.ag.id, fmt_money(bonus))
            }
        }
    }
}

desk_account_submit :: proc(ws: ^Workstation) {
    url := strings.trim_space(get_buf_str(ws.cloud.input_url[:], ws.cloud.input_url_len))
    if len(url) == 0 { url = DEFAULT_SERVER_URL }
    delete(ws.cloud.server_url)
    ws.cloud.server_url = strings.clone(url)

    handle := strings.trim_space(get_buf_str(ws.cloud.input_handle[:], ws.cloud.input_handle_len))
    pass   := get_buf_str(ws.cloud.input_pass[:], ws.cloud.input_pass_len)
    rec    := strings.trim_space(get_buf_str(ws.cloud.input_rec[:], ws.cloud.input_rec_len))

    path := "/api/v1/auth/login"
    body := ""
    switch ws.cloud.modal_tab {
    case .Sign_In:
        path = "/api/v1/auth/login"
        body = fmt.tprintf(`{{"handle":"%s","password":"%s"}}`, sim.json_escape(handle), sim.json_escape(pass))
    case .Register:
        path = "/api/v1/auth/register"
        body = fmt.tprintf(`{{"handle":"%s","password":"%s","app_version":"%s","sim_now_s":%d,"funds_usd":%d}}`,
            sim.json_escape(handle), sim.json_escape(pass), sim.ORBIT_VERSION, ws.u.now_s, ws.ag.funds_usd)
    case .Recover:
        path = "/api/v1/auth/recover"
        body = fmt.tprintf(`{{"handle":"%s","recovery_key":"%s","new_password":"%s"}}`,
            sim.json_escape(handle), sim.json_escape(rec), sim.json_escape(pass))
    }

    resp, ok := sim.http_url_request(url, "POST", path, body, "", context.temp_allocator)
    if !ok {
        ws.cloud.modal_msg = "Server unreachable. Check URL or internet connection."
        return
    }
    if resp.status >= 400 {
        if m, ok_m := sim.json_extract_string(resp.body, "message"); ok_m && len(m) > 0 {
            ws.cloud.modal_msg = strings.clone(m)
        } else {
            ws.cloud.modal_msg = fmt.aprintf("Auth failed (HTTP %d).", resp.status)
        }
        return
    }

    if tok, ok_t := sim.json_extract_string(resp.body, "token"); ok_t && len(tok) >= 16 {
        delete(ws.cloud.token)
        ws.cloud.token = strings.clone(tok)
    }
    if hd, ok_h := sim.json_extract_string(resp.body, "handle"); ok_h && len(hd) > 0 {
        delete(ws.cloud.handle)
        ws.cloud.handle = strings.clone(hd)
    } else if len(handle) > 0 {
        delete(ws.cloud.handle)
        ws.cloud.handle = strings.clone(handle)
    }
    if rk, ok_rk := sim.json_extract_string(resp.body, "recovery_key"); ok_rk && len(rk) > 0 {
        delete(ws.cloud.recovery_key)
        ws.cloud.recovery_key = strings.clone(rk)
    }
    if rev, ok_rv := sim.json_extract_i64(resp.body, "revision"); ok_rv {
        ws.cloud.save_revision = rev
    }
    ws.cloud.sync_status = "SYNCED"
    ws.cloud.input_pass_len = 0
    desk_config_save(ws)
    ws.cloud.modal_msg = len(ws.cloud.recovery_key) > 0 ? "Signed in! Copy your one-time recovery key above." : "Signed in cleanly! Ready to Push or Pull Cloud Save."
    ws.last_message = fmt.tprintf("Signed in as @%s on %s.", ws.cloud.handle, ws.cloud.server_url)
}

desk_account_push_save :: proc(ws: ^Workstation) {
    if len(ws.cloud.token) < 16 { ws.cloud.modal_msg = "Sign in first."; return }
    done_c, _, _, _, _ := desk_evaluate_orbi(ws)
    _, _, net_d, _, _ := desk_daily_cashflow(ws)
    payload := fmt.tprintf(
        `{{"app_version":"%s","sim_now_s":%d,"funds_usd":%d,"expected_revision":%d,"force":true,"rank_level":%d,"first_sat_name":"%s","daily_net_usd":%d,"milestones":{{"observe":%s,"research":%s,"contract":%s,"launchSat":%s,"profitable":%s}},"stats":{{"discoveries":%d}},"save":{{"version":1,"source":"0rb1t-desk","nowS":%d,"agency":{{"id":"%s","name":"%s","funds":%d,"scienceSold":%d,"oreRevenue":%d}}}}}}`,
        sim.ORBIT_VERSION, ws.u.now_s, ws.ag.funds_usd, ws.cloud.save_revision, done_c + 1,
        sim.json_escape(ws.orbi.first_sat_name), net_d,
        ws.orbi.observe ? "true" : "false", ws.orbi.assay ? "true" : "false",
        ws.orbi.contract ? "true" : "false", ws.orbi.launch_sat ? "true" : "false",
        ws.orbi.profitable ? "true" : "false", ws.ag.discoveries,
        ws.u.now_s, sim.json_escape(ws.ag.id), sim.json_escape(ws.ag.name),
        ws.ag.funds_usd, ws.ag.science_sold_usd, ws.ag.ore_revenue_usd)
    resp, ok := sim.http_url_request(ws.cloud.server_url, "PUT", "/api/v1/account/save", payload, ws.cloud.token, context.temp_allocator)
    if ok && resp.status == 200 {
        if rev, ok_r := sim.json_extract_i64(resp.body, "revision"); ok_r {
            ws.cloud.save_revision = rev
        }
        ws.cloud.sync_status = "SYNCED"
        desk_config_save(ws)
        ws.cloud.modal_msg = fmt.tprintf("Cloud save pushed (Rev #%d, %s).", ws.cloud.save_revision, fmt_money(ws.ag.funds_usd))
        ws.last_message = ws.cloud.modal_msg
    } else {
        ws.cloud.modal_msg = fmt.tprintf("Cloud push failed (HTTP %d).", ok ? resp.status : 0)
    }
}

desk_account_pull_save :: proc(ws: ^Workstation) {
    if len(ws.cloud.token) < 16 { ws.cloud.modal_msg = "Sign in first."; return }
    resp, ok := sim.http_url_request(ws.cloud.server_url, "GET", "/api/v1/account/save", "", ws.cloud.token, context.temp_allocator)
    if !ok || resp.status != 200 {
        ws.cloud.modal_msg = resp.status == 404 ? "No cloud save stored yet — click PUSH SAVE first." : fmt.tprintf("Cloud pull failed (HTTP %d).", ok ? resp.status : 0)
        return
    }
    if funds, ok_f := sim.json_extract_i64(resp.body, "funds_usd"); ok_f && funds > 0 {
        ws.ag.funds_usd = funds
    }
    if rev, ok_r := sim.json_extract_i64(resp.body, "revision"); ok_r {
        ws.cloud.save_revision = rev
    }
    if sim_s, ok_s := sim.json_extract_i64(resp.body, "sim_now_s"); ok_s && sim_s > ws.u.now_s {
        ws.u.now_s = sim_s
    }
    ws.cloud.sync_status = "SYNCED"
    desk_config_save(ws)
    ws.cloud.modal_msg = fmt.tprintf("Pulled cloud save Rev #%d (Treasury %s).", ws.cloud.save_revision, fmt_money(ws.ag.funds_usd))
    ws.last_message = ws.cloud.modal_msg
}

// =========================================================================
// ZERO-TAB MISSION CONTROL COCKPIT (Style 04G Desktop Parity)
// =========================================================================
render_mission_control :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button, top_y: f32) {
    bot_y :: f32(736)
    h := bot_y - top_y
    if h < 200 { return }

    // Left Column (16..342): Catalog Quick List + Fleet + Light-Time
    lx :: f32(16)
    lw :: f32(326)
    cat_h := h * 0.44
    flt_h := h * 0.30
    lt_h  := h - cat_h - flt_h - 8

    draw_panel(r, lx, top_y, lw, cat_h, "CATALOG QUICK-SELECT")
    ry := top_y + 30
    shown := 0
    for obj in ws.u.objects {
        if !obj.alive { continue }
        if obj.kind != .Player_Probe && obj.kind != .Unidentified_Object && obj.kind != .Space_Station && obj.kind != .Derelict_Spacecraft { continue }
        is_sel := ws.selected_real_idx < 0 && obj.id == ws.selected_obj_id
        if is_sel { fill_rect(r, lx + 6, ry - 2, lw - 12, 18, COL_TEXT) }
        vis := sim.universe_visible_name(&ws.u, ws.ag.id, obj)
        draw_text(r, lx + 10, ry + 2, fmt.tprintf("%-16s %-4s %s", vis[:min(len(vis), 16)], sim.object_kind_label(obj.kind), sim.SOLAR_BODIES[obj.orbit.parent].name[:min(len(sim.SOLAR_BODIES[obj.orbit.parent].name), 6)]), is_sel ? COL_BG : COL_TEXT)
        add_btn(btns, lx + lw - 46, ry - 1, 38, 16, "SEL", fmt.tprintf("sel_%d", obj.id), is_sel)
        ry += 20
        shown += 1
        if ry + 18 > top_y + cat_h - 4 || shown >= 12 { break }
    }

    fy := top_y + cat_h + 4
    draw_panel(r, lx, fy, lw, flt_h, "OWNED FLEET")
    y := fy + 30
    for obj in ws.u.objects {
        if !obj.alive || obj.owner_agency != ws.ag.id { continue }
        is_p := obj.id == ws.selected_probe_id
        draw_text(r, lx + 10, y + 2, fmt.tprintf("%-13s %5.0fm/s %s", obj.designation[:min(len(obj.designation), 13)], obj.dv_budget_ms, obj.is_relay ? "REL" : ""), is_p ? COL_AMBER : COL_TEXT)
        add_btn(btns, lx + lw - 52, y - 1, 44, 17, "CMD", fmt.tprintf("prb_%d", obj.id), is_p)
        y += 22
        if y + 20 > fy + flt_h - 4 { break }
    }

    ly := fy + flt_h + 4
    draw_panel(r, lx, ly, lw, lt_h, "DSN LIGHT-TIME (c)")
    e_pos, _ := sim.body_heliocentric_state(.Earth, ws.u.now_s)
    l_y := ly + 30
    for bid in ([4]sim.Body_ID{.Moon, .Mars, .Jupiter, .Saturn}) {
        bp, _ := sim.body_heliocentric_state(bid, ws.u.now_s)
        lt := sim.light_time_seconds(e_pos, bp)
        draw_bar(r, lx + 8, l_y, lw - 16, 17, f32(min(1.0, lt / 6000.0)), COL_CYAN,
            fmt.tprintf("%-7s %s", sim.SOLAR_BODIES[bid].name, lt < 120 ? fmt.tprintf("%.1fs", lt) : fmt.tprintf("%.1fm", lt / 60.0)))
        l_y += 21
        if l_y + 18 > ly + lt_h - 2 { break }
    }

    // Center Column (348..976): Live 3D Viewport (top 66%) + Spectra & Traject Mini-Panes (bottom 34%)
    cx :: f32(348)
    cw :: f32(628)
    vp_h := h * 0.65
    render_track_viewport_rect(r, ws, btns, cx, top_y, cw, vp_h)

    by := top_y + vp_h + 4
    bh := h - vp_h - 4
    half_w := (cw - 4) * 0.5
    draw_panel(r, cx, by, half_w, bh, "SPECTRA & SCIENCE")
    if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
        know := sim.universe_get_knowledge(&ws.u, ws.ag.id, obj.id)
        fill_rect(r, cx + 8, by + 30, half_w - 16, bh - 76, COL_BG)
        bins :: 28
        bw := (half_w - 24) / f32(bins)
        base_y := by + bh - 50
        for b in 0..<bins {
            v := 14.0 + 10.0 * math.sin(f64(b) * 0.4 + f64(obj.id))
            pk := false
            if know.level >= .Spectral_Assayed {
                if b == 8 || b == 9 { v += obj.assay.platinum_ppm * 0.35; pk = true }
                if b == 16 || b == 17 { v += obj.assay.water_ice_pct * 0.65; pk = true }
            }
            bar_h := clamp(f32(v), 6.0, bh - 84)
            fill_rect(r, cx + 12 + f32(b) * bw, base_y - bar_h, max(2.0, bw - 2), bar_h, pk ? COL_AMBER : COL_DIM)
        }
        add_btn(btns, cx + 8, by + bh - 34, 128, 24, "RUN ASSAY", "act_survey", false)
        add_btn(btns, cx + 142, by + bh - 34, half_w - 150, 24, ws.ag.unsold_science_usd > 0 ? fmt.tprintf("SELL %s", fmt_money(ws.ag.unsold_science_usd)) : "NO SCIENCE", "act_sell_sci", ws.ag.unsold_science_usd > 0)
    }

    tx := cx + half_w + 4
    draw_panel(r, tx, by, half_w, bh, "TRANSFER PLANNER")
    plan := sim.plan_hohmann_transfer(.Sun, sim.SOLAR_BODIES[.Earth].orbit.a_km, sim.SOLAR_BODIES[ws.traject_dest].orbit.a_km)
    draw_text(r, tx + 10, by + 32, fmt.tprintf("DEST: %s  (%.0f m/s)", sim.SOLAR_BODIES[ws.traject_dest].name, plan.total_dv_ms), COL_AMBER)
    draw_text(r, tx + 10, by + 50, fmt.tprintf("TOF: %.0f days  |  AERO: %s", plan.transfer_time_s / sim.DAY_S, ws.traject_aerocapture ? "ON" : "OFF"), COL_DIM)
    add_btn(btns, tx + 8,   by + 74, 68, 22, "MARS", "td_mars", ws.traject_dest == .Mars)
    add_btn(btns, tx + 82,  by + 74, 72, 22, "BELT", "td_ceres", ws.traject_dest == .Ceres)
    add_btn(btns, tx + 160, by + 74, 72, 22, "JOVE", "td_jup", ws.traject_dest == .Jupiter)
    add_btn(btns, tx + 238, by + 74, 64, 22, "SAT",  "td_sat", ws.traject_dest == .Saturn)
    add_btn(btns, tx + 8, by + bh - 34, half_w - 16, 24, "EXECUTE CAPTURE BURN", "exec_transfer_cap", false)

    // Right Column (982..1344): Target/RealSky Inspector + Quick Launch + Agency/Contracts + Events
    rx :: f32(982)
    rw :: f32(362)
    insp_h := h * 0.36
    lnch_h := h * 0.24
    ag_h   := h * 0.22
    ev_h   := h - insp_h - lnch_h - ag_h - 12

    draw_panel(r, rx, top_y, rw, insp_h, ws.selected_real_idx >= 0 ? "REAL-WORLD SKY DOSSIER" : "TARGET INSPECTOR")
    if ws.selected_real_idx >= 0 && ws.selected_real_idx < len(ws.realsky.objects) {
        ro := ws.realsky.objects[ws.selected_real_idx]
        now_utc := time.to_unix_seconds(time.now())
        _, pr, vr := sim.realsky_propagate_state(ro, now_utc)
        draw_text(r, rx + 10, top_y + 30, ro.name[:min(len(ro.name), 28)], COL_REAL_SAT, 1.1)
        draw_text(r, rx + 10, top_y + 50, fmt.tprintf("CAT:%s | NORAD:%d | %s", ro.category, ro.norad_id, ro.source[:min(len(ro.source), 14)]), COL_DIM)
        if ro.parent == .Earth {
            alt := max(0.0, sim.v3_len(pr) - sim.SOLAR_BODIES[.Earth].radius_km)
            draw_text(r, rx + 10, top_y + 68, fmt.tprintf("ALT: %.1f km | VEL: %.2f km/s | INC: %.1f", alt, sim.v3_len(vr), ro.orbit.i_rad * sim.RAD2DEG), COL_TEXT)
        } else {
            draw_text(r, rx + 10, top_y + 68, fmt.tprintf("R: %.3f AU | VEL: %.2f km/s | e=%.3f", sim.v3_len(pr) / sim.AU_KM, sim.v3_len(vr), ro.orbit.e), COL_TEXT)
        }
        draw_wrapped(r, rx + 10, top_y + 88, ro.note, COL_DIM, 42, 13.0, 3)
        add_btn(btns, rx + 10,  top_y + insp_h - 32, 166, 24, "FOLLOW REAL 3D", "real_focus", true)
        add_btn(btns, rx + 184, top_y + insp_h - 32, 166, 24, "GAME FLEET", "real_clear", false)
    } else if obj, ok := sim.universe_find_object(&ws.u, ws.selected_obj_id); ok {
        vis := sim.universe_visible_name(&ws.u, ws.ag.id, obj^)
        know := sim.universe_get_knowledge(&ws.u, ws.ag.id, obj.id)
        draw_text(r, rx + 10, top_y + 30, fmt.tprintf("%s (LVL %d/4)", vis[:min(len(vis), 18)], int(know.level)), COL_TEXT, 1.1)
        if len(obj.discovered_by) > 0 {
            draw_text(r, rx + 10, top_y + 48, fmt.tprintf("* FIRST OBSERVED BY @%s", obj.discovered_by), COL_GREEN)
        }
        draw_text(r, rx + 10, top_y + 66, fmt.tprintf("CLS:%s | PAR:%s | HP:%.0f%%", sim.object_kind_label(obj.kind), sim.SOLAR_BODIES[obj.orbit.parent].name, obj.health_pct), COL_DIM)
        add_btn(btns, rx + 10,  top_y + 92, 166, 24, "FOLLOW IN 3D", "toggle_focus", true)
        add_btn(btns, rx + 184, top_y + 92, 166, 24, "OBSERVE / FIX", "act_observe", false)
        add_btn(btns, rx + 10,  top_y + 122, 166, 24, "CLASSIFY / ASSAY", "act_survey", false)
        add_btn(btns, rx + 184, top_y + 122, 166, 24, "SERVICE / MINE", "act_service", false)
    }

    ly2 := top_y + insp_h + 4
    m := sim.evaluate_blueprint(&ws.u, ws.ag.id, ws.launch_bp, ws.launch_target)
    grant: i64 = !ws.orbi.first_grant_used ? min(i64(1_000_000), max(i64(0), m.final_cost_usd - 450_000)) : 0
    eff_cost := m.final_cost_usd - grant
    draw_panel(r, rx, ly2, rw, lnch_h, "QUICK LAUNCH BAY")
    draw_text(r, rx + 10, ly2 + 30, fmt.tprintf("%v + %v | DV %.0fm/s", ws.launch_bp.bus, ws.launch_bp.propulsion, m.delta_v_ms), COL_TEXT)
    draw_text(r, rx + 10, ly2 + 48, fmt.tprintf("WET %.0f/%.0fkg | COST %s%s", m.wet_mass_kg, m.max_payload_kg, fmt_money(eff_cost), grant > 0 ? " (GRANT!)" : ""), m.fits_launcher ? COL_GREEN : COL_RED)
    add_btn(btns, rx + 10, ly2 + lnch_h - 32, rw - 20, 24, fmt.tprintf("DEPLOY TO LEO (%s)", fmt_money(eff_cost)), "exec_launch", m.fits_launcher && ws.ag.funds_usd >= eff_cost)

    ay2 := ly2 + lnch_h + 4
    _, _, net_d, _, _ := desk_daily_cashflow(ws)
    draw_panel(r, rx, ay2, rw, ag_h, "AGENCY & CONTRACTS")
    draw_text(r, rx + 10, ay2 + 30, fmt.tprintf("FUNDS %s | NET %s%s/d", fmt_money(ws.ag.funds_usd), net_d >= 0 ? "+" : "", fmt_money(net_d)), net_d >= 0 ? COL_GREEN : COL_AMBER)
    c_y := ay2 + 52
    for c, idx in ws.ag.contracts {
        if c.completed { continue }
        ready := sim.contract_is_fulfilled(&ws.u, &ws.ag, c)
        draw_text(r, rx + 10, c_y + 4, fmt.tprintf("#%d %s", c.id, c.title[:min(len(c.title), 24)]), COL_TEXT)
        add_btn(btns, rx + rw - 88, c_y, 78, 20, c.accepted ? (ready ? "CLAIM" : "FOCUS") : "ACCEPT", fmt.tprintf("ctr_%d", idx), ready)
        c_y += 24
        if c_y + 22 > ay2 + ag_h - 2 { break }
    }

    ey2 := ay2 + ag_h + 4
    draw_panel(r, rx, ey2, rw, ev_h, "STATION LOG")
    evy := ey2 + 30
    start_e := max(0, len(ws.u.events) - 3)
    for i := len(ws.u.events) - 1; i >= start_e; i -= 1 {
        ev := ws.u.events[i]
        draw_text(r, rx + 10, evy, fmt.tprintf("#%d %s", ev.seq, ev.headline[:min(len(ev.headline), 40)]), COL_DIM)
        evy += 16
        if evy + 14 > ey2 + ev_h - 2 { break }
    }
}

// =========================================================================
// ACCENT PICKER POPOVER & PROXMOX ACCOUNT / SHARED SKY MODAL OVERLAY
// =========================================================================
render_overlays :: proc(r: ^sdl.Renderer, ws: ^Workstation, btns: ^[dynamic]Button) {
    // 1. Compact Accent Color Swatch Bar when toggled
    if ws.cloud.accent_picker_open {
        px :: f32(832)
        py :: f32(26)
        pw :: f32(266)
        ph :: f32(76)
        fill_rect(r, px, py, pw, ph, COL_PANEL)
        stroke_rect(r, px, py, pw, ph, COL_AMBER)
        draw_text(r, px + 8, py + 8, fmt.tprintf("ACCENT: %s", ACCENT_PRESETS[ws.accent_idx].name), COL_TEXT)
        sx := px + 8
        for i in 0..<len(ACCENT_PRESETS) {
            sw_rc := sdl.FRect{sx, py + 28, 26, 20}
            fill_rect(r, sw_rc.x, sw_rc.y, sw_rc.w, sw_rc.h, ACCENT_PRESETS[i].col)
            stroke_rect(r, sw_rc.x, sw_rc.y, sw_rc.w, sw_rc.h, i == ws.accent_idx ? COL_TEXT : COL_BORDER)
            add_btn(btns, sw_rc.x, sw_rc.y, sw_rc.w, sw_rc.h, "", fmt.tprintf("pick_acc_%d", i), false)
            sx += 31
        }
        draw_text(r, px + 8, py + 56, "Persisted to 0rb1t-desk.cfg", COL_DIM)
    }

    // 2. Proxmox Account & Cloud Save Sync Modal
    if !ws.cloud.modal_open { return }
    fill_rect(r, 0, 0, WIN_W, WIN_H, Color{8, 10, 12, 200})
    mx :: f32(390)
    my :: f32(150)
    mw :: f32(580)
    mh :: f32(490)
    draw_panel(r, mx, my, mw, mh, "0RB1T PROXMOX ACCOUNT, CLOUD SAVES & SHARED SKY")

    if len(ws.cloud.token) >= 16 {
        draw_text(r, mx + 20, my + 42, fmt.tprintf("SIGNED IN AS: @%s  (REV #%d)", ws.cloud.handle, ws.cloud.save_revision), COL_GREEN, 1.2)
        draw_text(r, mx + 20, my + 68, fmt.tprintf("SERVER: %s", ws.cloud.server_url), COL_DIM)
        if len(ws.cloud.recovery_key) > 0 {
            fill_rect(r, mx + 20, my + 94, mw - 40, 44, COL_BG)
            stroke_rect(r, mx + 20, my + 94, mw - 40, 44, COL_AMBER)
            draw_text(r, mx + 30, my + 102, "ONE-TIME RECOVERY KEY (SAVE THIS NOW!):", COL_AMBER)
            draw_text(r, mx + 30, my + 118, ws.cloud.recovery_key, COL_TEXT, 1.1)
        }
        add_btn(btns, mx + 20,  my + 158, 260, 32, "PUSH CLOUD SAVE NOW", "acct_push", true)
        add_btn(btns, mx + 300, my + 158, 260, 32, "PULL CLOUD SAVE",     "acct_pull", false)
        add_btn(btns, mx + 20,  my + 204, 260, 32, ws.cloud.shared_sky_on ? "DISCONNECT SHARED SKY" : "JOIN SHARED SKY (1:1)", "toggle_shared_sky", ws.cloud.shared_sky_on)
        add_btn(btns, mx + 300, my + 204, 260, 32, "REFRESH REAL SKY LIVE", "realsky_refresh", false)
        add_btn(btns, mx + 20,  my + 252, 180, 30, "SIGN OUT", "acct_logout", false)
    } else {
        add_btn(btns, mx + 20,  my + 36, 174, 26, "SIGN IN",        "acct_tab_0", ws.cloud.modal_tab == .Sign_In)
        add_btn(btns, mx + 202, my + 36, 174, 26, "CREATE ACCOUNT", "acct_tab_1", ws.cloud.modal_tab == .Register)
        add_btn(btns, mx + 384, my + 36, 176, 26, "RECOVER KEY",    "acct_tab_2", ws.cloud.modal_tab == .Recover)

        // Input fields (click to focus, type via SDL3 text input!)
        draw_field :: proc(r: ^sdl.Renderer, btns: ^[dynamic]Button, x, y, w: f32, lbl, val, id: string, focused, mask: bool) {
            draw_text(r, x, y, lbl, COL_DIM)
            fill_rect(r, x, y + 14, w, 28, COL_BG)
            stroke_rect(r, x, y + 14, w, 28, focused ? COL_AMBER : COL_BORDER)
            disp := val
            if mask && len(val) > 0 {
                disp = strings.repeat("*", min(len(val), 32), context.temp_allocator)
            }
            draw_text(r, x + 8, y + 24, fmt.tprintf("%s%s", disp, focused ? "_" : ""), COL_TEXT)
            add_btn(btns, x, y + 14, w, 28, "", id, false)
        }

        draw_field(r, btns, mx + 20, my + 78, mw - 40, "PROXMOX SERVER URL (DEFAULT: https://0rb1t.mr-y.dev)",
            get_buf_str(ws.cloud.input_url[:], ws.cloud.input_url_len), "acct_fld_0", ws.cloud.focus_field == .Server_URL, false)
        draw_field(r, btns, mx + 20, my + 134, mw - 40, "CALLSIGN / HANDLE (3-24 chars: A-Z, 0-9, _ -)",
            get_buf_str(ws.cloud.input_handle[:], ws.cloud.input_handle_len), "acct_fld_1", ws.cloud.focus_field == .Handle, false)
        draw_field(r, btns, mx + 20, my + 190, mw - 40, ws.cloud.modal_tab == .Recover ? "NEW PASSWORD (8+ chars)" : "PASSWORD (8+ chars)",
            get_buf_str(ws.cloud.input_pass[:], ws.cloud.input_pass_len), "acct_fld_2", ws.cloud.focus_field == .Password, true)
        if ws.cloud.modal_tab == .Recover {
            draw_field(r, btns, mx + 20, my + 246, mw - 40, "ONE-TIME RECOVERY KEY (0RB1T-XXXX-...)",
                get_buf_str(ws.cloud.input_rec[:], ws.cloud.input_rec_len), "acct_fld_3", ws.cloud.focus_field == .Recovery_Key, false)
        }
        sub_lbl := ws.cloud.modal_tab == .Register ? "CREATE ACCOUNT & SIGN IN" : (ws.cloud.modal_tab == .Recover ? "RESET PASSWORD" : "SIGN IN TO CLOUD")
        add_btn(btns, mx + 20, my + 312, mw - 40, 34, sub_lbl, "acct_submit", true)
    }

    if len(ws.cloud.modal_msg) > 0 {
        draw_wrapped(r, mx + 20, my + 368, ws.cloud.modal_msg, COL_AMBER, 66, 15.0, 3)
    }
    draw_text(r, mx + 20, my + 420, "Tip: Press TAB to switch fields, ENTER to submit, ESC to close.", COL_DIM)
    add_btn(btns, mx + mw - 120, my + mh - 42, 100, 28, "CLOSE", "acct_close", false)
}
