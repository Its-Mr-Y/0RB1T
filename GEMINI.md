# 0RB1T (`0RB1T.MR-Y.DEV`) · Developer Architecture

## Creative Direction

**0RB1T** is an open-ended, persistent Real Solar System orbital simulator operated through a restricted-access aerospace workstation (Precision Orbital Systems). Thousands of objects across 9 categories are physically simulated whether anyone is watching or not. Stories emerge strictly from simulation physics and agency decisions — overnight collisions spawning 340+ debris fragments, platinum-rich asteroid discoveries, gravitational encounter perturbations, shared player relays lowering mission costs, and multi-month interplanetary arrivals.

**Zero mandatory storyline. Zero main character. No predetermined ending. The universe is the protagonist.**

## Code Map

| Path | Responsibility |
| --- | --- |
| `src/sim/solar_system.odin` | 3D elliptical/hyperbolic Keplerian propagator, `state_to_kepler`, Solar System hierarchy, Hohmann transfers, Tsiolkovsky delta-v, speed-of-light delay. |
| `src/sim/universe.odin` | Deterministic 1,540+ object seeder across all 9 classes, fog-of-knowledge (`UNID-xxxx`), and all 9 object interaction verbs. |
| `src/sim/emergent.odin` | Overnight Kessler collision fragmentation (+340 debris), planetary SOI gravity perturbations, multi-month transfers, and autonomous flight rules. |
| `src/sim/agency.odin` | Agency treasury, personnel, contracts, modular spacecraft assembly, science brokerage, and shared public player relays. |
| `src/sim/catalog_dossiers.odin` | 200 embedded aerospace dossiers (derelicts, `UNID` tracks, small bodies, satellites, stations, spectra, contracts, rival agencies). |
| `src/sim/sqlite.odin`, `station_store.odin`, `universe_store.odin`, `http_host.odin` | Cross-platform dynamic SQLite3 WAL persistence, idempotent HTTP/1.1 host, online backup, and isolated restore. |
| `src/sim/orbit.odin`, `geometry.odin`, `maneuver.odin`, `shared_sky.odin`, `save.odin`, `journal.odin`, `clock.odin` | Core pass forecast/observe rules, line-of-sight occultation, independent sunlight, bounded trims, local `v1`/`v2` saves, and mission clock. |
| `src/main.odin` | `0rb1t` CLI (`sim`, `preview`, `rehearse`, `launch`, `plan`, `status`, `journal`, `geometry`, `maneuver`, `serve`, `backup`, `restore`, `remote`). |
| `desk/main.odin`, `desk/apps.odin`, `desk/draw.odin` | Native Odin + SDL3 9-application workstation (`TRACK`, `CATLOG`, `FLIGHT`, `TRAJECT`, `SPECTRA`, `LAUNCH`, `NETWORK`, `AGENCY`, `ARCHIVE`). |

## Verification Commands

    odin test src -out:tests.exe
    odin build src -out:0rb1t.exe
    .\build_desk.bat
    odin check src -target:linux_amd64
    odin check desk -target:linux_amd64
    .\0rb1t-desk.exe --snapshot-all snapshots
