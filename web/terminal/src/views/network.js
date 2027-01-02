// 0RB1T v6 — NETWORK View (DSN Ground Dishes, Light-Time Matrix, Public Relays & Shared Persistent Sky)

import { BODY_INDEX, C_KM_S } from "../wasm_core.js";
import { escHtml, fmtMoney, gTerm } from "../format.js";
import { containsProfanity } from "../profanity.js";

export function renderNetworkView(workspace, ctx) {
  const { core, ui, shared, actions } = ctx;
  const snap = core.getSnapshot();
  const relays = snap.objects.filter(o => o.alive && o.rel);

  // Sample exact Earth-to-planet speed-of-light delays straight from Odin WASM frame buffer
  const frame = core.computeFrame(snap.nowS, Date.now() / 1000, false);
  const bp = frame.bodyPos;
  const ei = BODY_INDEX.Earth * 3;
  const ex = bp[ei], ey = bp[ei + 1], ez = bp[ei + 2];
  const ltBodies = ["Moon", "Venus", "Mars", "Ceres", "Jupiter", "Saturn", "Uranus", "Neptune"].map(b => {
    const bi = BODY_INDEX[b] * 3;
    const distKm = Math.hypot(bp[bi] - ex, bp[bi + 1] - ey, bp[bi + 2] - ez);
    return { name: b, distAu: distKm / 149_597_870.7, ltS: distKm / C_KM_S };
  });

  const mp = ui.mp;
  const shData = shared.state.data;

  workspace.className = "sub-workspace split-even";
  workspace.innerHTML = `
    <section class="pane">
      <div class="pane-head">
        <span class="title">DEEP SPACE NETWORK &amp; LIGHT-TIME</span>
        <span class="meta">${snap.agency.groundStations.length} DISHES</span>
      </div>
      <div class="pane-body">
        <div class="sec-label"><span>GROUND TRACKING STATIONS</span><button class="btn sm signal" id="net-build-dsn" type="button">+ BUILD 70M DISH ($18M)</button></div>
        ${snap.agency.groundStations.map(gs => `
          <div class="ev-row">
            <div class="h">${escHtml(gs.name)} · ${gs.dishM.toFixed(0)}m Dish</div>
            <div class="d">Lon ${gs.lon.toFixed(1)}° · Lat ${gs.lat.toFixed(1)}° · Radar Range ${(gs.rangeKm / 1e6).toFixed(2)}M km</div>
          </div>`).join("")}

        <div class="sec-rule">
          <div class="sec-label"><span>LIVE ONE-WAY ${gTerm("LT", "LIGHT-TIME")} FROM EARTH</span><span class="dim">c = 299,792 km/s</span></div>
          <div class="kv-list">
            ${ltBodies.map(b => `
              <div class="kv-row">
                <span class="k">${b.name} (${b.distAu.toFixed(3)} AU)</span>
                <span class="v">${b.ltS < 120 ? `${b.ltS.toFixed(1)} s` : `${(b.ltS / 60).toFixed(1)} min`}</span>
              </div>`).join("")}
          </div>
        </div>
      </div>
    </section>

    <section class="pane">
      <div class="pane-head">
        <span class="title">PUBLIC RELAYS &amp; SHARED PERSISTENT SKY</span>
        <span class="meta">${mp.connected ? `SHARED: ${shared.state.status.toUpperCase()}` : "LOCAL 1:1 UTC"}</span>
      </div>
      <div class="pane-body">
        <div class="dim" style="font-size:11px;margin-bottom:8px;">STRICT 1:1 LIVE PERSISTENT UNIVERSE: Everyone shares the same real-time UTC clock — operations, relays, and transfers run in real time for every player.</div>
        ${!window.ORBIT_STANDALONE ? `
          <div class="shared-banner">
            <div class="kv-row" style="margin-bottom:6px;">
              <span><b>SHARED PERSISTENT SKY (PROXMOX 1:1 LIVE)</b></span>
              <span class="v ${mp.connected ? "ok" : "dim"}">${shared.state.status === "error" ? "UPLINK ERROR" : (mp.connected && shared.state.status === "live" ? "CONNECTED" : "OFFLINE")}</span>
            </div>
            ${shared.state.status === "error" && shared.state.error ? `<div class="d crit" style="margin-bottom:6px;">Uplink poll failed: ${escHtml(shared.state.error)}</div>` : ""}
            <div class="toolbar" style="margin-bottom:6px;">
              <input class="search" id="mp-url" value="${escHtml(mp.url)}" placeholder="https://0rb1t.mr-y.dev">
              <input class="search" id="mp-cs" value="${escHtml(mp.callsign)}" placeholder="CALLSIGN" style="max-width:130px;">
            </div>
            <div class="toolbar" style="margin-bottom:0;">
              <button class="btn sm ${mp.connected ? "danger" : "ok-btn"}" id="mp-toggle" type="button">${mp.connected ? "DISCONNECT SHARED SKY" : "CONNECT SHARED SKY"}</button>
              <button class="btn sm" id="mp-sync-now" type="button" ${mp.connected ? "" : "disabled"}>POLL NOW</button>
            </div>
            ${shData ? `
              <div class="dim" style="margin-top:6px;">
                Server Agencies: ${(shData.agencies || []).length} · Shared Relays: ${(shData.objects || []).filter(o => o.is_relay).length} · First-Discoveries: ${(shData.discoveries || []).length}
                ${shData.my_pending_tolls_usd > 0 ? ` · <span class="ok">Pending Tolls: +${fmtMoney(shData.my_pending_tolls_usd)}</span>` : ""}
              </div>
              ${(shData.leaderboard || []).length ? `
                <div style="margin-top:6px;border-top:1px solid var(--rule-soft);padding-top:5px;">
                  ${shData.leaderboard.slice(0, 5).map((r, idx) => `
                    <div class="kv-row" style="font-size:11px;">
                      <span class="k">#${idx + 1} @${escHtml(r.agency_id)}</span>
                      <span class="v">${r.discoveries_count} disc · ${r.relays_online} rel · ${fmtMoney(r.tolls_earned_usd)} tolls</span>
                    </div>`).join("")}
                </div>` : ""}` : ""}
          </div>` : ""}

        <div class="sec-label"><span>ACTIVE RELAY NODES (${relays.length})</span>${!mp.connected ? `<button class="btn sm" id="net-sim-partner" type="button">TEST PARTNER RELAY</button>` : ""}</div>
        ${relays.map(r => `
          <div class="ev-row">
            <div class="h ok">${escHtml(r.vis)} · ${r.rDisc}% DSN Discount</div>
            <div class="d">Owner: ${escHtml(r.own)} · Orbiting ${escHtml(r.parent)}</div>
          </div>`).join("") || `<div class="dim">No public orbital relays deployed yet.</div>`}

        <div class="sec-rule">
          <div class="sec-label"><span>RELAY TOLL REVENUE</span><span class="ok">${fmtMoney(snap.agency.relayTollRev)} earned</span></div>
          <div class="dim">Owned relay satellites generate +$22k/day in passive DSN tolls and cut interplanetary launch overhead across the Solar System.</div>
        </div>
      </div>
    </section>`;

  workspace.querySelector("#net-build-dsn").onclick = () => {
    const r = actions.dispatchAndRefresh({ cmd: "build_dsn" });
    if (r?.ok) { actions.playSignal(); actions.setPrompt(r.msg); }
    else { actions.playAlert(); actions.setPrompt(r?.msg || "Need $18.0M to construct a 70m Deep Space dish."); }
  };
  const spBtn = workspace.querySelector("#net-sim-partner");
  if (spBtn) spBtn.onclick = () => {
    const r = actions.dispatchAndRefresh({ cmd: "simulate_partner_relay" });
    if (r?.msg) { (r.ok ? actions.playSignal : actions.playAlert)(); actions.setPrompt(r.msg); }
  };

  if (!window.ORBIT_STANDALONE) {
    workspace.querySelector("#mp-toggle").onclick = () => {
      actions.playClick();
      const url = workspace.querySelector("#mp-url").value.trim();
      const cs = workspace.querySelector("#mp-cs").value.trim().toUpperCase() || "POS-ALPHA";
      if (!mp.connected && containsProfanity(cs)) {
        actions.playAlert();
        actions.setPrompt("Callsign blocked by profanity filter — choose a clean callsign visible to other players.");
        return;
      }
      actions.toggleSharedSky(!mp.connected, url, cs);
    };
    const ps = workspace.querySelector("#mp-sync-now");
    if (ps) ps.onclick = () => { actions.playClick(); shared.pollOnce(); };
  }
}
