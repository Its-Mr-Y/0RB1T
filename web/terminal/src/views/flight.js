// 0RB1T v6 — FLIGHT View (Owned Fleet Telemetry, Safe-Mode Recovery, Relays, ISRU Shuttles & Command Queue)

import { escHtml, fmtDur, fmtMoney } from "../format.js";

export function renderFlightView(workspace, ctx) {
  const { core, ui, actions } = ctx;
  const snap = core.getSnapshot();
  const fleet = snap.objects.filter(o => o.alive && o.own === snap.agency.id);
  const activeShuttles = (snap.shuttleLoops || []).filter(x => x.active);
  const stations = fleet.filter(o => o.kind === "STN");
  const probes = fleet.filter(o => o.kind !== "STN");
  const richAsts = snap.objects.filter(o => o.alive && o.kind === "AST" && o.ore > 1000).sort((a, b) => b.pt - a.pt).slice(0, 12);

  const selected = fleet.find(o => o.id === ui.selectedFleetId);
  const craft = selected || fleet[0] || null;
  if (!selected && craft) ui.selectedFleetId = craft.id;

  workspace.className = "sub-workspace split-flt";
  workspace.innerHTML = `
    <section class="pane">
      <div class="pane-head"><span class="title">AGENCY FLEET</span><span class="meta">${fleet.length} ACTIVE</span></div>
      <div class="pane-body">
        ${fleet.map(o => `
          <div class="mc-row ${craft && o.id === craft.id ? "sel" : ""}" data-fid="${o.id}">
            <div>
              <div><b>${escHtml(o.vis)}</b></div>
              <div class="dim">${escHtml(o.kind)} · ${escHtml(o.parent)} · ${Math.round(o.dv)} m/s Δv</div>
            </div>
            <div style="text-align:right;">
              <div class="${o.safe || o.radF || o.hp < 70 ? "crit" : (o.hp < 90 ? "sig" : "ok")}">${o.safe ? "SAFE MODE" : (o.radF ? "RAD FAULT" : `${Math.round(o.hp)}% HP${o.hp < 90 ? " · DEGRADED" : " · NOMINAL"}`)}</div>
            </div>
          </div>`).join("")}
        ${probes.length === 0 ? `<div class="dossier-box" style="margin-top:8px;"><b>0 SPACECRAFT IN FLEET:</b> Open <b>LAUNCH BAY</b> to build and name your first satellite (your <b>$1.00M First-Launch Grant</b> applies automatically; satellite names are visible to other players in the universe).</div>` : ""}
        <button class="btn cta" id="flt-new-launch" type="button" style="margin-top:12px;">+ BUILD &amp; NAME SPACECRAFT ▸</button>
      </div>
    </section>

    <section class="pane">
      <div class="pane-head"><span class="title">SPACECRAFT FLIGHT DECK</span><span class="meta">${craft ? escHtml(craft.vis) : "NONE"}</span></div>
      <div class="pane-body">
        ${craft ? `
          <div class="lead-card">
            <div class="lead-top">
              <span class="lead-name">${escHtml(craft.vis)}</span>
              <span class="status-pill ${craft.safe || craft.hp < 70 || craft.radF ? "crit" : (craft.hp < 90 ? "sig" : "ok")}">${craft.safe ? "SAFE MODE" : (craft.radF ? "RAD FAULT" : (craft.hp < 90 ? `DEGRADED · ${Math.round(craft.hp)}% HP` : "NOMINAL"))}</span>
            </div>
            <div class="kv-list">
              <div class="kv-row"><span class="k">Zone / Propulsion</span><span class="v">${escHtml(craft.parent)} · ${escHtml(craft.prop)} · ${Math.round(craft.dv)} m/s Δv</span></div>
              <div class="kv-row"><span class="k">Power / Battery</span><span class="v">${escHtml(craft.pwr)} · ${Math.round(craft.bat)} / ${Math.round(craft.batCap)} Wh</span></div>
              <div class="kv-row"><span class="k">Radiation Dose / Shield</span><span class="v ${craft.radF ? "crit" : ""}">${craft.radD.toFixed(1)} krad · ${Math.round(craft.radH * 100)}% hardened</span></div>
              <div class="kv-row"><span class="k">TPS Heat Shield / Relay</span><span class="v">${Math.round(craft.tps)} kg TPS · ${craft.rel ? `${craft.rDisc}% Public Relay` : "Relay Off"}</span></div>
            </div>
            <div class="toolbar" style="margin-bottom:0;">
              <button class="btn sm on" id="flt-track" type="button">TRACK 3D</button>
              <button class="btn sm" id="flt-traject" type="button">PLAN TRANSFER ▸</button>
              <button class="btn sm" id="flt-relay" type="button">${craft.rel ? "DISABLE RELAY" : "ENABLE RELAY"}</button>
              <button class="btn sm" id="flt-evade" type="button">EVASION BURN</button>
              ${craft.safe || craft.radF ? `<button class="btn sm signal" id="flt-reboot" type="button">REBOOT SAFE MODE</button>` : ""}
              ${craft.kind !== "STN" && (craft.radF || craft.safe || craft.hp < 95) ? `<button class="btn sm" id="flt-service" type="button">SERVICE / REPAIR</button>` : ""}
              ${craft.kind !== "STN" && stations.length ? `<button class="btn sm ok-btn" id="flt-refuel" type="button">ISRU REFUEL</button>` : ""}
            </div>
          </div>` : ""}

        <div class="sec-rule">
          <div class="sec-label"><span>AUTOMATED MINING SHUTTLE LOOPS</span><span class="dim">${activeShuttles.length} ACTIVE</span></div>
          ${activeShuttles.map(sh => `
            <div class="ev-row" style="display:flex;justify-content:space-between;align-items:center;">
              <div>
                <div class="h">Loop #${sh.id} · Probe #${sh.probeId} ⇄ Ast #${sh.asteroidId}</div>
                <div class="d">Hauls ${Math.round(sh.kgPerTrip)} kg every ${fmtDur(sh.intervalS)} · Earned +${fmtMoney(sh.totalRev)}</div>
              </div>
              <button class="btn sm danger" data-halt-sh="${sh.id}" type="button">HALT</button>
            </div>`).join("") || `<div class="dim" style="margin-bottom:8px;">No active automated shuttles.</div>`}
          ${probes.length && stations.length && richAsts.length ? `
            <div class="toolbar">
              <select class="mono-select" id="sh-prb">${probes.map(p => `<option value="${p.id}">${escHtml(p.vis)}</option>`).join("")}</select>
              <select class="mono-select" id="sh-ast">${richAsts.map(a => `<option value="${a.id}">${escHtml(a.vis)} (${a.pt.toFixed(0)} ppm Pt)</option>`).join("")}</select>
              <button class="btn sm signal" id="sh-create" type="button">START SHUTTLE</button>
            </div>` : ""}
        </div>

        <div class="sec-rule">
          <div class="sec-label"><span>ACTIVE TRANSFERS &amp; RF COMMAND QUEUE</span><span class="dim">SPEED-OF-LIGHT DELAY</span></div>
          ${(snap.transfers || []).filter(t => !t.completed).map(t => `
            <div class="op-card">
              <div class="kv-row">
                <span class="sig"><b>Probe #${t.probeId}</b> ${escHtml(t.origin)} → ${escHtml(t.dest)}${t.aerocapture ? " (AEROCAPTURE)" : ""}</span>
                <span class="v">ETA ${fmtDur(Math.max(0, t.arriveS - snap.nowS))}</span>
              </div>
              ${!t.mccDone && t.mccDv > 0.5 ? `<button class="btn sm signal" data-mcc-prb="${t.probeId}" data-mcc-dv="${t.mccDv.toFixed(1)}" style="margin-top:6px;" type="button">QUEUE MCC BURN (${t.mccDv.toFixed(1)} m/s)</button>` : ""}
            </div>`).join("") || `<div class="dim" style="margin-bottom:8px;">No interplanetary transfers in flight.</div>`}

          ${(snap.cmdQueue || []).filter(c => !c.executed).map(c => `
            <div class="ev-row">
              <div class="h">${escHtml(c.kind)} → Probe #${c.probeId}${c.kind === "TOGGLE_RELAY" ? ` <span class="sig">· PENDING</span>` : ""}</div>
              <div class="d">In RF transit (${c.lt.toFixed(1)}s light-time) · Delivers in ${fmtDur(Math.max(0, c.deliverAtS - snap.nowS))}</div>
            </div>`).join("")}
        </div>
      </div>
    </section>`;

  workspace.querySelectorAll("[data-fid]").forEach(r => {
    r.onclick = () => { actions.playClick(); ui.selectedFleetId = Number(r.dataset.fid); actions.render(); };
  });
  workspace.querySelector("#flt-new-launch").onclick = () => { actions.playClick(); actions.navigateTo("launch"); };

  if (craft) {
    workspace.querySelector("#flt-track").onclick = () => { actions.playLock(); actions.focusObject(craft.id); actions.navigateTo("track"); };
    workspace.querySelector("#flt-traject").onclick = () => { actions.playClick(); ui.trajectProbeId = craft.id; actions.navigateTo("traject"); };
    workspace.querySelector("#flt-relay").onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "queue_command", probeId: craft.id, kind: "TOGGLE_RELAY" });
      if (r?.msg) actions.setPrompt(r.msg);
      if (r && !r.ok) actions.setPrompt(r.msg || "Relay command rejected.");
    };
    workspace.querySelector("#flt-evade").onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "queue_command", probeId: craft.id, kind: "EVADE", dv1: 12 });
      if (r?.msg) actions.setPrompt(r.msg);
    };
    const rb = workspace.querySelector("#flt-reboot");
    if (rb) rb.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "queue_command", probeId: craft.id, kind: "SAFE_RECOVER" });
      if (r?.ok) { actions.playSignal(); actions.setPrompt(r.msg); }
      else { actions.playAlert(); actions.setPrompt(r?.msg || r?.error || "Safe-mode reboot rejected — dispatch SERVICE / REPAIR."); }
    };
    const sv = workspace.querySelector("#flt-service");
    if (sv) sv.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "start_op", kind: "service", objId: craft.id, mode: "standard" });
      if (r?.ok) { actions.playSignal(); actions.setPrompt(r.msg); }
      else { actions.playAlert(); actions.setPrompt(r?.msg || r?.error || "Servicing unavailable."); }
    };
    const rf = workspace.querySelector("#flt-refuel");
    if (rf) rf.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "refuel_craft", probeId: craft.id, stationId: stations[0].id });
      if (r?.msg) actions.setPrompt(r.msg);
    };
  }

  const sc = workspace.querySelector("#sh-create");
  if (sc) sc.onclick = () => {
    const r = actions.dispatchAndRefresh({
      cmd: "create_shuttle",
      probeId: Number(workspace.querySelector("#sh-prb").value),
      asteroidId: Number(workspace.querySelector("#sh-ast").value),
      stationId: stations[0].id,
    });
    if (r?.msg) actions.setPrompt(r.msg);
  };
  workspace.querySelectorAll("[data-halt-sh]").forEach(b => {
    b.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "cancel_shuttle", loopId: Number(b.dataset.haltSh) });
      if (r?.msg) actions.setPrompt(r.msg);
    };
  });
  workspace.querySelectorAll("[data-mcc-prb]").forEach(b => {
    b.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "queue_command", probeId: Number(b.dataset.mccPrb), kind: "MCC", dv1: Number(b.dataset.mccDv) || 12 });
      if (r?.msg) actions.setPrompt(r.msg);
    };
  });
}
