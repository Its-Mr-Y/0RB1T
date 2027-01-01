// 0RB1T v6 — ARCHIVE View (Forensic Event Log, Agency Ledger & Save Backup/Import)

import { escHtml, fmtClock, fmtMoney } from "../format.js";

export function renderArchiveView(workspace, ctx) {
  const { core, ui, actions } = ctx;
  const snap = core.getSnapshot();
  const events = (snap.events || []).slice().reverse().filter(ev => ui.archiveShowHist || !ev.historical);
  ui.archiveLimit = ui.archiveLimit || 80;
  const visibleEvents = events.slice(0, ui.archiveLimit);

  workspace.className = "sub-workspace split-wide";
  workspace.innerHTML = `
    <section class="pane">
      <div class="pane-head">
        <span class="title">FORENSIC UNIVERSE EVENT ARCHIVE</span>
        <span class="meta">${events.length} MATCHED</span>
      </div>
      <div class="pane-body">
        <div class="toolbar">
          <button class="btn sm ${!ui.archiveShowHist ? "on" : ""}" id="arc-live" type="button">SHIFT EVENTS ONLY</button>
          <button class="btn sm ${ui.archiveShowHist ? "on" : ""}" id="arc-all" type="button">INCLUDE PRE-SHIFT WARMUP</button>
        </div>
        ${visibleEvents.map(ev => `
          <div class="ev-row ${ev.historical ? "hist" : ""}">
            <div class="h ${ev.kind === "COLLISION" || ev.kind === "STORM" ? "crit" : (ev.kind === "CONTRACT" || ev.kind === "DISCOVERY" ? "ok" : "sig")}">
              ${ev.historical ? `<span class="hist-tag">WARMUP</span>` : ""}[${escHtml(ev.kind)}] ${escHtml(ev.headline)}
            </div>
            <div class="d">${fmtClock(ev.occurredS - snap.epoch)} — ${escHtml(ev.detail)} ${Number(ev.objId) ? `<button class="btn sm" data-ev-focus="${Number(ev.objId)}" type="button">Focus in TRACK ▸</button>` : ""}</div>
          </div>`).join("") || `<div class="dim">No shift events recorded yet.</div>`}
        ${visibleEvents.length < events.length ? `<button class="btn sm" id="arc-more" type="button">SHOW MORE (+80)</button>` : ""}
      </div>
    </section>

    <aside class="pane">
      <div class="pane-head"><span class="title">AGENCY LEDGER &amp; BACKUP</span><span class="meta">${escHtml(snap.version)}</span></div>
      <div class="pane-body">
        <div class="kv-list">
          <div class="kv-row"><span class="k">Agency Callsign</span><span class="v">${escHtml(snap.agency.id)}</span></div>
          <div class="kv-row"><span class="k">Universe Seed</span><span class="v">#${snap.seed}</span></div>
          <div class="kv-row"><span class="k">Operations Completed</span><span class="v ok">${snap.progress.stats.opsDone}</span></div>
          <div class="kv-row"><span class="k">Contracts Claimed</span><span class="v ok">${snap.progress.stats.contractsClaimed}</span></div>
          <div class="kv-row"><span class="k">Spacecraft Launched</span><span class="v">${snap.progress.stats.satsLaunched}</span></div>
          <div class="kv-row"><span class="k">Triangulations / Deflections</span><span class="v">${snap.triangulations} / ${snap.deflections}</span></div>
          <div class="kv-row"><span class="k">Total Burn Paid</span><span class="v dim">-${fmtMoney(snap.agency.totalBurnPaid)}</span></div>
        </div>

        <div class="sec-rule">
          <div class="sec-label"><span>PORTABLE SAVE BACKUP</span></div>
          <div class="toolbar">
            <button class="btn sm on" id="arc-dl" type="button" style="flex:1;">EXPORT JSON</button>
            <label class="btn sm" style="flex:1;text-align:center;cursor:pointer;">IMPORT JSON<input id="arc-up" type="file" accept=".json,application/json" style="display:none;"></label>
          </div>
        </div>
      </div>
    </aside>`;

  workspace.querySelector("#arc-more")?.addEventListener("click", () => { ui.archiveLimit += 80; actions.render(); });
  workspace.querySelectorAll("[data-ev-focus]").forEach(b => { b.onclick = () => { actions.playLock(); actions.focusObject(Number(b.dataset.evFocus)); actions.navigateTo("track"); }; });
  workspace.querySelector("#arc-live").onclick = () => { actions.playClick(); ui.archiveShowHist = false; actions.render(); };
  workspace.querySelector("#arc-all").onclick = () => { actions.playClick(); ui.archiveShowHist = true; actions.render(); };
  workspace.querySelector("#arc-dl").onclick = () => { actions.playClick(); actions.downloadSave(); };
  workspace.querySelector("#arc-up").onchange = async ev => {
    const file = ev.target.files?.[0];
    ev.target.value = "";
    if (!file) return;
    try {
      const text = await file.text();
      actions.importSaveJson(JSON.parse(text));
    } catch (_) {
      actions.playAlert();
      actions.setPrompt("Could not import this file. Select a valid 0RB1T save JSON and retry.");
    }
  };
}
