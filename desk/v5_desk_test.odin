package desk

import "core:os"
import "core:testing"
import sim "../src/sim"

@(test)
v5_desk_theme_config_orbi_and_realsky :: proc(t: ^testing.T) {
    ws := workstation_init(false)
    defer workstation_destroy(&ws)

    // Verify baked Real-World Sky loaded cleanly with iconic targets
    testing.expect(t, len(ws.realsky.objects) >= 50, "baked real sky catalog should load 50+ objects")
    testing.expect(t, desk_find_realsky_idx(&ws, "ISS") >= 0, "ISS should be present in Real-World Sky")
    testing.expect(t, desk_find_realsky_idx(&ws, "CSS") >= 0, "CSS (Tiangong) should be present")
    testing.expect(t, desk_find_realsky_idx(&ws, "HST") >= 0, "Hubble should be present")
    testing.expect(t, desk_find_realsky_idx(&ws, "JWST") >= 0, "JWST should be present")
    testing.expect(t, desk_find_realsky_idx(&ws, "APOPHIS") >= 0, "Apophis should be present")

    // Verify Style 04 theme switching & custom accents
    ws.theme = .Light
    ws.accent_idx = 4
    apply_desk_theme(ws.theme, ws.accent_idx)
    testing.expect_value(t, CUR_THEME, Desk_Theme.Light)
    testing.expect_value(t, CUR_ACCENT_IDX, 4)

    ws.theme = .Paper
    ws.accent_idx = 6
    apply_desk_theme(ws.theme, ws.accent_idx)
    testing.expect_value(t, CUR_THEME, Desk_Theme.Paper)
    testing.expect_value(t, CUR_ACCENT_IDX, 6)

    // Verify Mission Control layout toggle & ORBI milestone evaluation
    handle_ws_button("toggle_layout", &ws)
    testing.expect_value(t, ws.layout, Desk_Layout.Mission_Control)
    done0, _, _, _, _ := desk_evaluate_orbi(&ws)
    testing.expect_value(t, done0, 0)

    // Complete observe + assay + launch sat via buttons
    ws.ag.discoveries = 1
    ws.ag.science_sold_usd = 150_000
    done2, _, _, _, _ := desk_evaluate_orbi(&ws)
    testing.expect(t, done2 >= 2, "ORBI should advance to 2/5 after observe + brokered science")

    // Verify config save/load roundtrip using clean temp file restoration
    _ = os.remove(DESK_CFG_FILE)
    defer _ = os.remove(DESK_CFG_FILE)
    ws.orbi_tucked = true
    ws.realsky_mode = .Overlay
    desk_config_save(&ws)

    ws2 := workstation_init(true)
    defer workstation_destroy(&ws2)
    testing.expect_value(t, ws2.theme, Desk_Theme.Paper)
    testing.expect_value(t, ws2.accent_idx, 6)
    testing.expect_value(t, ws2.layout, Desk_Layout.Mission_Control)
    testing.expect_value(t, ws2.orbi_tucked, true)
    testing.expect_value(t, ws2.realsky_mode, Real_Sky_Mode.Overlay)
    _ = sim.ORBIT_VERSION
}
