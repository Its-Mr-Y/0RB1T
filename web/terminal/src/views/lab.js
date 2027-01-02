// 0RB1T v6 — ORBIT LAB (In-Workstation Flight Dynamics & Simulation Console)
// Pure read-only physics dry-run powered directly by `lab_simulate` inside `0rb1t-core.wasm`.
// Test agency spacecraft blueprints OR real-world CelesTrak/NASA targets under live J2/drag/eclipse/rad/aerocapture conditions.

import { escHtml, gTerm } from "../format.js";

const LAB_PRESETS = [
  { id: "iss",     label: "ISS (420 km LEO)",     parent: "Earth",   altKm: 420,     ecc: 0.0005, incDeg: 51.64, massKg: 420000, areaM2: 1800, powerSource: "Solar",   powerW: 120000, batteryWh: 85000, radHardening: 0.25, heatShieldKg: 0,   kp: 5.0, days: 90 },
  { id: "hubble",  label: "HUBBLE (525 km)",      parent: "Earth",   altKm: 525,     ecc: 0.0003, incDeg: 28.47, massKg: 11110,  areaM2: 42,   powerSource: "Solar",   powerW: 2800,   batteryWh: 4800,  radHardening: 0.35, heatShieldKg: 0,   kp: 4.0, days: 180 },
  { id: "sso",     label: "SUN-SYNC SSO (650km)", parent: "Earth",   altKm: 650,     ecc: 0.001,  incDeg: 98.0,  massKg: 850,    areaM2: 12,   powerSource: "Solar",   powerW: 3200,   batteryWh: 1600,  radHardening: 0.30, heatShieldKg: 0,   kp: 3.0, days: 120 },
  { id: "mars_ac", label: "MARS AEROCAPTURE",     parent: "Mars",    altKm: 650,     ecc: 0.12,   incDeg: 32.0,  massKg: 1650,   areaM2: 20,   powerSource: "Solar",   powerW: 4800,   batteryWh: 2200,  radHardening: 0.40, heatShieldKg: 260, kp: 3.0, days: 60 },
  { id: "europa",  label: "EUROPA RADIATION RUN", parent: "Jupiter", altKm: 600000,  ecc: 0.04,   incDeg: 4.0,   massKg: 2400,   areaM2: 26,   powerSource: "RTG",     powerW: 650,    batteryWh: 3200,  radHardening: 0.70, heatShieldKg: 0,   kp: 3.0, days: 90 },
  { id: "titan",   label: "TITAN AEROBRAKE",      parent: "Titan",   altKm: 900,     ecc: 0.15,   incDeg: 65.0,  massKg: 1900,   areaM2: 22,   powerSource: "RTG",     powerW: 520,    batteryWh: 2400,  radHardening: 0.45, heatShieldKg: 320, kp: 2.0, days: 60 },
];

const canvasPalette = () => globalThis.OrbitTheme?.getPalette?.() || { bg: "#0a0c0d", ink: "#e8e6e0", inkDim: "#7b8288", signal: "#e27d4c", ok: "#88b594" };

const LAB_BODIES = ["Earth", "Moon", "Mars", "Jupiter", "Europa", "Saturn", "Titan", "Venus", "Mercury"];

function meter(label, valText, pct, cls = "") {
  const clamped = Math.max(0, Math.min(100, Math.round(pct)));
  return `
    <div class="bar-wrap">
      <div class="bar-fill ${cls}" style="width:${clamped}%;"></div>
      <div class="bar-txt"><span>${label}</span><span>${valText}</span></div>
    </div>`;
}

export function renderLabView(workspace, ctx) {
  const { core, ui, actions } = ctx;
  const snap = core.getSnapshot();
  const bodies = core.getBodies();
  const cfg = ui.labCfg;

  // Query live physics dry-run directly from Odin WASM (zero agency side effects!)
  const rep = core.dispatch({
    cmd: "lab_simulate",
    parent: cfg.parent,
    altKm: cfg.altKm,
    ecc: cfg.ecc,
    incDeg: cfg.incDeg,
    massKg: cfg.massKg,
    areaM2: cfg.areaM2,
    powerSource: cfg.powerSource,
    powerW: cfg.powerW,
    batteryWh: cfg.batteryWh,
    radHardening: cfg.radHardening,
    heatShieldKg: cfg.heatShieldKg,
    kp: cfg.kp,
    days: cfg.days,
  });

  const myFleet = snap.objects.filter(o => o.alive && o.own === snap.agency.id);
  const realObjs = (core.getRealSkyCatalog().objects || []);

  const dragStatus = rep.reentered ? "RE-ENTERED" : (rep.altLossKm > 25 ? "HIGH DECAY" : "STABLE");
  const dragCls = rep.reentered ? "crit" : (rep.altLossKm > 25 ? "sig" : "ok");
  const batCls = rep.batteryMinPct < 20 ? "crit" : (rep.batteryMinPct < 45 ? "sig" : "ok");
  const radCls = rep.radFaultRisk ? "crit" : (rep.radTotalKrad > 12 ? "sig" : "ok");
  const highDecay = !rep.reentered && rep.altLossKm > 25;
  const overallOk = !rep.reentered && !highDecay && !rep.radFaultRisk && rep.batteryMinPct >= 20;
  const overallLabel = rep.reentered
    ? "DESIGN HAZARD · REENTRY"
    : (highDecay ? "CAUTION · HIGH ORBITAL DECAY" : (overallOk ? "PASSES ENVELOPE" : "DESIGN HAZARD"));

  workspace.className = "workspace split-even";
  workspace.innerHTML = `
    <section class="pane">
      <div class="pane-head">
        <span class="title">ORBIT LAB // FLIGHT DYNAMICS WORKBENCH</span>
        <span class="meta">DRY-RUN · $0 RISK · ODIN WASM</span>
      </div>
      <div class="pane-body">
        <div class="lead-card" style="margin-bottom:10px;">
          <div class="lead-top">
            <span class="lead-name">${escHtml(cfg.label || "CUSTOM TEST PROFILE")}</span>
            <span class="status-pill ${overallOk ? "ok" : (highDecay ? "sig" : "crit")}">${overallLabel}</span>
          </div>
          ${cfg.heliocentricDisclosure ? `<div class="status-pill sig">DISCLOSURE · SUN-ORBIT TARGET; EARTH-EQUIVALENT 1 AU THERMAL/RADIATION TEST, NOT AN EARTH ORBIT</div>` : ""}
          ${cfg.estimatedHardware ? `<div class="status-pill sig">ESTIMATED HARDWARE DEFAULTS · MASS, AREA, AND POWER NOT FULLY PROVIDED</div>` : ""}
          <div class="lead-meta">Isolated aerospace physics console inside Station 01. Stress-test your agency blueprints or live CelesTrak/NASA targets against real J2 precession, geomagnetic drag, eclipse batteries, radiation belts, and Sutton-Graves aerocapture.</div>
          <div class="toolbar" style="margin-bottom:0;">
            <select class="mono-select" id="lab-import">
              <option value="">LOAD REAL-SKY / FLEET CRAFT…</option>
              <optgroup label="AGENCY FLEET">
                ${myFleet.map(o => `<option value="fleet:${o.id}">${escHtml(o.vis)} (${escHtml(o.parent)})</option>`).join("")}
              </optgroup>
              <optgroup label="REAL-WORLD SKY">
                ${realObjs.map(ro => `<option value="real:${escHtml(ro.id)}">REAL · ${escHtml(ro.name)} (${escHtml(ro.parent)})</option>`).join("")}
              </optgroup>
            </select>
            <button class="btn sm signal" id="lab-to-launch" type="button">SEND TO LAUNCH BAY ▸</button>
          </div>
        </div>

        <div class="sec-label"><span>SCENARIO PRESETS</span><span class="dim">REAL-WORLD CONDITIONS</span></div>
        <div class="toolbar">
          ${LAB_PRESETS.map(p => `<button class="btn sm" data-lab-pre="${p.id}" type="button">${p.label}</button>`).join("")}
        </div>

        <div class="sec-rule">
          <div class="sec-label"><span>ORBITAL ELEMENTS &amp; SPACE WEATHER</span></div>
          <div class="toolbar">
            <select class="mono-select" id="lab-parent">
              ${LAB_BODIES.map(b => `<option value="${b}" ${cfg.parent === b ? "selected" : ""}>Central Body: ${b}</option>`).join("")}
            </select>
            <select class="mono-select" id="lab-pwr-src">
              ${["Solar", "RTG", "Fission"].map(p => `<option value="${p}" ${cfg.powerSource === p ? "selected" : ""}>Power: ${p}</option>`).join("")}
            </select>
          </div>

          <div class="range-row">
            <div class="range-head"><span>Semi-Major Altitude</span><b>${Math.round(cfg.altKm).toLocaleString()} km</b></div>
            <input class="mono-range" id="lab-alt" type="range" min="180" max="${cfg.parent === "Jupiter" ? 1600000 : (cfg.parent === "Saturn" ? 1000000 : Math.max(45000, Math.round(cfg.altKm)))}" step="${cfg.parent === "Jupiter" || cfg.parent === "Saturn" ? 5000 : 20}" value="${cfg.altKm}">
          </div>
          <div class="range-row">
            <div class="range-head"><span>Inclination (${gTerm("J2")} SSO @ 98°)</span><b>${cfg.incDeg.toFixed(1)}°</b></div>
            <input class="mono-range" id="lab-inc" type="range" min="0" max="180" step="0.5" value="${cfg.incDeg}">
          </div>
          <div class="range-row">
            <div class="range-head"><span>Eccentricity</span><b>${cfg.ecc.toFixed(3)}</b></div>
            <input class="mono-range" id="lab-ecc" type="range" min="0" max="0.80" step="0.005" value="${cfg.ecc}">
          </div>
          <div class="range-row">
            <div class="range-head"><span>${gTerm("Kp", "Geomagnetic Storm Kp")} (Drag &amp; RF)</span><b>Kp ${cfg.kp.toFixed(1)} (${rep.dragMult.toFixed(2)}× drag)</b></div>
            <input class="mono-range" id="lab-kp" type="range" min="1" max="9" step="0.5" value="${cfg.kp}">
          </div>
          <div class="range-row">
            <div class="range-head"><span>Simulation Horizon</span><b>${Math.round(cfg.days)} days</b></div>
            <input class="mono-range" id="lab-days" type="range" min="7" max="365" step="7" value="${cfg.days}">
          </div>
        </div>

        <div class="sec-rule">
          <div class="sec-label"><span>SPACECRAFT HARDWARE PARAMETERS</span></div>
          <div class="range-row">
            <div class="range-head"><span>Wet Mass</span><b id="lab-mass-readout">${Math.round(cfg.massKg).toLocaleString()} kg</b></div>
            <input class="mono-range" id="lab-mass" type="range" min="150" max="${Math.max(20000, Math.ceil(cfg.massKg * 1.25))}" step="50" value="${cfg.massKg}">
            <input class="search" id="lab-mass-number" aria-label="Wet mass in kilograms" type="number" min="150" value="${cfg.massKg}">
          </div>
          <div class="range-row"><div class="range-head"><span>Cross-Section Area (m²)</span><b id="lab-area-readout">${cfg.areaM2}</b></div><input class="search" id="lab-area" type="number" min="0.1" step="0.1" value="${cfg.areaM2}"></div>
          <div class="range-row"><div class="range-head"><span>Power Output</span><b>${Math.round(cfg.powerW).toLocaleString()} W</b></div>
          </div>
          <div class="range-row">
            <div class="range-head"><span>Battery Capacity (${gTerm("Eclipse")})</span><b>${Math.round(cfg.batteryWh).toLocaleString()} Wh</b></div>
            <input class="mono-range" id="lab-bat" type="range" min="200" max="12000" step="100" value="${Math.min(12000, cfg.batteryWh)}">
          </div>
          <div class="range-row">
            <div class="range-head"><span>Radiation Hardening</span><b>${Math.round(cfg.radHardening * 100)}%</b></div>
            <input class="mono-range" id="lab-rad" type="range" min="0" max="90" step="5" value="${Math.round(cfg.radHardening * 100)}">
          </div>
          <div class="range-row">
            <div class="range-head"><span>${gTerm("Aerocapture", "TPS Heat Shield Mass")}</span><b>${Math.round(cfg.heatShieldKg)} kg</b></div>
            <input class="mono-range" id="lab-tps" type="range" min="0" max="600" step="20" value="${cfg.heatShieldKg}">
          </div>
        </div>
      </div>
    </section>

    <section class="pane" id="lab-report">
      <div class="pane-head">
        <span class="title">LIVE SIMULATION REPORT</span>
        <span class="meta">${escHtml(cfg.parent.toUpperCase())} · ${Math.round(cfg.days)}D PROPAGATION</span>
      </div>
      <div class="pane-body">
        <canvas class="plot-canvas" id="lab-plot" style="height:210px;min-height:190px;margin-bottom:12px;"></canvas>

        <div class="sec-label"><span>SURVIVAL ENVELOPE TELEMETRY</span><span class="${overallOk ? "ok" : "crit"}">${overallOk ? "ALL NOMINAL" : "ACTION REQUIRED"}</span></div>
        ${meter("ORBITAL DRAG & DECAY", `${dragStatus} (-${rep.altLossKm.toFixed(1)} km)`, rep.reentered ? 100 : Math.min(100, rep.altLossKm * 1.5), dragCls)}
        ${meter("ECLIPSE BATTERY FLOOR", `${rep.batteryMinPct.toFixed(1)}% min charge`, rep.batteryMinPct, batCls)}
        ${meter("CUMULATIVE RADIATION", `${rep.radTotalKrad.toFixed(2)} / 30.0 krad`, (rep.radTotalKrad / 30) * 100, radCls)}

        <div class="kv-list" style="margin-top:12px;">
          <div class="kv-row"><span class="k">Orbital Period</span><span class="v">${rep.periodMin >= 2880 ? `${(rep.periodMin / 1440).toFixed(2)} days` : `${rep.periodMin.toFixed(2)} min`}</span></div>
          <div class="kv-row"><span class="k">${gTerm("J2")} Nodal Precession (Ω̇)</span><span class="v ${Math.abs(rep.j2LanDegDay - 0.9856) < 0.15 ? "ok" : ""}">${rep.j2LanDegDay.toFixed(3)} °/day${Math.abs(rep.j2LanDegDay - 0.9856) < 0.15 ? " (SSO!)" : ""}</span></div>
          <div class="kv-row"><span class="k">${gTerm("J2")} Apsidal Rotation (ω̇)</span><span class="v">${rep.j2ArgpDegDay.toFixed(3)} °/day</span></div>
          <div class="kv-row"><span class="k">Estimated Orbital Lifetime</span><span class="v ${rep.lifetimeDays < 90 ? "crit" : "ok"}">${rep.lifetimeDays >= 99999 ? "> 270 years" : `${rep.lifetimeDays.toFixed(1)} days`}</span></div>
          <div class="kv-row"><span class="k">Umbra Eclipse Fraction</span><span class="v">${(rep.eclipseFrac * 100).toFixed(1)}% of orbit · ${rep.solarFlux.toFixed(0)} W/m²</span></div>
          <div class="kv-row"><span class="k">Equilibrium Thermal Bus</span><span class="v">${rep.eqTempK.toFixed(0)} K (${(rep.eqTempK - 273.15).toFixed(0)} °C)</span></div>
          <div class="kv-row"><span class="k">Radiation Dose Rate</span><span class="v ${radCls}">${rep.radKradDay.toFixed(3)} krad/day (${rep.radFaultRisk ? "FAULT RISK!" : "SAFE"})</span></div>
          <div class="kv-row"><span class="k">${gTerm("Aerocapture")} Corridor</span><span class="v ${rep.aeroViable ? "ok" : "dim"}">${rep.aeroViable ? `${rep.aeroMinAlt.toFixed(0)}–${rep.aeroMaxAlt.toFixed(0)} km periapsis` : "Not viable (add TPS or choose atmospheric body)"}</span></div>
        </div>

        <div class="dossier-box">
          <b>ENGINEERING VERDICT:</b>
          ${rep.reentered ? `<span class="crit">Spacecraft burns up before day ${Math.round(cfg.days)} under Kp ${cfg.kp.toFixed(1)} drag — raise altitude or lower area-to-mass ratio.</span>` : ""}
          ${!rep.reentered && rep.radFaultRisk ? `<span class="crit">Radiation dose exceeds 30 krad electronics threshold — raise Radiation Hardening above ${Math.min(90, Math.round(cfg.radHardening * 100 + 25))}%.</span>` : ""}
          ${!rep.reentered && highDecay ? `<span class="sig">High orbital decay: reduce cross-section area or raise the orbit before relying on this mission envelope.</span>` : ""}
          ${!rep.reentered && !rep.radFaultRisk && rep.batteryMinPct < 20 ? `<span class="sig">Battery drops below 20% in planetary umbra — increase Battery Wh or switch to RTG power.</span>` : ""}
          ${overallOk ? `<span class="ok">Bus survives ${Math.round(cfg.days)}-day mission envelope around ${escHtml(cfg.parent)} with healthy thermal, power, drag, and radiation margins.</span>` : ""}
        </div>
      </div>
    </section>`;

  // Draw live altitude decay + eclipse shadow schematic on lab-plot canvas
  const cv = workspace.querySelector("#lab-plot");
  if (cv) {
    const w = cv.clientWidth || 460;
    const h = cv.clientHeight || 200;
    cv.width = w; cv.height = h;
    const g = cv.getContext("2d");
    const pal = canvasPalette();
    g.fillStyle = pal.bg;
    g.fillRect(0, 0, w, h);

    // Draw planet circle + orbit ellipse + umbra shadow cone
    const cx = w * 0.34, cy = h * 0.52;
    const pR = 24;
    const aScale = Math.min(w * 0.25, pR + 18 + Math.log10(Math.max(100, cfg.altKm)) * 18);
    const rx = aScale;
    const ry = Math.max(16, aScale * Math.sqrt(Math.max(0.15, 1 - cfg.ecc * cfg.ecc)));

    // Umbra shadow cone to the right
    g.fillStyle = "rgba(0,0,0,0.45)";
    g.fillRect(cx, cy - pR, w * 0.3, pR * 2);
    g.strokeStyle = "rgba(140,146,150,0.35)";
    g.setLineDash([4, 4]);
    g.beginPath();
    g.moveTo(cx, cy - pR); g.lineTo(cx + w * 0.28, cy - pR);
    g.moveTo(cx, cy + pR); g.lineTo(cx + w * 0.28, cy + pR);
    g.stroke();
    g.setLineDash([]);

    // Orbit ellipse
    g.strokeStyle = overallOk ? pal.ok : pal.signal;
    g.lineWidth = 1.6;
    g.beginPath();
    g.ellipse(cx - rx * cfg.ecc * 0.6, cy, rx, ry, 0, 0, Math.PI * 2);
    g.stroke();

    // Planet body
    g.fillStyle = "#486b82";
    g.beginPath(); g.arc(cx, cy, pR, 0, Math.PI * 2); g.fill();
    g.strokeStyle = pal.ink; g.lineWidth = 1; g.stroke();

    // Decay mini-chart on right side
    const gx0 = w * 0.64, gy0 = 26, gw = w * 0.32, gh = h - 52;
    g.strokeStyle = "rgba(140,146,150,0.35)";
    g.strokeRect(gx0, gy0, gw, gh);
    g.strokeStyle = rep.reentered ? "#d85a4a" : pal.signal;
    g.lineWidth = 1.8;
    g.beginPath();
    const startA = Math.max(120, cfg.altKm * (1 - cfg.ecc));
    const endA = Math.max(0, startA - rep.altLossKm);
    for (let k = 0; k <= 24; k++) {
      const f = k / 24;
      const alt = startA - (startA - endA) * (f * f * 0.65 + f * 0.35);
      const px = gx0 + f * gw;
      const py = gy0 + gh - Math.max(0, Math.min(1, alt / Math.max(1, startA))) * (gh - 8) - 4;
      if (k === 0) g.moveTo(px, py); else g.lineTo(px, py);
    }
    g.stroke();
    g.fillStyle = pal.inkDim;
    g.font = '10px ui-monospace, Consolas, monospace';
    g.fillText(`PERIAPSIS DECAY (${Math.round(cfg.days)}D)`, gx0, gy0 - 8);
    g.fillText(`${Math.round(startA)} → ${Math.round(endA)} km`, gx0, gy0 + gh + 14);
    g.fillText(`SUN →   UMBRA SHADOW`, 12, 18);
  }

  // Bind controls
  const reRender = () => actions.render();
  const refreshReport = () => { const tmp = document.createElement("div"); renderLabView(tmp, ctx); const fresh = tmp.querySelector("#lab-report"); const old = workspace.querySelector("#lab-report"); if (fresh && old) old.replaceWith(fresh); };
  workspace.querySelectorAll("[data-lab-pre]").forEach(btn => {
    btn.onclick = () => {
      actions.playClick();
      const pre = LAB_PRESETS.find(p => p.id === btn.dataset.labPre);
      if (pre) { Object.assign(cfg, pre); cfg.estimatedHardware = false; cfg.heliocentricDisclosure = false; }
      reRender();
    };
  });

  workspace.querySelector("#lab-import").onchange = ev => {
    const v = ev.target.value;
    if (!v) return;
    actions.playClick();
    if (v.startsWith("fleet:")) {
      const o = core.getObjectById(Number(v.slice(6)));
      if (o) {
        const bR = bodies[o.parent]?.r || 6371;
        Object.assign(cfg, {
          label: o.vis,
          massKg: Number(o.massKg || o.mass || 1000),
          areaM2: Number(o.areaM2 || Math.max(1, Math.cbrt(Number(o.massKg || o.mass || 1000)) ** 2)),
          powerW: Number(o.powerW || 1500),
          parent: LAB_BODIES.includes(o.parent) ? o.parent : "Earth",
          altKm: Math.max(180, Math.round(o.a - bR)),
          ecc: Number(o.e.toFixed(4)),
          incDeg: Number(((o.i * 180) / Math.PI).toFixed(1)),
          powerSource: o.pwr || "Solar",
          batteryWh: Math.max(400, Math.round(o.batCap || 1200)),
          radHardening: o.radH || 0.25,
          heatShieldKg: o.tps || 0,
          estimatedHardware: !(o.massKg || o.mass) || !o.areaM2 || !o.powerW,
        });
      }
    } else if (v.startsWith("real:")) {
      const ro = core.getRealSkyById(v.slice(5));
      if (ro) {
        if (ro.parent === "Sun") {
          cfg.label = `REAL · ${ro.name} · Sun-orbit — simulated at Earth-equivalent 1 AU thermal/rad test`;
          cfg.heliocentricDisclosure = true;
          cfg.parent = "Earth"; cfg.altKm = 35786; cfg.ecc = Math.min(0.8, Number(ro.e.toFixed(4))); cfg.incDeg = Number(ro.iDeg.toFixed(1));
        } else {
        const bR = bodies[ro.parent]?.r || 6371;
        cfg.heliocentricDisclosure = false; cfg.estimatedHardware = false;
        Object.assign(cfg, {
          label: `REAL · ${ro.name}`,
          parent: LAB_BODIES.includes(ro.parent) ? ro.parent : "Earth",
          altKm: Math.max(180, Math.min(45000, Math.round(ro.aKm - bR))),
          ecc: Math.min(0.8, Number(ro.e.toFixed(4))),
          incDeg: Number(ro.iDeg.toFixed(1)),
        }); }
      }
    }
    reRender();
  };

  workspace.querySelector("#lab-to-launch").onclick = () => {
    actions.playSignal();
    actions.sendLabToLaunch({
      powerSource: cfg.powerSource,
      radHardening: cfg.radHardening,
      heatShieldKg: cfg.heatShieldKg,
      targetBody: ({ Europa: "Jupiter", Titan: "Saturn", Venus: "Venus", Mercury: "Earth" })[cfg.parent] || cfg.parent,
    });
  };

  workspace.querySelector("#lab-parent").onchange = e => { cfg.parent = e.target.value; cfg.altKm = cfg.parent === "Jupiter" ? 400000 : 450; reRender(); };
  workspace.querySelector("#lab-pwr-src").onchange = e => { cfg.powerSource = e.target.value; reRender(); };
  const bindRange = (id, key, scale = 1) => {
    const el = workspace.querySelector(id);
    if (el) el.oninput = () => { cfg[key] = Number(el.value) * scale; const read = workspace.querySelector(`#${id.slice(1)}-readout`); const head = el.parentElement.querySelector(".range-head b");
      if (head) {
        const text = key === "massKg" ? `${Math.round(cfg[key]).toLocaleString()} kg` : key === "altKm" ? `${Math.round(cfg[key]).toLocaleString()} km` : key === "incDeg" ? `${cfg[key].toFixed(1)}°` : key === "ecc" ? cfg[key].toFixed(3) : key === "kp" ? `Kp ${cfg[key].toFixed(1)}` : key === "days" ? `${Math.round(cfg[key])} days` : key === "batteryWh" ? `${Math.round(cfg[key]).toLocaleString()} Wh` : key === "radHardening" ? `${Math.round(cfg[key] * 100)}%` : `${Math.round(cfg[key])} kg`;
        head.textContent = text;
      }
      if (key === "massKg") workspace.querySelector("#lab-mass-number").value = cfg[key]; refreshReport(); };
  };
  bindRange("#lab-alt", "altKm");
  bindRange("#lab-inc", "incDeg");
  bindRange("#lab-ecc", "ecc");
  bindRange("#lab-kp", "kp");
  bindRange("#lab-days", "days");
  bindRange("#lab-mass", "massKg");
  const massNum = workspace.querySelector("#lab-mass-number");
  massNum.oninput = () => { cfg.massKg = Math.max(150, Number(massNum.value) || 150); const slider = workspace.querySelector("#lab-mass"); slider.max = Math.max(20000, Math.ceil(cfg.massKg * 1.25)); slider.value = cfg.massKg; workspace.querySelector("#lab-mass-readout").textContent = `${Math.round(cfg.massKg).toLocaleString()} kg`; refreshReport(); };
  workspace.querySelector("#lab-area").oninput = e => { cfg.areaM2 = Math.max(0.1, Number(e.target.value) || 0.1); workspace.querySelector("#lab-area-readout").textContent = cfg.areaM2; refreshReport(); };
  bindRange("#lab-bat", "batteryWh");
  bindRange("#lab-rad", "radHardening", 0.01);
  bindRange("#lab-tps", "heatShieldKg");
}
