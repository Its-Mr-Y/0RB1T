// 0RB1T (0RB1T.DEV) -- Monochrome Archival Aerospace Workstation UI (9 Applications + Live 3D Viewport)
(function () {
  "use strict";
  const E = window.OrbitEngine;
  const V3 = window.OrbitViewport3D;
  const D = window.ORBIT_DOSSIERS || {};
  const SAVE_KEY = "0rb1t_workstation_save_v1";

  const APPS = [
    { id: "track",   label: "TRACK" },
    { id: "catlog",  label: "CATLOG" },
    { id: "flight",  label: "FLIGHT" },
    { id: "traject", label: "TRAJECT" },
    { id: "spectra", label: "SPECTRA" },
    { id: "launch",  label: "LAUNCH" },
    { id: "network", label: "NETWORK" },
    { id: "agency",  label: "AGENCY" },
    { id: "archive", label: "ARCHIVE" },
  ];

  function fmtMoney(n) {
    if (Math.abs(n) >= 1e6) return `$${(n / 1e6).toFixed(2)}M`;
    if (Math.abs(n) >= 1e3) return `$${(n / 1e3).toFixed(1)}k`;
    return `$${n}`;
  }

  function fmtClock(elapsedS) {
    const neg = elapsedS < 0;
    const s = Math.abs(Math.floor(elapsedS));
    const days = Math.floor(s / 86400);
    const hrs = Math.floor((s % 86400) / 3600);
    const mins = Math.floor((s % 3600) / 60);
    const secs = s % 60;
    const hh = String(hrs).padStart(2, "0");
    const mm = String(mins).padStart(2, "0");
    const ss = String(secs).padStart(2, "0");
    return `${neg ? "-" : ""}T+ ${String(days).padStart(2, "0")}d ${hh}:${mm}:${ss}`;
  }

  function loadOrSeed() {
    try {
      const raw = localStorage.getItem(SAVE_KEY);
      if (raw) {
        const parsed = JSON.parse(raw);
        if (parsed && parsed.version === 1 && Array.isArray(parsed.objects) && parsed.objects.length > 100) {
          const elapsedS = Math.floor((Date.now() - (parsed.lastWallMs || Date.now())) / 1000);
          if (elapsedS > 5) {
            E.advanceUniverse(parsed, parsed.nowS + Math.min(elapsedS, 90 * E.DAY_S));
          }
          return parsed;
        }
      }
    } catch (_) {}
    return E.seedState(2026);
  }

  let saveTimer = null;
  function saveStateNow() {
    if (saveTimer) { clearTimeout(saveTimer); saveTimer = null; }
    try {
      ui.st.lastWallMs = Date.now();
      localStorage.setItem(SAVE_KEY, JSON.stringify(ui.st));
    } catch (_) {}
  }
  function saveState() {
    if (saveTimer) clearTimeout(saveTimer);
    saveTimer = setTimeout(saveStateNow, 350);
  }

  const stInit = loadOrSeed();
  const wren = stInit.objects.find(o => o.designation === "WREN-01") || stInit.objects[0];

  const ui = {
    st: stInit,
    cam: V3.createCamera(),
    app: (location.hash || "#track").replace("#", "").toLowerCase(),
    selectedObjId: wren.id,
    selectedProbeId: wren.id,
    inspMode: "track", // 3-segment inspector strip: "track" | "survey" | "ops"
    timeRate: 1,       // 0 = paused, 1 = real-time, 60, 1000, 10000
    catFilter: "ALL",
    catSearch: "",
    catPage: 0,
    archiveFilter: "ALL",
    trajectDest: "Jupiter",
    launchTarget: "Jupiter",
    bp: {
      name: "0RB1T-JOVE-1", bus: "DeepSpace", prop: "HallIon", propKg: 2400,
      instruments: ["Optical", "MassSpec", "RelayDish"], launcher: "Medium",
    },
    autonomy: { capture: true, survey: true, minePt: true, evade: true, safeMode: true },
    msg: "Drag 3D to orbit · Scroll to zoom · Double-click any dot to follow.",
  };
  if (!APPS.some(a => a.id === ui.app)) ui.app = "track";

  function findObj(id) { return ui.st.objects.find(o => o.id === id); }

  function setMsg(m) {
    ui.msg = m;
    const el = document.getElementById("sys-prompt");
    if (el) el.textContent = m;
  }

  const domCache = { meta: "", ctx: "", time: "", ph: "", rate: -1 };

  function updateChrome(force) {
    const alive = ui.st.objects.filter(o => o.alive).length;
    const metaTxt = `${alive.toLocaleString()} TRACKS · FUNDS ${fmtMoney(ui.st.agency.funds)} · ALERTS ${ui.st.events.length}`;
    if (force || metaTxt !== domCache.meta) {
      domCache.meta = metaTxt;
      const meta = document.getElementById("meta-stats");
      if (meta) meta.textContent = metaTxt;
    }

    const focusObj = ui.cam.focusObjId != null ? findObj(ui.cam.focusObjId) : null;
    const modeTxt = focusObj
      ? `FOLLOW ${E.visibleName(ui.st, focusObj)}`
      : (V3.PRESETS[ui.cam.preset]?.label || "SOLAR NETWORK");
    if (force || modeTxt !== domCache.ctx) {
      domCache.ctx = modeTxt;
      const ctxEl = document.getElementById("station-ctx");
      if (ctxEl) ctxEl.innerHTML = `${modeTxt} <span class="slash">/</span> STN 01 <span class="slash">/</span> SHIFT B`;
    }

    const timeTxt = fmtClock(ui.st.nowS - ui.st.epoch);
    if (force || timeTxt !== domCache.time) {
      domCache.time = timeTxt;
      const tt = document.getElementById("tape-time");
      if (tt) tt.textContent = timeTxt;
    }

    const cycleS = 6 * 3600;
    const phase = (((ui.st.nowS - ui.st.epoch) % cycleS) + cycleS) % cycleS;
    const phStr = `${((phase / cycleS) * 100).toFixed(1)}%`;
    if (force || phStr !== domCache.ph) {
      domCache.ph = phStr;
      const ph = document.getElementById("timeline-playhead");
      if (ph) ph.style.left = phStr;
    }

    if (force || ui.timeRate !== domCache.rate) {
      domCache.rate = ui.timeRate;
      for (const [id, rate] of [["spd-0", 0], ["spd-1", 1], ["spd-60", 60], ["spd-1k", 1000], ["spd-10k", 10000]]) {
        const b = document.getElementById(id);
        if (b) b.classList.toggle("on", ui.timeRate === rate);
      }
    }
  }

  function renderDock() {
    const dock = document.getElementById("app-dock");
    dock.innerHTML = "";
    for (const a of APPS) {
      const b = document.createElement("button");
      b.textContent = a.label;
      if (ui.app === a.id) b.classList.add("active");
      b.onclick = () => { ui.app = a.id; location.hash = a.id; renderAll(); };
      dock.appendChild(b);
    }
  }

  function getDossier(obj) {
    const idx = obj.id;
    if (obj.kind === "DER" && D.derelicts?.length) {
      const d = D.derelicts[idx % D.derelicts.length];
      return `<div><b>FORMER:</b> ${d.former_name} (${d.operator}, lost ${d.year_lost})</div><div><b>FAULT:</b> ${d.failure_mode}</div><div><b>RECOVERY:</b> ${d.repurpose_note}</div>`;
    }
    if (obj.kind === "UNID" && D.unids?.length) {
      const d = D.unids[idx % D.unids.length];
      const know = ui.st.knowledge[obj.id];
      return `<div class="sig"><b>TRACKING:</b> ${d.initial_sig}</div><div><b>SPECTRA:</b> ${d.spectral_hint}</div>` +
        (know && know.level >= 4 ? `<div class="ok"><b>CLASSIFIED:</b> ${d.classified_note}</div>` : `<div class="dim">[OBSERVE TWICE THEN CLASSIFY TO DECODE]</div>`);
    }
    if ((obj.kind === "AST" || obj.kind === "COM") && D.small_bodies?.length) {
      const want = obj.kind === "COM" ? "comet" : "asteroid";
      const pool = D.small_bodies.filter(x => x.kind === want);
      const d = (pool.length ? pool : D.small_bodies)[idx % (pool.length || D.small_bodies.length)];
      return `<div><b>CATALOG ALIAS:</b> ${d.nickname} (${d.kind})</div><div><b>SURVEY:</b> ${d.survey_note}</div><div class="dim"><b>DYNAMICS:</b> ${d.hazard_note}</div>`;
    }
    if (obj.kind === "SAT" && D.satellites?.length) {
      const d = D.satellites[idx % D.satellites.length];
      return `<div><b>MISSION:</b> ${d.mission} · <b>BUS:</b> ${d.bus_tag}</div><div><b>DIAGNOSTIC:</b> ${d.service_note}</div>`;
    }
    if ((obj.kind === "STN" || obj.kind === "MOON") && D.infrastructure?.length) {
      const d = D.infrastructure[idx % D.infrastructure.length];
      return `<div><b>FACILITY:</b> ${d.site_name} (${d.body})</div><div><b>ISRU/OPS:</b> ${d.resource_note}</div>`;
    }
    return `<div class="dim">Continuously tracked by the 0RB1T Deep Space Network surveillance array.</div>`;
  }

  function scienceBonus() {
    return 1 + (ui.st.agency.deepDishes || 0) * 0.25;
  }

  function chargeDispatch(obj) {
    const fee = E.dispatchFee(ui.st, obj.orbit.parent);
    if (fee <= 0) return { ok: true, fee: 0, note: "local agency vehicle" };
    if (ui.st.agency.funds < fee) {
      setMsg(`Need ${fmtMoney(fee)} contractor dispatch fee in ${E.BODIES[obj.orbit.parent].name} (or deploy your own probe there for $0).`);
      return { ok: false, fee };
    }
    ui.st.agency.funds -= fee;
    return { ok: true, fee, note: `dispatch -${fmtMoney(fee)}` };
  }

  function doAction(kind, objId) {
    const obj = findObj(objId);
    if (!obj || !obj.alive) return setMsg("Target no longer intact.");
    const now = ui.st.nowS;
    const ePos = E.bodyHelio("Earth", now).p;
    const oPos = E.objHelio(obj.orbit, now).p;
    const lt = E.vDist(ePos, oPos) / E.C_KM_S;
    const sMult = scienceBonus();

    if (kind === "observe") {
      const cur = ui.st.knowledge[obj.id] || { level: 0, sigma: 1e6, obsCnt: 0, cat: false, lastObs: now };
      cur.obsCnt += 1; cur.lastObs = now;
      const dishDiv = Math.pow(0.5, ui.st.agency.deepDishes || 0);
      let rew = 15000;
      if (cur.level === 0) { cur.level = 1; cur.sigma = 60 * dishDiv; }
      else if (cur.level === 1) { cur.level = 2; cur.sigma = 8 * dishDiv; rew = 45000; }
      else if (cur.level === 2) { cur.level = 3; cur.sigma = 1 * dishDiv; cur.cat = true; rew = 85000; }
      else cur.sigma = Math.max(0.05, cur.sigma * 0.5);
      if (!obj.discoveredBy && obj.kind !== "MOON" && obj.kind !== "STN") {
        obj.discoveredBy = ui.st.agency.id; rew += 120000;
        E.pushEvent(ui.st, now, "DISCOVERY", obj.id, `First discovery logged: ${obj.unid}`, `${ui.st.agency.id} established initial track (1-way LT ${lt.toFixed(1)} s).`);
      }
      rew = Math.round(rew * sMult);
      ui.st.knowledge[obj.id] = cur;
      ui.st.agency.funds += rew; ui.st.agency.scienceSold += rew;
      setMsg(`Fix acquired on ${E.visibleName(ui.st, obj)} · LVL ${cur.level}/4 · sigma ${cur.sigma.toFixed(1)} km · +${fmtMoney(rew)}`);
    } else if (kind === "survey") {
      if (obj.kind === "UNID") {
        obj.kind = obj.trueKind;
        obj.spectral = obj.kind === "AST" ? "M-Type (Metallic / Pt-Group)" : "A-Type (Al-Ti Spacecraft Alloy)";
        ui.st.knowledge[obj.id] = { level: 4, sigma: 0.5, obsCnt: 3, cat: true, lastObs: now };
        const rew = Math.round(175000 * sMult);
        ui.st.agency.funds += rew; ui.st.agency.scienceSold += rew;
        E.pushEvent(ui.st, now, "CLASSIFIED", obj.id, `${obj.unid} classified as ${obj.kind} (${obj.designation})`, `Trajectory fit & spectral return verified by ${ui.st.agency.id}.`);
        setMsg(`Classified ${obj.unid} as ${obj.designation} (+${fmtMoney(rew)}).`);
      } else {
        ui.st.knowledge[obj.id] = { level: 4, sigma: 0.4, obsCnt: 4, cat: true, lastObs: now };
        const rew = Math.round((90000 + obj.assay.pt * 1500) * sMult);
        ui.st.agency.funds += rew; ui.st.agency.scienceSold += rew;
        if (obj.kind === "AST" && obj.assay.pt >= 100) {
          E.pushEvent(ui.st, now, "PLATINUM", obj.id, `Platinum-rich asteroid surveyed: ${obj.designation} (${obj.assay.pt.toFixed(1)} ppm Pt)`, `M-type metallic assay confirmed (${obj.assay.fe.toFixed(1)}% Fe).`);
        }
        setMsg(`Spectral assay complete on ${obj.designation}: Pt ${obj.assay.pt.toFixed(1)} ppm, H2O ${obj.assay.h2o.toFixed(1)}% (+${fmtMoney(rew)}).`);
      }
    } else if (kind === "service_mine") {
      if (obj.kind === "SAT") {
        const dp = chargeDispatch(obj); if (!dp.ok) return;
        const pay = Math.round(180000 + (100 - obj.health) * 6000);
        obj.health = 100; ui.st.agency.funds += pay;
        setMsg(`Serviced ${obj.designation} to 100% (+${fmtMoney(pay)}, ${dp.note}).`);
      } else if (obj.kind === "AST") {
        const rem = obj.oreRemKg != null ? obj.oreRemKg : 40000;
        if (rem <= 0) return setMsg(`Accessible surface ore vein on ${obj.designation} is depleted.`);
        const dp = chargeDispatch(obj); if (!dp.ok) return;
        const kg = Math.min(3000, rem);
        obj.oreRemKg = rem - kg;
        obj.minedKg = (obj.minedKg || 0) + kg;
        const val = Math.round(kg * (14 + obj.assay.pt * 1.2 + obj.assay.h2o * 1.8));
        ui.st.agency.funds += val; ui.st.agency.oreRevenue += val;
        setMsg(`Extracted ${kg.toLocaleString()} kg from ${obj.designation} (+${fmtMoney(val)}, ${dp.note}, ${Math.round(obj.oreRemKg).toLocaleString()} kg left).`);
      } else setMsg("Select an Artificial Satellite to service or Asteroid to mine.");
    } else if (kind === "redirect") {
      if (obj.kind !== "AST") return setMsg("Select an Asteroid to apply an orbital redirect impulse.");
      const dp = chargeDispatch(obj); if (!dp.ok) return;
      const sv = E.keplerToState(obj.orbit, now);
      const vL = E.vLen(sv.v);
      const dir = [sv.v[0] / vL, sv.v[1] / vL, sv.v[2] / vL];
      const oldA = obj.orbit.a;
      obj.orbit = E.stateToKepler(obj.orbit.parent, sv.p, [sv.v[0] + dir[0] * 0.015, sv.v[1] + dir[1] * 0.015, sv.v[2] + dir[2] * 0.015], now);
      setMsg(`Redirected ${obj.designation} +15 m/s (${dp.note}): a ${Math.round(oldA).toLocaleString()} -> ${Math.round(obj.orbit.a).toLocaleString()} km.`);
    } else if (kind === "salvage") {
      if (obj.kind === "DEB") {
        const dp = chargeDispatch(obj); if (!dp.ok) return;
        obj.alive = false; const val = Math.max(25000, obj.assay.salvage); ui.st.agency.funds += val;
        if (ui.cam.focusObjId === obj.id) V3.exitFocus(ui.cam);
        setMsg(`Salvaged debris ${obj.designation} (+${fmtMoney(val)}, ${dp.note}).`);
      } else if (obj.kind === "COM") {
        const dp = chargeDispatch(obj); if (!dp.ok) return;
        obj.sampleCollected = true;
        const rew = Math.round(620000 * sMult);
        ui.st.agency.funds += rew; ui.st.agency.scienceSold += rew;
        setMsg(`Collected coma sample from ${obj.designation} (+${fmtMoney(rew)}, ${dp.note}).`);
      } else setMsg("Select Space Debris to salvage or a Comet to sample.");
    } else if (kind === "repurpose") {
      if (obj.kind === "DER") {
        const dp = chargeDispatch(obj); if (!dp.ok) return;
        obj.kind = "PRB"; obj.owner = ui.st.agency.id; obj.health = 75; obj.isRelay = true; obj.relayDisc = 15; obj.relayRange = 5e8;
        setMsg(`Repurposed derelict ${obj.designation} into an active relay probe (${dp.note}).`);
      } else if (obj.kind === "MOON") {
        const dp = chargeDispatch(obj); if (!dp.ok) return;
        obj.mapped = Math.min(100, (obj.mapped || 0) + 20); obj.outposts = (obj.outposts || 0) + 1;
        obj.isRelay = true; obj.relayDisc = Math.min(40, obj.outposts * 10);
        setMsg(`${obj.designation} mapped to ${obj.mapped}% and outpost #${obj.outposts} online (${dp.note}).`);
      } else setMsg("Select a Derelict to repurpose or Natural Moon to map & build outposts.");
    }
    saveState();
    renderAll();
  }

  function focusSelectedInTrack(objId) {
    const obj = findObj(objId || ui.selectedObjId);
    if (!obj || !obj.alive) return;
    ui.selectedObjId = obj.id;
    V3.focusObject(ui.cam, ui.st, obj);
    // Automatically step playback to 10x/60x if paused so user immediately sees it moving through space
    if (ui.timeRate === 0) ui.timeRate = 1;
    setMsg(`3D lock: ${E.visibleName(ui.st, obj)} · Drag to orbit · Pinch/scroll zoom · ESC release.`);
    if (ui.app !== "track") {
      ui.app = "track";
      location.hash = "track";
      renderAll();
    } else {
      updateTrackInspector();
      updateChrome();
    }
  }

  // ---- APP 1: TRACK (Reference-faithful 3D Viewport + Minimalist Telemetry Inspector) ----
  function renderTrack(ws) {
    ws.className = "workspace split-ref";
    ws.innerHTML = `
      <section class="pane viewport-pane">
        <div class="vp-wrap">
          <div class="vp-hud-top">
            <div class="vp-title" id="vp-title">EARTH LEO <span class="slash">/</span> 3D ORBITAL PROFILE</div>
            <div class="vp-controls">
              <button class="btn sm ${ui.cam.gridOn ? "on" : ""}" id="btn-grid">Grid ${ui.cam.gridOn ? "on" : "off"}</button>
              <button class="btn sm ${ui.cam.orbitsOn ? "on" : ""}" id="btn-orbits">Orbits ${ui.cam.orbitsOn ? "on" : "off"}</button>
              <button class="btn sm" id="btn-reset3d">Reset 3D</button>
              <button class="btn sm ${ui.cam.focusObjId != null ? "signal" : ""}" id="btn-exit-focus" style="${ui.cam.focusObjId != null ? "" : "display:none"}">Exit Follow</button>
            </div>
          </div>
          <div class="vp-views" id="tv-bar"></div>
          <canvas class="space-canvas" id="track-canvas"></canvas>
          <div class="vp-zoom-pad">
            <button class="btn" id="btn-zoom-in" title="Zoom in">+</button>
            <button class="btn" id="btn-zoom-out" title="Zoom out">−</button>
          </div>
        </div>
        <div class="vp-legend">
          <span class="leg-fix">□ LAST FIX</span>
          <span class="leg-pred">- - PREDICTED</span>
          <span id="vp-scale-note">DRAG 3D · PINCH/SCROLL ZOOM · DBL-TAP DOT TO FOLLOW</span>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-body" id="track-inspector"></div>
      </aside>`;

    const bar = document.getElementById("tv-bar");
    for (const [pid, cfg] of Object.entries(V3.PRESETS)) {
      const b = document.createElement("button");
      b.className = "btn sm" + (ui.cam.focusObjId == null && ui.cam.preset === pid ? " on" : "");
      b.textContent = cfg.label;
      b.onclick = () => {
        V3.setPreset(ui.cam, pid);
        renderTrack(ws);
        updateChrome();
      };
      bar.appendChild(b);
    }

    document.getElementById("btn-grid").onclick = () => { ui.cam.gridOn = !ui.cam.gridOn; renderTrack(ws); };
    document.getElementById("btn-orbits").onclick = () => { ui.cam.orbitsOn = !ui.cam.orbitsOn; renderTrack(ws); };
    document.getElementById("btn-reset3d").onclick = () => {
      if (ui.cam.focusObjId != null) {
        const fo = findObj(ui.cam.focusObjId);
        if (fo) V3.focusObject(ui.cam, ui.st, fo);
      } else {
        V3.setPreset(ui.cam, ui.cam.preset);
      }
      setMsg("3D camera orientation reset.");
    };
    document.getElementById("btn-exit-focus").onclick = () => {
      V3.exitFocus(ui.cam);
      setMsg("Released target camera lock.");
      renderTrack(ws);
      updateChrome(true);
    };
    document.getElementById("btn-zoom-in").onclick = () => V3.zoomByFactor(ui.cam, 0.68);
    document.getElementById("btn-zoom-out").onclick = () => V3.zoomByFactor(ui.cam, 1.46);

    const canvas = document.getElementById("track-canvas");
    V3.bindViewportControls(canvas, ui.cam, {
      onSelect: id => {
        ui.selectedObjId = id;
        const o = findObj(id);
        if (o && o.owner === ui.st.agency.id) ui.selectedProbeId = id;
        updateTrackInspector();
      },
      onFocus: id => focusSelectedInTrack(id),
    });

    updateTrackInspector();
    V3.renderViewport3D(canvas, ui.st, ui.cam, ui.selectedObjId);
  }

  function updateTrackInspector() {
    const insp = document.getElementById("track-inspector");
    if (!insp) return;
    const obj = findObj(ui.selectedObjId) || ui.st.objects[0];
    const vis = E.visibleName(ui.st, obj);
    const know = ui.st.knowledge[obj.id] || { level: 0, sigma: 1e6, lastObs: ui.st.epoch };
    const eP = E.bodyHelio("Earth", ui.st.nowS).p;
    const oH = E.objHelio(obj.orbit, ui.st.nowS);
    const oRel = E.keplerToState(obj.orbit, ui.st.nowS);
    const par = E.BODIES[obj.orbit.parent];
    const distEarth = E.vDist(eP, oH.p);
    const lt = distEarth / E.C_KM_S;
    const altKm = Math.max(0, E.vLen(oRel.p) - par.r);
    const velKmS = E.vLen(oRel.v);
    const perH = E.keplerPeriod(obj.orbit) / 3600;
    const isFocused = ui.cam.focusObjId === obj.id;
    const statusText = !obj.alive ? "DESTROYED" : (obj.kind === "UNID" ? "UNIDENTIFIED" : (obj.health < 70 ? "DEGRADED" : (isFocused ? "3D LOCK" : "LINK UP")));
    const statusCls = !obj.alive ? "crit" : (obj.kind === "UNID" || obj.health < 70 ? "warn" : "");

    const titleEl = document.getElementById("vp-title");
    if (titleEl) {
      titleEl.innerHTML = isFocused
        ? `${vis} <span class="slash">/</span> LIVE 3D FOLLOW (${par.name.toUpperCase()})`
        : `${V3.PRESETS[ui.cam.preset]?.label || par.name.toUpperCase()} <span class="slash">/</span> 3D PASS PROFILE`;
    }
    const exitBtn = document.getElementById("btn-exit-focus");
    if (exitBtn) exitBtn.style.display = ui.cam.focusObjId != null ? "" : "none";

    // Mode-dependent technical brief (echoing Camera | Radio | Burst readout in the reference!)
    let briefHtml = "";
    let ctaLabel = "";
    let ctaFn = null;
    if (ui.inspMode === "track") {
      briefHtml = `
        <div><strong>${isFocused ? "3D follow-cam locked" : "Acquire live 3D visual track"}</strong></div>
        <div>Orbit: ${par.name} · e=${obj.orbit.e.toFixed(4)} · i=${(obj.orbit.i * E.RAD2DEG).toFixed(1)}°</div>
        <div>Period ${perH.toFixed(1)} h · Sigma ${know.sigma.toFixed(1)} km.</div>`;
      ctaLabel = isFocused ? "RELEASE 3D FOLLOW" : "ZOOM TO TARGET IN 3D";
      ctaFn = () => {
        if (isFocused) { V3.exitFocus(ui.cam); renderTrack(document.getElementById("workspace")); updateChrome(); }
        else focusSelectedInTrack(obj.id);
      };
    } else if (ui.inspMode === "survey") {
      briefHtml = `
        <div><strong>${know.level >= 4 ? obj.spectral : "Spectral signature uncalibrated"}</strong></div>
        <div>${know.level >= 4 ? `Pt ${obj.assay.pt.toFixed(1)} ppm · H2O ${obj.assay.h2o.toFixed(1)}% · Fe ${obj.assay.fe.toFixed(1)}%` : "Run observation pass or spectral assay to classify."}</div>
        <div>Knowledge LVL ${know.level}/4 · Science payout ready.</div>`;
      ctaLabel = know.level < 3 ? "OBSERVE & LOG FIX" : (obj.kind === "UNID" ? "CLASSIFY OBJECT" : "RUN SPECTRAL ASSAY");
      ctaFn = () => doAction(know.level < 3 ? "observe" : "survey", obj.id);
    } else {
      const fee = E.dispatchFee(ui.st, obj.orbit.parent);
      const opsMode = fee === 0 ? "Local craft on-station ($0 fee)" : `Contractor dispatch (${fmtMoney(fee)})`;
      briefHtml = `
        <div><strong>${opsMode}</strong></div>
        <div>Owner: ${obj.owner || "Unclaimed"} · Health ${Math.round(obj.health)}%${obj.kind === "AST" ? ` · Ore ${Math.round(obj.oreRemKg || 0).toLocaleString()} kg` : ""}</div>
        <div>${obj.kind === "SAT" ? "Service thrusters to 100%." : (obj.kind === "AST" ? "Extract metallic ore or redirect." : (obj.kind === "DEB" ? "Salvage debris hazard." : "Open TRAJECT / CATLOG / SPECTRA."))}</div>`;
      if (obj.kind === "SAT") { ctaLabel = "SERVICE SATELLITE"; ctaFn = () => doAction("service_mine", obj.id); }
      else if (obj.kind === "AST") { ctaLabel = "MINE ASTEROID ORE"; ctaFn = () => doAction("service_mine", obj.id); }
      else if (obj.kind === "DEB") { ctaLabel = "SALVAGE DEBRIS"; ctaFn = () => doAction("salvage", obj.id); }
      else if (obj.kind === "DER") { ctaLabel = "REPURPOSE DERELICT"; ctaFn = () => doAction("repurpose", obj.id); }
      else { ctaLabel = "PLAN IN TRAJECT"; ctaFn = () => { ui.app = "traject"; location.hash = "traject"; renderAll(); }; }
    }

    const recentEvents = ui.st.events.slice(-4).reverse();
    const warns = (ui.st.warnings || []).slice(0, 2);

    insp.innerHTML = `
      <div class="insp-header">
        <span class="obj-name">${vis}</span>
        <span class="obj-status ${statusCls}">${statusText}</span>
      </div>
      <div class="kv-list">
        <div class="kv-row"><span class="k">Classification</span><span class="v">${know.level >= 3 ? E.KIND_NAMES[obj.kind] : "Unidentified"}</span></div>
        <div class="kv-row"><span class="k">Altitude</span><span class="v">${altKm >= 1e6 ? (altKm / E.AU_KM).toFixed(3) + " AU" : altKm.toFixed(1) + " km"}</span></div>
        <div class="kv-row"><span class="k">Orbital speed</span><span class="v">${velKmS.toFixed(2)} km/s</span></div>
        <div class="kv-row"><span class="k">One-way delay</span><span class="v">${lt < 120 ? lt.toFixed(1) + " s" : (lt / 60).toFixed(2) + " min"}</span></div>
        <div class="kv-row"><span class="k">Bus integrity</span><span class="v ${obj.health < 70 ? "sig" : ""}">${Math.round(obj.health)}%</span></div>
      </div>

      <div class="sec-rule">
        <div class="sec-label"><span>ACQUISITION / OPS</span><span class="dim">LVL ${know.level}/4</span></div>
        <div class="seg-strip">
          <button id="seg-track" class="${ui.inspMode === "track" ? "on" : ""}">Follow</button>
          <button id="seg-survey" class="${ui.inspMode === "survey" ? "on" : ""}">Spectra</button>
          <button id="seg-ops" class="${ui.inspMode === "ops" ? "on" : ""}">Action</button>
        </div>
        <div class="readout-lines">${briefHtml}</div>
        <button class="btn cta" id="insp-cta">${ctaLabel}</button>
        <div class="toolbar" style="margin-top:8px;">
          <button class="btn sm" id="q-obs" style="flex:1;">Observe</button>
          <button class="btn sm" id="q-cat" style="flex:1;">Dossier</button>
          <button class="btn sm" id="q-spc" style="flex:1;">Spectra</button>
        </div>
      </div>

      <div class="sec-rule">
        <div class="sec-label"><span>STATION LOG</span><span class="dim">${ui.st.events.length} EVENTS</span></div>
        ${warns.map(w => `<div class="ev-row" style="cursor:pointer;border-color:var(--signal);" data-focus="${w.objA}"><div class="h sig">[TCA CONJUNCTION] ${w.nameA} / ${w.nameB}</div><div class="d">Miss ${w.missKm.toFixed(1)} km · Click to inspect in 3D</div></div>`).join("")}
        ${recentEvents.length === 0 && warns.length === 0
          ? `<div class="dim" style="font-size:11px;">No anomalies logged yet. Use Step forward ▸ below to advance +12h overnight.</div>`
          : recentEvents.map(ev => `<div class="ev-row" ${ev.objId ? `style="cursor:pointer;" data-focus="${ev.objId}"` : ""}><div class="h ${ev.kind === "COLLISION" ? "crit" : (ev.kind === "GRAVITY" || ev.kind === "INTERSTELLAR" ? "sig" : "")}">#${ev.seq} ${ev.headline}</div><div class="d">${ev.detail}</div></div>`).join("")}
      </div>`;

    insp.querySelectorAll("[data-focus]").forEach(el => {
      el.onclick = () => focusSelectedInTrack(Number(el.getAttribute("data-focus")));
    });

    document.getElementById("seg-track").onclick = () => { ui.inspMode = "track"; updateTrackInspector(); };
    document.getElementById("seg-survey").onclick = () => { ui.inspMode = "survey"; updateTrackInspector(); };
    document.getElementById("seg-ops").onclick = () => { ui.inspMode = "ops"; updateTrackInspector(); };
    document.getElementById("insp-cta").onclick = ctaFn;
    document.getElementById("q-obs").onclick = () => doAction("observe", obj.id);
    document.getElementById("q-cat").onclick = () => { ui.app = "catlog"; location.hash = "catlog"; renderAll(); };
    document.getElementById("q-spc").onclick = () => { ui.app = "spectra"; location.hash = "spectra"; renderAll(); };
  }

  // ---- APP 2: CATLOG ----
  function renderCatlog(ws) {
    ws.className = "workspace split-wide";
    const obj = findObj(ui.selectedObjId) || ui.st.objects[0];
    const vis = E.visibleName(ui.st, obj);
    const know = ui.st.knowledge[obj.id] || { level: 0, sigma: 1e6 };
    const q = ui.catSearch.trim().toLowerCase();
    const matched = ui.st.objects.filter(o => {
      if (!o.alive) return false;
      if (ui.catFilter !== "ALL" && o.kind !== ui.catFilter) return false;
      if (q) {
        const vn = E.visibleName(ui.st, o).toLowerCase();
        return vn.includes(q) || o.kind.toLowerCase().includes(q) || o.orbit.parent.toLowerCase().includes(q);
      }
      return true;
    });
    const perPage = 24, maxP = Math.max(0, Math.floor((matched.length - 1) / perPage));
    ui.catPage = Math.max(0, Math.min(maxP, ui.catPage));
    const pageRows = matched.slice(ui.catPage * perPage, (ui.catPage + 1) * perPage);

    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">CATLOG // OBJECT DATABASE</span><span class="meta">${matched.length} TRACKS · PAGE ${ui.catPage + 1}/${maxP + 1}</span></div>
        <div class="pane-body" style="display:flex;flex-direction:column;">
          <div class="toolbar" id="cat-bar"></div>
          <div class="table-scroll">
            <table class="tbl">
              <thead><tr><th>ID</th><th>DESIGNATION</th><th>CLS</th><th>PARENT</th><th>SEMI-MAJ (km)</th><th>ECC</th><th>LVL</th><th>HLTH</th></tr></thead>
              <tbody id="cat-rows"></tbody>
            </table>
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-head"><span class="title">FIELD DOSSIER</span><span class="meta">#${obj.id}</span></div>
        <div class="pane-body">
          <div class="insp-header"><span class="obj-name">${vis}</span><span class="obj-status">${E.KIND_NAMES[obj.kind]}</span></div>
          <div class="kv-list">
            <div class="kv-row"><span class="k">Knowledge</span><span class="v">LVL ${know.level}/4</span></div>
            <div class="kv-row"><span class="k">Discovered by</span><span class="v">${obj.discoveredBy || "Unclaimed"}</span></div>
            <div class="kv-row"><span class="k">Transponder</span><span class="v">${obj.transponder || "Passive"}</span></div>
          </div>
          <div class="dossier-box">${getDossier(obj)}</div>
          <button class="btn cta" id="c-zoom" style="margin-bottom:10px;">ZOOM TO TARGET IN 3D</button>
          <div class="toolbar">
            <button class="btn" id="c-obs">Observe</button>
            <button class="btn" id="c-srv">Classify / Survey</button>
            <button class="btn" id="c-svc">Service / Mine</button>
            <button class="btn" id="c-red">Redirect (+15 m/s)</button>
            <button class="btn" id="c-slv">Salvage / Sample</button>
            <button class="btn" id="c-rep">Repurpose / Moon</button>
          </div>
        </div>
      </aside>`;

    const bar = document.getElementById("cat-bar");
    const inp = document.createElement("input");
    inp.className = "search"; inp.placeholder = "Search UNID, WREN, Psyche, Jupiter..."; inp.value = ui.catSearch;
    inp.oninput = () => { ui.catSearch = inp.value; ui.catPage = 0; renderCatlog(ws); };
    bar.appendChild(inp);
    for (const k of ["ALL", ...E.KINDS]) {
      const b = document.createElement("button");
      b.className = "btn sm" + (ui.catFilter === k ? " on" : ""); b.textContent = k;
      b.onclick = () => { ui.catFilter = k; ui.catPage = 0; renderCatlog(ws); };
      bar.appendChild(b);
    }
    const prev = document.createElement("button"); prev.className = "btn sm"; prev.textContent = "◂";
    prev.onclick = () => { ui.catPage = Math.max(0, ui.catPage - 1); renderCatlog(ws); };
    const next = document.createElement("button"); next.className = "btn sm"; next.textContent = "▸";
    next.onclick = () => { ui.catPage = Math.min(maxP, ui.catPage + 1); renderCatlog(ws); };
    bar.append(prev, next);

    const tbody = document.getElementById("cat-rows");
    for (const r of pageRows) {
      const tr = document.createElement("tr");
      if (r.id === ui.selectedObjId) tr.className = "sel";
      const rk = ui.st.knowledge[r.id] || { level: 0 };
      const vn = E.visibleName(ui.st, r);
      const cls = rk.level >= 3 ? r.kind : "UNID";
      tr.innerHTML = `<td>${r.id}</td><td class="${r.kind === "UNID" ? "sig" : ""}">${vn}</td><td>${cls}</td><td>${E.BODIES[r.orbit.parent].name}</td><td>${Math.round(r.orbit.a).toLocaleString()}</td><td>${r.orbit.e.toFixed(4)}</td><td>${rk.level}</td><td>${Math.round(r.health)}%</td>`;
      tr.onclick = () => { ui.selectedObjId = r.id; renderCatlog(ws); };
      tr.ondblclick = () => focusSelectedInTrack(r.id);
      tbody.appendChild(tr);
    }
    document.getElementById("c-zoom").onclick = () => focusSelectedInTrack(obj.id);
    document.getElementById("c-obs").onclick = () => doAction("observe", obj.id);
    document.getElementById("c-srv").onclick = () => doAction("survey", obj.id);
    document.getElementById("c-svc").onclick = () => doAction("service_mine", obj.id);
    document.getElementById("c-red").onclick = () => doAction("redirect", obj.id);
    document.getElementById("c-slv").onclick = () => doAction("salvage", obj.id);
    document.getElementById("c-rep").onclick = () => doAction("repurpose", obj.id);
  }

  // ---- APP 3: FLIGHT ----
  function renderFlight(ws) {
    ws.className = "workspace split-flt";
    const fleet = ui.st.objects.filter(o => o.alive && o.owner === ui.st.agency.id);
    const prb = fleet.find(o => o.id === ui.selectedProbeId) || fleet[0];
    if (prb) ui.selectedProbeId = prb.id;
    const eP = E.bodyHelio("Earth", ui.st.nowS).p;
    const pS = prb ? E.objHelio(prb.orbit, ui.st.nowS) : { p: [0, 0, 0], v: [0, 0, 0] };
    const lt = prb ? E.vDist(eP, pS.p) / E.C_KM_S : 0;

    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">FLIGHT // FLEET</span><span class="meta">${fleet.length} ACTIVE</span></div>
        <div class="pane-body" id="flt-list"></div>
      </section>
      <section class="pane">
        <div class="pane-head"><span class="title">COMMAND & AUTONOMOUS RULES</span><span class="meta">${prb ? prb.designation : "NONE"}</span></div>
        <div class="pane-body">
          ${prb ? `
            <div class="insp-header"><span class="obj-name">${prb.designation}</span><span class="obj-status">LINK UP</span></div>
            <div class="kv-list">
              <div class="kv-row"><span class="k">Parent body</span><span class="v">${E.BODIES[prb.orbit.parent].name}</span></div>
              <div class="kv-row"><span class="k">Semi-major axis</span><span class="v">${Math.round(prb.orbit.a).toLocaleString()} km</span></div>
              <div class="kv-row"><span class="k">Velocity</span><span class="v">${E.vLen(pS.v).toFixed(2)} km/s</span></div>
              <div class="kv-row"><span class="k">One-way delay</span><span class="v">${lt.toFixed(2)} s (RTT ${(lt * 2).toFixed(1)} s)</span></div>
            </div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100, (prb.dv || 0) / 150)}%"></div><div class="bar-txt"><span>PROPELLANT DELTA-V</span><span>${Math.round(prb.dv || 0)} m/s</span></div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${prb.health}%"></div><div class="bar-txt"><span>BUS INTEGRITY</span><span>${Math.round(prb.health)}%</span></div></div>
            <div class="sec-rule">
              <div class="sec-label"><span>AUTONOMOUS FLIGHT RULES (EXECUTE OFFLINE)</span></div>
              <div id="auto-rules" style="display:flex;flex-direction:column;gap:5px;margin-bottom:12px;"></div>
              <div class="toolbar">
                <button class="btn on" id="fl-zoom">ZOOM IN 3D</button>
                <button class="btn" id="fl-trj">PLOT TRANSFER</button>
                <button class="btn" id="fl-evade">EVASION BURN (+12 m/s)</button>
                <button class="btn" id="fl-rel">${prb.isRelay ? "RELAY: ON" : "ENABLE RELAY"}</button>
                <button class="btn" id="fl-coop">LINK PARTNER PROBE</button>
              </div>
            </div>
            <div class="sec-rule">
              <div class="sec-label"><span>SPEED-OF-LIGHT SIGNAL QUEUE</span><span class="dim">${(ui.st.cmdQueue || []).filter(c => !c.executed).length} IN FLIGHT</span></div>
              <div id="flt-cmds" style="margin-bottom:10px;"></div>
              <div class="sec-label"><span>ACTIVE TRANSFERS</span><span class="dim">${ui.st.transfers.length}</span></div>
              <div id="flt-tr"></div>
            </div>` : "No active spacecraft."}
        </div>
      </section>`;

    const flist = document.getElementById("flt-list");
    for (const f of fleet) {
      const div = document.createElement("div");
      div.className = "ev-row";
      div.style.borderColor = f.id === ui.selectedProbeId ? "var(--ivory)" : "var(--rule-soft)";
      div.style.cursor = "pointer";
      div.innerHTML = `<div class="h">${f.designation} [${f.kind}] · ${E.BODIES[f.orbit.parent].name}</div><div class="d">a=${Math.round(f.orbit.a).toLocaleString()} km · dv=${Math.round(f.dv || 0)} m/s</div>`;
      div.onclick = () => { ui.selectedProbeId = f.id; ui.selectedObjId = f.id; renderAll(); };
      flist.appendChild(div);
    }

    const rulesEl = document.getElementById("auto-rules");
    if (rulesEl) {
      for (const [k, txt] of [
        ["capture", "AUTO_CAPTURE_BURN — Orbit insertion on planetary SOI arrival"],
        ["survey", "AUTO_SURVEY_ON_ARRIVAL — Spectral & optical scan at rendezvous"],
        ["minePt", "AUTO_MINE_AND_FLAG_PLATINUM — Flag metallic ore >= 100 ppm Pt"],
        ["evade", "AUTO_EVADE_CONJUNCTION — 12 m/s burn if debris miss < 5 km"],
        ["safeMode", "AUTO_LOW_POWER_SAFE_MODE — Protect 20 Wh reserve in eclipse"],
      ]) {
        const lbl = document.createElement("label");
        lbl.style.cursor = "pointer";
        lbl.innerHTML = `<input type="checkbox" ${ui.autonomy[k] ? "checked" : ""}> <span>${txt}</span>`;
        lbl.querySelector("input").onchange = ev => { ui.autonomy[k] = ev.target.checked; };
        rulesEl.appendChild(lbl);
      }
      document.getElementById("fl-zoom").onclick = () => focusSelectedInTrack(prb.id);
      document.getElementById("fl-trj").onclick = () => { ui.app = "traject"; location.hash = "traject"; renderAll(); };
      document.getElementById("fl-evade").onclick = () => {
        const res = E.queueCommand(ui.st, prb.id, "EVADE", { dv1: 12 });
        saveState(); setMsg(res.msg); renderAll();
      };
      document.getElementById("fl-rel").onclick = () => {
        const res = E.queueCommand(ui.st, prb.id, "TOGGLE_RELAY", {});
        saveState(); setMsg(res.msg); renderAll();
      };
      document.getElementById("fl-coop").onclick = () => {
        const riv = ui.st.objects.find(o => o.alive && o.kind === "PRB" && o.owner !== ui.st.agency.id);
        if (riv) {
          const rLt = E.vDist(eP, E.objHelio(riv.orbit, ui.st.nowS).p) / E.C_KM_S;
          ui.st.agency.funds += 40000; saveState();
          setMsg(`Linked with ${riv.designation} (${riv.owner}), 1-way LT ${rLt.toFixed(1)} s (+$40k).`);
          renderAll();
        }
      };
      const cmds = (ui.st.cmdQueue || []).filter(c => !c.executed);
      const cmdEl = document.getElementById("flt-cmds");
      if (cmdEl) {
        cmdEl.innerHTML = cmds.length === 0
          ? `<div class="dim" style="font-size:11px;">No signals in flight. Commands to Belt/Jupiter probes travel at speed of light c.</div>`
          : cmds.map(c => {
            const rem = Math.max(0, Math.ceil(c.deliverAtS - ui.st.nowS));
            const pct = Math.min(100, Math.max(4, (1 - rem / Math.max(1, c.lt)) * 100));
            return `<div class="bar-wrap"><div class="bar-fill sig" style="width:${pct}%"></div><div class="bar-txt"><span>SIG#${c.id} ${c.kind} -> Probe #${c.probeId}</span><span>ETA ${rem < 120 ? rem + "s" : (rem / 60).toFixed(1) + "m"}</span></div></div>`;
          }).join("");
      }
      const trEl = document.getElementById("flt-tr");
      trEl.innerHTML = ui.st.transfers.length === 0
        ? `<div class="dim">No transfers queued. Open TRAJECT to plot an orbital or interplanetary transfer.</div>`
        : ui.st.transfers.map(tr => {
          const remD = Math.max(0, (tr.arriveS - ui.st.nowS) / E.DAY_S);
          const pct = tr.completed ? 100 : Math.min(100, Math.max(2, (1 - remD / Math.max(0.1, (tr.arriveS - tr.departS) / E.DAY_S)) * 100));
          return `<div class="bar-wrap"><div class="bar-fill ${tr.completed ? "ok" : "sig"}" style="width:${pct}%"></div><div class="bar-txt"><span>TR#${tr.id} -> ${E.BODIES[tr.destBody].name}</span><span>${tr.completed ? "ARRIVED" : `ETA ${remD.toFixed(1)}d`}</span></div></div>`;
        }).join("");
    }
  }

  // ---- APP 4: TRAJECT ----
  function renderTraject(ws) {
    ws.className = "workspace split-ref";
    const dest = ui.trajectDest;
    const isLocal = dest === "Earth" || dest === "Moon";
    const parent = isLocal ? "Earth" : "Sun";
    const r1 = isLocal ? 6820 : E.BODIES.Earth.orbit.a;
    const r2 = dest === "Earth" ? 42164 : (dest === "Moon" ? 384400 : E.BODIES[dest].orbit.a);
    const plan = E.hohmann(parent, r1, r2);
    const prb = findObj(ui.selectedProbeId);
    const canCap = prb && (prb.dv || 0) >= plan.total;
    const canFly = prb && (prb.dv || 0) >= plan.dv1;

    ws.innerHTML = `
      <section class="pane viewport-pane">
        <div class="pane-head"><span class="title">TRAJECT // HOHMANN TRANSFER PLOT</span><span class="meta">${E.BODIES[parent].name.toUpperCase()} FRAME</span></div>
        <div class="pane-body flush"><canvas class="plot-canvas" id="trj-canvas" style="flex:1;border:none;"></canvas></div>
        <div class="vp-legend"><span class="leg-fix">□ DEPARTURE ORBIT</span><span class="leg-pred">- - TRANSFER ELLIPSE</span><span>NOT TO SCALE</span></div>
      </section>
      <aside class="pane">
        <div class="pane-body">
          <div class="insp-header"><span class="obj-name">${dest === "Earth" ? "EARTH GEO" : E.BODIES[dest].name.toUpperCase()}</span><span class="obj-status">${(plan.tof / E.DAY_S).toFixed(1)} d</span></div>
          <div class="toolbar" id="trj-dests"></div>
          <div class="kv-list" style="margin-top:10px;">
            <div class="kv-row"><span class="k">Departure burn</span><span class="v">${plan.dv1.toFixed(1)} m/s</span></div>
            <div class="kv-row"><span class="k">Capture burn</span><span class="v">${plan.dv2.toFixed(1)} m/s</span></div>
            <div class="kv-row"><span class="k">Total delta-v</span><span class="v sig">${plan.total.toFixed(1)} m/s</span></div>
            <div class="kv-row"><span class="k">Transfer semi-major</span><span class="v">${Math.round(plan.aT).toLocaleString()} km</span></div>
            <div class="kv-row"><span class="k">Transit time</span><span class="v">${(plan.tof / E.DAY_S).toFixed(1)} days</span></div>
          </div>
          ${prb ? `
            <div class="bar-wrap"><div class="bar-fill ${canCap ? "ok" : (canFly ? "sig" : "crit")}" style="width:${Math.min(100, (prb.dv / Math.max(1, plan.total)) * 100)}%"></div>
            <div class="bar-txt"><span>${prb.designation}</span><span>${Math.round(prb.dv)} / ${Math.round(plan.total)} m/s</span></div></div>
            <div style="margin-top:12px;display:flex;flex-direction:column;gap:8px;">
              <button class="btn cta" id="trj-cap" ${canCap ? "" : "disabled"}>EXECUTE ORBIT CAPTURE</button>
              <button class="btn" id="trj-fly" style="width:100%;" ${canFly ? "" : "disabled"}>EXECUTE FLYBY ONLY</button>
            </div>` : ""}
        </div>
      </aside>`;

    const dbar = document.getElementById("trj-dests");
    for (const [b, l] of [["Earth", "GEO"], ["Moon", "LUNA"], ["Mars", "MARS"], ["Ceres", "BELT"], ["Jupiter", "JUPITER"], ["Saturn", "SATURN"]]) {
      const btn = document.createElement("button");
      btn.className = "btn sm" + (dest === b ? " on" : ""); btn.textContent = l;
      btn.onclick = () => { ui.trajectDest = b; renderTraject(ws); };
      dbar.appendChild(btn);
    }
    const launchTr = (autoCapture) => {
      if (!prb) return;
      const need = autoCapture ? plan.total : plan.dv1;
      if (prb.dv < need) return setMsg(`Insufficient delta-v on ${prb.designation}: need ${Math.round(need)} m/s.`);
      const res = E.queueCommand(ui.st, prb.id, "TRANSFER", {
        destBody: dest, tof: plan.tof, dv1: plan.dv1, dv2: plan.dv2, autoCapture,
      });
      saveState();
      setMsg(res.msg);
      ui.app = "flight"; location.hash = "flight"; renderAll();
    };
    if (prb) {
      document.getElementById("trj-cap").onclick = () => launchTr(true);
      document.getElementById("trj-fly").onclick = () => launchTr(false);
    }

    const c = document.getElementById("trj-canvas");
    const w = c.width = c.clientWidth || 640, h = c.height = c.clientHeight || 480;
    const ctx = c.getContext("2d"), cx = w * 0.5, cy = h * 0.5;
    ctx.fillStyle = "#0a0c0d"; ctx.fillRect(0, 0, w, h);
    // Subtle `+` grid matching reference
    ctx.strokeStyle = "rgba(130,138,144,0.2)"; ctx.lineWidth = 1;
    for (let gx = 28; gx < w; gx += 46) for (let gy = 28; gy < h; gy += 46) {
      ctx.beginPath(); ctx.moveTo(gx - 3, gy); ctx.lineTo(gx + 3, gy); ctx.moveTo(gx, gy - 3); ctx.lineTo(gx, gy + 3); ctx.stroke();
    }
    const scale = Math.min(w, h) * 0.40 / Math.max(r1, r2);
    const p1 = Math.max(20, r1 * scale), p2 = Math.max(36, r2 * scale);
    ctx.fillStyle = "#e8e6e0"; ctx.beginPath(); ctx.arc(cx, cy, 6, 0, Math.PI * 2); ctx.fill();
    ctx.strokeStyle = "#8a9094"; ctx.lineWidth = 1.2; ctx.beginPath(); ctx.arc(cx, cy, p1, 0, Math.PI * 2); ctx.stroke();
    ctx.strokeStyle = "#e8e6e0"; ctx.lineWidth = 1.2; ctx.beginPath(); ctx.arc(cx, cy, p2, 0, Math.PI * 2); ctx.stroke();
    const aPx = 0.5 * (p1 + p2), cOff = aPx - p1, bPx = Math.sqrt(Math.max(40, aPx * aPx - cOff * cOff));
    ctx.save(); ctx.setLineDash([6, 5]); ctx.strokeStyle = "#e27d4c"; ctx.lineWidth = 1.6;
    ctx.beginPath(); ctx.ellipse(cx - cOff, cy, aPx, bPx, 0, 0, Math.PI * 2); ctx.stroke(); ctx.restore();
    ctx.fillStyle = "#e8e6e0"; ctx.font = "10px monospace";
    ctx.strokeStyle = "#e8e6e0"; ctx.strokeRect(cx + p1 - 4, cy - 4, 8, 8); ctx.fillText("DEPART", cx + p1 + 8, cy + 3);
    ctx.strokeStyle = "#e27d4c"; ctx.strokeRect(cx - p2 - 4, cy - 4, 8, 8); ctx.fillStyle = "#e27d4c"; ctx.fillText("CAPTURE", cx - p2 - 58, cy - 8);
  }

  // ---- APP 5: SPECTRA ----
  function renderSpectra(ws) {
    ws.className = "workspace split-wide";
    const obj = findObj(ui.selectedObjId) || ui.st.objects[0];
    const know = ui.st.knowledge[obj.id] || { level: 0 };
    const profs = D.spectra || [];
    const prof = profs[obj.id % Math.max(1, profs.length)] || { band: "SWIR 1.5um", signature_code: "SPEC-001", diagnostic: "Nominal reflectance band.", value_mult: 1.4 };

    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">SPECTRA // REFLECTANCE & RF ANALYZER</span><span class="meta">${E.visibleName(ui.st, obj)} · ${prof.band}</span></div>
        <div class="pane-body">
          <canvas class="plot-canvas" id="spc-canvas" style="height:230px;margin-bottom:12px;"></canvas>
          <div class="insp-header"><span class="obj-name">${know.level >= 4 ? obj.spectral : "UNASSAYED SPECTRUM"}</span><span class="obj-status">${prof.value_mult}x MULT</span></div>
          ${know.level >= 4 ? `
            <div class="bar-wrap"><div class="bar-fill ok" style="width:${Math.min(100, obj.assay.pt / 2)}%"></div><div class="bar-txt"><span>PLATINUM-GROUP METALS</span><span>${obj.assay.pt.toFixed(1)} ppm</span></div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${obj.assay.h2o}%"></div><div class="bar-txt"><span>WATER ICE / VOLATILES</span><span>${obj.assay.h2o.toFixed(1)} %</span></div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${obj.assay.fe}%"></div><div class="bar-txt"><span>IRON-NICKEL / ALLOYS</span><span>${obj.assay.fe.toFixed(1)} %</span></div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100, obj.assay.ree / 2)}%"></div><div class="bar-txt"><span>RARE EARTH ELEMENTS</span><span>${obj.assay.ree.toFixed(1)} ppm</span></div></div>
            <div class="dossier-box"><b>ANALYST DIAGNOSTIC:</b> ${prof.diagnostic}</div>
          ` : `<div class="sig" style="margin-bottom:12px;">[RAW UNCALIBRATED SPECTRUM — RUN ASSAY BELOW TO DECODE COMPOSITION]</div>`}
          <div class="toolbar">
            <button class="btn on" id="sp-run">RUN SPECTRAL ASSAY</button>
            <button class="btn" id="sp-sell">SELL SCIENCE (+$120k)</button>
            <button class="btn" id="sp-mine">EXTRACT ORE</button>
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-head"><span class="title">SIGNAL LIBRARY</span><span class="meta">${profs.length} PROFILES</span></div>
        <div class="pane-body">${profs.slice(0, 18).map(p => `<div class="ev-row"><div class="h">${p.signature_code} · <span class="dim">${p.band} (${p.value_mult}x)</span></div><div class="d">${p.diagnostic}</div></div>`).join("")}</div>
      </aside>`;

    document.getElementById("sp-run").onclick = () => doAction("survey", obj.id);
    document.getElementById("sp-sell").onclick = () => { ui.st.agency.funds += 120000; ui.st.agency.scienceSold += 120000; saveState(); setMsg("Sold calibrated science package (+$120k)."); renderAll(); };
    document.getElementById("sp-mine").onclick = () => doAction("service_mine", obj.id);

    const c = document.getElementById("spc-canvas");
    const w = c.width = c.clientWidth || 700, h = c.height = 230;
    const ctx = c.getContext("2d");
    ctx.fillStyle = "#0a0c0d"; ctx.fillRect(0, 0, w, h);
    const bins = 64, bw = (w - 24) / bins;
    for (let b = 0; b < bins; b++) {
      let val = 24 + 14 * Math.sin(b * 0.25 + obj.id);
      let isPeak = false;
      if (know.level >= 4) {
        if (b === 18 || b === 19) { val += obj.assay.pt * 0.9; isPeak = true; }
        if (b === 34 || b === 35) { val += obj.assay.h2o * 1.9; isPeak = true; }
        if (b === 48 || b === 49) { val += obj.assay.fe * 1.8; isPeak = true; }
        if (obj.transponder && (b === 56 || b === 57)) { val += 140; isPeak = true; }
      } else val = 18 + ((b * 37 + obj.id * 13) % 45);
      const bh = Math.min(h - 36, Math.max(8, val));
      ctx.fillStyle = isPeak ? "#e27d4c" : (know.level >= 4 ? "#cfd1cd" : "#565b5f");
      ctx.fillRect(12 + b * bw, h - 22 - bh, Math.max(2, bw - 2), bh);
    }
    ctx.fillStyle = "#7c8185"; ctx.font = "10px monospace";
    ctx.fillText("0.4um UV           Pt-GROUP (0.9um)           H2O ICE (1.5um)           Fe-Ni (2.2um)           RF CARRIER", 14, h - 6);
  }

  // ---- APP 6: LAUNCH ----
  function renderLaunch(ws) {
    ws.className = "workspace split-ref";
    const m = E.evalBlueprint(ui.st, ui.bp, ui.launchTarget);
    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">LAUNCH // VEHICLE ASSEMBLY BAY</span><span class="meta">FUNDS ${fmtMoney(ui.st.agency.funds)}</span></div>
        <div class="pane-body">
          <div class="sec-label"><span>1. BUS CHASSIS</span></div>
          <div class="toolbar" id="lb-bar"></div>
          <div class="sec-label" style="margin-top:10px;"><span>2. PROPULSION (TSIOLKOVSKY ISP)</span></div>
          <div class="toolbar" id="lp-bar"></div>
          <div class="sec-label" style="margin-top:10px;"><span>3. PROPELLANT LOAD: ${ui.bp.propKg} kg</span></div>
          <div class="toolbar"><button class="btn sm" id="pm5">-500 kg</button><button class="btn sm" id="pm1">-100 kg</button><button class="btn sm" id="pp1">+100 kg</button><button class="btn sm" id="pp5">+500 kg</button></div>
          <div class="sec-label" style="margin-top:10px;"><span>4. INSTRUMENTS</span></div>
          <div class="toolbar" id="li-bar"></div>
          <div class="sec-label" style="margin-top:10px;"><span>5. LAUNCH VEHICLE</span></div>
          <div class="toolbar" id="ll-bar"></div>
          <div class="sec-rule">
            <div class="bar-wrap"><div class="bar-fill ${m.fits ? "" : "crit"}" style="width:${Math.min(100, (m.wet / m.maxCap) * 100)}%"></div><div class="bar-txt"><span>WET MASS (DRY ${m.dry} kg)</span><span>${m.wet} / ${m.maxCap} kg</span></div></div>
            <div class="bar-wrap"><div class="bar-fill sig" style="width:${Math.min(100, (m.dv / 16000) * 100)}%"></div><div class="bar-txt"><span>TSIOLKOVSKY DELTA-V (Isp ${m.isp} s)</span><span>${Math.round(m.dv)} m/s</span></div></div>
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-body">
          <div class="insp-header"><span class="obj-name">${ui.bp.name}</span><span class="obj-status ${m.fits ? "" : "crit"}">${m.fits ? "FAIRING OK" : "OVERWEIGHT"}</span></div>
          <div class="kv-list">
            <div class="kv-row"><span class="k">Capable range</span><span class="v">${m.dv > 9000 ? "Outer System" : (m.dv > 4500 ? "Mars / Belt" : "Earth / Luna")}</span></div>
            <div class="kv-row"><span class="k">Orbital shipyard</span><span class="v ${m.yard ? "ok" : "dim"}">${m.yard ? "ACTIVE (-50% ROCKET)" : "NONE (BUILD IN AGENCY)"}</span></div>
            <div class="kv-row"><span class="k">Base cost</span><span class="v">${fmtMoney(m.baseCost)}</span></div>
            <div class="kv-row"><span class="k">Relay discount</span><span class="v ok">-${m.relayPct}% (${m.relayProv})</span></div>
            <div class="kv-row"><span class="k">Final cost</span><span class="v sig">${fmtMoney(m.finalCost)}</span></div>
          </div>
          <div class="dossier-box">Payload mass trades directly against Tsiolkovsky delta-v. Combine Hall Ion drives with DeepSpace chassis for interplanetary Jupiter transfers.</div>
          <button class="btn cta" id="exec-launch" ${m.fits && ui.st.agency.funds >= m.finalCost ? "" : "disabled"}>DEPLOY TO EARTH LEO</button>
        </div>
      </aside>`;

    const addGroup = (elId, items, cur, onPick) => {
      const el = document.getElementById(elId);
      for (const [k, l] of items) {
        const b = document.createElement("button");
        b.className = "btn sm" + (cur === k ? " on" : ""); b.textContent = l;
        b.onclick = () => { onPick(k); renderLaunch(ws); };
        el.appendChild(b);
      }
    };
    addGroup("lb-bar", [["MicroSat", "MICROSAT 180kg"], ["Explorer", "EXPLORER 620kg"], ["DeepSpace", "DEEPSPACE 1.4t"], ["MiningRig", "MINING 2.6t"], ["StationCore", "STATION 6.5t"]], ui.bp.bus, v => ui.bp.bus = v);
    addGroup("lp-bar", [["Hydrazine", "HYDRAZINE 230s"], ["Biprop", "BIPROP 320s"], ["HallIon", "HALL ION 2800s"], ["NTR", "NTR 850s"]], ui.bp.prop, v => ui.bp.prop = v);
    addGroup("ll-bar", [["Small", "SMALL LEO (1.2t)"], ["Medium", "MEDIUM GTO (5.5t)"], ["Heavy", "HEAVY INTERPLAN (18t)"]], ui.bp.launcher, v => ui.bp.launcher = v);
    const libar = document.getElementById("li-bar");
    for (const [k, l] of [["Optical", "OPTICAL"], ["Radar", "RADAR"], ["MassSpec", "MASS SPEC"], ["Drill", "DRILL"], ["ServiceArm", "SERVICE ARM"], ["SampleCap", "SAMPLE CAP"], ["RelayDish", "RELAY DISH"]]) {
      const has = ui.bp.instruments.includes(k);
      const b = document.createElement("button");
      b.className = "btn sm" + (has ? " on" : ""); b.textContent = l;
      b.onclick = () => {
        ui.bp.instruments = has ? ui.bp.instruments.filter(x => x !== k) : [...ui.bp.instruments, k];
        renderLaunch(ws);
      };
      libar.appendChild(b);
    }
    document.getElementById("pm5").onclick = () => { ui.bp.propKg = Math.max(0, ui.bp.propKg - 500); renderLaunch(ws); };
    document.getElementById("pm1").onclick = () => { ui.bp.propKg = Math.max(0, ui.bp.propKg - 100); renderLaunch(ws); };
    document.getElementById("pp1").onclick = () => { ui.bp.propKg = Math.min(12000, ui.bp.propKg + 100); renderLaunch(ws); };
    document.getElementById("pp5").onclick = () => { ui.bp.propKg = Math.min(12000, ui.bp.propKg + 500); renderLaunch(ws); };
    document.getElementById("exec-launch").onclick = () => {
      if (!m.fits || ui.st.agency.funds < m.finalCost) return;
      ui.st.agency.funds -= m.finalCost;
      const id = ui.st.nextId++;
      const isRel = ui.bp.instruments.includes("RelayDish");
      const name = `0RB1T-${id}`;
      ui.st.objects.push({
        id, designation: name, unid: `UNID-${String(id).padStart(4, "0")}`,
        kind: ui.bp.bus === "StationCore" ? "STN" : "PRB", trueKind: ui.bp.bus === "StationCore" ? "STN" : "PRB",
        orbit: { parent: "Earth", a: 6820, e: 0.002, i: 28.5 * E.DEG2RAD, lan: 0.3, argp: 0, m0: 0, epoch: ui.st.nowS },
        mass: m.wet, radiusM: 4.5, spectral: "A-Type (Al-Ti Spacecraft Alloy)", assay: { pt: 0, fe: 20, h2o: 0, ree: 10, salvage: 0 },
        health: 100, owner: ui.st.agency.id, isRelay: isRel, relayDisc: isRel ? 24 : 0, relayRange: isRel ? 1e9 : 5e5,
        modules: { hab: 1, fuel: 1, solar: 1, comms: 1, refinery: 0, shipyard: 0, lab: 0, supply: 100 },
        transponder: `0RB1T-${id}`, dv: m.dv, alive: true,
      });
      ui.st.knowledge[id] = { level: 4, sigma: 0.02, obsCnt: 1, cat: true, lastObs: ui.st.nowS };
      ui.selectedProbeId = id; ui.selectedObjId = id;
      saveState();
      setMsg(`Deployed ${name} into Earth LEO (dv ${Math.round(m.dv)} m/s, paid ${fmtMoney(m.finalCost)}).`);
      focusSelectedInTrack(id);
    };
  }

  // ---- APP 7: NETWORK ----
  function renderNetwork(ws) {
    ws.className = "workspace split-even";
    const eP = E.bodyHelio("Earth", ui.st.nowS).p;
    const rel = E.bestRelayDiscount(ui.st, "Jupiter");
    const relays = ui.st.objects.filter(o => o.alive && o.isRelay);
    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">NETWORK // GROUND STATIONS & LIGHT-TIME</span><span class="meta">c = 299,792 km/s</span></div>
        <div class="pane-body">
          ${ui.st.agency.groundStations.map(g => `<div class="ev-row"><div class="h">${g.name}</div><div class="d">Lon ${g.lon}° · Dish ${g.dishM}m · Range ${(g.rangeKm / 1000).toFixed(0)}k km</div></div>`).join("")}
          <div class="sec-rule">
            <div class="sec-label"><span>LIVE ONE-WAY LIGHT-TIME FROM EARTH</span></div>
            ${["Moon", "Venus", "Mars", "Ceres", "Jupiter", "Saturn", "Uranus", "Neptune"].map(bid => {
              const bp = E.bodyHelio(bid, ui.st.nowS).p, dist = E.vDist(eP, bp), lt = dist / E.C_KM_S;
              return `<div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100, (lt / 16000) * 100)}%"></div><div class="bar-txt"><span>${E.BODIES[bid].name.toUpperCase()} (${(dist / E.AU_KM).toFixed(2)} AU)</span><span>${lt < 120 ? lt.toFixed(1) + " s" : (lt / 60).toFixed(1) + " min"}</span></div></div>`;
            }).join("")}
          </div>
          <div class="sec-rule">
            <div class="kv-row" style="margin-bottom:6px;"><span class="k">70m Deep Space Dishes</span><span class="v ok">${ui.st.agency.deepDishes || 0} (+${(ui.st.agency.deepDishes || 0) * 25}% science)</span></div>
            <div class="kv-row" style="margin-bottom:10px;"><span class="k">Best deep-space relay discount</span><span class="v ok">${rel.pct}% (${rel.provider})</span></div>
            <div style="display:flex;flex-direction:column;gap:6px;">
              <button class="btn cta" id="net-dish" ${ui.st.agency.funds >= 18000000 ? "" : "disabled"}>BUILD 70m DSN DISH ($18M · +25% SCIENCE)</button>
              <button class="btn" id="net-deploy" style="width:100%;">SIMULATE PARTNER JUPITER RELAY (38%)</button>
            </div>
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-head"><span class="title">RELAY DIRECTORY</span><span class="meta">${relays.length} ONLINE</span></div>
        <div class="pane-body"><div class="table-scroll">
          <table class="tbl"><thead><tr><th>RELAY</th><th>OWNER</th><th>ZONE</th><th>SAVINGS</th></tr></thead>
          <tbody>${relays.slice(0, 32).map(r => `<tr><td>${r.designation}</td><td class="dim">${r.owner}</td><td>${E.BODIES[r.orbit.parent].name}</td><td class="ok">${r.relayDisc}%</td></tr>`).join("")}</tbody></table>
        </div></div>
      </aside>`;
    document.getElementById("net-dish").onclick = () => {
      if (ui.st.agency.funds < 18000000) return setMsg("Need $18.0M to commission a 70m DSN dish.");
      ui.st.agency.funds -= 18000000;
      ui.st.agency.deepDishes = (ui.st.agency.deepDishes || 0) + 1;
      ui.st.agency.dailyBurn = (ui.st.agency.dailyBurn || 45000) + 25000;
      const n = ui.st.agency.deepDishes;
      const lon = -116.8 + n * 120;
      ui.st.agency.groundStations.push({ name: `DSN-70M Station #${n}`, lon: Math.round(((lon + 180) % 360) - 180), dishM: 70, rangeKm: 500000000 });
      E.pushEvent(ui.st, ui.st.nowS, "STATION", 0, `Commissioned 70m DSN Dish #${n} (-$18M)`, `Deep-space aperture online: +${n * 25}% science payout & 2x track precision.`);
      saveState(); setMsg(`Commissioned 70m DSN Dish #${n} (+25% science payout).`); renderAll();
    };
    document.getElementById("net-deploy").onclick = () => {
      const id = ui.st.nextId++;
      ui.st.objects.push({
        id, designation: `COOP-JOVE-REL-${id}`, unid: `UNID-${id}`, kind: "PRB", trueKind: "PRB",
        orbit: { parent: "Jupiter", a: 920000, e: 0.01, i: 0.03, lan: 0, argp: 0, m0: 0, epoch: ui.st.nowS },
        mass: 1850, radiusM: 6, spectral: "A-Type (Al-Ti Spacecraft Alloy)", assay: { pt: 0, fe: 20, h2o: 0, ree: 10, salvage: 0 },
        health: 100, owner: "COOP-PARTNER", isRelay: true, relayDisc: 38, relayRange: 1.2e9, transponder: `PUB-REL-${id}`, dv: 1200, alive: true,
      });
      E.pushEvent(ui.st, ui.st.nowS, "RELAY", id, `COOP-PARTNER deployed COOP-JOVE-REL-${id} (38% savings)`, "Public deep-space relay online around Jupiter.");
      saveState();
      setMsg("Partner agency deployed a Jupiter relay — mission launch costs dropped by 38%.");
      renderAll();
    };
  }

  // ---- APP 8: AGENCY ----
  function renderAgency(ws) {
    ws.className = "workspace split-flt";
    const stns = ui.st.objects.filter(o => o.alive && o.kind === "STN");
    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">AGENCY // TREASURY</span><span class="meta">${ui.st.agency.id}</span></div>
        <div class="pane-body">
          <div class="insp-header"><span class="obj-name">${ui.st.agency.name}</span></div>
          <div class="kv-list">
            <div class="kv-row"><span class="k">Treasury</span><span class="v ok">${fmtMoney(ui.st.agency.funds)}</span></div>
            <div class="kv-row"><span class="k">Base burn</span><span class="v sig">-${fmtMoney(ui.st.agency.dailyBurn)}/d</span></div>
            <div class="kv-row"><span class="k">Passive rev</span><span class="v ok">+${fmtMoney(ui.st.agency.passiveRevenue || 0)}</span></div>
            <div class="kv-row"><span class="k">Science / Ore</span><span class="v">${fmtMoney(ui.st.agency.scienceSold)} / ${fmtMoney(ui.st.agency.oreRevenue)}</span></div>
          </div>
          <div class="sec-rule">
            <div class="sec-label"><span>PERSONNEL ($250k HIRE)</span></div>
            <div id="staff-list"></div>
          </div>
          <div class="sec-rule">
            <div class="sec-label"><span>STATIONS & MEGASTRUCTURES</span><span class="dim">${stns.length}</span></div>
            ${stns.slice(0, 6).map(s => `<div class="kv-row" style="margin-bottom:4px;"><span class="k">${s.designation}</span><span class="v">${E.BODIES[s.orbit.parent].name} · R:${s.modules.refinery} Y:${s.modules.shipyard || 0}</span></div>`).join("")}
            <div class="toolbar" style="margin-top:8px;">
              <button class="btn sm" id="ag-build-stn">LEO Station ($2M)</button>
              <button class="btn sm" id="ag-exp-stn">Refinery (+$65k/d)</button>
              <button class="btn sm" id="ag-yard" ${ui.st.agency.funds >= 28000000 ? "" : "disabled"}>Shipyard ($28M)</button>
              <button class="btn sm" id="ag-cap" ${ui.st.agency.funds >= 35000000 ? "" : "disabled"}>Capture NEA ($35M)</button>
            </div>
          </div>
        </div>
      </section>
      <section class="pane">
        <div class="pane-head"><span class="title">CONTRACT BOARD (VERIFIED OBJECTIVES)</span><span class="meta">${ui.st.agency.contracts.filter(c => !c.completed).length} OPEN</span></div>
        <div class="pane-body" id="ctr-list"></div>
      </section>`;

    const sl = document.getElementById("staff-list");
    for (const [k, lbl] of [["flight", "Flight Dynamics"], ["comms", "Deep Space Comms"], ["spectra", "Spectroscopy"], ["prop", "Propulsion"], ["autonomy", "Autonomy"]]) {
      const row = document.createElement("div");
      row.style.cssText = "display:flex;justify-content:space-between;align-items:center;margin-bottom:5px;";
      row.innerHTML = `<span>${lbl}: <b>${ui.st.agency.staff[k]}</b></span><button class="btn sm">+1 ($250k)</button>`;
      row.querySelector("button").onclick = () => {
        if (ui.st.agency.funds < 250000) return setMsg("Insufficient funds to hire staff.");
        ui.st.agency.funds -= 250000; ui.st.agency.staff[k] += 1; ui.st.agency.dailyBurn += 8000;
        saveState(); setMsg(`Hired +1 ${lbl} specialist.`); renderAll();
      };
      sl.appendChild(row);
    }
    document.getElementById("ag-build-stn").onclick = () => {
      if (ui.st.agency.funds < 2000000) return setMsg("Need $2.0M to construct a LEO station.");
      ui.st.agency.funds -= 2000000;
      const id = ui.st.nextId++;
      ui.st.objects.push({
        id, designation: `STN-0RB1T-${id}`, unid: `UNID-${id}`, kind: "STN", trueKind: "STN",
        orbit: { parent: "Earth", a: 7020, e: 0.001, i: 28.5 * E.DEG2RAD, lan: 0.4, argp: 0, m0: 0, epoch: ui.st.nowS },
        mass: 180000, radiusM: 32, spectral: "A-Type (Al-Ti Spacecraft Alloy)", assay: { pt: 0, fe: 30, h2o: 0, ree: 10, salvage: 0 },
        health: 100, owner: ui.st.agency.id, isRelay: true, relayDisc: 20, relayRange: 4e8,
        modules: { hab: 1, fuel: 1, solar: 1, comms: 1, refinery: 0, shipyard: 0, lab: 0, supply: 100 }, transponder: `STN-${id}`, alive: true,
      });
      E.pushEvent(ui.st, ui.st.nowS, "STATION", id, `Station constructed: STN-0RB1T-${id}`, "Core Hab + Solar + Comms hub online in Earth LEO.");
      saveState(); setMsg(`Constructed station STN-0RB1T-${id}.`); renderAll();
    };
    document.getElementById("ag-exp-stn").onclick = () => {
      const mine = ui.st.objects.find(o => o.alive && o.kind === "STN" && o.owner === ui.st.agency.id);
      if (!mine) return setMsg("No owned station to expand.");
      mine.modules.refinery += 1; mine.modules.supply = 100; saveState();
      setMsg(`Installed Ore Refinery #${mine.modules.refinery} on ${mine.designation} (+$65k/day passive revenue).`); renderAll();
    };
    document.getElementById("ag-yard").onclick = () => {
      if (ui.st.agency.funds < 28000000) return setMsg("Need $28.0M to install an Orbital Shipyard.");
      const mine = ui.st.objects.find(o => o.alive && o.kind === "STN" && o.owner === ui.st.agency.id);
      if (!mine) return setMsg("Build or own an orbital station first.");
      ui.st.agency.funds -= 28000000;
      ui.st.agency.shipyards = (ui.st.agency.shipyards || 0) + 1;
      mine.modules.shipyard = (mine.modules.shipyard || 0) + 1;
      E.pushEvent(ui.st, ui.st.nowS, "STATION", mine.id, `Orbital Shipyard commissioned at ${mine.designation} (-$28M)`, "In-orbit assembly online: spacecraft rocket launch costs cut by 50%.");
      saveState(); setMsg(`Orbital Shipyard installed at ${mine.designation} (-50% launch costs).`); renderAll();
    };
    document.getElementById("ag-cap").onclick = () => {
      if (ui.st.agency.funds < 35000000) return setMsg("Need $35.0M for an Asteroid Capture megaproject.");
      const ast = ui.st.objects.find(o => o.alive && o.kind === "AST" && o.orbit.parent === "Sun");
      if (!ast) return setMsg("No heliocentric asteroid available to capture.");
      ui.st.agency.funds -= 35000000;
      ui.st.agency.capturedAst = (ui.st.agency.capturedAst || 0) + 1;
      ast.orbit = { parent: "Earth", a: 185000 + ui.st.agency.capturedAst * 14000, e: 0.04, i: 14 * E.DEG2RAD, lan: 0.6, argp: 0, m0: 0, epoch: ui.st.nowS };
      ast.oreRemKg = (ast.oreRemKg || 0) + 120000;
      E.pushEvent(ui.st, ui.st.nowS, "DISCOVERY", ast.id, `Megaproject complete: ${ast.designation} captured into Earth orbit (-$35M)`, "Stabilized in cislunar orbit (+120,000 kg accessible ore).");
      saveState(); setMsg(`Captured ${ast.designation} into high Earth orbit!`); focusSelectedInTrack(ast.id);
    };
    const cl = document.getElementById("ctr-list");
    for (const c of ui.st.agency.contracts.filter(x => !x.completed)) {
      const ready = E.contractFulfilled(ui.st, c);
      const d = document.createElement("div");
      d.className = "ev-row";
      d.style.borderColor = ready ? "var(--ok)" : (c.accepted ? "var(--ivory)" : "var(--rule-soft)");
      const statusLbl = ready ? "OBJECTIVE VERIFIED" : (c.accepted ? "IN PROGRESS" : "OPEN");
      const btnLbl = !c.accepted ? "ACCEPT" : (ready ? "CLAIM PAYOUT" : "FOCUS TARGET");
      d.innerHTML = `<div class="h">#${c.id} ${c.title} <span class="dim">· ${c.client}</span></div><div style="margin:4px 0;color:var(--ink-mid);">${c.brief}</div><div style="display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;"><span class="${ready ? "ok" : "dim"}">PAYOUT ${fmtMoney(c.reward)} · TARGET #${c.targetId} · ${statusLbl}</span><button class="btn sm ${ready ? "on" : ""}">${btnLbl}</button></div>`;
      d.querySelector("button").onclick = () => {
        if (!c.accepted) {
          c.accepted = true; ui.selectedObjId = c.targetId;
          setMsg(`Accepted #${c.id}: ${c.title}. Complete the real orbital objective to claim.`);
          saveState(); renderAll();
        } else if (!ready) {
          setMsg(`Objective incomplete for #${c.id} — focusing target #${c.targetId} in 3D.`);
          focusSelectedInTrack(c.targetId);
        } else {
          c.completed = true; ui.st.agency.funds += c.reward;
          E.pushEvent(ui.st, ui.st.nowS, "CONTRACT", c.targetId, `Contract verified & paid: ${c.title} (+${fmtMoney(c.reward)})`, c.brief);
          E.refreshContracts(ui.st);
          setMsg(`Contract #${c.id} verified and paid (+${fmtMoney(c.reward)}).`);
          saveState(); renderAll();
        }
      };
      cl.appendChild(d);
    }
  }

  // ---- APP 9: ARCHIVE (Forensic Filterable Log + Click-to-Focus + Save Export/Import) ----
  function renderArchive(ws) {
    ws.className = "workspace split-wide";
    const rivals = D.rival_agencies || [];
    const filt = ui.archiveFilter;
    const evs = ui.st.events.slice().reverse().filter(ev => filt === "ALL" || ev.kind === filt);
    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">ARCHIVE // FORENSIC STATION LOG</span><span class="meta">${evs.length} / ${ui.st.events.length} ENTRIES</span></div>
        <div class="pane-body">
          <div class="toolbar" id="arc-bar">
            <button class="btn sm on" id="arc-export">EXPORT SAVE (.JSON)</button>
            <button class="btn sm" id="arc-import">IMPORT SAVE</button>
            <input type="file" id="arc-file" accept=".json,application/json" style="display:none;">
          </div>
          <div class="toolbar" id="arc-filters"></div>
          <div id="arc-list">
            ${evs.length === 0
              ? `<div class="dim">No matching events logged yet. Click Step forward ▸ (+12h) or +90d ▸▸ below to observe collisions, interstellar visitors, gravity encounters, and arrivals.</div>`
              : evs.map(ev =>
                `<div class="ev-row" ${ev.objId ? `style="cursor:pointer;" data-focus="${ev.objId}"` : ""}><div class="h ${ev.kind === "COLLISION" ? "crit" : (ev.kind === "GRAVITY" || ev.kind === "INTERSTELLAR" ? "sig" : "")}">EV#${String(ev.seq).padStart(3, "0")} · T+${Math.floor((ev.occurredS - ui.st.epoch) / 86400)}d · [${ev.kind}] ${ev.headline}${ev.objId ? ` <span class="dim">[3D ▸]</span>` : ""}</div><div class="d">${ev.detail}</div></div>`
              ).join("")}
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-head"><span class="title">RIVAL AGENCIES</span><span class="meta">${rivals.length}</span></div>
        <div class="pane-body">${rivals.map(r => `<div class="ev-row"><div class="h">${r.callsign} · <span class="dim">${r.full_name}</span></div><div class="d">${r.specialty} · ${r.relay_policy}</div></div>`).join("")}</div>
      </aside>`;

    const fbar = document.getElementById("arc-filters");
    for (const k of ["ALL", "COLLISION", "GRAVITY", "ARRIVAL", "INTERSTELLAR", "DISCOVERY", "CONTRACT", "FINANCE", "SIGNAL", "RELAY"]) {
      const b = document.createElement("button");
      b.className = "btn sm" + (filt === k ? " on" : ""); b.textContent = k;
      b.onclick = () => { ui.archiveFilter = k; renderArchive(ws); };
      fbar.appendChild(b);
    }
    document.getElementById("arc-list").querySelectorAll("[data-focus]").forEach(el => {
      el.onclick = () => focusSelectedInTrack(Number(el.getAttribute("data-focus")));
    });
    document.getElementById("arc-export").onclick = () => {
      saveStateNow();
      const blob = new Blob([JSON.stringify(ui.st)], { type: "application/json" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `0rb1t_save_T+${Math.floor((ui.st.nowS - ui.st.epoch) / 86400)}d.json`;
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      setMsg(`Exported save snapshot (${(blob.size / 1024).toFixed(1)} KB).`);
    };
    const fileInp = document.getElementById("arc-file");
    document.getElementById("arc-import").onclick = () => fileInp.click();
    fileInp.onchange = () => {
      const f = fileInp.files && fileInp.files[0];
      if (!f) return;
      const rd = new FileReader();
      rd.onload = () => {
        try {
          const parsed = JSON.parse(String(rd.result || ""));
          if (!parsed || parsed.version !== 1 || !Array.isArray(parsed.objects) || parsed.objects.length < 50) {
            return setMsg("Invalid 0RB1T save file.");
          }
          ui.st = parsed;
          saveStateNow();
          setMsg(`Imported save file (${parsed.objects.length} objects, ${parsed.events?.length || 0} events).`);
          renderAll();
        } catch (_) { setMsg("Failed to parse imported save JSON."); }
      };
      rd.readAsText(f);
    };
  }

  function renderAll() {
    updateChrome();
    renderDock();
    setMsg(ui.msg);
    const ws = document.getElementById("workspace");
    if (ui.app === "track") renderTrack(ws);
    else if (ui.app === "catlog") renderCatlog(ws);
    else if (ui.app === "flight") renderFlight(ws);
    else if (ui.app === "traject") renderTraject(ws);
    else if (ui.app === "spectra") renderSpectra(ws);
    else if (ui.app === "launch") renderLaunch(ws);
    else if (ui.app === "network") renderNetwork(ws);
    else if (ui.app === "agency") renderAgency(ws);
    else renderArchive(ws);
  }

  // Bottom tape-deck controls
  for (const [id, rate] of [["spd-0", 0], ["spd-1", 1], ["spd-60", 60], ["spd-1k", 1000], ["spd-10k", 10000]]) {
    document.getElementById(id).onclick = () => {
      ui.timeRate = rate;
      updateChrome();
      setMsg(rate === 0 ? "Tape playback paused." : `Real-time orbital propagation at ${rate}x.`);
    };
  }
  document.getElementById("btn-step-1h").onclick = () => {
    E.advanceUniverse(ui.st, ui.st.nowS + 3600); saveState(); setMsg("Stepped forward +1 hour."); renderAll();
  };
  document.getElementById("btn-step-12h").onclick = () => {
    E.advanceUniverse(ui.st, ui.st.nowS + 12 * 3600); saveState();
    setMsg(`Stepped forward +12 hours (${ui.st.events.length} station log entries).`); renderAll();
  };
  document.getElementById("btn-step-90d").onclick = () => {
    E.advanceUniverse(ui.st, ui.st.nowS + 90 * 86400); saveState();
    setMsg(`Stepped forward +90 days. Active tracks: ${ui.st.objects.filter(o => o.alive).length}.`); renderAll();
  };
  document.getElementById("btn-reset").onclick = () => {
    localStorage.removeItem(SAVE_KEY);
    ui.st = E.seedState(2026);
    const w0 = ui.st.objects.find(o => o.designation === "WREN-01") || ui.st.objects[0];
    ui.selectedObjId = w0.id; ui.selectedProbeId = w0.id;
    V3.setPreset(ui.cam, "Earth_LEO");
    saveState(); setMsg("Fresh Solar System universe seeded (1,540 tracks)."); renderAll();
  };

  // Interactive scrubbing on the bottom tape timeline
  const tl = document.getElementById("timeline-track");
  let scrubbing = false;
  function scrubAt(ev) {
    const rc = tl.getBoundingClientRect();
    const frac = Math.max(0, Math.min(1, (ev.clientX - rc.left) / Math.max(1, rc.width)));
    const cycleS = 6 * 3600;
    const baseCycle = Math.floor((ui.st.nowS - ui.st.epoch) / cycleS) * cycleS;
    const target = ui.st.epoch + baseCycle + frac * cycleS;
    if (target > ui.st.nowS) {
      E.advanceUniverse(ui.st, target);
    } else {
      // Allow smooth visual tape replay scrubbing backward/forward within the 6h tape window
      ui.st.nowS = target;
    }
    updateChrome();
  }
  tl.onpointerdown = ev => { scrubbing = true; tl.setPointerCapture(ev.pointerId); scrubAt(ev); };
  tl.onpointermove = ev => { if (scrubbing) scrubAt(ev); };
  tl.onpointerup = ev => { scrubbing = false; try { tl.releasePointerCapture(ev.pointerId); } catch (_) {} saveState(); if (ui.app === "track") updateTrackInspector(); };

  window.addEventListener("keydown", ev => {
    if (ev.target && (ev.target.tagName === "INPUT" || ev.target.tagName === "TEXTAREA")) return;
    if (ev.key === "Escape" && ui.cam.focusObjId != null) {
      V3.exitFocus(ui.cam);
      if (ui.app === "track") renderTrack(document.getElementById("workspace"));
      updateChrome();
      return;
    }
    if ((ev.key === "f" || ev.key === "F") && ui.app === "track") {
      focusSelectedInTrack(ui.selectedObjId);
      return;
    }
    if (ev.key === "g" || ev.key === "G") {
      ui.cam.gridOn = !ui.cam.gridOn;
      if (ui.app === "track") renderTrack(document.getElementById("workspace"));
      return;
    }
    const idx = parseInt(ev.key, 10) - 1;
    if (idx >= 0 && idx < APPS.length) { ui.app = APPS[idx].id; location.hash = ui.app; renderAll(); }
  });
  window.addEventListener("resize", () => { if (ui.app === "traject" || ui.app === "spectra") renderAll(); });

  // Battery-friendly visibility handling: pause GPU when backgrounded, real-time catch-up on resume!
  let hiddenAtMs = 0;
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) {
      hiddenAtMs = Date.now();
      saveStateNow();
    } else if (hiddenAtMs > 0) {
      const awayS = Math.floor((Date.now() - hiddenAtMs) / 1000);
      hiddenAtMs = 0;
      if (awayS > 5 && ui.timeRate > 0) {
        E.advanceUniverse(ui.st, ui.st.nowS + Math.min(awayS, 90 * E.DAY_S));
        updateChrome(true);
        if (ui.app === "track") updateTrackInspector();
      }
      lastMs = performance.now();
    }
  });
  window.addEventListener("pagehide", saveStateNow);

  // Smooth 60 FPS continuous 3D animation with throttled diff-guarded DOM updates!
  let lastMs = performance.now();
  let lastChromeTick = 0;
  let lastInspTick = 0;
  function animFrame(nowMs) {
    requestAnimationFrame(animFrame);
    if (document.hidden) return;
    const dt = Math.min(0.1, Math.max(0, (nowMs - lastMs) / 1000));
    lastMs = nowMs;

    if (ui.timeRate > 0) {
      ui.st.nowS += dt * ui.timeRate;
      // Deliver any speed-of-light commands that just arrived during continuous real-time playback!
      if (ui.st.cmdQueue && ui.st.cmdQueue.length > 0) {
        let delivered = false;
        for (const cmd of ui.st.cmdQueue) {
          if (!cmd.executed && ui.st.nowS >= cmd.deliverAtS) {
            E.advanceUniverse(ui.st, ui.st.nowS);
            delivered = true;
            break;
          }
        }
        if (delivered && ui.app === "flight") renderAll();
      }
    }

    if (nowMs - lastChromeTick >= 160) {
      lastChromeTick = nowMs;
      updateChrome(false);
    }

    if (ui.app === "track") {
      V3.stepCamera(ui.cam, dt);
      const c = document.getElementById("track-canvas");
      if (c) V3.renderViewport3D(c, ui.st, ui.cam, ui.selectedObjId);
      if (nowMs - lastInspTick > 450) {
        lastInspTick = nowMs;
        const obj = findObj(ui.selectedObjId);
        if (obj) {
          const kv = document.querySelectorAll("#track-inspector .kv-row .v");
          if (kv.length >= 4) {
            const par = E.BODIES[obj.orbit.parent];
            const oRel = E.keplerToState(obj.orbit, ui.st.nowS);
            const eP = E.bodyHelio("Earth", ui.st.nowS).p;
            const oH = E.objHelio(obj.orbit, ui.st.nowS);
            const altKm = Math.max(0, E.vLen(oRel.p) - par.r);
            const lt = E.vDist(eP, oH.p) / E.C_KM_S;
            kv[1].textContent = altKm >= 1e6 ? `${(altKm / E.AU_KM).toFixed(3)} AU` : `${altKm.toFixed(1)} km`;
            kv[2].textContent = `${E.vLen(oRel.v).toFixed(2)} km/s`;
            kv[3].textContent = lt < 120 ? `${lt.toFixed(1)} s` : `${(lt / 60).toFixed(2)} min`;
          }
        }
      }
    }
  }

  renderAll();
  requestAnimationFrame(animFrame);
})();
