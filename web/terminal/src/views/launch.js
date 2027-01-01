// 0RB1T v6 — LAUNCH BAY View (Modular Spacecraft Configurator + SVG Schematic + Orbit Lab Dry-Run)

import { escHtml, fmtMoney, gTerm } from "../format.js";

const BUSES = ["MicroSat", "Explorer", "DeepSpace", "MiningRig", "StationCore"];
const PROPS = ["Hydrazine", "Biprop", "HallIon", "NTR"];
const POWERS = ["Solar", "RTG", "Fission"];
const LAUNCHERS = ["Small", "Medium", "Heavy"];
const canvasPalette = () => globalThis.OrbitTheme?.getPalette?.() || { signal: "#e27d4c", ok: "#88b594", ink: "#e8e6e0", inkDim: "#7b8288" };
const MISSION_DV = { Earth: 0, Moon: 3900, Mars: 6000, Jupiter: 9000, Saturn: 10500 };
const TARGETS = ["Earth", "Moon", "Mars", "Jupiter", "Saturn"];
const INSTRUMENTS = [
  { id: "Optical", label: "Optical Imager" },
  { id: "Radar", label: "Synthetic Radar" },
  { id: "MassSpec", label: "Mass Spectrometer" },
  { id: "Drill", label: "Mining Drill" },
  { id: "ServiceArm", label: "Servicing Arm" },
  { id: "SampleCap", label: "Sample Capsule" },
  { id: "RelayDish", label: "Deep Relay Dish" },
];

function spacecraftSvg(bp) {
  const pal = canvasPalette();
  const hasDish = bp.instruments.includes("RelayDish");
  const isNuc = bp.powerSource === "RTG" || bp.powerSource === "Fission";
  const isIon = bp.prop === "HallIon";
  const tps = bp.heatShieldKg > 0;
  return `
    <svg viewBox="0 0 180 76" width="160" height="68" aria-hidden="true">
      ${isNuc
        ? `<line x1="20" y1="38" x2="64" y2="38" stroke="${pal.signal}" stroke-width="2"/>
           <rect x="12" y="31" width="16" height="14" fill="none" stroke="${pal.signal}" stroke-width="1.5"/>`
        : `<rect x="8" y="24" width="52" height="28" fill="none" stroke="${pal.ink}" stroke-width="1.3"/>
           <line x1="25" y1="24" x2="25" y2="52" stroke="${pal.inkDim}" stroke-width="0.9"/>
           <line x1="42" y1="24" x2="42" y2="52" stroke="${pal.inkDim}" stroke-width="0.9"/>
           <line x1="8" y1="38" x2="64" y2="38" stroke="${pal.inkDim}" stroke-width="0.9"/>`}
      <rect x="120" y="24" width="52" height="28" fill="none" stroke="${isNuc ? pal.signal : pal.ink}" stroke-width="1.3"/>
      <line x1="137" y1="24" x2="137" y2="52" stroke="${pal.inkDim}" stroke-width="0.9"/>
      <line x1="154" y1="24" x2="154" y2="52" stroke="${pal.inkDim}" stroke-width="0.9"/>
      <rect x="66" y="19" width="48" height="38" fill="rgba(140,146,150,0.12)" stroke="${pal.ink}" stroke-width="1.8"/>
      ${hasDish ? `<path d="M74 14 Q90 22 106 14" stroke="${pal.ok}" stroke-width="1.8" fill="none"/><line x1="90" y1="18" x2="90" y2="11" stroke="${pal.ok}" stroke-width="1.4"/>` : ""}
      ${tps ? `<path d="M64 60 Q90 70 116 60" stroke="${pal.signal}" stroke-width="2.6" fill="none"/>` : ""}
      <polygon points="82,58 98,58 90,71" fill="${isIon ? "#6fd4ff" : pal.signal}" opacity="0.72"/>
    </svg>`;
}

export function renderLaunchView(workspace, ctx) {
  const { core, ui, actions } = ctx;
  const snap = core.getSnapshot();
  const bp = ui.launchBp;

  const ev = core.dispatch({
    cmd: "eval_blueprint",
    ...bp,
    instruments: bp.instruments.join(","),
  });
  const canAfford = snap.agency.funds >= ev.finalCost;
  const designationOk = Boolean(String(bp.name || "").trim());
  const reqDv = MISSION_DV[bp.targetBody] ?? 0;
  const dvOk = ev.dv >= reqDv;
  const ready = ev.fits && canAfford && designationOk;

  workspace.className = "sub-workspace split-even";
  workspace.innerHTML = `
    <section class="pane">
      <div class="pane-head">
        <span class="title">SPACECRAFT ASSEMBLY BAY</span>
        <span class="meta">FUNDS: ${fmtMoney(snap.agency.funds)}</span>
      </div>
      <div class="pane-body">
        <div class="toolbar">
          <button class="btn sm signal" id="ln-pre-relay" type="button">STARTER RELAY SAT</button>
          <button class="btn sm" id="ln-pre-mars" type="button">MARS EXPLORER</button>
          <button class="btn sm" id="ln-pre-jove" type="button">JOVIAN RTG MINER</button>
        </div>

        <div class="acct-field">
          <label for="ln-name">SPACECRAFT DESIGNATION</label>
          <input class="search" id="ln-name" value="${escHtml(bp.name)}" maxlength="28">
        </div>

        <div class="toolbar">
          <select class="mono-select" id="ln-bus">${BUSES.map(b => `<option value="${b}" ${bp.bus === b ? "selected" : ""}>Bus: ${b}</option>`).join("")}</select>
          <select class="mono-select" id="ln-prop">${PROPS.map(p => `<option value="${p}" ${bp.prop === p ? "selected" : ""}>Prop: ${p}</option>`).join("")}</select>
        </div>
        <div class="toolbar">
          <select class="mono-select" id="ln-pwr">${POWERS.map(p => `<option value="${p}" ${bp.powerSource === p ? "selected" : ""}>Power: ${p}</option>`).join("")}</select>
          <select class="mono-select" id="ln-lnch">${LAUNCHERS.map(l => `<option value="${l}" ${bp.launcher === l ? "selected" : ""}>Launcher: ${l}</option>`).join("")}</select>
          <label class="dim" for="ln-tgt">MISSION TARGET (deploys to Earth LEO · transfer via TRAJECT)</label><select class="mono-select" id="ln-tgt">${TARGETS.map(t => `<option value="${t}" ${bp.targetBody === t ? "selected" : ""}>${t} mission</option>`).join("")}</select>
        </div>

        <div class="range-row">
          <div class="range-head"><span>Propellant Load (${gTerm("Tsiolkovsky")})</span><b>${Math.round(bp.propKg).toLocaleString()} kg</b></div>
          <input class="mono-range" id="ln-propkg" type="range" min="100" max="12000" step="100" value="${bp.propKg}">
        </div>
        <div class="range-row">
          <div class="range-head"><span>Radiation Hardening</span><b>${Math.round(bp.radHardening * 100)}%</b></div>
          <input class="mono-range" id="ln-rad" type="range" min="0" max="90" step="5" value="${Math.round(bp.radHardening * 100)}">
        </div>
        <div class="range-row">
          <div class="range-head"><span>${gTerm("Aerocapture", "TPS Heat Shield")}</span><b>${Math.round(bp.heatShieldKg)} kg</b></div>
          <input class="mono-range" id="ln-tps" type="range" min="0" max="600" step="20" value="${bp.heatShieldKg}">
        </div>

        <div class="sec-rule">
          <div class="sec-label"><span>INSTRUMENT PAYLOAD</span></div>
          <div class="toolbar" style="margin-bottom:0;">
            ${INSTRUMENTS.map(ins => `
              <button class="btn sm ${bp.instruments.includes(ins.id) ? "on" : ""}" data-inst="${ins.id}" type="button">${ins.label}</button>
            `).join("")}
          </div>
        </div>
      </div>
    </section>

    <section class="pane">
      <div class="pane-head">
        <span class="title">LAUNCH TELEMETRY &amp; COST AUDIT</span>
        <span class="meta">${ev.fits ? "LAUNCHER FIT ✓" : "OVERWEIGHT !"}</span>
      </div>
      <div class="pane-body">
        <div class="launch-schematic" id="launch-schematic">
          ${spacecraftSvg(bp)}
          <div class="ls-cap">
            MODULAR BLUEPRINT
            <b>${escHtml(bp.name)}</b>
            <span>${escHtml(bp.bus)} · ${escHtml(bp.prop)} · ${escHtml(bp.powerSource)}</span>
          </div>
        </div>

        <div class="kv-list" id="launch-eval">
          <div class="kv-row"><span class="k">Dry / Wet Mass</span><span class="v ${ev.fits ? "" : "crit"}">${Math.round(ev.dry).toLocaleString()} / ${Math.round(ev.wet).toLocaleString()} kg (max ${Math.round(ev.maxCap).toLocaleString()} kg)</span></div>
          <div class="kv-row"><span class="k">${gTerm("Isp")} / ${gTerm("dv", "Delta-v")}</span><span class="v ${dvOk ? "ok" : (ev.dv >= reqDv * 0.75 ? "sig" : "crit")}">${Math.round(ev.isp)} s · ${Math.round(ev.dv).toLocaleString()} m/s available / ${Math.round(reqDv).toLocaleString()} m/s mission requirement</span></div>
          <div class="kv-row"><span class="k">Power @ 1 AU / Thrust</span><span class="v">${Math.round(ev.power1AuW)} W · ${ev.thrustN.toFixed(1)} N</span></div>
          <div class="kv-row"><span class="k">Base Vehicle + Launch</span><span class="v">${fmtMoney(ev.baseCost)}</span></div>
          ${ev.dsnSavings > 0 ? `<div class="kv-row"><span class="k">Relay Discount (${ev.relayPct}% via ${escHtml(ev.relayProv)})</span><span class="v ok">-${fmtMoney(ev.dsnSavings)}</span></div>` : ""}
          ${ev.firstLaunchGrant > 0 ? `<div class="kv-row"><span class="k">First-Launch Grant credit</span><span class="v ok">-${fmtMoney(ev.firstLaunchGrant)}</span></div>` : ""}
          <div class="kv-row"><span class="k">$1.00M First-Launch Grant credit applies automatically on your first satellite launch (capped; minimum $450k charge).</span><span class="v"></span></div>
          <div class="kv-row"><span class="k"><b>TOTAL LAUNCH COST</b></span><span class="v ${canAfford ? "ok" : "crit"}"><b>${fmtMoney(ev.finalCost)}</b></span></div>
        </div>

        <div class="toolbar" style="margin:12px 0;">
          <button class="btn" id="ln-dry-lab" type="button" style="flex:1;">DRY-RUN IN ORBIT LAB ($0) ▸</button>
        </div>
        <button class="btn cta" id="exec-launch" type="button" ${ready ? "" : "disabled"}>
          ${ready ? `LAUNCH ${escHtml(bp.name)} · EARTH LEO → ${escHtml(bp.targetBody.toUpperCase())} MISSION (${fmtMoney(ev.finalCost)})` : (!designationOk ? "ENTER SPACECRAFT DESIGNATION" : (!ev.fits ? "REDUCE MASS OR SELECT HEAVIER LAUNCHER" : (!canAfford ? `NEED ${fmtMoney(ev.finalCost - snap.agency.funds)} MORE FUNDS` : `Δv SHORTFALL: ${Math.round(reqDv - ev.dv)} m/s · CHECK TRAJECT`)))}
        </button>
      </div>
    </section>`;

  const re = () => actions.render();
  const refreshEvaluation = () => {
    const temp = document.createElement("div"); renderLaunchView(temp, ctx);
    const freshS = temp.querySelector("#launch-schematic"), oldS = workspace.querySelector("#launch-schematic");
    const freshE = temp.querySelector("#launch-eval"), oldE = workspace.querySelector("#launch-eval");
    if (freshS && oldS) oldS.innerHTML = freshS.innerHTML;
    if (freshE && oldE) oldE.innerHTML = freshE.innerHTML;
    const freshC = temp.querySelector("#exec-launch"), oldC = workspace.querySelector("#exec-launch");
    if (freshC && oldC) { oldC.disabled = freshC.disabled; oldC.textContent = freshC.textContent; }
  };
  workspace.querySelector("#ln-name").oninput = e => {
    bp.name = e.target.value;
    const cta = workspace.querySelector("#exec-launch");
    const ok = Boolean(String(bp.name).trim()) && ev.fits && canAfford;
    cta.disabled = !ok;
    cta.textContent = ok ? `LAUNCH ${bp.name.trim()} · EARTH LEO → ${bp.targetBody.toUpperCase()} MISSION (${fmtMoney(ev.finalCost)})` : (!String(bp.name).trim() ? "ENTER SPACECRAFT DESIGNATION" : (!ev.fits ? "REDUCE MASS OR SELECT HEAVIER LAUNCHER" : `NEED ${fmtMoney(ev.finalCost - snap.agency.funds)} MORE FUNDS`));
  };
  workspace.querySelector("#ln-bus").onchange = e => { bp.bus = e.target.value; re(); };
  workspace.querySelector("#ln-prop").onchange = e => { bp.prop = e.target.value; re(); };
  workspace.querySelector("#ln-pwr").onchange = e => { bp.powerSource = e.target.value; re(); };
  workspace.querySelector("#ln-lnch").onchange = e => { bp.launcher = e.target.value; re(); };
  workspace.querySelector("#ln-tgt").onchange = e => { bp.targetBody = e.target.value; re(); };
  workspace.querySelector("#ln-propkg").oninput = e => { bp.propKg = Number(e.target.value); e.target.previousElementSibling.querySelector("b").textContent = `${Math.round(bp.propKg).toLocaleString()} kg`; refreshEvaluation(); };
  workspace.querySelector("#ln-rad").oninput = e => { bp.radHardening = Number(e.target.value) * 0.01; e.target.previousElementSibling.querySelector("b").textContent = `${Math.round(bp.radHardening * 100)}%`; refreshEvaluation(); };
  workspace.querySelector("#ln-tps").oninput = e => { bp.heatShieldKg = Number(e.target.value); e.target.previousElementSibling.querySelector("b").textContent = `${Math.round(bp.heatShieldKg)} kg`; refreshEvaluation(); };

  workspace.querySelectorAll("[data-inst]").forEach(b => {
    b.onclick = () => {
      actions.playClick();
      const id = b.dataset.inst;
      if (bp.instruments.includes(id)) bp.instruments = bp.instruments.filter(x => x !== id);
      else bp.instruments = [...bp.instruments, id];
      re();
    };
  });

  workspace.querySelector("#ln-pre-relay").onclick = () => {
    actions.playClick();
    Object.assign(bp, { name: "RELAY-ONE", bus: "MicroSat", prop: "HallIon", propKg: 200, powerSource: "Solar", launcher: "Small", targetBody: "Earth", radHardening: 0.25, heatShieldKg: 0, instruments: ["Optical", "RelayDish"] });
    re();
  };
  workspace.querySelector("#ln-pre-mars").onclick = () => {
    actions.playClick();
    Object.assign(bp, { name: "ARES-SCOUT-1", bus: "Explorer", prop: "HallIon", propKg: 900, powerSource: "Solar", launcher: "Medium", targetBody: "Mars", radHardening: 0.40, heatShieldKg: 240, instruments: ["Optical", "Radar", "MassSpec", "RelayDish"] });
    re();
  };
  workspace.querySelector("#ln-pre-jove").onclick = () => {
    actions.playClick();
    Object.assign(bp, { name: "JOVE-HARVESTER", bus: "MiningRig", prop: "NTR", propKg: 4200, powerSource: "RTG", launcher: "Heavy", targetBody: "Jupiter", radHardening: 0.75, heatShieldKg: 0, instruments: ["Radar", "MassSpec", "Drill", "RelayDish"] });
    re();
  };

  workspace.querySelector("#ln-dry-lab").onclick = () => {
    actions.playClick();
    actions.openInLab({
      label: `BLUEPRINT · ${bp.name}`,
      parent: bp.targetBody,
      altKm: bp.targetBody === "Jupiter" ? 420000 : 480,
      ecc: 0.02,
      incDeg: 45,
      massKg: Math.round(ev.wet),
      areaM2: bp.bus === "MicroSat" ? 8 : (bp.bus === "StationCore" ? 48 : 18),
      powerSource: bp.powerSource,
      powerW: Math.round(ev.power1AuW),
      batteryWh: bp.bus === "MicroSat" ? 800 : 2400,
      radHardening: bp.radHardening,
      heatShieldKg: bp.heatShieldKg,
    });
  };

  workspace.querySelector("#exec-launch").onclick = () => {
    const r = actions.dispatchAndRefresh({
      cmd: "deploy_blueprint",
      ...bp,
      instruments: bp.instruments.join(","),
    });
    if (r?.ok) {
      actions.playSignal();
      actions.setPrompt(r.msg);
      if (r.objId) {
        actions.focusObject(r.objId);
        actions.navigateTo("track");
      }
    } else {
      actions.playAlert();
      actions.setPrompt(r?.msg || "Launch aborted.");
    }
  };
}
