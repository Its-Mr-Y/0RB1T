# 0RB1T `v5` (`0RB1T.MR-Y.DEV`)

**A persistent Solar System orbital simulator and space-agency workstation written in Odin & WebGL.**

You have acquired access to a restricted-access Precision Orbital Systems tracking network spanning the Solar System. Thousands of artificial satellites, asteroids, comets, debris clouds, derelict spacecraft, space stations, natural moons, unidentified tracks, and other agencies' probes move under continuous 3D Keplerian physics — whether anyone is watching or not.

**Everything takes real time. Everything continues while you're offline. Zero mandatory storyline. Zero main character. No predetermined ending. The universe is the protagonist.**

## The 9-Application Workstation Suite (`0rb1t-desk`)

| App | Purpose |
| --- | --- |
| `TRACK` | Live Solar System & planetary orbital visualization (1,540–1,880+ plotted objects) |
| `CATLOG` | Searchable celestial object database (`UNID` fog-of-knowledge & field dossiers) |
| `FLIGHT` | Spacecraft fleet command, light-time telemetry & autonomous flight rules |
| `TRAJECT` | Hohmann / patched-conic maneuver & interplanetary transfer planning |
| `SPECTRA` | Optical/RF signal decoding, spectral classes & platinum/volatile assay analysis |
| `LAUNCH` | Modular spacecraft assembly, Tsiolkovsky delta-v budgeting & deployment |
| `NETWORK` | Ground stations, speed-of-light latency table & shared player relays |
| `AGENCY` | Budgets, government/commercial contracts, personnel & orbital station construction |
| `ARCHIVE` | Historical observations, discovery credits & unscripted overnight event feed |

## All 9 Physically Simulated Object Classes

| Object | Operations |
| --- | --- |
| Artificial satellites | Track, identify, intercept, service |
| Asteroids | Discover, survey, mine, redirect |
| Comets | Predict encounters, collect samples |
| Space debris | Catalogue, salvage, avoid collisions |
| Derelict spacecraft | Investigate, recover, repurpose |
| Space stations | Construct, supply, expand |
| Unidentified objects | Observe, calculate trajectories, classify |
| Other players' probes | Track, communicate, cooperate |
| Natural moons | Map, explore, establish infrastructure |

## Build & Run

Tested on Windows with Odin `dev-2026-12` (cross-typechecked for `linux_amd64`). Zero external runtime dependencies beyond Odin's bundled `SDL3.dll` (for the workstation) and OS-provided SQLite (`winsqlite3.dll` / `libsqlite3.so.0`).

    odin test src -out:tests.exe
    odin build src -out:0rb1t.exe
    .\build_desk.bat
    .\0rb1t-desk.exe

## CLI & Persistent Host

    .\0rb1t.exe sim 1 2026
    .\0rb1t.exe preview camera 87
    .\0rb1t.exe geometry 0 102
    .\0rb1t.exe maneuver 20
    .\0rb1t.exe serve 0rb1t.db 8085 --bind 127.0.0.1

## Shared Sky, Real-World Sky & Desktop/Mobile Parity (`v5`)

0RB1T `v5` introduces three flagship pillars across Web (`0rb1t.mr-y.dev`), Native Desktop (`0rb1t-desk`), Android (`0RB1T.apk`), and OpenGame:
- **Shared Persistent Solar System ("Shared Sky")**: 1-click live 1:1 multiplayer universe backed by native Odin `0rb1t serve` + SQLite WAL with atomic `"FIRST OBSERVED BY @CALLSIGN"` discovery credits, real cross-agency public relay tolls, visible rival fleets in 3D, agency leaderboard, and live activity ticker.
- **Real-World Sky Layer**: Toggle live CelesTrak GP spacecraft (ISS, Tiangong, Hubble, science/weather/GPS/GEO), JWST at Sun–Earth L2, and NASA/JPL Near-Earth Objects (Apophis, Bennu, Ryugu, Eros, Psyche, Halley, plus upcoming close approaches) right alongside your agency fleet, with a verified baked baseline for 100% offline play.
- **Native Desktop (`0rb1t-desk`) & Mobile (`0RB1T.apk`) Parity**: Style 04 Dark / Light / Paper themes + custom accent colors, Zero-Tab `MISSION CTRL` cockpit, ORBI animated 5-step companion, Proxmox cloud save sync, Shared Sky, and Real-World Sky across desktop and Android.

## Versioning (`v1` → `v2` → `v3` ...)

0RB1T uses a monotonic integer version scheme — `v1`, `v2`, `v3`, ... ad infinitum — tracked in [`VERSION`](VERSION). Run `node tools/bump-version.mjs` to advance all web, OpenGame, service-worker, Android, and Odin build surfaces to the next integer release.

## Development

[Roadmap](ROADMAP.md) | [Developer Architecture](GEMINI.md) | **https://0rb1t.mr-y.dev**

Flight hardware by **Precision Orbital Systems**. No user-serviceable parts in orbit.
