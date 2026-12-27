package telemetry

import "sim"

Instrument     :: sim.Instrument
Phase          :: sim.Phase
Order_Result   :: sim.Order_Result
Pass           :: sim.Pass
Forecast       :: sim.Forecast
Orbit_Override :: sim.Orbit_Override
Orbit_Order    :: sim.Orbit_Order
Flight         :: sim.Flight
Flight_Summary :: sim.Flight_Summary

INITIAL_CHARGE :: sim.INITIAL_CHARGE
RESERVE_CHARGE :: sim.RESERVE_CHARGE
UPLINK_DELAY   :: sim.UPLINK_DELAY
ACK_DELAY      :: sim.ACK_DELAY
BLACKOUT_START :: sim.BLACKOUT_START
CAPTURE_TIME   :: sim.CAPTURE_TIME
BLACKOUT_END   :: sim.BLACKOUT_END
HEADER_TIME    :: sim.HEADER_TIME
LATEST_SEND    :: sim.LATEST_SEND
MAX_SEND       :: sim.MAX_SEND

instrument_cost :: sim.instrument_cost
instrument_size :: sim.instrument_size
order_result    :: sim.order_result
period          :: sim.period
position        :: sim.position
orbit_start     :: sim.orbit_start
orbit_at_age    :: sim.orbit_at_age
scheduled_order :: sim.scheduled_order
forecast        :: sim.forecast
observe         :: sim.observe
evaluate_flight :: sim.evaluate_flight
flight          :: sim.flight
