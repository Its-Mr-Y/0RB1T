# 0RB1T Roadmap (`0RB1T.MR-Y.DEV`)

**You have acquired access to the world's most comprehensive orbital tracking network.** Thousands of objects orbit the Solar System in real time whether anyone is watching or not. You run your own space agency through a restricted-access aerospace workstation.

**Zero mandatory storyline. Zero main character. No predetermined ending. The universe is the protagonist.**

[Overview & Quick Start](README.md) · [Developer Architecture](GEMINI.md)

## Design Pillars

- **Kerbal Space Program** — real 3D Keplerian orbital mechanics, Tsiolkovsky delta-v budgets, patched-conic transfers, and modular spacecraft engineering.
- **EVE Online** — persistent shared orbital economy, public player relays, stations, mining, contracts, and cooperative infrastructure.
- **Aurora 4X** — deep tracking, spectroscopy, autonomous flight rules, and unscripted simulation depth.
- **SpaceEngine** — Solar System scale across Earth/Moon, Mars, Main Asteroid Belt, Jupiter, Saturn, outer giants, and comets.
- **Uplink** — immersive, wonderfully outdated, restricted-access 9-app workstation suite (`TRACK`, `CATLOG`, `FLIGHT`, `TRAJECT`, `SPECTRA`, `LAUNCH`, `NETWORK`, `AGENCY`, `ARCHIVE`).
- **OSRS** — long-term persistent progression and real-time offline advancement.

## Foundation Complete

- [x] **T01–T03 / v0.1 core**: Pure Odin orbital math, read-only order previews, versioned atomic saves (`v1`→`v2` with rollback), idempotent observation journal, and separated mission clock.
- [x] **v0.2–v0.4 core**: Native Odin + SDL3 rendering pipeline, authoritative SQLite WAL + HTTP/1.1 persistent host with idempotent `request_key`s, online backup/restore, analytical line-of-sight occultation, independent sunlight/battery modeling, bounded maneuvers, and exclusive relay booking.

## Phase 1 · Always-Running Solar System Engine

- [x] Full 3D Keplerian propagator (`a, e, i, Ω, ω, M0, epoch`) with elliptical/hyperbolic solvers and state-vector conversion (`state_to_kepler`) for the real Solar System (Sun, planets, moons, belts, comets).
- [x] Seed **1,540+ physically simulated objects** across all **9 object classes** with every interaction verb (`track`, `identify`, `service`, `discover`, `survey`, `mine`, `redirect`, `predict_encounter`, `collect_sample`, `catalogue`, `salvage`, `investigate`, `repurpose`, `construct`, `supply`, `expand`, `observe`, `classify`, `communicate`, `cooperate`, `map`, `explore`, `establish_infrastructure`).
- [x] **Fog-of-knowledge observation ledger**: universe truth vs. per-agency tracked catalog (`UNID-xxxx` until observed, orbit-determined, and classified; light-time delay preserved everywhere).

## Phase 2 · Emergent Unscripted Universe Events

- [x] **Conjunction & Kessler fragmentation engine**: detects close approaches and collisions overnight, spawning 340+ newly tracked debris fragments with physically derived Keplerian orbits.
- [x] **Gravitational encounter perturbations**: detects planetary SOI flybys (Earth, Mars, Jupiter) that deflect asteroids/comets onto new permanent orbits.
- [x] **Multi-month interplanetary transfers & autonomous flight rules**: spacecraft travel continuously while offline (e.g., 90-day transit to Jupiter) and execute onboard autonomous triggers on arrival.
- [x] **Unscripted Overnight Event Feed**: generated purely from simulation events (collisions, platinum discoveries, relay savings, trajectory perturbations, arrivals).

## Phase 3 · Agency Economy, Engineering & Shared Relays

- [x] **Space agency core (`AGENCY`)**: starting budget, ground stations, personnel hiring, daily burn, discovery bonuses, government/commercial contracts, and scientific observation sales.
- [x] **Modular spacecraft assembly (`LAUNCH`)**: buses, propulsion, propellant, instruments, launch vehicles, and Tsiolkovsky delta-v budgets.
- [x] **Orbital transfer planner (`TRAJECT`)**: Hohmann/patched-conic transfers, arrival dates, fuel margins, and bounded avoidance trims.
- [x] **Signal & material spectroscopy (`SPECTRA`)**: spectral classes, composition assays (platinum-group, water ice, iron/nickel, rare earths), derelict transponders, and `UNID` classification.
- [x] **Communications & shared infrastructure (`NETWORK`)**: live speed-of-light latency, orbital stations, mining, and cross-agency public relay cost discounts.

## Phase 4 · Persistent Multi-Agency Universe Host

- [x] Persist the full Solar System (1,880+ objects, agency ledgers, relays, emergent events) in SQLite WAL behind the HTTP/1.1 host with online `VACUUM INTO` backup and isolated `PRAGMA integrity_check` restore.
- [x] Verified 90-day multi-agency catch-up and SQLite restore soak test with zero duplicated events and zero memory leaks.

## Phase 5 · Restricted-Access 9-App SDL3 Workstation (`0rb1t-desk`)

- [x] Native Odin + SDL3 9-application aerospace workstation (`TRACK`, `CATLOG`, `FLIGHT`, `TRAJECT`, `SPECTRA`, `LAUNCH`, `NETWORK`, `AGENCY`, `ARCHIVE`) sharing live selected-object context, usable without color or sound, and visually verified via offscreen snapshots.
- [ ] Native Linux runtime verification (currently cross-typechecked cleanly via `odin check -target:linux_amd64`; native Linux execution test pending a Linux Odin toolchain).
- [ ] Public deployment of the live multiplayer host at `0RB1T.MR-Y.DEV`.

## Release `v2` · New-Player Accessibility, Operations Loop & Monotonic Versioning (`v1 → v2 → v3 ...`)

- [x] **Monotonic integer version system (`VERSION`)**: single source of truth advancing `v1 → v2 → v3 ...` ad infinitum across `VERSION`, Odin (`src/sim/version.odin`), Web (`web/terminal`), OpenGame (`opengame_dist`), PWA Service Worker (`0rb1t-v2`), and Android builds (`tools/app-local.sh` / `tools/app-linux.sh`), with `tools/bump-version.ps1`.
- [x] **First-contact accessibility**: removed the 1.6s auto-dismissing handover timer (explicit Audio On / Silent entry), added persistent `GUIDE` and `SYS` settings (with safe typed `RESET` confirmation), plain-language target lead cards with collapsible technical telemetry, tappable in-place aerospace glossary, `[HISTORICAL]` badges for Year-0 warmup events, visible `FOLLOW IN 3D` controls, and larger touch-friendly controls.
- [x] **Tactile orbital operations & 3D payoff**: replaced instant remote action clicks with bounded operations (`Fast/Standard` vs `Deep/High-Yield`), line-of-sight pass checks, honest 0.45 AU heliocentric reach, live 3D lock beams, radial progress rings, completion pulses, floating contextual 3D quickbar, `NEXT OP ▸` fast-forward for short sessions, and discovery dossier reward cards.
- [x] **Economy & agency rebalancing**: replaced infinite `Sell Science` clicks with one-time Level-4 Calibrated Science Packages, capped paid Ore Refineries (`$1.5M`) by Solar Array power (`$600k`) + consumables supply (`$180k` resupply), wired all 5 specialist staff departments to active bonuses, added rotating rival-race contracts (`+25%`), tuned starting funds to `$4.5M`, added emergent universe decision alerts, and added a `"Since Last Shift"` Return Digest with offline grace protection.
- [x] **Guided surface & visual-only orbit preview**: grouped the default top bar into `TRACK`, `OPS`, `AGENCY`, `RECORDS` with one-click `ALL 9 ▸` full workstation toggle, simplified the time deck (`PAUSE` / `LIVE 1x` / `60x` / `1kx` / `NEXT OP ▸` / `ADVANCE ▾`), and made timeline scrubbing a safe ±3h visual-only orbit preview.

## Release `v5` · Shared Sky, Real-World Sky & Full Platform Parity

- [x] **Shared Persistent Solar System ("Shared Sky")**: auto-discovered live uplink (`SHARED SKY 1:1 LIVE` vs `SOLO SANDBOX`), server-authoritative atomic `"FIRST OBSERVED BY @CALLSIGN"` discovery bonuses, cross-agency public relay tolls with anti-self-toll/rate-limit/USD conservation in SQLite WAL, rival fleet 3D markers, agency leaderboard, and live activity ticker.
- [x] **Real-World Sky Layer**: daily CT 101 CelesTrak GP + NASA/JPL SBDB/CAD refresh (`0rb1t-realsky.timer` -> `/api/v1/realsky` with RFC-compliant `ETag`/`304`) plus verified real-data baked baseline (`67` live objects: ISS, Tiangong, Hubble, JWST SE-L2 halo, Apophis, Bennu, Ryugu, Eros, Psyche, Halley, and live close-approach NEOs) with real-time UTC J2 propagation in both Odin and JS.
- [x] **Native Desktop (`0rb1t-desk`) & Mobile (`0RB1T.apk` / `.aab`) Parity**: Style 04 Dark / Light / Paper themes + 8 custom accents persisted to `0rb1t-desk.cfg`, Zero-Tab `MISSION CTRL` cockpit, ORBI animated companion & 5-step arc, Proxmox account cloud sync, Shared Sky uplink, Real-World Sky dossiers, and signed `v5` Android APK/AAB + OTA manifest.

## Release `v6` · Unified Odin WebAssembly Core, In-Workstation Orbit Lab & Modular ES UI

- [x] **Single Authoritative Pure-Odin Core (`src/sim/` → `0rb1t-core.wasm`)**: Split zero-OS simulation physics (`src/sim/`) from native SQLite/HTTP host (`src/host/`), retiring duplicated JS physics/engine (`engine.js`, `physics.js`, `dossiers.js`, `realsky.js`), the legacy Cloudflare worker, and the separate SDL3 `desk/` frontend. Compiled `src/wasm/` directly to a zero-dependency ~707 KB `0rb1t-core.wasm` with zero-copy `Float64Array` frame buffers (<0.5 ms/frame for 1,600+ objects).
- [x] **In-Workstation Orbit Lab (`LAB`)**: Folded an isolated, zero-cost Flight Dynamics & Simulation Console directly inside the workstation. Load any active fleet probe, Launch Bay blueprint, or Real-World Sky object (ISS, Hubble, JWST, Apophis) to stress-test J2 precession, geomagnetic storm drag (`Kp`), eclipse battery margins, radiation belt dose, and Sutton-Graves aerocapture before spending agency funds.
- [x] **Earned Deep Space & Curated Dossiers**: Commercial contractors are restricted to Earth/Luna orbit; deep space beyond Luna requires an owned agency spacecraft on-station (or within `0.45 AU` in Solar orbit). Replaced truncated/duplicated legacy dossier entries with clean, zero-duplicate aerospace records.
- [x] **Zero-Bundler Modular Frontend & Unified `0rb1t desk`**: Split the 3,587-line `app.js` monolith into 19 focused ES modules under `web/terminal/src/`, updated Android WebView + OTA manifest + PWA Service Worker + OpenGame sync, and added `0rb1t desk` to launch the unified Odin workstation locally on Linux and Windows.

