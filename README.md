# 0RB1T `v10` (`0RB1T.MR-Y.DEV`)

**A persistent Real Solar System orbital simulator, in-workstation Orbit Lab console, and space-agency workstation powered by one unified Odin WebAssembly core.**

You have acquired access to a restricted-access Precision Orbital Systems tracking network spanning the Solar System. Over 1,540 artificial satellites, asteroids, comets, debris clouds, derelict spacecraft, space stations, natural moons, unidentified tracks, and other agencies' probes move under continuous 3D Keplerian physics — whether anyone is watching or not.

**Everything takes real time. Everything continues while you're offline. Zero mandatory storyline. Zero main character. No predetermined ending. The universe is the protagonist.**

## The 10-Module Workstation Suite (Unified Odin/WASM + Canvas 3D)

| App | Purpose |
| --- | --- |
| `TRACK` | Interactive 3D orbital viewport, live RF/eclipse/J2 Target Inspector, and Real-World Sky layer (ISS, Tiangong, Hubble, JWST L2, NASA/JPL NEOs) |
| `LAB` | **Orbit Lab** — zero-cost in-workstation physics console to dry-run agency blueprints or real CelesTrak/NASA targets against J2 precession, geomagnetic drag, eclipse batteries, radiation belts, and Sutton-Graves aerocapture |
| `CATLOG` | Searchable celestial database across all 1,540+ tracks, fog-of-knowledge (`UNID-xxxx`), and curated field dossiers |
| `FLIGHT` | Owned spacecraft fleet command, safe-mode reboot, relay toggles, ISRU refueling, mining shuttles, and speed-of-light command queue |
| `TRAJECT` | 3D Lambert porkchop transfers, Hohmann burns, Earth→Mars→Jupiter gravity-assist slingshots, and aerocapture corridors |
| `SPECTRA` | Spectral reflectance analyzer and calibrated Level-4 science package brokerage |
| `LAUNCH` | Modular spacecraft assembly, live SVG blueprint schematic, Tsiolkovsky delta-v budgeting, First-Launch Grant, and direct Orbit Lab handoff |
| `NETWORK` | Ground tracking dishes, live Earth-to-planet speed-of-light delay matrix, public relays, and Shared Persistent Sky uplink |
| `AGENCY` | Treasury & daily cashflow, contract board, orbital station upgrades (solar arrays & ore refineries), and specialist personnel |
| `ARCHIVE` | Forensic universe event ledger (shift vs. pre-shift warmup) and portable JSON save export/import |

Also includes a one-click zero-tab **`MISSION CTRL`** 3-column cockpit and the **ORBI** 5-step flight-director companion.

## Architecture (`v6` WASM Unification)

Every platform — **Web (`0rb1t.mr-y.dev`)**, **Local Desktop (`0rb1t desk`)**, **Android WebView (`0RB1T.apk`)**, **OpenGame**, and the **Proxmox Shared Sky host (`0rb1t serve`)** — runs **one single pure-Odin orbital simulation (`src/sim/`)**:

- `src/sim/` — Zero-OS pure Odin orbital mechanics, 3D Lambert solver, J2/drag/radiation/aerocapture, Real-World Sky propagator, agency economy, and unified `Session` dispatcher (compiles identically to native x64 AND `js_wasm32`).
- `src/wasm/` — Zero-dependency `0rb1t-core.wasm` exposing zero-copy `Float64Array` linear-memory frame buffers (<0.5 ms/frame for 1,600+ objects) and JSON command dispatch.
- `src/host/` — Native SQLite3 WAL persistence, accounts/cloud saves, Shared Sky HTTP/1.1 API, live `/api/v1/realsky` feed, and static web/WASM host.
- `web/terminal/` — Clean, zero-bundler ES modules (`app.js`, `src/*.js`, `src/views/*.js`) for UI and Canvas 2D software 3D projection — zero duplicated physics math.

## Build & Run

Tested on Linux and Windows with Odin `dev-2026-12` + `lld` (`wasm-ld`). Zero external runtime dependencies beyond OS-provided SQLite (`libsqlite3.so.0` / `winsqlite3.dll`).

    # 1. Compile the authoritative Odin WASM core
    ./tools/build-wasm.sh            # (or .\tools\build-wasm.ps1 on Windows)

    # 2. Run the native Odin test suite (strict zero-leak memory tracking)
    odin test src -out:tests

    # 3. Build unified CLI + Desktop Launcher + Shared Sky server
    odin build src -o:speed -out:0rb1t

    # 4. Launch the desktop workstation (starts local Odin host + opens app-mode window)
    ./0rb1t desk

    # 5. Or run headless Shared Sky + web server / CLI utilities
    ./0rb1t sim 1 2026
    ./0rb1t serve 0rb1t.db 8085 --bind 127.0.0.1 --web web

## Versioning (`v1` → `v2` → `v3` ...)

0RB1T uses a monotonic integer version scheme tracked in [`VERSION`](VERSION). Run `node tools/bump-version.mjs` to advance the version source and Odin, Web, PWA Service Worker, OpenGame, and Android version inputs. This does not build an Android package: run the appropriate Android build script separately (`tools/app-local.sh` or `tools/app-linux.sh`). Rebuild `web/terminal/0rb1t-core.wasm` separately as well.

## Development

[Roadmap](ROADMAP.md) | [Developer Architecture](GEMINI.md) | **https://0rb1t.mr-y.dev**

Planetary equirectangular maps derived from NASA/JPL/USGS datasets via [Solar System Scope](https://www.solarsystemscope.com/textures/) (CC BY 4.0) — see `web/terminal/assets/planets/ATTRIBUTION.txt`.

Flight hardware by **Precision Orbital Systems**. No user-serviceable parts in orbit.
