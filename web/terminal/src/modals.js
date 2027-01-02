// 0RB1T v6 — Workstation Modals (Handover, Shift Guide, Return Digest, System Settings)

import { escHtml, fmtDur, fmtMoney } from "./format.js";

let activeModal = null;
export function hasActiveModal() { return Boolean(activeModal?.ov?.isConnected); }
export function closeActiveModal() { activeModal?.close(); }

function spawnModal(id, innerHtml, options = {}) {
  document.getElementById(id)?.remove();
  const previousFocus = document.activeElement;
  const ov = document.createElement("div");
  ov.className = "modal-backdrop";
  ov.id = id;
  ov.innerHTML = `<div class="modal-card" role="dialog" aria-modal="true" tabindex="-1" aria-labelledby="${id}-title">${innerHtml}</div>`;
  document.body.appendChild(ov);
  let closed = false;
  const close = () => {
    if (closed) return;
    closed = true;
    if (activeModal?.ov === ov) activeModal = null;
    ov.classList.add("hidden");
    setTimeout(() => ov.remove(), 180);
    if (previousFocus?.isConnected) previousFocus.focus();
  };
  activeModal = { ov, close };
  const acknowledge = () => {
    if (options.onDismiss) options.onDismiss();
    else close();
  };
  ov.onclick = ev => { if (ev.target === ov) acknowledge(); };
  ov.onkeydown = ev => {
    if (ev.key === "Escape") { ev.preventDefault(); ev.stopPropagation(); acknowledge(); return; }
    if (ev.key !== "Tab") return;
    const items = [...ov.querySelectorAll('button:not([disabled]), input:not([disabled]), select:not([disabled]), [href], [tabindex]:not([tabindex="-1"])')];
    if (!items.length) { ev.preventDefault(); return; }
    const first = items[0], last = items[items.length - 1];
    if (ev.shiftKey && (document.activeElement === first || document.activeElement === ov.querySelector(".modal-card"))) { ev.preventDefault(); last.focus(); }
    else if (!ev.shiftKey && document.activeElement === last) { ev.preventDefault(); first.focus(); }
  };
  const card = ov.querySelector(".modal-card");
  (ov.querySelector(".btn.cta:not([disabled])") || ov.querySelector("button:not([disabled])") || card).focus();
  return { ov, close };
}

export function showHandoverModal(onEnter) {
  let acknowledged = false;
  const enter = audio => {
    if (acknowledged) return;
    acknowledged = true;
    globalThis.OrbitAudio?.setEnabled?.(audio);
    close();
    onEnter?.({ audio });
  };
  const { ov, close } = spawnModal("handover-modal", `
    <div class="hk">PRECISION ORBITAL SYSTEMS // WORKSTATION v9</div>
    <div class="ht" id="handover-modal-title">SHIFT B HANDOVER</div>
    <p><b>Step 1:</b> Open <b>LAUNCH BAY</b> to build, name, and launch your first satellite before taking agency missions. ORBI’s <b>BUILD &amp; NAME SATELLITE</b> button guides you straight there.</p>
    <ul class="handover-bullets">
      <li>You start with <b>0 ships</b> and a <b>$1.00M First-Launch Grant credit</b> toward your first satellite.</li>
      <li><b>Heads up:</b> Other players in the universe can see your satellite's name — keep callsigns clean.</li>
      <li><b>1:1 Persistent Universe:</b> Every scan, launch, and transfer runs on the same real-time UTC clock for all players (and keeps progressing while your tab is closed).</li>
      <li>Tap to select; double-tap to follow closely. Drag the bottom <b>±3h Orbit Preview</b> or open <b>LAB</b> to look ahead without altering live time.</li>
    </ul>
    <div class="modal-actions">
      <button class="btn cta" id="ho-audio-on" type="button">ENTER · AUDIO ON</button>
      <button class="btn" id="ho-silent" type="button">ENTER · SILENT</button>
    </div>`, { onDismiss: () => enter(false) });
  ov.querySelector("#ho-audio-on").onclick = () => enter(true);
  ov.querySelector("#ho-silent").onclick = () => enter(false);
}

export function showGuideModal() {
  const { ov, close } = spawnModal("guide-modal", `
    <div class="hk">0RB1T v9 // OPERATOR QUICK-REFERENCE</div>
    <div class="ht" id="guide-modal-title">WORKSTATION SHIFT GUIDE</div>
    <ul class="handover-bullets">
      <li><b>TRACK:</b> Interactive 3D orbital viewport. Drag to orbit, scroll/pinch to zoom, single-tap to inspect, double-tap to follow closely.</li>
      <li><b>OPS (Fleet / Transfers / Launch / Network):</b> Command your probes, run 3D Lambert + aerocapture plans, assemble modular spacecraft, and join the Shared Persistent Sky.</li>
      <li><b>LAB (Orbit Lab Console):</b> Zero-cost physics workbench. Load any fleet craft, blueprint, or real satellite (ISS, Hubble, JWST, Apophis) and stress-test J2 precession, solar-storm drag, eclipse battery margins, radiation dose, and aerocapture.</li>
      <li><b>AGENCY &amp; RECORDS:</b> Accept contracts, upgrade STN-ORBITAL-1 with solar arrays &amp; refineries (+$65k/d), hire specialists, and broker calibrated science packages in SPECTRA.</li>
      <li><b>KEYS:</b> <code>1</code> TRACK, <code>2</code> LAB, <code>3</code> CATLOG, <code>4</code> FLIGHT, <code>5</code> TRAJECT, <code>6</code> SPECTRA, <code>7</code> LAUNCH, <code>8</code> NETWORK, <code>9</code> AGENCY; ARCHIVE is in the dock. <code>0</code> toggles Mission/Guided surface, <code>F</code> follow target, <code>Esc</code> exit follow.</li>
    </ul>
    <div class="modal-actions">
      <button class="btn cta" id="gd-close" type="button">RETURN TO CONSOLE</button>
    </div>`);
  ov.querySelector("#gd-close").onclick = close;
}

export function showReturnDigestModal(digest, snap) {
  if (!digest || digest.elapsedS < 600) return;
  const { ov, close } = spawnModal("digest-modal", `
    <div class="hk">PERSISTENT UNIVERSE // SHIFT RETURN DIGEST</div>
    <div class="ht" id="digest-modal-title">WHILE YOU WERE AWAY (${fmtDur(digest.elapsedS)})</div>
    <div class="kv-list">
      <div class="kv-row"><span class="k">Operations Completed</span><span class="v ok">${digest.opsCompleted}</span></div>
      <div class="kv-row"><span class="k">Passive Income Earned</span><span class="v ok">+${fmtMoney(digest.passive)}</span></div>
      <div class="kv-row"><span class="k">Station &amp; Staff Burn</span><span class="v dim">-${fmtMoney(digest.burn)}</span></div>
      <div class="kv-row"><span class="k">Net Treasury Change</span><span class="v ${digest.netFunds >= 0 ? "ok" : "sig"}">${digest.netFunds >= 0 ? "+" : ""}${fmtMoney(digest.netFunds)}</span></div>
      <div class="kv-row"><span class="k">New Universe Events</span><span class="v">${digest.newEvents}</span></div>
    </div>
    ${(snap?.events || digest.events || []).filter(ev => !ev.historical).slice(-5).reverse().map(ev => `<div class="dim" style="margin-top:5px;">[${escHtml(ev.kind || "EVENT")}] ${escHtml(ev.headline || "Shift event")}</div>`).join("")}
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
    <div class="ht" id="sys-modal-title">WORKSTATION SETTINGS</div>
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
    ${!window.ORBIT_STANDALONE ? `
    <div class="toolbar" style="margin:0 0 12px;">
      <a class="btn signal" id="sys-dl-apk" href="../0RB1T.apk" download="0RB1T-${escHtml(snap.version)}.apk" style="flex:1;text-align:center;text-decoration:none;">DOWNLOAD ANDROID APK (${escHtml(snap.version)}) ↓</a>
    </div>` : ""}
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
