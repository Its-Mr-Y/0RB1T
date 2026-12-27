# Telemetry

**A persistent Solar System orbital simulator and space-agency workstation written in Odin.**

You operate a suspiciously obtained, restricted-access aerospace terminal connected to an orbital tracking network spanning the Solar System. Thousands of artificial satellites, asteroids, comets, debris clouds, derelict spacecraft, space stations, moons, unidentified tracks, and other agencies' probes move under continuous Keplerian physics — whether anyone is watching or not.

**Everything takes real time. Everything continues while you're offline. Zero mandatory storyline. The universe is the protagonist.**

## The 9-Application Workstation Suite

| App | Purpose |
| --- | --- |
| `TRACK` | Live Solar System & planetary orbital visualization |
| `CATLOG` | Searchable celestial object database (`UNID` discovery & classification) |
| `FLIGHT` | Spacecraft command, light-time telemetry & autonomous flight rules |
| `TRAJECT` | Orbital maneuver & interplanetary transfer planning |
| `SPECTRA` | Signal decoding, spectral classes & material assay analysis |
| `LAUNCH` | Modular spacecraft assembly, delta-v budgeting & deployment |
| `NETWORK` | Ground stations, light-time coverage & shared player relays |
| `AGENCY` | Budgets, government/commercial contracts, personnel & stations |
| `ARCHIVE` | Historical observations, first-discovery credits & overnight event log |

## Build & Run

Tested on Windows with Odin `dev-2026-12` (cross-typechecked for `linux_amd64`). Zero external runtime dependencies beyond Odin's bundled `SDL3.dll` (for the workstation) and OS-provided SQLite (`winsqlite3.dll` / `libsqlite3.so.0`).

    odin test src -out:tests.exe
    odin build src -out:telemetry.exe
    .\build_desk.bat
    .\telemetry-desk.exe

## CLI & Persistent Host

    .\telemetry.exe preview camera 87
    .\telemetry.exe geometry 0 102
    .\telemetry.exe maneuver 20
    .\telemetry.exe serve station.db 8080

## Development

[Roadmap](ROADMAP.md) | [Developer Architecture](GEMINI.md)

Flight hardware by **Precision Orbital Systems**. No user-serviceable parts in orbit.
