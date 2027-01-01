// 0RB1T v6 — TRAJECT View (Odin 3D Lambert Solver, Hohmann, Mars Slingshot & Aerocapture Planner)

import { escHtml, fmtDur, gTerm } from "../format.js";

const canvasPalette = () => globalThis.OrbitTheme?.getPalette?.() || { bg: "#0a0c0d", ink: "#e8e6e0", inkDim: "#7b8288", signal: "#e27d4c", ok: "#88b594" };

const DESTS = [
  { id: "Moon",      label: "LUNA" },
  { id: "Mars",      label: "MARS" },
  { id: "Ceres",     label: "CERES (BELT)" },
  { id: "Jupiter",   label: "JUPITER" },
  { id: "SLINGSHOT", label: "MARS SLING → JOVE" },
  { id: "Saturn",    label: "SATURN" },
  { id: "Venus",     label: "VENUS" },
];

export function renderTrajectView(workspace, ctx) {
  const { core, ui, actions } = ctx;
  const snap = core.getSnapshot();
  const probes = snap.objects.filter(o => o.alive && o.own === snap.agency.id && o.kind !== "STN" && o.dv > 0);
  if (!probes.some(p => p.id === ui.trajectProbeId) && probes.length) {
    ui.trajectProbeId = probes.slice().sort((a, b) => b.dv - a.dv)[0].id;
  }
  const probe = probes.find(p => p.id === ui.trajectProbeId) || null;
  const plan = core.dispatch({ cmd: "traject_plan", dest: ui.trajectDest, probeId: probe?.id || 0 });

  const useAero = Boolean(ui.trajectAero && plan.supportsAero);
  const reqDv = useAero ? plan.dv1 : plan.totalDv;
  const hasDv = probe && probe.dv >= reqDv;

  workspace.className = "sub-workspace split-wide";
  workspace.innerHTML = `
    <section class="pane">
      <div class="pane-head">
        <span class="title">INTERPLANETARY TRANSFER PLOT</span>
        <span class="meta">${plan.isLambert ? "ODIN 3D LAMBERT" : (plan.mode === "SLINGSHOT" ? "GRAVITY ASSIST" : "HOHMANN")}</span>
      </div>
      <div class="pane-body flush">
        <div style="padding:10px 12px;border-bottom:1px solid var(--rule-soft);">
          <div class="toolbar" style="margin-bottom:0;">
            ${DESTS.map(d => `<button class="btn sm ${ui.trajectDest === d.id ? "on" : ""}" data-tdest="${d.id}" type="button">${d.label}</button>`).join("")}
          </div>
        </div>
        <div style="flex:1;padding:12px;display:flex;flex-direction:column;">
          <canvas class="plot-canvas" id="trj-canvas" style="flex:1;"></canvas>
        </div>
      </div>
    </section>

    <aside class="pane">
      <div class="pane-head"><span class="title">BURN EXECUTION</span><span class="meta">${escHtml(plan.dest.toUpperCase())}</span></div>
      <div class="pane-body">
        <div class="sec-label"><span>SELECT SPACECRAFT</span></div>
        <div class="toolbar">
          <select class="mono-select" id="trj-probe">
            ${probes.length
              ? probes.map(p => `<option value="${p.id}" ${probe && p.id === probe.id ? "selected" : ""}>${escHtml(p.vis)} (${Math.round(p.dv)} m/s Δv · ${escHtml(p.parent)})</option>`).join("")
              : `<option value="0">No agency probes available</option>`}
          </select>
        </div>

        <div class="kv-list">
          <div class="kv-row"><span class="k">Solver</span><span class="v ok">${plan.isLambert ? gTerm("Lambert", "3D Lambert Porkchop") : (plan.mode === "SLINGSHOT" ? "Earth→Mars→Jupiter Slingshot" : gTerm("Hohmann", "Hohmann Two-Burn"))}</span></div>
          ${plan.mode === "SLINGSHOT" ? `<div class="kv-row"><span class="k">Route Total Δv</span><span class="v">${Math.round(plan.totalDv).toLocaleString()} m/s</span></div>` : `<div class="kv-row"><span class="k">Departure Burn (Δv₁)</span><span class="v">${Math.round(plan.dv1).toLocaleString()} m/s</span></div><div class="kv-row"><span class="k">Capture Burn (Δv₂)</span><span class="v ${useAero ? "ok" : ""}">${useAero ? "0 m/s (AEROCAPTURE)" : `${Math.round(plan.dv2).toLocaleString()} m/s`}</span></div>`}
          <div class="kv-row"><span class="k">Required ${gTerm("dv", "Δv")}</span><span class="v ${hasDv ? "ok" : "crit"}">${Math.round(reqDv).toLocaleString()} m/s</span></div>
          <div class="kv-row"><span class="k">Flight Duration (TOF)</span><span class="v">${fmtDur(plan.tofS)}</span></div>
          ${Number.isFinite(plan.departS) && Number.isFinite(plan.arriveS) ? `<div class="kv-row"><span class="k">Lambert launch window</span><span class="v">Depart ${new Date(plan.departS * 1000).toISOString().slice(0, 10)} UTC (in ${fmtDur(Math.max(0, plan.departS - snap.nowS))}) · Arrive ${new Date(plan.arriveS * 1000).toISOString().slice(0, 10)} UTC (in ${fmtDur(Math.max(0, plan.arriveS - snap.nowS))})</span></div>` : ""}
          ${plan.savedDv > 0 ? `<div class="kv-row"><span class="k">Slingshot Savings</span><span class="v ok">-${Math.round(plan.savedDv)} m/s</span></div>` : ""}
        </div>

        ${plan.supportsAero ? `
          <div class="dossier-box">
            <b>${gTerm("Aerocapture")} CORRIDOR:</b>
            ${plan.aeroViable === true
              ? `<span class="ok">Viable (${plan.aeroMinAlt.toFixed(0)}–${plan.aeroMaxAlt.toFixed(0)} km periapsis). Saves ${Math.round(plan.dv2)} m/s capture Δv!</span>`
              : `<span class="sig">${plan.aeroViable === false ? `Probe heat shield (${probe ? Math.round(probe.tps) : 0} kg TPS) too light for safe atmospheric braking — test in LAB or add TPS in LAUNCH.` : "Arrival aerocapture viability was not evaluated by the route solver; conventional capture remains the supported plan."}</span>`}
            <div style="margin-top:8px;">
              <button class="btn sm ${useAero ? "on" : ""}" id="trj-aero-btn" type="button" ${plan.aeroViable ? "" : "disabled"}>${useAero ? "✓ AEROCAPTURE ENABLED" : "USE AEROCAPTURE"}</button>
            </div>
          </div>` : ""}

        <button class="btn cta" id="trj-exec" type="button" ${hasDv ? "" : "disabled"}>
          ${!probe ? "LAUNCH A PROBE FIRST" : (hasDv ? `DISPATCH ${escHtml(probe.vis)} TO ${escHtml(plan.dest.toUpperCase())}` : `NEED ${Math.round(reqDv - probe.dv)} MORE m/s Δv`)}
        </button>
        ${!hasDv ? `<div class="dim" style="margin:6px 0;">${probe ? `${escHtml(probe.vis)} is short by ${Math.round(Math.max(0, reqDv - probe.dv))} m/s; select a higher-Δv craft or add propellant in LAUNCH.` : "No alive owned craft with remaining propellant. Build or refuel a probe in LAUNCH."}</div><button class="btn sm signal" id="trj-to-launch" type="button" style="width:100%;margin-top:6px;">DESIGN HIGHER-Δv PROBE IN LAUNCH BAY ▸</button>` : ""}
      </div>
    </aside>`;

  // Draw crisp monochrome orbital transfer diagram
  const cv = workspace.querySelector("#trj-canvas");
  if (cv) {
    const w = cv.clientWidth || 520;
    const h = cv.clientHeight || 340;
    cv.width = w; cv.height = h;
    const g = cv.getContext("2d");
    const pal = canvasPalette();
    g.fillStyle = pal.bg;
    g.fillRect(0, 0, w, h);

    const cx = w * 0.5, cy = h * 0.52;
    const maxR = Math.min(w, h) * 0.40;
    const ratio = Math.max(0.18, Math.min(0.85, Math.sqrt(Math.min(plan.r1, plan.r2) / Math.max(plan.r1, plan.r2))));
    const rIn = plan.r1 < plan.r2 ? maxR * ratio : maxR;
    const rOut = plan.r1 < plan.r2 ? maxR : maxR * ratio;

    // Origin & target orbits
    g.strokeStyle = "rgba(140,146,150,0.4)";
    g.lineWidth = 1;
    g.beginPath(); g.arc(cx, cy, rIn, 0, Math.PI * 2); g.stroke();
    g.beginPath(); g.arc(cx, cy, rOut, 0, Math.PI * 2); g.stroke();

    // Transfer ellipse half-arc
    const aT = (rIn + rOut) * 0.5;
    const cT = (rOut - rIn) * 0.5;
    const bT = Math.sqrt(Math.max(10, aT * aT - cT * cT));
    g.strokeStyle = pal.signal;
    g.lineWidth = 2;
    g.setLineDash([6, 4]);
    g.beginPath();
    g.ellipse(cx + (plan.r1 < plan.r2 ? cT : -cT), cy, aT, bT, 0, Math.PI, Math.PI * 2);
    g.stroke();
    g.setLineDash([]);

    // Central body
    g.fillStyle = plan.parent === "Sun" ? "#f3e8c8" : "#8cb4c8";
    g.beginPath(); g.arc(cx, cy, 8, 0, Math.PI * 2); g.fill();

    // Departure & Arrival nodes
    g.fillStyle = pal.ok;
    g.beginPath(); g.arc(cx - rIn, cy, 5, 0, Math.PI * 2); g.fill();
    g.fillStyle = pal.signal;
    g.beginPath(); g.arc(cx + rOut, cy, 5, 0, Math.PI * 2); g.fill();

    g.fillStyle = pal.ink;
    g.font = '11px ui-monospace, Consolas, monospace';
    g.fillText(`ORIGIN (${plan.parent === "Sun" ? "EARTH" : "LEO"})`, cx - rIn - 24, cy + 18);
    g.fillText(`ARRIVAL (${plan.dest.toUpperCase()})`, cx + rOut - 40, cy + 18);
    g.fillStyle = pal.inkDim;
    g.fillText(`TOF: ${fmtDur(plan.tofS)} · TOTAL Δv: ${Math.round(reqDv).toLocaleString()} m/s`, 14, 22);
  }

  workspace.querySelectorAll("[data-tdest]").forEach(b => {
    b.onclick = () => { actions.playClick(); ui.trajectDest = b.dataset.tdest; ui.trajectAero = false; actions.render(); };
  });
  workspace.querySelector("#trj-probe").onchange = e => { ui.trajectProbeId = Number(e.target.value); actions.render(); };
  const ab = workspace.querySelector("#trj-aero-btn");
  if (ab) ab.onclick = () => { actions.playClick(); ui.trajectAero = !ui.trajectAero; actions.render(); };
  const tl = workspace.querySelector("#trj-to-launch");
  if (tl) tl.onclick = () => { actions.playClick(); actions.navigateTo("launch"); };

  workspace.querySelector("#trj-exec").onclick = () => {
    if (!probe || !hasDv) return;
    const r = actions.dispatchAndRefresh({
      cmd: "queue_command",
      probeId: probe.id,
      kind: "TRANSFER",
      destBody: plan.dest,
      tof: plan.tofS,
      dv1: plan.dv1,
      dv2: useAero ? 0 : plan.dv2,
      useAerocapture: useAero,
    });
    if (r?.ok) { actions.playSignal(); actions.setPrompt(r.msg); }
    else { actions.playAlert(); actions.setPrompt(r?.msg || "Transfer rejected."); }
  };
}
