# 0RB1T (`0RB1T.MR-Y.DEV`) · Developer Architecture

## Creative Direction

**0RB1T** is an open-ended, persistent Real Solar System orbital simulator operated through a restricted-access aerospace workstation (Precision Orbital Systems). Thousands of objects across 9 categories are physically simulated whether anyone is watching or not. Stories emerge strictly from simulation physics and agency decisions — overnight collisions spawning 340+ debris fragments, platinum-rich asteroid discoveries, gravitational encounter perturbations, shared player relays lowering mission costs, earned deep-space fleets beyond Earth/Luna, and dry-run engineering inside the in-workstation **Orbit Lab (`LAB`)** console.

**Zero mandatory storyline. Zero main character. No predetermined ending. The universe is the protagonist.**

## Code Map (`v6` Unified Pure-Odin WASM Architecture)

| Path | Responsibility |
| --- | --- |
| `src/sim/solar_system.odin` | 3D elliptical/hyperbolic Keplerian propagator, `state_to_kepler`, Solar System hierarchy, Hohmann transfers, Tsiolkovsky delta-v, speed-of-light delay. |
| `src/sim/phys_*.odin` | Real orbital perturbations: J2 oblateness & exponential drag (`phys_j2_drag.odin`), 3D Lambert porkchop & slingshot (`phys_lambert.odin`), Sutton-Graves aerocapture (`phys_aerobrake.odin`), planetary eclipse & thermal (`phys_power_thermal.odin`), Van Allen/Jovian radiation & cryo boil-off (`phys_radiation_cryo.odin`), RF link budget & occultation (`phys_rf_links.odin`), optical/radar visibility & triangulation (`phys_visibility.odin`), spin/detumble (`phys_spin_isru.odin`), clock policies (`phys_clock_policy.odin`), and Real-World Sky propagator (`phys_realsky.odin`). |
| `src/sim/universe.odin`, `emergent.odin`, `agency.odin` | Deterministic 1,540+ object seeder across all 9 classes, fog-of-knowledge (`UNID-xxxx`), Kessler collisions, planetary SOI gravity perturbations, interplanetary transfers, contracts, modular spacecraft, and shared public relays. |
| `src/sim/session.odin`, `session_json.odin`, `catalog_dossiers.odin`, `json_util.odin` | Pure zero-OS unified workstation `Session` (timed operations, earned Earth/Luna vs. deep-space dispatch, calibrated science brokerage, ORBI 5-step progress, `session_lab_simulate` dry-run workbench, curated dossiers, and single JSON command dispatcher). |
| `src/wasm/main.odin` | Zero-dependency `js_wasm32` bridge compiling `src/sim/` to `web/terminal/0rb1t-core.wasm` (~707 KB, only 2 `odin_env` imports) with zero-copy `Float64Array` frame buffers. |
| `src/host/` | Native OS layer (`sqlite.odin`, `clock.odin`, `store.odin`, `realsky_io.odin`, `account_store.odin`, `universe_store.odin`, `http_host.odin`) for SQLite3 WAL persistence, online backup/restore, accounts, Shared Sky API, and static web/WASM serving. |
| `src/main.odin` | Unified `0rb1t` CLI (`version`, `sim`, `desk`, `serve`, `backup`, `restore`). `0rb1t desk` starts the local Odin server and opens the workstation in app-mode window. |
| `web/terminal/app.js`, `web/terminal/src/` | Zero-bundler ES module UI (`wasm_core.js`, `viewport3d.js`, `format.js`, `companion.js`, `account.js`, `shared_sky.js`, `modals.js`, and 11 focused `views/*.js` modules including `lab.js`). Zero duplicated physics math in JavaScript. |

## Verification Commands

    odin check src/sim -target:js_wasm32 -no-entry-point
    ./tools/build-wasm.sh
    odin test src -out:tests
    odin build src -o:speed -out:0rb1t
    find web/terminal -name '*.js' -print0 | xargs -0 -n1 node --check
    node tools/sync-opengame.mjs
    bash tools/web-manifest.sh web/terminal dev 1 > /dev/null
