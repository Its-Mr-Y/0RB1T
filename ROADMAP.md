# Telemetry roadmap

**The player writes tonight's orders and wakes up to evidence worth investigating.** The game lives in the gap between what Wren has done and what the station can prove.

[Play the prototype](README.md) · [Developer handoff](GEMINI.md) · [Baseline source](https://github.com/Its-Mr-Y/Telemetry/tree/14b0ad7)

## Where we are

The Windows terminal prototype supports read-only order previews, instant rehearsals and a local flight. Wren-01 alternates instruments automatically. A launch time and the first instrument reconstruct the flight when the player returns. The orbit is calculated. The contact window, energy reset and two observations are scripted. There is no running server, persistent observation log or graphical client yet.

Milestones below are proposed release targets. Check a box only after its demonstration works. Keep the local rehearsal available through every milestone.

## Next three changes

| Order | Player benefit | Acceptance test |
| --- | --- | --- |
| [T01 · Preview an order](GEMINI.md#t01-preview-an-order) *(done)* | Know why a transmission will succeed or fail before committing | Compare 87 s with 88 s. Show the cutoff, energy and expected return without disclosing any evidence. No save access. |
| T02 · Plan the next orbit *(done)* | Choose the next instrument instead of accepting automatic alternation | Save one override for the next numbered orbit. Restart, verify the new instrument once, then return to the original schedule. A rejected edit leaves the current plan intact. |
| T03 · Keep a flight journal | See what arrived while the console was closed | After eight simulated hours, open the same journal twice. Each completed observation appears once with its orbit, instrument, acquisition and receipt times. |

T02 needs a versioned save contract before the first write. T03 needs stable observation identifiers before any rewards. Both changes must keep old flights readable.

## v0.1 · A dependable overnight flight

- [x] Calculate circular motion. Rehearse camera, radio and rejected burst orders.
- [x] Reconstruct an alternating flight from a local launch record.
- [x] Complete T01: preview order timing, energy and rejections without save access or spoilers.
- [ ] Complete T02 and T03. Retain the original launch record on migration and test interrupted writes.
- [ ] Separate the mission clock from wall-clock reads. Add fixtures for a clock moving backward, exact orbit rollover and a long absence.
- [ ] Run a real overnight Windows flight. Build and run the tests on Linux before claiming Linux support.

**Exit demo** — Set a radio pass, close the console, return to a photograph and a recording, then explain why each was received when it was. Replay the same inputs with a controlled clock and match the journal.

## v0.2 · The Missing Frame

- [ ] Draw a native Odin + SDL3 flight desk. Use a solid last-confirmed marker, dashed prediction, timestamp and text equivalent. Keep it usable without sound or color.
- [ ] Align contact, acquisition, energy and download on one timeline. Let the player preview, transmit and recover from a missed window.
- [ ] Reveal image strips as they arrive. Give the player a way to align the photograph with a pulse trace and mark North Notch on the atlas.
- [ ] Add a morning report with one finding and one useful next action. Keep fast-forward isolated to rehearsals.

**Exit demo** — Four of five new players send a viable order within five minutes without coaching. During blackout they can tell what remains uncertain. On the next pass they can identify the complementary instrument.

## v0.3 · A persistent station

- [ ] Move the same rules behind a headless Linux host. Use one authoritative writer, SQLite transactions, ordered events and a visible event cursor per station.
- [ ] Start with HTTP snapshots, plan submissions and polling. Give commands stable request keys. Preserve the local tutorial.
- [ ] Recover after a crash during acquisition or downlink. Catch up overdue work in chronological order. Restore a backup in isolation.
- [ ] Verify that response fields, counts and notifications never reveal an undelivered observation.

**Exit demo** — Close every client, restart the host mid-pass and reconnect from a second console. Compare the journal with an uninterrupted run. One receipt and one reward per observation.

## v0.4 · Shared sky

- [ ] Replace scripted live windows with line-of-sight geometry. Calculate sunlight independently. Keep the original timing fixture for regression tests.
- [ ] Add one bounded maneuver with a before-and-after forecast, reserve protection and a recovery path.
- [ ] Give invited operators separate stations. Publish selected observations, reserve relay slots and credit both contributors. Add an observatory relay for solo play.

**Exit demo** — Two operators on different schedules combine bearings to locate Choir Ridge. Repeat solo. Two competing requests for the same relay slot produce one booking and a useful alternative.

## v1.0 · One complete expedition

| Flight | Question answered through play |
| --- | --- |
| The Missing Frame | Can an instrument work while the station has lost contact? |
| Seventeen Seconds | Do the bright point and the pulse come from the same place? |
| Low Sun | What does a different lighting angle reveal? |
| The Quiet Side | Can a second bearing pin down a hidden station? |
| Borrowed Sky | Which file deserves the next scarce relay window? |
| The Last Watch | Where should the mirror point next? |

**Exit demo** — Finish both endings from fresh saves, once alone and once with a friend. Missing a pass delays a clue without losing it forever. Run eight stations and 24 probes for a week with restarts, a restore drill and no duplicated discoveries.

## Scope decisions

Keep Lumen, Vesper and Wren-01. Hardware carries the Precision Orbital Systems inspection plate. Put dry humor in manuals and labels. Keep operational messages precise.

A read-only desk receiver and a lightweight second console are optional after v0.3. Defer additional solar systems, public matchmaking, combat and an economy until players want to return to Vesper. If the second login feels empty, improve the second clue before adding infrastructure.
