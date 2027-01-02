// 0RB1T v6 — AGENCY View (Treasury Cashflow, Contracts Board, Orbital Stations & Specialist Staff)

import { escHtml, fmtMoney } from "../format.js";

const STAFF_ROLES = [
  { id: "flight",   label: "Flight Dynamics",   desc: "−8% operation time and −6% dispatch fees per added specialist; capped at 6 total." , cap: 6 },
  { id: "comms",    label: "Deep Space Comms",  desc: "−10% scan time per added specialist; capped at 6 total." , cap: 6 },
  { id: "spectra",  label: "Spectroscopy",      desc: "+12% science value per specialist (7 total max); after the first, each also improves tracking sigma by 12% (floor 0.45×)." , cap: 7 },
  { id: "prop",     label: "Propulsion Eng.",   desc: "+5% launch Δv and +10% mining yield per added specialist; capped at 7 total." , cap: 7 },
  { id: "autonomy", label: "Autonomy & AI",      desc: "+10% shuttle yield per added specialist; push wear also falls to its floor at 6 total." , cap: 6 },
];

export function renderAgencyView(workspace, ctx) {
  const { core, actions } = ctx;
  const snap = core.getSnapshot();
  const ag = snap.agency;
  const cf = snap.cashflow;
  const stations = snap.objects.filter(o => o.alive && o.own === ag.id && o.kind === "STN");
  const contracts = (ag.contracts || []).filter(c => !c.completed);
  const contractAction = c => ({
    DEB: "SALVAGE / CLEAR", AST: "SPECTRAL ASSAY", SAT: "SERVICE",
    UNID: "OBSERVE / SURVEY", COM: "SAMPLE", MOON: "MAP MOON",
    REL: "DEPLOY RELAY", RESCUE: "SERVICE / RECOVER", DEFENSE: "DEFLECT", ISRU: "ISRU REFUEL",
    "Debris Clearance": "SALVAGE / CLEAR", "Asteroid Survey": "SPECTRAL ASSAY", "Satellite Servicing": "SERVICE",
    "UNID Classification": "OBSERVE / SURVEY", "Comet Sample": "SAMPLE", "Moon Mapping": "MAP MOON",
    "Relay Deployment": "DEPLOY RELAY", "Rescue Recovery": "SERVICE / RECOVER", "Planetary Defense": "DEFLECT", "ISRU Delivery": "ISRU REFUEL"
  }[c.cat] || "SURVEY");

  workspace.className = "workspace split-even";
  workspace.innerHTML = `
    <section class="pane">
      <div class="pane-head">
        <span class="title">AGENCY CONTRACT BOARD</span>
        <span class="meta">${contracts.length} OPEN · ${snap.progress.stats.contractsClaimed} COMPLETED</span>
      </div>
      <div class="pane-body">
        <div class="toolbar">
          <button class="btn sm" id="ag-rot-ctr" type="button">REFRESH BOARD</button>
          <span class="dim" style="font-size:11px;margin-left:auto;">Rank: <b>${escHtml(snap.progress.rank)}</b></span>
        </div>
        <div id="ctr-list">
          ${contracts.map(c => `
            <div class="ev-row">
              <div class="kv-row" style="margin-bottom:4px;">
                <span class="h ${c.fulfilled ? "ok" : ""}">#${c.id} [${escHtml(c.cat)} · T${c.tier}] ${escHtml(c.title)}</span>
                <span class="v ok">+${fmtMoney(c.reward)}</span>
              </div>
              <div class="d" style="margin-bottom:4px;">${escHtml(c.client)} — ${escHtml(c.brief)}</div>
              ${(() => { const target = snap.objects.find(o => o.id === c.targetId); const local = target && (target.parent === "Earth" || target.parent === "Moon" || target.parent === "Luna"); const action = contractAction(c); return `<div class="d" style="margin-bottom:8px;"><span class="status-pill ${local ? "ok" : "warn"}">${local ? "EARTH/LUNA" : "DEEP SPACE (needs owned craft)"}</span> · Action: Run ${action} on ${escHtml(target?.vis || `target #${c.targetId}`)}.</div>`; })()}
              <div class="toolbar" style="margin-bottom:0;">
                ${!c.accepted
                  ? `<button class="btn sm signal" data-acc-c="${c.id}" type="button">ACCEPT CONTRACT</button>`
                  : (c.fulfilled
                    ? `<button class="btn sm on" data-clm-c="${c.id}" type="button">CLAIM PAYOUT (+${fmtMoney(c.reward)})</button>`
                    : `<button class="btn sm" data-foc-c="${c.targetId}" type="button">LOCK TARGET IN 3D ▸</button>`)}
              </div>
            </div>`).join("") || `<div class="dim">All contracts completed — click REFRESH BOARD for fresh assignments.</div>`}
        </div>
      </div>
    </section>

    <section class="pane">
      <div class="pane-head">
        <span class="title">TREASURY, STATIONS &amp; STAFF</span>
        <span class="meta">${fmtMoney(ag.funds)}</span>
      </div>
      <div class="pane-body">
        <div class="lead-card">
          <div class="lead-top">
            <span class="lead-name">${fmtMoney(ag.funds)}</span>
            <span class="status-pill ${cf.netDaily >= 0 ? "ok" : "warn"}">${cf.netDaily >= 0 ? "+" : ""}${fmtMoney(cf.netDaily)}/DAY</span>
          </div>
          <div class="kv-list" style="margin-bottom:0;">
            <div class="kv-row"><span class="k">Refinery + Relay Income</span><span class="v ok">+${fmtMoney(cf.incomeDaily)}/d (${cf.refineries} ref · ${cf.relays} rel)</span></div>
            <div class="kv-row"><span class="k">Daily Operations Burn</span><span class="v dim">-${fmtMoney(cf.burnDaily)}/d</span></div>
            <div class="kv-row"><span class="k">Lifetime Science / Ore / Tolls</span><span class="v">${fmtMoney(ag.scienceSold)} / ${fmtMoney(ag.oreRevenue)} / ${fmtMoney(ag.relayTollRev)}</span></div>
          </div>
        </div>

        <div class="sec-label"><span>ORBITAL STATIONS (${stations.length})</span><span class="dim">PASSIVE INCOME</span></div>
        ${stations.map(st => `
          <div class="ev-row">
            <div class="kv-row">
              <span class="h">${escHtml(st.vis)} (${escHtml(st.parent)})</span>
              <span class="v ok">Refineries ${st.ref}/${Math.max(1, st.sol)} · Sup ${Math.round(st.sup)}%</span>
            </div>
            <div class="d" style="margin:4px 0 8px;">Depot: ${Math.round(st.dep)} kg prop · ${Math.round(st.ice)} kg ice · Each refinery earns +$65k/day when powered by solar arrays (~$3k/d amortized consumables; pauses at ≤10% supplies).</div>
            <div class="toolbar" style="margin-bottom:0;">
              <button class="btn sm" data-add-sol="${st.id}" type="button">+ SOLAR ARRAY ($600k)</button>
              <button class="btn sm signal" ${stations[0]?.id === st.id ? 'id="ag-exp-stn"' : ""} data-add-ref="${st.id}" type="button">+ ORE REFINERY ($1.5M · +$65k/d)</button>
              ${st.sup < 95 ? `<button class="btn sm" data-resup-stn="${st.id}" type="button">RESUPPLY ($108k)</button>` : ""}
            </div>
          </div>`).join("") || `<div class="dim">No owned orbital stations.</div>`}

        <div class="sec-rule">
          <div class="sec-label"><span>SPECIALIST PERSONNEL</span><span class="dim">$250k HIRE · +$8k/d</span></div>
          ${STAFF_ROLES.map(r => { const count = ag.staff[r.id] || 0; const capped = count >= r.cap; return `
            <div class="wl-item">
              <div>
                <div class="wt">${r.label} <span class="ok">×${count}/${r.cap}</span></div>
                <div class="ws">${r.desc}${capped ? " · CAP REACHED" : ""}</div>
              </div>
              <button class="btn sm" data-hire="${r.id}" type="button" ${capped ? "disabled" : ""}>${capped ? "CAP REACHED" : "HIRE ($250k)"}</button>
            </div>`; }).join("")}
        </div>
      </div>
    </section>`;

  workspace.querySelector("#ag-rot-ctr").onclick = () => {
    actions.playClick();
    const r = actions.dispatchAndRefresh({ cmd: "rotate_contracts" });
    if (r?.msg) actions.setPrompt(r.msg);
  };

  workspace.querySelectorAll("[data-acc-c]").forEach(b => {
    b.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "accept_contract", contractId: Number(b.dataset.accC) });
      if (r?.ok) { actions.playSignal(); actions.setPrompt(r.msg); }
    };
  });
  workspace.querySelectorAll("[data-clm-c]").forEach(b => {
    b.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "claim_contract", contractId: Number(b.dataset.clmC) });
      if (r?.ok) { actions.playSignal(); actions.setPrompt(r.msg); }
      else { actions.playAlert(); actions.setPrompt(r?.msg || "Contract requirements not yet met."); }
    };
  });
  workspace.querySelectorAll("[data-foc-c]").forEach(b => {
    b.onclick = () => { actions.playLock(); actions.focusObject(Number(b.dataset.focC)); actions.navigateTo("track"); };
  });
  workspace.querySelectorAll("[data-add-sol]").forEach(b => {
    b.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "add_solar", stationId: Number(b.dataset.addSol) });
      if (r?.ok) { actions.playSignal(); actions.setPrompt(r.msg); } else { actions.playAlert(); actions.setPrompt(r?.msg); }
    };
  });
  workspace.querySelectorAll("[data-add-ref]").forEach(b => {
    b.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "add_refinery", stationId: Number(b.dataset.addRef) });
      if (r?.ok) { actions.playSignal(); actions.setPrompt(r.msg); } else { actions.playAlert(); actions.setPrompt(r?.msg); }
    };
  });
  workspace.querySelectorAll("[data-resup-stn]").forEach(b => {
    b.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "start_op", kind: "resupply", objId: Number(b.dataset.resupStn), mode: "standard" });
      if (r?.ok) { actions.playSignal(); actions.setPrompt(r.msg); } else { actions.playAlert(); actions.setPrompt(r?.msg || "Resupply unavailable."); }
    };
  });
  workspace.querySelectorAll("[data-hire]").forEach(b => {
    b.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "hire_staff", role: b.dataset.hire });
      if (r?.ok) { actions.playSignal(); actions.setPrompt(r.msg); } else { actions.playAlert(); actions.setPrompt(r?.msg); }
    };
  });
}
