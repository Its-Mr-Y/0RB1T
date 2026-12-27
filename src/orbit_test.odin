package telemetry

import "core:math"
import "core:strings"
import "core:testing"

@(test)
contact_edges :: proc(t: ^testing.T) {
    testing.expect(t, observe(.Camera, 87, 89).phase == .Transit)
    testing.expect(t, observe(.Camera, 87, 344).phase == .Delivered)
    testing.expect(t, observe(.Camera, 88, 344).phase == .Missed)
    testing.expect(t, observe(.Burst, 60, 344).phase == .Reserve)
    testing.expect(t, observe(.Camera, 60, 59).phase == .Waiting)
    testing.expect(t, observe(.Camera, 60, 64).phase == .Armed)
}

@(test)
delayed_knowledge :: proc(t: ^testing.T) {
    for second in 90..<332 {
        p := observe(.Camera, 60, second)
        testing.expect(t, p.charge == 68 && p.received == 0)
        testing.expect(t, p.phase == (second < 330 ? Phase.Blackout : Phase.Contact))
    }
    testing.expect(t, observe(.Radio, 60, 332).charge == 56)
    testing.expect(t, observe(.Radio, 60, 336).phase == .Delivered)
    testing.expect(t, observe(.Camera, 60, 343).received == 11)
    testing.expect(t, observe(.Camera, 60, 344).charge == 36)
}

@(test)
overnight :: proc(t: ^testing.T) {
    x,y := position(period())
    testing.expect(t, math.abs(x-1840) < 0.001 && math.abs(y) < 0.001)
    testing.expect(t, flight(.Camera, 343).reports == 0)
    testing.expect(t, flight(.Camera, 344).reports == 1)
    next := int(math.ceil(period()))
    testing.expect(t, flight(.Camera, next-1).orbit == 1)
    testing.expect(t, flight(.Camera, next).elapsed == 0)
    testing.expect(t, flight(.Camera, next+336).reports == 2)
    f := flight(.Radio, 8*3600)
    testing.expect(t, f.orbit == 5 && f.reports == 5 && f.sensor == .Radio)
}

@(test)
forecast_edges :: proc(t: ^testing.T) {
    Case :: struct {
        sensor:           Instrument,
        sent:             int,
        result:           Order_Result,
        arrival:          int,
        ack:              int,
        ack_pending:      bool,
        projected_charge: int,
        would_leave:      int,
        reserve_deficit:  int,
        header:           int,
        complete:         int,
        size:             int,
    }
    cases := []Case{
        {.Camera, 0,   .Viable,  2,   4,  false, 36, 36, 0, 332, 344, 12},
        {.Camera, 60,  .Viable,  62,  64, false, 36, 36, 0, 332, 344, 12},
        {.Radio,  60,  .Viable,  62,  64, false, 56, 56, 0, 332, 336, 4},
        {.Camera, 85,  .Viable,  87,  89, false, 36, 36, 0, 332, 344, 12},
        {.Camera, 86,  .Viable,  88,  0,  true,  36, 36, 0, 332, 344, 12},
        {.Camera, 87,  .Viable,  89,  0,  true,  36, 36, 0, 332, 344, 12},
        {.Radio,  87,  .Viable,  89,  0,  true,  56, 56, 0, 332, 336, 4},
        {.Camera, 88,  .Missed,  90,  0,  false, 68, 36, 0, 0,   0,   0},
        {.Radio,  88,  .Missed,  90,  0,  false, 68, 56, 0, 0,   0,   0},
        {.Camera, 100, .Missed,  102, 0,  false, 68, 36, 0, 0,   0,   0},
        {.Burst,  60,  .Reserve, 0,   0,  false, 68, 14, 6, 0,   0,   0},
        {.Burst,  88,  .Reserve, 0,   0,  false, 68, 14, 6, 0,   0,   0},
        {.Burst,  100, .Reserve, 0,   0,  false, 68, 14, 6, 0,   0,   0},
    }
    for c in cases {
        f := forecast(c.sensor, c.sent)
        testing.expect_value(t, f.result, c.result)
        testing.expect_value(t, f.arrival, c.arrival)
        testing.expect_value(t, f.ack, c.ack)
        testing.expect_value(t, f.ack_pending, c.ack_pending)
        testing.expect_value(t, f.projected_charge, c.projected_charge)
        testing.expect_value(t, f.would_leave, c.would_leave)
        testing.expect_value(t, f.reserve_deficit, c.reserve_deficit)
        testing.expect_value(t, f.latest_send, LATEST_SEND)
        testing.expect_value(t, f.header, c.header)
        testing.expect_value(t, f.complete, c.complete)
        testing.expect_value(t, f.size, c.size)
    }
}

@(test)
forecast_matches_observe :: proc(t: ^testing.T) {
    for sensor in Instrument {
        for sent in 0..=MAX_SEND {
            f := forecast(sensor, sent)
            obs := observe(sensor, sent, 360)
            testing.expect_value(t, f.projected_charge, obs.charge)
            switch f.result {
            case .Viable:
                testing.expect_value(t, obs.phase, Phase.Delivered)
                testing.expect_value(t, f.complete, obs.complete)
                testing.expect_value(t, f.size, obs.size)
                testing.expect_value(t, observe(sensor, sent, f.header - 1).phase, Phase.Contact)
                testing.expect_value(t, observe(sensor, sent, f.header).phase, Phase.Receiving)
                testing.expect_value(t, observe(sensor, sent, f.complete - 1).phase, Phase.Receiving)
                testing.expect_value(t, observe(sensor, sent, f.complete).phase, Phase.Delivered)
                if f.ack_pending {
                    testing.expect_value(t, f.ack, 0)
                    for second in sent..<BLACKOUT_START {
                        testing.expect_value(t, observe(sensor, sent, second).phase, Phase.Transit)
                    }
                    testing.expect_value(t, observe(sensor, sent, BLACKOUT_START).phase, Phase.Blackout)
                } else {
                    testing.expect_value(t, f.ack, sent + ACK_DELAY)
                    testing.expect(t, f.ack < BLACKOUT_START)
                    testing.expect_value(t, observe(sensor, sent, f.ack - 1).phase, Phase.Transit)
                    testing.expect_value(t, observe(sensor, sent, f.ack).phase, Phase.Armed)
                }
            case .Missed:
                testing.expect_value(t, obs.phase, Phase.Missed)
                testing.expect_value(t, obs.received, 0)
                testing.expect_value(t, f.complete, 0)
                testing.expect_value(t, f.ack, 0)
                testing.expect(t, !f.ack_pending)
            case .Reserve:
                testing.expect_value(t, obs.phase, Phase.Reserve)
                testing.expect_value(t, obs.received, 0)
                testing.expect_value(t, f.complete, 0)
                testing.expect_value(t, f.ack, 0)
                testing.expect(t, !f.ack_pending)
            }
        }
    }
}

@(test)
forecast_text_preserves_knowledge :: proc(t: ^testing.T) {
    forbidden := []string{
        "FRAME 43",
        "North Notch",
        "CHANNEL 7",
        "17 seconds",
        "17-second",
        "Capture confirmed",
        "Last confirmed",
        "ARCHIVE",
        "ATLAS",
        "transmitter",
        "bright return",
        "glint",
        "beacon",
    }
    for sensor in Instrument {
        for sent in 0..=MAX_SEND {
            text := format_forecast(forecast(sensor, sent))
            defer delete(text)
            testing.expect(t, strings.contains(text, "PREVIEW"))
            testing.expect(t, strings.contains(text, "Projected"))
            for spoiler in forbidden {
                testing.expect(t, !strings.contains(text, spoiler))
            }
        }
    }

    ack85 := format_forecast(forecast(.Camera, 85))
    defer delete(ack85)
    testing.expect(t, strings.contains(ack85, "Uplink arrives 87 s."))
    testing.expect(t, strings.contains(ack85, "Expected acknowledgment 89 s."))

    ack86 := format_forecast(forecast(.Camera, 86))
    defer delete(ack86)
    testing.expect(t, strings.contains(ack86, "Uplink arrives 88 s."))
    testing.expect(t, strings.contains(ack86, "pending until reacquisition"))
    testing.expect(t, !strings.contains(ack86, "90 s"))

    radio87 := format_forecast(forecast(.Radio, 87))
    defer delete(radio87)
    testing.expect(t, strings.contains(radio87, "Uplink arrives 89 s."))
    testing.expect(t, strings.contains(radio87, "Acknowledgment held through blackout"))
    testing.expect(t, strings.contains(radio87, "Projected 56 Wh"))
    testing.expect(t, strings.contains(radio87, "header 332 s, complete 336 s"))

    miss88 := format_forecast(forecast(.Camera, 88))
    defer delete(miss88)
    testing.expect(t, strings.contains(miss88, "Arrival 90 s misses contact."))
    testing.expect(t, strings.contains(miss88, "Latest valid send 87 s."))
    testing.expect(t, strings.contains(miss88, "no charge spent"))
    testing.expect(t, strings.contains(miss88, "No download promised."))

    burst60 := format_forecast(forecast(.Burst, 60))
    defer delete(burst60)
    testing.expect(t, strings.contains(burst60, "Would leave 14 Wh, 6 Wh below"))
    testing.expect(t, strings.contains(burst60, "Refuse before sending."))
    testing.expect(t, strings.contains(burst60, "no charge spent"))

    burst88 := format_forecast(forecast(.Burst, 88))
    defer delete(burst88)
    testing.expect(t, strings.contains(burst88, "Would leave 14 Wh, 6 Wh below"))
    testing.expect(t, strings.contains(burst88, "Refuse before sending."))
    testing.expect(t, !strings.contains(burst88, "misses contact"))
}
