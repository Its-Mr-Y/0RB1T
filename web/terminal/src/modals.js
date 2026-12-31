// 0RB1T v6 — Workstation Modals (Handover, Shift Guide, Return Digest, System Settings)

import { escHtml, fmtDur, fmtMoney } from "./format.js";

function spawnModal(id, innerHtml) {
  document.getElementById(id)?.remove();
  const ov = document.createElement("div");
  ov.className = "modal-backdrop";
  ov.id = id;
  ov.innerHTML = `<div class="modal-card">${innerHtml}</div>`;
  document.body.appendChild(ov);
  const close = () => {
    ov.classList.add("hidden");
    setTimeout(() => ov.remove(), 180);
  };
  ov.onclick = ev => { if (ev.target === ov) close(); };
  return { ov, close };
}

export function showHandoverModal(onEnter) {
  const { ov, close } = spawnModal("handover-modal", `
    <div class="hk">PRECISION ORBITAL SYSTEMS // WORKSTATION v6 · ODIN WASM CORE</div>
    <div class="ht">SHIFT B HANDOVER BRIEFING</div>
    <div class="hl">You are taking over Deep Space Tracking Station 01. Over 1,540 objects — commercial satellites, tumbling derelicts, main-belt asteroids, comets, and unidentified tracks — are physically simulated in real time by the unified Odin orbital core.</div>
    <ul class="handover-bullets">
      <li><b>1. TRACK &amp; CLASSIFY:</b> Click any track in 3D or the Shift B Watchlist to inspect live RF telemetry, eclipse state, and J2 precession, then start an Observation or Assay pass.</li>
      <li><b>2. EARNED DEEP SPACE:</b> Commercial tugs only operate around Earth and Luna. Beyond Luna, you must design and launch your own spacecraft (use your <b>-$1.00M First-Launch Grant</b>).</li>
      <li><b>3. ORBIT LAB &amp; REAL SKY:</b> Dry-run spacecraft or real CelesTrak/NASA targets (ISS, JWST, Apophis) inside the in-workstation <b>LAB</b> console with zero risk to agency funds.</li>
    </ul>
    <div class="modal-actions">
      <button class="btn cta" id="ho-enter" type="button">ASSUME SHIFT B COMMAND ▸</button>
    </div>`);
  ov.querySelector("#ho-enter").onclick = () => {
    close();
    onEnter?.();
  };
}

export function showGuideModal() {
  const { ov, close } = spawnModal("guide-modal", `
    <div class="hk">0RB1T v6 // OPERATOR QUICK-REFERENCE</div>
    <div class="ht">WORKSTATION SHIFT GUIDE</div>
    <ul class="handover-bullets">
      <li><b>TRACK:</b> Interactive 3D orbital viewport. Drag to orbit, scroll/pinch to zoom, single-tap to inspect, double-tap to follow closely.</li>
      <li><b>OPS (Fleet / Transfers / Launch / Network):</b> Command your probes, run 3D Lambert + aerocapture plans, assemble modular spacecraft, and join the Shared Persistent Sky.</li>
      <li><b>LAB (Orbit Lab Console):</b> Zero-cost physics workbench. Load any fleet craft, blueprint, or real satellite (ISS, Hubble, JWST, Apophis) and stress-test J2 precession, solar-storm drag, eclipse battery margins, radiation dose, and aerocapture.</li>
      <li><b>AGENCY &amp; RECORDS:</b> Accept contracts, upgrade STN-ORBITAL-1 with solar arrays &amp; refineries (+$65k/d), hire specialists, and broker calibrated science packages in SPECTRA.</li>
      <li><b>KEYS:</b> <code>1-9</code> switch views, <code>0</code> Mission Ctrl, <code>Space</code> pause/play, <code>F</code> follow target, <code>Esc</code> exit follow.</li>
    </ul>
    <div class="modal-actions">
      <button class="btn cta" id="gd-close" type="button">RETURN TO CONSOLE</button>
    </div>`);
  ov.querySelector("#gd-close").onclick = close;
}

export function showReturnDigestModal(digest) {
  if (!digest || digest.elapsedS < 600) return;
  const { ov, close } = spawnModal("digest-modal", `
    <div class="hk">PERSISTENT UNIVERSE // SHIFT RETURN DIGEST</div>
    <div class="ht">WHILE YOU WERE AWAY (${fmtDur(digest.elapsedS)})</div>
    <div class="kv-list">
      <div class="kv-row"><span class="k">Operations Completed</span><span class="v ok">${digest.opsCompleted}</span></div>
      <div class="kv-row"><span class="k">Passive Income Earned</span><span class="v ok">+${fmtMoney(digest.passive)}</span></div>
      <div class="kv-row"><span class="k">Station &amp; Staff Burn</span><span class="v dim">-${fmtMoney(digest.burn)}</span></div>
      <div class="kv-row"><span class="k">Net Treasury Change</span><span class="v ${digest.netFunds >= 0 ? "ok" : "sig"}">${digest.netFunds >= 0 ? "+" : ""}${fmtMoney(digest.netFunds)}</span></div>
      <div class="kv-row"><span class="k">New Universe Events</span><span class="v">${digest.newEvents}</span></div>
    </div>
    <div class="modal-actions">
      <button class="btn cta" id="dig-ok" type="button">ACKNOWLEDGE DIGEST</button>
    </div>`);
  ov.querySelector("#dig-ok").onclick = close;
}

export function showSettingsModal(hooks) {
  const audio = globalThis.OrbitAudio;
  const audioOn = Boolean(audio?.isOn?.());
  const snap = hooks.getSnapshot();
  const { ov, close } = spawnModal("sys-modal", `
    <div class="hk">0RB1T ${escHtml(snap.version)} // SYSTEM &amp; SAVE CONTROLS</div>
    <div class="ht">WORKSTATION SETTINGS</div>
    <div class="kv-list">
      <div class="kv-row"><span class="k">Simulation Core</span><span class="v ok">Odin WebAssembly (0rb1t-core.wasm)</span></div>
      <div class="kv-row"><span class="k">Active Agency</span><span class="v">${escHtml(snap.agency.id)} · Seed #${snap.seed}</span></div>
      <div class="kv-row"><span class="k">Tracked Objects</span><span class="v">${snap.objects.filter(o => o.alive).length.toLocaleString()}</span></div>
      <div class="kv-row"><span class="k">Synthesized Telemetry Audio</span><span class="v">${audioOn ? "ENABLED" : "MUTED"}</span></div>
    </div>
    <div class="toolbar" style="margin:12px 0;">
      <button class="btn ${audioOn ? "on" : ""}" id="sys-audio" type="button" style="flex:1;">${audioOn ? "MUTE AUDIO" : "ENABLE AUDIO"}</button>
      <button class="btn" id="sys-export" type="button" style="flex:1;">DOWNLOAD SAVE JSON</button>
    </div>
    <div class="sec-rule">
      <div class="sec-label"><span>FACTORY RESET LOCAL AGENCY</span><span class="dim">DESTRUCTIVE</span></div>
      <div class="dim" style="font-size:11px;margin-bottom:6px;">Type <b>RESET</b> below to re-seed a fresh Solar System from scratch.</div>
      <div class="toolbar" style="margin-bottom:0;">
        <input class="search" id="sys-reset-in" placeholder="Type RESET to confirm">
        <button class="btn danger" id="sys-reset-btn" type="button" disabled>RESET SAVE</button>
      </div>
    </div>
    <div class="modal-actions" style="margin-top:14px;">
      <button class="btn" id="sys-close" type="button">CLOSE</button>
    </div>`);

  ov.querySelector("#sys-close").onclick = close;
  ov.querySelector("#sys-audio").onclick = () => {
    const next = audio?.toggle?.();
    const b = ov.querySelector("#sys-audio");
    b.textContent = next ? "MUTE AUDIO" : "ENABLE AUDIO";
    b.classList.toggle("on", Boolean(next));
  };
  ov.querySelector("#sys-export").onclick = () => hooks.downloadSave();
  const inp = ov.querySelector("#sys-reset-in");
  const rbtn = ov.querySelector("#sys-reset-btn");
  inp.oninput = () => { rbtn.disabled = inp.value.trim().toUpperCase() !== "RESET"; };
  rbtn.onclick = () => {
    if (inp.value.trim().toUpperCase() !== "RESET") return;
    close();
    hooks.factoryReset();
  };
}
