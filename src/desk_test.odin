package telemetry

import "core:testing"
import "sim"

@(test)
v02_desk_blackout_uncertainty_and_strip_reveal :: proc(t: ^testing.T) {
    st := sim.desk_init("nonexistent_test_desk.flight")
    defer sim.desk_destroy(&st)

    // Preview missed order at 88 s, then recover back to 87 s.
    st.selected_sensor = .Camera
    sim.desk_set_send_second(&st, 88)
    testing.expect_value(t, forecast(st.selected_sensor, st.send_second).result, Order_Result.Missed)
    _ = sim.desk_recover_order(&st)
    testing.expect_value(t, st.send_second, LATEST_SEND)
    testing.expect_value(t, forecast(st.selected_sensor, st.send_second).result, Order_Result.Viable)

    // Transmit Camera at 60 s and inspect blackout uncertainty at T+180 s.
    sim.desk_set_send_second(&st, 60)
    testing.expect(t, sim.desk_transmit(&st, 1700000000))
    st.rehearsal_time = 180.0
    snap_blackout := sim.desk_snapshot(&st, 1700000000)
    testing.expect_value(t, snap_blackout.pass.phase, Phase.Blackout)
    testing.expect(t, snap_blackout.is_uncertain)
    testing.expect_value(t, snap_blackout.confirmed_second, 89)
    testing.expect_value(t, snap_blackout.predicted_second, 180)
    testing.expect_value(t, snap_blackout.camera_strips, 0)

    // Partial downlink at T+338 s reveals exactly 6 / 12 strips, never full image early.
    st.rehearsal_time = 338.0
    snap_recv := sim.desk_snapshot(&st, 1700000000)
    testing.expect_value(t, snap_recv.pass.phase, Phase.Receiving)
    testing.expect_value(t, snap_recv.camera_strips, 6)
    testing.expect(t, !snap_recv.is_uncertain)

    // Complete delivery unlocks all 12 strips and morning report recommends Radio pass.
    sim.desk_step(&st, 10.0)
    testing.expect(t, st.rehearsal_camera_done)
    mr1 := sim.desk_morning_report(&st, 1700000000)
    testing.expect(t, mr1.has_camera && !mr1.has_radio)

    // Complete complementary Radio pass -> still cannot mark North Notch while misaligned (-6).
    st.selected_sensor = .Radio
    sim.desk_set_send_second(&st, 60)
    testing.expect(t, sim.desk_transmit(&st, 1700000000))
    st.rehearsal_time = 335.0
    sim.desk_step(&st, 2.0)
    testing.expect(t, st.rehearsal_radio_done)

    ok_misaligned, _ := sim.desk_try_mark_north_notch(&st, 1700000000)
    testing.expect(t, !ok_misaligned)

    // Align trace to 0 -> North Notch marks cleanly!
    sim.desk_shift_alignment(&st, 6)
    ok_aligned, _ := sim.desk_try_mark_north_notch(&st, 1700000000)
    testing.expect(t, ok_aligned)
    testing.expect(t, st.north_notch_marked)

    // Fast-forward is strictly isolated to rehearsals (rejected in Live mode).
    st.mode = .Live
    testing.expect(t, !sim.desk_set_speed(&st, 20.0))
}
