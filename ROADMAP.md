# Telemetry Roadmap

**You have acquired access to the world's most comprehensive orbital tracking network.** Thousands of objects orbit the Solar System in real time whether anyone is watching or not. You run your own space agency through a restricted-access aerospace workstation.

**Zero mandatory storyline. Zero main character. No predetermined ending. The universe is the protagonist.**

[Overview & Quick Start](README.md) · [Developer Architecture](GEMINI.md)

## Design Pillars

- **Kerbal Space Program** — real Keplerian orbital mechanics, delta-v budgets, patched-conic transfers, and modular spacecraft engineering.
- **EVE Online** — persistent shared orbital economy, relays, stations, mining, contracts, and cooperative infrastructure.
- **Aurora 4X** — deep tracking, spectroscopy, autonomous flight rules, and unscripted simulation depth.
- **SpaceEngine** — Solar System scale across Earth/Moon, Mars, Main Asteroid Belt, Jupiter, Saturn, outer giants, and comets.
- **Uplink** — immersive, wonderfully outdated, restricted-access workstation suite (`TRACK`, `CATLOG`, `FLIGHT`, `TRAJECT`, `SPECTRA`, `LAUNCH`, `NETWORK`, `AGENCY`, `ARCHIVE`).
- **OSRS** — long-term persistent progression and satisfying real-time offline advancement.

## Foundation Complete (Through `cdb6bd0`)

- [x] **T01–T03 / v0.1 core**: Pure Odin orbital math, read-only order previews, versioned atomic saves (`v1`→`v2` with rollback), idempotent observation journal, and separated mission clock.
- [x] **v0.2 baseline**: Native Odin + SDL3 rendering pipeline with solid confirmed vs. dashed predicted telemetry markers and shape/text accessibility.
- [x] **v0.3 baseline**: Authoritative single-writer SQLite WAL + HTTP/1.1 persistent host with idempotent `request_key`s, ordered event cursors, zero-leak snapshots, crash recovery, and online backup/restore.
- [x] **v0.4 baseline**: Analytical line-of-sight occultation, independent sunlight/battery modeling, bounded maneuvers, and exclusive SQLite relay booking with conflict alternatives.

## Phase 1 · Always-Running Solar System Engine

- [ ] Full 3D Keplerian propagator (`a, e, i, Ω, ω, M0, epoch`) with elliptical/hyperbolic solvers and state-vector conversion (`state_to_elements`) for the real Solar System (Sun, planets, moons, belts, comets).
- [ ] Seed **1,500+ physically simulated objects** across all **9 object classes**:
  - Artificial satellites (track, identify, intercept, service)
  - Asteroids (discover, survey, mine, redirect)
  - Comets (predict encounters, collect samples)
  - Space debris (catalogue, salvage, avoid collisions)
  - Derelict spacecraft (investigate, recover, repurpose)
  - Space stations (construct, supply, expand)
  - Unidentified objects (observe, calculate trajectories, classify)
  - Other players' probes (track, communicate, cooperate)
  - Natural moons (map, explore, establish infrastructure)
- [ ] **Fog-of-knowledge observation ledger**: universe truth vs. per-agency tracked catalog (`UNID-xxxx` until observed, orbit-determined, and classified; light-time delay preserved everywhere).

## Phase 2 · Emergent Unscripted Universe Events

- [ ] **Conjunction & Kessler fragmentation engine**: detects close approaches and collisions overnight, spawning hundreds of newly tracked debris fragments (e.g., 340 fragments with real ejecta delta-v orbits).
- [ ] **Gravitational encounter perturbations**: detects planetary SOI flybys that deflect harmless asteroids/comets onto new permanent orbits.
- [ ] **Multi-month interplanetary transfers & autonomous flight rules**: spacecraft travel in real time while offline (e.g., reaching Jupiter three months after launch) and execute onboard autonomous triggers.
- [ ] **Unscripted Morning Briefing**: generated purely from real simulation events (collisions, platinum discoveries, relay savings, trajectory perturbations, arrivals).

## Phase 3 · Agency Economy, Engineering & Shared Relays

- [ ] **Space agency core (`AGENCY`)**: starting budget, ground stations, personnel, operating burn, discovery bonuses, government/commercial contracts, and scientific observation sales.
- [ ] **Modular spacecraft assembly (`LAUNCH`)**: buses, propulsion, power, antennas, instruments, launch vehicles, and Tsiolkovsky delta-v budgets.
- [ ] **Orbital transfer planner (`TRAJECT`)**: Hohmann/patched-conic transfers, arrival dates, fuel margins, and collision-avoidance burns.
- [ ] **Signal & material spectroscopy (`SPECTRA`)**: spectral classes, composition assays (platinum-group, water ice, iron/nickel, silicates), derelict transponder decoding, and `UNID` classification.
- [ ] **Communications & shared infrastructure (`NETWORK`)**: light-time latency, occultation, multi-hop relays, orbital stations, mining/ISRU, and cross-agency relay discounts.

## Phase 4 · Persistent Multi-Agency Universe Host

- [ ] Persist the entire Solar System, object catalogs, agency ledgers, fleets, transfers, relays, contracts, and emergent event stream in SQLite WAL behind the HTTP/1.1 host.
- [ ] Support offline catch-up across hours, weeks, or months with deterministic zero-duplication event generation and isolated backup/restore.

## Phase 5 · Restricted-Access 9-App SDL3 Workstation

- [ ] Evolve the native Odin + SDL3 desktop into an integrated 9-application aerospace workstation sharing live selected-object context:
  - `TRACK` — Live Solar System & planetary orbital visualization
  - `CATLOG` — Searchable & filterable celestial object database
  - `FLIGHT` — Spacecraft command, telemetry & autonomous flight rules
  - `TRAJECT` — Orbital maneuver & interplanetary transfer planning
  - `SPECTRA` — Signal & material analysis workbench
  - `LAUNCH` — Modular vehicle assembly & deployment
  - `NETWORK` — Communication coverage, light-time & shared relays
  - `AGENCY` — Contracts, finances, personnel & orbital infrastructure
  - `ARCHIVE` — Historical observations, discovery credits & overnight anomaly feed
- [ ] Maintain full keyboard/mouse usability without relying on color or sound, verified by offscreen visual snapshots of every application.
