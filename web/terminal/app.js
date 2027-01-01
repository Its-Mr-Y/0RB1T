// 0RB1T v6 — Unified Workstation Orchestrator (Zero-Bundler ES Modules + Odin WASM Core)
// Zero duplicated physics or agency math in JS — all simulation executes inside `0rb1t-core.wasm`.

import { DAY_S, OrbitCore } from "./src/wasm_core.js";
import { closeGlossary, escHtml, fmtClock, fmtDur, openGlossary } from "./src/format.js";
import { createCamera, exitFocus, focusObject, focusRealObject, renderViewport3D } from "./src/viewport3d.js";
import { preloadCorePlanets, setOnPlanetTextureReady } from "./src/planets3d.js";
import { createCompanion } from "./src/companion.js";
import { createAccountClient } from "./src/account.js";
import { createSharedSkyClient, loadMpConfig, saveMpConfig } from "./src/shared_sky.js";
import { showGuideModal, showHandoverModal, showReturnDigestModal, showSettingsModal, hasActiveModal, closeActiveModal } from "./src/modals.js";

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
const CAM_PRESET_KEY = "0rb1t_cam_preset_v6";
const CORRUPT_KEY = "0rb1t_corrupt_save_backup";
const TUCK_KEY = "0rb1t_orbi_tucked_v4";
const SEEN_MILESTONE_KEY = "0rb1t_orbi_seen_ms_v4";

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
  { id: "catlog",  label: "CATALOG" },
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

function readStore(key, fallback = null) {
  try { const v = localStorage.getItem(key); return v == null ? fallback : v; }
  catch (_) { return fallback; }
}
function writeStore(key, val) {
  try { localStorage.setItem(key, String(val)); return true; }
  catch (_) { return false; }
}
function loadJson(key, fallback) {
  try { const v = JSON.parse(readStore(key, "null") || "null"); return v ?? fallback; }
  catch (_) { return fallback; }
}

async function boot() {
  const ws = document.getElementById("workspace");
  ws.innerHTML = `<div style="display:flex;align-items:center;justify-content:center;height:100%;color:var(--ink-dim);letter-spacing:0.12em;">INITIALIZING 0RB1T ODIN WASM CORE…</div>`;

  const core = await OrbitCore.load("./0rb1t-core.wasm");

  // Restore saved session or seed fresh Solar System
  let offlineDigest = null;
  const rawSaved = readStore(SAVE_KEY, null);
  let saved = null, corruptSave = false, saveSeq = 0;
  try { saved = rawSaved == null ? null : JSON.parse(rawSaved); } catch (_) {}
  if (saved && saved.schema === 6 && saved.seed && saved.nowS) {
    saveSeq = Number(saved.saveSeq) || 0;
    core.init(saved.seed, 0, saved.nowS);
    const imp = core.dispatch({ cmd: "import_save", ...saved });
    if (imp?.ok) {
      const elapsedS = Math.floor((Date.now() - (saved.lastWallMs || Date.now())) / 1000);
      if (elapsedS > 10) {
        if (elapsedS > 90 * DAY_S) offlineDigest = { elapsedS: 90 * DAY_S, capped: true };
        const snap = core.refreshSnapshot(true);
        const dig = core.dispatch({ cmd: "advance", targetS: snap.nowS + Math.min(elapsedS, 90 * DAY_S) });
        if (dig?.ok && elapsedS >= 600) offlineDigest = { ...dig, capped: elapsedS > 90 * DAY_S };
      }
    } else {
      corruptSave = true;
      if (rawSaved != null) writeStore(CORRUPT_KEY, rawSaved);
      core.init(2026, 7, Math.floor(Date.now() / 1000));
    }
  } else {
    if (rawSaved != null) {
      corruptSave = true;
      writeStore(CORRUPT_KEY, rawSaved);
    }
    core.init(2026, 7, Math.floor(Date.now() / 1000));
  }

  const initSnap = core.refreshSnapshot(true);
  const ownedCraft = initSnap.objects.find(o => o.alive && o.own === initSnap.agency.id && o.kind !== "STN")
    || initSnap.objects.find(o => o.alive && o.own === initSnap.agency.id)
    || initSnap.objects[0];
  const ownedProbe = initSnap.objects.find(o => o.alive && o.own === initSnap.agency.id && o.kind !== "STN") || null;
  const starterTarget = initSnap.objects.find(o => o.alive && o.kind === "UNID" && o.parent === "Earth");
  const restoredCamPreset = readStore(CAM_PRESET_KEY, "Earth_LEO");

  const savedSurface = (() => {
    const v = readStore(SURFACE_KEY); return (v === "full" || v === "guided" || v === "mission") ? v : "guided";
  })();
  const savedRsMode = (() => {
    const v = readStore(REALSKY_MODE_KEY); return (v === "OFF" || v === "OVERLAY" || v === "ONLY") ? v : "OFF";
  })();

  const ui = {
    app: "track",
    surfaceMode: savedSurface,
    realSkyMode: savedRsMode,
    speed: 1,
    previewOffsetS: 0,
    cam: createCamera(restoredCamPreset || "Earth_LEO"),
    selectedObjId: !initSnap.progress?.milestones?.observe ? (starterTarget?.id ?? ownedCraft?.id ?? null) : (ownedCraft?.id ?? null),
    selectedFleetId: ownedCraft?.id ?? null,
    selectedRealId: null,
    selectedOp: "observe",
    selectedMode: "standard",
    catSearch: "",
    catKind: "ALL",
    catParent: "ALL",
    trajectDest: "Mars",
    trajectProbeId: ownedProbe?.id ?? 0,
    trajectAero: false,
    archiveShowHist: false,
    wl: loadJson(WATCHLIST_KEY, { dismissed: false }),
    mp: loadMpConfig(initSnap.agency.id),
    launchBp: {
      name: initSnap.progress?.milestones?.launchSat ? "RELAY-ONE" : "",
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
  let lastSavedRev = core.getSnapshot().rev;
  let staleSave = false;
  function exportSaveObj() {
    const obj = core.dispatch({ cmd: "export_save" });
    obj.lastWallMs = Date.now();
    obj.saveSeq = ++saveSeq;
    return obj;
  }

  function saveNow(syncImmediate = false) {
    if (corruptSave && !syncImmediate) return;
    if (staleSave) { setPrompt("A newer save exists in another tab. This tab will not overwrite it."); return; }
    if (saveTimer) { clearTimeout(saveTimer); saveTimer = null; }
    const rev = core.getSnapshot().rev;
    if (rev === lastSavedRev && !syncImmediate) return;
    writeStore(SAVE_KEY, JSON.stringify(exportSaveObj()));
    lastSavedRev = rev;
    account.onLocalSave(syncImmediate);
  }
  function scheduleSave(syncImmediate = false) {
    if (syncImmediate) { saveNow(true); return; }
    if (saveTimer) clearTimeout(saveTimer);
    saveTimer = setTimeout(() => saveNow(false), 350);
  }

  window.addEventListener("storage", ev => {
    if (ev.key !== SAVE_KEY || !ev.newValue) return;
    try {
      const incoming = JSON.parse(ev.newValue);
      if (Number(incoming.saveSeq) > saveSeq) {
        staleSave = true;
        setPrompt("A newer save exists in another tab. Reload this tab before saving more progress.");
      }
    } catch (_) {}
  });

  function validateSelections() {
    const snap = core.getSnapshot();
    if (!snap.objects.some(o => o.alive && o.id === ui.selectedObjId)) {
      ui.selectedObjId = snap.objects.find(o => o.alive && o.kind === "UNID" && o.parent === "Earth")?.id ?? snap.objects.find(o => o.alive)?.id ?? null;
    }
    if (!snap.objects.some(o => o.alive && o.id === ui.selectedFleetId)) ui.selectedFleetId = snap.objects.find(o => o.alive)?.id ?? null;
    if (ui.selectedRealId && !core.getRealSkyById(ui.selectedRealId)) ui.selectedRealId = null;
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
        validateSelections();
        corruptSave = false; staleSave = false;
        writeStore(CORRUPT_KEY, "");
        saveNow(true);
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
        bus: "MicroSat", prop: "HallIon", propKg: 200,
        powerSource: "Solar", launcher: "Small", targetBody: "Earth",
        radHardening: 0.25, heatShieldKg: 0, instruments: ["Optical", "RelayDish"],
      });
    },
    getLaunchName: () => ui.launchBp.name || "",
    isSignedIn: () => Boolean(account.getSession()),
    openAccountModal: () => account.openModal(),
    playClick: () => AUDIO.playClick(),
    playMilestone: () => AUDIO.playMilestone?.(),
  });

  const actions = {
    render: () => { renderWorkspace(); refreshMeta(); },
    setPrompt,
    playClick: () => AUDIO.playClick(),
    playLock: () => AUDIO.playLock(),
    playSignal: () => AUDIO.playSignal(),
    playAlert: () => AUDIO.playAlert(),
    saveWatchlist: () => { writeStore(WATCHLIST_KEY, JSON.stringify(ui.wl)) },

    navigateTo(appId) {
      if (ui.surfaceMode === "mission") {
        ui.surfaceMode = "guided";
        writeStore(SURFACE_KEY, ui.surfaceMode);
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

    setRealSkyMode(mode) {
      ui.realSkyMode = mode;
      writeStore(REALSKY_MODE_KEY, mode);
      if (mode === "OFF") { ui.selectedRealId = null; exitFocus(ui.cam); }
      else shared.refreshLiveRealSky(core);
      markViewportDirty();
      renderWorkspace(); refreshMeta();
    },
    restoreWatchlist() { ui.wl = loadJson(WATCHLIST_KEY, { dismissed: false }); renderWorkspace(); },

    dispatchAndRefresh(payload) {
      if (payload?.cmd === "start_op" && ui.previewOffsetS !== 0) {
        ui.previewOffsetS = 0; updatePreviewUi(); markViewportDirty();
        setPrompt("Returned to live time to start operation");
      }
      const res = core.dispatch(payload);
      core.refreshSnapshot(true);
      validateSelections();
      markViewportDirty();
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
        validateSelections();
        corruptSave = false; staleSave = false;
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
      [WATCHLIST_KEY, TUCK_KEY, SEEN_MILESTONE_KEY, CORRUPT_KEY].forEach(k => writeStore(k, ""));
      ui.wl = { dismissed: false };
      corruptSave = false; staleSave = false;
      exitFocus(ui.cam);
      const snap = core.refreshSnapshot(true);
      const stTarget = snap.objects.find(o => o.alive && o.kind === "UNID" && o.parent === "Earth");
      const home = snap.objects.find(o => o.alive && o.own === snap.agency.id) || snap.objects[0];
      ui.selectedObjId = stTarget?.id ?? home?.id ?? null;
      ui.selectedFleetId = home?.id ?? null;
      ui.trajectProbeId = 0;
      ui.launchBp.name = "";
      markViewportDirty();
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
      html += `<button class="mode-btn" data-surface="guided" type="button">GUIDED</button>`;
    }
    dock.innerHTML = html;

    dock.querySelectorAll("[data-nav]").forEach(b => {
      b.onclick = () => { AUDIO.playClick(); ui.app = b.dataset.nav; renderWorkspace(); refreshMeta(); };
    });
    dock.querySelectorAll("[data-surface]").forEach(b => {
      b.onclick = () => {
        AUDIO.playClick();
        ui.surfaceMode = b.dataset.surface;
        writeStore(SURFACE_KEY, ui.surfaceMode);
        renderWorkspace();
        refreshMeta();
      };
    });
  }

  function renderWorkspace() {
    markViewportDirty();
    if (ui.surfaceMode === "mission") {
      renderMissionCtrlView(ws, ctx);
      return;
    }

    const opsGroup = ui.surfaceMode === "guided" && OPS_TABS.some(t => t.id === ui.app);
    const recGroup = ui.surfaceMode === "guided" && REC_TABS.some(t => t.id === ui.app);

    if (opsGroup || recGroup) {
      const groupKey = opsGroup ? "ops" : "rec";
      const tabs = opsGroup ? OPS_TABS : REC_TABS;
      const cur = tabs.find(t => t.id === ui.app) || tabs[0];
      const existingSub = (ws.dataset.subGroup === groupKey && ws.dataset.subApp === ui.app) ? ws.querySelector("#sub-ws") : null;
      if (existingSub) {
        renderAppInto(existingSub, ui.app);
        return;
      }
      delete ws.dataset.mountedView;
      ws.dataset.subGroup = groupKey;
      ws.dataset.subApp = ui.app;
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

    delete ws.dataset.subGroup;
    delete ws.dataset.subApp;
    renderAppInto(ws, ui.app);
  }

  function renderAppInto(targetEl, appId) {
    if (appId !== "track" && appId !== "launch" && targetEl === ws) delete ws.dataset.mountedView;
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

  let lastDockSig = "", lastCompanionSig = "";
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

    const sciCnt = (snap.scienceQueue || []).length;
    const readyCtr = (snap.agency.contracts || []).filter(c => !c.completed && c.accepted && c.fulfilled).length;
    const activeOps = (snap.operations || []).filter(o => !o.completed).length;
    const dockSig = `${ui.surfaceMode}|${ui.app}|${sciCnt}|${readyCtr}|${activeOps}`;
    if (dockSig !== lastDockSig) { lastDockSig = dockSig; renderDock(); }
    const companionSig = `${ui.app}|${ui.selectedObjId}|${JSON.stringify(snap.progress?.milestones || {})}|${sciCnt}|${activeOps}`;
    if (companionSig !== lastCompanionSig) { lastCompanionSig = companionSig; companion.render(); }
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
      writeStore(REALSKY_MODE_KEY, ui.realSkyMode);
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
  document.addEventListener("keydown", ev => {
    const gl = ev.target.closest?.("[data-gloss]");
    if (gl && (ev.key === "Enter" || ev.key === " ")) { ev.preventDefault(); openGlossary(gl.dataset.gloss, gl); }
  });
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
  const clockPolBtn = document.getElementById("btn-clock-policy");
  if (clockPolBtn) {
    clockPolBtn.onclick = () => {
      advPop.classList.remove("open");
      actions.toggleSharedSky(!ui.mp.connected);
    };
  }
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
    trackEl.setAttribute("aria-valuenow", String(ui.previewOffsetS));
  }
  let scrubbing = false;
  let viewportDirty = true;
  function markViewportDirty() { viewportDirty = true; }
  setOnPlanetTextureReady(markViewportDirty);
  preloadCorePlanets();
  function applyScrub(clientX) {
    const r = trackEl.getBoundingClientRect();
    const frac = Math.max(0, Math.min(1, (clientX - r.left) / Math.max(1, r.width)));
    ui.previewOffsetS = Math.round((frac - 0.5) * 6 * 3600);
    updatePreviewUi(); markViewportDirty();
  }
  trackEl.setAttribute("role", "slider");
  trackEl.setAttribute("tabindex", "0");
  trackEl.setAttribute("aria-label", "Orbit preview time offset");
  trackEl.setAttribute("aria-valuemin", "-10800");
  trackEl.setAttribute("aria-valuemax", "10800");
  trackEl.addEventListener("pointerdown", ev => { scrubbing = true; trackEl.setPointerCapture?.(ev.pointerId); applyScrub(ev.clientX); });
  trackEl.addEventListener("pointermove", ev => { if (scrubbing) applyScrub(ev.clientX); });
  const endScrub = () => { scrubbing = false; };
  trackEl.addEventListener("pointerup", endScrub);
  trackEl.addEventListener("pointercancel", endScrub);
  trackEl.addEventListener("keydown", ev => {
    const step = ev.shiftKey ? 600 : 60;
    if (ev.key === "ArrowLeft" || ev.key === "ArrowRight") ui.previewOffsetS += (ev.key === "ArrowLeft" ? -step : step);
    else if (ev.key === "Home") ui.previewOffsetS = -10800;
    else if (ev.key === "End") ui.previewOffsetS = 10800;
    else if (ev.key === "PageUp" || ev.key === "PageDown") ui.previewOffsetS += ev.key === "PageUp" ? 1800 : -1800;
    else return;
    ev.preventDefault(); ui.previewOffsetS = Math.max(-10800, Math.min(10800, ui.previewOffsetS)); updatePreviewUi(); markViewportDirty();
  });
  liveBtn.onclick = () => { AUDIO.playClick(); ui.previewOffsetS = 0; updatePreviewUi(); markViewportDirty(); };

  // Keyboard shortcuts
  window.addEventListener("keydown", ev => {
    if (account.hasActiveModal?.()) { if (ev.key === "Escape") account.closeModal?.(); return; }
    if (hasActiveModal()) { if (ev.key === "Escape") closeActiveModal(); return; }
    if (ev.target && ( /INPUT|TEXTAREA|SELECT|BUTTON|A|SUMMARY/.test(ev.target.tagName) || ev.target.closest?.('[role="button"], [role="slider"]'))) return;
    if (ev.key === " ") { ev.preventDefault(); setSpeed(ui.speed > 0 ? 0 : 1); }
    else if (ev.key === "Escape") { closeGlossary(); exitFocus(ui.cam); renderWorkspace(); markViewportDirty(); }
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

  if (corruptSave) setPrompt("A local save is corrupt or uses an unsupported schema. It was preserved for recovery; import a valid JSON save or Factory Reset to replace it.");
  if (offlineDigest?.capped) setPrompt("Offline catch-up was capped at 90 days; elapsed time beyond the cap was not simulated.");
  if (!readStore(ONBOARD_KEY)) {
    showHandoverModal(choice => {
      writeStore(ONBOARD_KEY, "1");
      if (choice && typeof choice.audio === "boolean") AUDIO.setEnabled?.(choice.audio);
      AUDIO.playSignal();
      if (offlineDigest) setTimeout(() => showReturnDigestModal(offlineDigest, core.getSnapshot()), 220);
    });
  } else if (offlineDigest) {
    showReturnDigestModal(offlineDigest, core.getSnapshot());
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
            markViewportDirty();
            if (adv.opsCompleted > 0) AUDIO.playSignal();
            renderWorkspace();
            refreshMeta();
            scheduleSave(false);
          } else {
            core.syncClock(adv.nowS, adv.rev);
            markViewportDirty();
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
      if (core.getSnapshot().rev !== lastSavedRev) scheduleSave(false);
    }

    const canvas = document.getElementById("track-canvas");
    if (canvas && !canvas.dataset.dirtyBound) {
      canvas.dataset.dirtyBound = "1";
      ["pointerdown", "pointermove", "wheel", "dblclick"].forEach(type => canvas.addEventListener(type, markViewportDirty, { passive: true }));
    }
    if (canvas && !document.hidden && (ui.speed > 0 || viewportDirty)) {
      renderViewport3D(canvas, core, ui.cam, {
        selectedObjId: ui.selectedObjId,
        selectedRealId: ui.selectedRealId,
        previewOffsetS: ui.previewOffsetS,
        realSkyMode: ui.realSkyMode,
      });
      if (ui.cam.preset) writeStore(CAM_PRESET_KEY, ui.cam.preset);
      viewportDirty = false;
    }

    if (!document.hidden) requestAnimationFrame(tick);
  }
  requestAnimationFrame(tick);
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) { lastFrameMs = performance.now(); markViewportDirty(); requestAnimationFrame(tick); }
  });
  window.addEventListener("resize", markViewportDirty);
}

boot().catch(err => {
  console.error("[0rb1t] Boot failed:", err);
  const ws = document.getElementById("workspace");
  if (ws) {
    ws.innerHTML = `<div style="padding:24px;color:var(--alert);"><b>0RB1T WASM BOOT ERROR</b><br>${escHtml(String(err?.message || err))}<br><button type="button" id="boot-retry">RETRY INITIALIZATION</button></div>`;
    ws.querySelector("#boot-retry")?.addEventListener("click", () => location.reload());
  }
});
