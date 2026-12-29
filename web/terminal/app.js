// 0RB1T (0RB1T.MR-Y.DEV) -- Monochrome Archival Aerospace Workstation UI (9 Applications + Live 3D Viewport)
(function () {
  "use strict";
  const E = window.OrbitEngine;
  const P = window.OrbitPhysics;
  const V3 = window.OrbitViewport3D;
  const A = window.OrbitAudio || {
    isOn: () => false, toggle: () => false, playClick: () => {},
    playLock: () => {}, playSignal: () => {}, playAlert: () => {},
    playTapeTick: () => {}, updateAmbient: () => {},
  };
  const D = window.ORBIT_DOSSIERS || {};
  const SAVE_KEY = "0rb1t_workstation_save_v2";
  const ONBOARD_KEY = "0rb1t_onboarded_v1";
  const CHECKLIST_KEY = "0rb1t_checklist_v1";
  const MP_KEY = "0rb1t_multiplayer_cfg_v1";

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
          E.hydratePhysicsState(parsed);
          const elapsedS = Math.floor((Date.now() - (parsed.lastWallMs || Date.now())) / 1000);
          if (elapsedS > 5) {
            E.advanceUniverse(parsed, parsed.nowS + Math.min(elapsedS, 90 * E.DAY_S));
          }
          return parsed;
        }
      }
    } catch (_) {}
    return E.seedState(2026, 365);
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

  function loadChecklist() {
    try {
      const r = JSON.parse(localStorage.getItem(CHECKLIST_KEY) || "null");
      if (r && typeof r === "object") return r;
    } catch (_) {}
    return { dismissed: false, follow3d: false, classifyUnid: false, claimContract: false, sendCmd: false };
  }
  function saveChecklist() {
    try { localStorage.setItem(CHECKLIST_KEY, JSON.stringify(ui.checklist)); } catch (_) {}
  }

  function loadMpConfig() {
    try {
      const r = JSON.parse(localStorage.getItem(MP_KEY) || "null");
      if (r && typeof r === "object") return r;
    } catch (_) {}
    return { url: "", callsign: stInit.agency.id || "POS-ALPHA", connected: false };
  }
  function saveMpConfig() {
    try { localStorage.setItem(MP_KEY, JSON.stringify({ url: ui.mp.url, callsign: ui.mp.callsign, connected: ui.mp.connected })); } catch (_) {}
  }

  const mpInit = loadMpConfig();
  if (mpInit.callsign && mpInit.callsign !== stInit.agency.id) {
    const oldId = stInit.agency.id;
    stInit.agency.id = mpInit.callsign;
    for (const o of stInit.objects) if (o.owner === oldId) o.owner = mpInit.callsign;
  }
  if (mpInit.connected && mpInit.url) {
    stInit.clockPolicy = "MULTIPLAYER_REALTIME";
  }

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
    trajectDest: "Mars",
    trajectVisitorId: null,
    trajectAero: false,
    trajectAeroAlt: 55,
    maneuverNode: { pro: 0, nrm: 0, rad: 0 },
    shuttleAstId: null,
    shuttleStnId: null,
    launchTarget: "Mars",
    bp: {
      name: "0RB1T-MARS-1", bus: "DeepSpace", prop: "HallIon", propKg: 2400,
      powerSource: "Solar", heatShieldKg: 180, radHardening: 0.45, cryoTank: false,
      instruments: ["Optical", "MassSpec", "RelayDish"], launcher: "Medium",
    },
    autonomy: { capture: true, survey: true, minePt: true, evade: true, safeMode: true },
    checklist: loadChecklist(),
    mp: {
      url: mpInit.url || "",
      callsign: stInit.agency.id || "POS-ALPHA",
      connected: Boolean(mpInit.connected && mpInit.url),
      status: mpInit.connected && mpInit.url ? "CONNECTING..." : "SOLO OFFLINE",
      agencies: [],
      lastSyncMs: 0,
      seenRemoteSeq: 0,
    },
    lastEventSeqSeen: stInit.nextEventSeq || 0,
    msg: "Drag 3D to orbit · Scroll to zoom · Double-click any dot to follow.",
  };
  if (!APPS.some(a => a.id === ui.app)) ui.app = "track";

  function markMilestone(key) {
    if (!ui.checklist[key]) {
      ui.checklist[key] = true;
      saveChecklist();
    }
  }

  // ---- LIVE SHARED MULTIPLAYER UNIVERSE CLIENT (Odin `0rb1t serve` or Cloudflare Worker + D1) ----
  function mpBaseUrl() {
    return String(ui.mp.url || "").trim().replace(/\/+$/, "");
  }

  async function mpPostAction(payload) {
    const base = mpBaseUrl();
    if (!base || !ui.mp.connected) return null;
    try {
      const res = await fetch(`${base}/api/v1/universe/action`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(Object.assign({
          agency_id: ui.st.agency.id,
          name: ui.st.agency.name,
          funds_usd: Math.round(ui.st.agency.funds),
        }, payload)),
      });
      if (!res.ok) return null;
      return await res.json();
    } catch (_) {
      return null;
    }
  }

  async function mpPushOwnFleet() {
    const mine = ui.st.objects.filter(o => o.alive && o.owner === ui.st.agency.id && !o.remoteSyncKey).slice(0, 12);
    for (const o of mine) {
      await mpPostAction({
        action: o.isRelay ? "deploy_relay" : "sync_craft",
        sync_key: `${ui.st.agency.id}:${o.designation}`,
        designation: o.designation,
        kind: o.kind,
        parent: o.orbit.parent,
        a_km: o.orbit.a,
        e: o.orbit.e,
        i_rad: o.orbit.i,
        lan_rad: o.orbit.lan,
        argp_rad: o.orbit.argp,
        m0_rad: o.orbit.m0,
        orbit_epoch_s: Math.round(o.orbit.epoch),
        is_relay: o.isRelay ? 1 : 0,
        relay_disc: o.relayDisc || 0,
        dv_ms: o.dv || 0,
      });
    }
  }

  async function mpSyncNow(pushFleet = false) {
    const base = mpBaseUrl();
    if (!base) {
      ui.mp.connected = false;
      ui.mp.status = "SOLO OFFLINE";
      return false;
    }
    try {
      const hRes = await fetch(`${base}/api/v1/universe/health`);
      if (!hRes.ok) throw new Error("health");
      await mpPostAction({ action: "register_agency" });
      if (pushFleet) await mpPushOwnFleet();

      const sRes = await fetch(`${base}/api/v1/universe/state`);
      if (!sRes.ok) throw new Error("state");
      const data = await sRes.json();
      ui.st.clockPolicy = "MULTIPLAYER_REALTIME";
      if (ui.timeRate > 1) ui.timeRate = 1;
      if (typeof data.serverTimeS === "number" && Number.isFinite(data.serverTimeS)) {
        const driftS = data.serverTimeS - ui.st.nowS;
        if (driftS > 15) {
          E.advanceUniverse(ui.st, ui.st.nowS + Math.min(driftS, 90 * E.DAY_S));
          if (Math.abs(data.serverTimeS - ui.st.nowS) > 30) ui.st.nowS = data.serverTimeS;
        } else if (driftS < -30) {
          // Re-align solo-warped local clock back onto live shared server epoch
          ui.st.nowS = data.serverTimeS;
        }
      }
      ui.mp.agencies = Array.isArray(data.agencies) ? data.agencies : [];
      ui.mp.lastSyncMs = Date.now();
      ui.mp.status = `UPLINK ACTIVE · ${ui.mp.agencies.length} AGENC${ui.mp.agencies.length === 1 ? "Y" : "IES"}`;

      // Merge remote players' spacecraft & relays directly into the live 3D universe!
      const remObjs = Array.isArray(data.objects) ? data.objects : [];
      for (const ro of remObjs) {
        if (!ro.sync_key || ro.owner_agency === ui.st.agency.id) continue;
        if (!E.BODIES[ro.parent]) continue;
        let existing = ui.st.objects.find(o => o.remoteSyncKey === ro.sync_key);
        const orb = {
          parent: ro.parent, a: Number(ro.a_km) || 7000, e: Number(ro.e) || 0.01,
          i: Number(ro.i_rad) || 0.2, lan: Number(ro.lan_rad) || 0, argp: Number(ro.argp_rad) || 0,
          m0: Number(ro.m0_rad) || 0, epoch: Number(ro.orbit_epoch_s) || ui.st.nowS,
        };
        if (existing) {
          existing.orbit = orb;
          existing.isRelay = Boolean(ro.is_relay);
          existing.relayDisc = Number(ro.relay_disc) || 0;
          existing.dv = Number(ro.dv_ms) || 0;
          existing.alive = true;
        } else {
          const nid = ui.st.nextId++;
          ui.st.objects.push({
            id: nid, remoteSyncKey: ro.sync_key,
            designation: ro.designation || `REM-${nid}`, unid: `UNID-${String(nid).padStart(4, "0")}`,
            kind: ro.kind === "STN" ? "STN" : "PRB", trueKind: ro.kind === "STN" ? "STN" : "PRB",
            orbit: orb, mass: 1400, radiusM: 4, spectral: "A-Type (Al-Ti Spacecraft Alloy)",
            assay: { pt: 0, fe: 20, h2o: 0, ree: 10, salvage: 0 }, health: 100,
            owner: ro.owner_agency, isRelay: Boolean(ro.is_relay), relayDisc: Number(ro.relay_disc) || 0,
            relayRange: ro.is_relay ? 1e9 : 250000, transponder: `NET-${ro.owner_agency}`, dv: Number(ro.dv_ms) || 2000, alive: true,
          });
          ui.st.knowledge[nid] = { level: 3, sigma: 1.5, obsCnt: 3, cat: true, lastObs: ui.st.nowS };
        }
      }

      // Merge remote first-discovery claims
      for (const rd of (Array.isArray(data.discoveries) ? data.discoveries : [])) {
        const match = ui.st.objects.find(o => o.unid === rd.unid_code || o.designation === rd.true_name);
        if (match && !match.discoveredBy) match.discoveredBy = rd.discovered_by;
      }

      // Merge newly arrived remote events into ARCHIVE
      const remEvs = Array.isArray(data.events) ? data.events.slice().reverse() : [];
      for (const rev of remEvs) {
        if ((rev.seq || 0) <= ui.mp.seenRemoteSeq) continue;
        ui.mp.seenRemoteSeq = rev.seq;
        if (rev.agency_id === ui.st.agency.id) continue;
        E.pushEvent(ui.st, ui.st.nowS, rev.kind || "RELAY", 0, `[LIVE NET] ${rev.headline}`, rev.detail || `Synced from ${rev.agency_id}`);
      }
      saveState();
      if (ui.app === "network" || ui.app === "archive") renderAll();
      return true;
    } catch (_) {
      ui.mp.status = "UNREACHABLE (SOLO FALLBACK)";
      if (ui.app === "network") renderAll();
      return false;
    }
  }

  function findObj(id) { return ui.st.objects.find(o => o.id === id); }

  function setMsg(m) {
    ui.msg = m;
    const el = document.getElementById("sys-prompt");
    if (el) el.textContent = m;
  }

  const domCache = { meta: "", ctx: "", time: "", ph: "", rate: -1, policy: "" };

  function updateChrome(force) {
    const alive = ui.st.objects.filter(o => o.alive).length;
    const wx = ui.st.weather || { kp: 2.2, stormLevel: "QUIET" };
    const metaTxt = `${alive.toLocaleString()} TRACKS · FUNDS ${fmtMoney(ui.st.agency.funds)} · Kp ${wx.kp.toFixed(1)} (${wx.stormLevel}) · ALERTS ${ui.st.events.length}`;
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

    const policy = ui.st.clockPolicy || "SOLO_SANDBOX";
    const isLiveLock = policy === "MULTIPLAYER_REALTIME";
    if (isLiveLock && ui.timeRate > 1) ui.timeRate = 1;
    if (force || ui.timeRate !== domCache.rate || policy !== domCache.policy) {
      domCache.rate = ui.timeRate;
      domCache.policy = policy;
      const pBtn = document.getElementById("btn-clock-policy");
      if (pBtn) {
        pBtn.textContent = isLiveLock ? "CLOCK: LIVE 1:1" : "CLOCK: SOLO";
        pBtn.classList.toggle("signal", isLiveLock);
        pBtn.classList.toggle("on", !isLiveLock);
      }
      for (const [id, rate] of [["spd-0", 0], ["spd-1", 1], ["spd-60", 60], ["spd-1k", 1000], ["spd-10k", 10000]]) {
        const b = document.getElementById(id);
        if (b) {
          b.classList.toggle("on", ui.timeRate === rate);
          b.disabled = isLiveLock && rate > 1;
        }
      }
      for (const id of ["btn-step-1h", "btn-step-12h", "btn-step-90d"]) {
        const b = document.getElementById(id);
        if (b) b.disabled = isLiveLock;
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
      b.onclick = () => { A.playClick(); ui.app = a.id; location.hash = a.id; renderAll(); };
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

  function chargeDispatch(obj, opKind = "ops") {
    if (P) {
      const acc = P.checkPhysicalOperationAccess(ui.st, obj, opKind);
      if (!acc.ok) {
        setMsg(acc.reason);
        return { ok: false, fee: 0 };
      }
      if (acc.fee > 0) {
        if (ui.st.agency.funds < acc.fee) {
          setMsg(`Need ${fmtMoney(acc.fee)} for commercial Earth LEO tug (or deploy an agency probe there for $0).`);
          return { ok: false, fee: acc.fee };
        }
        ui.st.agency.funds -= acc.fee;
      }
      return { ok: true, fee: acc.fee, note: acc.note };
    }
    const fee = E.dispatchFee(ui.st, obj.orbit.parent, obj);
    if (fee < 0) { setMsg("Deploy an agency spacecraft to this SOI first."); return { ok: false, fee: 0 }; }
    if (fee > 0) {
      if (ui.st.agency.funds < fee) { setMsg(`Need ${fmtMoney(fee)} for LEO tug.`); return { ok: false, fee }; }
      ui.st.agency.funds -= fee;
    }
    return { ok: true, fee, note: fee === 0 ? "local agency craft" : `LEO tug -${fmtMoney(fee)}` };
  }

  function doAction(kind, objId) {
    const obj = findObj(objId);
    if (!obj || !obj.alive) return setMsg("Target no longer intact.");
    const now = ui.st.nowS;
    const ePos = E.bodyHelio("Earth", now).p;
    const oPos = P ? P.resolveObjectHelio(obj, now) : E.objHelio(obj.orbit, now).p;
    const lt = E.vDist(ePos, oPos) / E.C_KM_S;
    const sMult = scienceBonus();

    if (kind === "observe") {
      if (P) {
        const visChk = P.evaluateObservationVisibility(ui.st, obj, now);
        if (!visChk.canObserve) {
          setMsg(`Observation blocked: ${visChk.reason}`);
          return;
        }
      }
      const cur = ui.st.knowledge[obj.id] || { level: 0, sigma: 1e6, alongSigmaKm: 1e6, crossSigmaKm: 2e5, obsCnt: 0, cat: false, lastObs: now };
      const bounty = P ? P.reacquisitionBountyUsd(obj, cur) : 0;
      cur.obsCnt += 1; cur.lastObs = now;
      const dishDiv = Math.pow(0.5, ui.st.agency.deepDishes || 0);
      let rew = 15000 + bounty;
      if (cur.level === 0) { cur.level = 1; cur.sigma = 60 * dishDiv; }
      else if (cur.level === 1) { cur.level = 2; cur.sigma = 8 * dishDiv; rew = 45000 + bounty; }
      else if (cur.level === 2) { cur.level = 3; cur.sigma = 1 * dishDiv; cur.cat = true; rew = 85000 + bounty; }
      else cur.sigma = Math.max(0.05, Math.min(cur.sigma, 12) * 0.5);
      cur.alongSigmaKm = cur.sigma;
      cur.crossSigmaKm = Math.max(0.02, cur.sigma * 0.25);
      if (!obj.discoveredBy && obj.kind !== "MOON" && obj.kind !== "STN") {
        obj.discoveredBy = ui.st.agency.id; rew += 120000;
        E.pushEvent(ui.st, now, "DISCOVERY", obj.id, `First discovery logged: ${obj.unid}`, `${ui.st.agency.id} established initial track (1-way LT ${lt.toFixed(1)} s).`);
        if (ui.mp.connected) {
          mpPostAction({
            action: "claim_discovery",
            request_key: `disc-${ui.st.agency.id}-${obj.unid}`,
            object_key: obj.unid, unid_code: obj.unid, true_name: obj.designation,
          });
        }
      }
      rew = Math.round(rew * sMult);
      ui.st.knowledge[obj.id] = cur;
      ui.st.agency.funds += rew; ui.st.agency.scienceSold += rew;
      A.playSignal();
      setMsg(`Fix acquired on ${E.visibleName(ui.st, obj)} · LVL ${cur.level}/4 · σ ${cur.alongSigmaKm.toFixed(1)} km${bounty > 0 ? ` (re-acq +${fmtMoney(bounty)})` : ""} · +${fmtMoney(rew)}`);
    } else if (kind === "triangulate") {
      if (!P) return;
      const r = P.applyCooperativeTriangulation(ui.st, obj, now);
      if (r.ok) { ui.st.triangulations = (ui.st.triangulations || 0) + 1; A.playSignal(); }
      setMsg(r.msg);
    } else if (kind === "detumble") {
      if (!P) return;
      const r = P.detumbleObject(ui.st, obj, now);
      if (r.ok) A.playSignal();
      setMsg(r.msg);
    } else if (kind === "deflect") {
      if (!P) return;
      const r = P.applyKineticDeflection(ui.st, obj, 1800, 11.5, now);
      if (r.ok) { ui.st.deflections = (ui.st.deflections || 0) + 1; A.playSignal(); }
      setMsg(r.msg);
    } else if (kind === "survey") {
      if (P) {
        const visChk = P.evaluateObservationVisibility(ui.st, obj, now);
        if (!visChk.canObserve) { setMsg(`Survey blocked: ${visChk.reason}`); return; }
      }
      if (obj.kind === "UNID") {
        obj.kind = obj.trueKind;
        obj.spectral = obj.kind === "AST" ? "M-Type (Metallic / Pt-Group)" : "A-Type (Al-Ti Spacecraft Alloy)";
        ui.st.knowledge[obj.id] = { level: 4, sigma: 0.5, alongSigmaKm: 0.5, crossSigmaKm: 0.15, obsCnt: 3, cat: true, lastObs: now };
        const rew = Math.round(175000 * sMult);
        ui.st.agency.funds += rew; ui.st.agency.scienceSold += rew;
        markMilestone("classifyUnid");
        A.playSignal();
        E.pushEvent(ui.st, now, "CLASSIFIED", obj.id, `${obj.unid} classified as ${obj.kind} (${obj.designation})`, `Trajectory fit & spectral return verified by ${ui.st.agency.id}.`);
        setMsg(`Classified ${obj.unid} as ${obj.designation} (+${fmtMoney(rew)}).`);
      } else {
        ui.st.knowledge[obj.id] = { level: 4, sigma: 0.4, alongSigmaKm: 0.4, crossSigmaKm: 0.12, obsCnt: 4, cat: true, lastObs: now };
        const rew = Math.round((90000 + obj.assay.pt * 1500) * sMult);
        ui.st.agency.funds += rew; ui.st.agency.scienceSold += rew;
        A.playSignal();
        if (obj.kind === "AST" && obj.assay.pt >= 100) {
          E.pushEvent(ui.st, now, "PLATINUM", obj.id, `Platinum-rich asteroid surveyed: ${obj.designation} (${obj.assay.pt.toFixed(1)} ppm Pt)`, `M-type metallic assay confirmed (${obj.assay.fe.toFixed(1)}% Fe).`);
        }
        setMsg(`Spectral assay complete on ${obj.designation}: Pt ${obj.assay.pt.toFixed(1)} ppm, H2O ${obj.assay.h2o.toFixed(1)}% (+${fmtMoney(rew)}).`);
      }
    } else if (kind === "service_mine") {
      if (obj.kind === "SAT") {
        const dp = chargeDispatch(obj, "servicing"); if (!dp.ok) return;
        const pay = Math.round(180000 + (100 - obj.health) * 6000);
        obj.health = 100; obj.radFault = false; obj.inSafeMode = false; ui.st.agency.funds += pay;
        setMsg(`Serviced ${obj.designation} to 100% (+${fmtMoney(pay)}, ${dp.note}).`);
      } else if (obj.kind === "AST") {
        if (P) { const sp = P.canDockOrMineSpin(obj); if (!sp.ok) return setMsg(sp.reason); }
        const rem = obj.oreRemKg != null ? obj.oreRemKg : 40000;
        if (rem <= 0) return setMsg(`Accessible surface ore vein on ${obj.designation} is depleted.`);
        const dp = chargeDispatch(obj, "mining"); if (!dp.ok) return;
        const kg = Math.min(3000, rem);
        obj.oreRemKg = rem - kg;
        obj.minedKg = (obj.minedKg || 0) + kg;
        const val = Math.round(kg * (14 + obj.assay.pt * 1.2 + obj.assay.h2o * 1.8));
        ui.st.agency.funds += val; ui.st.agency.oreRevenue += val;
        setMsg(`Extracted ${kg.toLocaleString()} kg from ${obj.designation} (+${fmtMoney(val)}, ${dp.note}, ${Math.round(obj.oreRemKg).toLocaleString()} kg left).`);
      } else setMsg("Select an Artificial Satellite to service or Asteroid to mine.");
    } else if (kind === "redirect") {
      if (obj.kind !== "AST") return setMsg("Select an Asteroid to apply an orbital redirect impulse.");
      const dp = chargeDispatch(obj, "redirect"); if (!dp.ok) return;
      const sv = E.keplerToState(obj.orbit, now);
      const vL = E.vLen(sv.v);
      const dir = [sv.v[0] / vL, sv.v[1] / vL, sv.v[2] / vL];
      const oldA = obj.orbit.a;
      obj.orbit = E.stateToKepler(obj.orbit.parent, sv.p, [sv.v[0] + dir[0] * 0.015, sv.v[1] + dir[1] * 0.015, sv.v[2] + dir[2] * 0.015], now);
      setMsg(`Redirected ${obj.designation} +15 m/s (${dp.note}): a ${Math.round(oldA).toLocaleString()} -> ${Math.round(obj.orbit.a).toLocaleString()} km.`);
    } else if (kind === "salvage") {
      if (obj.kind === "DEB") {
        const dp = chargeDispatch(obj, "salvage"); if (!dp.ok) return;
        obj.alive = false; const val = Math.max(25000, obj.assay.salvage); ui.st.agency.funds += val;
        if (ui.cam.focusObjId === obj.id) V3.exitFocus(ui.cam);
        setMsg(`Salvaged debris ${obj.designation} (+${fmtMoney(val)}, ${dp.note}).`);
      } else if (obj.kind === "COM") {
        const dp = chargeDispatch(obj, "sampling"); if (!dp.ok) return;
        obj.sampleCollected = true;
        const rew = Math.round(620000 * sMult);
        ui.st.agency.funds += rew; ui.st.agency.scienceSold += rew;
        setMsg(`Collected coma sample from ${obj.designation} (+${fmtMoney(rew)}, ${dp.note}).`);
      } else setMsg("Select Space Debris to salvage or a Comet to sample.");
    } else if (kind === "repurpose") {
      if (obj.kind === "DER") {
        if (P) { const sp = P.canDockOrMineSpin(obj); if (!sp.ok) return setMsg(sp.reason); }
        const dp = chargeDispatch(obj, "repurposing"); if (!dp.ok) return;
        obj.kind = "PRB"; obj.owner = ui.st.agency.id; obj.health = 75; obj.isRelay = true; obj.relayDisc = 15; obj.relayRange = 5e8;
        obj.inSafeMode = false; obj.radFault = false;
        setMsg(`Repurposed derelict ${obj.designation} into an active relay probe (${dp.note}).`);
      } else if (obj.kind === "MOON") {
        const dp = chargeDispatch(obj, "outpost construction"); if (!dp.ok) return;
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
    markMilestone("follow3d");
    A.playLock();
    // Automatically step playback to 1x if paused so user immediately sees it moving through space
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
              <button class="btn sm ${A.isOn() ? "on" : ""}" id="btn-audio" title="Toggle procedural console audio">Audio ${A.isOn() ? "on" : "off"}</button>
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

    document.getElementById("btn-audio").onclick = () => {
      const on = A.toggle();
      setMsg(on ? "Console WebAudio synthesis online." : "Console audio muted.");
      renderTrack(ws);
    };
    document.getElementById("btn-grid").onclick = () => { A.playClick(); ui.cam.gridOn = !ui.cam.gridOn; renderTrack(ws); };
    document.getElementById("btn-orbits").onclick = () => { A.playClick(); ui.cam.orbitsOn = !ui.cam.orbitsOn; renderTrack(ws); };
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
    const know = ui.st.knowledge[obj.id] || { level: 0, sigma: 1e6, alongSigmaKm: 1e6, lastObs: ui.st.epoch };
    const eP = E.bodyHelio("Earth", ui.st.nowS).p;
    const oHPos = P ? P.resolveObjectHelio(obj, ui.st.nowS) : E.objHelio(obj.orbit, ui.st.nowS).p;
    const oRel = E.keplerToState(obj.orbit, ui.st.nowS);
    const par = E.BODIES[obj.orbit.parent];
    const distEarth = E.vDist(eP, oHPos);
    const lt = distEarth / E.C_KM_S;
    const altKm = Math.max(0, E.vLen(oRel.p) - par.r);
    const velKmS = E.vLen(oRel.v);
    const perH = E.keplerPeriod(obj.orbit) / 3600;
    const isFocused = ui.cam.focusObjId === obj.id;
    const elLink = V3.computeEclipseAndLink(ui.st, obj, ui.st.nowS);
    const tierLbl = P ? P.missionTierLabel(P.classifyMissionTier(obj)) : "T1 LEO";
    const j2 = P ? P.computeJ2Rates(obj.orbit) : { dLanDegDay: 0 };
    const spin = P ? P.analyzeObjectSpin(obj) : { status: "NOMINAL", safeToDock: true };
    const alongSig = know.alongSigmaKm != null ? know.alongSigmaKm : (know.sigma || 0);
    const wx = ui.st.weather || { f107: 115, kp: 2.2, stormLevel: "QUIET", dragMult: 1.0 };
    const statusText = !obj.alive ? "DESTROYED" : (obj.inSafeMode ? "SAFE MODE" : (obj.kind === "UNID" ? "UNIDENTIFIED" : (!elLink.linkOk ? "BLACKOUT" : (obj.health < 70 ? "DEGRADED" : (isFocused ? "3D LOCK" : "LINK UP")))));
    const statusCls = !obj.alive ? "crit" : (obj.inSafeMode || obj.kind === "UNID" || obj.health < 70 || !elLink.linkOk ? "warn" : "");

    const titleEl = document.getElementById("vp-title");
    if (titleEl) {
      titleEl.innerHTML = isFocused
        ? `${vis} <span class="slash">/</span> LIVE 3D FOLLOW (${par.name.toUpperCase()})`
        : `${V3.PRESETS[ui.cam.preset]?.label || par.name.toUpperCase()} <span class="slash">/</span> 3D PASS PROFILE`;
    }
    const exitBtn = document.getElementById("btn-exit-focus");
    if (exitBtn) exitBtn.style.display = ui.cam.focusObjId != null ? "" : "none";

    // Mode-dependent technical brief
    let briefHtml = "";
    let ctaLabel = "";
    let ctaFn = null;
    if (ui.inspMode === "track") {
      briefHtml = `
        <div><strong>${isFocused ? "3D follow-cam locked" : "Acquire live 3D visual track"} · ${tierLbl}</strong></div>
        <div>Orbit: ${par.name} · e=${obj.orbit.e.toFixed(4)} · i=${(obj.orbit.i * E.RAD2DEG).toFixed(1)}° · J2 ${j2.dLanDegDay.toFixed(2)}°/d</div>
        <div>Period ${perH.toFixed(1)} h · σ ${alongSig.toFixed(1)} km · ${spin.status}</div>`;
      ctaLabel = isFocused ? "RELEASE 3D FOLLOW" : "ZOOM TO TARGET IN 3D";
      ctaFn = () => {
        if (isFocused) { V3.exitFocus(ui.cam); renderTrack(document.getElementById("workspace")); updateChrome(); }
        else focusSelectedInTrack(obj.id);
      };
    } else if (ui.inspMode === "survey") {
      const visInfo = P ? P.evaluateObservationVisibility(ui.st, obj, ui.st.nowS) : { mode: "OPTICAL", reason: "Ready", canObserve: true };
      briefHtml = `
        <div><strong>${know.level >= 4 ? obj.spectral : "Spectral signature uncalibrated"}</strong></div>
        <div>${know.level >= 4 ? `Pt ${obj.assay.pt.toFixed(1)} ppm · H2O ${obj.assay.h2o.toFixed(1)}% · Fe ${obj.assay.fe.toFixed(1)}%` : "Run observation pass or spectral assay to classify."}</div>
        <div class="${visInfo.canObserve ? "" : "sig"}">Visibility: ${visInfo.mode} · ${visInfo.reason}</div>`;
      ctaLabel = know.level < 3 ? "OBSERVE & LOG FIX" : (obj.kind === "UNID" ? "CLASSIFY OBJECT" : "RUN SPECTRAL ASSAY");
      ctaFn = () => doAction(know.level < 3 ? "observe" : "survey", obj.id);
    } else {
      const acc = P ? P.checkPhysicalOperationAccess(ui.st, obj, "ops") : { ok: true, fee: 0, note: "local craft" };
      const opsMode = acc.ok ? (acc.fee === 0 ? "Local craft on-station ($0 fee)" : `Commercial Earth LEO Tug (${fmtMoney(acc.fee)})`) : "PHYSICAL CRAFT REQUIRED BEYOND LEO";
      briefHtml = `
        <div><strong class="${acc.ok ? "" : "sig"}">${opsMode}</strong></div>
        <div>Owner: ${obj.owner || "Unclaimed"} · Health ${Math.round(obj.health)}% · ${spin.status}</div>
        <div>${!spin.safeToDock ? "Target tumbling rapidly — detumble before docking/mining." : (obj.kind === "SAT" ? "Service thrusters to 100%." : (obj.kind === "AST" ? "Extract metallic ore or deflect." : (obj.kind === "DEB" ? "Salvage debris hazard." : "Open TRAJECT / CATLOG / SPECTRA.")))}</div>`;
      if (!spin.safeToDock && (obj.kind === "DER" || obj.kind === "AST")) { ctaLabel = "DETUMBLE TARGET"; ctaFn = () => doAction("detumble", obj.id); }
      else if (obj.kind === "SAT") { ctaLabel = "SERVICE SATELLITE"; ctaFn = () => doAction("service_mine", obj.id); }
      else if (obj.kind === "AST") { ctaLabel = "MINE ASTEROID ORE"; ctaFn = () => doAction("service_mine", obj.id); }
      else if (obj.kind === "DEB") { ctaLabel = "SALVAGE DEBRIS"; ctaFn = () => doAction("salvage", obj.id); }
      else if (obj.kind === "DER") { ctaLabel = "REPURPOSE DERELICT"; ctaFn = () => doAction("repurpose", obj.id); }
      else { ctaLabel = "PLAN IN TRAJECT"; ctaFn = () => { ui.app = "traject"; location.hash = "traject"; renderAll(); }; }
    }

    const recentEvents = ui.st.events.slice(-4).reverse();
    const warns = (ui.st.warnings || []).slice(0, 2);
    const cl = ui.checklist;
    const allClDone = cl.follow3d && cl.classifyUnid && cl.claimContract && cl.sendCmd;
    const showChecklist = !cl.dismissed && !allClDone;
    const routeLt = elLink.route ? elLink.route.totalLightTimeS : lt;

    insp.innerHTML = `
      ${showChecklist ? `
        <div class="checklist-box" id="shift-checklist">
          <div class="checklist-head">
            <span>SHIFT B // ORIENTATION</span>
            <button class="btn sm" id="cl-dismiss" style="padding:1px 5px;font-size:9px;">HIDE</button>
          </div>
          <div class="checklist-item ${cl.follow3d ? "done" : ""}"><span>${cl.follow3d ? "✓" : "○"}</span><span>Double-tap any dot or zoom in 3D</span></div>
          <div class="checklist-item ${cl.classifyUnid ? "done" : ""}"><span>${cl.classifyUnid ? "✓" : "○"}</span><span>Observe &amp; classify a UNID track</span></div>
          <div class="checklist-item ${cl.claimContract ? "done" : ""}"><span>${cl.claimContract ? "✓" : "○"}</span><span>Verify &amp; claim an AGENCY contract</span></div>
          <div class="checklist-item ${cl.sendCmd ? "done" : ""}"><span>${cl.sendCmd ? "✓" : "○"}</span><span>Plot a TRAJECT burn or FLIGHT command</span></div>
        </div>` : ""}
      <div class="insp-header">
        <span class="obj-name">${vis}</span>
        <span class="obj-status ${statusCls}">${statusText}</span>
      </div>
      <div class="kv-list">
        <div class="kv-row"><span class="k">Classification</span><span class="v">${know.level >= 3 ? E.KIND_NAMES[obj.kind] : "Unidentified"} · ${tierLbl}</span></div>
        <div class="kv-row"><span class="k">Altitude</span><span class="v">${altKm >= 1e6 ? (altKm / E.AU_KM).toFixed(3) + " AU" : altKm.toFixed(1) + " km"}</span></div>
        <div class="kv-row"><span class="k">Orbital speed</span><span class="v">${velKmS.toFixed(2)} km/s</span></div>
        <div class="kv-row"><span class="k">One-way delay</span><span class="v">${routeLt < 120 ? routeLt.toFixed(1) + " s" : (routeLt / 60).toFixed(2) + " min"}</span></div>
        <div class="kv-row"><span class="k">Illumination</span><span class="v ${elLink.inEclipse ? "sig" : ""}" id="insp-sun">${elLink.sunLabel}</span></div>
        <div class="kv-row"><span class="k">RF Telemetry</span><span class="v ${elLink.linkOk ? (elLink.viaRelay ? "ok" : "") : "sig"}" id="insp-link">${elLink.linkLabel}</span></div>
        <div class="kv-row"><span class="k">Space weather</span><span class="v ${wx.kp >= 5.5 ? "sig" : ""}">F10.7 ${Math.round(wx.f107)} · Kp ${wx.kp.toFixed(1)} (${wx.dragMult.toFixed(1)}x drag)</span></div>
        <div class="kv-row"><span class="k">Bus / Sigma</span><span class="v ${obj.health < 70 || alongSig > 40 ? "sig" : ""}">${Math.round(obj.health)}% · σ ${alongSig.toFixed(1)} km</span></div>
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
          <button class="btn sm" id="q-tri" style="flex:1;">Triangulate</button>
          <button class="btn sm" id="q-cat" style="flex:1;">Dossier</button>
          <button class="btn sm" id="q-spc" style="flex:1;">Spectra</button>
        </div>
      </div>

      <div class="sec-rule">
        <div class="sec-label"><span>STATION LOG</span><span class="dim">${ui.st.events.length} EVENTS</span></div>
        ${warns.map(w => `<div class="ev-row" style="cursor:pointer;border-color:var(--signal);" data-focus="${w.objA}"><div class="h sig">[TCA CONJUNCTION] ${w.nameA} / ${w.nameB}</div><div class="d">Miss ${w.missKm.toFixed(1)} km · Pc=${(w.pc || 0).toExponential(1)} · Click for 3D</div></div>`).join("")}
        ${recentEvents.length === 0 && warns.length === 0
          ? `<div class="dim" style="font-size:11px;">No anomalies logged yet. Use Step forward ▸ below to advance +12h overnight.</div>`
          : recentEvents.map(ev => `<div class="ev-row" ${ev.objId ? `style="cursor:pointer;" data-focus="${ev.objId}"` : ""}><div class="h ${ev.kind === "COLLISION" || ev.kind === "RAD" ? "crit" : (ev.kind === "GRAVITY" || ev.kind === "INTERSTELLAR" || ev.kind === "STORM" || ev.kind === "MISSED" || ev.kind === "AERO" ? "sig" : "")}">#${ev.seq} ${ev.headline}</div><div class="d">${ev.detail}</div></div>`).join("")}
      </div>`;

    insp.querySelectorAll("[data-focus]").forEach(el => {
      el.onclick = () => focusSelectedInTrack(Number(el.getAttribute("data-focus")));
    });

    const clDismiss = document.getElementById("cl-dismiss");
    if (clDismiss) clDismiss.onclick = () => { A.playClick(); ui.checklist.dismissed = true; saveChecklist(); updateTrackInspector(); };
    document.getElementById("seg-track").onclick = () => { A.playClick(); ui.inspMode = "track"; updateTrackInspector(); };
    document.getElementById("seg-survey").onclick = () => { A.playClick(); ui.inspMode = "survey"; updateTrackInspector(); };
    document.getElementById("seg-ops").onclick = () => { A.playClick(); ui.inspMode = "ops"; updateTrackInspector(); };
    document.getElementById("insp-cta").onclick = ctaFn;
    document.getElementById("q-obs").onclick = () => doAction("observe", obj.id);
    document.getElementById("q-tri").onclick = () => doAction("triangulate", obj.id);
    document.getElementById("q-cat").onclick = () => { ui.app = "catlog"; location.hash = "catlog"; renderAll(); };
    document.getElementById("q-spc").onclick = () => { ui.app = "spectra"; location.hash = "spectra"; renderAll(); };
  }

  // ---- APP 2: CATLOG ----
  function renderCatlog(ws) {
    ws.className = "workspace split-wide";
    const obj = findObj(ui.selectedObjId) || ui.st.objects[0];
    const vis = E.visibleName(ui.st, obj);
    const know = ui.st.knowledge[obj.id] || { level: 0, sigma: 1e6, alongSigmaKm: 1e6 };
    const tierLbl = P ? P.missionTierLabel(P.classifyMissionTier(obj)) : "T1 LEO";
    const spin = P ? P.analyzeObjectSpin(obj) : { status: "NOMINAL", safeToDock: true };
    const acc = P ? P.checkPhysicalOperationAccess(ui.st, obj, "ops") : { ok: true, mode: "LOCAL", note: "local" };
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
        <div class="pane-head"><span class="title">FIELD DOSSIER</span><span class="meta">#${obj.id} · ${tierLbl}</span></div>
        <div class="pane-body">
          <div class="insp-header"><span class="obj-name">${vis}</span><span class="obj-status">${E.KIND_NAMES[obj.kind]}</span></div>
          <div class="kv-list">
            <div class="kv-row"><span class="k">Knowledge / σ</span><span class="v">LVL ${know.level}/4 · ${(know.alongSigmaKm || know.sigma || 0).toFixed(1)} km</span></div>
            <div class="kv-row"><span class="k">Spin / Attitude</span><span class="v ${spin.safeToDock ? "" : "sig"}">${spin.status}</span></div>
            <div class="kv-row"><span class="k">Physical Access</span><span class="v ${acc.ok ? "ok" : "sig"}">${acc.mode === "LOCAL" ? "LOCAL CRAFT ($0)" : (acc.mode === "LEO_TUG" ? "LEO TUG ($140k)" : "LAUNCH CRAFT REQ")}</span></div>
            <div class="kv-row"><span class="k">Discovered by</span><span class="v">${obj.discoveredBy || "Unclaimed"}</span></div>
            <div class="kv-row"><span class="k">Transponder</span><span class="v">${obj.transponder || "Passive"}</span></div>
          </div>
          <div class="dossier-box">${getDossier(obj)}</div>
          <button class="btn cta" id="c-zoom" style="margin-bottom:10px;">ZOOM TO TARGET IN 3D</button>
          <div class="toolbar">
            <button class="btn" id="c-obs">Observe</button>
            <button class="btn" id="c-tri">Coop Triangulate</button>
            <button class="btn" id="c-srv">Classify / Survey</button>
            <button class="btn" id="c-svc">Service / Mine</button>
            <button class="btn" id="c-det">Detumble</button>
            <button class="btn" id="c-def">Kinetic Deflect</button>
            <button class="btn" id="c-red">Redirect (+15 m/s)</button>
            <button class="btn" id="c-slv">Salvage / Sample</button>
            <button class="btn" id="c-rep">Repurpose / Moon</button>
          </div>
        </div>
      </aside>`;

    const bar = document.getElementById("cat-bar");
    const inp = document.createElement("input");
    inp.className = "search"; inp.placeholder = "Search UNID, WREN, RELAY-SE-L4, Jupiter..."; inp.value = ui.catSearch;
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
    document.getElementById("c-tri").onclick = () => doAction("triangulate", obj.id);
    document.getElementById("c-srv").onclick = () => doAction("survey", obj.id);
    document.getElementById("c-svc").onclick = () => doAction("service_mine", obj.id);
    document.getElementById("c-det").onclick = () => doAction("detumble", obj.id);
    document.getElementById("c-def").onclick = () => doAction("deflect", obj.id);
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
    const pPos = prb ? (P ? P.resolveObjectHelio(prb, ui.st.nowS) : E.objHelio(prb.orbit, ui.st.nowS).p) : [0, 0, 0];
    const pVel = prb ? E.objHelio(prb.orbit, ui.st.nowS).v : [0, 0, 0];
    const rt = prb && P ? P.findBestCommRoute(ui.st, prb, ui.st.nowS) : null;
    const lt = rt ? rt.totalLightTimeS : (prb ? E.vDist(eP, pPos) / E.C_KM_S : 0);
    const ptInfo = prb && P ? P.evaluatePowerThermal(prb, pPos, false) : { fluxWm2: 1361, genW: 400, loadW: 140, tempK: 285, powerSource: "Solar" };
    const risks = P ? P.forecastOfflineRisks(ui.st, 24) : { level: "LOW", items: [] };
    if (prb && P && !prb.autonomy) prb.autonomy = P.defaultAutonomy();
    const activeTr = prb ? (ui.st.transfers || []).find(t => !t.completed && t.probeId === prb.id) : null;
    const mccCost = activeTr && P ? P.estimateMccDv(activeTr, ui.st.nowS) : 0;
    const localStn = prb ? ui.st.objects.find(o => o.alive && o.kind === "STN" && o.orbit.parent === prb.orbit.parent && (o.modules?.depotKg || 0) >= 50) : null;

    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">FLIGHT // FLEET</span><span class="meta">${fleet.length} ACTIVE</span></div>
        <div class="pane-body">
          <div id="flt-list"></div>
          <div class="sec-rule">
            <div class="sec-label"><span>24h PRE-COMMIT OFFLINE RISK FORECAST</span><span class="${risks.level === "HIGH" ? "crit" : (risks.level === "MED" ? "sig" : "ok")}">${risks.level} (${risks.items.length})</span></div>
            ${risks.items.length === 0
              ? `<div class="ok" style="font-size:11px;">All agency vehicles nominal for next 24h offline commit.</div>`
              : risks.items.slice(0, 6).map(it => `<div class="ev-row" style="border-color:${it.severity === "HIGH" ? "var(--crit)" : "var(--signal)"};"><div class="h ${it.severity === "HIGH" ? "crit" : "sig"}">[${it.kind}] ${it.probe}</div><div class="d">${it.msg}</div></div>`).join("")}
          </div>
        </div>
      </section>
      <section class="pane">
        <div class="pane-head"><span class="title">COMMAND & AUTONOMOUS RULES</span><span class="meta">${prb ? prb.designation : "NONE"}</span></div>
        <div class="pane-body">
          ${prb ? `
            <div class="insp-header"><span class="obj-name">${prb.designation}</span><span class="obj-status ${prb.inSafeMode || prb.radFault ? "warn" : ""}">${prb.inSafeMode ? "SAFE MODE" : (rt && !rt.ok ? "BLACKOUT" : "LINK UP")}</span></div>
            <div class="kv-list">
              <div class="kv-row"><span class="k">Parent / Prop</span><span class="v">${E.BODIES[prb.orbit.parent].name} · ${prb.prop || "Biprop"} / ${prb.powerSource || "Solar"}</span></div>
              <div class="kv-row"><span class="k">Solar / Thermal</span><span class="v">${Math.round(ptInfo.fluxWm2)} W/m² · ${Math.round(prb.tempK || ptInfo.tempK)} K · ${Math.round(ptInfo.genW)}/${Math.round(ptInfo.loadW)} W</span></div>
              <div class="kv-row"><span class="k">Radiation / TPS</span><span class="v ${prb.radFault ? "crit" : ""}">${(prb.radDoseKrad || 0).toFixed(1)} krad (shield ${Math.round((prb.radHardening || 0.35) * 100)}%) · TPS ${Math.round(prb.heatShieldKg || 0)} kg</span></div>
              <div class="kv-row"><span class="k">RF Route / Delay</span><span class="v">${rt ? rt.label : "DIRECT"} · ${lt < 120 ? lt.toFixed(1) + " s" : (lt / 60).toFixed(1) + " m"} (1-way)</span></div>
            </div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100, (prb.dv || 0) / 150)}%"></div><div class="bar-txt"><span>PROPELLANT DELTA-V (${Math.round(prb.propKg || 0)} kg${prb.cryoTank ? " CRYO" : ""})</span><span>${Math.round(prb.dv || 0)} m/s</span></div></div>
            <div class="bar-wrap"><div class="bar-fill ${(prb.batteryWh || 1000) < (prb.batteryCapWh || 1200) * 0.25 ? "sig" : "ok"}" style="width:${Math.min(100, ((prb.batteryWh || 1000) / Math.max(1, prb.batteryCapWh || 1200)) * 100)}%"></div><div class="bar-txt"><span>BATTERY RESERVE</span><span>${Math.round(prb.batteryWh || 0)} / ${Math.round(prb.batteryCapWh || 1200)} Wh</span></div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${prb.health}%"></div><div class="bar-txt"><span>BUS INTEGRITY</span><span>${Math.round(prb.health)}%</span></div></div>
            <div class="sec-rule">
              <div class="sec-label"><span>PER-PROBE AUTONOMOUS RULES (EXECUTE OFFLINE)</span></div>
              <div id="auto-rules" style="display:flex;flex-direction:column;gap:5px;margin-bottom:12px;"></div>
              <div class="toolbar">
                <button class="btn on" id="fl-zoom">ZOOM IN 3D</button>
                <button class="btn" id="fl-trj">PLOT TRANSFER</button>
                <button class="btn" id="fl-evade">EVASION (+12 m/s)</button>
                ${activeTr && !activeTr.mccDone && mccCost > 1 ? `<button class="btn signal" id="fl-mcc">SEND RF MCC (${Math.round(mccCost)} m/s)</button>` : ""}
                ${localStn ? `<button class="btn ok" id="fl-refuel">REFUEL @ ${localStn.designation}</button>` : ""}
                ${prb.inSafeMode || prb.radFault ? `<button class="btn signal" id="fl-reboot">REBOOT SAFE MODE</button>` : ""}
                <button class="btn" id="fl-rel">${prb.isRelay ? "RELAY: ON" : "ENABLE RELAY"}</button>
                <button class="btn" id="fl-coop">LINK PARTNER PROBE</button>
              </div>
            </div>
            <div class="sec-rule">
              <div class="sec-label"><span>PHYSICAL ISRU MINING SHUTTLE LOOPS</span><span class="dim">${(ui.st.shuttleLoops || []).filter(s => s.active).length} ACTIVE</span></div>
              <div class="toolbar" id="flt-shuttle-bar" style="margin-bottom:8px;"></div>
              <div id="flt-shuttles" style="margin-bottom:10px;"></div>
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
      div.innerHTML = `<div class="h">${f.designation} [${f.kind}] · ${E.BODIES[f.orbit.parent].name}${f.inSafeMode ? ` <span class="sig">[SAFE]</span>` : ""}</div><div class="d">a=${Math.round(f.orbit.a).toLocaleString()} km · Δv=${Math.round(f.dv || 0)} m/s · Bat ${Math.round(((f.batteryWh || 1000) / Math.max(1, f.batteryCapWh || 1200)) * 100)}%</div>`;
      div.onclick = () => { ui.selectedProbeId = f.id; ui.selectedObjId = f.id; renderAll(); };
      flist.appendChild(div);
    }

    const rulesEl = document.getElementById("auto-rules");
    if (rulesEl && prb) {
      const pa = prb.autonomy || (prb.autonomy = { autoCapture: true, autoEvade: true, autoSafeMode: true, autoSurvey: true, autoMinePt: true, autoMcc: true });
      for (const [k, txt] of [
        ["autoCapture", "AUTO_CAPTURE_BURN — Orbit insertion on planetary SOI arrival"],
        ["autoMcc", "AUTO_MIDCOURSE_CORRECTION — Null burn dispersion en route"],
        ["autoEvade", "AUTO_EVADE_CONJUNCTION — 12 m/s burn if Pc > 1e-4 or miss < 5 km"],
        ["autoSafeMode", "AUTO_LOW_POWER_SAFE_MODE — Shed load in eclipse to protect battery"],
        ["autoSurvey", "AUTO_SURVEY_ON_ARRIVAL — Spectral & optical scan at rendezvous"],
      ]) {
        const lbl = document.createElement("label");
        lbl.style.cursor = "pointer";
        lbl.innerHTML = `<input type="checkbox" ${pa[k] !== false ? "checked" : ""}> <span>${txt}</span>`;
        lbl.querySelector("input").onchange = ev => { pa[k] = ev.target.checked; saveState(); };
        rulesEl.appendChild(lbl);
      }
      document.getElementById("fl-zoom").onclick = () => focusSelectedInTrack(prb.id);
      document.getElementById("fl-trj").onclick = () => { ui.app = "traject"; location.hash = "traject"; renderAll(); };
      document.getElementById("fl-evade").onclick = () => {
        const res = E.queueCommand(ui.st, prb.id, "EVADE", { dv1: 12 });
        markMilestone("sendCmd"); A.playSignal();
        saveState(); setMsg(res.msg); renderAll();
      };
      const mccBtn = document.getElementById("fl-mcc");
      if (mccBtn) mccBtn.onclick = () => {
        const res = E.queueCommand(ui.st, prb.id, "MCC", {});
        markMilestone("sendCmd"); A.playSignal();
        saveState(); setMsg(res.msg); renderAll();
      };
      const refBtn = document.getElementById("fl-refuel");
      if (refBtn && localStn && P) refBtn.onclick = () => {
        const res = P.refuelCraftAtStation(ui.st, prb.id, localStn.id);
        if (res.ok) A.playSignal();
        saveState(); setMsg(res.msg); renderAll();
      };
      const rebBtn = document.getElementById("fl-reboot");
      if (rebBtn) rebBtn.onclick = () => {
        const res = E.queueCommand(ui.st, prb.id, "SAFE_RECOVER", {});
        A.playSignal(); saveState(); setMsg(res.msg); renderAll();
      };
      document.getElementById("fl-rel").onclick = () => {
        const res = E.queueCommand(ui.st, prb.id, "TOGGLE_RELAY", {});
        markMilestone("sendCmd"); A.playSignal();
        if (ui.mp.connected && res.immediate) mpPushOwnFleet();
        saveState(); setMsg(res.msg); renderAll();
      };
      document.getElementById("fl-coop").onclick = () => {
        const riv = ui.st.objects.find(o => o.alive && o.kind === "PRB" && o.owner !== ui.st.agency.id);
        if (riv) {
          const rLt = E.vDist(eP, E.objHelio(riv.orbit, ui.st.nowS).p) / E.C_KM_S;
          ui.st.agency.funds += 40000; A.playSignal(); saveState();
          setMsg(`Linked with ${riv.designation} (${riv.owner}), 1-way LT ${rLt.toFixed(1)} s (+$40k).`);
          renderAll();
        }
      };

      // Automated Mining Shuttle Loop assignment & live ledger
      const shBar = document.getElementById("flt-shuttle-bar");
      const shList = document.getElementById("flt-shuttles");
      const candAsts = ui.st.objects.filter(o => o.alive && o.kind === "AST" && (o.oreRemKg == null || o.oreRemKg > 0))
        .sort((a, b) => (b.assay.pt || 0) - (a.assay.pt || 0)).slice(0, 18);
      const myStns = ui.st.objects.filter(o => o.alive && o.kind === "STN" && o.owner === ui.st.agency.id);
      if (shBar && candAsts.length > 0 && myStns.length > 0) {
        if (!ui.shuttleAstId || !candAsts.some(a => a.id === ui.shuttleAstId)) ui.shuttleAstId = candAsts[0].id;
        if (!ui.shuttleStnId || !myStns.some(s => s.id === ui.shuttleStnId)) ui.shuttleStnId = myStns[0].id;
        const selAst = document.createElement("select"); selAst.className = "mono-select";
        for (const a of candAsts) {
          const opt = document.createElement("option");
          opt.value = a.id;
          const k = ui.st.knowledge[a.id];
          opt.textContent = `${a.designation} (${k && k.level >= 4 ? `Pt ${a.assay.pt.toFixed(0)}ppm` : "unassayed"} · ${Math.round((a.oreRemKg || 40000) / 1000)}t)`;
          if (a.id === ui.shuttleAstId) opt.selected = true;
          selAst.appendChild(opt);
        }
        selAst.onchange = () => { ui.shuttleAstId = Number(selAst.value); };
        const selStn = document.createElement("select"); selStn.className = "mono-select";
        for (const s of myStns) {
          const opt = document.createElement("option");
          opt.value = s.id; opt.textContent = `${s.designation} (Depot:${Math.round(s.modules?.depotKg || 0)}kg)`;
          if (s.id === ui.shuttleStnId) opt.selected = true;
          selStn.appendChild(opt);
        }
        selStn.onchange = () => { ui.shuttleStnId = Number(selStn.value); };
        const btnSh = document.createElement("button");
        btnSh.className = "btn sm on"; btnSh.textContent = "ASSIGN SHUTTLE LOOP";
        btnSh.onclick = () => {
          const r = E.createShuttleLoop(ui.st, prb.id, ui.shuttleAstId, ui.shuttleStnId);
          if (r.ok) { markMilestone("sendCmd"); A.playSignal(); }
          saveState(); setMsg(r.msg); renderAll();
        };
        shBar.append(selAst, selStn, btnSh);
      } else if (shBar) {
        shBar.innerHTML = `<span class="dim">Build/own an orbital station in AGENCY to receive automated mining shuttles.</span>`;
      }
      if (shList) {
        const loops = (ui.st.shuttleLoops || []).filter(s => s.active);
        shList.innerHTML = loops.length === 0
          ? `<div class="dim" style="font-size:11px;">No automated shuttle loops active. Assigned rigs haul ore &amp; water ice to station ISRU depots offline.</div>`
          : loops.map(lp => `<div class="ev-row" style="display:flex;justify-content:space-between;align-items:center;gap:8px;"><div><div class="h">LOOP#${lp.id} ${lp.probeName}: ${lp.astName} ↔ ${lp.stnName}</div><div class="d">Hauled ${Math.round(lp.totalKg).toLocaleString()} kg · Revenue +${fmtMoney(lp.totalRev)}</div></div><button class="btn sm" data-stop-sh="${lp.id}">STOP</button></div>`).join("");
        shList.querySelectorAll("[data-stop-sh]").forEach(btn => {
          btn.onclick = () => {
            E.cancelShuttleLoop(ui.st, Number(btn.getAttribute("data-stop-sh")));
            A.playClick(); saveState(); setMsg("Automated mining shuttle loop halted."); renderAll();
          };
        });
      }
      const cmds = (ui.st.cmdQueue || []).filter(c => !c.executed);
      const cmdEl = document.getElementById("flt-cmds");
      if (cmdEl) {
        cmdEl.innerHTML = cmds.length === 0
          ? `<div class="dim" style="font-size:11px;">No signals in flight. Commands travel strictly at c (relays never cut light-time).</div>`
          : cmds.map(c => {
            const rem = Math.max(0, Math.ceil(c.deliverAtS - ui.st.nowS));
            const pct = Math.min(100, Math.max(4, (1 - rem / Math.max(1, c.lt)) * 100));
            return `<div class="bar-wrap"><div class="bar-fill sig" style="width:${pct}%"></div><div class="bar-txt"><span>SIG#${c.id} ${c.kind} (${c.routeNote || "DSN"})</span><span>ETA ${rem < 120 ? rem + "s" : (rem / 60).toFixed(1) + "m"}</span></div></div>`;
          }).join("");
      }
      const trEl = document.getElementById("flt-tr");
      trEl.innerHTML = ui.st.transfers.length === 0
        ? `<div class="dim">No transfers queued. Open TRAJECT to plot an orbital or interplanetary Lambert transfer.</div>`
        : ui.st.transfers.map(tr => {
          const remD = Math.max(0, (tr.arriveS - ui.st.nowS) / E.DAY_S);
          const pct = tr.completed ? 100 : Math.min(100, Math.max(2, (1 - remD / Math.max(0.1, (tr.arriveS - tr.departS) / E.DAY_S)) * 100));
          return `<div class="bar-wrap"><div class="bar-fill ${tr.completed ? "ok" : "sig"}" style="width:${pct}%"></div><div class="bar-txt"><span>TR#${tr.id} -> ${E.BODIES[tr.destBody].name}${tr.useAerocapture ? " [AERO]" : ""}${!tr.completed && !tr.mccDone && (tr.mccDvNeeded || 0) > 10 ? " [MCC]" : ""}</span><span>${tr.completed ? "ARRIVED" : `ETA ${remD.toFixed(1)}d`}</span></div></div>`;
        }).join("");
    }
  }

  // ---- APP 4: TRAJECT (3D Lambert Porkchop + Aerocapture Corridor + Slingshot + Low-Thrust Spiral) ----
  function renderTraject(ws) {
    ws.className = "workspace split-ref";
    const visitors = ui.st.objects.filter(o => o.alive && o.orbit.e >= 1.0 && o.orbit.parent === "Sun");
    const activeVisitor = ui.trajectDest === "VISITOR"
      ? (visitors.find(v => v.id === ui.trajectVisitorId) || visitors[0] || null)
      : null;
    if (ui.trajectDest === "VISITOR" && !activeVisitor) ui.trajectDest = "Mars";

    const dest = ui.trajectDest;
    const isSlingshot = dest === "SLINGSHOT";
    const isVisitor = dest === "VISITOR" && activeVisitor != null;
    const isLocal = dest === "Earth" || dest === "Moon";
    const parent = isLocal ? "Earth" : "Sun";
    const r1 = isLocal ? 6820 : E.BODIES.Earth.orbit.a;

    let r2, plan, titleLbl, destBodyActual, porkchop = null;
    if (isSlingshot) {
      r2 = E.BODIES.Jupiter.orbit.a;
      destBodyActual = "Jupiter";
      titleLbl = "MARS SLINGSHOT → JUPITER";
      const sg = P ? P.evaluateSlingshotRoute("Earth", "Mars", "Jupiter", ui.st.nowS) : null;
      const leg1 = E.hohmann("Sun", E.BODIES.Earth.orbit.a, E.BODIES.Mars.orbit.a);
      const directJup = E.hohmann("Sun", E.BODIES.Earth.orbit.a, E.BODIES.Jupiter.orbit.a);
      plan = sg ? {
        parent: "Sun", r1, r2, dv1: sg.dv1, dv2: sg.dv2, total: sg.total, tof: sg.tof,
        aT: sg.aT, eT: sg.eT, assistBody: "Mars", savedDv: sg.savedDvMs, turnDeg: sg.turnDeg, vInfArrKmS: 5.2,
      } : {
        parent: "Sun", r1, r2, dv1: Math.round(leg1.dv1 * 1.18), dv2: Math.round(directJup.dv2 * 0.72),
        total: Math.round(leg1.dv1 * 1.18 + directJup.dv2 * 0.72), tof: Math.round(leg1.tof + directJup.tof * 0.88),
        aT: 0.5 * (r1 + r2), eT: Math.abs(r2 - r1) / (r1 + r2), assistBody: "Mars", savedDv: 1400, turnDeg: 28, vInfArrKmS: 5.2,
      };
    } else if (isVisitor) {
      const vState = E.objHelio(activeVisitor.orbit, ui.st.nowS);
      const vDistSun = Math.max(0.5 * E.AU_KM, Math.min(8 * E.AU_KM, E.vLen(vState.p)));
      const h = E.hohmann("Sun", r1, vDistSun);
      r2 = vDistSun;
      destBodyActual = "Sun";
      titleLbl = `INTERCEPT ${activeVisitor.designation}`;
      plan = {
        parent: "Sun", r1, r2, dv1: Math.round(h.dv1 + 1400), dv2: Math.round(h.dv2 + 900),
        total: Math.round(h.dv1 + h.dv2 + 2300), tof: Math.max(14 * E.DAY_S, Math.round(h.tof * 0.65)),
        aT: h.aT, eT: h.eT, vInfArrKmS: 8.5,
      };
    } else {
      r2 = dest === "Earth" ? 42164 : (dest === "Moon" ? 384400 : E.BODIES[dest].orbit.a);
      destBodyActual = dest;
      titleLbl = dest === "Earth" ? "EARTH GEO" : E.BODIES[dest].name.toUpperCase();
      if (P && !isLocal) {
        porkchop = P.computePorkchopGrid("Earth", dest, ui.st.nowS, 12, 10);
        const bp = porkchop.bestPlan;
        plan = {
          parent: "Sun", r1, r2,
          dv1: bp.dv1, dv2: bp.dv2, total: bp.totalDv, tof: bp.tofS,
          aT: 0.5 * (r1 + r2), eT: Math.abs(r2 - r1) / (r1 + r2),
          vInfArrKmS: bp.vInfArrKmS || 3.2, c3: bp.c3 || 0,
          transferOrbit: bp.transferOrbit,
        };
      } else {
        plan = E.hohmann(parent, r1, r2);
        plan.vInfArrKmS = dest === "Earth" ? 2.2 : 0.9;
      }
    }

    const prb = findObj(ui.selectedProbeId);
    const mn = ui.maneuverNode;
    const destBodyObj = E.BODIES[destBodyActual];
    const supportsAero = Boolean(P && destBodyObj && destBodyObj.atmoTop > 0 && destBodyActual !== "Sun");
    const aeroCorridor = supportsAero ? P.planAerobrakingCorridor(destBodyActual, plan.vInfArrKmS || 3.0, prb?.heatShieldKg || 180) : null;
    if (!supportsAero) ui.trajectAero = false;
    else if (ui.trajectAeroAlt > destBodyObj.atmoTop || ui.trajectAeroAlt < destBodyObj.atmoScale * 1.1) {
      ui.trajectAeroAlt = Math.round(aeroCorridor.optAltKm);
    }
    const aeroEval = (supportsAero && ui.trajectAero)
      ? P.simulateAeropass(destBodyActual, ui.trajectAeroAlt, Math.sqrt((plan.vInfArrKmS || 3.0) ** 2 + (2 * destBodyObj.mu) / (destBodyObj.r + ui.trajectAeroAlt)), prb?.mass || 1400, 14, prb?.heatShieldKg || 0)
      : null;

    const spiral = P ? P.planLowThrustSpiral(parent, r1, r2, prb?.mass || 2000, prb?.powerSource || "Solar", 1.0) : null;
    const j2Phase = P && prb && prb.orbit.parent !== "Sun" ? P.planJ2PhasingWait(prb.orbit, 1.2) : null;

    function computePerturbed() {
      const mu = E.BODIES[parent].mu;
      const vDepBase = Math.sqrt(mu * (2 / r1 - 1 / plan.aT));
      const vPro = vDepBase + mn.pro / 1000;
      const vRad = mn.rad / 1000;
      const vNrm = mn.nrm / 1000;
      const orb = E.stateToKepler(parent, [r1, 0, 0], [vRad, vPro, vNrm], ui.st.nowS);
      const trimDv = Math.hypot(mn.pro, mn.nrm, mn.rad);
      const effDv1 = Math.max(50, plan.dv1 + mn.pro * 0.6 + Math.hypot(mn.nrm, mn.rad));
      const capDv = (ui.trajectAero && aeroEval && aeroEval.outcome === "SAFE_CAPTURE")
        ? Math.max(60, plan.dv2 - aeroEval.dvShedMs)
        : plan.dv2;
      const effTotal = effDv1 + capDv;
      const periKm = orb.e < 1 ? orb.a * (1 - orb.e) : Math.abs(orb.a) * (orb.e - 1);
      const apoKm = orb.e >= 1 ? Infinity : orb.a * (1 + orb.e);
      return { orb, trimDv, effDv1, capDv, effTotal, periKm, apoKm };
    }
    const pert = computePerturbed();
    const canCap = prb && (prb.dv || 0) >= pert.effTotal;
    const canFly = prb && (prb.dv || 0) >= pert.effDv1;

    ws.innerHTML = `
      <section class="pane viewport-pane">
        <div class="pane-head"><span class="title">TRAJECT // 3D LAMBERT &amp; AEROCAPTURE PLANNER</span><span class="meta">${E.BODIES[parent].name.toUpperCase()} FRAME</span></div>
        <div class="pane-body flush" style="position:relative;">
          <canvas class="plot-canvas" id="trj-canvas" style="flex:1;border:none;"></canvas>
          ${porkchop ? `<div style="position:absolute;right:12px;bottom:12px;background:rgba(10,12,13,0.92);border:1px solid var(--rule);padding:6px;">
            <div style="font-size:9px;letter-spacing:0.1em;color:var(--ink-mid);margin-bottom:4px;">SYNODIC PORKCHOP (${Math.round(porkchop.synDays)}d · OPT +${Math.round(porkchop.bestDepOffDays)}d / ${Math.round(porkchop.bestTofDays)}d)</div>
            <canvas id="porkchop-cv" width="168" height="100" style="display:block;border:1px solid var(--rule-soft);"></canvas>
          </div>` : ""}
        </div>
        <div class="vp-legend"><span class="leg-fix">□ DEPARTURE / TARGET</span><span class="leg-pred">- - LIVE PERTURBED TRAJECTORY</span><span>${porkchop ? "3D LAMBERT + PORKCHOP" : "INTERACTIVE ΔV NODE"}</span></div>
      </section>
      <aside class="pane">
        <div class="pane-body">
          <div class="insp-header"><span class="obj-name">${titleLbl}</span><span class="obj-status">${(plan.tof / E.DAY_S).toFixed(1)} d</span></div>
          <div class="toolbar" id="trj-dests"></div>
          ${isSlingshot ? `<div class="dossier-box" style="margin:6px 0 8px;"><b>GRAVITY ASSIST:</b> Mars hyperbolic turn (${(plan.turnDeg || 28).toFixed(1)}°) saves ~<b>${plan.savedDv} m/s</b> vs direct transfer.</div>` : ""}
          ${isVisitor ? `<div class="dossier-box" style="margin:6px 0 8px;border-color:var(--signal);"><b class="sig">HYPERBOLIC VISITOR (e=${activeVisitor.orbit.e.toFixed(2)}):</b> Time-limited fast intercept before solar escape!</div>` : ""}
          ${supportsAero ? `
            <div class="sec-rule" style="margin-top:6px;padding-top:6px;">
              <div class="sec-label"><span>AEROCAPTURE CORRIDOR (${destBodyObj.name.toUpperCase()})</span><button class="btn sm ${ui.trajectAero ? "on" : ""}" id="trj-aero-tgl">${ui.trajectAero ? "AERO: ON" : "AERO: OFF"}</button></div>
              ${ui.trajectAero && aeroEval ? `
                <div class="range-row"><div class="range-head"><span>ENTRY PERIAPSIS ALT</span><b>${ui.trajectAeroAlt} km (safe ${Math.round(aeroCorridor.minAltKm)}–${Math.round(aeroCorridor.maxAltKm)} km)</b></div>
                <input type="range" class="mono-range" id="trj-aero-alt" min="${Math.round(destBodyObj.atmoScale * 1.1)}" max="${Math.round(destBodyObj.atmoTop)}" step="2" value="${ui.trajectAeroAlt}"></div>
                <div style="font-size:11px;margin-top:4px;" class="${aeroEval.outcome === "BURN_UP" ? "crit" : (aeroEval.outcome === "SAFE_CAPTURE" ? "ok" : "sig")}">
                  <b>${aeroEval.outcome}</b> · Shed ${Math.round(aeroEval.dvShedMs)} m/s · Heat ${aeroEval.peakHeatWcm2.toFixed(0)}/${aeroEval.maxAllowedWcm2.toFixed(0)} W/cm² · ${aeroEval.peakG.toFixed(1)} g
                </div>` : `<div class="dim" style="font-size:10px;">Enable Aerocapture to shed up to ~${aeroCorridor.savedDvMs} m/s using atmosphere (requires heat shield TPS).</div>`}
            </div>` : ""}
          <div class="sec-rule" style="margin-top:8px;padding-top:8px;">
            <div class="sec-label"><span>MANEUVER NODE TRIM (LIVE)</span><button class="btn sm" id="mn-zero" style="padding:1px 6px;font-size:9px;">ZERO TRIM</button></div>
            <div class="range-row"><div class="range-head"><span>PROGRADE Δv</span><b id="mn-pro-v">${mn.pro >= 0 ? "+" : ""}${mn.pro} m/s</b></div><input type="range" class="mono-range" id="mn-pro" min="-1500" max="1500" step="25" value="${mn.pro}"></div>
            <div class="range-row"><div class="range-head"><span>NORMAL (INC) Δv</span><b id="mn-nrm-v">${mn.nrm >= 0 ? "+" : ""}${mn.nrm} m/s</b></div><input type="range" class="mono-range" id="mn-nrm" min="-800" max="800" step="25" value="${mn.nrm}"></div>
            <div class="range-row"><div class="range-head"><span>RADIAL Δv</span><b id="mn-rad-v">${mn.rad >= 0 ? "+" : ""}${mn.rad} m/s</b></div><input type="range" class="mono-range" id="mn-rad" min="-800" max="800" step="25" value="${mn.rad}"></div>
          </div>
          <div class="kv-list" style="margin-top:8px;" id="trj-kv">
            <div class="kv-row"><span class="k">Departure + trim</span><span class="v" id="kv-dv1">${pert.effDv1.toFixed(1)} m/s</span></div>
            <div class="kv-row"><span class="k">Capture burn${ui.trajectAero ? " (aero)" : ""}</span><span class="v">${pert.capDv.toFixed(1)} m/s</span></div>
            <div class="kv-row"><span class="k">Total delta-v</span><span class="v sig" id="kv-tot">${pert.effTotal.toFixed(1)} m/s</span></div>
            ${spiral ? `<div class="kv-row"><span class="k">Hall-Ion spiral (1/r²)</span><span class="v dim">${Math.round(spiral.dvMs)} m/s · ${Math.round(spiral.burnDays)}d (${spiral.effThrustN.toFixed(2)} N)</span></div>` : ""}
            ${j2Phase && Number.isFinite(j2Phase.waitDays) ? `<div class="kv-row"><span class="k">J2 plane phasing</span><span class="v dim">${j2Phase.waitDays.toFixed(1)}d natural vs ${Math.round(j2Phase.bruteDvMs)} m/s</span></div>` : ""}
            <div class="kv-row"><span class="k">Resulting peri / apo</span><span class="v" id="kv-pa">${isLocal ? `${Math.round(pert.periKm).toLocaleString()} / ${Number.isFinite(pert.apoKm) ? Math.round(pert.apoKm).toLocaleString() + " km" : "ESC"}` : `${(pert.periKm / E.AU_KM).toFixed(2)} / ${Number.isFinite(pert.apoKm) ? (pert.apoKm / E.AU_KM).toFixed(2) + " AU" : "ESCAPE"}`}</span></div>
            <div class="kv-row"><span class="k">Eccentricity / Inc</span><span class="v" id="kv-ei">e=${pert.orb.e.toFixed(3)} · i=${(pert.orb.i * E.RAD2DEG).toFixed(1)}°</span></div>
          </div>
          ${prb ? `
            <div class="bar-wrap"><div class="bar-fill ${canCap ? "ok" : (canFly ? "sig" : "crit")}" id="trj-bar-fill" style="width:${Math.min(100, (prb.dv / Math.max(1, pert.effTotal)) * 100)}%"></div>
            <div class="bar-txt"><span>${prb.designation}</span><span id="trj-bar-txt">${Math.round(prb.dv)} / ${Math.round(pert.effTotal)} m/s</span></div></div>
            <div style="margin-top:10px;display:flex;flex-direction:column;gap:8px;">
              <button class="btn cta" id="trj-cap" ${canCap ? "" : "disabled"}>${ui.trajectAero ? "EXECUTE AEROCAPTURE TRANSFER" : "EXECUTE ORBIT CAPTURE"}</button>
              <button class="btn" id="trj-fly" style="width:100%;" ${canFly ? "" : "disabled"}>EXECUTE FLYBY / INTERCEPT</button>
            </div>` : ""}
        </div>
      </aside>`;

    const dbar = document.getElementById("trj-dests");
    for (const [b, l] of [["Earth", "GEO"], ["Moon", "LUNA"], ["Mars", "MARS"], ["Ceres", "BELT"], ["Jupiter", "JUPITER"], ["Saturn", "SATURN"], ["SLINGSHOT", "MARS SLINGSHOT"]]) {
      const btn = document.createElement("button");
      btn.className = "btn sm" + (dest === b ? " on" : ""); btn.textContent = l;
      btn.onclick = () => { A.playClick(); ui.trajectDest = b; ui.maneuverNode = { pro: 0, nrm: 0, rad: 0 }; renderTraject(ws); };
      dbar.appendChild(btn);
    }
    for (const vis of visitors.slice(0, 2)) {
      const btn = document.createElement("button");
      btn.className = "btn sm signal" + (isVisitor && activeVisitor.id === vis.id ? " on" : "");
      btn.textContent = `INTERCEPT ${vis.designation}`;
      btn.onclick = () => { A.playClick(); ui.trajectDest = "VISITOR"; ui.trajectVisitorId = vis.id; ui.maneuverNode = { pro: 0, nrm: 0, rad: 0 }; renderTraject(ws); };
      dbar.appendChild(btn);
    }

    const aeroTgl = document.getElementById("trj-aero-tgl");
    if (aeroTgl) aeroTgl.onclick = () => { A.playClick(); ui.trajectAero = !ui.trajectAero; renderTraject(ws); };
    const aeroSlider = document.getElementById("trj-aero-alt");
    if (aeroSlider) aeroSlider.oninput = ev => { ui.trajectAeroAlt = Number(ev.target.value); renderTraject(ws); };

    if (porkchop) {
      const pc = document.getElementById("porkchop-cv");
      if (pc) {
        const pg = pc.getContext("2d");
        const cw = pc.width / porkchop.cols, ch = pc.height / porkchop.rows;
        for (const cell of porkchop.cells) {
          const norm = E.clamp((cell.dv - porkchop.minDv) / Math.max(1000, porkchop.maxDv - porkchop.minDv), 0, 1);
          const r = Math.round(68 + norm * 165);
          const g = Math.round(175 - norm * 115);
          const b = Math.round(125 - norm * 75);
          pg.fillStyle = cell.ok ? `rgb(${r},${g},${b})` : "#1a1d20";
          pg.fillRect(cell.c * cw, (porkchop.rows - 1 - cell.r) * ch, cw - 0.5, ch - 0.5);
        }
        // Mark optimal synodic cell
        const bestC = Math.round((porkchop.bestDepOffDays / Math.max(1, porkchop.depSpanDays)) * (porkchop.cols - 1));
        const bestR = Math.round(((porkchop.bestTofDays - porkchop.minTofDays) / Math.max(1, porkchop.maxTofDays - porkchop.minTofDays)) * (porkchop.rows - 1));
        pg.strokeStyle = "#f5f3ec"; pg.lineWidth = 1.5;
        pg.strokeRect(bestC * cw + 1, (porkchop.rows - 1 - bestR) * ch + 1, cw - 2, ch - 2);
      }
    }

    function drawTrajectPlot() {
      const c = document.getElementById("trj-canvas");
      if (!c) return;
      const w = c.width = c.clientWidth || 640, h = c.height = c.clientHeight || 480;
      const ctx = c.getContext("2d"), cx = w * 0.5, cy = h * 0.5;
      ctx.fillStyle = "#0a0c0d"; ctx.fillRect(0, 0, w, h);
      ctx.strokeStyle = "rgba(130,138,144,0.18)"; ctx.lineWidth = 1;
      ctx.beginPath();
      for (let gx = 28; gx < w; gx += 46) for (let gy = 28; gy < h; gy += 46) {
        ctx.moveTo(gx - 3, gy); ctx.lineTo(gx + 3, gy); ctx.moveTo(gx, gy - 3); ctx.lineTo(gx, gy + 3);
      }
      ctx.stroke();

      const pNow = computePerturbed();
      const maxR = Math.max(r1, r2, Number.isFinite(pNow.apoKm) ? Math.min(r2 * 1.8, pNow.apoKm) : r2 * 1.4);
      const scale = Math.min(w, h) * 0.39 / Math.max(1, maxR);
      const p1 = Math.max(18, r1 * scale), p2 = Math.max(34, r2 * scale);

      ctx.fillStyle = "#e8e6e0"; ctx.beginPath(); ctx.arc(cx, cy, 5.5, 0, Math.PI * 2); ctx.fill();
      ctx.strokeStyle = "#7c8185"; ctx.lineWidth = 1.1; ctx.beginPath(); ctx.arc(cx, cy, p1, 0, Math.PI * 2); ctx.stroke();
      ctx.strokeStyle = "#e8e6e0"; ctx.lineWidth = 1.1; ctx.beginPath(); ctx.arc(cx, cy, p2, 0, Math.PI * 2); ctx.stroke();

      if (isSlingshot) {
        const pMars = E.BODIES.Mars.orbit.a * scale;
        ctx.strokeStyle = "rgba(226,125,76,0.35)"; ctx.lineWidth = 1;
        ctx.beginPath(); ctx.arc(cx, cy, pMars, 0, Math.PI * 2); ctx.stroke();
        const mx = cx - pMars * 0.72, my = cy - pMars * 0.69;
        ctx.strokeStyle = "#e27d4c"; ctx.strokeRect(mx - 4, my - 4, 8, 8);
        ctx.fillStyle = "#e27d4c"; ctx.font = "10px monospace"; ctx.fillText("MARS FLYBY ASSIST", mx + 9, my + 3);
      }

      const orb = pNow.orb;
      const per = E.keplerPeriod(orb);
      const spanS = per > 0 ? per : Math.max(plan.tof * 1.5, 90 * E.DAY_S);
      ctx.save(); ctx.setLineDash([6, 5]); ctx.strokeStyle = "#e27d4c"; ctx.lineWidth = 1.7;
      ctx.beginPath();
      const segs = 110;
      const tmp = [0, 0, 0];
      for (let i = 0; i <= segs; i++) {
        const dt = per > 0 ? (i / segs) * spanS : ((i / segs) * spanS * 0.8);
        E.keplerPosInto(orb, ui.st.nowS + dt, tmp);
        const sx = cx + tmp[0] * scale;
        const sy = cy - (tmp[1] * Math.cos(0.28) - tmp[2] * 0.55) * scale;
        if (i === 0) ctx.moveTo(sx, sy); else ctx.lineTo(sx, sy);
      }
      ctx.stroke(); ctx.restore();

      ctx.fillStyle = "#e8e6e0"; ctx.font = "10px monospace";
      ctx.strokeStyle = "#e8e6e0"; ctx.strokeRect(cx + p1 - 4, cy - 4, 8, 8); ctx.fillText("NODE / DEPART", cx + p1 + 8, cy + 3);
      ctx.strokeStyle = "#e27d4c"; ctx.strokeRect(cx - p2 - 4, cy - 4, 8, 8); ctx.fillStyle = "#e27d4c"; ctx.fillText(isVisitor ? "INTERCEPT" : "TARGET", cx - p2 - 58, cy - 8);
    }

    function updateNodeMetrics() {
      const pNow = computePerturbed();
      document.getElementById("mn-pro-v").textContent = `${mn.pro >= 0 ? "+" : ""}${mn.pro} m/s`;
      document.getElementById("mn-nrm-v").textContent = `${mn.nrm >= 0 ? "+" : ""}${mn.nrm} m/s`;
      document.getElementById("mn-rad-v").textContent = `${mn.rad >= 0 ? "+" : ""}${mn.rad} m/s`;
      document.getElementById("kv-dv1").textContent = `${pNow.effDv1.toFixed(1)} m/s`;
      document.getElementById("kv-tot").textContent = `${pNow.effTotal.toFixed(1)} m/s`;
      document.getElementById("kv-pa").textContent = isLocal
        ? `${Math.round(pNow.periKm).toLocaleString()} / ${Number.isFinite(pNow.apoKm) ? Math.round(pNow.apoKm).toLocaleString() + " km" : "ESC"}`
        : `${(pNow.periKm / E.AU_KM).toFixed(2)} / ${Number.isFinite(pNow.apoKm) ? (pNow.apoKm / E.AU_KM).toFixed(2) + " AU" : "ESCAPE"}`;
      document.getElementById("kv-ei").textContent = `e=${pNow.orb.e.toFixed(3)} · i=${(pNow.orb.i * E.RAD2DEG).toFixed(1)}°`;
      if (prb) {
        const capOk = (prb.dv || 0) >= pNow.effTotal;
        const flyOk = (prb.dv || 0) >= pNow.effDv1;
        const fill = document.getElementById("trj-bar-fill");
        const txt = document.getElementById("trj-bar-txt");
        if (fill) { fill.style.width = `${Math.min(100, (prb.dv / Math.max(1, pNow.effTotal)) * 100)}%`; fill.className = "bar-fill " + (capOk ? "ok" : (flyOk ? "sig" : "crit")); }
        if (txt) txt.textContent = `${Math.round(prb.dv)} / ${Math.round(pNow.effTotal)} m/s`;
        const bCap = document.getElementById("trj-cap"); const bFly = document.getElementById("trj-fly");
        if (bCap) bCap.disabled = !capOk;
        if (bFly) bFly.disabled = !flyOk;
      }
      drawTrajectPlot();
    }

    document.getElementById("mn-pro").oninput = ev => { mn.pro = Number(ev.target.value); updateNodeMetrics(); };
    document.getElementById("mn-nrm").oninput = ev => { mn.nrm = Number(ev.target.value); updateNodeMetrics(); };
    document.getElementById("mn-rad").oninput = ev => { mn.rad = Number(ev.target.value); updateNodeMetrics(); };
    document.getElementById("mn-zero").onclick = () => { A.playClick(); mn.pro = 0; mn.nrm = 0; mn.rad = 0; renderTraject(ws); };

    const launchTr = (autoCapture) => {
      if (!prb) return;
      const pNow = computePerturbed();
      const need = autoCapture ? pNow.effTotal : pNow.effDv1;
      if (prb.dv < need) return setMsg(`Insufficient delta-v on ${prb.designation}: need ${Math.round(need)} m/s.`);
      const res = E.queueCommand(ui.st, prb.id, "TRANSFER", {
        destBody: destBodyActual, tof: plan.tof, dv1: pNow.effDv1, dv2: plan.dv2,
        autoCapture, useAerocapture: Boolean(autoCapture && ui.trajectAero),
        aeroPeriAltKm: ui.trajectAeroAlt, vInfArrKmS: plan.vInfArrKmS || 3.0,
        transferOrbit: plan.transferOrbit || null,
      });
      if (res.ok) { markMilestone("sendCmd"); A.playSignal(); }
      saveState();
      setMsg(res.msg);
      if (res.ok) { ui.app = "flight"; location.hash = "flight"; }
      renderAll();
    };
    if (prb) {
      document.getElementById("trj-cap").onclick = () => launchTr(true);
      document.getElementById("trj-fly").onclick = () => launchTr(false);
    }
    drawTrajectPlot();
  }

  // ---- APP 5: SPECTRA (Reflectance + 64-Sample Rotational Lightcurve + Optical/Radar Visibility) ----
  function renderSpectra(ws) {
    ws.className = "workspace split-wide";
    const obj = findObj(ui.selectedObjId) || ui.st.objects[0];
    const know = ui.st.knowledge[obj.id] || { level: 0 };
    const profs = D.spectra || [];
    const prof = profs[obj.id % Math.max(1, profs.length)] || { band: "SWIR 1.5um", signature_code: "SPEC-001", diagnostic: "Nominal reflectance band.", value_mult: 1.4 };
    const spin = P ? P.analyzeObjectSpin(obj) : { status: "NOMINAL", safeToDock: true };
    const visInfo = P ? P.evaluateObservationVisibility(ui.st, obj, ui.st.nowS) : { canObserve: true, mode: "OPTICAL", elongationDeg: 90, phaseDeg: 45, appMag: 14, radarSnrDb: 20 };

    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">SPECTRA // REFLECTANCE, LIGHTCURVE &amp; RADAR SNR</span><span class="meta">${E.visibleName(ui.st, obj)} · ${prof.band}</span></div>
        <div class="pane-body">
          <canvas class="plot-canvas" id="spc-canvas" style="height:190px;margin-bottom:10px;"></canvas>
          <div class="sec-label"><span>ROTATIONAL LIGHTCURVE (64-SAMPLE PHOTOMETRY)</span><span class="${spin.safeToDock ? "dim" : "sig"}">${spin.status}</span></div>
          <canvas class="plot-canvas" id="lc-canvas" style="height:82px;margin-bottom:10px;"></canvas>
          <div class="kv-list" style="margin-bottom:10px;">
            <div class="kv-row"><span class="k">Visibility / Sensor</span><span class="v ${visInfo.canObserve ? "ok" : "sig"}">${visInfo.mode} (Elong ${visInfo.elongationDeg.toFixed(0)}° · Phase ${visInfo.phaseDeg.toFixed(0)}°)</span></div>
            <div class="kv-row"><span class="k">Apparent Mag / Radar SNR</span><span class="v">V=${visInfo.appMag.toFixed(1)} · Radar ${visInfo.radarSnrDb.toFixed(1)} dB (1/R⁴)</span></div>
          </div>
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
            ${!spin.safeToDock ? `<button class="btn signal" id="sp-det">DETUMBLE TARGET</button>` : ""}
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
    const detBtn = document.getElementById("sp-det");
    if (detBtn) detBtn.onclick = () => doAction("detumble", obj.id);

    const c = document.getElementById("spc-canvas");
    const w = c.width = c.clientWidth || 700, h = c.height = 190;
    const ctx = c.getContext("2d");
    ctx.fillStyle = "#0a0c0d"; ctx.fillRect(0, 0, w, h);
    const bins = 64, bw = (w - 24) / bins;
    for (let b = 0; b < bins; b++) {
      let val = 20 + 12 * Math.sin(b * 0.25 + obj.id);
      let isPeak = false;
      if (know.level >= 4) {
        if (b === 18 || b === 19) { val += obj.assay.pt * 0.75; isPeak = true; }
        if (b === 34 || b === 35) { val += obj.assay.h2o * 1.5; isPeak = true; }
        if (b === 48 || b === 49) { val += obj.assay.fe * 1.4; isPeak = true; }
        if (obj.transponder && (b === 56 || b === 57)) { val += 115; isPeak = true; }
      } else val = 16 + ((b * 37 + obj.id * 13) % 40);
      const bh = Math.min(h - 32, Math.max(6, val));
      ctx.fillStyle = isPeak ? "#e27d4c" : (know.level >= 4 ? "#cfd1cd" : "#565b5f");
      ctx.fillRect(12 + b * bw, h - 20 - bh, Math.max(2, bw - 2), bh);
    }
    ctx.fillStyle = "#7c8185"; ctx.font = "10px monospace";
    ctx.fillText("0.4um UV           Pt-GROUP (0.9um)           H2O ICE (1.5um)           Fe-Ni (2.2um)           RF CARRIER", 14, h - 5);

    const lc = document.getElementById("lc-canvas");
    if (lc && P) {
      const lw = lc.width = lc.clientWidth || 700, lh = lc.height = 82;
      const lg = lc.getContext("2d");
      lg.fillStyle = "#0a0c0d"; lg.fillRect(0, 0, lw, lh);
      const curve = P.generateLightcurve(obj, 64);
      lg.strokeStyle = spin.safeToDock ? "#88b594" : "#e27d4c";
      lg.lineWidth = 1.6;
      lg.beginPath();
      for (let i = 0; i < curve.length; i++) {
        const x = 12 + (i / (curve.length - 1)) * (lw - 24);
        const y = lh - 12 - curve[i] * (lh - 24);
        if (i === 0) lg.moveTo(x, y); else lg.lineTo(x, y);
      }
      lg.stroke();
    }
  }

  // ---- APP 6: LAUNCH (Power Source, Heat Shield TPS, Rad Hardening, DSN Ops Relay Savings) ----
  function renderLaunch(ws) {
    ws.className = "workspace split-ref";
    const m = E.evalBlueprint(ui.st, ui.bp, ui.launchTarget);
    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">LAUNCH // VEHICLE ASSEMBLY BAY</span><span class="meta">FUNDS ${fmtMoney(ui.st.agency.funds)}</span></div>
        <div class="pane-body">
          <div class="sec-label"><span>1. BUS CHASSIS</span></div>
          <div class="toolbar" id="lb-bar"></div>
          <div class="sec-label" style="margin-top:8px;"><span>2. PROPULSION (TSIOLKOVSKY ISP &amp; THRUST)</span></div>
          <div class="toolbar" id="lp-bar"></div>
          <div class="sec-label" style="margin-top:8px;"><span>3. POWER SOURCE &amp; SURVIVABILITY (TPS / RAD SHIELD)</span></div>
          <div class="toolbar" id="lpw-bar"></div>
          <div class="toolbar" id="lsurv-bar" style="margin-top:4px;"></div>
          <div class="sec-label" style="margin-top:8px;"><span>4. PROPELLANT LOAD: ${ui.bp.propKg} kg</span></div>
          <div class="toolbar"><button class="btn sm" id="pm5">-500 kg</button><button class="btn sm" id="pm1">-100 kg</button><button class="btn sm" id="pp1">+100 kg</button><button class="btn sm" id="pp5">+500 kg</button></div>
          <div class="sec-label" style="margin-top:8px;"><span>5. INSTRUMENTS</span></div>
          <div class="toolbar" id="li-bar"></div>
          <div class="sec-label" style="margin-top:8px;"><span>6. LAUNCH VEHICLE &amp; TARGET ZONE (DSN OPS)</span></div>
          <div class="toolbar" id="ll-bar"></div>
          <div class="toolbar" id="ltgt-bar" style="margin-top:4px;"></div>
          <div class="sec-rule">
            <div class="bar-wrap"><div class="bar-fill ${m.fits ? "" : "crit"}" style="width:${Math.min(100, (m.wet / m.maxCap) * 100)}%"></div><div class="bar-txt"><span>WET MASS (DRY ${m.dry} kg)</span><span>${m.wet} / ${m.maxCap} kg</span></div></div>
            <div class="bar-wrap"><div class="bar-fill sig" style="width:${Math.min(100, (m.dv / 16000) * 100)}%"></div><div class="bar-txt"><span>TSIOLKOVSKY DELTA-V (Isp ${m.isp} s · ${m.thrustN >= 10 ? Math.round(m.thrustN) + " N" : m.thrustN.toFixed(2) + " N"})</span><span>${Math.round(m.dv)} m/s</span></div></div>
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-body">
          <div class="insp-header"><span class="obj-name">${ui.bp.name}</span><span class="obj-status ${m.fits ? "" : "crit"}">${m.fits ? "FAIRING OK" : "OVERWEIGHT"}</span></div>
          <div class="kv-list">
            <div class="kv-row"><span class="k">Capable range</span><span class="v">${m.dv > 9000 ? "Outer System" : (m.dv > 4500 ? "Mars / Belt" : "Earth / Luna")}</span></div>
            <div class="kv-row"><span class="k">Power @ 1 AU / Thrust</span><span class="v">${m.power1AuW} W (${ui.bp.powerSource || "Solar"}) · ${m.thrustN >= 10 ? Math.round(m.thrustN) + " N" : m.thrustN.toFixed(2) + " N"}</span></div>
            <div class="kv-row"><span class="k">TPS / Rad Shield</span><span class="v">${ui.bp.heatShieldKg || 0} kg · ${Math.round((ui.bp.radHardening || 0.25) * 100)}%</span></div>
            <div class="kv-row"><span class="k">Orbital shipyard</span><span class="v ${m.yard ? "ok" : "dim"}">${m.yard ? "ACTIVE (-50% ROCKET)" : "NONE (BUILD IN AGENCY)"}</span></div>
            <div class="kv-row"><span class="k">Hardware + Rocket</span><span class="v">${fmtMoney(m.hardwareCost)}</span></div>
            <div class="kv-row"><span class="k">DSN Ops Relay Savings</span><span class="v ok">-${fmtMoney(m.dsnSavings)} (-${m.relayPct}% via ${m.relayProv})</span></div>
            <div class="kv-row"><span class="k">Final mission cost</span><span class="v sig">${fmtMoney(m.finalCost)}</span></div>
          </div>
          <div class="dossier-box">Relays lower <b>DSN ground-ops &amp; tracking fees</b> (never rocket steel). Fit RTG/Fission for Jupiter/Saturn (Solar drops by 1/r²) and TPS Heat Shields for Mars/Titan aerocapture.</div>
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
    addGroup("lp-bar", [["Hydrazine", "HYDRAZINE 230s"], ["Biprop", "BIPROP 320s"], ["HallIon", "HALL ION 2800s"], ["NTR", "NTR 850s (CRYO)"]], ui.bp.prop, v => { ui.bp.prop = v; ui.bp.cryoTank = v === "NTR"; });
    addGroup("lpw-bar", [["Solar", "SOLAR (1/r²)"], ["RTG", "RTG NUCLEAR"], ["Fission", "FISSION 9.5kW"]], ui.bp.powerSource || "Solar", v => ui.bp.powerSource = v);
    addGroup("lsurv-bar", [[0, "TPS 0kg"], [180, "TPS 180kg"], [350, "TPS 350kg"], [600, "TPS 600kg"]], ui.bp.heatShieldKg || 0, v => ui.bp.heatShieldKg = v);
    const radBar = document.getElementById("lsurv-bar");
    for (const [rv, rl] of [[0.25, "RAD 25%"], [0.55, "RAD 55%"], [0.85, "RAD 85%"]]) {
      const b = document.createElement("button");
      b.className = "btn sm" + (Math.abs((ui.bp.radHardening || 0.25) - rv) < 0.05 ? " on" : "");
      b.textContent = rl;
      b.onclick = () => { ui.bp.radHardening = rv; renderLaunch(ws); };
      radBar.appendChild(b);
    }
    addGroup("ll-bar", [["Small", "SMALL LEO (1.2t)"], ["Medium", "MEDIUM GTO (5.5t)"], ["Heavy", "HEAVY INTERPLAN (18t)"]], ui.bp.launcher, v => ui.bp.launcher = v);
    addGroup("ltgt-bar", [["Earth", "OPS: EARTH"], ["Moon", "OPS: LUNA"], ["Mars", "OPS: MARS"], ["Jupiter", "OPS: JUPITER"], ["Saturn", "OPS: SATURN"]], ui.launchTarget, v => ui.launchTarget = v);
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
        prop: ui.bp.prop, powerSource: ui.bp.powerSource || "Solar",
        propKg: ui.bp.propKg, propCapKg: Math.max(ui.bp.propKg, 2400),
        heatShieldKg: ui.bp.heatShieldKg || 0, radHardening: ui.bp.radHardening || 0.25,
        radDoseKrad: 0, radFault: false, inSafeMode: false, cryoTank: ui.bp.prop === "NTR",
        batteryWh: ui.bp.bus === "StationCore" ? 24000 : 1400, batteryCapWh: ui.bp.bus === "StationCore" ? 24000 : 1400,
        spinPeriodS: 0, isTumbling: false,
        autonomy: P ? P.defaultAutonomy() : null,
        modules: { hab: 1, fuel: 1, solar: 1, comms: 1, refinery: 0, shipyard: 0, lab: 0, supply: 100, depotKg: 4000, iceStockKg: 0, oreStockKg: 0 },
        transponder: `0RB1T-${id}`, dv: m.dv, alive: true,
      });
      ui.st.knowledge[id] = { level: 4, sigma: 0.02, alongSigmaKm: 0.02, crossSigmaKm: 0.01, obsCnt: 1, cat: true, lastObs: ui.st.nowS };
      ui.selectedProbeId = id; ui.selectedObjId = id;
      A.playSignal();
      if (ui.mp.connected) {
        mpPostAction({
          action: isRel ? "deploy_relay" : "sync_craft",
          request_key: `launch-${ui.st.agency.id}-${id}`,
          sync_key: `${ui.st.agency.id}:${name}`,
          designation: name, kind: ui.bp.bus === "StationCore" ? "STN" : "PRB",
          parent: "Earth", a_km: 6820, e: 0.002, i_rad: 28.5 * E.DEG2RAD,
          lan_rad: 0.3, argp_rad: 0, m0_rad: 0, orbit_epoch_s: Math.round(ui.st.nowS),
          is_relay: isRel ? 1 : 0, relay_disc: isRel ? 24 : 0, dv_ms: m.dv,
        });
      }
      saveState();
      setMsg(`Deployed ${name} into Earth LEO (Δv ${Math.round(m.dv)} m/s, ${ui.bp.powerSource || "Solar"}, paid ${fmtMoney(m.finalCost)}).`);
      focusSelectedInTrack(id);
    };
  }

  // ---- APP 7: NETWORK (Rotating Ground Stations, RF Route Inspector, Lagrange Relays & Live Multiplayer) ----
  function renderNetwork(ws) {
    ws.className = "workspace split-even";
    const eP = E.bodyHelio("Earth", ui.st.nowS).p;
    const rel = E.bestRelayDiscount(ui.st, "Jupiter");
    const selObj = findObj(ui.selectedObjId) || ui.st.objects[0];
    const rt = P && selObj ? P.findBestCommRoute(ui.st, selObj, ui.st.nowS) : null;
    const relays = ui.st.objects
      .filter(o => o.alive && o.isRelay)
      .sort((a, b) => {
        const score = r => (r.lagrangePoint ? 250 : 0) + (r.remoteSyncKey ? 200 : 0) + (r.owner === ui.st.agency.id ? 100 : 0) + (r.relayDisc || 0);
        return score(b) - score(a);
      });
    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">NETWORK // RF ROUTING &amp; GROUND STATIONS</span><span class="meta">c = 299,792 km/s</span></div>
        <div class="pane-body">
          <div class="dossier-box" style="margin-top:0;border-color:${ui.mp.connected ? "var(--ok)" : "var(--rule)"};">
            <div class="sec-label" style="margin-bottom:6px;">
              <span>SHARED UNIVERSE UPLINK (LIVE 1:1 MULTIPLAYER)</span>
              <span class="${ui.mp.connected ? "ok" : "dim"}" id="mp-status-lbl">${ui.mp.status}</span>
            </div>
            <div class="toolbar" style="margin-bottom:6px;">
              <input class="search" id="mp-callsign" value="${ui.mp.callsign}" placeholder="Agency Callsign (e.g. POS-ALPHA)" style="min-width:110px;max-width:160px;">
              <input class="search" id="mp-url" value="${ui.mp.url}" placeholder="Server URL (http://127.0.0.1:8080 or https://api.0rb1t.mr-y.dev)">
            </div>
            <div class="toolbar" style="margin-bottom:4px;">
              <button class="btn sm ${ui.mp.connected ? "" : "on"}" id="mp-connect">${ui.mp.connected ? "RECONNECT" : "CONNECT UPLINK"}</button>
              <button class="btn sm" id="mp-sync" ${ui.mp.connected ? "" : "disabled"}>SYNC NOW</button>
              <button class="btn sm" id="mp-disc" ${ui.mp.connected ? "" : "disabled"}>DISCONNECT (SOLO)</button>
            </div>
            <div class="dim" style="font-size:10px;">Connecting locks the shared clock to strict <b>1:1 live real-time</b>. Disconnect to return to Solo Sandbox time-warp.</div>
            ${ui.mp.agencies.length > 0 ? `<div style="margin-top:6px;font-size:11px;"><b>LIVE AGENCIES:</b> ${ui.mp.agencies.map(a => `${a.agency_id} (${fmtMoney(a.funds_usd || 0)})`).join(" · ")}</div>` : ""}
          </div>
          ${rt ? `
            <div class="dossier-box" style="border-color:${rt.ok ? "var(--ok)" : "var(--signal)"};">
              <div class="sec-label" style="margin-bottom:4px;"><span>LIVE RF ROUTE INSPECTOR (${E.visibleName(ui.st, selObj)})</span><span class="${rt.ok ? "ok" : "sig"}">${rt.ok ? "LINK UP" : "BLACKOUT"}</span></div>
              <div><b>Path:</b> ${rt.label} (${rt.reason})</div>
              <div><b>Light-Time:</b> Route ${rt.totalLightTimeS < 120 ? rt.totalLightTimeS.toFixed(2) + "s" : (rt.totalLightTimeS / 60).toFixed(2) + "m"} ≥ Direct ${rt.directLightTimeS < 120 ? rt.directLightTimeS.toFixed(2) + "s" : (rt.directLightTimeS / 60).toFixed(2) + "m"} (relays NEVER beat c)</div>
              <div><b>Data Rate:</b> ${rt.dataRateKbps >= 1000 ? (rt.dataRateKbps / 1000).toFixed(2) + " Mbps" : rt.dataRateKbps.toFixed(1) + " kbps"} · Elev ${rt.elevationDeg.toFixed(1)}°${rt.tollUsd > 0 ? ` · Toll $${rt.tollUsd}` : ""}</div>
              <div class="toolbar" style="margin-top:6px;"><button class="btn sm" id="net-triang">COOP TRIANGULATE TARGET</button></div>
            </div>` : ""}
          ${ui.st.agency.groundStations.map(g => `<div class="ev-row"><div class="h">${g.name}</div><div class="d">Lat ${(g.lat != null ? g.lat : 35.4).toFixed(1)}° · Lon ${g.lon}° · Dish ${g.dishM}m · Rotating GMST Horizon</div></div>`).join("")}
          <div class="sec-rule">
            <div class="sec-label"><span>LIVE ONE-WAY LIGHT-TIME FROM EARTH</span></div>
            ${["Moon", "Venus", "Mars", "Ceres", "Jupiter", "Saturn", "Uranus", "Neptune"].map(bid => {
              const bp = E.bodyHelio(bid, ui.st.nowS).p, dist = E.vDist(eP, bp), lt = dist / E.C_KM_S;
              return `<div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100, (lt / 16000) * 100)}%"></div><div class="bar-txt"><span>${E.BODIES[bid].name.toUpperCase()} (${(dist / E.AU_KM).toFixed(2)} AU)</span><span>${lt < 120 ? lt.toFixed(1) + " s" : (lt / 60).toFixed(1) + " min"}</span></div></div>`;
            }).join("")}
          </div>
          <div class="sec-rule">
            <div class="kv-row" style="margin-bottom:6px;"><span class="k">70m Deep Space Dishes</span><span class="v ok">${ui.st.agency.deepDishes || 0} (+${(ui.st.agency.deepDishes || 0) * 25}% science)</span></div>
            <div class="kv-row" style="margin-bottom:10px;"><span class="k">Best Jupiter DSN ops relay savings</span><span class="v ok">${rel.pct}% (${rel.provider})</span></div>
            <div style="display:flex;flex-direction:column;gap:6px;">
              <button class="btn cta" id="net-dish" ${ui.st.agency.funds >= 18000000 ? "" : "disabled"}>BUILD 70m DSN DISH ($18M · +25% SCIENCE)</button>
              <button class="btn" id="net-deploy" style="width:100%;">SIMULATE PARTNER JUPITER RELAY (38% DSN OPS)</button>
            </div>
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-head"><span class="title">RELAY &amp; LAGRANGE BRIDGE DIRECTORY</span><span class="meta">${relays.length} ONLINE</span></div>
        <div class="pane-body"><div class="table-scroll">
          <table class="tbl"><thead><tr><th>RELAY</th><th>OWNER</th><th>ZONE / L-PT</th><th>DSN OPS</th></tr></thead>
          <tbody>${relays.slice(0, 34).map(r => `<tr><td>${r.designation}</td><td class="${r.remoteSyncKey || r.lagrangePoint ? "ok" : "dim"}">${r.owner}${r.remoteSyncKey ? " [LIVE]" : ""}</td><td>${r.lagrangePoint ? `<span class="ok">${r.lagrangePoint}</span>` : E.BODIES[r.orbit.parent].name}</td><td class="ok">${r.relayDisc}%</td></tr>`).join("")}</tbody></table>
        </div></div>
      </aside>`;

    const nTri = document.getElementById("net-triang");
    if (nTri && selObj) nTri.onclick = () => doAction("triangulate", selObj.id);
    document.getElementById("mp-connect").onclick = async () => {
      const cs = (document.getElementById("mp-callsign").value || "POS-ALPHA").trim().toUpperCase().slice(0, 24);
      const urlVal = (document.getElementById("mp-url").value || "").trim();
      if (!urlVal) return setMsg("Enter a shared universe server URL (e.g. http://127.0.0.1:8080) or stay in solo offline mode.");
      if (cs && cs !== ui.st.agency.id) {
        const old = ui.st.agency.id;
        ui.st.agency.id = cs;
        for (const o of ui.st.objects) if (o.owner === old) o.owner = cs;
      }
      ui.mp.callsign = ui.st.agency.id;
      ui.mp.url = urlVal;
      ui.mp.connected = true;
      ui.st.clockPolicy = "MULTIPLAYER_REALTIME";
      ui.timeRate = 1;
      ui.mp.status = "CONNECTING...";
      saveMpConfig(); saveState(); updateChrome(true);
      renderNetwork(ws);
      const ok = await mpSyncNow(true);
      if (ok) { A.playSignal(); setMsg(`Shared universe uplink active — locked to 1:1 live clock (${ui.mp.agencies.length} agencies).`); }
      else { setMsg("Server unreachable — continuing in solo fallback."); }
      renderNetwork(ws);
    };
    document.getElementById("mp-sync").onclick = async () => {
      const ok = await mpSyncNow(true);
      if (ok) { A.playSignal(); setMsg(`Synced fleet & remote tracks (${ui.mp.agencies.length} live agencies).`); }
      else setMsg("Sync failed — solo fallback active.");
    };
    document.getElementById("mp-disc").onclick = () => {
      A.playClick();
      ui.mp.connected = false;
      ui.st.clockPolicy = "SOLO_SANDBOX";
      ui.mp.status = "SOLO OFFLINE";
      ui.mp.agencies = [];
      saveMpConfig(); saveState(); updateChrome(true);
      setMsg("Disconnected from shared universe server (Solo Sandbox clock unlocked).");
      renderNetwork(ws);
    };
    document.getElementById("net-dish").onclick = () => {
      if (ui.st.agency.funds < 18000000) return setMsg("Need $18.0M to commission a 70m DSN dish.");
      ui.st.agency.funds -= 18000000;
      ui.st.agency.deepDishes = (ui.st.agency.deepDishes || 0) + 1;
      ui.st.agency.dailyBurn = (ui.st.agency.dailyBurn || 45000) + 25000;
      const n = ui.st.agency.deepDishes;
      const lon = -116.8 + n * 120;
      const lat = n % 2 === 1 ? -35.4 : 40.4;
      ui.st.agency.groundStations.push({ name: `DSN-70M Station #${n}`, lat, lon: Math.round(((lon + 180) % 360) - 180), dishM: 70, rangeKm: 500000000 });
      E.pushEvent(ui.st, ui.st.nowS, "STATION", 0, `Commissioned 70m DSN Dish #${n} (-$18M)`, `Deep-space aperture online (Lat ${lat}°): +${n * 25}% science payout & wider triangulation baseline.`);
      saveState(); setMsg(`Commissioned 70m DSN Dish #${n} (+25% science payout & triangulation baseline).`); renderAll();
    };
    document.getElementById("net-deploy").onclick = () => {
      const id = ui.st.nextId++;
      ui.st.objects.push({
        id, designation: `COOP-JOVE-REL-${id}`, unid: `UNID-${id}`, kind: "PRB", trueKind: "PRB",
        orbit: { parent: "Jupiter", a: 920000, e: 0.01, i: 0.03, lan: 0, argp: 0, m0: 0, epoch: ui.st.nowS },
        mass: 1850, radiusM: 6, spectral: "A-Type (Al-Ti Spacecraft Alloy)", assay: { pt: 0, fe: 20, h2o: 0, ree: 10, salvage: 0 },
        health: 100, owner: "COOP-PARTNER", isRelay: true, relayDisc: 38, relayRange: 1.2e9, transponder: `PUB-REL-${id}`, dv: 1200, alive: true,
        powerSource: "RTG", radHardening: 0.8,
      });
      E.pushEvent(ui.st, ui.st.nowS, "RELAY", id, `COOP-PARTNER deployed COOP-JOVE-REL-${id} (38% DSN ops savings)`, "Public deep-space relay online around Jupiter.");
      saveState();
      setMsg("Partner agency deployed a Jupiter relay — Jupiter DSN ground-ops fees dropped 38%.");
      renderAll();
    };
  }

  // ---- APP 8: AGENCY ----
  function renderAgency(ws) {
    ws.className = "workspace split-flt";
    const stns = ui.st.objects.filter(o => o.alive && o.kind === "STN");
    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">AGENCY // TREASURY &amp; ISRU</span><span class="meta">${ui.st.agency.id}</span></div>
        <div class="pane-body">
          <div class="insp-header"><span class="obj-name">${ui.st.agency.name}</span></div>
          <div class="kv-list">
            <div class="kv-row"><span class="k">Treasury</span><span class="v ok">${fmtMoney(ui.st.agency.funds)}</span></div>
            <div class="kv-row"><span class="k">Base burn</span><span class="v sig">-${fmtMoney(ui.st.agency.dailyBurn)}/d</span></div>
            <div class="kv-row"><span class="k">Passive / Relay tolls</span><span class="v ok">+${fmtMoney(ui.st.agency.passiveRevenue || 0)} (${fmtMoney(ui.st.agency.relayTollRev || 0)} tolls)</span></div>
            <div class="kv-row"><span class="k">ISRU Prop Produced</span><span class="v">${Math.round(ui.st.agency.isruPropKg || 0).toLocaleString()} kg</span></div>
            <div class="kv-row"><span class="k">Science / Ore</span><span class="v">${fmtMoney(ui.st.agency.scienceSold)} / ${fmtMoney(ui.st.agency.oreRevenue)}</span></div>
          </div>
          <div class="sec-rule">
            <div class="sec-label"><span>PERSONNEL ($250k HIRE)</span></div>
            <div id="staff-list"></div>
          </div>
          <div class="sec-rule">
            <div class="sec-label"><span>STATIONS, ISRU DEPOTS &amp; MEGASTRUCTURES</span><span class="dim">${stns.length}</span></div>
            ${stns.slice(0, 6).map(s => `<div class="kv-row" style="margin-bottom:4px;"><span class="k">${s.designation}</span><span class="v">${E.BODIES[s.orbit.parent].name} · Dep ${Math.round(s.modules?.depotKg || 0)}kg · Ice ${Math.round(s.modules?.iceStockKg || 0)}kg · R:${s.modules.refinery} Y:${s.modules.shipyard || 0}</span></div>`).join("")}
            <div class="toolbar" style="margin-top:8px;">
              <button class="btn sm" id="ag-build-stn">LEO Station ($2M)</button>
              <button class="btn sm" id="ag-exp-stn">Refinery (+ISRU)</button>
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
        powerSource: "Solar", batteryWh: 24000, batteryCapWh: 24000, spinPeriodS: 0, isTumbling: false,
        modules: { hab: 1, fuel: 1, solar: 1, comms: 1, refinery: 0, shipyard: 0, lab: 0, supply: 100, depotKg: 6000, iceStockKg: 4000, oreStockKg: 0 },
        transponder: `STN-${id}`, alive: true,
      });
      E.pushEvent(ui.st, ui.st.nowS, "STATION", id, `Station constructed: STN-0RB1T-${id}`, "Core Hab + Solar + Comms + 6t ISRU Depot online in Earth LEO.");
      saveState(); setMsg(`Constructed station STN-0RB1T-${id}.`); renderAll();
    };
    document.getElementById("ag-exp-stn").onclick = () => {
      const mine = ui.st.objects.find(o => o.alive && o.kind === "STN" && o.owner === ui.st.agency.id);
      if (!mine) return setMsg("No owned station to expand.");
      mine.modules.refinery += 1; mine.modules.supply = 100;
      mine.modules.iceStockKg = (mine.modules.iceStockKg || 0) + 4000;
      saveState();
      setMsg(`Installed ISRU Refinery #${mine.modules.refinery} on ${mine.designation} (+$65k/day + propellant electrolysis).`); renderAll();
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
      const tierTag = P ? P.missionTierLabel(c.tier || 1) : "T1 LEO";
      d.innerHTML = `<div class="h">#${c.id} [${tierTag}] ${c.title} <span class="dim">· ${c.client}</span></div><div style="margin:4px 0;color:var(--ink-mid);">${c.brief}</div><div style="display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;"><span class="${ready ? "ok" : "dim"}">PAYOUT ${fmtMoney(c.reward)} · TARGET #${c.targetId} · ${statusLbl}</span><button class="btn sm ${ready ? "on" : ""}">${btnLbl}</button></div>`;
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
          markMilestone("claimContract"); A.playSignal();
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
              ? `<div class="dim">No matching events logged yet. Click Step forward ▸ (+12h) or +90d ▸▸ below to observe collisions, storms, aerocaptures, gravity encounters, and arrivals.</div>`
              : evs.map(ev =>
                `<div class="ev-row" ${ev.objId ? `style="cursor:pointer;" data-focus="${ev.objId}"` : ""}><div class="h ${ev.kind === "COLLISION" || ev.kind === "RAD" ? "crit" : (ev.kind === "GRAVITY" || ev.kind === "INTERSTELLAR" || ev.kind === "STORM" || ev.kind === "AERO" || ev.kind === "MISSED" || ev.kind === "DEFENSE" ? "sig" : "")}">EV#${String(ev.seq).padStart(3, "0")} · T+${Math.floor((ev.occurredS - ui.st.epoch) / 86400)}d · [${ev.kind}] ${ev.headline}${ev.objId ? ` <span class="dim">[3D ▸]</span>` : ""}</div><div class="d">${ev.detail}</div></div>`
              ).join("")}
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-head"><span class="title">RIVAL AGENCIES</span><span class="meta">${rivals.length}</span></div>
        <div class="pane-body">${rivals.map(r => `<div class="ev-row"><div class="h">${r.callsign} · <span class="dim">${r.full_name}</span></div><div class="d">${r.specialty} · ${r.relay_policy}</div></div>`).join("")}</div>
      </aside>`;

    const fbar = document.getElementById("arc-filters");
    for (const k of ["ALL", "COLLISION", "STORM", "AERO", "RAD", "MISSED", "DEFENSE", "TRIANG", "GRAVITY", "ARRIVAL", "INTERSTELLAR", "SHUTTLE", "DISCOVERY", "CONTRACT", "FINANCE", "SIGNAL", "RELAY"]) {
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
          E.hydratePhysicsState(parsed);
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

  // Bottom tape-deck controls (enforcing strict 1:1 Multiplayer Clock Policy vs Solo Sandbox!)
  const clkBtn = document.getElementById("btn-clock-policy");
  if (clkBtn) {
    clkBtn.onclick = () => {
      if (ui.mp.connected) {
        setMsg("Connected to live shared server: clock is locked to 1:1 LIVE MULTIPLAYER. Disconnect in NETWORK for Solo Sandbox.");
        return;
      }
      ui.st.clockPolicy = ui.st.clockPolicy === "MULTIPLAYER_REALTIME" ? "SOLO_SANDBOX" : "MULTIPLAYER_REALTIME";
      if (ui.st.clockPolicy === "MULTIPLAYER_REALTIME") ui.timeRate = 1;
      saveState(); updateChrome(true);
      setMsg(ui.st.clockPolicy === "MULTIPLAYER_REALTIME"
        ? "Strict 1:1 Live Multiplayer clock lock active (warp/step/scrub disabled)."
        : "Solo Sandbox clock unlocked (warp & step controls active).");
    };
  }
  for (const [id, rate] of [["spd-0", 0], ["spd-1", 1], ["spd-60", 60], ["spd-1k", 1000], ["spd-10k", 10000]]) {
    document.getElementById(id).onclick = () => {
      if (P) {
        const chk = P.validateClockStep(ui.st, 0, rate, false);
        if (!chk.ok) { setMsg(chk.reason); updateChrome(true); return; }
      }
      ui.timeRate = rate;
      updateChrome();
      setMsg(rate === 0 ? "Tape playback paused." : `Real-time orbital propagation at ${rate}x.`);
    };
  }
  function stepWithPolicy(dtS, msgFn) {
    if (P) {
      const chk = P.validateClockStep(ui.st, dtS, 1, false);
      if (!chk.ok) { setMsg(chk.reason); updateChrome(true); return; }
    }
    E.advanceUniverse(ui.st, ui.st.nowS + dtS);
    saveState();
    setMsg(msgFn());
    renderAll();
  }
  document.getElementById("btn-step-1h").onclick = () => stepWithPolicy(3600, () => "Stepped forward +1 hour.");
  document.getElementById("btn-step-12h").onclick = () => stepWithPolicy(12 * 3600, () => `Stepped forward +12 hours (${ui.st.events.length} station log entries).`);
  document.getElementById("btn-step-90d").onclick = () => stepWithPolicy(90 * 86400, () => `Stepped forward +90 days. Active tracks: ${ui.st.objects.filter(o => o.alive).length}.`);
  document.getElementById("btn-reset").onclick = () => {
    localStorage.removeItem(SAVE_KEY);
    ui.st = E.seedState(2026, 365);
    if (ui.mp.connected) ui.st.clockPolicy = "MULTIPLAYER_REALTIME";
    const w0 = ui.st.objects.find(o => o.designation === "WREN-01") || ui.st.objects[0];
    ui.selectedObjId = w0.id; ui.selectedProbeId = w0.id;
    V3.setPreset(ui.cam, "Earth_LEO");
    saveStateNow(); setMsg(`Fresh Solar System seeded & warmed +365d (${ui.st.objects.filter(o => o.alive).length} active tracks, ${ui.st.events.length} historical log entries).`); renderAll();
  };

  // Interactive scrubbing on the bottom tape timeline
  const tl = document.getElementById("timeline-track");
  let scrubbing = false;
  function scrubAt(ev) {
    if (P) {
      const chk = P.validateClockStep(ui.st, 0, 1, true);
      if (!chk.ok) { setMsg(chk.reason); scrubbing = false; return; }
    }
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
    A.playTapeTick();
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
  let lastPhysAdvanceS = ui.st.nowS;
  function animFrame(nowMs) {
    requestAnimationFrame(animFrame);
    if (document.hidden) return;
    const dt = Math.min(0.1, Math.max(0, (nowMs - lastMs) / 1000));
    lastMs = nowMs;

    if (ui.timeRate > 0) {
      const nextS = ui.st.nowS + dt * ui.timeRate;
      if (lastPhysAdvanceS > nextS) lastPhysAdvanceS = nextS;
      let shouldAdvance = (nextS - lastPhysAdvanceS) >= 900; // Tick full 20-module physics every 15 sim mins during live warp!
      if (!shouldAdvance && ui.st.cmdQueue && ui.st.cmdQueue.length > 0) {
        for (const cmd of ui.st.cmdQueue) {
          if (!cmd.executed && nextS >= cmd.deliverAtS) { shouldAdvance = true; break; }
        }
      }
      if (!shouldAdvance && ui.st.transfers && ui.st.transfers.length > 0) {
        for (const tr of ui.st.transfers) {
          if (!tr.completed && nextS >= tr.arriveS) { shouldAdvance = true; break; }
        }
      }
      if (shouldAdvance) {
        ui.st.nowS = lastPhysAdvanceS;
        E.advanceUniverse(ui.st, nextS);
        lastPhysAdvanceS = ui.st.nowS;
        if (ui.app === "flight" || ui.app === "archive") renderAll();
      } else {
        ui.st.nowS = nextS;
      }
    } else {
      lastPhysAdvanceS = ui.st.nowS;
    }

    if (nowMs - lastChromeTick >= 160) {
      lastChromeTick = nowMs;
      updateChrome(false);
    }

    if (ui.app === "track") {
      V3.stepCamera(ui.cam, dt);
      const c = document.getElementById("track-canvas");
      let frameInfo = null;
      if (c) frameInfo = V3.renderViewport3D(c, ui.st, ui.cam, ui.selectedObjId);

      // Update gentle ambient audio hum when zoomed close onto a target
      const isClose = !!(ui.cam.focusObjId != null && ui.cam.distKm < 260);
      const focO = isClose ? findObj(ui.cam.focusObjId) : null;
      A.updateAmbient(isClose, !!(focO && (focO.kind === "DER" || focO.kind === "UNID")));

      if (nowMs - lastInspTick > 450) {
        lastInspTick = nowMs;
        const obj = findObj(ui.selectedObjId);
        if (obj) {
          const kv = document.querySelectorAll("#track-inspector .kv-row .v");
          if (kv.length >= 6) {
            const par = E.BODIES[obj.orbit.parent];
            const oRel = E.keplerToState(obj.orbit, ui.st.nowS);
            const eP = E.bodyHelio("Earth", ui.st.nowS).p;
            const oHPos = P ? P.resolveObjectHelio(obj, ui.st.nowS) : E.objHelio(obj.orbit, ui.st.nowS).p;
            const altKm = Math.max(0, E.vLen(oRel.p) - par.r);
            const directLt = E.vDist(eP, oHPos) / E.C_KM_S;
            const elLink = (frameInfo && frameInfo.selTelemetry) || V3.computeEclipseAndLink(ui.st, obj, ui.st.nowS);
            const routeLt = (elLink && elLink.route) ? elLink.route.totalLightTimeS : directLt;
            kv[1].textContent = altKm >= 1e6 ? `${(altKm / E.AU_KM).toFixed(3)} AU` : `${altKm.toFixed(1)} km`;
            kv[2].textContent = `${E.vLen(oRel.v).toFixed(2)} km/s`;
            kv[3].textContent = routeLt < 120 ? `${routeLt.toFixed(1)} s` : `${(routeLt / 60).toFixed(2)} min`;
            const sunEl = document.getElementById("insp-sun");
            const lnkEl = document.getElementById("insp-link");
            if (sunEl) { sunEl.textContent = elLink.sunLabel; sunEl.className = "v" + (elLink.inEclipse ? " sig" : ""); }
            if (lnkEl) { lnkEl.textContent = elLink.linkLabel; lnkEl.className = "v" + (elLink.linkOk ? (elLink.viaRelay ? " ok" : "") : " sig"); }
          }
        }
      }
    } else {
      A.updateAmbient(false, false);
    }

    // Play muted archival chime if a new critical emergent event was just logged
    if ((ui.st.nextEventSeq || 0) > ui.lastEventSeqSeen) {
      const fresh = ui.st.events.filter(e => e.seq > ui.lastEventSeqSeen);
      ui.lastEventSeqSeen = ui.st.nextEventSeq || 0;
      if (fresh.some(e => e.kind === "COLLISION" || e.kind === "GRAVITY" || e.kind === "INTERSTELLAR")) {
        A.playAlert();
      }
    }
  }

  // First-visit skippable archival Shift-B Handover boot overlay (auto-dismisses cleanly in 1.6s)
  (function maybeShowHandover() {
    try {
      if (localStorage.getItem(ONBOARD_KEY) === "1") return;
      localStorage.setItem(ONBOARD_KEY, "1");
    } catch (_) { return; }
    const ov = document.createElement("div");
    ov.className = "handover-banner";
    ov.innerHTML = `
      <div class="handover-card">
        <div class="hk">0RB1T DEEP SPACE NETWORK // RESTRICTED WORKSTATION</div>
        <div class="ht">SHIFT B HANDOVER — STN 01</div>
        <div class="hl">
          Ephemeris lock active across 1,540+ Solar System bodies.<br>
          Real-time orbital propagation continues while offline.<br>
          Drag 3D to orbit · Double-tap any dot to follow · Toggle Audio in top-right HUD.
        </div>
        <button class="btn cta" id="handover-enter">ENTER WORKSTATION</button>
      </div>`;
    document.body.appendChild(ov);
    let closed = false;
    const close = () => {
      if (closed) return;
      closed = true;
      ov.classList.add("hidden");
      setTimeout(() => { if (ov.parentNode) ov.parentNode.removeChild(ov); }, 280);
    };
    ov.onclick = close;
    const btn = ov.querySelector("#handover-enter");
    if (btn) btn.onclick = ev => { ev.stopPropagation(); close(); };
    setTimeout(close, 1600);
  })();

  // Periodic background multiplayer sync (ONLY runs when user explicitly connected a shared server!)
  if (ui.mp.connected && mpBaseUrl()) {
    mpSyncNow(true);
  }
  setInterval(() => {
    if (!document.hidden && ui.mp.connected && mpBaseUrl()) {
      mpSyncNow(false);
    }
  }, 10000);

  saveStateNow();
  renderAll();
  requestAnimationFrame(animFrame);
})();
