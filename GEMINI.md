# Telemetry · Gemini handoff

**For the first implementation session, start with T01 if it is still open and the user has not assigned another task.** Read [README.md](README.md), [ROADMAP.md](ROADMAP.md) and the current source. Check the branch, working tree and recent commits. This briefing describes the prototype at [14b0ad7](https://github.com/Its-Mr-Y/Telemetry/commit/14b0ad7019bb77ebd6ab4c223eaec0d5dd6ab068). If the code has advanced, reconcile the differences first. Keep existing work intact.

## The player promise

You operate a listening station on Lumen. Wren-01 circles Vesper. The player sends instructions in advance and learns what happened only when packets arrive. Forecasts may describe expected timing and energy. Confirmed values require a delivered packet. The first mystery pairs a missing photograph with a repeating radio pulse.

Telemetry is the title. Precision Orbital Systems (P.O.S.) makes the hardware. The tone is earnest mission control with occasional dry humor. A missed transmission should tell the player how to recover.

## Run the baseline

From the repository root in PowerShell, with Odin on PATH and Windows build tools installed:

    git status -sb
    git log -3 --oneline
    odin version
    odin test src -out:tests.exe
    odin build src -out:telemetry.exe
    .\telemetry.exe rehearse camera 87 180
    .\telemetry.exe rehearse radio 87 336
    .\telemetry.exe rehearse camera 88
    .\telemetry.exe rehearse burst 60
    odin check src -target:linux_amd64

Baseline Windows toolchain was Odin dev-2026-12-nightly, revision 709b1cf. All three test procedures passed. The Linux check only type-checks the target. A native Linux build and runtime test remain outstanding. Rebuild explicitly after editing because Play.cmd reuses an existing executable.

## Code map

| File | Responsibility |
| --- | --- |
| src/orbit.odin | Pure rules. period and position use km and seconds. Shared pass timing, energy and order rejection rules power both forecast and observe. flight reconstructs the current orbit from integer age. |
| src/main.odin | Argument parsing, forecast formatting, station text, evidence, clock reads and local launch record. |
| src/orbit_test.odin | contact_edges, delayed_knowledge, overnight, forecast_edges, forecast_matches_observe and forecast_text_preserves_knowledge. |
| Play.cmd | Windows menu for rehearsals and live flights. |
| .gitignore | Excludes executables, debugger files and flight records. |

The save is **wren.flight in the working directory**. Its bytes are the text "v1 UNIX_SECONDS camera" or "v1 UNIX_SECONDS radio", with the numeric launch time substituted. Launch creates it exclusively. Status reconstructs from wall time. For live tests run the executable by absolute path from a new temporary directory. Never overwrite a player's record or commit real flight data.

## T01 Preview an order

Implement a read-only command with no dependencies. Keep this first change small enough to review on its own.

    telemetry preview camera 87
    telemetry preview radio 60
    telemetry preview camera 88
    telemetry preview burst 60

Inputs match rehearsal instrument names and the 0 through 100 send-second range. Reuse the existing argument checks. For valid inputs, including rejected plans, return a readable forecast with a successful process exit. Malformed arguments should exit nonzero. Include the command in help and README.

**Suggested design** — Add a pure forecast procedure beside observe. Share timing, cost and rejection rules with observe so the prediction agrees with execution. Keep the calculation independent of the system clock, file system and CLI formatting. Avoid exposing result text by running a full rehearsal. Treat forecast and confirmed telemetry as separate outputs.

| Input | Expected forecast |
| --- | --- |
| camera 60 | Uplink arrives 62 s. Expected acknowledgment 64 s. Projected 36 Wh. Header 332 s. Complete 344 s. |
| radio 87 | Arrival 89 s. Acknowledgment held through blackout. Projected 56 Wh. Header 332 s. Complete 336 s. |
| camera 88 | Arrival 90 s misses contact. Latest valid send 87 s. No charge spent. No download promised. |
| burst 60 | Would leave 14 Wh, 6 Wh below reserve. Refuse before sending. No charge spent. |
| burst 88 | Reserve rejection takes priority, matching observe. |
| camera 101, camera -1, unknown instrument, missing argument | Clear usage or validation error. No save changes. |

A send at 85 s gets an acknowledgment at 89 s. A send at 86 s reaches the probe but its acknowledgment would fall exactly at blackout. Do not claim the operator sees it at 90 s. The existing model does not independently deliver a delayed acknowledgment, so label it pending until reacquisition.

### Acceptance checklist

- [x] Add table-driven tests for all timing edges above. For every instrument and send second 0 through 100, check forecast feasibility against observe at 360 s.
- [x] Preview labels projected values. It never prints the actual photograph, pulse, archive finding or a confirmed capture.
- [x] Run preview in an empty directory and in a scratch directory containing an unreadable-format dummy flight. Both produce the same forecast and leave directory contents unchanged.
- [x] Keep existing rehearsal, launch and status behavior and the original tests passing. Run the baseline commands again.
- [x] Update README examples and roadmap progress. Report changed files, actual test outcomes and remaining limitations. Leave T02, GUI, database and networking for separate work.

## Traps for later milestones

1. Orbit duration is about 7,084.49 s. Derive each boundary from the epoch using ceil(n * period()). Repeatedly adding a rounded period accumulates drift.
2. Current report counts assume every earlier orbit succeeded. Archive output assumes alternating instruments. Both assumptions break with overrides or missed passes. Replace both together in T02.
3. The fixed 68 Wh budget resets per orbit. A future continuous model needs separate sunlight and radio visibility intervals. Keep the scripted exercise reproducible.
4. The current save cannot store orders or history. Choose a migration and rollback test before changing the format. Never use real user saves as fixtures.
5. Preserve player knowledge across every surface. Counts, errors and map markers can spoil a result as easily as a line of text.

The repository is public. Use fictional sample data, keep machine-specific configuration local and follow the user's instructions for commits, publication and deployment.
