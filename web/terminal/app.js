// 0RB1T v6 — Unified Workstation Orchestrator (Zero-Bundler ES Modules + Odin WASM Core)
// Zero duplicated physics or agency math in JS — all simulation executes inside `0rb1t-core.wasm`.

import { DAY_S, OrbitCore } from "./src/wasm_core.js";
import { closeGlossary, fmtClock, fmtDur, openGlossary } from "./src/format.js";
import { createCamera, exitFocus, focusObject, focusRealObject, renderViewport3D } from "./src/viewport3d.js";
import { createCompanion } from "./src/companion.js";
import { createAccountClient } from "./src/account.js";
import { createSharedSkyClient, loadMpConfig, saveMpConfig } from "./src/shared_sky.js";
import { showGuideModal, showHandoverModal, showReturnDigestModal, showSettingsModal } from "./src/modals.js";

import { renderTrackView } from "./src/views/track.js";
import { renderLabView } from "./src/views/lab.js";
import { renderCatlogView } from "./src/views/catlog.js";
import { renderFlightView } from "./src/views/flight.js";
import { renderTrajectView } from "./src/views/traject.js";
import { renderSpectraView } from "./src/views/spectra.js";
import { renderLaunchView } from "./src/views/launch.js";
import { renderNetworkView } from "./src/views/network.js";
import { renderAgencyView } from "./src/views/agency.js";
import { renderArchiveView } from "./src/views/archive.js";
import { renderMissionCtrlView } from "./src/views/mission_ctrl.js";

const SAVE_KEY = "0rb1t_workstation_save_v6";
const ONBOARD_KEY = "0rb1t_onboarded_v2";
const WATCHLIST_KEY = "0rb1t_watchlist_v2";
const SURFACE_KEY = "0rb1t_surface_v2";
const REALSKY_MODE_KEY = "0rb1t_realsky_mode_v5";

const OPS_TABS = [
  { id: "flight",  label: "FLEET & OPS",   hint: "Owned probes, shuttles & RF command queue" },
  { id: "traject", label: "TRANSFERS",     hint: "Odin 3D Lambert, Mars slingshot & aerocapture" },
  { id: "launch",  label: "LAUNCH BAY",    hint: "Modular spacecraft configurator & First-Launch Grant" },
  { id: "network", label: "RELAY NETWORK", hint: "DSN dishes, light-time & Shared Persistent Sky" },
];

const REC_TABS = [
  { id: "catlog",  label: "CATALOG",       hint: "Search all 1,540+ Solar System tracks" },
  { id: "spectra", label: "SPECTRA & SCI", hint: "Spectral reflectance & calibrated science broker" },
  { id: "archive", label: "ARCHIVE LOG",   hint: "Forensic event history & portable JSON backup" },
];

const ALL_APPS = [
  { id: "track",   label: "TRACK" },
  { id: "lab",     label: "LAB" },
  { id: "catlog",  label: "CATLOG" },
  { id: "flight",  label: "FLIGHT" },
  { id: "traject", label: "TRAJECT" },
  { id: "spectra", label: "SPECTRA" },
  { id: "launch",  label: "LAUNCH" },
  { id: "network", label: "NETWORK" },
  { id: "agency",  label: "AGENCY" },
  { id: "archive", label: "ARCHIVE" },
];

const AUDIO = globalThis.OrbitAudio || {
  playClick() {}, playLock() {}, playSignal() {}, playAlert() {}, playTapeTick() {}, updateAmbient() {},
};

function loadJson(key, fallback) {
  try { const v = JSON.parse(localStorage.getItem(key) || "null"); return v ?? fallback; }
  catch (_) { return fallback; }
}

async function boot() {
  const ws = document.getElementById("workspace");
  ws.innerHTML = `<div style="display:flex;align-items:center;justify-content:center;height:100%;color:var(--ink-dim);letter-spacing:0.12em;">INITIALIZING 0RB1T ODIN WASM CORE…</div>`;

  const core = await OrbitCore.load("./0rb1t-core.wasm");

  // Restore saved session or seed fresh Solar System
  let offlineDigest = null;
  const saved = loadJson(SAVE_KEY, null);
  if (saved && saved.schema === 6 && saved.seed && saved.nowS) {
    core.init(saved.seed, 0, saved.nowS);
    const imp = core.dispatch({ cmd: "import_save", ...saved });
    if (imp?.ok) {
      const elapsedS = Math.floor((Date.now() - (saved.lastWallMs || Date.now())) / 1000);
      if (elapsedS > 10) {
        const snap = core.refreshSnapshot(true);
        const dig = core.dispatch({ cmd: "advance", targetS: snap.nowS + Math.min(elapsedS, 90 * DAY_S) });
        if (dig?.ok && elapsedS >= 600) offlineDigest = dig;
      }
    }
  } else {
    core.init(2026, 7, Math.floor(Date.now() / 1000));
  }

  const initSnap = core.refreshSnapshot(true);
  const wren = initSnap.objects.find(o => o.des === "WREN-01") || initSnap.objects[0];

  const savedSurface = (() => {
    try { const v = localStorage.getItem(SURFACE_KEY); return (v === "full" || v === "guided" || v === "mission") ? v : "guided"; }
    catch (_) { return "guided"; }
  })();
  const savedRsMode = (() => {
    try { const v = localStorage.getItem(REALSKY_MODE_KEY); return (v === "OFF" || v === "OVERLAY" || v === "ONLY") ? v : "OFF"; }
    catch (_) { return "OFF"; }
  })();

  const ui = {
    app: "track",
    surfaceMode: savedSurface,
    realSkyMode: savedRsMode,
    speed: 1,
    previewOffsetS: 0,
    cam: createCamera("Earth_LEO"),
    selectedObjId: wren?.id ?? null,
    selectedFleetId: wren?.id ?? null,
    selectedRealId: null,
    selectedOp: "observe",
    selectedMode: "standard",
    catSearch: "",
    catKind: "ALL",
    catParent: "ALL",
    trajectDest: "Mars",
    trajectProbeId: wren?.id ?? 0,
    trajectAero: false,
    archiveShowHist: false,
    wl: loadJson(WATCHLIST_KEY, { dismissed: false }),
    mp: loadMpConfig(initSnap.agency.id),
    launchBp: {
      name: "RELAY-ONE",
      bus: "MicroSat",
      prop: "HallIon",
      propKg: 200,
      powerSource: "Solar",
      launcher: "Small",
      targetBody: "Earth",
      radHardening: 0.25,
      heatShieldKg: 0,
      instruments: ["Optical", "RelayDish"],
    },
    labCfg: {
      label: "ISS (420 km LEO)",
      parent: "Earth",
      altKm: 420,
      ecc: 0.0005,
      incDeg: 51.64,
      massKg: 420000,
      areaM2: 1800,
      powerSource: "Solar",
      powerW: 120000,
      batteryWh: 85000,
      radHardening: 0.25,
      heatShieldKg: 0,
      kp: 5.0,
      days: 90,
    },
  };

  let saveTimer = null;
  function exportSaveObj() {
    const obj = core.dispatch({ cmd: "export_save" });
    obj.lastWallMs = Date.now();
    return obj;
  }

  function saveNow(syncImmediate = false) {
    if (saveTimer) { clearTimeout(saveTimer); saveTimer = null; }
    try { localStorage.setItem(SAVE_KEY, JSON.stringify(exportSaveObj())); } catch (_) {}
    account.onLocalSave(syncImmediate);
  }
  function scheduleSave(syncImmediate = false) {
    if (syncImmediate) { saveNow(true); return; }
    if (saveTimer) clearTimeout(saveTimer);
    saveTimer = setTimeout(() => saveNow(false), 350);
  }

  function setPrompt(msg) {
    const el = document.getElementById("sys-prompt");
    if (el && msg) el.textContent = msg;
  }

  const shared = createSharedSkyClient({
    getMpConfig: () => ui.mp,
    onSharedSync: () => { refreshMeta(); if (ui.app === "network") renderWorkspace(); },
    onRealSkyUpdated: count => { setPrompt(`Live Real-World Sky updated (${count} CelesTrak/NASA objects).`); refreshMeta(); },
  });

  const account = createAccountClient({
    getSnapshot: () => core.getSnapshot(),
    exportSave: exportSaveObj,
    applyCloudSave: saveObj => {
      if (saveObj && saveObj.seed && saveObj.nowS) {
        core.dispatch({ cmd: "import_save", ...saveObj });
        core.refreshSnapshot(true);
        saveNow(false);
        renderWorkspace();
        refreshMeta();
      }
    },
    onMessage: setPrompt,
    playClick: () => AUDIO.playClick(),
    playSignal: () => AUDIO.playSignal(),
  });

  const companion = createCompanion({
    getSnapshot: () => core.getSnapshot(),
    navigateTo: id => actions.navigateTo(id),
    focusObject: (id, op) => actions.focusObject(id, op),
    selectStarterPreset: () => {
      Object.assign(ui.launchBp, {
        name: "RELAY-ONE", bus: "MicroSat", prop: "HallIon", propKg: 200,
        powerSource: "Solar", launcher: "Small", targetBody: "Earth",
        radHardening: 0.25, heatShieldKg: 0, instruments: ["Optical", "RelayDish"],
      });
    },
    isSignedIn: () => Boolean(account.getSession()),
    openAccountModal: () => account.openModal(),
    playClick: () => AUDIO.playClick(),
  });

  const actions = {
    render: () => { renderWorkspace(); refreshMeta(); },
    refreshMeta: () => refreshMeta(),
    setPrompt,
    playClick: () => AUDIO.playClick(),
    playLock: () => AUDIO.playLock(),
    playSignal: () => AUDIO.playSignal(),
    playAlert: () => AUDIO.playAlert(),
    saveWatchlist: () => { try { localStorage.setItem(WATCHLIST_KEY, JSON.stringify(ui.wl)); } catch (_) {} },
    saveNow,

    navigateTo(appId) {
      if (ui.surfaceMode === "mission") {
        ui.surfaceMode = "guided";
        try { localStorage.setItem(SURFACE_KEY, ui.surfaceMode); } catch (_) {}
      }
      ui.app = appId;
      renderWorkspace();
      refreshMeta();
    },

    selectObject(id, preferredOp) {
      ui.selectedObjId = id;
      ui.selectedRealId = null;
      if (preferredOp) ui.selectedOp = preferredOp;
      renderWorkspace();
    },

    focusObject(id, preferredOp) {
      ui.selectedObjId = id;
      ui.selectedRealId = null;
      if (preferredOp) ui.selectedOp = preferredOp;
      const obj = core.getObjectById(id);
      if (obj) focusObject(ui.cam, core.getBodies(), obj);
      renderWorkspace();
    },

    selectRealObject(id) {
      ui.selectedRealId = id;
      renderWorkspace();
    },

    focusRealObject(id) {
      ui.selectedRealId = id;
      const ro = core.getRealSkyById(id);
      if (ro) focusRealObject(ui.cam, ro);
      renderWorkspace();
    },

    dispatchAndRefresh(payload) {
      const res = core.dispatch(payload);
      core.refreshSnapshot(true);
      scheduleSave(false);
      renderWorkspace();
      refreshMeta();
      return res;
    },

    openInLab(presetPatch) {
      Object.assign(ui.labCfg, presetPatch);
      actions.navigateTo("lab");
      setPrompt(`Loaded ${ui.labCfg.label} into Orbit Lab ($0 physics dry-run).`);
    },

    sendLabToLaunch(bpPatch) {
      Object.assign(ui.launchBp, bpPatch);
      actions.navigateTo("launch");
      setPrompt(`Transferred Orbit Lab specs into Launch Bay configurator.`);
    },

    toggleSharedSky(connect, url, callsign) {
      if (window.ORBIT_STANDALONE) return;
      ui.mp.connected = Boolean(connect);
      if (url != null) ui.mp.url = url;
      if (callsign) {
        ui.mp.callsign = callsign;
        core.dispatch({ cmd: "set_callsign", callsign });
      }
      core.dispatch({ cmd: "set_clock_policy", policy: ui.mp.connected ? "MULTIPLAYER_REALTIME" : "SOLO_SANDBOX" });
      if (ui.mp.connected && ui.speed > 1) ui.speed = 1;
      saveMpConfig(ui.mp);
      if (ui.mp.connected) shared.startPolling();
      else shared.stopPolling();
      core.refreshSnapshot(true);
      scheduleSave(false);
      renderWorkspace();
      refreshMeta();
    },

    downloadSave() {
      const blob = new Blob([JSON.stringify(exportSaveObj(), null, 2)], { type: "application/json" });
      const a = document.createElement("a");
      a.href = URL.createObjectURL(blob);
      a.download = `0rb1t-v6-save-${Date.now()}.json`;
      a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 1500);
    },

    importSaveJson(parsed) {
      const r = core.dispatch({ cmd: "import_save", ...parsed });
      if (r?.ok) {
        core.refreshSnapshot(true);
        saveNow(true);
        AUDIO.playSignal();
        setPrompt("Imported save JSON successfully.");
        renderWorkspace();
        refreshMeta();
      } else {
        AUDIO.playAlert();
        setPrompt("Could not import save JSON (missing seed/nowS).");
      }
    },

    factoryReset() {
      core.dispatch({ cmd: "reset", seed: 2026, nowS: Math.floor(Date.now() / 1000) });
      const snap = core.refreshSnapshot(true);
      const w = snap.objects.find(o => o.des === "WREN-01") || snap.objects[0];
      ui.selectedObjId = w?.id ?? null;
      ui.selectedRealId = null;
      companion.resetSeen();
      saveNow(true);
      AUDIO.playSignal();
      setPrompt("Workstation re-seeded to fresh Solar System.");
      renderWorkspace();
      refreshMeta();
    },
  };

  const ctx = { core, ui, shared, actions };

  function renderDock() {
    const snap = core.getSnapshot();
    const dock = document.getElementById("app-dock");
    if (!dock) return;
    const sciCnt = (snap.scienceQueue || []).length;
    const readyCtr = (snap.agency.contracts || []).filter(c => !c.completed && c.accepted && c.fulfilled).length;
    const activeOps = (snap.operations || []).filter(o => !o.completed).length;

    let html = "";
    if (ui.surfaceMode === "mission") {
      html += `<span class="mc-badge-pill">MISSION CONTROL</span>`;
      html += `<button class="mode-btn" data-surface="guided" type="button">EXIT MISSION CTRL</button>`;
    } else if (ui.surfaceMode === "guided") {
      const isOps = OPS_TABS.some(t => t.id === ui.app);
      const isRec = REC_TABS.some(t => t.id === ui.app);
      html += `<button class="${ui.app === "track" ? "active" : ""}" data-nav="track" type="button">TRACK${activeOps ? `<span class="badge-dot">●</span>` : ""}</button>`;
      html += `<button class="${isOps ? "active" : ""}" data-nav="flight" type="button">OPS</button>`;
      html += `<button class="${ui.app === "lab" ? "active" : ""}" data-nav="lab" type="button">LAB</button>`;
      html += `<button class="${ui.app === "agency" ? "active" : ""}" data-nav="agency" type="button">AGENCY${readyCtr ? `<span class="badge-dot">!</span>` : ""}</button>`;
      html += `<button class="${isRec ? "active" : ""}" data-nav="catlog" type="button">RECORDS${sciCnt ? `<span class="badge-dot">${sciCnt}</span>` : ""}</button>`;
      html += `<button class="mode-btn" data-surface="mission" type="button">MISSION CTRL</button>`;
      html += `<button class="mode-btn" data-surface="full" type="button">ALL 10 ▸</button>`;
    } else {
      html += ALL_APPS.map(a => `<button class="${ui.app === a.id ? "active" : ""}" data-nav="${a.id}" type="button">${a.label}</button>`).join("");
      html += `<button class="mode-btn" data-surface="mission" type="button">MISSION CTRL</button>`;
      html += `<button class="mode-btn" data-surface="guided" type="button">COMPACT</button>`;
    }
    dock.innerHTML = html;

    dock.querySelectorAll("[data-nav]").forEach(b => {
      b.onclick = () => { AUDIO.playClick(); ui.app = b.dataset.nav; renderWorkspace(); refreshMeta(); };
    });
    dock.querySelectorAll("[data-surface]").forEach(b => {
      b.onclick = () => {
        AUDIO.playClick();
        ui.surfaceMode = b.dataset.surface;
        try { localStorage.setItem(SURFACE_KEY, ui.surfaceMode); } catch (_) {}
        renderWorkspace();
        refreshMeta();
      };
    });
  }

  function renderWorkspace() {
    if (ui.surfaceMode === "mission") {
      renderMissionCtrlView(ws, ctx);
      return;
    }

    const opsGroup = ui.surfaceMode === "guided" && OPS_TABS.some(t => t.id === ui.app);
    const recGroup = ui.surfaceMode === "guided" && REC_TABS.some(t => t.id === ui.app);

    if (opsGroup || recGroup) {
      const tabs = opsGroup ? OPS_TABS : REC_TABS;
      const cur = tabs.find(t => t.id === ui.app) || tabs[0];
      ws.className = "workspace has-subnav";
      ws.innerHTML = `
        <div class="sub-nav">
          ${tabs.map(t => `<button class="${t.id === ui.app ? "active" : ""}" data-sub="${t.id}" type="button">${t.label}</button>`).join("")}
          <span class="sub-hint">${cur.hint}</span>
        </div>
        <div class="sub-workspace" id="sub-ws"></div>`;
      ws.querySelectorAll("[data-sub]").forEach(b => {
        b.onclick = () => { AUDIO.playClick(); ui.app = b.dataset.sub; renderWorkspace(); refreshMeta(); };
      });
      const sub = ws.querySelector("#sub-ws");
      renderAppInto(sub, ui.app);
      return;
    }

    renderAppInto(ws, ui.app);
  }

  function renderAppInto(targetEl, appId) {
    switch (appId) {
      case "track":   return renderTrackView(targetEl, ctx);
      case "lab":     return renderLabView(targetEl, ctx);
      case "catlog":  return renderCatlogView(targetEl, ctx);
      case "flight":  return renderFlightView(targetEl, ctx);
      case "traject": return renderTrajectView(targetEl, ctx);
      case "spectra": return renderSpectraView(targetEl, ctx);
      case "launch":  return renderLaunchView(targetEl, ctx);
      case "network": return renderNetworkView(targetEl, ctx);
      case "agency":  return renderAgencyView(targetEl, ctx);
      case "archive": return renderArchiveView(targetEl, ctx);
      default:        return renderTrackView(targetEl, ctx);
    }
  }

  function refreshMeta() {
    const snap = core.getSnapshot();
    const alive = snap.objects.filter(o => o.alive).length;
    const ms = document.getElementById("meta-stats");
    if (ms) ms.textContent = `${alive.toLocaleString()} TRACKS`;
    const vp = document.getElementById("ver-pill");
    if (vp) vp.textContent = snap.version;

    const skyBtn = document.getElementById("btn-sky-mode");
    if (skyBtn) {
      skyBtn.textContent = ui.mp.connected ? "SHARED SKY: LIVE" : "SOLO SANDBOX";
      skyBtn.classList.toggle("shared-pill", ui.mp.connected);
    }
    const rsBtn = document.getElementById("btn-realsky");
    if (rsBtn) {
      rsBtn.textContent = `REAL SKY: ${ui.realSkyMode}`;
      rsBtn.classList.toggle("real-pill", ui.realSkyMode !== "OFF");
    }

    const nextOpBtn = document.getElementById("btn-next-op");
    if (nextOpBtn) {
      const show = snap.hasNextOp && snap.clockPolicy !== "Multiplayer_Realtime";
      nextOpBtn.style.display = show ? "" : "none";
      if (show) nextOpBtn.textContent = `NEXT OP (${fmtDur(Math.max(0, snap.nextOpEtaS - snap.nowS))}) ▸`;
    }

    const polBtn = document.getElementById("btn-clock-policy");
    if (polBtn) polBtn.textContent = snap.clockPolicy === "Multiplayer_Realtime" ? "CLOCK: 1:1 LIVE SHARED" : "CLOCK: SOLO SANDBOX";

    // Sync speed buttons
    for (const [id, sp] of [["spd-0", 0], ["spd-1", 1], ["spd-60", 60], ["spd-1k", 1000], ["spd-10k", 10000]]) {
      const b = document.getElementById(id);
      if (b) b.classList.toggle("on", ui.speed === sp);
    }

    renderDock();
    companion.render();
  }

  // Bind top bar controls
  const skyBtn = document.getElementById("btn-sky-mode");
  if (skyBtn) {
    skyBtn.onclick = () => {
      AUDIO.playClick();
      actions.toggleSharedSky(!ui.mp.connected);
    };
  }

  const rsBtn = document.getElementById("btn-realsky");
  if (rsBtn) {
    rsBtn.onclick = () => {
      AUDIO.playClick();
      const order = ["OFF", "OVERLAY", "ONLY"];
      ui.realSkyMode = order[(order.indexOf(ui.realSkyMode) + 1) % order.length];
      try { localStorage.setItem(REALSKY_MODE_KEY, ui.realSkyMode); } catch (_) {}
      if (ui.realSkyMode !== "OFF") shared.refreshLiveRealSky(core);
      renderWorkspace();
      refreshMeta();
    };
  }

  const guideBtn = document.getElementById("btn-guide");
  if (guideBtn) guideBtn.onclick = () => { AUDIO.playClick(); showGuideModal(); };
  const sysBtn = document.getElementById("btn-sys");
  if (sysBtn) sysBtn.onclick = () => {
    AUDIO.playClick();
    showSettingsModal({
      getSnapshot: () => core.getSnapshot(),
      downloadSave: actions.downloadSave,
      factoryReset: actions.factoryReset,
    });
  };

  // Bind bottom mission clock & warp controls
  function setSpeed(sp) {
    const snap = core.getSnapshot();
    if (snap.clockPolicy === "Multiplayer_Realtime" && sp > 1) {
      AUDIO.playAlert();
      setPrompt("Time warp disabled in 1:1 Shared Sky mode. Switch to Solo Sandbox to warp.");
      return;
    }
    ui.speed = sp;
    AUDIO.playClick();
    refreshMeta();
  }
  document.getElementById("spd-0").onclick = () => setSpeed(0);
  document.getElementById("spd-1").onclick = () => setSpeed(1);
  document.getElementById("spd-60").onclick = () => setSpeed(60);
  document.getElementById("spd-1k").onclick = () => setSpeed(1000);
  document.getElementById("spd-10k").onclick = () => { setSpeed(10000); document.getElementById("adv-popover").classList.remove("open"); };

  const advPop = document.getElementById("adv-popover");
  document.getElementById("btn-adv-toggle").onclick = ev => {
    ev.stopPropagation();
    AUDIO.playClick();
    advPop.classList.toggle("open");
  };
  document.addEventListener("click", ev => {
    if (!advPop.contains(ev.target) && ev.target.id !== "btn-adv-toggle") advPop.classList.remove("open");
    const gl = ev.target.closest?.("[data-gloss]");
    if (gl) { ev.stopPropagation(); openGlossary(gl.dataset.gloss, gl); }
    else if (!ev.target.closest?.(".gloss-pop")) closeGlossary();
  });

  function stepBy(dtS, label) {
    advPop.classList.remove("open");
    const r = actions.dispatchAndRefresh({ cmd: "advance", dtS });
    if (r?.ok) {
      AUDIO.playSignal();
      setPrompt(`Advanced ${label} · ${r.opsCompleted} op(s) finished · net ${r.netFunds >= 0 ? "+" : ""}$${Math.round(r.netFunds / 1000)}k.`);
    } else {
      AUDIO.playAlert();
      setPrompt(r?.msg || "Time step blocked by clock policy.");
    }
  }
  document.getElementById("btn-step-1h").onclick = () => stepBy(3600, "+1 Hour");
  document.getElementById("btn-step-12h").onclick = () => stepBy(12 * 3600, "+12 Hours");
  document.getElementById("btn-step-90d").onclick = () => stepBy(90 * DAY_S, "+90 Days");
  document.getElementById("btn-clock-policy").onclick = () => {
    advPop.classList.remove("open");
    actions.toggleSharedSky(!ui.mp.connected);
  };
  document.getElementById("btn-next-op").onclick = () => {
    const snap = core.getSnapshot();
    if (!snap.hasNextOp) return;
    stepBy(Math.max(1, snap.nextOpEtaS - snap.nowS + 1), "to next operation");
  };

  // Visual-only ±3h orbit preview scrubber
  const trackEl = document.getElementById("timeline-track");
  const playheadEl = document.getElementById("timeline-playhead");
  const liveBtn = document.getElementById("btn-preview-live");
  function updatePreviewUi() {
    const pct = 50 + (ui.previewOffsetS / (3 * 3600)) * 50;
    playheadEl.style.left = `${Math.max(0, Math.min(100, pct))}%`;
    liveBtn.style.display = Math.abs(ui.previewOffsetS) > 30 ? "" : "none";
  }
  let scrubbing = false;
  function applyScrub(clientX) {
    const r = trackEl.getBoundingClientRect();
    const frac = Math.max(0, Math.min(1, (clientX - r.left) / Math.max(1, r.width)));
    ui.previewOffsetS = Math.round((frac - 0.5) * 6 * 3600);
    updatePreviewUi();
  }
  trackEl.addEventListener("pointerdown", ev => { scrubbing = true; trackEl.setPointerCapture?.(ev.pointerId); applyScrub(ev.clientX); });
  trackEl.addEventListener("pointermove", ev => { if (scrubbing) applyScrub(ev.clientX); });
  trackEl.addEventListener("pointerup", () => { scrubbing = false; });
  liveBtn.onclick = () => { AUDIO.playClick(); ui.previewOffsetS = 0; updatePreviewUi(); };

  // Keyboard shortcuts
  window.addEventListener("keydown", ev => {
    if (ev.target && /INPUT|TEXTAREA|SELECT/.test(ev.target.tagName)) return;
    if (ev.key === " ") { ev.preventDefault(); setSpeed(ui.speed > 0 ? 0 : 1); }
    else if (ev.key === "Escape") { closeGlossary(); exitFocus(ui.cam); renderWorkspace(); }
    else if (ev.key.toLowerCase() === "f" && ui.selectedObjId != null) { actions.focusObject(ui.selectedObjId); }
    else if (ev.key === "0") { ui.surfaceMode = ui.surfaceMode === "mission" ? "guided" : "mission"; renderWorkspace(); refreshMeta(); }
    else if (ev.key >= "1" && ev.key <= "9") {
      const idx = Number(ev.key) - 1;
      if (ALL_APPS[idx]) actions.navigateTo(ALL_APPS[idx].id);
    }
  });

  // Deep-link support from landing page (#lab, #flight, #agency, #catlog, #account)
  const hashTarget = (location.hash || "").replace(/^#/, "").toLowerCase();
  if (hashTarget === "account") {
    setTimeout(() => account.openModal(), 120);
  } else if (ALL_APPS.some(a => a.id === hashTarget)) {
    ui.app = hashTarget;
  }

  // Initial render + boot background sync
  renderWorkspace();
  refreshMeta();
  account.refreshOnBoot();
  if (ui.mp.connected) shared.startPolling();
  if (ui.realSkyMode !== "OFF") shared.refreshLiveRealSky(core);

  if (!localStorage.getItem(ONBOARD_KEY)) {
    showHandoverModal(() => {
      try { localStorage.setItem(ONBOARD_KEY, "1"); } catch (_) {}
      AUDIO.playSignal();
    });
  } else if (offlineDigest) {
    showReturnDigestModal(offlineDigest);
  }

  // 60 FPS zero-copy WASM rendering + 1 Hz authoritative simulation advance loop
  let lastFrameMs = performance.now();
  let simAccumS = 0;
  let lastUiClockS = -1;
  let lastSaveMs = performance.now();

  function tick(nowMs) {
    const dtRealS = Math.min(0.25, Math.max(0, (nowMs - lastFrameMs) / 1000));
    lastFrameMs = nowMs;

    if (ui.speed > 0) {
      simAccumS += dtRealS * ui.speed;
      if (simAccumS >= 1.0) {
        const stepS = Math.floor(simAccumS);
        simAccumS -= stepS;
        const adv = core.dispatch({ cmd: "advance", dtS: stepS });
        if (adv?.ok) {
          if (adv.opsCompleted > 0 || adv.newEvents > 0 || adv.netFunds !== 0) {
            core.refreshSnapshot(true);
            if (adv.opsCompleted > 0) AUDIO.playSignal();
            renderWorkspace();
            refreshMeta();
            scheduleSave(false);
          } else {
            core.syncClock(adv.nowS, adv.rev);
          }
        }
      }
    }

    const snap = core.getSnapshot();
    const clockS = Math.floor(snap.nowS + ui.previewOffsetS);
    if (clockS !== lastUiClockS) {
      lastUiClockS = clockS;
      const tEl = document.getElementById("tape-time");
      if (tEl) {
        tEl.textContent = ui.previewOffsetS
          ? `${fmtClock(clockS - snap.epoch)} (PREVIEW)`
          : fmtClock(clockS - snap.epoch);
      }
      const nextOpBtn = document.getElementById("btn-next-op");
      if (nextOpBtn && snap.hasNextOp && snap.clockPolicy !== "Multiplayer_Realtime") {
        nextOpBtn.textContent = `NEXT OP (${fmtDur(Math.max(0, snap.nextOpEtaS - snap.nowS))}) ▸`;
      }
    }

    if (nowMs - lastSaveMs > 20_000) {
      lastSaveMs = nowMs;
      scheduleSave(false);
    }

    const canvas = document.getElementById("track-canvas");
    if (canvas) {
      renderViewport3D(canvas, core, ui.cam, {
        selectedObjId: ui.selectedObjId,
        selectedRealId: ui.selectedRealId,
        previewOffsetS: ui.previewOffsetS,
        realSkyMode: ui.realSkyMode,
      });
    }

    requestAnimationFrame(tick);
  }
  requestAnimationFrame(tick);
}

boot().catch(err => {
  console.error("[0rb1t] Boot failed:", err);
  const ws = document.getElementById("workspace");
  if (ws) {
    ws.innerHTML = `<div style="padding:24px;color:var(--alert);"><b>0RB1T WASM BOOT ERROR</b><br>${String(err?.message || err)}</div>`;
  }
});
