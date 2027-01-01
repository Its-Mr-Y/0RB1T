// 0RB1T v6 — MISSION CTRL View (Zero-Tab All-in-One 3-Column Aerospace Cockpit)

import { escHtml, fmtDur, fmtMoney } from "../format.js";
import { bindViewportBar, buildViewportHtml } from "./track.js";

export function renderMissionCtrlView(workspace, ctx) {
  const { core, ui, actions } = ctx;
  const snap = core.getSnapshot();
  const fleet = snap.objects.filter(o => o.alive && o.own === snap.agency.id);
  const allContracts = (snap.agency.contracts || []).filter(c => !c.completed);
  const contracts = allContracts.slice(0, 6);
  const sciQ = snap.scienceQueue || [];
  const sciTot = sciQ.reduce((s, p) => s + (p.amount || 0), 0);
  const station = fleet.find(o => o.kind === "STN");
  const sel = core.getObjectById(ui.selectedObjId) || fleet[0] || snap.objects[0];
  const det = sel ? core.dispatch({ cmd: "get_object_detail", objId: sel.id }) : null;
  const validOps = det?.validOps || [];
  const prioritizedOps = [...validOps].sort((a, b) => {
    const score = op => op.kind === ui.selectedOp ? -1 : (op.kind === "observe" ? 0 : (op.kind === "survey" ? 1 : 2));
    return score(a) - score(b);
  }).slice(0, 3);
  if (validOps.length && !validOps.some(op => op.kind === ui.selectedOp)) ui.selectedOp = prioritizedOps[0]?.kind;
  const recentEvs = (snap.events || []).slice(-10).reverse();

  workspace.className = "workspace mc-grid";
  workspace.innerHTML = `
    <div class="mc-col">
      <div class="mc-panel" style="flex:1;">
        <div class="mc-head"><span>FLEET (${fleet.length})</span><button class="meta-btn" id="mc-lab" type="button">LAB ▸</button></div>
        <div class="mc-body">
          ${fleet.map(o => `
            <div class="mc-row ${sel && o.id === sel.id ? "sel" : ""}" data-mc-obj="${o.id}">
              <span>${escHtml(o.vis)}</span>
              <span class="dim">${escHtml(o.parent)} · ${Math.round(o.dv)} Δv</span>
            </div>`).join("")}
        </div>
      </div>
      <div class="mc-panel" style="flex:1;">
        <div class="mc-head"><span>CONTRACTS</span><span class="ok">${fmtMoney(snap.agency.funds)}</span></div>
        <div class="mc-body">
          ${contracts.map(c => `
            <div class="mc-row" tabindex="0" role="button" data-mc-ctr="${c.id}" data-mc-act="${c.fulfilled ? "claim" : (c.accepted ? "focus" : "accept")}" data-mc-tgt="${c.targetId}">
              <span>[${escHtml(c.cat)}] ${escHtml(c.title)}</span>
              <span class="${c.fulfilled ? "ok" : "sig"}">${c.fulfilled ? "CLAIM!" : (c.accepted ? "ACTIVE" : `+${fmtMoney(c.reward)}`)}</span>
            </div>`).join("") || `<div class="dim">No open contracts</div>`}
          ${allContracts.length > 6 ? `<button class="btn sm" id="mc-contracts-all" type="button" style="width:100%;margin-top:6px;">Showing 6 of ${allContracts.length} contracts · View all in AGENCY ▸</button>` : ""}
        </div>
      </div>
    </div>

    <div class="mc-col">
      <div class="mc-panel viewport-pane" style="flex:1;">
        ${buildViewportHtml(ui, snap)}
      </div>
      <div class="mc-center-bot">
        <div class="mc-panel">
          <div class="mc-head"><span>TARGET QUICK-OPS</span><span class="dim">${sel ? escHtml(sel.vis) : "—"}</span></div>
          <div class="mc-body">
            ${sel && prioritizedOps.length ? `
              <div class="dim" style="margin-bottom:6px;">${escHtml(sel.kind)} · ${escHtml(sel.parent)} · LVL ${sel.lvl}/4</div>
              ${prioritizedOps.map(op => `<button class="btn sm ${op.kind === ui.selectedOp ? "signal" : ""}" data-mc-op="${op.kind}" type="button" style="width:100%;margin-bottom:6px;" ${op.ok && op.canAfford ? "" : "disabled"}>${op.ok ? `${escHtml(op.title)} (${fmtDur(op.durS)})` : escHtml(op.err || "LOCKED")}</button>`).join("")}` : `<div class="dim">Select any target in 3D.</div>`}
            <div class="mc-mini-grid">
              <button class="btn sm" id="mc-sp-sell" type="button" ${sciQ.length ? "" : "disabled"}>SELL SCI (${fmtMoney(sciTot)})</button>
              <button class="btn sm" id="mc-exec-launch" type="button">LAUNCH BAY ▸</button>
            </div>
            ${station ? `<button class="btn sm ok-btn" id="mc-add-ref" type="button" style="width:100%;">+ REFINERY ON ${escHtml(station.vis)} ($900k)</button>` : ""}
          </div>
        </div>
        <div class="mc-panel">
          <div class="mc-head"><span>CASHFLOW &amp; OPS</span><span class="${snap.cashflow.netDaily >= 0 ? "ok" : "sig"}">${snap.cashflow.netDaily >= 0 ? "+" : ""}${fmtMoney(snap.cashflow.netDaily)}/d</span></div>
          <div class="mc-body">
            ${(snap.operations || []).filter(o => !o.completed).map(op => `
              <div class="op-card" style="padding:5px 7px;">
                <div class="kv-row"><span class="sig">${escHtml(op.objName)}</span><span>${fmtDur(Math.max(0, op.endS - snap.nowS))}</span></div>
              </div>`).join("") || `<div class="dim" style="margin-bottom:6px;">No active timed operations.</div>`}
            <div class="kv-list" style="margin-bottom:0;">
              <div class="kv-row"><span class="k">Passive Income</span><span class="v ok">+${fmtMoney(snap.cashflow.incomeDaily)}/d</span></div>
              <div class="kv-row"><span class="k">Daily Burn</span><span class="v dim">-${fmtMoney(snap.cashflow.burnDaily)}/d</span></div>
            </div>
          </div>
        </div>
      </div>
    </div>

    <div class="mc-col">
      <div class="mc-panel" style="flex:1;">
        <div class="mc-head"><span>LIVE TELEMETRY FEED</span><span class="dim">${escHtml(snap.progress.rank)}</span></div>
        <div class="mc-body">
          ${recentEvs.map(ev => `
            <div class="ev-row" style="padding:6px 8px;">
              <div class="h ${ev.kind === "CONTRACT" || ev.kind === "DISCOVERY" ? "ok" : "sig"}">[${escHtml(ev.kind)}] ${escHtml(ev.headline)}</div>
              <div class="d">${escHtml(ev.detail)}</div>
            </div>`).join("")}
        </div>
      </div>
    </div>`;

  bindViewportBar(workspace, ctx);

  workspace.querySelector("#mc-lab").onclick = () => { actions.playClick(); actions.navigateTo("lab"); };
  workspace.querySelector("#mc-exec-launch").onclick = () => { actions.playClick(); actions.navigateTo("launch"); };
  workspace.querySelector("#mc-sp-sell").onclick = () => {
    const r = actions.dispatchAndRefresh({ cmd: "sell_science" });
    if (r?.msg) { actions.playSignal(); actions.setPrompt(r.msg); }
  };
  const refBtn = workspace.querySelector("#mc-add-ref");
  if (refBtn && station) {
    refBtn.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "add_refinery", stationId: station.id });
      if (r?.msg) actions.setPrompt(r.msg);
    };
  }
  workspace.querySelectorAll("[data-mc-obj]").forEach(r => {
    r.onclick = () => { actions.playLock(); actions.focusObject(Number(r.dataset.mcObj)); };
  });
  workspace.querySelectorAll("[data-mc-ctr]").forEach(r => {
    const activate = () => {
      const cid = Number(r.dataset.mcCtr);
      const act = r.dataset.mcAct;
      if (act === "accept") actions.dispatchAndRefresh({ cmd: "accept_contract", contractId: cid });
      else if (act === "claim") actions.dispatchAndRefresh({ cmd: "claim_contract", contractId: cid });
      else actions.focusObject(Number(r.dataset.mcTgt));
    };
    r.onclick = activate;
    r.onkeydown = e => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); activate(); } };
  });
  workspace.querySelectorAll("[data-mc-op]").forEach(opBtn => {
    opBtn.onclick = () => {
      if (opBtn.disabled) return;
      ui.selectedOp = opBtn.dataset.mcOp;
      const r = actions.dispatchAndRefresh({ cmd: "start_op", kind: ui.selectedOp, objId: sel.id, mode: "standard" });
      if (r?.msg) { (r.ok ? actions.playSignal : actions.playAlert)(); actions.setPrompt(r.msg); }
    };
  });
  const allBtn = workspace.querySelector("#mc-contracts-all");
  if (allBtn) allBtn.onclick = () => actions.navigateTo("agency");
}
