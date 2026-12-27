package telemetry

import "core:testing"
import "core:math"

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
