# Telemetry · Developer Architecture

## Creative Direction

Telemetry is an open-ended, persistent Solar System orbital simulator operated through a restricted-access aerospace workstation (Precision Orbital Systems). Thousands of objects across 9 categories are physically simulated whether anyone is watching or not. Stories emerge strictly from simulation physics and player decisions — overnight collisions spawning debris clouds, platinum-rich asteroid discoveries, gravitational encounter perturbations, shared player relays lowering mission costs, and multi-month interplanetary arrivals.

**Zero mandatory storyline. Zero main character. No predetermined ending.**

## Architecture Rules

1. **Pure simulation in `src/sim/`**: Zero SDL3 dependency so `odin test src`, `odin build src`, and `odin check src -target:linux_amd64` run cleanly everywhere.
2. **Truth vs. Agency Knowledge**: The universe simulates every object continuously, but agency queries, UI views, and HTTP snapshots strictly respect fog-of-knowledge (`UNID-xxxx` until observed/classified), line-of-sight occultation, and light-time delay.
3. **Drift-free offline catch-up**: Analytical Keplerian propagation (`a, e, i, Ω, ω, M0, epoch`) handles $O(1)$ evaluation of thousands of objects across hours or months offline; discrete encounters (SOI gravity perturbations, orbital collisions, arrivals) convert state vectors back into updated Keplerian elements (`state_to_elements`) inside authoritative SQLite transactions.
4. **Accessible retro workstation UI (`desk/`)**: Native Odin + SDL3 9-app suite (`TRACK`, `CATLOG`, `FLIGHT`, `TRAJECT`, `SPECTRA`, `LAUNCH`, `NETWORK`, `AGENCY`, `ARCHIVE`) usable without sound or color, sharing live selected-object context.

## Verification Commands

    odin test src -out:tests.exe
    odin build src -out:telemetry.exe
    .\build_desk.bat
    odin check src -target:linux_amd64
    odin check desk -target:linux_amd64
