# Telemetry

A persistent orbital simulator in Odin. You run a listening station on Lumen. Your probe, Wren-01, is about to disappear behind the moon Vesper. The survey archive is missing frame 43.

**Recover the photograph or listen for a repeating pulse.** The instrument can work behind the moon. Your orders have to arrive before contact closes.

## Play the first pass

Early command-line prototype, tested on Windows with Odin dev-2026-12. No account or server required. Install Odin with its platform build tools, then open Play.cmd on Windows or build manually.

    odin build src -out:telemetry.exe
    .\telemetry.exe preview camera 87
    .\telemetry.exe preview radio 60
    .\telemetry.exe preview camera 88
    .\telemetry.exe preview burst 60
    .\telemetry.exe rehearse camera 60
    .\telemetry.exe rehearse radio 87
    .\telemetry.exe rehearse camera 88
    .\telemetry.exe rehearse burst 60

Previews check uplink timing, energy reserve and expected return before you commit, without disclosing any observation or touching `wren.flight`. Rehearsals run instantly and never change a live flight. Add a stop second to inspect station knowledge midway, for example, `telemetry rehearse camera 60 180`.

| Flight rule | Value |
| --- | --- |
| Radio blackout | From 90 s up to 330 s |
| Uplink | 2 seconds, arrival must precede blackout |
| Acquisition | 180 s, one instrument per orbit |
| Energy | 68 Wh available, 20 Wh protected |
| Camera / radio / burst | 32 / 12 / 54 Wh |
| Return | Header at 332 s, then 1 MiB/s |

## Leave a probe in orbit

    .\telemetry.exe launch camera
    .\telemetry.exe plan radio 60
    .\telemetry.exe status
    .\telemetry.exe journal

Close the console. Run `status` or `journal` from the same folder after six minutes, then again after about two hours and five minutes (or pass `--at UNIX` / `TELEMETRY_CLOCK=UNIX` for deterministic replay). Wren alternates camera and radio automatically unless you save a next-orbit override with `telemetry plan`, which upgrades `wren.flight` atomically from `v1` to `v2` while preserving `wren.flight.v1.bak`. Each completed observation gets a stable ID in the durable flight journal and never duplicates across restarts. A second launch will refuse to overwrite wren.flight. Use a separate working directory for another flight.

This version stores the launch epoch and first instrument locally. Each report reconstructs the flight from the system clock. No background process runs. The circular orbit uses a radius of 1,840 km and a gravitational parameter of 4,900 km^3/s^2. Contact times, image, pulse and restored energy budget are scripted per pass. The archive summarizes the first pair of observations. Changing the system clock changes the report.

## Flight Desk (SDL3)

Build and launch the native Odin + SDL3 graphical flight desk (uses the same orbital rules, forecasts and save file as the CLI, keeps fast-forward isolated to rehearsals, and works without sound or color):

    .\build_desk.bat
    .\telemetry-desk.exe

## Persistent Station Host (SQLite + HTTP)

Run a single-writer SQLite + HTTP/1.1 host (loads `winsqlite3.dll` on Windows or `libsqlite3.so.0` on Linux via `core:dynlib`), poll knowledge-filtered snapshots and event cursors, or run an online backup and isolated restore:

    .\telemetry.exe serve station.db 8080
    .\telemetry.exe remote 127.0.0.1:8080 create lumen-1 camera
    .\telemetry.exe remote 127.0.0.1:8080 plan lumen-1 req-001 2 radio 60
    .\telemetry.exe remote 127.0.0.1:8080 snapshot lumen-1
    .\telemetry.exe remote 127.0.0.1:8080 events lumen-1 0
    .\telemetry.exe backup station.db station.bak.db
    .\telemetry.exe restore station.bak.db station_restored.db
    .\telemetry.exe geometry 0 102
    .\telemetry.exe maneuver 20

## Development

[Roadmap](ROADMAP.md) | [Gemini handoff and first task](GEMINI.md)

    odin test src

On Linux try **odin build src -out:telemetry** and **./telemetry**. Linux builds have yet to be verified.

- **Now**: read-only order previews, terminal rehearsal, local flight, delayed observations and a two-instrument clue.
- **Next**: editable pass plans, durable event history and a graphical flight desk with separate predicted and observed positions.
- **Later**: geometric contact windows, solar power, shared relay slots and cooperative observations.

Flight hardware by **Precision Orbital Systems**. No user-serviceable parts in orbit.
