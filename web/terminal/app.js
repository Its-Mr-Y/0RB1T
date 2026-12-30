// 0RB1T v2 (0RB1T.MR-Y.DEV) -- Accessible Monochrome Archival Aerospace Workstation UI
(function () {
  "use strict";
  const E = window.OrbitEngine;
  const P = window.OrbitPhysics || null;
  const RS = window.OrbitRealSky || null;
  const V3 = window.OrbitViewport3D;
  const A = window.OrbitAudio || {
    isOn: () => false, setEnabled: () => false, toggle: () => false, playClick: () => {},
    playLock: () => {}, playSignal: () => {}, playAlert: () => {},
    playTapeTick: () => {}, updateAmbient: () => {},
  };
  const Acct = window.OrbitAccount || null;
  const Orbi = window.OrbitCompanion || null;
  const Theme = window.OrbitTheme || null;
  const D = window.ORBIT_DOSSIERS || {};
  const SAVE_KEY = "0rb1t_workstation_save_v2";
  const ONBOARD_KEY = "0rb1t_onboarded_v2";
  const WATCHLIST_KEY = "0rb1t_watchlist_v2";
  const SURFACE_KEY = "0rb1t_surface_v2";
  const MP_KEY = "0rb1t_multiplayer_cfg_v1";

  const ALL_APPS = [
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

  const OPS_TABS = [
    { id: "flight",  label: "FLEET & OPS",   hint: "Owned probes, autonomy & mining shuttles" },
    { id: "traject", label: "TRANSFERS",     hint: "Orbital transfers, slingshots & intercepts" },
    { id: "launch",  label: "LAUNCH BAY",    hint: "Build & launch new spacecraft" },
    { id: "network", label: "RELAY NETWORK", hint: "Ground dishes, light-time & multiplayer" },
  ];

  const REC_TABS = [
    { id: "catlog",  label: "CATALOG",       hint: "Search all 1,540+ Solar System tracks" },
    { id: "spectra", label: "SPECTRA & SCI", hint: "Spectral assays & calibrated science sales" },
    { id: "archive", label: "ARCHIVE LOG",   hint: "Forensic event history, rivals & save backup" },
  ];

  // Tappable in-place glossary — preserves restricted-workstation voice while teaching on demand!
  const GLOSSARY = {
    UNID:        "Unidentified Object: an orbital track whose true class (asteroid, derelict, or satellite) is unknown until you run an Observe + Classify operation.",
    DER:         "Derelict Spacecraft: a dead, silent hull in orbit. Investigate its dossier or repurpose it into an active relay probe for your fleet.",
    PRB:         "Space Probe: an active spacecraft. Owned probes give $0 local operations within their planet's orbit (or within 0.45 AU in Solar orbit).",
    STN:         "Space Station: an orbital hub. Generates passive relay income and hosts solar-powered Ore Refineries & Orbital Shipyards.",
    COM:         "Comet: a volatile icy body on an elongated orbit. Collecting a coma sample yields high-value science.",
    AST:         "Asteroid: a rocky or metallic body. Metallic (M-type) asteroids rich in Platinum (Pt) pay far more to assay and mine.",
    DEB:         "Space Debris: fast-moving orbital shrapnel from breakups and collisions. Salvage it for alloy value and safer orbits.",
    SAT:         "Artificial Satellite: active or degraded spacecraft orbiting a planet or moon. Degraded satellites (<80% health) pay well to service.",
    LEO:         "Low Earth Orbit (~160–2,000 km altitude). Crowded shell where most satellites, debris, and your starter probe WREN-01 operate.",
    GEO:         "Geostationary Orbit (42,164 km radius). High Earth orbit ideal for long-range communication relays.",
    AU:          "Astronomical Unit (~149.6 million km): the average distance from Earth to the Sun. Main Belt asteroids sit around 2.1–3.3 AU.",
    dv:          "Delta-v (m/s): your spacecraft's total velocity-change budget from propellant. Harder planetary transfers require more delta-v.",
    Isp:         "Specific Impulse (seconds): propulsion fuel efficiency. Hall Ion drives (2,800s) deliver huge delta-v per kg of propellant.",
    Pt:          "Platinum-Group Metals (ppm): concentration in asteroid ore. Bodies above 100 ppm are prime targets for assays and automated mining shuttles.",
    SOI:         "Sphere of Influence: the region around a planet where its gravity dominates over the Sun's. Close flybys bend asteroid/comet orbits.",
    Sigma:       "Orbit Uncertainty (km): how tightly your ground stations know an object's position. Lower sigma means sharper tracking and higher knowledge level.",
    TCA:         "Time of Closest Approach: predicted moment two orbiting objects pass nearest each other. Below 1.5 km risks a Kessler breakup collision.",
    Hohmann:     "Hohmann Transfer: a fuel-efficient elliptical orbit connecting two circular orbits via a departure burn and a capture burn.",
    Tsiolkovsky: "Rocket Equation: delta-v = Isp × g0 × ln(wet mass / dry mass). Every extra kg of payload trims your spacecraft's reach.",
    LT:          "One-Way Light-Time: real delay for radio signals traveling at the speed of light (299,792 km/s). Earth-to-Jupiter takes 35–50 minutes.",
    Eclipse:     "Planetary Umbra Eclipse: target is inside its planet's shadow, cut off from direct sunlight.",
    Relay:       "Communications Relay: a satellite or station that bounces signals around planetary horizons and cuts deep-space DSN ops costs.",
    LVL:         "Knowledge Level (0–4): 0 Unknown → 1–2 Tracked → 3 Identified (reveals true designation) → 4 Assayed (unlocks full composition & one-time science sale).",
    J2:          "J2 Oblateness Precession: planetary equatorial bulge slowly rotates orbital planes over days, enabling Sun-Synchronous Orbits (SSO).",
    Lambert:     "Lambert 3D Transfer: real boundary-value orbital transfer solver that accounts for actual planetary alignment and launch windows (Porkchop).",
    Aerocapture: "Aerocapture: skimming a planet's upper atmosphere with a heat shield (TPS) to brake into orbit without burning capture propellant.",
    ISRU:        "In-Situ Resource Utilization: refining asteroid water ice into rocket propellant at orbital station depots for free fleet refueling.",
    Kp:          "Geomagnetic Storm Index (Kp 0–9): solar storms heat Earth's upper atmosphere, multiplying LEO drag and radiation risk.",
    MCC:         "Mid-Course Correction: small burn during interplanetary transit to cancel departure burn error and lock onto the arrival corridor.",
  };

  function gTerm(key, display) {
    return `<span class="gloss" role="button" tabindex="0" data-gloss="${key}">${display || key}</span>`;
  }

  function fmtMoney(n) {
    const sign = n < 0 ? "-" : "";
    const a = Math.abs(n);
    if (a >= 1e6) return `${sign}$${(a / 1e6).toFixed(2)}M`;
    if (a >= 1e3) return `${sign}$${(a / 1e3).toFixed(1)}k`;
    return `${sign}$${Math.round(a)}`;
  }

  function fmtDur(sec) {
    const s = Math.max(0, Math.round(sec));
    if (s < 90) return `${s}s`;
    if (s < 5400) return `${(s / 60).toFixed(1)}m`;
    if (s < 172800) return `${(s / 3600).toFixed(1)}h`;
    return `${(s / 86400).toFixed(1)}d`;
  }

  function fmtClock(elapsedS) {
    const neg = elapsedS < 0;
    const s = Math.abs(Math.floor(elapsedS));
    const days = Math.floor(s / 86400);
    const hrs = Math.floor((s % 86400) / 3600);
    const mins = Math.floor((s % 3600) / 60);
    const secs = s % 60;
    return `${neg ? "-" : ""}T+ ${String(days).padStart(2, "0")}d ${String(hrs).padStart(2, "0")}:${String(mins).padStart(2, "0")}:${String(secs).padStart(2, "0")}`;
  }

  function plainRoleSentence(st, obj) {
    const parName = E.BODIES[obj.orbit.parent]?.name || obj.orbit.parent;
    const know = st.knowledge[obj.id] || { level: 0 };
    if (obj.owner === st.agency.id) {
      if (obj.kind === "STN") {
        return `Your orbital station around ${parName} · Power ${obj.modules?.refinery || 0}/${obj.modules?.solar || 1} refineries · Supply ${Math.round(obj.modules?.supply ?? 100)}%.`;
      }
      if (obj.orbit.parent === "Sun") {
        return `Your deep-space probe in Solar orbit · gives $0 local ops to asteroids/comets within ${E.LOCAL_HELIO_REACH_AU} AU.`;
      }
      return `Your spacecraft orbiting ${parName} · provides $0 local dispatch for ${parName}-orbit operations.`;
    }
    if (obj.kind === "UNID" || know.level < 3) {
      return `Unidentified contact around ${parName} · observe and classify to reveal its true nature and dossier.`;
    }
    if (obj.kind === "SAT") {
      return obj.health < 80
        ? `Degraded commercial satellite (${Math.round(obj.health)}% health) around ${parName} · eligible for a paid servicing run.`
        : `Active commercial satellite (${obj.owner || "Commercial"}) orbiting ${parName}.`;
    }
    if (obj.kind === "AST") {
      return know.level >= 4
        ? `Assayed asteroid (${obj.assay.pt.toFixed(0)} ppm Pt) · ${Math.round(obj.oreRemKg || 0).toLocaleString()} kg accessible ore.`
        : `Asteroid orbiting ${parName} · run a Spectral Assay to reveal Platinum & Water Ice value.`;
    }
    if (obj.kind === "DEB") return `Orbital debris hazard around ${parName} · salvage for alloy value and safer orbits.`;
    if (obj.kind === "DER") return `Silent derelict spacecraft around ${parName} · investigate or repurpose into a 15% relay probe.`;
    if (obj.kind === "COM") return obj.orbit.e >= 1 ? `Rare hyperbolic interstellar visitor passing through the Solar System!` : `Comet orbiting the Sun · collect a volatile coma sample for high science payout.`;
    if (obj.kind === "MOON") return `Natural moon of ${parName} · ${obj.mapped || 0}% radar mapped · ${obj.outposts || 0} outposts.`;
    if (obj.kind === "STN") return `Space station (${obj.owner || "Consortium"}) orbiting ${parName}${obj.isRelay ? ` · ${obj.relayDisc}% public relay` : ""}.`;
    if (obj.kind === "PRB") return `Rival/partner agency probe (${obj.owner || "Unknown"}) operating around ${parName}.`;
    return `Tracked orbital body around ${parName}.`;
  }

  function validOpsForObj(st, obj) {
    if (!obj || !obj.alive) return [];
    const know = st.knowledge[obj.id] || { level: 0 };
    const spinOk = P ? P.canDockOrMineSpin(obj) : { ok: true };
    const ops = [];
    if (obj.owner === st.agency.id) {
      if (obj.kind === "STN" && (obj.modules?.supply ?? 100) < 95) ops.push({ id: "resupply", label: "Resupply" });
      return ops;
    }
    if (!spinOk.ok && (obj.kind === "DER" || obj.kind === "AST")) ops.push({ id: "detumble", label: "Detumble" });
    if (know.level < 3) { ops.push({ id: "observe", label: "Observe" }); ops.push({ id: "triangulate", label: "Triangulate" }); }
    if (obj.kind === "UNID") {
      ops.push({ id: "survey", label: "Classify" });
    } else if (know.level < 4 || !st.scienceClaimed?.[obj.id]) {
      ops.push({ id: "survey", label: "Assay" });
    }
    if (obj.kind === "SAT" && obj.health < 99) ops.push({ id: "service", label: "Service" });
    if (obj.kind === "AST") {
      if (spinOk.ok) ops.push({ id: "mine", label: "Mine Ore" });
      ops.push({ id: "deflect", label: "Kinetic Deflect" });
    }
    if (obj.kind === "DEB") ops.push({ id: "salvage", label: "Salvage" });
    if (obj.kind === "COM" && !obj.sampleCollected) ops.push({ id: "sample", label: "Sample" });
    if (obj.kind === "DER" && spinOk.ok) ops.push({ id: "repurpose", label: "Repurpose" });
    if (obj.kind === "MOON") ops.push({ id: "map_moon", label: "Map Moon" });
    if (ops.length === 0) ops.push({ id: "observe", label: "Track Fix" });
    return ops;
  }

  let initialOfflineDigest = null;
  function loadOrSeed() {
    try {
      const raw = localStorage.getItem(SAVE_KEY);
      if (raw) {
        const parsed = JSON.parse(raw);
        if (parsed && parsed.version === 1 && Array.isArray(parsed.objects) && parsed.objects.length > 100) {
          E.migrateState(parsed);
          const elapsedS = Math.floor((Date.now() - (parsed.lastWallMs || Date.now())) / 1000);
          if (elapsedS > 5) {
            const dig = E.advanceUniverse(parsed, parsed.nowS + Math.min(elapsedS, 90 * E.DAY_S));
            if (elapsedS >= 600) initialOfflineDigest = dig;
          }
          return parsed;
        }
      }
    } catch (_) {}
    return E.seedState(2026, 365);
  }

  let saveTimer = null;
  function saveStateNow(syncImmediate = false) {
    if (saveTimer) { clearTimeout(saveTimer); saveTimer = null; }
    try {
      ui.st.lastWallMs = Date.now();
      localStorage.setItem(SAVE_KEY, JSON.stringify(ui.st));
    } catch (_) {}
    if (Acct) Acct.onLocalSave(Boolean(syncImmediate));
  }
  function saveState(syncImmediate = false) {
    if (syncImmediate) { saveStateNow(true); return; }
    if (saveTimer) clearTimeout(saveTimer);
    saveTimer = setTimeout(() => saveStateNow(false), 350);
  }

  const stInit = loadOrSeed();
  const wren = stInit.objects.find(o => o.designation === "WREN-01") || stInit.objects[0];

  function loadWatchlistPrefs() {
    try {
      const r = JSON.parse(localStorage.getItem(WATCHLIST_KEY) || "null");
      if (r && typeof r === "object") return r;
    } catch (_) {}
    return { dismissed: false, stepFollow: false, stepOp: false, stepContractOrCmd: false };
  }
  function saveWatchlistPrefs() {
    try { localStorage.setItem(WATCHLIST_KEY, JSON.stringify(ui.wl)); } catch (_) {}
  }

  function loadSurfaceMode() {
    try {
      const v = localStorage.getItem(SURFACE_KEY);
      if (v === "full" || v === "guided" || v === "mission") return v;
    } catch (_) {}
    return "guided";
  }
  function saveSurfaceMode() {
    try { localStorage.setItem(SURFACE_KEY, ui.surfaceMode); } catch (_) {}
  }

  function detectDefaultSharedApi() {
    if (window.ORBIT_STANDALONE) return "";
    const h = (location && location.hostname || "").toLowerCase();
    if (h === "0rb1t.mr-y.dev" || h === "localhost" || h === "127.0.0.1") {
      return location.origin;
    }
    return "https://0rb1t.mr-y.dev";
  }

  function loadMpConfig() {
    try {
      const r = JSON.parse(localStorage.getItem(MP_KEY) || "null");
      if (r && typeof r === "object") {
        return {
          url: window.ORBIT_STANDALONE ? "" : (r.url || detectDefaultSharedApi()),
          callsign: r.callsign || stInit.agency.id || "POS-ALPHA",
          connected: window.ORBIT_STANDALONE ? false : Boolean(r.connected),
        };
      }
    } catch (_) {}
    return { url: detectDefaultSharedApi(), callsign: stInit.agency.id || "POS-ALPHA", connected: false };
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

  const initialHash = (location.hash || "#track").replace("#", "").toLowerCase();
  const openAccountOnBoot = initialHash === "account";

  const ui = {
    st: stInit,
    cam: V3.createCamera(),
    surfaceMode: loadSurfaceMode(), // "guided" (4 tabs) | "mission" (04G zero-tab cockpit) | "full" (classic 9 apps)
    app: openAccountOnBoot ? "track" : initialHash,
    lastOpsSub: "flight",
    lastRecSub: "catlog",
    selectedObjId: wren.id,
    selectedRealId: null,
    selectedProbeId: wren.id,
    selectedOpKind: null,
    opMode: "standard",             // "standard" | "deep"
    techOpen: false,
    timeRate: 1,                    // 0 = paused, 1 = real-time, 60, 1000, 10000
    previewOffsetS: 0,              // visual-only orbit preview offset (-3h..+3h)
    advOpen: false,
    warn90dConfirmed: false,
    catFilter: "ALL",
    catSearch: "",
    catPage: 0,
    archiveFilter: "ALL",
    trajectDest: "Jupiter",
    trajectVisitorId: null,
    trajectUseAero: false,
    trajectAeroAlt: 50,
    maneuverNode: { pro: 0, nrm: 0, rad: 0 },
    shuttleAstId: null,
    shuttleStnId: null,
    launchTarget: "Earth",
    bp: {
      name: "0RB1T-SAT-1", bus: "MicroSat", prop: "Hydrazine", propKg: 400,
      powerSource: "Solar", heatShieldKg: 0, radHardening: 0.25,
      instruments: ["Optical", "RelayDish"], launcher: "Small",
    },
    wl: loadWatchlistPrefs(),
    latestRewardCard: null,         // Shows unlocked dossier + payout after an op completes
    mp: {
      url: mpInit.url || detectDefaultSharedApi(),
      callsign: stInit.agency.id || "POS-ALPHA",
      connected: Boolean(!window.ORBIT_STANDALONE && mpInit.connected && (mpInit.url || detectDefaultSharedApi())),
      status: (!window.ORBIT_STANDALONE && mpInit.connected) ? "CONNECTING..." : "SOLO SANDBOX",
      agencies: [],
      leaderboard: [],
      discoveries: [],
      tolls: [],
      events: [],
      pendingTollsUsd: 0,
      lastSyncMs: 0,
      seenRemoteSeq: 0,
    },
    lastEventSeqSeen: stInit.nextEventSeq || 0,
    msg: "Tap any object in 3D or pick a live opportunity from Shift B Watchlist.",
  };
  if (!ALL_APPS.some(a => a.id === ui.app)) ui.app = "track";
  if (ui.mp.connected) { ui.st.clockPolicy = "MULTIPLAYER_REALTIME"; ui.timeRate = 1; }

  function markStep(key) {
    if (!ui.wl[key]) {
      ui.wl[key] = true;
      saveWatchlistPrefs();
    }
  }

  function navigateTo(appId) {
    if (!ALL_APPS.some(a => a.id === appId)) appId = "track";
    ui.app = appId;
    if (OPS_TABS.some(t => t.id === appId)) ui.lastOpsSub = appId;
    if (REC_TABS.some(t => t.id === appId)) ui.lastRecSub = appId;
    location.hash = appId;
    renderAll();
  }

  // ---- LIVE SHARED MULTIPLAYER UNIVERSE CLIENT (Pillar 1: Shared Sky) ----
  function mpBaseUrl() {
    if (window.ORBIT_STANDALONE) return "";
    const raw = String(ui.mp.url || detectDefaultSharedApi() || "").trim().replace(/\/+$/, "");
    return raw;
  }

  function syncAgencyCallsignFromAccount() {
    if (!Acct || !Acct.getSession) return;
    const sess = Acct.getSession();
    if (!sess || !sess.handle) return;
    const targetCs = String(sess.handle).trim().toUpperCase().slice(0, 24);
    if (targetCs && targetCs !== ui.st.agency.id) {
      const old = ui.st.agency.id;
      ui.st.agency.id = targetCs;
      ui.mp.callsign = targetCs;
      for (const o of ui.st.objects) if (o.owner === old) o.owner = targetCs;
    }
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
      let data = null;
      try { data = await res.json(); } catch (_) {}
      return data ? Object.assign({ _status: res.status }, data) : null;
    } catch (_) { return null; }
  }

  async function mpPayRelayTollIfRemote(targetZone, opKind, savingsUsd, refId) {
    if (!ui.mp.connected) return null;
    const remoteRelays = ui.st.objects
      .filter(o => o.alive && o.isRelay && o.remoteSyncKey && o.owner !== ui.st.agency.id && (o.orbit.parent === targetZone || o.orbit.parent === "Sun" || o.orbit.parent === "Earth"))
      .sort((a, b) => ((b.orbit.parent === targetZone ? 100 : 0) + (b.relayDisc || 0)) - ((a.orbit.parent === targetZone ? 100 : 0) + (a.relayDisc || 0)));
    const relay = remoteRelays[0];
    if (!relay) return null;
    const tollUsd = Math.max(5000, Math.min(45000, Math.round((savingsUsd > 0 ? savingsUsd * 0.25 : 12000))));
    if (ui.st.agency.funds < tollUsd) return null;
    const rkey = `toll-${ui.st.agency.id}-${relay.remoteSyncKey}-${refId || Date.now()}`;
    const res = await mpPostAction({
      action: "pay_relay_toll",
      request_key: rkey,
      relay_sync_key: relay.remoteSyncKey,
      amount_usd: tollUsd,
      op_kind: opKind || "RELAY_OP",
    });
    if (res && res.ok) {
      ui.st.agency.funds -= tollUsd;
      E.pushEvent(ui.st, ui.st.nowS, "RELAY", relay.id,
        `Paid ${fmtMoney(tollUsd)} relay toll to @${relay.owner} (${relay.designation})`,
        `Cross-agency ${opKind || "routing"} savings unlocked via Shared Sky public relay.`);
      saveState();
      return res;
    }
    return null;
  }

  async function mpClaimDiscovery(obj) {
    if (!ui.mp.connected || !obj || obj.kind === "MOON" || obj.kind === "STN") return null;
    const res = await mpPostAction({
      action: "claim_discovery",
      request_key: `disc-${ui.st.agency.id}-${obj.unid}`,
      object_key: obj.unid,
      unid_code: obj.unid,
      true_name: obj.designation,
      spectral_class: obj.spectral || "",
      parent_body: obj.orbit?.parent || "Sun",
    });
    if (res && res.ok) {
      obj.discoveredBy = res.owner || ui.st.agency.id;
      if (res.claimed && res.bonus_usd > 0) {
        ui.st.agency.funds += Number(res.bonus_usd);
        ui.st.agency.scienceSold = (ui.st.agency.scienceSold || 0) + Number(res.bonus_usd);
        E.pushEvent(ui.st, ui.st.nowS, "DISCOVERY", obj.id,
          `★ FIRST OBSERVED BY @${obj.discoveredBy}: ${obj.designation} (+${fmtMoney(res.bonus_usd)})`,
          "Server-authoritative Shared Sky first-discovery priority locked permanently.");
        setMsg(`★ FIRST OBSERVED BY @${obj.discoveredBy}! Permanent Shared Sky credit +${fmtMoney(res.bonus_usd)} bonus.`);
      } else if (!res.claimed && res.owner) {
        setMsg(`${obj.designation} was already FIRST OBSERVED BY @${res.owner}.`);
      }
      saveState();
      if (ui.app === "track") updateTrackInspector();
    }
    return res;
  }

  async function mpPushOwnFleet() {
    const mine = ui.st.objects.filter(o => o.alive && o.owner === ui.st.agency.id && !o.remoteSyncKey).slice(0, 12);
    for (const o of mine) {
      await mpPostAction({
        action: o.isRelay ? "deploy_relay" : "sync_craft",
        sync_key: `${ui.st.agency.id}:${o.designation}`,
        designation: o.designation, kind: o.kind, parent: o.orbit.parent,
        a_km: o.orbit.a, e: o.orbit.e, i_rad: o.orbit.i, lan_rad: o.orbit.lan,
        argp_rad: o.orbit.argp, m0_rad: o.orbit.m0, orbit_epoch_s: Math.round(o.orbit.epoch),
        is_relay: o.isRelay ? 1 : 0, relay_disc: o.relayDisc || 0, dv_ms: o.dv || 0,
      });
    }
  }

  async function mpSyncNow(pushFleet = false) {
    const base = mpBaseUrl();
    if (!base || window.ORBIT_STANDALONE) { ui.mp.connected = false; ui.mp.status = "SOLO SANDBOX"; return false; }
    syncAgencyCallsignFromAccount();
    try {
      const hRes = await fetch(`${base}/api/v1/universe/health`);
      if (!hRes.ok) throw new Error("health");
      await mpPostAction({ action: "register_agency" });
      if (pushFleet) await mpPushOwnFleet();
      const sRes = await fetch(`${base}/api/v1/universe/state?agency_id=${encodeURIComponent(ui.st.agency.id)}`);
      if (!sRes.ok) throw new Error("state");
      const data = await sRes.json();
      ui.mp.agencies = Array.isArray(data.agencies) ? data.agencies : [];
      ui.mp.leaderboard = Array.isArray(data.leaderboard) ? data.leaderboard : [];
      ui.mp.discoveries = Array.isArray(data.discoveries) ? data.discoveries : [];
      ui.mp.tolls = Array.isArray(data.tolls) ? data.tolls : [];
      ui.mp.events = Array.isArray(data.events) ? data.events : [];
      ui.mp.pendingTollsUsd = Number(data.my_pending_tolls_usd || 0);
      ui.mp.lastSyncMs = Date.now();
      ui.mp.status = `SHARED SKY · ${ui.mp.agencies.length} LIVE`;

      // Automatically claim any passive cross-agency relay tolls accrued while online or offline!
      if (ui.mp.pendingTollsUsd > 0) {
        const cl = await mpPostAction({
          action: "claim_pending_tolls",
          request_key: `claim-tolls-${ui.st.agency.id}-${Math.floor(Date.now() / 1000)}-${ui.mp.pendingTollsUsd}`,
        });
        if (cl && cl.ok && Number(cl.claimed_usd) > 0) {
          const amt = Number(cl.claimed_usd);
          ui.st.agency.funds += amt;
          ui.st.agency.relayTollRev = (ui.st.agency.relayTollRev || 0) + amt;
          ui.st.agency.passiveRevenue = (ui.st.agency.passiveRevenue || 0) + amt;
          ui.mp.pendingTollsUsd = 0;
          A.playSignal();
          E.pushEvent(ui.st, ui.st.nowS, "RELAY", 0,
            `Received +${fmtMoney(amt)} in cross-agency public relay tolls!`,
            "Other agencies routed deep-space ops through your Shared Sky relay constellation.");
          setMsg(`+${fmtMoney(amt)} passive relay tolls credited from Shared Sky traffic!`);
        }
      }

      for (const ro of (Array.isArray(data.objects) ? data.objects : [])) {
        if (!ro.sync_key || ro.owner_agency === ui.st.agency.id || !E.BODIES[ro.parent]) continue;
        let existing = ui.st.objects.find(o => o.remoteSyncKey === ro.sync_key);
        const orb = {
          parent: ro.parent, a: Number(ro.a_km) || 7000, e: Number(ro.e) || 0.01,
          i: Number(ro.i_rad) || 0.2, lan: Number(ro.lan_rad) || 0, argp: Number(ro.argp_rad) || 0,
          m0: Number(ro.m0_rad) || 0, epoch: Number(ro.orbit_epoch_s) || ui.st.nowS,
        };
        if (existing) {
          existing.orbit = orb; existing.isRelay = Boolean(ro.is_relay);
          existing.relayDisc = Number(ro.relay_disc) || 0; existing.dv = Number(ro.dv_ms) || 0; existing.alive = true;
        } else {
          const nid = ui.st.nextId++;
          ui.st.objects.push({
            id: nid, remoteSyncKey: ro.sync_key, designation: ro.designation || `REM-${nid}`,
            unid: `UNID-${String(nid).padStart(4, "0")}`, kind: ro.kind === "STN" ? "STN" : "PRB",
            trueKind: ro.kind === "STN" ? "STN" : "PRB", orbit: orb, mass: 1400, radiusM: 4,
            spectral: "A-Type (Al-Ti Spacecraft Alloy)", assay: { pt: 0, fe: 20, h2o: 0, ree: 10, salvage: 0 },
            health: 100, owner: ro.owner_agency, isRelay: Boolean(ro.is_relay),
            relayDisc: Number(ro.relay_disc) || 0, relayRange: ro.is_relay ? 1e9 : 250000,
            transponder: `NET-${ro.owner_agency}`, dv: Number(ro.dv_ms) || 2000, alive: true,
          });
          ui.st.knowledge[nid] = { level: 3, sigma: 1.5, obsCnt: 3, cat: true, lastObs: ui.st.nowS };
        }
      }
      for (const rd of ui.mp.discoveries) {
        const match = ui.st.objects.find(o => o.unid === rd.unid_code || o.unid === rd.object_key || o.designation === rd.true_name);
        if (match) match.discoveredBy = rd.discovered_by;
      }
      for (const rev of ui.mp.events.slice().reverse()) {
        if ((rev.seq || 0) <= ui.mp.seenRemoteSeq) continue;
        ui.mp.seenRemoteSeq = rev.seq;
        if (rev.agency_id === ui.st.agency.id) continue;
        E.pushEvent(ui.st, ui.st.nowS, rev.kind || "RELAY", 0, `[SHARED SKY] ${rev.headline}`, rev.detail || `Synced from @${rev.agency_id}`);
      }
      saveState();
      updateChrome(true);
      if (ui.app === "network" || ui.app === "archive" || ui.app === "track") renderAll();
      return true;
    } catch (_) {
      ui.mp.status = "UPLINK OFFLINE (SOLO)";
      updateChrome(true);
      if (ui.app === "network") renderAll();
      return false;
    }
  }

  async function toggleSharedSkyMode(forceOn) {
    if (window.ORBIT_STANDALONE) return;
    const enable = typeof forceOn === "boolean" ? forceOn : !ui.mp.connected;
    if (enable) {
      syncAgencyCallsignFromAccount();
      if (!ui.mp.url) ui.mp.url = detectDefaultSharedApi();
      ui.mp.connected = true;
      ui.mp.status = "CONNECTING...";
      ui.st.clockPolicy = "MULTIPLAYER_REALTIME";
      ui.timeRate = 1;
      ui.previewOffsetS = 0;
      saveMpConfig(); saveState();
      updateChrome(true);
      setMsg(`Connecting Shared Sky (1:1 Live) as @${ui.st.agency.id}...`);
      const ok = await mpSyncNow(true);
      setMsg(ok
        ? `SHARED SKY LIVE (1:1 clock): ${ui.mp.agencies.length} agency(s) online. First discoveries & public relay tolls active!`
        : "Shared Sky server unreachable — staying ready to reconnect.");
      renderAll();
    } else {
      ui.mp.connected = false;
      ui.mp.status = "SOLO SANDBOX";
      ui.st.clockPolicy = "SOLO_SANDBOX";
      saveMpConfig(); saveState();
      setMsg("Switched to SOLO SANDBOX (time warp & fast-forward unlocked).");
      renderAll();
    }
  }

  function selectRealSkyObj(realId) {
    if (!RS) return;
    const ro = RS.getById(realId);
    if (!ro) return;
    if (!RS.isActive()) RS.setMode("OVERLAY");
    ui.selectedRealId = ro.id;
    A.playClick();
    if (ui.surfaceMode === "mission") renderMissionControl(document.getElementById("workspace"));
    else if (ui.app !== "track") navigateTo("track");
    else { updateTrackInspector(); updateQuickBar(); }
    updateChrome(true);
  }

  function focusRealSkyObj(realId) {
    if (!RS) return;
    const ro = RS.getById(realId);
    if (!ro) return;
    if (!RS.isActive()) RS.setMode("OVERLAY");
    ui.selectedRealId = ro.id;
    V3.focusRealObject(ui.cam, ro);
    A.playLock();
    setMsg(`Following REAL SKY: ${ro.name} (${ro.source}) · Real-time UTC propagation.`);
    if (ui.surfaceMode === "mission") renderMissionControl(document.getElementById("workspace"));
    else if (ui.app !== "track") navigateTo("track");
    else { updateTrackInspector(); updateQuickBar(); updateChrome(true); }
  }

  function findObj(id) { return ui.st.objects.find(o => o.id === id); }

  function setMsg(m) {
    ui.msg = m;
    const el = document.getElementById("sys-prompt");
    if (el) el.textContent = m;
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
        (know && know.level >= 4 ? `<div class="ok"><b>CLASSIFIED:</b> ${d.classified_note}</div>` : `<div class="dim">[RUN OBSERVE / CLASSIFY OPERATION TO DECODE]</div>`);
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

  // ---- INLINE GLOSSARY POPOVER ----
  let activeGlossEl = null;
  function closeGlossary() {
    if (activeGlossEl && activeGlossEl.parentNode) activeGlossEl.parentNode.removeChild(activeGlossEl);
    activeGlossEl = null;
  }
  function openGlossary(termKey, anchorEl) {
    closeGlossary();
    const def = GLOSSARY[termKey];
    if (!def) return;
    const pop = document.createElement("div");
    pop.className = "gloss-pop";
    pop.innerHTML = `<div class="gp-head"><span>GLOSSARY // ${termKey}</span><button class="btn sm" id="gp-x" style="padding:1px 6px;min-height:auto;">×</button></div><div>${def}</div>`;
    document.body.appendChild(pop);
    const rc = anchorEl.getBoundingClientRect();
    const pw = pop.offsetWidth || 290, ph = pop.offsetHeight || 90;
    const left = Math.max(10, Math.min(window.innerWidth - pw - 10, rc.left));
    const top = (rc.bottom + ph + 12 < window.innerHeight) ? rc.bottom + 6 : Math.max(10, rc.top - ph - 6);
    pop.style.left = `${left}px`;
    pop.style.top = `${top}px`;
    pop.querySelector("#gp-x").onclick = closeGlossary;
    activeGlossEl = pop;
  }
  document.addEventListener("click", ev => {
    const g = ev.target && ev.target.closest ? ev.target.closest("[data-gloss]") : null;
    if (g) {
      ev.stopPropagation();
      openGlossary(g.getAttribute("data-gloss"), g);
      return;
    }
    if (activeGlossEl && !activeGlossEl.contains(ev.target)) closeGlossary();
    if (ui.advOpen) {
      const adv = document.getElementById("adv-popover");
      const btn = document.getElementById("btn-adv-toggle");
      if (adv && btn && !adv.contains(ev.target) && !btn.contains(ev.target)) {
        ui.advOpen = false;
        adv.classList.remove("open");
      }
    }
  });

  // ---- V2 OPERATION LAUNCH & COMPLETION HANDLING ----
  function handleCompletedOps(doneList) {
    if (!doneList || doneList.length === 0) return;
    const last = doneList[doneList.length - 1];
    A.playSignal();
    markStep("stepOp");
    const obj = findObj(last.objId);
    ui.latestRewardCard = {
      headline: last.headline,
      detail: last.detail,
      deltaUsd: last.deltaUsd,
      objId: last.objId,
      sciencePkg: last.sciencePkg,
      dossierHtml: (last.unlockDossier && obj) ? getDossier(obj) : "",
    };
    if (ui.cam.focusObjId === last.objId && obj && !obj.alive) V3.exitFocus(ui.cam);
    if (ui.mp.connected && (last.kind === "observe" || last.kind === "survey") && obj && obj.kind !== "MOON" && obj.kind !== "STN") {
      mpClaimDiscovery(obj);
    }
    setMsg(`${last.headline} — ${last.detail}`);
    saveState();
  }

  function startOp(kind, objId, mode) {
    const res = E.startOperation(ui.st, kind, objId, mode || ui.opMode || "standard");
    if (!res.ok) {
      setMsg(res.msg);
      return false;
    }
    if (ui.mp.connected) {
      const tgt = findObj(objId);
      if (tgt && tgt.orbit) mpPayRelayTollIfRemote(tgt.orbit.parent, kind.toUpperCase(), res.op?.fee || 0, `op-${res.op?.id}`);
    }
    A.playSignal();
    if (ui.timeRate === 0) ui.timeRate = 1;
    ui.previewOffsetS = 0;
    setMsg(res.msg);
    saveState();
    renderAll();
    return true;
  }

  let lastPhysicsS = stInit.nowS;
  let lastPhysicsWallMs = performance.now();

  function advanceSimTo(targetS) {
    const startAnchor = Math.min(ui.st.nowS, lastPhysicsS);
    ui.st.nowS = startAnchor;
    const clampedTarget = Math.max(targetS, startAnchor + 0.001);
    const dig = E.advanceUniverse(ui.st, clampedTarget);
    lastPhysicsS = ui.st.nowS;
    lastPhysicsWallMs = performance.now();
    return dig;
  }

  function fastForwardNextOp() {
    if (P) {
      const chk = P.validateClockStep(ui.st, 1, 1, false);
      if (!chk.ok) { setMsg(chk.reason); return; }
    }
    const etaS = E.nextOperationEtaS(ui.st);
    if (!etaS) return;
    ui.previewOffsetS = 0;
    const dig = advanceSimTo(etaS + 1);
    if (dig.completedOps.length > 0) handleCompletedOps(dig.completedOps);
    else setMsg("Delivered pending light-time command.");
    saveState();
    renderAll();
  }

  function focusSelectedInTrack(objId) {
    const obj = findObj(objId || ui.selectedObjId);
    if (!obj || !obj.alive) return;
    ui.selectedRealId = null;
    ui.selectedObjId = obj.id;
    ui.selectedOpKind = null;
    if (RS && RS.isOnly()) RS.setMode("OVERLAY");
    V3.focusObject(ui.cam, ui.st, obj);
    markStep("stepFollow");
    A.playLock();
    if (ui.timeRate === 0) ui.timeRate = 1;
    setMsg(`Following ${E.visibleName(ui.st, obj)} in 3D · Drag to orbit · Pinch/scroll zoom · ESC release.`);
    if (ui.surfaceMode === "mission") {
      renderMissionControl(document.getElementById("workspace"));
      updateChrome(true);
    } else if (ui.app !== "track") {
      navigateTo("track");
    } else {
      updateTrackInspector();
      updateQuickBar();
      updateChrome(true);
    }
  }

  // ---- CHROME & TOP NAVIGATION DOCK ----
  const domCache = { meta: "", ctx: "", time: "", ph: "", rate: -1, nextOp: "" };

  function updateChrome(force) {
    const alive = ui.st.objects.filter(o => o.alive).length;
    const activeOps = (ui.st.operations || []).filter(o => !o.completed).length;
    const wx = ui.st.weather || { kp: 2.2, stormLevel: "QUIET" };
    const metaTxt = `${alive.toLocaleString()} TRACKS · FUNDS ${fmtMoney(ui.st.agency.funds)} · Kp ${wx.kp.toFixed(1)}${activeOps ? ` · ${activeOps} OP` : ""}`;
    if (force || metaTxt !== domCache.meta) {
      domCache.meta = metaTxt;
      const meta = document.getElementById("meta-stats");
      if (meta) meta.textContent = metaTxt;
    }
    const isLiveLock = ui.st.clockPolicy === "MULTIPLAYER_REALTIME";
    const skyBtn = document.getElementById("btn-sky-mode");
    if (skyBtn) {
      if (window.ORBIT_STANDALONE) {
        skyBtn.style.display = "none";
      } else {
        skyBtn.classList.toggle("shared-pill", ui.mp.connected);
        skyBtn.textContent = ui.mp.connected
          ? `SHARED SKY · ${Math.max(1, ui.mp.agencies.length)} LIVE`
          : "SOLO SANDBOX";
        skyBtn.title = ui.mp.connected
          ? "Shared Persistent Solar System active (1:1 Live Clock). Click to switch back to Solo Sandbox."
          : "Click to join 0RB1T Shared Sky (1:1 Live Multiplayer: first discoveries & cross-agency relay tolls)";
      }
    }
    const rsBtn = document.getElementById("btn-realsky");
    if (rsBtn && RS) {
      rsBtn.textContent = RS.modeLabel();
      rsBtn.classList.toggle("real-pill", RS.isActive());
    }
    const cpBtn = document.getElementById("btn-clock-policy");
    if (cpBtn) {
      cpBtn.textContent = isLiveLock ? "CLOCK: LIVE 1:1 (LOCKED)" : "CLOCK: SOLO SANDBOX";
      cpBtn.classList.toggle("on", isLiveLock);
    }
    for (const id of ["spd-0", "spd-60", "spd-1k", "spd-10k", "btn-step-1h", "btn-step-12h", "btn-step-90d"]) {
      const b = document.getElementById(id);
      if (b) b.disabled = isLiveLock;
    }
    if (isLiveLock && ui.timeRate !== 1) ui.timeRate = 1;

    const focusReal = (ui.cam.focusRealId && RS) ? RS.getById(ui.cam.focusRealId) : null;
    const focusObj = ui.cam.focusObjId != null ? findObj(ui.cam.focusObjId) : null;
    const modeTxt = focusReal
      ? `REAL SKY · ${focusReal.name}`
      : (focusObj
        ? `FOLLOW ${E.visibleName(ui.st, focusObj)}`
        : (V3.PRESETS[ui.cam.preset]?.label || "SOLAR NETWORK"));
    if (force || modeTxt !== domCache.ctx) {
      domCache.ctx = modeTxt;
      const ctxEl = document.getElementById("station-ctx");
      if (ctxEl) ctxEl.innerHTML = `${modeTxt} <span class="slash">/</span> STN 01 <span class="slash">/</span> SHIFT B`;
    }

    const displayS = ui.st.nowS + ui.previewOffsetS;
    const timeTxt = (ui.previewOffsetS !== 0 ? "PREVIEW " : "") + fmtClock(displayS - ui.st.epoch);
    if (force || timeTxt !== domCache.time) {
      domCache.time = timeTxt;
      const tt = document.getElementById("tape-time");
      if (tt) tt.textContent = timeTxt;
    }

    // Visual-only Orbit Preview scrubber: 50% = LIVE NOW, 0% = -3h, 100% = +3h
    const frac = Math.max(0, Math.min(1, (ui.previewOffsetS + 10800) / 21600));
    const phStr = `${(frac * 100).toFixed(1)}%`;
    if (force || phStr !== domCache.ph) {
      domCache.ph = phStr;
      const ph = document.getElementById("timeline-playhead");
      if (ph) ph.style.left = phStr;
      const liveBtn = document.getElementById("btn-preview-live");
      if (liveBtn) liveBtn.style.display = Math.abs(ui.previewOffsetS) >= 1 ? "" : "none";
    }

    if (force || ui.timeRate !== domCache.rate) {
      domCache.rate = ui.timeRate;
      for (const [id, rate] of [["spd-0", 0], ["spd-1", 1], ["spd-60", 60], ["spd-1k", 1000], ["spd-10k", 10000]]) {
        const b = document.getElementById(id);
        if (b) b.classList.toggle("on", ui.timeRate === rate);
      }
    }

    const etaS = E.nextOperationEtaS(ui.st);
    const nextTxt = etaS ? `NEXT OP (${fmtDur(etaS - ui.st.nowS)}) ▸` : "";
    if (force || nextTxt !== domCache.nextOp) {
      domCache.nextOp = nextTxt;
      const nb = document.getElementById("btn-next-op");
      if (nb) {
        nb.style.display = etaS ? "" : "none";
        nb.disabled = isLiveLock;
        nb.textContent = nextTxt || "NEXT OP ▸";
      }
    }
  }

  function renderDock() {
    const dock = document.getElementById("app-dock");
    dock.innerHTML = "";
    const readyContracts = (ui.st.agency.contracts || []).filter(c => !c.completed && c.accepted && E.contractFulfilled(ui.st, c)).length;
    const unsoldSci = (ui.st.scienceQueue || []).length;
    const pendingOps = (ui.st.operations || []).filter(o => !o.completed).length + (ui.st.cmdQueue || []).filter(c => !c.executed).length;

    if (ui.surfaceMode === "mission") {
      const badge = document.createElement("span");
      badge.className = "mc-badge-pill";
      badge.textContent = "ALL-IN-ONE MISSION CONTROL";
      dock.appendChild(badge);
      const back = document.createElement("button");
      back.className = "mode-btn";
      back.id = "btn-mode-tabs";
      back.textContent = "TABS ◂";
      back.title = "Switch back to clean 4-tab guided layout";
      back.onclick = () => { A.playClick(); ui.surfaceMode = "guided"; saveSurfaceMode(); renderAll(); };
      dock.appendChild(back);
    } else if (ui.surfaceMode === "guided") {
      const inOps = OPS_TABS.some(t => t.id === ui.app);
      const inRec = REC_TABS.some(t => t.id === ui.app);
      const primary = [
        { id: "track",  label: "TRACK",   active: ui.app === "track", badge: "" },
        { id: "ops",    label: "OPS",     active: inOps,              badge: pendingOps ? String(pendingOps) : "" },
        { id: "agency", label: "AGENCY",  active: ui.app === "agency", badge: readyContracts ? "✓" : "" },
        { id: "rec",    label: "RECORDS", active: inRec,              badge: unsoldSci ? String(unsoldSci) : "" },
      ];
      for (const p of primary) {
        const b = document.createElement("button");
        b.innerHTML = p.label + (p.badge ? `<span class="badge-dot">[${p.badge}]</span>` : "");
        if (p.active) b.classList.add("active");
        b.onclick = () => {
          A.playClick();
          if (p.id === "ops") navigateTo(ui.lastOpsSub);
          else if (p.id === "rec") navigateTo(ui.lastRecSub);
          else navigateTo(p.id);
        };
        dock.appendChild(b);
      }
      const mcBtn = document.createElement("button");
      mcBtn.className = "mode-btn";
      mcBtn.id = "btn-mode-mc";
      mcBtn.textContent = "MISSION CTRL";
      mcBtn.title = "Switch to zero-tab all-in-one Mission Control cockpit";
      mcBtn.onclick = () => { A.playClick(); ui.surfaceMode = "mission"; saveSurfaceMode(); renderAll(); };
      dock.appendChild(mcBtn);
      const toggle = document.createElement("button");
      toggle.className = "mode-btn";
      toggle.textContent = "ALL 9 ▸";
      toggle.title = "Switch to full classic 9-application workstation bar";
      toggle.onclick = () => { A.playClick(); ui.surfaceMode = "full"; saveSurfaceMode(); renderAll(); };
      dock.appendChild(toggle);
    } else {
      for (const a of ALL_APPS) {
        const b = document.createElement("button");
        let badge = "";
        if (a.id === "agency" && readyContracts) badge = "✓";
        if (a.id === "spectra" && unsoldSci) badge = String(unsoldSci);
        if (a.id === "flight" && pendingOps) badge = String(pendingOps);
        b.innerHTML = a.label + (badge ? `<span class="badge-dot">[${badge}]</span>` : "");
        if (ui.app === a.id) b.classList.add("active");
        b.onclick = () => { A.playClick(); navigateTo(a.id); };
        dock.appendChild(b);
      }
      const mcBtn = document.createElement("button");
      mcBtn.className = "mode-btn";
      mcBtn.textContent = "MISSION CTRL";
      mcBtn.title = "Switch to zero-tab all-in-one Mission Control cockpit";
      mcBtn.onclick = () => { A.playClick(); ui.surfaceMode = "mission"; saveSurfaceMode(); renderAll(); };
      dock.appendChild(mcBtn);
      const toggle = document.createElement("button");
      toggle.className = "mode-btn";
      toggle.textContent = "GUIDED ◂";
      toggle.title = "Switch to compact 4-tab guided layout";
      toggle.onclick = () => { A.playClick(); ui.surfaceMode = "guided"; saveSurfaceMode(); renderAll(); };
      dock.appendChild(toggle);
    }
  }

  // ---- APP 1: TRACK (3D Viewport + Contextual Quickbar + Plain-Language Inspector) ----
  function updateQuickBar() {
    const qb = document.getElementById("vp-quickbar");
    if (!qb) return;
    if (ui.selectedRealId && RS && RS.isActive()) {
      const ro = RS.getById(ui.selectedRealId);
      if (ro) {
        const isFoc = ui.cam.focusRealId === ro.id;
        qb.innerHTML = `<div class="vp-quickbar-inner" style="border-color:#3cb4d8;">
          <span class="qb-name" style="color:#3cb4d8;">[REAL] ${ro.name}</span>
          <span class="qb-role">${ro.category}${ro.noradId ? ` · NORAD #${ro.noradId}` : ""}</span>
          <button class="btn sm ${isFoc ? "signal" : "on"}" id="qb-real-follow">${isFoc ? "EXIT FOLLOW" : "FOLLOW 3D"}</button>
          <button class="btn sm" id="qb-real-clear">GAME FLEET</button>
        </div>`;
        const brf = document.getElementById("qb-real-follow");
        if (brf) brf.onclick = () => {
          if (isFoc) { V3.exitFocus(ui.cam); renderAll(); }
          else focusRealSkyObj(ro.id);
        };
        const brc = document.getElementById("qb-real-clear");
        if (brc) brc.onclick = () => { ui.selectedRealId = null; if (RS.isOnly()) RS.setMode("OVERLAY"); updateTrackInspector(); updateQuickBar(); };
        return;
      }
    }
    const obj = findObj(ui.selectedObjId);
    if (!obj || !obj.alive) { qb.innerHTML = ""; return; }
    const vis = E.visibleName(ui.st, obj);
    const isFocused = ui.cam.focusObjId === obj.id;
    const ops = validOpsForObj(ui.st, obj);
    const activeOp = (ui.st.operations || []).find(o => !o.completed && o.objId === obj.id);

    let btnsHtml = `<button class="btn sm ${isFocused ? "signal" : "on"}" id="qb-follow">${isFocused ? "EXIT FOLLOW" : "FOLLOW 3D"}</button>`;
    const isLiveLock = ui.st.clockPolicy === "MULTIPLAYER_REALTIME";
    if (activeOp) {
      const rem = Math.max(0, activeOp.endS - ui.st.nowS);
      btnsHtml += `<button class="btn sm signal" id="qb-ff" ${isLiveLock ? "disabled" : ""}>RUNNING (${fmtDur(rem)})${isLiveLock ? "" : " · FINISH ▸"}</button>`;
    } else if (obj.owner === ui.st.agency.id && obj.kind === "PRB") {
      btnsHtml += `<button class="btn sm" id="qb-fleet">FLEET OPS</button><button class="btn sm" id="qb-trj">PLOT TRANSFER</button>`;
    } else if (ops.length > 0) {
      for (const op of ops.slice(0, 2)) {
        const pl = E.planOperation(ui.st, op.id, obj.id, ui.opMode);
        const feeLbl = pl.ok ? (pl.fee > 0 ? ` · ${fmtMoney(pl.fee)}` : " · $0") : "";
        btnsHtml += `<button class="btn sm" data-qb-op="${op.id}">${op.label.toUpperCase()}${feeLbl}</button>`;
      }
    }
    qb.innerHTML = `<div class="vp-quickbar-inner"><span class="qb-name">${vis}</span><span class="qb-role">${E.KIND_NAMES[obj.kind]}</span>${btnsHtml}</div>`;

    const bf = document.getElementById("qb-follow");
    if (bf) bf.onclick = () => {
      if (isFocused) { V3.exitFocus(ui.cam); renderTrack(document.getElementById("workspace")); updateChrome(true); }
      else focusSelectedInTrack(obj.id);
    };
    const bff = document.getElementById("qb-ff");
    if (bff) bff.onclick = fastForwardNextOp;
    const bfl = document.getElementById("qb-fleet");
    if (bfl) bfl.onclick = () => { ui.selectedProbeId = obj.id; navigateTo("flight"); };
    const btr = document.getElementById("qb-trj");
    if (btr) btr.onclick = () => { ui.selectedProbeId = obj.id; navigateTo("traject"); };
    qb.querySelectorAll("[data-qb-op]").forEach(btn => {
      btn.onclick = () => startOp(btn.getAttribute("data-qb-op"), obj.id, ui.opMode);
    });
  }

  function renderTrack(ws) {
    ws.className = "workspace split-ref";
    ws.innerHTML = `
      <section class="pane viewport-pane">
        <div class="vp-wrap">
          <div class="vp-hud-top">
            <div class="vp-title" id="vp-title">EARTH LEO <span class="slash">/</span> 3D ORBITAL PROFILE</div>
            <div class="vp-controls">
              <button class="btn sm ${RS && RS.isActive() ? "on" : ""}" id="btn-vp-realsky" title="Cycle Real-World Sky (OFF / OVERLAY / ONLY)">${RS ? RS.modeLabel() : "REAL SKY"}</button>
              <button class="btn sm ${A.isOn() ? "on" : ""}" id="btn-audio" title="Toggle console audio">Audio ${A.isOn() ? "on" : "off"}</button>
              <button class="btn sm ${ui.cam.gridOn ? "on" : ""}" id="btn-grid">Grid ${ui.cam.gridOn ? "on" : "off"}</button>
              <button class="btn sm ${ui.cam.orbitsOn ? "on" : ""}" id="btn-orbits">Orbits ${ui.cam.orbitsOn ? "on" : "off"}</button>
              <button class="btn sm" id="btn-reset3d">Reset 3D</button>
              <button class="btn sm ${(ui.cam.focusObjId != null || ui.cam.focusRealId != null) ? "signal" : ""}" id="btn-exit-focus" style="${(ui.cam.focusObjId != null || ui.cam.focusRealId != null) ? "" : "display:none"}">Exit Follow</button>
            </div>
          </div>
          <div class="vp-views" id="tv-bar"></div>
          <canvas class="space-canvas" id="track-canvas"></canvas>
          <div class="vp-quickbar" id="vp-quickbar"></div>
          <div class="vp-zoom-pad">
            <button class="btn" id="btn-zoom-in" title="Zoom in">+</button>
            <button class="btn" id="btn-zoom-out" title="Zoom out">−</button>
          </div>
        </div>
        <div class="vp-legend">
          <span class="leg-fix">□ LAST FIX</span>
          <span class="leg-pred">- - PREDICTED</span>
          <span id="vp-scale-note">TAP DOT TO SELECT · DRAG 3D TO ORBIT · USE FOLLOW 3D BELOW</span>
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
      b.onclick = () => { A.playClick(); V3.setPreset(ui.cam, pid); renderTrack(ws); updateChrome(true); };
      bar.appendChild(b);
    }

    const btnVpRs = document.getElementById("btn-vp-realsky");
    if (btnVpRs && RS) btnVpRs.onclick = () => {
      A.playClick();
      const m = RS.cycleMode();
      if (m !== "OFF" && !window.ORBIT_STANDALONE) RS.refreshFromServer(mpBaseUrl());
      if (m === "OFF") { ui.selectedRealId = null; if (ui.cam.focusRealId) V3.exitFocus(ui.cam); }
      setMsg(`Real-World Sky set to ${m} (${RS.getMeta().count} real spacecraft & NASA/JPL NEOs).`);
      renderAll();
    };
    document.getElementById("btn-audio").onclick = () => {
      const on = A.toggle();
      setMsg(on ? "Console WebAudio synthesis online." : "Console audio muted.");
      renderTrack(ws);
    };
    document.getElementById("btn-grid").onclick = () => { A.playClick(); ui.cam.gridOn = !ui.cam.gridOn; renderTrack(ws); };
    document.getElementById("btn-orbits").onclick = () => { A.playClick(); ui.cam.orbitsOn = !ui.cam.orbitsOn; renderTrack(ws); };
    document.getElementById("btn-reset3d").onclick = () => {
      if (ui.cam.focusRealId && RS) {
        const fro = RS.getById(ui.cam.focusRealId);
        if (fro) V3.focusRealObject(ui.cam, fro);
      } else if (ui.cam.focusObjId != null) {
        const fo = findObj(ui.cam.focusObjId);
        if (fo) V3.focusObject(ui.cam, ui.st, fo);
      } else V3.setPreset(ui.cam, ui.cam.preset);
      setMsg("3D camera view reset.");
    };
    document.getElementById("btn-exit-focus").onclick = () => {
      V3.exitFocus(ui.cam);
      setMsg("Released 3D follow lock.");
      renderTrack(ws);
      updateChrome(true);
    };
    document.getElementById("btn-zoom-in").onclick = () => V3.zoomByFactor(ui.cam, 0.68);
    document.getElementById("btn-zoom-out").onclick = () => V3.zoomByFactor(ui.cam, 1.46);

    const canvas = document.getElementById("track-canvas");
    V3.bindViewportControls(canvas, ui.cam, {
      onSelect: id => {
        ui.selectedRealId = null;
        ui.selectedObjId = id;
        ui.selectedOpKind = null;
        const o = findObj(id);
        if (o && o.owner === ui.st.agency.id) ui.selectedProbeId = id;
        A.playClick();
        updateTrackInspector();
        updateQuickBar();
      },
      onFocus: id => focusSelectedInTrack(id),
      onSelectReal: rid => selectRealSkyObj(rid),
      onFocusReal: rid => focusRealSkyObj(rid),
    });

    updateTrackInspector();
    updateQuickBar();
    V3.renderViewport3D(canvas, ui.st, ui.cam, ui.selectedObjId, ui.previewOffsetS, ui.selectedRealId);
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
    const elLink = V3.computeEclipseAndLink(ui.st, obj, ui.st.nowS);

    let statusText = "● CLEAR LINK", statusCls = "ok";
    if (!obj.alive) { statusText = "✕ DESTROYED"; statusCls = "crit"; }
    else if (obj.kind === "UNID") { statusText = "◇ UNIDENTIFIED"; statusCls = "warn"; }
    else if (obj.health < 75) { statusText = "▲ DEGRADED"; statusCls = "warn"; }
    else if (!elLink.linkOk) { statusText = "◌ OCCULTED"; statusCls = "warn"; }
    else if (isFocused) { statusText = "◎ 3D FOLLOW"; statusCls = "ok"; }

    const titleEl = document.getElementById("vp-title");
    if (titleEl) {
      titleEl.innerHTML = isFocused
        ? `${vis} <span class="slash">/</span> LIVE 3D FOLLOW (${par.name.toUpperCase()})`
        : `${V3.PRESETS[ui.cam.preset]?.label || par.name.toUpperCase()} <span class="slash">/</span> 3D PASS PROFILE`;
    }
    const exitBtn = document.getElementById("btn-exit-focus");
    if (exitBtn) exitBtn.style.display = (ui.cam.focusObjId != null || ui.cam.focusRealId != null) ? "" : "none";

    // Real-World Sky Dossier Inspector when a Real Sky object is selected (or Real Sky Quick-Jump Strip when active!)
    let realSkyCardHtml = "";
    const selReal = (RS && RS.isActive() && ui.selectedRealId) ? RS.getById(ui.selectedRealId) : null;
    if (RS && RS.isActive()) {
      const meta = RS.getMeta();
      const quickIds = [
        ["NORAD-25544", "ISS"],
        ["NORAD-48274", "TIANGONG"],
        ["NORAD-20580", "HUBBLE"],
        ["NORAD-50463", "JWST"],
        ["JPL-99942",   "APOPHIS"],
      ].filter(([id]) => Boolean(RS.getById(id)));

      if (selReal) {
        const nowUtcS = (Date.now() / 1000) + (ui.previewOffsetS || 0);
        const rSt = RS.propagateState(selReal, nowUtcS);
        const spd = E.vLen(rSt.vel);
        const perMin = RS.periodMinutes(selReal);
        const pa = RS.perigeeApogeeKm(selReal);
        const isRFoc = ui.cam.focusRealId === selReal.id;
        const earthP = E.bodyHelio("Earth", nowUtcS).p;
        const earthDistKm = selReal.parent === "Earth" ? E.vLen(rSt.rel) : E.vDist(earthP, rSt.helio);
        const provHtml = window.ORBIT_STANDALONE
          ? `<span>Source: ${selReal.source} · mr-y.dev/research/</span>`
          : `<span>Source: ${selReal.source} · <a href="${meta.researchUrl}" target="_blank" rel="noopener" style="color:var(--ivory);text-decoration:underline;">mr-y.dev/research/</a></span>`;

        realSkyCardHtml = `
          <div class="realsky-card">
            <div style="display:flex;justify-content:space-between;align-items:center;gap:6px;margin-bottom:4px;">
              <span class="realsky-tag">REAL-WORLD SKY // ${selReal.category}</span>
              <button class="btn sm" id="rs-close-sel" style="padding:1px 6px;min-height:auto;">GAME VIEW</button>
            </div>
            <div class="lead-name" style="margin-bottom:4px;">${selReal.name}${selReal.pha ? ` <span class="status-pill crit">PHA</span>` : ""}</div>
            <div class="lead-role">${selReal.note}</div>
            <div class="kv-list" style="margin-bottom:8px;">
              ${selReal.noradId ? `<div class="kv-row"><span class="k">NORAD / COSPAR</span><span class="v">#${selReal.noradId} · ${selReal.cospar || "—"}</span></div>` : `<div class="kv-row"><span class="k">JPL Designation</span><span class="v">${selReal.cospar || selReal.id}</span></div>`}
              <div class="kv-row"><span class="k">Epoch (UTC)</span><span class="v">${selReal.epochUtc || "Live"}</span></div>
              ${selReal.parent === "Earth"
                ? `<div class="kv-row"><span class="k">Live Alt / Speed</span><span class="v ok">${Math.max(0, E.vLen(rSt.rel) - E.BODIES.Earth.r).toFixed(1)} km · ${spd.toFixed(2)} km/s</span></div>
                   <div class="kv-row"><span class="k">Perigee × Apogee</span><span class="v">${pa.periAltKm.toFixed(0)} × ${pa.apoAltKm.toFixed(0)} km</span></div>
                   <div class="kv-row"><span class="k">Period / Inclination</span><span class="v">${perMin.toFixed(1)} min · ${selReal.iDeg.toFixed(2)}°</span></div>`
                : `<div class="kv-row"><span class="k">Helio / Earth Dist</span><span class="v ok">${(E.vLen(rSt.helio) / E.AU_KM).toFixed(3)} AU · ${(earthDistKm / E.AU_KM).toFixed(3)} AU</span></div>
                   <div class="kv-row"><span class="k">Perihelion × Aphelion</span><span class="v">${pa.periAu.toFixed(3)} × ${pa.apoAu.toFixed(3)} AU</span></div>
                   <div class="kv-row"><span class="k">Orbital Speed / Inc</span><span class="v">${spd.toFixed(2)} km/s · ${selReal.iDeg.toFixed(2)}°</span></div>`}
              ${selReal.caDate ? `<div class="kv-row"><span class="k">Close Approach</span><span class="v sig">${selReal.caDate} UTC · ${selReal.caDistAu.toFixed(4)} AU (${selReal.vRelKms.toFixed(1)} km/s)</span></div>` : ""}
              <div class="kv-row"><span class="k">Eccentricity</span><span class="v">${selReal.orbit.e.toFixed(5)}</span></div>
            </div>
            <div class="lead-actions" style="margin-bottom:8px;">
              <button class="btn ${isRFoc ? "signal" : "on"}" id="rs-follow-3d">${isRFoc ? "EXIT 3D FOLLOW" : "FOLLOW REAL TARGET IN 3D"}</button>
            </div>
            <div class="toolbar" style="margin-bottom:6px;">
              ${quickIds.map(([id, lbl]) => `<button class="btn sm ${id === selReal.id ? "on" : ""}" data-rs-jump="${id}">${lbl}</button>`).join("")}
            </div>
            <div class="dim" style="font-size:10px;">${provHtml} · ${meta.liveFetched ? "Live feed" : "Verified baseline"} (${meta.count} objects)</div>
          </div>`;
      } else {
        realSkyCardHtml = `
          <div class="realsky-card" style="padding:8px 10px;">
            <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:5px;">
              <span class="realsky-tag">REAL-WORLD SKY (${RS.getMode()}) · ${meta.count} LIVE</span>
              <span class="dim" style="font-size:10px;">${meta.liveFetched ? "LIVE FEED" : "BAKED BASELINE"}</span>
            </div>
            <div class="toolbar" style="margin-bottom:0;">
              ${quickIds.map(([id, lbl]) => `<button class="btn sm" data-rs-jump="${id}">${lbl}</button>`).join("")}
            </div>
          </div>`;
      }
    }

    // Shared Sky live banner inside TRACK when connected
    let sharedBannerHtml = "";
    if (ui.mp.connected) {
      const topEv = ui.mp.events[0];
      sharedBannerHtml = `
        <div class="shared-banner">
          <div style="display:flex;justify-content:space-between;align-items:center;gap:6px;margin-bottom:3px;">
            <span class="ok"><b>● SHARED SKY (1:1 LIVE)</b> · ${Math.max(1, ui.mp.agencies.length)} AGENCIES</span>
            <button class="btn sm" id="tr-open-net" style="padding:1px 6px;min-height:auto;">LEADERBOARD ▸</button>
          </div>
          <div class="dim" style="font-size:10.5px;">${topEv ? `${topEv.headline}` : `Connected as @${ui.st.agency.id} — first discoveries & cross-agency relay tolls live.`}</div>
        </div>`;
    }

    // Active operations queue
    const activeOps = (ui.st.operations || []).filter(o => !o.completed);
    const pendingDecs = (ui.st.decisions || []).filter(d => !d.resolved);
    const unsoldSci = ui.st.scienceQueue || [];
    const unsoldTotal = unsoldSci.reduce((s, x) => s + (x.amount || 0), 0);

    // Valid operations planner for the currently selected object
    const validOps = validOpsForObj(ui.st, obj);
    if (!ui.selectedOpKind || !validOps.some(v => v.id === ui.selectedOpKind)) {
      ui.selectedOpKind = validOps.length ? validOps[0].id : null;
    }
    const curPlan = ui.selectedOpKind ? E.planOperation(ui.st, ui.selectedOpKind, obj.id, ui.opMode) : null;
    const activeOnThis = activeOps.find(o => o.objId === obj.id);

    // Watchlist (3 real live opportunities from universe)
    const showWatchlist = !ui.wl.dismissed;
    const watchlistItems = showWatchlist ? E.getWatchlist(ui.st) : [];
    const recentEvents = ui.st.events.slice(-5).reverse();
    const warns = (ui.st.warnings || []).slice(0, 2);

    // Build HTML sections cleanly
    let html = realSkyCardHtml + sharedBannerHtml;

    // 1. Unlocked Operation Result + Dossier Reward card
    if (ui.latestRewardCard) {
      const rc = ui.latestRewardCard;
      html += `
        <div class="result-card">
          <div style="display:flex;justify-content:space-between;align-items:center;gap:6px;">
            <span class="rt">✓ ${rc.headline}</span>
            <button class="btn sm" id="rc-dismiss" style="padding:1px 6px;min-height:auto;">×</button>
          </div>
          <div class="rd">${rc.detail}</div>
          ${rc.dossierHtml ? `<div class="dossier-box" style="margin:6px 0 8px;">${rc.dossierHtml}</div>` : ""}
          <div class="toolbar" style="margin-bottom:0;">
            ${unsoldSci.length > 0 ? `<button class="btn sm ok-btn" id="rc-sell-sci">SELL ${unsoldSci.length} SCIENCE PKG (+${fmtMoney(unsoldTotal)})</button>` : ""}
            <button class="btn sm" id="rc-records">OPEN RECORDS</button>
          </div>
        </div>`;
    }

    // 2. Emergent Universe Decisions (optional, simulation-driven)
    for (const d of pendingDecs) {
      html += `
        <div class="decision-card">
          <div class="dt">▲ UNIVERSE ALERT: ${d.title}</div>
          <div class="dd">${d.detail}</div>
          <div class="toolbar" style="margin-bottom:0;">
            <button class="btn sm signal" data-dec-id="${d.id}" data-dec-ch="primary">${d.primaryLabel}</button>
            <button class="btn sm" data-dec-id="${d.id}" data-dec-ch="secondary">${d.secondaryLabel}</button>
            <button class="btn sm" data-dec-id="${d.id}" data-dec-ch="dismiss">IGNORE</button>
          </div>
        </div>`;
    }

    // 3. Active Operations Queue (live progress right in TRACK)
    const isLiveLock = ui.st.clockPolicy === "MULTIPLAYER_REALTIME";
    if (activeOps.length > 0) {
      html += `<div class="op-card"><div class="sec-label" style="margin-bottom:6px;"><span class="sig">ACTIVE OPERATIONS (${activeOps.length})</span><button class="btn sm signal" id="tr-ff-op" ${isLiveLock ? "disabled" : ""}>FINISH NEXT ▸</button></div>`;
      for (const op of activeOps) {
        const rem = Math.max(0, op.endS - ui.st.nowS);
        const pct = Math.min(100, Math.max(4, ((ui.st.nowS - op.startS) / Math.max(1, op.durationS)) * 100));
        html += `<div class="bar-wrap" data-op-bar="${op.id}" style="cursor:pointer;" data-focus="${op.objId}"><div class="bar-fill sig" style="width:${pct.toFixed(1)}%"></div><div class="bar-txt"><span>${op.title} · ${op.objName}</span><span>${fmtDur(rem)}</span></div></div>`;
      }
      html += `</div>`;
    }

    // 4. Plain-Language Lead Card for Selected Object
    html += `
      <div class="lead-card">
        <div class="lead-top">
          <span class="lead-name">${vis}</span>
          <span class="status-pill ${statusCls}">${statusText}</span>
        </div>
        ${obj.discoveredBy ? `<div class="first-disc-badge">★ FIRST OBSERVED BY @${String(obj.discoveredBy).toUpperCase()}</div>` : ""}
        <div class="lead-role">${plainRoleSentence(ui.st, obj)}</div>
        <div class="lead-meta">
          ${elLink.inEclipse ? `◐ In ${gTerm("Eclipse", "Eclipse")}` : "☀ In Sunlight"} · ${elLink.linkOk ? (elLink.viaRelay ? `Via ${gTerm("Relay", elLink.viaRelay)}` : "Direct Signal") : "Signal Blocked"} · ${gTerm("LVL", `Knowledge ${know.level}/4`)}
        </div>
        <div class="lead-actions">
          <button class="btn ${isFocused ? "signal" : "on"}" id="lead-follow">${isFocused ? "EXIT 3D FOLLOW" : "FOLLOW IN 3D"}</button>
          <button class="btn" id="lead-records">DOSSIER &amp; SPECTRA</button>
        </div>
      </div>`;

    // 5. Contextual Operation Planner (target -> capability -> operation -> result)
    html += `<div class="sec-rule" style="margin-top:0;padding-top:10px;">`;
    if (obj.owner === ui.st.agency.id && obj.kind === "PRB") {
      html += `
        <div class="sec-label"><span>SPACECRAFT COMMAND</span><span class="dim">${gTerm("dv", `${Math.round(obj.dv || 0)} m/s`)}</span></div>
        <div class="readout-lines">Owned vehicle ready for maneuvers, orbital transfers, automated mining shuttles, or public relay mode.</div>
        <div class="toolbar">
          <button class="btn on" id="own-trj" style="flex:1;">PLOT TRANSFER</button>
          <button class="btn" id="own-flt" style="flex:1;">FLEET &amp; SHUTTLES</button>
        </div>`;
    } else if (activeOnThis) {
      const rem = Math.max(0, activeOnThis.endS - ui.st.nowS);
      html += `
        <div class="sec-label"><span class="sig">OPERATION IN PROGRESS</span><span class="dim">ETA ${fmtDur(rem)}</span></div>
        <div class="readout-lines"><strong>${activeOnThis.title}</strong> via ${activeOnThis.actorName}. Watch the orange lock beam in 3D${isLiveLock ? " (live 1:1 clock active)." : " or finish now."}</div>
        <button class="btn cta" id="insp-ff-op" ${isLiveLock ? "disabled" : ""}>${isLiveLock ? `LIVE 1:1 IN PROGRESS (${fmtDur(rem)})` : `FAST-FORWARD TO COMPLETION (${fmtDur(rem)}) ▸`}</button>`;
    } else if (validOps.length > 0 && curPlan && curPlan.ok) {
      const opKindLabels = validOps.map(v => `<button class="btn sm ${ui.selectedOpKind === v.id ? "on" : ""}" data-pick-op="${v.id}">${v.label}</button>`).join("");
      const showModeToggle = ["observe", "survey", "service", "mine", "salvage", "sample", "map_moon"].includes(ui.selectedOpKind);
      const fastLbl = (ui.selectedOpKind === "observe" || ui.selectedOpKind === "survey") ? "Fast Scan" : "Standard Ops";
      const deepLbl = (ui.selectedOpKind === "observe" || ui.selectedOpKind === "survey") ? "Deep Survey (+35%)" : "High-Yield (+35%)";
      const feeStr = curPlan.fee > 0 ? `COST ${fmtMoney(curPlan.fee)}` : "$0 LOCAL";
      const payStr = curPlan.estPayout > 0 ? ` · EST +${fmtMoney(curPlan.estPayout)}` : "";
      html += `
        <div class="sec-label"><span>ORBITAL OPERATION</span><span class="dim">${curPlan.actorName}</span></div>
        <div class="toolbar" style="margin-bottom:6px;">${opKindLabels}</div>
        ${showModeToggle ? `
          <div class="seg-strip">
            <button id="mode-std" class="${ui.opMode === "standard" ? "on" : ""}">${fastLbl}</button>
            <button id="mode-deep" class="${ui.opMode === "deep" ? "on" : ""}">${deepLbl}</button>
          </div>` : ""}
        <div class="readout-lines">
          <div><strong>${curPlan.title}</strong> · Duration ~<strong>${fmtDur(curPlan.durationS)}</strong></div>
          <div>${curPlan.note}</div>
        </div>
        <button class="btn cta" id="insp-start-op" ${curPlan.canAfford ? "" : "disabled"}>${curPlan.title} · ${feeStr}${payStr}</button>`;
    } else {
      html += `
        <div class="sec-label"><span>STATION / TARGET STATUS</span></div>
        <div class="readout-lines">${obj.owner === ui.st.agency.id ? "Station supplies are topped up. Manage solar arrays, refineries, and shipyards in AGENCY." : "View full records or pick another tracked body in 3D."}</div>
        <button class="btn" id="open-ag-btn" style="width:100%;">OPEN AGENCY</button>`;
    }
    html += `</div>`;

    // 6. Collapsible Technical Telemetry (with tappable glossary terms + 20-physics readouts!)
    const wxInfo = ui.st.weather || { f107: 115, kp: 2.2, stormLevel: "QUIET", dragMult: 1.0 };
    const spinInfo = P ? P.analyzeObjectSpin(obj) : { status: "NOMINAL", safeToDock: true };
    const j2Info = P ? P.computeJ2Rates(obj.orbit) : { dLanDegDay: 0 };
    html += `
      <details class="tech-drawer" id="tech-drawer" ${ui.techOpen ? "open" : ""}>
        <summary><span>TECHNICAL TELEMETRY &amp; ORBIT</span><span>${ui.techOpen ? "▾" : "▸"}</span></summary>
        <div class="tech-inner">
          <div class="kv-list" style="margin-bottom:0;">
            <div class="kv-row"><span class="k">Class</span><span class="v">${gTerm(obj.kind, `${obj.kind} · ${E.KIND_NAMES[obj.kind]}`)}</span></div>
            <div class="kv-row"><span class="k">Altitude</span><span class="v" id="kv-alt">${altKm >= 1e6 ? (altKm / E.AU_KM).toFixed(3) + " AU" : altKm.toFixed(1) + " km"}</span></div>
            <div class="kv-row"><span class="k">Orbital speed</span><span class="v" id="kv-vel">${velKmS.toFixed(2)} km/s</span></div>
            <div class="kv-row"><span class="k">Period / Ecc / Inc</span><span class="v">${perH > 0 ? perH.toFixed(1) + "h" : "HYP"} · e=${obj.orbit.e.toFixed(3)} · i=${(obj.orbit.i * E.RAD2DEG).toFixed(1)}°</span></div>
            <div class="kv-row"><span class="k">${gTerm("LT", "One-way light-time")}</span><span class="v" id="kv-lt">${lt < 120 ? lt.toFixed(1) + " s" : (lt / 60).toFixed(2) + " min"}</span></div>
            <div class="kv-row"><span class="k">${gTerm("Sigma", "Orbit sigma")}</span><span class="v">${know.sigma.toFixed(1)} km</span></div>
            <div class="kv-row"><span class="k">${gTerm("J2", "J2 precession")} / Spin</span><span class="v ${spinInfo.safeToDock ? "" : "sig"}">${j2Info.dLanDegDay.toFixed(2)}°/d · ${spinInfo.status}</span></div>
            <div class="kv-row"><span class="k">${gTerm("Kp", "Space weather")}</span><span class="v ${wxInfo.kp >= 5.5 ? "sig" : ""}">F10.7 ${Math.round(wxInfo.f107)} · Kp ${wxInfo.kp.toFixed(1)} (${wxInfo.dragMult.toFixed(1)}x drag)</span></div>
            <div class="kv-row"><span class="k">RF Telemetry</span><span class="v ${elLink.linkOk ? (elLink.viaRelay ? "ok" : "") : "sig"}" id="insp-link">${elLink.linkLabel}</span></div>
            <div class="kv-row"><span class="k">Bus integrity</span><span class="v ${obj.health < 75 ? "sig" : ""}">${Math.round(obj.health)}%</span></div>
          </div>
        </div>
      </details>`;

    // 7. Optional Shift-B Live Opportunities Watchlist
    if (showWatchlist && watchlistItems.length > 0) {
      html += `
        <div class="watchlist-box">
          <div class="wl-head">
            <span>SHIFT B // LIVE OPPORTUNITIES (OPTIONAL)</span>
            <button class="btn sm" id="wl-hide" style="padding:1px 6px;min-height:auto;font-size:10px;">HIDE</button>
          </div>
          <div class="wl-steps">
            <span class="wl-step ${ui.wl.stepFollow ? "done" : ""}">${ui.wl.stepFollow ? "✓" : "1."} Follow in 3D</span>
            <span>→</span>
            <span class="wl-step ${ui.wl.stepOp ? "done" : ""}">${ui.wl.stepOp ? "✓" : "2."} Run an Operation</span>
            <span>→</span>
            <span class="wl-step ${ui.wl.stepContractOrCmd ? "done" : ""}">${ui.wl.stepContractOrCmd ? "✓" : "3."} Contract / Command</span>
          </div>
          ${watchlistItems.map((it, i) => {
            const btnLbl = it.action === "contract" ? (it.ready ? "CLAIM" : (it.accepted ? "FOCUS" : "ACCEPT")) : "FOCUS";
            return `
            <div class="wl-item">
              <div style="min-width:0;">
                <div class="wt">${it.title} <span class="ok">${it.payout}</span></div>
                <div class="ws">${it.sub}</div>
              </div>
              <button class="btn sm on" data-wl-idx="${i}">${btnLbl}</button>
            </div>`;
          }).join("")}
        </div>`;
    }

    // 8. Station Log (with explicit HISTORICAL tag on Year-0 warmup events!)
    const hasHist = recentEvents.some(e => e.historical);
    html += `
      <div class="sec-rule">
        <div class="sec-label"><span>STATION LOG</span><span class="dim">${ui.st.events.length} ENTRIES</span></div>
        ${hasHist ? `<div class="dim" style="font-size:11px;margin-bottom:6px;">Entries marked <b>[HISTORICAL]</b> occurred during the 12 months before your shift began.</div>` : ""}
        ${warns.map(w => `<div class="ev-row" style="cursor:pointer;border-color:var(--signal);" data-focus="${w.objA}"><div class="h sig">[${gTerm("TCA", "TCA CONJUNCTION")}] ${w.nameA} / ${w.nameB}</div><div class="d">Miss ${w.missKm.toFixed(1)} km · Tap to inspect in 3D</div></div>`).join("")}
        ${recentEvents.map(ev => `<div class="ev-row ${ev.historical ? "hist" : ""}" ${ev.objId ? `style="cursor:pointer;" data-focus="${ev.objId}"` : ""}><div class="h ${ev.kind === "COLLISION" ? "crit" : (ev.kind === "GRAVITY" || ev.kind === "INTERSTELLAR" ? "sig" : "")}">${ev.historical ? `<span class="hist-tag">HISTORICAL</span>` : ""}#${ev.seq} ${ev.headline}</div><div class="d">${ev.detail}</div></div>`).join("")}
      </div>`;

    insp.innerHTML = html;

    // Bind Real-World Sky & Shared Sky banner controls inside inspector
    const rsCloseSel = document.getElementById("rs-close-sel");
    if (rsCloseSel) rsCloseSel.onclick = () => {
      ui.selectedRealId = null;
      if (ui.cam.focusRealId) V3.exitFocus(ui.cam);
      if (RS && RS.isOnly()) RS.setMode("OVERLAY");
      renderAll();
    };
    const rsFollow = document.getElementById("rs-follow-3d");
    if (rsFollow && selReal) rsFollow.onclick = () => {
      if (ui.cam.focusRealId === selReal.id) { V3.exitFocus(ui.cam); renderAll(); }
      else focusRealSkyObj(selReal.id);
    };
    insp.querySelectorAll("[data-rs-jump]").forEach(btn => {
      btn.onclick = () => focusRealSkyObj(btn.getAttribute("data-rs-jump"));
    });
    const trOpenNet = document.getElementById("tr-open-net");
    if (trOpenNet) trOpenNet.onclick = () => navigateTo("network");

    // Bind handlers inside inspector
    const rcDis = document.getElementById("rc-dismiss");
    if (rcDis) rcDis.onclick = () => { ui.latestRewardCard = null; updateTrackInspector(); };
    const rcSell = document.getElementById("rc-sell-sci");
    if (rcSell) rcSell.onclick = () => {
      const r = E.sellScienceQueue(ui.st);
      if (r.ok) { A.playSignal(); saveState(true); setMsg(r.msg); renderAll(); }
    };
    const rcRec = document.getElementById("rc-records");
    if (rcRec) rcRec.onclick = () => navigateTo("spectra");

    insp.querySelectorAll("[data-dec-id]").forEach(btn => {
      btn.onclick = () => {
        const res = E.resolveDecision(ui.st, Number(btn.getAttribute("data-dec-id")), btn.getAttribute("data-dec-ch"));
        A.playSignal(); saveState(); setMsg(res.msg);
        if (res.openApp === "traject" && res.visitorId) {
          ui.trajectDest = "VISITOR"; ui.trajectVisitorId = res.visitorId;
          navigateTo("traject");
        } else if (res.focusId) {
          focusSelectedInTrack(res.focusId);
        } else {
          renderAll();
        }
      };
    });

    const trFf = document.getElementById("tr-ff-op");
    if (trFf) trFf.onclick = fastForwardNextOp;
    const inspFf = document.getElementById("insp-ff-op");
    if (inspFf) inspFf.onclick = fastForwardNextOp;

    document.getElementById("lead-follow").onclick = () => {
      if (isFocused) { V3.exitFocus(ui.cam); renderTrack(document.getElementById("workspace")); updateChrome(true); }
      else focusSelectedInTrack(obj.id);
    };
    document.getElementById("lead-records").onclick = () => navigateTo(obj.kind === "AST" || obj.kind === "UNID" ? "spectra" : "catlog");

    const ownTrj = document.getElementById("own-trj");
    if (ownTrj) ownTrj.onclick = () => { ui.selectedProbeId = obj.id; navigateTo("traject"); };
    const ownFlt = document.getElementById("own-flt");
    if (ownFlt) ownFlt.onclick = () => { ui.selectedProbeId = obj.id; navigateTo("flight"); };
    const openAg = document.getElementById("open-ag-btn");
    if (openAg) openAg.onclick = () => navigateTo("agency");

    insp.querySelectorAll("[data-pick-op]").forEach(b => {
      b.onclick = () => { A.playClick(); ui.selectedOpKind = b.getAttribute("data-pick-op"); updateTrackInspector(); };
    });
    const mStd = document.getElementById("mode-std");
    if (mStd) mStd.onclick = () => { A.playClick(); ui.opMode = "standard"; updateTrackInspector(); };
    const mDeep = document.getElementById("mode-deep");
    if (mDeep) mDeep.onclick = () => { A.playClick(); ui.opMode = "deep"; updateTrackInspector(); };
    const btnStart = document.getElementById("insp-start-op");
    if (btnStart && ui.selectedOpKind) btnStart.onclick = () => startOp(ui.selectedOpKind, obj.id, ui.opMode);

    const td = document.getElementById("tech-drawer");
    if (td) td.ontoggle = () => { ui.techOpen = td.open; };

    const wlHide = document.getElementById("wl-hide");
    if (wlHide) wlHide.onclick = () => { A.playClick(); ui.wl.dismissed = true; saveWatchlistPrefs(); updateTrackInspector(); };
    insp.querySelectorAll("[data-wl-idx]").forEach(btn => {
      btn.onclick = () => {
        const it = watchlistItems[Number(btn.getAttribute("data-wl-idx"))];
        if (!it) return;
        if (it.action === "contract" && it.contractId) {
          if (it.ready) { navigateTo("agency"); return; }
          const c = ui.st.agency.contracts.find(x => x.id === it.contractId);
          if (c && !c.accepted) { c.accepted = true; saveState(); }
        }
        focusSelectedInTrack(it.objId);
      };
    });

    insp.querySelectorAll("[data-focus]").forEach(el => {
      el.onclick = () => focusSelectedInTrack(Number(el.getAttribute("data-focus")));
    });
  }

  // ---- APP 2: CATLOG ----
  function renderCatlog(ws) {
    ws.className = "sub-workspace split-wide";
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
    const ops = validOpsForObj(ui.st, obj);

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
          ${obj.discoveredBy ? `<div class="first-disc-badge">★ FIRST OBSERVED BY @${String(obj.discoveredBy).toUpperCase()}</div>` : ""}
          <div class="readout-lines">${plainRoleSentence(ui.st, obj)}</div>
          <div class="kv-list">
            <div class="kv-row"><span class="k">${gTerm("LVL", "Knowledge")}</span><span class="v">LVL ${know.level}/4</span></div>
            <div class="kv-row"><span class="k">First Observed By</span><span class="v ${obj.discoveredBy ? "ok" : "dim"}">${obj.discoveredBy ? `@${String(obj.discoveredBy).toUpperCase()}` : "Unclaimed (+$150k Shared Sky Bonus)"}</span></div>
            <div class="kv-row"><span class="k">Transponder</span><span class="v">${obj.transponder || "Passive"}</span></div>
          </div>
          <div class="dossier-box">${getDossier(obj)}</div>
          <button class="btn cta" id="c-zoom" style="margin-bottom:10px;">FOLLOW TARGET IN 3D</button>
          <div class="toolbar" id="cat-ops"></div>
        </div>
      </aside>`;

    const bar = document.getElementById("cat-bar");
    const inp = document.createElement("input");
    inp.className = "search"; inp.placeholder = "Search UNID, WREN, AST, Jupiter..."; inp.value = ui.catSearch;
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
      const discTag = r.discoveredBy ? ` <span class="ok" style="font-size:10px;">[@${String(r.discoveredBy).toUpperCase()}]</span>` : "";
      tr.innerHTML = `<td>${r.id}</td><td class="${r.kind === "UNID" ? "sig" : ""}">${vn}${discTag}</td><td>${cls}</td><td>${E.BODIES[r.orbit.parent].name}</td><td>${Math.round(r.orbit.a).toLocaleString()}</td><td>${r.orbit.e.toFixed(4)}</td><td>${rk.level}</td><td>${Math.round(r.health)}%</td>`;
      tr.onclick = () => { ui.selectedObjId = r.id; ui.selectedOpKind = null; renderCatlog(ws); };
      tr.ondblclick = () => focusSelectedInTrack(r.id);
      tbody.appendChild(tr);
    }
    document.getElementById("c-zoom").onclick = () => focusSelectedInTrack(obj.id);
    const opBar = document.getElementById("cat-ops");
    for (const op of ops) {
      const pl = E.planOperation(ui.st, op.id, obj.id, "standard");
      const b = document.createElement("button");
      b.className = "btn sm";
      b.textContent = `${op.label.toUpperCase()}${pl.ok ? (pl.fee > 0 ? ` (${fmtMoney(pl.fee)})` : " ($0)") : ""}`;
      b.onclick = () => { if (startOp(op.id, obj.id, "standard")) focusSelectedInTrack(obj.id); };
      opBar.appendChild(b);
    }
  }

  // ---- APP 3: FLIGHT ----
  function renderFlight(ws) {
    ws.className = "sub-workspace split-flt";
    const fleet = ui.st.objects.filter(o => o.alive && o.owner === ui.st.agency.id);
    const prb = fleet.find(o => o.id === ui.selectedProbeId) || fleet[0];
    if (prb) ui.selectedProbeId = prb.id;
    const eP = E.bodyHelio("Earth", ui.st.nowS).p;
    const pS = prb ? E.objHelio(prb.orbit, ui.st.nowS) : { p: [0, 0, 0], v: [0, 0, 0] };
    const pPos = prb && P ? P.resolveObjectHelio(prb, ui.st.nowS) : pS.p;
    const lt = prb ? E.vDist(eP, pPos) / E.C_KM_S : 0;
    const activeOps = (ui.st.operations || []).filter(o => !o.completed);
    const risks = P ? P.forecastOfflineRisks(ui.st, 24) : { level: "LOW", items: [] };
    const activeTr = prb ? (ui.st.transfers || []).find(t => !t.completed && t.probeId === prb.id) : null;
    const mccCost = activeTr && P ? P.estimateMccDv(activeTr, ui.st.nowS) : 0;
    const localStn = prb ? ui.st.objects.find(o => o.alive && o.kind === "STN" && o.orbit.parent === prb.orbit.parent && (o.modules?.depotKg || 0) > 100) : null;
    const batPct = prb ? Math.round(((prb.batteryWh ?? 1100) / Math.max(1, prb.batteryCapWh || 1200)) * 100) : 100;

    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">FLIGHT // FLEET</span><span class="meta">${fleet.length} ACTIVE</span></div>
        <div class="pane-body">
          <div id="flt-list"></div>
          <div class="sec-rule">
            <div class="sec-label"><span>24h OFFLINE RISK FORECAST</span><span class="${risks.level === "HIGH" ? "crit" : (risks.level === "MED" ? "sig" : "ok")}">${risks.level} (${risks.items.length})</span></div>
            ${risks.items.length === 0 ? `<div class="dim" style="font-size:11px;">No battery, radiation, or conjunction risks forecast in next 24h.</div>` : risks.items.slice(0, 4).map(r => `<div class="ev-row" style="padding:6px 8px;"><div class="h sig">${r.title || r.kind}</div><div class="d">${r.detail || r.msg}</div></div>`).join("")}
          </div>
        </div>
      </section>
      <section class="pane">
        <div class="pane-head"><span class="title">COMMAND &amp; AUTONOMOUS RULES</span><span class="meta">${prb ? prb.designation : "NONE"}</span></div>
        <div class="pane-body">
          ${prb ? `
            <div class="insp-header"><span class="obj-name">${prb.designation}</span><span class="obj-status ${prb.inSafeMode || prb.radFault ? "warn" : "ok"}">${prb.inSafeMode ? "▲ SAFE MODE" : "● LINK UP"}</span></div>
            <div class="readout-lines">${plainRoleSentence(ui.st, prb)}</div>
            <div class="kv-list">
              <div class="kv-row"><span class="k">Orbit / Prop / Power</span><span class="v">${E.BODIES[prb.orbit.parent].name} · ${prb.prop || "Biprop"} / ${prb.powerSource || "Solar"}</span></div>
              <div class="kv-row"><span class="k">Radiation / Heat Shield</span><span class="v ${prb.radFault ? "crit" : ""}">${(prb.radDoseKrad || 0).toFixed(1)} krad (${Math.round((prb.radHardening || 0.35) * 100)}%) · TPS ${Math.round(prb.heatShieldKg || 0)} kg</span></div>
              <div class="kv-row"><span class="k">${gTerm("LT", "One-way light-time")}</span><span class="v">${lt < 120 ? lt.toFixed(1) + " s" : (lt / 60).toFixed(1) + " min"}</span></div>
            </div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100, (prb.dv || 0) / 150)}%"></div><div class="bar-txt"><span>PROPELLANT ${gTerm("dv", "DELTA-V")}</span><span>${Math.round(prb.dv || 0)} m/s</span></div></div>
            <div class="bar-wrap"><div class="bar-fill ${batPct < 30 ? "sig" : "ok"}" style="width:${batPct}%"></div><div class="bar-txt"><span>BATTERY / BUS HEALTH</span><span>${batPct}% Bat · ${Math.round(prb.health)}% Bus</span></div></div>
            <div class="sec-rule">
              <div class="sec-label"><span>AUTONOMOUS FLIGHT RULES (RUN OFFLINE)</span></div>
              <div id="auto-rules" style="display:flex;flex-direction:column;gap:5px;margin-bottom:12px;"></div>
              <div class="toolbar">
                <button class="btn on" id="fl-zoom">FOLLOW IN 3D</button>
                <button class="btn" id="fl-trj">PLOT TRANSFER</button>
                <button class="btn" id="fl-evade">EVASION (+12 m/s)</button>
                <button class="btn" id="fl-rel">${prb.isRelay ? "RELAY: ON" : "ENABLE RELAY"}</button>
                ${activeTr && !activeTr.mccDone && mccCost > 1 ? `<button class="btn signal" id="fl-mcc">SEND ${gTerm("MCC", "MCC")} (${Math.round(mccCost)} m/s)</button>` : ""}
                ${localStn ? `<button class="btn ok-btn" id="fl-refuel">${gTerm("ISRU", "REFUEL")} @ ${localStn.designation}</button>` : ""}
                ${prb.inSafeMode || prb.radFault ? `<button class="btn signal" id="fl-reboot">REBOOT SAFE MODE</button>` : ""}
                <button class="btn" id="fl-coop">LINK PARTNER PROBE</button>
              </div>
            </div>
            <div class="sec-rule">
              <div class="sec-label"><span>AUTOMATED MINING SHUTTLE LOOPS (OFFLINE HAULS)</span><span class="dim">${(ui.st.shuttleLoops || []).filter(s => s.active).length} ACTIVE</span></div>
              <div class="toolbar" id="flt-shuttle-bar" style="margin-bottom:8px;"></div>
              <div id="flt-shuttles" style="margin-bottom:10px;"></div>
            </div>
            <div class="sec-rule">
              <div class="sec-label"><span>ACTIVE OPERATIONS &amp; SIGNAL QUEUE</span><span class="dim">${activeOps.length} OPS · ${(ui.st.cmdQueue || []).filter(c => !c.executed).length} SIGNALS</span></div>
              <div id="flt-ops" style="margin-bottom:10px;"></div>
              <div id="flt-cmds" style="margin-bottom:10px;"></div>
              <div class="sec-label"><span>INTERPLANETARY TRANSFERS</span><span class="dim">${ui.st.transfers.length}</span></div>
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
      if (!prb.autonomy) prb.autonomy = P ? P.defaultAutonomy() : { autoCapture: true, autoSurvey: true, autoMinePt: true, autoEvade: true, autoSafeMode: true, autoMcc: true };
      for (const [k, txt] of [
        ["autoCapture",  "AUTO_CAPTURE_BURN — Orbit insertion on planetary arrival"],
        ["autoMcc",      "AUTO_MID_COURSE_CORRECTION — Cancel burn dispersion en route"],
        ["autoSurvey",   "AUTO_SURVEY_ON_ARRIVAL — Spectral & optical scan at rendezvous"],
        ["autoMinePt",   "AUTO_MINE_AND_FLAG_PLATINUM — Flag metallic ore >= 100 ppm Pt"],
        ["autoEvade",    "AUTO_EVADE_CONJUNCTION — 12 m/s burn if debris miss < 5 km"],
        ["autoSafeMode", "AUTO_LOW_POWER_SAFE_MODE — Protect reserve power in eclipse"],
      ]) {
        const lbl = document.createElement("label");
        lbl.style.cursor = "pointer";
        lbl.innerHTML = `<input type="checkbox" ${prb.autonomy[k] !== false ? "checked" : ""}> <span>${txt}</span>`;
        lbl.querySelector("input").onchange = ev => {
          prb.autonomy[k] = ev.target.checked;
          A.playClick();
          saveState();
          setMsg(`${prb.designation}: ${k} ${ev.target.checked ? "ARMED" : "DISARMED"}.`);
          renderAll();
        };
        rulesEl.appendChild(lbl);
      }
      document.getElementById("fl-zoom").onclick = () => focusSelectedInTrack(prb.id);
      document.getElementById("fl-trj").onclick = () => navigateTo("traject");
      document.getElementById("fl-evade").onclick = () => {
        const res = E.queueCommand(ui.st, prb.id, "EVADE", { dv1: 12 });
        markStep("stepContractOrCmd"); A.playSignal();
        saveState(); setMsg(res.msg); renderAll();
      };
      document.getElementById("fl-rel").onclick = () => {
        const res = E.queueCommand(ui.st, prb.id, "TOGGLE_RELAY", {});
        markStep("stepContractOrCmd"); A.playSignal();
        if (ui.mp.connected && res.immediate) mpPushOwnFleet();
        saveState(); setMsg(res.msg); renderAll();
      };
      const mccBtn = document.getElementById("fl-mcc");
      if (mccBtn) mccBtn.onclick = () => { const res = E.queueCommand(ui.st, prb.id, "MCC", {}); A.playSignal(); saveState(); setMsg(res.msg); renderAll(); };
      const refBtn = document.getElementById("fl-refuel");
      if (refBtn && localStn && P) refBtn.onclick = () => { const res = P.refuelCraftAtStation(ui.st, prb.id, localStn.id); A.playSignal(); saveState(); setMsg(res.msg); renderAll(); };
      const rebBtn = document.getElementById("fl-reboot");
      if (rebBtn) rebBtn.onclick = () => { const res = E.queueCommand(ui.st, prb.id, "SAFE_RECOVER", {}); A.playSignal(); saveState(); setMsg(res.msg); renderAll(); };
      document.getElementById("fl-coop").onclick = () => {
        const riv = ui.st.objects.find(o => o.alive && o.kind === "PRB" && o.owner !== ui.st.agency.id);
        if (riv) {
          const rLt = E.vDist(eP, E.objHelio(riv.orbit, ui.st.nowS).p) / E.C_KM_S;
          ui.st.agency.funds += 40000; A.playSignal(); saveState();
          setMsg(`Linked with ${riv.designation} (${riv.owner}), 1-way LT ${rLt.toFixed(1)} s (+$40k).`);
          renderAll();
        }
      };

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
          opt.value = s.id; opt.textContent = `${s.designation} (Ref:${s.modules?.refinery || 0})`;
          if (s.id === ui.shuttleStnId) opt.selected = true;
          selStn.appendChild(opt);
        }
        selStn.onchange = () => { ui.shuttleStnId = Number(selStn.value); };
        const btnSh = document.createElement("button");
        btnSh.className = "btn sm on"; btnSh.textContent = "ASSIGN SHUTTLE LOOP";
        btnSh.onclick = () => {
          const r = E.createShuttleLoop(ui.st, prb.id, ui.shuttleAstId, ui.shuttleStnId);
          if (r.ok) { markStep("stepContractOrCmd"); A.playSignal(); }
          saveState(); setMsg(r.msg); renderAll();
        };
        shBar.append(selAst, selStn, btnSh);
      } else if (shBar) {
        shBar.innerHTML = `<span class="dim">Build/own an orbital station in AGENCY to receive automated mining shuttles.</span>`;
      }
      if (shList) {
        const loops = (ui.st.shuttleLoops || []).filter(s => s.active);
        const bon = E.staffBonuses(ui.st);
        shList.innerHTML = loops.length === 0
          ? `<div class="dim" style="font-size:11.5px;">No automated shuttle loops active. Assigned rigs haul ~${Math.round(2500 * bon.shuttleMult).toLocaleString()} kg/day offline until the vein depletes.</div>`
          : loops.map(lp => `<div class="ev-row" style="display:flex;justify-content:space-between;align-items:center;gap:8px;"><div><div class="h">LOOP#${lp.id} ${lp.probeName}: ${lp.astName} ↔ ${lp.stnName}</div><div class="d">Hauled ${Math.round(lp.totalKg).toLocaleString()} kg · Revenue +${fmtMoney(lp.totalRev)}</div></div><button class="btn sm" data-stop-sh="${lp.id}">STOP</button></div>`).join("");
        shList.querySelectorAll("[data-stop-sh]").forEach(btn => {
          btn.onclick = () => { E.cancelShuttleLoop(ui.st, Number(btn.getAttribute("data-stop-sh"))); A.playClick(); saveState(); setMsg("Shuttle loop halted."); renderAll(); };
        });
      }

      const opsEl = document.getElementById("flt-ops");
      if (opsEl) {
        opsEl.innerHTML = activeOps.length === 0
          ? `<div class="dim" style="font-size:11.5px;">No active orbital operations. Select any target in TRACK to start one.</div>`
          : activeOps.map(op => {
            const rem = Math.max(0, op.endS - ui.st.nowS);
            const pct = Math.min(100, Math.max(4, ((ui.st.nowS - op.startS) / Math.max(1, op.durationS)) * 100));
            return `<div class="bar-wrap"><div class="bar-fill sig" style="width:${pct}%"></div><div class="bar-txt"><span>${op.title} · ${op.objName} (${op.actorName})</span><span>ETA ${fmtDur(rem)}</span></div></div>`;
          }).join("");
      }

      const cmds = (ui.st.cmdQueue || []).filter(c => !c.executed);
      const cmdEl = document.getElementById("flt-cmds");
      if (cmdEl) {
        cmdEl.innerHTML = cmds.length === 0
          ? `<div class="dim" style="font-size:11.5px;">No delayed light-time signals in flight.</div>`
          : cmds.map(c => {
            const rem = Math.max(0, Math.ceil(c.deliverAtS - ui.st.nowS));
            const pct = Math.min(100, Math.max(4, (1 - rem / Math.max(1, c.lt)) * 100));
            return `<div class="bar-wrap"><div class="bar-fill sig" style="width:${pct}%"></div><div class="bar-txt"><span>SIG#${c.id} ${c.kind} → Probe #${c.probeId}</span><span>ETA ${fmtDur(rem)}</span></div></div>`;
          }).join("");
      }

      const trEl = document.getElementById("flt-tr");
      trEl.innerHTML = ui.st.transfers.length === 0
        ? `<div class="dim">No interplanetary transfers queued. Open TRANSFERS to plot one.</div>`
        : ui.st.transfers.map(tr => {
          const remD = Math.max(0, (tr.arriveS - ui.st.nowS) / E.DAY_S);
          const pct = tr.completed ? 100 : Math.min(100, Math.max(2, (1 - remD / Math.max(0.1, (tr.arriveS - tr.departS) / E.DAY_S)) * 100));
          return `<div class="bar-wrap"><div class="bar-fill ${tr.completed ? "ok" : "sig"}" style="width:${pct}%"></div><div class="bar-txt"><span>TR#${tr.id} → ${E.BODIES[tr.destBody].name}</span><span>${tr.completed ? "ARRIVED" : `ETA ${remD.toFixed(1)}d`}</span></div></div>`;
        }).join("");
    }
  }

  // ---- APP 4: TRAJECT ----
  function renderTraject(ws) {
    ws.className = "sub-workspace split-ref";
    const visitors = ui.st.objects.filter(o => o.alive && o.orbit.e >= 1.0 && o.orbit.parent === "Sun");
    const activeVisitor = ui.trajectDest === "VISITOR"
      ? (visitors.find(v => v.id === ui.trajectVisitorId) || visitors[0] || null) : null;
    if (ui.trajectDest === "VISITOR" && !activeVisitor) ui.trajectDest = "Jupiter";

    const dest = ui.trajectDest;
    const isSlingshot = dest === "SLINGSHOT";
    const isVisitor = dest === "VISITOR" && activeVisitor != null;
    const isLocal = dest === "Earth" || dest === "Moon";
    const parent = isLocal ? "Earth" : "Sun";
    const r1 = isLocal ? 6820 : E.BODIES.Earth.orbit.a;

    let r2, plan, titleLbl, destBodyActual;
    if (isSlingshot) {
      const leg1 = E.hohmann("Sun", E.BODIES.Earth.orbit.a, E.BODIES.Mars.orbit.a);
      const directJup = E.hohmann("Sun", E.BODIES.Earth.orbit.a, E.BODIES.Jupiter.orbit.a);
      r2 = E.BODIES.Jupiter.orbit.a; destBodyActual = "Jupiter"; titleLbl = "MARS SLINGSHOT → JUPITER";
      plan = {
        parent: "Sun", r1, r2,
        dv1: Math.round(leg1.dv1 * 1.18), dv2: Math.round(directJup.dv2 * 0.72),
        total: Math.round(leg1.dv1 * 1.18 + directJup.dv2 * 0.72),
        tof: Math.round(leg1.tof + directJup.tof * 0.88),
        aT: 0.5 * (r1 + r2), eT: Math.abs(r2 - r1) / (r1 + r2),
        savedDv: Math.round(directJup.total - (leg1.dv1 * 1.18 + directJup.dv2 * 0.72)),
      };
    } else if (isVisitor) {
      const vState = E.objHelio(activeVisitor.orbit, ui.st.nowS);
      const vDistSun = Math.max(0.5 * E.AU_KM, Math.min(8 * E.AU_KM, E.vLen(vState.p)));
      const h = E.hohmann("Sun", r1, vDistSun);
      r2 = vDistSun; destBodyActual = "Sun"; titleLbl = `INTERCEPT ${activeVisitor.designation}`;
      plan = {
        parent: "Sun", r1, r2,
        dv1: Math.round(h.dv1 + 1400), dv2: Math.round(h.dv2 + 900),
        total: Math.round(h.dv1 + h.dv2 + 2300),
        tof: Math.max(14 * E.DAY_S, Math.round(h.tof * 0.65)), aT: h.aT, eT: h.eT,
      };
    } else {
      r2 = dest === "Earth" ? 42164 : (dest === "Moon" ? 384400 : E.BODIES[dest].orbit.a);
      destBodyActual = dest;
      titleLbl = dest === "Earth" ? "EARTH GEO" : E.BODIES[dest].name.toUpperCase();
      if (!isLocal && P && dest !== "Ceres") {
        const pk = P.computePorkchopGrid("Earth", dest, ui.st.nowS, 10, 8);
        const bp = pk && pk.bestPlan;
        plan = bp ? { parent: "Sun", r1, r2, dv1: bp.dv1, dv2: bp.dv2, total: bp.totalDv, tof: bp.tofS, aT: 0.5 * (r1 + r2), eT: Math.abs(r2 - r1) / (r1 + r2), vInfArrKmS: bp.vInfArrKmS || 3.2, transferOrbit: bp.transferOrbit, isLambert: true } : E.hohmann(parent, r1, r2);
      } else {
        plan = E.hohmann(parent, r1, r2);
      }
    }

    const prb = findObj(ui.selectedProbeId) || ui.st.objects.find(o => o.alive && o.owner === ui.st.agency.id && o.kind === "PRB");
    const mn = ui.maneuverNode;
    const supportsAero = P && (destBodyActual === "Mars" || destBodyActual === "Venus" || destBodyActual === "Jupiter" || destBodyActual === "Saturn");
    const aeroActive = Boolean(supportsAero && ui.trajectUseAero);
    const aeroCorridor = supportsAero ? P.planAerobrakingCorridor(destBodyActual, plan.vInfArrKmS || 3.2, prb?.heatShieldKg || 150) : null;

    function computePerturbed() {
      const mu = E.BODIES[parent].mu;
      const vDepBase = Math.sqrt(mu * (2 / r1 - 1 / plan.aT));
      const orb = E.stateToKepler(parent, [r1, 0, 0], [mn.rad / 1000, vDepBase + mn.pro / 1000, mn.nrm / 1000], ui.st.nowS);
      const effDv1 = Math.max(50, plan.dv1 + mn.pro * 0.6 + Math.hypot(mn.nrm, mn.rad));
      const effDv2 = aeroActive ? 0 : plan.dv2;
      const effTotal = effDv1 + effDv2;
      const periKm = orb.e < 1 ? orb.a * (1 - orb.e) : Math.abs(orb.a) * (orb.e - 1);
      const apoKm = orb.e >= 1 ? Infinity : orb.a * (1 + orb.e);
      return { orb, effDv1, effDv2, effTotal, periKm, apoKm };
    }
    const pert = computePerturbed();
    const canCap = prb && (prb.dv || 0) >= pert.effTotal;
    const canFly = prb && (prb.dv || 0) >= pert.effDv1;

    ws.innerHTML = `
      <section class="pane viewport-pane">
        <div class="pane-head"><span class="title">TRAJECT // ${gTerm("Hohmann", "TRANSFER PLANNER")}</span><span class="meta">${E.BODIES[parent].name.toUpperCase()} FRAME</span></div>
        <div class="pane-body flush"><canvas class="plot-canvas" id="trj-canvas" style="flex:1;border:none;"></canvas></div>
        <div class="vp-legend"><span class="leg-fix">□ DEPARTURE / TARGET</span><span class="leg-pred">- - PLOTTED TRANSFER</span><span>ADJUST TRIM SLIDERS OR PICK PRESET</span></div>
      </section>
      <aside class="pane">
        <div class="pane-body">
          <div class="insp-header"><span class="obj-name">${titleLbl}</span><span class="obj-status">${(plan.tof / E.DAY_S).toFixed(1)} d</span></div>
          <div class="toolbar" id="trj-dests"></div>
          ${plan.isLambert ? `<div class="dim" style="font-size:11px;margin-bottom:6px;">${gTerm("Lambert", "3D Lambert")} optimal window solved · v∞ arrival ${(plan.vInfArrKmS || 3.2).toFixed(2)} km/s.</div>` : ""}
          ${supportsAero && aeroCorridor ? `<div class="dossier-box" style="margin:6px 0 10px;"><label style="cursor:pointer;"><input type="checkbox" id="trj-aero-chk" ${aeroActive ? "checked" : ""}> <b>Use ${gTerm("Aerocapture", "Aerocapture")}</b> (saves ~${Math.round(plan.dv2)} m/s capture Δv · safe corridor ${aeroCorridor.minAltKm.toFixed(1)}–${aeroCorridor.maxAltKm.toFixed(1)} km)</label>${aeroActive && prb && (prb.heatShieldKg || 0) < 80 ? `<div class="sig" style="margin-top:4px;">⚠ ${prb.designation} has ${Math.round(prb.heatShieldKg || 0)} kg TPS heat shield — high atmospheric burn-up risk!</div>` : ""}</div>` : ""}
          ${isSlingshot ? `<div class="dossier-box" style="margin:6px 0 10px;"><b>GRAVITY ASSIST:</b> Mars flyby bends your trajectory, saving ~<b>${plan.savedDv} m/s</b> vs a direct transfer.</div>` : ""}
          ${isVisitor ? `<div class="dossier-box" style="margin:6px 0 10px;border-color:var(--signal);"><b class="sig">INTERSTELLAR VISITOR (e=${activeVisitor.orbit.e.toFixed(2)}):</b> Fast intercept before it escapes the Solar System.</div>` : ""}
          <details class="tech-drawer">
            <summary><span>ADVANCED MANEUVER TRIM SLIDERS</span><span>▸</span></summary>
            <div class="tech-inner">
              <div class="sec-label"><span>LIVE ${gTerm("dv", "Δv")} TRIM</span><button class="btn sm" id="mn-zero" style="padding:1px 6px;min-height:auto;">ZERO</button></div>
              <div class="range-row"><div class="range-head"><span>PROGRADE Δv</span><b id="mn-pro-v">${mn.pro >= 0 ? "+" : ""}${mn.pro} m/s</b></div><input type="range" class="mono-range" id="mn-pro" min="-1500" max="1500" step="25" value="${mn.pro}"></div>
              <div class="range-row"><div class="range-head"><span>NORMAL (INC) Δv</span><b id="mn-nrm-v">${mn.nrm >= 0 ? "+" : ""}${mn.nrm} m/s</b></div><input type="range" class="mono-range" id="mn-nrm" min="-800" max="800" step="25" value="${mn.nrm}"></div>
              <div class="range-row"><div class="range-head"><span>RADIAL Δv</span><b id="mn-rad-v">${mn.rad >= 0 ? "+" : ""}${mn.rad} m/s</b></div><input type="range" class="mono-range" id="mn-rad" min="-800" max="800" step="25" value="${mn.rad}"></div>
            </div>
          </details>
          <div class="kv-list" style="margin-top:8px;">
            <div class="kv-row"><span class="k">Departure burn</span><span class="v" id="kv-dv1">${pert.effDv1.toFixed(0)} m/s</span></div>
            <div class="kv-row"><span class="k">Capture burn</span><span class="v ${aeroActive ? "ok" : ""}" id="kv-dv2">${aeroActive ? `0 m/s (AEROCAP -${Math.round(plan.dv2)})` : `${plan.dv2.toFixed(0)} m/s`}</span></div>
            <div class="kv-row"><span class="k">Total ${gTerm("dv", "delta-v")}</span><span class="v sig" id="kv-tot">${pert.effTotal.toFixed(0)} m/s</span></div>
            <div class="kv-row"><span class="k">Resulting peri / apo</span><span class="v" id="kv-pa">${isLocal ? `${Math.round(pert.periKm).toLocaleString()} / ${Number.isFinite(pert.apoKm) ? Math.round(pert.apoKm).toLocaleString() + " km" : "ESC"}` : `${(pert.periKm / E.AU_KM).toFixed(2)} / ${Number.isFinite(pert.apoKm) ? (pert.apoKm / E.AU_KM).toFixed(2) + " AU" : "ESC"}`}</span></div>
          </div>
          ${prb ? `
            <div class="bar-wrap"><div class="bar-fill ${canCap ? "ok" : (canFly ? "sig" : "crit")}" id="trj-bar-fill" style="width:${Math.min(100, (prb.dv / Math.max(1, pert.effTotal)) * 100)}%"></div>
            <div class="bar-txt"><span>${prb.designation}</span><span id="trj-bar-txt">${Math.round(prb.dv)} / ${Math.round(pert.effTotal)} m/s</span></div></div>
            <div style="margin-top:10px;display:flex;flex-direction:column;gap:8px;">
              <button class="btn cta" id="trj-cap" ${canCap ? "" : "disabled"}>${aeroActive ? "EXECUTE AEROCAPTURE" : "EXECUTE ORBIT CAPTURE"}</button>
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
    for (const v of visitors.slice(0, 2)) {
      const btn = document.createElement("button");
      btn.className = "btn sm signal" + (isVisitor && activeVisitor.id === v.id ? " on" : "");
      btn.textContent = `INTERCEPT ${v.designation}`;
      btn.onclick = () => { A.playClick(); ui.trajectDest = "VISITOR"; ui.trajectVisitorId = v.id; ui.maneuverNode = { pro: 0, nrm: 0, rad: 0 }; renderTraject(ws); };
      dbar.appendChild(btn);
    }

    function drawTrajectPlot() {
      const c = document.getElementById("trj-canvas");
      if (!c) return;
      const pal = Theme ? Theme.getPalette() : { plotBg: "#0a0c0d", grid: "rgba(130,138,144,0.18)", ink: "#e8e6e0", inkDim: "#7c8185", signal: "#e27d4c", signalRgb: "226,125,76" };
      const w = c.width = c.clientWidth || 640, h = c.height = c.clientHeight || 480;
      const ctx = c.getContext("2d"), cx = w * 0.5, cy = h * 0.5;
      ctx.fillStyle = pal.plotBg; ctx.fillRect(0, 0, w, h);
      ctx.strokeStyle = pal.grid; ctx.lineWidth = 1;
      ctx.beginPath();
      for (let gx = 28; gx < w; gx += 46) for (let gy = 28; gy < h; gy += 46) {
        ctx.moveTo(gx - 3, gy); ctx.lineTo(gx + 3, gy); ctx.moveTo(gx, gy - 3); ctx.lineTo(gx, gy + 3);
      }
      ctx.stroke();

      const pNow = computePerturbed();
      const maxR = Math.max(r1, r2, Number.isFinite(pNow.apoKm) ? Math.min(r2 * 1.8, pNow.apoKm) : r2 * 1.4);
      const scale = Math.min(w, h) * 0.39 / Math.max(1, maxR);
      const p1 = Math.max(18, r1 * scale), p2 = Math.max(34, r2 * scale);

      ctx.fillStyle = pal.ink; ctx.beginPath(); ctx.arc(cx, cy, 5.5, 0, Math.PI * 2); ctx.fill();
      ctx.strokeStyle = pal.inkDim; ctx.lineWidth = 1.1; ctx.beginPath(); ctx.arc(cx, cy, p1, 0, Math.PI * 2); ctx.stroke();
      ctx.strokeStyle = pal.ink; ctx.lineWidth = 1.1; ctx.beginPath(); ctx.arc(cx, cy, p2, 0, Math.PI * 2); ctx.stroke();

      if (isSlingshot) {
        const pMars = E.BODIES.Mars.orbit.a * scale;
        ctx.strokeStyle = `rgba(${pal.signalRgb},0.35)`; ctx.lineWidth = 1;
        ctx.beginPath(); ctx.arc(cx, cy, pMars, 0, Math.PI * 2); ctx.stroke();
        const mx = cx - pMars * 0.72, my = cy - pMars * 0.69;
        ctx.strokeStyle = pal.signal; ctx.strokeRect(mx - 4, my - 4, 8, 8);
        ctx.fillStyle = pal.signal; ctx.font = "10px monospace"; ctx.fillText("MARS FLYBY ASSIST", mx + 9, my + 3);
      }

      const orb = pNow.orb;
      const per = E.keplerPeriod(orb);
      const spanS = per > 0 ? per : Math.max(plan.tof * 1.5, 90 * E.DAY_S);
      ctx.save(); ctx.setLineDash([6, 5]); ctx.strokeStyle = pal.signal; ctx.lineWidth = 1.7;
      ctx.beginPath();
      const segs = 110, tmp = [0, 0, 0];
      for (let i = 0; i <= segs; i++) {
        const dt = per > 0 ? (i / segs) * spanS : ((i / segs) * spanS * 0.8);
        E.keplerPosInto(orb, ui.st.nowS + dt, tmp);
        const sx = cx + tmp[0] * scale;
        const sy = cy - (tmp[1] * Math.cos(0.28) - tmp[2] * 0.55) * scale;
        if (i === 0) ctx.moveTo(sx, sy); else ctx.lineTo(sx, sy);
      }
      ctx.stroke(); ctx.restore();

      ctx.fillStyle = pal.ink; ctx.font = "10px monospace";
      ctx.strokeStyle = pal.ink; ctx.strokeRect(cx + p1 - 4, cy - 4, 8, 8); ctx.fillText("DEPART", cx + p1 + 8, cy + 3);
      ctx.strokeStyle = pal.signal; ctx.strokeRect(cx - p2 - 4, cy - 4, 8, 8); ctx.fillStyle = pal.signal; ctx.fillText(isVisitor ? "INTERCEPT" : "TARGET", cx - p2 - 58, cy - 8);
    }

    function updateNodeMetrics() {
      const pNow = computePerturbed();
      document.getElementById("mn-pro-v").textContent = `${mn.pro >= 0 ? "+" : ""}${mn.pro} m/s`;
      document.getElementById("mn-nrm-v").textContent = `${mn.nrm >= 0 ? "+" : ""}${mn.nrm} m/s`;
      document.getElementById("mn-rad-v").textContent = `${mn.rad >= 0 ? "+" : ""}${mn.rad} m/s`;
      document.getElementById("kv-dv1").textContent = `${pNow.effDv1.toFixed(0)} m/s`;
      document.getElementById("kv-tot").textContent = `${pNow.effTotal.toFixed(0)} m/s`;
      document.getElementById("kv-pa").textContent = isLocal
        ? `${Math.round(pNow.periKm).toLocaleString()} / ${Number.isFinite(pNow.apoKm) ? Math.round(pNow.apoKm).toLocaleString() + " km" : "ESC"}`
        : `${(pNow.periKm / E.AU_KM).toFixed(2)} / ${Number.isFinite(pNow.apoKm) ? (pNow.apoKm / E.AU_KM).toFixed(2) + " AU" : "ESC"}`;
      if (prb) {
        const capOk = (prb.dv || 0) >= pNow.effTotal, flyOk = (prb.dv || 0) >= pNow.effDv1;
        const fill = document.getElementById("trj-bar-fill"), txt = document.getElementById("trj-bar-txt");
        if (fill) { fill.style.width = `${Math.min(100, (prb.dv / Math.max(1, pNow.effTotal)) * 100)}%`; fill.className = "bar-fill " + (capOk ? "ok" : (flyOk ? "sig" : "crit")); }
        if (txt) txt.textContent = `${Math.round(prb.dv)} / ${Math.round(pNow.effTotal)} m/s`;
        const bCap = document.getElementById("trj-cap"), bFly = document.getElementById("trj-fly");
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
        destBody: destBodyActual, tof: plan.tof, dv1: pNow.effDv1, dv2: plan.dv2, autoCapture,
        useAerocapture: Boolean(aeroActive && autoCapture),
        aeroPeriAltKm: aeroCorridor ? Math.round((aeroCorridor.minAltKm + aeroCorridor.maxAltKm) * 0.5) : 50,
        vInfArrKmS: plan.vInfArrKmS || 3.2,
        transferOrbit: plan.transferOrbit || null,
      });
      markStep("stepContractOrCmd"); A.playSignal();
      saveState(); setMsg(res.msg); navigateTo("flight");
    };
    const aeroChk = document.getElementById("trj-aero-chk");
    if (aeroChk) aeroChk.onchange = ev => { ui.trajectUseAero = ev.target.checked; renderTraject(ws); };
    if (prb) {
      document.getElementById("trj-cap").onclick = () => launchTr(true);
      document.getElementById("trj-fly").onclick = () => launchTr(false);
    }
    drawTrajectPlot();
  }

  // ---- APP 5: SPECTRA (Real Calibrated Science Packages — zero infinite sell exploit!) ----
  function renderSpectra(ws) {
    ws.className = "sub-workspace split-wide";
    const obj = findObj(ui.selectedObjId) || ui.st.objects[0];
    const know = ui.st.knowledge[obj.id] || { level: 0 };
    const profs = D.spectra || [];
    const prof = profs[obj.id % Math.max(1, profs.length)] || { band: "SWIR 1.5um", signature_code: "SPEC-001", diagnostic: "Nominal reflectance band.", value_mult: 1.4 };
    const sciQ = ui.st.scienceQueue || [];
    const sciTotal = sciQ.reduce((s, p) => s + (p.amount || 0), 0);
    const alreadySold = Boolean(ui.st.scienceClaimed && ui.st.scienceClaimed[obj.id]);

    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">SPECTRA // REFLECTANCE &amp; CALIBRATED SCIENCE</span><span class="meta">${E.visibleName(ui.st, obj)} · ${prof.band}</span></div>
        <div class="pane-body">
          <canvas class="plot-canvas" id="spc-canvas" style="height:220px;margin-bottom:12px;"></canvas>
          <div class="insp-header"><span class="obj-name">${know.level >= 4 ? obj.spectral : "UNASSAYED SPECTRUM"}</span><span class="obj-status">${alreadySold ? "DATA CLAIMED" : (know.level >= 4 ? "ASSAY COMPLETE" : "NEEDS ASSAY")}</span></div>
          ${know.level >= 4 ? `
            <div class="bar-wrap"><div class="bar-fill ok" style="width:${Math.min(100, obj.assay.pt / 2)}%"></div><div class="bar-txt"><span>${gTerm("Pt", "PLATINUM-GROUP METALS")}</span><span>${obj.assay.pt.toFixed(1)} ppm</span></div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${obj.assay.h2o}%"></div><div class="bar-txt"><span>WATER ICE / VOLATILES</span><span>${obj.assay.h2o.toFixed(1)} %</span></div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${obj.assay.fe}%"></div><div class="bar-txt"><span>IRON-NICKEL / ALLOYS</span><span>${obj.assay.fe.toFixed(1)} %</span></div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100, obj.assay.ree / 2)}%"></div><div class="bar-txt"><span>RARE EARTH ELEMENTS</span><span>${obj.assay.ree.toFixed(1)} ppm</span></div></div>
            <div class="dossier-box"><b>ANALYST DIAGNOSTIC:</b> ${prof.diagnostic}</div>
          ` : `<div class="sig" style="margin-bottom:12px;">[RAW UNCALIBRATED SPECTRUM — START A SPECTRAL ASSAY TO DECODE COMPOSITION &amp; GENERATE A ONE-TIME SCIENCE PACKAGE]</div>`}
          <div class="toolbar">
            <button class="btn on" id="sp-run">START SPECTRAL ASSAY</button>
            <button class="btn ${sciQ.length ? "ok-btn" : ""}" id="sp-sell" ${sciQ.length ? "" : "disabled"}>SELL ${sciQ.length} SCIENCE PKG${sciQ.length ? ` (+${fmtMoney(sciTotal)})` : ""}</button>
            ${obj.kind === "AST" ? `<button class="btn" id="sp-mine">START ORE EXTRACTION</button>` : ""}
          </div>
          <div class="sec-rule">
            <div class="sec-label"><span>QUEUED CALIBRATED SCIENCE PACKAGES</span><span class="dim">${sciQ.length} UNSOLD</span></div>
            ${sciQ.length === 0
              ? `<div class="dim" style="font-size:11.5px;">Each object yields one calibrated Level-4 science package scaled by Platinum/Ice content, Spectroscopy staff, and 70m DSN dishes.</div>`
              : sciQ.map(p => `<div class="ev-row"><div class="h ok">${p.name} · +${fmtMoney(p.amount)}</div><div class="d">${p.spectral}</div></div>`).join("")}
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-head"><span class="title">SIGNAL LIBRARY</span><span class="meta">${profs.length} PROFILES</span></div>
        <div class="pane-body">${profs.slice(0, 18).map(p => `<div class="ev-row"><div class="h">${p.signature_code} · <span class="dim">${p.band} (${p.value_mult}x)</span></div><div class="d">${p.diagnostic}</div></div>`).join("")}</div>
      </aside>`;

    document.getElementById("sp-run").onclick = () => { if (startOp("survey", obj.id, "standard")) focusSelectedInTrack(obj.id); };
    document.getElementById("sp-sell").onclick = () => {
      const r = E.sellScienceQueue(ui.st);
      if (r.ok) { A.playSignal(); saveState(true); setMsg(r.msg); renderAll(); }
      else setMsg(r.msg);
    };
    const spMine = document.getElementById("sp-mine");
    if (spMine) spMine.onclick = () => { if (startOp("mine", obj.id, "standard")) focusSelectedInTrack(obj.id); };

    const c = document.getElementById("spc-canvas");
    const pal = Theme ? Theme.getPalette() : { plotBg: "#0a0c0d", signal: "#e27d4c", plotBarHi: "#cfd1cd", plotBarDim: "#565b5f", inkDim: "#8a9095" };
    const w = c.width = c.clientWidth || 700, h = c.height = 220;
    const ctx = c.getContext("2d");
    ctx.fillStyle = pal.plotBg; ctx.fillRect(0, 0, w, h);
    const bins = 64, bw = (w - 24) / bins;
    for (let b = 0; b < bins; b++) {
      let val = 24 + 14 * Math.sin(b * 0.25 + obj.id), isPeak = false;
      if (know.level >= 4) {
        if (b === 18 || b === 19) { val += obj.assay.pt * 0.9; isPeak = true; }
        if (b === 34 || b === 35) { val += obj.assay.h2o * 1.9; isPeak = true; }
        if (b === 48 || b === 49) { val += obj.assay.fe * 1.8; isPeak = true; }
        if (obj.transponder && (b === 56 || b === 57)) { val += 140; isPeak = true; }
      } else val = 18 + ((b * 37 + obj.id * 13) % 45);
      const bh = Math.min(h - 36, Math.max(8, val));
      ctx.fillStyle = isPeak ? pal.signal : (know.level >= 4 ? pal.plotBarHi : pal.plotBarDim);
      ctx.fillRect(12 + b * bw, h - 22 - bh, Math.max(2, bw - 2), bh);
    }
    ctx.fillStyle = pal.inkDim; ctx.font = "10px monospace";
    ctx.fillText("0.4um UV           Pt-GROUP (0.9um)           H2O ICE (1.5um)           Fe-Ni (2.2um)           RF CARRIER", 14, h - 6);
  }

  function renderBlueprintSchematic(bp) {
    const hasRelay = bp.instruments.includes("RelayDish") || bp.bus === "StationCore";
    const isStn = bp.bus === "StationCore";
    const isRtg = bp.powerSource === "RTG" || bp.powerSource === "Fission";
    const busW = isStn ? 66 : (bp.bus === "MicroSat" ? 30 : (bp.bus === "Explorer" ? 38 : 48));
    const busH = isStn ? 24 : (bp.bus === "MicroSat" ? 26 : 30);
    const bx = 95 - busW * 0.5, by = 40 - busH * 0.5;
    return `
      <svg viewBox="0 0 190 80" width="190" height="72" aria-hidden="true" style="flex-shrink:0;">
        ${isRtg
          ? `<line x1="${bx}" y1="40" x2="${bx - 24}" y2="30" stroke="var(--ink-mid)" stroke-width="1.4"/>
             <rect x="${bx - 36}" y="25" width="14" height="10" fill="none" stroke="var(--signal)" stroke-width="1.3"/>
             <line x1="${bx + busW}" y1="40" x2="${bx + busW + 24}" y2="30" stroke="var(--ink-mid)" stroke-width="1.4"/>
             <rect x="${bx + busW + 22}" y="25" width="14" height="10" fill="none" stroke="var(--signal)" stroke-width="1.3"/>`
          : `<line x1="${bx}" y1="40" x2="${bx - 8}" y2="40" stroke="var(--ink-mid)" stroke-width="1.5"/>
             <rect x="${bx - 48}" y="26" width="40" height="28" fill="none" stroke="var(--ink)" stroke-width="1.3"/>
             <line x1="${bx - 34}" y1="26" x2="${bx - 34}" y2="54" stroke="var(--rule)" stroke-width="1"/>
             <line x1="${bx - 20}" y1="26" x2="${bx - 20}" y2="54" stroke="var(--rule)" stroke-width="1"/>
             <line x1="${bx - 48}" y1="40" x2="${bx - 8}" y2="40" stroke="var(--rule)" stroke-width="1"/>
             <line x1="${bx + busW}" y1="40" x2="${bx + busW + 8}" y2="40" stroke="var(--ink-mid)" stroke-width="1.5"/>
             <rect x="${bx + busW + 8}" y="26" width="40" height="28" fill="none" stroke="var(--ink)" stroke-width="1.3"/>
             <line x1="${bx + busW + 22}" y1="26" x2="${bx + busW + 22}" y2="54" stroke="var(--rule)" stroke-width="1"/>
             <line x1="${bx + busW + 36}" y1="26" x2="${bx + busW + 36}" y2="54" stroke="var(--rule)" stroke-width="1"/>
             <line x1="${bx + busW + 8}" y1="40" x2="${bx + busW + 48}" y2="40" stroke="var(--rule)" stroke-width="1"/>`}
        <rect x="${bx}" y="${by}" width="${busW}" height="${busH}" fill="var(--surface)" stroke="var(--ivory)" stroke-width="1.6"/>
        <line x1="${bx + 6}" y1="${by + 6}" x2="${bx + busW - 6}" y2="${by + 6}" stroke="var(--rule)" stroke-width="1"/>
        ${hasRelay
          ? `<line x1="95" y1="${by}" x2="95" y2="${by - 8}" stroke="var(--signal)" stroke-width="1.5"/>
             <path d="M81 ${by - 12} Q95 ${by - 3} 109 ${by - 12}" fill="none" stroke="var(--signal)" stroke-width="1.7"/>
             <circle cx="95" cy="${by - 14}" r="2.2" fill="var(--signal)"/>`
          : `<line x1="95" y1="${by}" x2="95" y2="${by - 10}" stroke="var(--ink-mid)" stroke-width="1.3"/>`}
        <polygon points="88,${by + busH} 102,${by + busH} 105,${by + busH + 9} 85,${by + busH + 9}" fill="none" stroke="var(--ink-mid)" stroke-width="1.2"/>
        ${(bp.heatShieldKg || 0) > 0 ? `<path d="M${bx - 4} ${by + busH + 12} Q95 ${by + busH + 19} ${bx + busW + 4} ${by + busH + 12}" fill="none" stroke="var(--signal)" stroke-width="1.6"/>` : ""}
      </svg>`;
  }

  function deployCurrentBlueprint() {
    const m = E.evalBlueprint(ui.st, ui.bp, ui.launchTarget);
    if (!m.fits || ui.st.agency.funds < m.finalCost) return false;
    ui.st.agency.funds -= m.finalCost;
    const id = ui.st.nextId++;
    const isStn = ui.bp.bus === "StationCore";
    const isRel = isStn || ui.bp.instruments.includes("RelayDish");
    const name = `0RB1T-${id}`;
    ui.st.objects.push({
      id, designation: name, unid: `UNID-${String(id).padStart(4, "0")}`,
      kind: isStn ? "STN" : "PRB", trueKind: isStn ? "STN" : "PRB",
      orbit: { parent: "Earth", a: 6820, e: 0.002, i: 28.5 * E.DEG2RAD, lan: 0.3, argp: 0, m0: 0, epoch: ui.st.nowS },
      mass: m.wet, radiusM: isStn ? 32 : 4.5, spectral: "A-Type (Al-Ti Spacecraft Alloy)", assay: { pt: 0, fe: 20, h2o: 0, ree: 10, salvage: 0 },
      health: 100, owner: ui.st.agency.id, isRelay: isRel, relayDisc: isRel ? 24 : 0, relayRange: isRel ? 1e9 : 5e5,
      modules: { hab: 1, fuel: 1, solar: isStn ? 2 : 1, comms: 1, refinery: 0, shipyard: 0, lab: 0, supply: 100, depotKg: 4000, iceStockKg: 0, oreStockKg: 0 },
      powerSource: ui.bp.powerSource || "Solar", prop: ui.bp.prop, propKg: ui.bp.propKg, propCapKg: Math.max(600, ui.bp.propKg),
      heatShieldKg: ui.bp.heatShieldKg || 0, radHardening: ui.bp.radHardening ?? 0.25,
      batteryWh: isStn ? 24000 : 1200, batteryCapWh: isStn ? 24000 : 1200,
      autonomy: P ? P.defaultAutonomy() : null,
      transponder: `0RB1T-${id}`, dv: m.dv, alive: true,
    });
    ui.st.knowledge[id] = { level: 4, sigma: 0.02, obsCnt: 1, cat: true, lastObs: ui.st.nowS };
    if (!ui.st.progress) ui.st.progress = E.defaultProgress();
    if (m.firstLaunchGrant > 0) ui.st.progress.firstLaunchGrantUsed = true;
    if (!ui.st.progress.firstSatName) ui.st.progress.firstSatName = name;
    ui.st.progress.stats.satsLaunched = (ui.st.progress.stats.satsLaunched || 0) + 1;
    E.evaluateProgress(ui.st);
    ui.selectedProbeId = id; ui.selectedObjId = id;
    markStep("stepContractOrCmd"); A.playSignal();
    if (ui.mp.connected) {
      mpPostAction({
        action: isRel ? "deploy_relay" : "sync_craft",
        request_key: `launch-${ui.st.agency.id}-${id}`, sync_key: `${ui.st.agency.id}:${name}`,
        designation: name, kind: isStn ? "STN" : "PRB",
        parent: "Earth", a_km: 6820, e: 0.002, i_rad: 28.5 * E.DEG2RAD,
        lan_rad: 0.3, argp_rad: 0, m0_rad: 0, orbit_epoch_s: Math.round(ui.st.nowS),
        is_relay: isRel ? 1 : 0, relay_disc: isRel ? 24 : 0, dv_ms: m.dv,
      });
      if (m.dsnSavings > 0) {
        mpPayRelayTollIfRemote(ui.launchTarget, "LAUNCH_DSN", m.dsnSavings, `launch-${id}`);
      }
    }
    saveState(true);
    setMsg(`Deployed ${name} into Earth LEO (dv ${Math.round(m.dv)} m/s, paid ${fmtMoney(m.finalCost)}${isRel ? ", earning +$22k/d" : ""}).`);
    focusSelectedInTrack(id);
    return true;
  }

  // ---- APP 6: LAUNCH ----
  function renderLaunch(ws) {
    ws.className = "sub-workspace split-ref";
    const m = E.evalBlueprint(ui.st, ui.bp, ui.launchTarget);
    const cf = E.computeDailyCashflow(ui.st);
    const hasRelay = ui.bp.instruments.includes("RelayDish") || ui.bp.bus === "StationCore";
    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">LAUNCH // VEHICLE ASSEMBLY BAY</span><span class="meta">FUNDS ${fmtMoney(ui.st.agency.funds)}</span></div>
        <div class="pane-body">
          <div class="sec-label"><span>QUICK PRESETS &amp; TARGET MISSION ZONE</span></div>
          <div class="toolbar" id="lpre-bar"></div>
          <div class="toolbar" id="lz-bar"></div>
          <div class="launch-schematic">
            <div class="ls-cap">SCHEMATIC PREVIEW<b>${ui.bp.bus} · ${ui.bp.prop}${hasRelay ? " + RELAY DISH" : ""}</b><span>${ui.bp.powerSource || "Solar"} · ${ui.bp.launcher} Fairing</span></div>
            ${renderBlueprintSchematic(ui.bp)}
          </div>
          <div class="sec-label" style="margin-top:8px;"><span>1. BUS CHASSIS</span></div>
          <div class="toolbar" id="lb-bar"></div>
          <div class="sec-label" style="margin-top:10px;"><span>2. PROPULSION (${gTerm("Tsiolkovsky", "TSIOLKOVSKY")} ${gTerm("Isp", "ISP")})</span></div>
          <div class="toolbar" id="lp-bar"></div>
          <div class="sec-label" style="margin-top:10px;"><span>3. PROPELLANT LOAD: ${ui.bp.propKg} kg</span></div>
          <div class="toolbar"><button class="btn sm" id="pm5">-500 kg</button><button class="btn sm" id="pm1">-100 kg</button><button class="btn sm" id="pp1">+100 kg</button><button class="btn sm" id="pp5">+500 kg</button></div>
          <div class="sec-label" style="margin-top:10px;"><span>4. INSTRUMENTS</span></div>
          <div class="toolbar" id="li-bar"></div>
          <div class="sec-label" style="margin-top:10px;"><span>5. POWER, HEAT SHIELD &amp; RADIATION HARDENING</span></div>
          <div class="toolbar" id="lpw-bar"></div>
          <div class="toolbar" id="ltps-bar"></div>
          <div class="toolbar" id="lrad-bar"></div>
          <div class="sec-label" style="margin-top:10px;"><span>6. LAUNCH VEHICLE</span></div>
          <div class="toolbar" id="ll-bar"></div>
          <div class="sec-rule">
            <div class="bar-wrap"><div class="bar-fill ${m.fits ? "" : "crit"}" style="width:${Math.min(100, (m.wet / m.maxCap) * 100)}%"></div><div class="bar-txt"><span>WET MASS (DRY ${m.dry} kg)</span><span>${m.wet} / ${m.maxCap} kg</span></div></div>
            <div class="bar-wrap"><div class="bar-fill sig" style="width:${Math.min(100, (m.dv / 16000) * 100)}%"></div><div class="bar-txt"><span>${gTerm("dv", "DELTA-V")} (Isp ${m.isp}s${m.propBonusPct ? ` · +${m.propBonusPct}% staff` : ""})</span><span>${Math.round(m.dv)} m/s</span></div></div>
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-body">
          <div class="insp-header"><span class="obj-name">${ui.bp.name}</span><span class="obj-status ${m.fits ? "ok" : "crit"}">${m.fits ? "✓ FAIRING OK" : "✕ OVERWEIGHT"}</span></div>
          <div class="kv-list">
            <div class="kv-row"><span class="k">DSN Mission Zone</span><span class="v">${E.BODIES[ui.launchTarget]?.name || ui.launchTarget}</span></div>
            <div class="kv-row"><span class="k">Capable range</span><span class="v">${m.dv > 9000 ? "Outer System" : (m.dv > 4500 ? "Mars / Belt" : "Earth / Luna")}</span></div>
            <div class="kv-row"><span class="k">Passive relay tolls</span><span class="v ${hasRelay ? "ok" : "dim"}">${hasRelay ? "+$22.0k/d (Relay Dish ON)" : "$0/d (Add Relay Dish)"}</span></div>
            <div class="kv-row"><span class="k">Orbital shipyard</span><span class="v ${m.yard ? "ok" : "dim"}">${m.yard ? "ACTIVE (-50% ROCKET)" : "NONE (BUILD IN AGENCY)"}</span></div>
            <div class="kv-row"><span class="k">Hardware + Rocket</span><span class="v">${fmtMoney(m.hardwareCost || m.baseCost)}</span></div>
            <div class="kv-row"><span class="k">DSN Ops (-${m.relayPct}% relay)</span><span class="v ok">${fmtMoney((m.dsnBase || 0) - (m.dsnSavings || 0))} (saved ${fmtMoney(m.dsnSavings || 0)})</span></div>
            ${m.firstLaunchGrant > 0 ? `<div class="kv-row"><span class="k">First-Launch Agency Grant</span><span class="v ok">-${fmtMoney(m.firstLaunchGrant)}</span></div>` : ""}
            <div class="kv-row"><span class="k">Projected daily income</span><span class="v ${hasRelay ? "ok" : "dim"}">+${fmtMoney(cf.incomeDaily)}/d → +${fmtMoney(cf.incomeDaily + (hasRelay ? 22000 : 0))}/d</span></div>
            <div class="kv-row"><span class="k">Final cost</span><span class="v sig">${fmtMoney(m.finalCost)}</span></div>
          </div>
          <div class="dossier-box">Mount a <b>Relay Dish</b> on an affordable MicroSat to earn <b>+$22k/day</b> in passive tolls (net +$7k/day over probe upkeep) and expand local $0 coverage.${m.firstLaunchGrant > 0 ? " Your one-time <b>-$1.00M First-Launch Grant</b> is active!" : ""} Combine Hall Ion + DeepSpace for Jupiter missions.</div>
          <button class="btn cta" id="exec-launch" ${m.fits && ui.st.agency.funds >= m.finalCost ? "" : "disabled"}>DEPLOY TO EARTH LEO · ${fmtMoney(m.finalCost)}</button>
        </div>
      </aside>`;

    const preBar = document.getElementById("lpre-bar");
    for (const [lbl, zone, preset] of [
      ["STARTER RELAY SAT", "Earth", { name: "0RB1T-SAT-1", bus: "MicroSat", prop: "Hydrazine", propKg: 400, powerSource: "Solar", heatShieldKg: 0, radHardening: 0.25, instruments: ["Optical", "RelayDish"], launcher: "Small" }],
      ["LUNAR EXPLORER", "Moon", { name: "0RB1T-LUNA-1", bus: "Explorer", prop: "Biprop", propKg: 1400, powerSource: "Solar", heatShieldKg: 0, radHardening: 0.5, instruments: ["Optical", "MassSpec", "RelayDish"], launcher: "Medium" }],
      ["DEEP SPACE JOVE", "Jupiter", { name: "0RB1T-JOVE-1", bus: "DeepSpace", prop: "HallIon", propKg: 2400, powerSource: "RTG", heatShieldKg: 150, radHardening: 0.5, instruments: ["Optical", "MassSpec", "RelayDish"], launcher: "Medium" }],
    ]) {
      const b = document.createElement("button");
      b.className = "btn sm";
      b.textContent = lbl;
      b.onclick = () => { A.playClick(); ui.launchTarget = zone; ui.bp = Object.assign({}, preset, { instruments: [...preset.instruments] }); renderLaunch(ws); };
      preBar.appendChild(b);
    }

    const addGroup = (elId, items, cur, onPick) => {
      const el = document.getElementById(elId);
      for (const [k, l] of items) {
        const b = document.createElement("button");
        b.className = "btn sm" + (cur === k ? " on" : ""); b.textContent = l;
        b.onclick = () => { onPick(k); renderLaunch(ws); };
        el.appendChild(b);
      }
    };
    addGroup("lz-bar", [["Earth", "ZONE: EARTH"], ["Moon", "ZONE: LUNA"], ["Mars", "ZONE: MARS"], ["Ceres", "ZONE: BELT"], ["Jupiter", "ZONE: JUPITER"], ["Saturn", "ZONE: SATURN"]], ui.launchTarget, v => ui.launchTarget = v);
    addGroup("lb-bar", [["MicroSat", "MICROSAT 180kg"], ["Explorer", "EXPLORER 620kg"], ["DeepSpace", "DEEPSPACE 1.4t"], ["MiningRig", "MINING 2.6t"], ["StationCore", "STATION 6.5t"]], ui.bp.bus, v => ui.bp.bus = v);
    addGroup("lp-bar", [["Hydrazine", "HYDRAZINE 230s"], ["Biprop", "BIPROP 320s"], ["HallIon", "HALL ION 2800s"], ["NTR", "NTR 850s"]], ui.bp.prop, v => ui.bp.prop = v);
    addGroup("lpw-bar", [["Solar", "SOLAR ARRAYS"], ["RTG", "RTG (DEEP SPACE)"], ["Fission", "FISSION REACTOR"]], ui.bp.powerSource || "Solar", v => ui.bp.powerSource = v);
    addGroup("ltps-bar", [[0, "NO HEAT SHIELD"], [150, "TPS 150kg (MARS)"], [350, "TPS 350kg (JUPITER)"]], ui.bp.heatShieldKg || 0, v => ui.bp.heatShieldKg = v);
    addGroup("lrad-bar", [[0.25, "RAD 25% (LEO)"], [0.5, "RAD 50% (MEO/MARS)"], [0.8, "RAD 80% (JUPITER)"]], ui.bp.radHardening ?? 0.25, v => ui.bp.radHardening = v);
    addGroup("ll-bar", [["Small", "SMALL LEO (1.2t)"], ["Medium", "MEDIUM GTO (5.5t)"], ["Heavy", "HEAVY INTERPLAN (18t)"]], ui.bp.launcher, v => ui.bp.launcher = v);
    const libar = document.getElementById("li-bar");
    for (const [k, l] of [["Optical", "OPTICAL"], ["Radar", "RADAR"], ["MassSpec", "MASS SPEC"], ["Drill", "DRILL"], ["ServiceArm", "SERVICE ARM"], ["SampleCap", "SAMPLE CAP"], ["RelayDish", "RELAY DISH"]]) {
      const has = ui.bp.instruments.includes(k);
      const b = document.createElement("button");
      b.className = "btn sm" + (has ? " on" : ""); b.textContent = l;
      b.onclick = () => { ui.bp.instruments = has ? ui.bp.instruments.filter(x => x !== k) : [...ui.bp.instruments, k]; renderLaunch(ws); };
      libar.appendChild(b);
    }
    document.getElementById("pm5").onclick = () => { ui.bp.propKg = Math.max(0, ui.bp.propKg - 500); renderLaunch(ws); };
    document.getElementById("pm1").onclick = () => { ui.bp.propKg = Math.max(0, ui.bp.propKg - 100); renderLaunch(ws); };
    document.getElementById("pp1").onclick = () => { ui.bp.propKg = Math.min(12000, ui.bp.propKg + 100); renderLaunch(ws); };
    document.getElementById("pp5").onclick = () => { ui.bp.propKg = Math.min(12000, ui.bp.propKg + 500); renderLaunch(ws); };
    document.getElementById("exec-launch").onclick = () => deployCurrentBlueprint();
  }

  // ---- APP 7: NETWORK (Pillar 1 Shared Sky Live Uplink, Leaderboard, Relay Tolls & Light-Time) ----
  function renderNetwork(ws) {
    ws.className = "sub-workspace split-even";
    const eP = E.bodyHelio("Earth", ui.st.nowS).p;
    const rel = E.bestRelayDiscount(ui.st, "Jupiter");
    const relays = ui.st.objects.filter(o => o.alive && o.isRelay).sort((a, b) => {
      const score = r => (r.remoteSyncKey ? 200 : 0) + (r.owner === ui.st.agency.id ? 100 : 0) + (r.relayDisc || 0);
      return score(b) - score(a);
    });
    const lb = ui.mp.leaderboard || [];
    const feed = ui.mp.events || [];
    const isStandalone = Boolean(window.ORBIT_STANDALONE);
    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">NETWORK // SHARED SKY &amp; GROUND STATIONS</span><span class="meta">c = 299,792 km/s</span></div>
        <div class="pane-body">
          ${!isStandalone ? `
          <div class="dossier-box" style="margin-top:0;border-color:${ui.mp.connected ? "var(--ok)" : "var(--rule)"};">
            <div class="sec-label" style="margin-bottom:6px;">
              <span>SHARED SKY PERSISTENT UNIVERSE (1:1 LIVE)</span>
              <span class="${ui.mp.connected ? "ok" : "dim"}">${ui.mp.status}</span>
            </div>
            <div class="dim" style="font-size:11px;margin-bottom:7px;">
              Auto-routed via <b>${mpBaseUrl() || "0rb1t.mr-y.dev"}</b>. Compete for permanent <b>FIRST OBSERVED BY @CALLSIGN</b> bonuses (+$150k), earn real cross-agency public relay tolls, and track rival fleets in 3D.
            </div>
            <div class="toolbar" style="margin-bottom:6px;">
              <input class="search" id="mp-callsign" value="${ui.mp.callsign}" placeholder="Agency Callsign" style="min-width:110px;max-width:170px;">
              <button class="btn sm ${ui.mp.connected ? "" : "on"}" id="mp-toggle-live">${ui.mp.connected ? "SWITCH TO SOLO SANDBOX" : "JOIN SHARED SKY (1:1 LIVE)"}</button>
              <button class="btn sm" id="mp-sync" ${ui.mp.connected ? "" : "disabled"}>SYNC NOW</button>
              <button class="btn sm signal" id="mp-bcast" ${ui.mp.connected ? "" : "disabled"}>BROADCAST COOP ALERT</button>
            </div>
            <details class="tech-drawer" style="margin:6px 0 0;">
              <summary><span>CUSTOM SHARED SKY SERVER URL</span><span>▸</span></summary>
              <div class="tech-inner">
                <div class="toolbar" style="margin-bottom:0;">
                  <input class="search" id="mp-url" value="${ui.mp.url}" placeholder="Auto: ${detectDefaultSharedApi()}">
                  <button class="btn sm" id="mp-connect">APPLY &amp; CONNECT</button>
                </div>
              </div>
            </details>
          </div>` : `<div class="dossier-box" style="margin-top:0;"><b>SOLO SANDBOX MODE:</b> Standalone build with offline Real-World Sky baseline &amp; full time-warp controls.</div>`}
          ${ui.st.agency.groundStations.map(g => `<div class="ev-row"><div class="h">${g.name}</div><div class="d">Lon ${g.lon}° · Dish ${g.dishM}m · Range ${(g.rangeKm / 1000).toFixed(0)}k km</div></div>`).join("")}
          <div class="sec-rule">
            <div class="sec-label"><span>LIVE ONE-WAY ${gTerm("LT", "LIGHT-TIME")} FROM EARTH</span></div>
            ${["Moon", "Venus", "Mars", "Ceres", "Jupiter", "Saturn", "Uranus", "Neptune"].map(bid => {
              const bp = E.bodyHelio(bid, ui.st.nowS).p, dist = E.vDist(eP, bp), lt = dist / E.C_KM_S;
              return `<div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100, (lt / 16000) * 100)}%"></div><div class="bar-txt"><span>${E.BODIES[bid].name.toUpperCase()} (${(dist / E.AU_KM).toFixed(2)} AU)</span><span>${lt < 120 ? lt.toFixed(1) + " s" : (lt / 60).toFixed(1) + " min"}</span></div></div>`;
            }).join("")}
          </div>
          <div class="sec-rule">
            <div class="kv-row" style="margin-bottom:6px;"><span class="k">70m Deep Space Dishes</span><span class="v ok">${ui.st.agency.deepDishes || 0} (+${(ui.st.agency.deepDishes || 0) * 25}% science)</span></div>
            <div class="kv-row" style="margin-bottom:6px;"><span class="k">Relay tolls earned</span><span class="v ok">+${fmtMoney(ui.st.agency.relayTollRev || 0)}</span></div>
            <div class="kv-row" style="margin-bottom:10px;"><span class="k">Best deep-space ${gTerm("Relay", "relay")} discount</span><span class="v ok">${rel.pct}% (${rel.provider})</span></div>
            <div style="display:flex;flex-direction:column;gap:6px;">
              <button class="btn cta" id="net-dish" ${ui.st.agency.funds >= 18000000 ? "" : "disabled"}>BUILD 70m DSN DISH ($18M · +25% SCIENCE)</button>
              <button class="btn" id="net-deploy" style="width:100%;">SIMULATE PARTNER JUPITER RELAY (38%)</button>
            </div>
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-head"><span class="title">${ui.mp.connected ? "SHARED SKY LEADERBOARD &amp; FEED" : "RELAY DIRECTORY"}</span><span class="meta">${ui.mp.connected ? `${lb.length} AGENCIES · ${relays.length} RELAYS` : `${relays.length} ONLINE`}</span></div>
        <div class="pane-body">
          ${ui.mp.connected ? `
            <div class="sec-label"><span>AGENCY LEADERBOARD</span><span class="dim">DISCOVERIES · RELAYS · TOLLS</span></div>
            <div class="table-scroll" style="max-height:200px;margin-bottom:12px;">
              <table class="tbl" style="min-width:360px;"><thead><tr><th>#</th><th>AGENCY</th><th>DISC</th><th>RELAYS</th><th>TOLLS</th><th>FLEET</th></tr></thead>
              <tbody>${lb.length === 0 ? `<tr><td colspan="6" class="dim">Syncing agencies...</td></tr>` : lb.slice(0, 15).map((a, idx) =>
                `<tr class="${a.agency_id === ui.st.agency.id ? "sel" : ""}"><td>${idx + 1}</td><td>@${a.agency_id}</td><td class="ok">${a.discoveries_count || 0}</td><td>${a.relays_online || 0}</td><td class="ok">${fmtMoney(a.tolls_earned_usd || 0)}</td><td>${a.fleet_count || 0}</td></tr>`
              ).join("")}</tbody></table>
            </div>
            <div class="sec-label"><span>SHARED SKY LIVE TICKER</span><span class="dim">${feed.length} EVENTS</span></div>
            <div style="max-height:180px;overflow-y:auto;margin-bottom:12px;">
              ${feed.length === 0 ? `<div class="dim" style="font-size:11px;">No shared events logged yet. Claim a discovery or deploy a public relay!</div>`
                : feed.slice(0, 12).map(ev => `<div class="ev-row" style="padding:6px 8px;"><div class="h ${ev.kind === "DISCOVERY" || ev.kind === "TOLL" ? "ok" : "sig"}">[${ev.kind}] ${ev.headline}</div><div class="d">${ev.detail}</div></div>`).join("")}
            </div>` : ""}
          <div class="sec-label"><span>PUBLIC &amp; SHARED RELAY DIRECTORY</span><span class="dim">${relays.length} ONLINE</span></div>
          <div class="table-scroll">
            <table class="tbl" style="min-width:360px;"><thead><tr><th>RELAY</th><th>OWNER</th><th>ZONE</th><th>SAVINGS</th></tr></thead>
            <tbody>${relays.slice(0, 32).map(r => `<tr><td>${r.designation}</td><td class="${r.remoteSyncKey ? "ok" : "dim"}">${r.remoteSyncKey ? `@${r.owner} [LIVE]` : r.owner}</td><td>${E.BODIES[r.orbit.parent].name}</td><td class="ok">${r.relayDisc}%</td></tr>`).join("")}</tbody></table>
          </div>
        </div>
      </aside>`;

    if (!isStandalone) {
      document.getElementById("mp-toggle-live").onclick = () => {
        const csInp = document.getElementById("mp-callsign");
        const cs = (csInp?.value || ui.st.agency.id || "POS-ALPHA").trim().toUpperCase().slice(0, 24);
        if (cs && cs !== ui.st.agency.id) {
          const old = ui.st.agency.id;
          ui.st.agency.id = cs;
          for (const o of ui.st.objects) if (o.owner === old) o.owner = cs;
        }
        ui.mp.callsign = ui.st.agency.id;
        A.playClick();
        toggleSharedSkyMode(!ui.mp.connected);
      };
      document.getElementById("mp-connect").onclick = async () => {
        const cs = (document.getElementById("mp-callsign").value || "POS-ALPHA").trim().toUpperCase().slice(0, 24);
        const urlVal = (document.getElementById("mp-url").value || "").trim() || detectDefaultSharedApi();
        if (cs && cs !== ui.st.agency.id) {
          const old = ui.st.agency.id;
          ui.st.agency.id = cs;
          for (const o of ui.st.objects) if (o.owner === old) o.owner = cs;
        }
        ui.mp.callsign = ui.st.agency.id; ui.mp.url = urlVal;
        await toggleSharedSkyMode(true);
      };
      document.getElementById("mp-sync").onclick = async () => {
        const ok = await mpSyncNow(true);
        setMsg(ok ? `Synced Shared Sky (${ui.mp.agencies.length} live agencies, ${ui.mp.discoveries.length} discoveries).` : "Sync failed — server unreachable.");
      };
      document.getElementById("mp-bcast").onclick = async () => {
        const sel = findObj(ui.selectedObjId);
        const tgt = sel ? E.visibleName(ui.st, sel) : "Earth LEO";
        const r = await mpPostAction({
          action: "broadcast_event",
          kind: "CONJUNCTION",
          headline: `@${ui.st.agency.id} requests cooperative tracking/deflection near ${tgt}`,
          detail: `Coordinated Shared Sky salvage & conjunction watch open for all agencies.`,
        });
        if (r && r.ok) {
          A.playSignal();
          setMsg(`Broadcasted Shared Sky cooperation alert for ${tgt}.`);
          await mpSyncNow(false);
        }
      };
    }
    document.getElementById("net-dish").onclick = () => {
      if (ui.st.agency.funds < 18000000) return setMsg("Need $18.0M for a 70m DSN dish.");
      ui.st.agency.funds -= 18000000; ui.st.agency.deepDishes = (ui.st.agency.deepDishes || 0) + 1;
      ui.st.agency.dailyBurn = (ui.st.agency.dailyBurn || 45000) + 25000;
      const n = ui.st.agency.deepDishes, lon = -116.8 + n * 120;
      ui.st.agency.groundStations.push({ name: `DSN-70M Station #${n}`, lon: Math.round(((lon + 180) % 360) - 180), dishM: 70, rangeKm: 500000000 });
      E.pushEvent(ui.st, ui.st.nowS, "STATION", 0, `Commissioned 70m DSN Dish #${n} (-$18M)`, `Deep-space aperture online: +${n * 25}% science payout & 2x precision.`);
      saveState(); setMsg(`Commissioned 70m DSN Dish #${n}.`); renderAll();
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
      saveState(); setMsg("Partner agency deployed a Jupiter relay — Jupiter DSN ops costs dropped 38%."); renderAll();
    };
  }

  // ---- APP 8: AGENCY (Fixed Refinery Power/Cost, Real Staff Bonuses, Rotating Contracts + Rival Races) ----
  function renderAgency(ws) {
    ws.className = "workspace split-flt";
    const myStns = ui.st.objects.filter(o => o.alive && o.kind === "STN" && o.owner === ui.st.agency.id);
    const primStn = myStns[0];
    const bon = E.staffBonuses(ui.st);
    const cf = E.computeDailyCashflow(ui.st);
    const pr = E.evaluateProgress(ui.st);
    const refCap = primStn ? (primStn.modules?.solar || 1) : 0;
    const refCur = primStn ? (primStn.modules?.refinery || 0) : 0;
    const canRef = primStn && refCur < refCap && ui.st.agency.funds >= E.REFINERY_COST_USD;

    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">AGENCY // TREASURY</span><span class="meta">${ui.st.agency.id} · ${pr.rank}</span></div>
        <div class="pane-body">
          <div class="insp-header"><span class="obj-name">${ui.st.agency.name}</span></div>
          <div class="kv-list">
            <div class="kv-row"><span class="k">Treasury</span><span class="v ok">${fmtMoney(ui.st.agency.funds)}</span></div>
            <div class="kv-row"><span class="k">Daily passive income</span><span class="v ok">+${fmtMoney(cf.incomeDaily)}/d (${cf.relays} relays · ${cf.refineries} ref)</span></div>
            <div class="kv-row"><span class="k">Daily total upkeep</span><span class="v sig">-${fmtMoney(cf.burnDaily)}/d</span></div>
            <div class="kv-row"><span class="k">Net daily cashflow</span><span class="v ${cf.netDaily >= 0 ? "ok" : "sig"}">${cf.netDaily >= 0 ? "+" : ""}${fmtMoney(cf.netDaily)}/d</span></div>
            <div class="kv-row"><span class="k">Total passive earned</span><span class="v ok">+${fmtMoney(ui.st.agency.passiveRevenue || 0)}</span></div>
            <div class="kv-row"><span class="k">Science / Ore</span><span class="v">${fmtMoney(ui.st.agency.scienceSold)} / ${fmtMoney(ui.st.agency.oreRevenue)}</span></div>
          </div>
          <div class="sec-rule">
            <div class="sec-label"><span>SPECIALIST STAFF ($250k · +$8k/d)</span></div>
            <div id="staff-list"></div>
          </div>
          <div class="sec-rule">
            <div class="sec-label"><span>YOUR ORBITAL STATIONS</span><span class="dim">${myStns.length} OWNED</span></div>
            ${myStns.map(s => `<div class="ev-row" style="padding:7px 9px;"><div class="h">${s.designation} · ${E.BODIES[s.orbit.parent].name}</div><div class="d">Refineries: <b>${s.modules?.refinery || 0}/${s.modules?.solar || 1}</b> solar cap · Supply: <b class="${(s.modules?.supply ?? 100) < 25 ? "sig" : "ok"}">${Math.round(s.modules?.supply ?? 100)}%</b> · Yard: ${s.modules?.shipyard || 0}</div></div>`).join("")}
            <div class="toolbar" style="margin-top:8px;">
              <button class="btn sm" id="ag-solar" ${primStn && ui.st.agency.funds >= E.SOLAR_ARRAY_COST_USD ? "" : "disabled"}>+Solar Array ($600k)</button>
              <button class="btn sm" id="ag-exp-stn" ${canRef ? "" : "disabled"}>+Refinery ($1.5M · +$65k/d)</button>
              <button class="btn sm" id="ag-resup" ${primStn && (primStn.modules?.supply ?? 100) < 95 ? "" : "disabled"}>Resupply ($180k)</button>
              <button class="btn sm" id="ag-build-stn" ${ui.st.agency.funds >= 2000000 ? "" : "disabled"}>New LEO Station ($2M)</button>
              <button class="btn sm" id="ag-yard" ${primStn && ui.st.agency.funds >= 28000000 ? "" : "disabled"}>Shipyard ($28M)</button>
              <button class="btn sm" id="ag-cap" ${ui.st.agency.funds >= 35000000 ? "" : "disabled"}>Capture NEA ($35M)</button>
            </div>
          </div>
        </div>
      </section>
      <section class="pane">
        <div class="pane-head">
          <span class="title">CONTRACT BOARD (VERIFIED OBJECTIVES)</span>
          <div style="display:flex;align-items:center;gap:8px;">
            <span class="meta">${ui.st.agency.contracts.filter(c => !c.completed).length} OPEN</span>
            <button class="btn sm" id="ctr-refresh" style="padding:2px 7px;min-height:auto;">REFRESH</button>
          </div>
        </div>
        <div class="pane-body" id="ctr-list"></div>
      </section>`;

    const sl = document.getElementById("staff-list");
    const staffSpec = [
      ["flight",   "Flight Dynamics", `-${Math.round((1 - bon.opTimeMult) * 100)}% op time, -${Math.round((1 - bon.dispatchMult) * 100)}% dispatch`],
      ["comms",    "Deep Space Comms", `-${Math.round((1 - bon.scanTimeMult) * 100)}% scan time`],
      ["spectra",  "Spectroscopy", `+${Math.round((bon.scienceMult / (1 + (ui.st.agency.deepDishes || 0) * 0.25) - 1) * 100)}% science value`],
      ["prop",     "Propulsion", `+${Math.round((bon.launchDvMult - 1) * 100)}% launch dv, +${Math.round((bon.mineYieldMult - 1) * 100)}% ore`],
      ["autonomy", "Autonomy", `+${Math.round((bon.shuttleMult - 1) * 100)}% shuttle hauls`],
    ];
    for (const [k, lbl, fx] of staffSpec) {
      const row = document.createElement("div");
      row.style.cssText = "display:flex;justify-content:space-between;align-items:center;gap:6px;margin-bottom:6px;";
      row.innerHTML = `<div style="min-width:0;"><div><b>${lbl}</b> (${ui.st.agency.staff[k]})</div><div class="dim" style="font-size:10.5px;">${fx}</div></div><button class="btn sm">+1</button>`;
      row.querySelector("button").onclick = () => {
        if (ui.st.agency.funds < 250000) return setMsg("Insufficient funds ($250k needed).");
        ui.st.agency.funds -= 250000; ui.st.agency.staff[k] += 1; ui.st.agency.dailyBurn += 8000;
        A.playClick(); saveState(); setMsg(`Hired +1 ${lbl} specialist.`); renderAll();
      };
      sl.appendChild(row);
    }

    document.getElementById("ag-solar").onclick = () => {
      const r = E.addSolarArray(ui.st, primStn?.id);
      if (r.ok) A.playSignal();
      saveState(); setMsg(r.msg); renderAll();
    };
    document.getElementById("ag-exp-stn").onclick = () => {
      const r = E.addRefinery(ui.st, primStn?.id);
      if (r.ok) { E.evaluateProgress(ui.st); A.playSignal(); }
      saveState(Boolean(r.ok)); setMsg(r.msg); renderAll();
    };
    document.getElementById("ag-resup").onclick = () => {
      if (primStn && startOp("resupply", primStn.id, "standard")) focusSelectedInTrack(primStn.id);
    };
    document.getElementById("ag-build-stn").onclick = () => {
      if (ui.st.agency.funds < 2000000) return setMsg("Need $2.0M to construct a LEO station.");
      ui.st.agency.funds -= 2000000;
      const id = ui.st.nextId++;
      ui.st.objects.push({
        id, designation: `STN-0RB1T-${id}`, unid: `UNID-${id}`, kind: "STN", trueKind: "STN",
        orbit: { parent: "Earth", a: 7020, e: 0.001, i: 28.5 * E.DEG2RAD, lan: 0.4, argp: 0, m0: 0, epoch: ui.st.nowS },
        mass: 180000, radiusM: 32, spectral: "A-Type (Al-Ti Spacecraft Alloy)", assay: { pt: 0, fe: 30, h2o: 0, ree: 10, salvage: 0 },
        health: 100, owner: ui.st.agency.id, isRelay: true, relayDisc: 20, relayRange: 4e8,
        modules: { hab: 1, fuel: 1, solar: 2, comms: 1, refinery: 0, shipyard: 0, lab: 0, supply: 100, depotKg: 4000, iceStockKg: 0, oreStockKg: 0 },
        batteryWh: 24000, batteryCapWh: 24000, transponder: `STN-${id}`, alive: true,
      });
      ui.st.knowledge[id] = { level: 4, sigma: 0.02, obsCnt: 1, cat: true, lastObs: ui.st.nowS };
      E.pushEvent(ui.st, ui.st.nowS, "STATION", id, `Station constructed: STN-0RB1T-${id}`, "Core Hab + Solar (cap 2) + Comms hub online in Earth LEO.");
      A.playSignal(); saveState(); setMsg(`Constructed station STN-0RB1T-${id}.`); renderAll();
    };
    document.getElementById("ag-yard").onclick = () => {
      if (ui.st.agency.funds < 28000000 || !primStn) return setMsg("Need $28.0M and an owned station.");
      ui.st.agency.funds -= 28000000; ui.st.agency.shipyards = (ui.st.agency.shipyards || 0) + 1;
      primStn.modules.shipyard = (primStn.modules.shipyard || 0) + 1;
      E.pushEvent(ui.st, ui.st.nowS, "STATION", primStn.id, `Orbital Shipyard commissioned at ${primStn.designation} (-$28M)`, "Launch rocket costs cut by 50%.");
      A.playSignal(); saveState(); setMsg(`Orbital Shipyard installed at ${primStn.designation}.`); renderAll();
    };
    document.getElementById("ag-cap").onclick = () => {
      if (ui.st.agency.funds < 35000000) return setMsg("Need $35.0M for Asteroid Capture.");
      const ast = ui.st.objects.find(o => o.alive && o.kind === "AST" && o.orbit.parent === "Sun");
      if (!ast) return setMsg("No heliocentric asteroid available.");
      ui.st.agency.funds -= 35000000; ui.st.agency.capturedAst = (ui.st.agency.capturedAst || 0) + 1;
      ast.orbit = { parent: "Earth", a: 185000 + ui.st.agency.capturedAst * 14000, e: 0.04, i: 14 * E.DEG2RAD, lan: 0.6, argp: 0, m0: 0, epoch: ui.st.nowS };
      ast.oreRemKg = (ast.oreRemKg || 0) + 120000;
      E.pushEvent(ui.st, ui.st.nowS, "DISCOVERY", ast.id, `Megaproject complete: ${ast.designation} captured into Earth orbit (-$35M)`, "+120,000 kg accessible ore stabilized in cislunar orbit.");
      A.playSignal(); saveState(); setMsg(`Captured ${ast.designation} into Earth orbit!`); focusSelectedInTrack(ast.id);
    };

    document.getElementById("ctr-refresh").onclick = () => {
      E.refreshContracts(ui.st, true);
      A.playClick(); saveState(); setMsg("Refreshed unaccepted contracts with fresh orbital targets."); renderAll();
    };

    const cl = document.getElementById("ctr-list");
    for (const c of ui.st.agency.contracts.filter(x => !x.completed)) {
      const ready = E.contractFulfilled(ui.st, c);
      const raceLive = Boolean(c.rival && (!c.rivalDeadlineS || ui.st.nowS <= c.rivalDeadlineS));
      const bonus = raceLive ? Math.round(c.reward * ((c.rivalBonusPct || 25) / 100)) : 0;
      const d = document.createElement("div");
      d.className = "ev-row";
      d.style.borderColor = ready ? "var(--ok)" : (c.accepted ? "var(--ivory)" : "var(--rule-soft)");
      const statusLbl = ready ? "✓ OBJECTIVE VERIFIED" : (c.accepted ? "● IN PROGRESS" : "OPEN");
      const btnLbl = !c.accepted ? "ACCEPT &amp; FOCUS" : (ready ? `CLAIM +${fmtMoney(c.reward + bonus)}` : "FOCUS IN 3D");
      d.innerHTML = `<div class="h">#${c.id} ${c.title} <span class="dim">· ${c.client}</span></div>
        <div style="margin:4px 0;color:var(--ink-mid);">${c.brief}${raceLive ? ` <span class="sig">· Rival ${c.rival} racing (+${c.rivalBonusPct || 25}% bonus!)</span>` : ""}</div>
        <div style="display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;"><span class="${ready ? "ok" : "dim"}">PAYOUT ${fmtMoney(c.reward)}${bonus ? ` (+${fmtMoney(bonus)} race)` : ""} · ${statusLbl}</span><button class="btn sm ${ready ? "on" : ""}">${btnLbl}</button></div>`;
      d.querySelector("button").onclick = () => {
        if (!c.accepted) {
          c.accepted = true; ui.selectedObjId = c.targetId;
          saveState();
          setMsg(`Accepted #${c.id}: ${c.title}. Focusing target in 3D.`);
          focusSelectedInTrack(c.targetId);
        } else if (!ready) {
          setMsg(`Complete the objective on target #${c.targetId} to claim #${c.id}.`);
          focusSelectedInTrack(c.targetId);
        } else {
          const totalPay = c.reward + bonus;
          c.completed = true; ui.st.agency.funds += totalPay;
          if (!ui.st.progress) ui.st.progress = E.defaultProgress();
          ui.st.progress.stats.contractsClaimed = (ui.st.progress.stats.contractsClaimed || 0) + 1;
          E.evaluateProgress(ui.st);
          markStep("stepContractOrCmd"); A.playSignal();
          E.pushEvent(ui.st, ui.st.nowS, "CONTRACT", c.targetId, `Contract verified & paid: ${c.title} (+${fmtMoney(totalPay)})`, bonus ? `Beat rival ${c.rival} for +25% bonus!` : c.brief);
          E.refreshContracts(ui.st);
          setMsg(`Contract #${c.id} paid (+${fmtMoney(totalPay)}).`);
          saveState(true); renderAll();
        }
      };
      cl.appendChild(d);
    }
  }

  // ---- APP 9: ARCHIVE ----
  function renderArchive(ws) {
    ws.className = "sub-workspace split-wide";
    const rivals = D.rival_agencies || [];
    const filt = ui.archiveFilter;
    const evs = ui.st.events.slice().reverse().filter(ev => filt === "ALL" || ev.kind === filt);
    ws.innerHTML = `
      <section class="pane">
        <div class="pane-head"><span class="title">ARCHIVE // FORENSIC STATION LOG</span><span class="meta">${evs.length} / ${ui.st.events.length} ENTRIES</span></div>
        <div class="pane-body">
          <div class="toolbar">
            <button class="btn sm on" id="arc-export">EXPORT SAVE (.JSON)</button>
            <button class="btn sm" id="arc-import">IMPORT SAVE</button>
            <input type="file" id="arc-file" accept=".json,application/json" style="display:none;">
          </div>
          <div class="toolbar" id="arc-filters"></div>
          <div id="arc-list">
            ${evs.length === 0
              ? `<div class="dim">No matching events logged yet.</div>`
              : evs.map(ev =>
                `<div class="ev-row ${ev.historical ? "hist" : ""}" ${ev.objId ? `style="cursor:pointer;" data-focus="${ev.objId}"` : ""}><div class="h ${ev.kind === "COLLISION" ? "crit" : (ev.kind === "GRAVITY" || ev.kind === "INTERSTELLAR" ? "sig" : "")}">${ev.historical ? `<span class="hist-tag">HISTORICAL</span>` : ""}EV#${String(ev.seq).padStart(3, "0")} · T+${Math.floor((ev.occurredS - ui.st.epoch) / 86400)}d · [${ev.kind}] ${ev.headline}${ev.objId ? ` <span class="dim">[3D ▸]</span>` : ""}</div><div class="d">${ev.detail}</div></div>`
              ).join("")}
          </div>
        </div>
      </section>
      <aside class="pane">
        <div class="pane-head"><span class="title">RIVAL AGENCIES</span><span class="meta">${rivals.length}</span></div>
        <div class="pane-body">${rivals.map(r => `<div class="ev-row"><div class="h">${r.callsign} · <span class="dim">${r.full_name}</span></div><div class="d">${r.specialty} · ${r.relay_policy}</div></div>`).join("")}</div>
      </aside>`;

    const fbar = document.getElementById("arc-filters");
    for (const k of ["ALL", "COLLISION", "GRAVITY", "ARRIVAL", "INTERSTELLAR", "SHUTTLE", "DISCOVERY", "CONTRACT", "FINANCE", "SIGNAL", "RELAY"]) {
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
      a.download = `0rb1t_${E.VERSION}_T+${Math.floor((ui.st.nowS - ui.st.epoch) / 86400)}d.json`;
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      setMsg(`Exported ${E.VERSION} save snapshot (${(blob.size / 1024).toFixed(1)} KB).`);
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
          ui.st = E.migrateState(parsed);
          lastPhysicsS = ui.st.nowS;
          saveStateNow();
          setMsg(`Imported save (${parsed.objects.length} objects, migrated to ${E.VERSION}).`);
          renderAll();
        } catch (_) { setMsg("Failed to parse imported save JSON."); }
      };
      rd.readAsText(f);
    };
  }

  // ---- MAIN WORKSPACE ROUTER (Supports Guided Sub-Tabs & Classic 9-App View) ----
  function renderGrouped(ws, tabs, activeId, renderFn) {
    if (ui.surfaceMode === "guided") {
      ws.className = "workspace has-subnav";
      const curTab = tabs.find(t => t.id === activeId) || tabs[0];
      ws.innerHTML = `<div class="sub-nav" id="sub-nav"></div><div class="sub-workspace" id="sub-ws"></div>`;
      const sn = document.getElementById("sub-nav");
      for (const t of tabs) {
        const b = document.createElement("button");
        b.textContent = t.label;
        if (t.id === activeId) b.classList.add("active");
        b.onclick = () => { A.playClick(); navigateTo(t.id); };
        sn.appendChild(b);
      }
      const hint = document.createElement("span");
      hint.className = "sub-hint";
      hint.textContent = curTab.hint;
      sn.appendChild(hint);
      renderFn(document.getElementById("sub-ws"));
    } else {
      renderFn(ws);
      ws.classList.remove("sub-workspace");
      ws.classList.add("workspace");
    }
  }

  // ---- MODE 04G: ZERO-TAB ALL-IN-ONE MISSION CONTROL COCKPIT ----
  function renderMissionControl(ws) {
    ws.className = "workspace mc-grid";
    const obj = findObj(ui.selectedObjId) || ui.st.objects[0];
    const vis = E.visibleName(ui.st, obj);
    const know = ui.st.knowledge[obj.id] || { level: 0, sigma: 1e6 };
    const par = E.BODIES[obj.orbit.parent];
    const oRel = E.keplerToState(obj.orbit, ui.st.nowS);
    const eP = E.bodyHelio("Earth", ui.st.nowS).p;
    const oH = E.objHelio(obj.orbit, ui.st.nowS);
    const altKm = Math.max(0, E.vLen(oRel.p) - par.r);
    const lt = E.vDist(eP, oH.p) / E.C_KM_S;
    const isFocused = ui.cam.focusObjId === obj.id;
    const validOps = validOpsForObj(ui.st, obj);
    const ownedCraft = ui.st.objects.filter(o => o.alive && o.owner === ui.st.agency.id && (o.kind === "PRB" || o.kind === "STN"));
    const myStns = ownedCraft.filter(o => o.kind === "STN");
    const primStn = myStns[0];
    const activeOps = (ui.st.operations || []).filter(o => !o.completed);
    const sciQ = ui.st.scienceQueue || [];
    const sciTotal = sciQ.reduce((s, p) => s + (p.amount || 0), 0);
    const cf = E.computeDailyCashflow(ui.st);
    const m = E.evalBlueprint(ui.st, ui.bp, ui.launchTarget);
    const hasRelay = ui.bp.instruments.includes("RelayDish") || ui.bp.bus === "StationCore";
    const openCtrs = (ui.st.agency.contracts || []).filter(c => !c.completed).slice(0, 3);
    const evs = ui.st.events.slice(-8).reverse();
    const prb = findObj(ui.selectedProbeId) || ownedCraft.find(o => o.kind === "PRB");

    const q = ui.catSearch.trim().toLowerCase();
    const matched = ui.st.objects.filter(o => {
      if (!o.alive) return false;
      if (ui.catFilter !== "ALL" && o.kind !== ui.catFilter) return false;
      if (q) return E.visibleName(ui.st, o).toLowerCase().includes(q) || o.kind.toLowerCase().includes(q) || o.orbit.parent.toLowerCase().includes(q);
      return true;
    }).slice(0, 40);

    const dest = (ui.trajectDest === "SLINGSHOT" || ui.trajectDest === "VISITOR") ? "Jupiter" : ui.trajectDest;
    const isLocalTrj = dest === "Earth" || dest === "Moon";
    const trjParent = isLocalTrj ? "Earth" : "Sun";
    const r1 = isLocalTrj ? 6820 : E.BODIES.Earth.orbit.a;
    const r2 = dest === "Earth" ? 42164 : (dest === "Moon" ? 384400 : E.BODIES[dest].orbit.a);
    const trjPlan = E.hohmann(trjParent, r1, r2);
    const canCapTrj = prb && (prb.dv || 0) >= trjPlan.total;

    ws.innerHTML = `
      <div class="mc-col">
        <section class="mc-panel" style="flex:1.25;">
          <div class="mc-head"><span>CATALOGUE TABLE</span><span class="dim">${matched.length} SHOWN</span></div>
          <div class="mc-body">
            <div class="toolbar" style="margin-bottom:5px;gap:3px;">
              <input class="search" id="mc-search" value="${ui.catSearch}" placeholder="Search tracks..." style="padding:4px 7px;font-size:11px;min-width:90px;">
            </div>
            <div class="toolbar" id="mc-cat-filts" style="margin-bottom:5px;gap:3px;"></div>
            <div id="mc-cat-rows">
              ${matched.map(o => `<div class="mc-row ${o.id === obj.id ? "sel" : ""}" data-mc-sel="${o.id}">
                <span>${E.visibleName(ui.st, o)}</span>
                <span class="dim">${o.kind} · ${({ Sun:"Sun", Mercury:"Merc", Venus:"Venus", Earth:"Earth", Moon:"Luna", Mars:"Mars", Ceres:"Ceres", Jupiter:"Jov", Saturn:"Sat", Uranus:"Ura", Neptune:"Nep" })[o.orbit.parent] || o.orbit.parent}</span>
              </div>`).join("")}
            </div>
          </div>
        </section>
        <section class="mc-panel" style="flex:0.95;">
          <div class="mc-head"><span>FLEET &amp; ACTIVE OPS</span><span class="dim">${ownedCraft.length} CRAFT · ${activeOps.length} OP</span></div>
          <div class="mc-body">
            ${ownedCraft.map(c => `<div class="mc-row ${c.id === obj.id ? "sel" : ""}" data-mc-sel="${c.id}">
              <span><b>${c.designation}</b> ${c.isRelay ? `<span class="ok">REL</span>` : ""}</span>
              <span class="dim">${c.kind === "STN" ? `SUP ${Math.round(c.modules?.supply ?? 100)}%` : `${Math.round(c.dv || 0)} m/s`}</span>
            </div>`).join("")}
            ${activeOps.length > 0 ? `<div style="margin-top:6px;">` + activeOps.map(op => {
              const pct = Math.min(100, Math.max(5, ((ui.st.nowS - op.startS) / Math.max(1, op.durationS)) * 100));
              return `<div class="bar-wrap" data-op-bar="${op.id}" style="height:18px;margin-bottom:4px;"><div class="bar-fill sig" style="width:${pct.toFixed(1)}%"></div><div class="bar-txt" style="font-size:10px;line-height:14px;"><span>${op.title} · ${op.objName}</span><span>${fmtDur(Math.max(0, op.endS - ui.st.nowS))}</span></div></div>`;
            }).join("") + `</div>` : ""}
          </div>
        </section>
        <section class="mc-panel" style="flex:0.75;">
          <div class="mc-head"><span>DSN LIGHT-TIME MATRIX</span><span class="ok">${E.bestRelayDiscount(ui.st, "Jupiter").pct}% RELAY</span></div>
          <div class="mc-body">
            ${["Moon", "Mars", "Jupiter", "Saturn"].map(bid => {
              const bp = E.bodyHelio(bid, ui.st.nowS).p, dist = E.vDist(eP, bp), lts = dist / E.C_KM_S;
              return `<div class="bar-wrap" style="height:18px;margin-bottom:4px;"><div class="bar-fill" style="width:${Math.min(100, (lts / 6000) * 100)}%"></div><div class="bar-txt" style="font-size:10px;line-height:14px;"><span>${E.BODIES[bid].name.toUpperCase()}</span><span>${lts < 120 ? lts.toFixed(1) + "s" : (lts / 60).toFixed(1) + "m"}</span></div></div>`;
            }).join("")}
          </div>
        </section>
      </div>

      <div class="mc-col">
        <section class="pane viewport-pane" style="flex:1;min-height:240px;">
          <div class="vp-wrap">
            <div class="vp-hud-top">
              <div class="vp-title" id="vp-title">${isFocused ? `${vis} / LIVE 3D FOLLOW` : `${V3.PRESETS[ui.cam.preset]?.label || "EARTH LEO"} / 3D`}</div>
              <div class="vp-controls">
                <button class="btn sm ${ui.cam.gridOn ? "on" : ""}" id="mc-grid">Grid</button>
                <button class="btn sm ${ui.cam.orbitsOn ? "on" : ""}" id="mc-orbits">Orbits</button>
                <button class="btn sm" id="mc-reset3d">Reset</button>
                <button class="btn sm ${ui.cam.focusObjId != null ? "signal" : ""}" id="btn-exit-focus" style="${ui.cam.focusObjId != null ? "" : "display:none"}">Exit</button>
              </div>
            </div>
            <div class="vp-views" id="mc-tv-bar"></div>
            <canvas class="space-canvas" id="track-canvas"></canvas>
            <div class="vp-quickbar" id="vp-quickbar"></div>
            <div class="vp-zoom-pad">
              <button class="btn" id="mc-zoom-in" title="Zoom in">+</button>
              <button class="btn" id="mc-zoom-out" title="Zoom out">−</button>
            </div>
          </div>
        </section>
        <div class="mc-center-bot">
          <section class="mc-panel">
            <div class="mc-head"><span>SPECTRA &amp; ASSAY</span><span class="dim">${vis}</span></div>
            <div class="mc-body" style="display:flex;flex-direction:column;gap:6px;">
              <canvas id="mc-spc-canvas" style="width:100%;height:96px;display:block;border:1px solid var(--rule-soft);"></canvas>
              <div class="toolbar" style="margin-bottom:0;gap:4px;">
                <button class="btn sm on" id="mc-sp-run" style="flex:1;">ASSAY</button>
                <button class="btn sm ${sciQ.length ? "ok-btn" : ""}" id="mc-sp-sell" style="flex:1;" ${sciQ.length ? "" : "disabled"}>SELL ${sciQ.length}${sciQ.length ? ` (+${fmtMoney(sciTotal)})` : ""}</button>
              </div>
            </div>
          </section>
          <section class="mc-panel">
            <div class="mc-head"><span>TRAJECTORY PLOT</span><span class="sig">${Math.round(trjPlan.total)} m/s</span></div>
            <div class="mc-body" style="display:flex;flex-direction:column;gap:5px;">
              <div class="toolbar" id="mc-trj-dests" style="margin-bottom:0;gap:3px;"></div>
              <canvas id="mc-trj-canvas" style="width:100%;height:78px;display:block;border:1px solid var(--rule-soft);"></canvas>
              <button class="btn sm signal" id="mc-trj-exec" style="width:100%;" ${canCapTrj ? "" : "disabled"}>CAPTURE → ${dest.toUpperCase()} (${prb ? Math.round(prb.dv) : 0} m/s)</button>
            </div>
          </section>
        </div>
      </div>

      <div class="mc-col">
        <section class="mc-panel" style="flex:0.95;">
          <div class="mc-head"><span>TARGET INSPECTOR</span><span class="ok">LVL ${know.level}/4</span></div>
          <div class="mc-body">
            <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:4px;">
              <b style="color:var(--ivory);font-size:13px;">${vis}</b>
              <button class="btn sm ${isFocused ? "signal" : "on"}" id="mc-follow">${isFocused ? "EXIT 3D" : "FOLLOW 3D"}</button>
            </div>
            <div class="mc-mini-grid">
              <div class="dim">ALT <b style="color:var(--ink)" id="kv-alt">${altKm >= 1e6 ? (altKm / E.AU_KM).toFixed(2) + " AU" : altKm.toFixed(0) + " km"}</b></div>
              <div class="dim">VEL <b style="color:var(--ink)" id="kv-vel">${E.vLen(oRel.v).toFixed(2)} km/s</b></div>
              <div class="dim">LT <b style="color:var(--ink)" id="kv-lt">${lt < 120 ? lt.toFixed(1) + "s" : (lt / 60).toFixed(1) + "m"}</b></div>
              <div class="dim">TYPE <b style="color:var(--ink)">${obj.kind}</b></div>
            </div>
            <div class="toolbar" style="margin-bottom:0;gap:4px;">
              ${validOps.slice(0, 4).map(op => `<button class="btn sm" data-mc-op="${op.id}">${op.label.toUpperCase()}</button>`).join("")}
            </div>
          </div>
        </section>
        <section class="mc-panel" style="flex:1.05;">
          <div class="mc-head"><span>LAUNCH QUICK-BUILDER</span><span class="${m.fits ? "ok" : "crit"}">${m.fits ? "FAIRING OK" : "OVERWT"}</span></div>
          <div class="mc-body">
            <div class="toolbar" id="mc-lpre" style="margin-bottom:5px;gap:3px;"></div>
            <div class="toolbar" style="margin-bottom:5px;gap:3px;">
              <button class="btn sm ${ui.bp.instruments.includes("RelayDish") ? "on" : ""}" id="mc-lrel">RELAY +$22k/d</button>
              <button class="btn sm" id="mc-lbus">BUS: ${ui.bp.bus}</button>
              <button class="btn sm" id="mc-lprop">PROP: ${ui.bp.prop}</button>
            </div>
            <div class="dim" style="font-size:10.5px;margin-bottom:5px;">Wet ${m.wet}/${m.maxCap}kg · Δv ${Math.round(m.dv)} m/s${m.firstLaunchGrant > 0 ? ` · <span class="ok">Grant -${fmtMoney(m.firstLaunchGrant)}</span>` : ""}</div>
            <button class="btn sm cta" id="mc-exec-launch" style="padding:7px 10px;" ${m.fits && ui.st.agency.funds >= m.finalCost ? "" : "disabled"}>DEPLOY · ${fmtMoney(m.finalCost)}</button>
          </div>
        </section>
        <section class="mc-panel" style="flex:1.05;">
          <div class="mc-head"><span>AGENCY &amp; CONTRACTS</span><span class="ok">${fmtMoney(ui.st.agency.funds)}</span></div>
          <div class="mc-body">
            <div style="display:flex;justify-content:space-between;align-items:center;gap:6px;margin-bottom:5px;">
              <span class="${cf.netDaily >= 0 ? "ok" : "sig"}">NET ${cf.netDaily >= 0 ? "+" : ""}${fmtMoney(cf.netDaily)}/d</span>
              <button class="btn sm" id="mc-add-ref" ${primStn && (primStn.modules?.refinery || 0) < (primStn.modules?.solar || 1) && ui.st.agency.funds >= E.REFINERY_COST_USD ? "" : "disabled"}>+REFINERY $1.5M</button>
            </div>
            ${openCtrs.map(c => {
              const ready = E.contractFulfilled(ui.st, c);
              return `<div class="mc-row" style="padding:4px 3px;">
                <span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">${c.title}</span>
                <button class="btn sm ${ready ? "on" : ""}" data-mc-ctr="${c.id}" style="padding:2px 6px;">${!c.accepted ? "ACCEPT" : (ready ? `CLAIM +${fmtMoney(c.reward)}` : "FOCUS")}</button>
              </div>`;
            }).join("")}
          </div>
        </section>
        <section class="mc-panel" style="flex:0.85;">
          <div class="mc-head"><span>LIVE STATION LOG</span><span class="dim">${ui.st.events.length}</span></div>
          <div class="mc-body">
            ${evs.map(ev => `<div style="font-size:10.5px;padding:2px 0;border-bottom:1px solid var(--rule-soft);cursor:${ev.objId ? "pointer" : "default"};" ${ev.objId ? `data-mc-sel="${ev.objId}"` : ""}><span class="${ev.kind === "COLLISION" ? "crit" : "sig"}">[${ev.kind}]</span> ${ev.headline}</div>`).join("")}
          </div>
        </section>
      </div>`;

    // Bind Catalogue filters & search
    const cfb = document.getElementById("mc-cat-filts");
    for (const k of ["ALL", "PRB", "UNID", "SAT", "AST", "DER"]) {
      const b = document.createElement("button");
      b.className = "btn sm" + (ui.catFilter === k ? " on" : "");
      b.style.padding = "2px 5px"; b.style.fontSize = "9.5px"; b.textContent = k;
      b.onclick = () => { ui.catFilter = k; renderMissionControl(ws); };
      cfb.appendChild(b);
    }
    const ms = document.getElementById("mc-search");
    if (ms) ms.oninput = ev => { ui.catSearch = ev.target.value; renderMissionControl(ws); };

    ws.querySelectorAll("[data-mc-sel]").forEach(el => {
      el.onclick = () => {
        const id = Number(el.getAttribute("data-mc-sel"));
        ui.selectedObjId = id;
        const o = findObj(id);
        if (o && o.owner === ui.st.agency.id) ui.selectedProbeId = id;
        A.playClick();
        renderMissionControl(ws);
      };
    });

    // Bind 3D viewport controls (compact labels so all 7 presets fit at 1280px with zero clipping)
    const mcPresetLabels = { Earth_LEO:"LEO", Luna_System:"LUNA", Mars_System:"MARS", Jupiter_System:"JOVE", Inner_System:"INNER", Belt_Jupiter:"BELT", Solar_Full:"SOLAR" };
    const bar = document.getElementById("mc-tv-bar");
    for (const [pid, cfg] of Object.entries(V3.PRESETS)) {
      const b = document.createElement("button");
      b.className = "btn sm" + (ui.cam.focusObjId == null && ui.cam.preset === pid ? " on" : "");
      b.textContent = mcPresetLabels[pid] || cfg.label;
      b.onclick = () => { A.playClick(); V3.setPreset(ui.cam, pid); renderMissionControl(ws); updateChrome(true); };
      bar.appendChild(b);
    }
    document.getElementById("mc-grid").onclick = () => { ui.cam.gridOn = !ui.cam.gridOn; renderMissionControl(ws); };
    document.getElementById("mc-orbits").onclick = () => { ui.cam.orbitsOn = !ui.cam.orbitsOn; renderMissionControl(ws); };
    document.getElementById("mc-reset3d").onclick = () => { V3.setPreset(ui.cam, ui.cam.preset); renderMissionControl(ws); };
    document.getElementById("btn-exit-focus").onclick = () => { V3.exitFocus(ui.cam); renderMissionControl(ws); updateChrome(true); };
    document.getElementById("mc-zoom-in").onclick = () => V3.zoomByFactor(ui.cam, 0.68);
    document.getElementById("mc-zoom-out").onclick = () => V3.zoomByFactor(ui.cam, 1.46);
    const canvas = document.getElementById("track-canvas");
    V3.bindViewportControls(canvas, ui.cam, {
      onSelect: id => { ui.selectedRealId = null; ui.selectedObjId = id; A.playClick(); renderMissionControl(ws); },
      onFocus: id => focusSelectedInTrack(id),
      onSelectReal: rid => selectRealSkyObj(rid),
      onFocusReal: rid => focusRealSkyObj(rid),
    });
    updateQuickBar();
    V3.renderViewport3D(canvas, ui.st, ui.cam, ui.selectedObjId, ui.previewOffsetS, ui.selectedRealId);

    // Bind Target Inspector actions
    document.getElementById("mc-follow").onclick = () => {
      if (isFocused) { V3.exitFocus(ui.cam); renderMissionControl(ws); updateChrome(true); }
      else focusSelectedInTrack(obj.id);
    };
    ws.querySelectorAll("[data-mc-op]").forEach(b => {
      b.onclick = () => startOp(b.getAttribute("data-mc-op"), obj.id, "standard");
    });

    // Bind Spectra mini-canvas & buttons
    const pal = Theme ? Theme.getPalette() : { plotBg: "#0a0c0d", signal: "#e27d4c", plotBarHi: "#cfd1cd", plotBarDim: "#565b5f", ink: "#e8e6e0", inkDim: "#7c8185" };
    const sc = document.getElementById("mc-spc-canvas");
    if (sc) {
      const sw = sc.width = sc.clientWidth || 240, sh = sc.height = 96;
      const sctx = sc.getContext("2d");
      sctx.fillStyle = pal.plotBg; sctx.fillRect(0, 0, sw, sh);
      const bins = 36, bw = (sw - 12) / bins;
      for (let b = 0; b < bins; b++) {
        let val = 14 + 9 * Math.sin(b * 0.4 + obj.id), pk = false;
        if (know.level >= 4) {
          if (b === 10 || b === 11) { val += obj.assay.pt * 0.35; pk = true; }
          if (b === 20 || b === 21) { val += obj.assay.h2o * 0.7; pk = true; }
          if (b === 28 || b === 29) { val += obj.assay.fe * 0.7; pk = true; }
        } else val = 12 + ((b * 31 + obj.id * 7) % 34);
        const bh = Math.min(sh - 12, Math.max(5, val));
        sctx.fillStyle = pk ? pal.signal : (know.level >= 4 ? pal.plotBarHi : pal.plotBarDim);
        sctx.fillRect(6 + b * bw, sh - 6 - bh, Math.max(2, bw - 2), bh);
      }
    }
    document.getElementById("mc-sp-run").onclick = () => startOp("survey", obj.id, "standard");
    document.getElementById("mc-sp-sell").onclick = () => {
      const r = E.sellScienceQueue(ui.st);
      if (r.ok) { A.playSignal(); saveState(true); setMsg(r.msg); renderAll(); }
    };

    // Bind Traject mini-canvas & controls
    const tdb = document.getElementById("mc-trj-dests");
    for (const [b, l] of [["Earth", "GEO"], ["Moon", "LUNA"], ["Mars", "MARS"], ["Jupiter", "JOVE"]]) {
      const btn = document.createElement("button");
      btn.className = "btn sm" + (dest === b ? " on" : "");
      btn.style.padding = "2px 6px"; btn.style.fontSize = "9.5px"; btn.textContent = l;
      btn.onclick = () => { ui.trajectDest = b; renderMissionControl(ws); };
      tdb.appendChild(btn);
    }
    const tc = document.getElementById("mc-trj-canvas");
    if (tc) {
      const tw = tc.width = tc.clientWidth || 240, th = tc.height = 78;
      const tctx = tc.getContext("2d"), tcx = tw * 0.5, tcy = th * 0.5;
      tctx.fillStyle = pal.plotBg; tctx.fillRect(0, 0, tw, th);
      const radMax = Math.min(tw, th) * 0.42;
      const p1 = Math.max(10, radMax * (r1 / Math.max(r1, r2)));
      tctx.fillStyle = pal.ink; tctx.beginPath(); tctx.arc(tcx, tcy, 3.5, 0, Math.PI * 2); tctx.fill();
      tctx.strokeStyle = pal.inkDim; tctx.lineWidth = 1; tctx.beginPath(); tctx.arc(tcx, tcy, p1, 0, Math.PI * 2); tctx.stroke();
      tctx.strokeStyle = pal.ink; tctx.beginPath(); tctx.arc(tcx, tcy, radMax, 0, Math.PI * 2); tctx.stroke();
      tctx.save(); tctx.setLineDash([4, 3]); tctx.strokeStyle = pal.signal; tctx.lineWidth = 1.4;
      tctx.beginPath(); tctx.ellipse(tcx - (radMax - p1) * 0.5, tcy, (radMax + p1) * 0.5, Math.sqrt(radMax * p1), 0, 0, Math.PI); tctx.stroke();
      tctx.restore();
    }
    document.getElementById("mc-trj-exec").onclick = () => {
      if (!prb || !canCapTrj) return;
      const res = E.queueCommand(ui.st, prb.id, "TRANSFER", { destBody: dest, tof: trjPlan.tof, dv1: trjPlan.dv1, dv2: trjPlan.dv2, autoCapture: true });
      markStep("stepContractOrCmd"); A.playSignal(); saveState(); setMsg(res.msg); renderAll();
    };

    // Bind Launch quick-builder
    const mlpre = document.getElementById("mc-lpre");
    for (const [lbl, zone, preset] of [
      ["STARTER", "Earth", { name: "0RB1T-SAT-1", bus: "MicroSat", prop: "Hydrazine", propKg: 400, powerSource: "Solar", heatShieldKg: 0, radHardening: 0.25, instruments: ["Optical", "RelayDish"], launcher: "Small" }],
      ["LUNA", "Moon", { name: "0RB1T-LUNA-1", bus: "Explorer", prop: "Biprop", propKg: 1400, powerSource: "Solar", heatShieldKg: 0, radHardening: 0.5, instruments: ["Optical", "MassSpec", "RelayDish"], launcher: "Medium" }],
      ["JOVE", "Jupiter", { name: "0RB1T-JOVE-1", bus: "DeepSpace", prop: "HallIon", propKg: 2400, powerSource: "RTG", heatShieldKg: 150, radHardening: 0.5, instruments: ["Optical", "MassSpec", "RelayDish"], launcher: "Medium" }],
    ]) {
      const b = document.createElement("button");
      b.className = "btn sm"; b.style.padding = "2px 6px"; b.style.fontSize = "9.5px"; b.textContent = lbl;
      b.onclick = () => { ui.launchTarget = zone; ui.bp = Object.assign({}, preset, { instruments: [...preset.instruments] }); renderMissionControl(ws); };
      mlpre.appendChild(b);
    }
    document.getElementById("mc-lrel").onclick = () => {
      const has = ui.bp.instruments.includes("RelayDish");
      ui.bp.instruments = has ? ui.bp.instruments.filter(x => x !== "RelayDish") : [...ui.bp.instruments, "RelayDish"];
      renderMissionControl(ws);
    };
    const busOrder = ["MicroSat", "Explorer", "DeepSpace", "MiningRig", "StationCore"];
    document.getElementById("mc-lbus").onclick = () => {
      ui.bp.bus = busOrder[(busOrder.indexOf(ui.bp.bus) + 1) % busOrder.length];
      renderMissionControl(ws);
    };
    const propOrder = ["Hydrazine", "Biprop", "HallIon", "NTR"];
    document.getElementById("mc-lprop").onclick = () => {
      ui.bp.prop = propOrder[(propOrder.indexOf(ui.bp.prop) + 1) % propOrder.length];
      renderMissionControl(ws);
    };
    document.getElementById("mc-exec-launch").onclick = () => deployCurrentBlueprint();

    // Bind Agency quick actions & contracts
    document.getElementById("mc-add-ref").onclick = () => {
      const r = E.addRefinery(ui.st, primStn?.id);
      if (r.ok) { E.evaluateProgress(ui.st); A.playSignal(); }
      saveState(Boolean(r.ok)); setMsg(r.msg); renderAll();
    };
    ws.querySelectorAll("[data-mc-ctr]").forEach(btn => {
      btn.onclick = () => {
        const c = ui.st.agency.contracts.find(x => x.id === Number(btn.getAttribute("data-mc-ctr")));
        if (!c) return;
        const ready = E.contractFulfilled(ui.st, c);
        if (!c.accepted) { c.accepted = true; saveState(); setMsg(`Accepted #${c.id}: ${c.title}.`); focusSelectedInTrack(c.targetId); }
        else if (!ready) { focusSelectedInTrack(c.targetId); }
        else {
          c.completed = true; ui.st.agency.funds += c.reward;
          if (!ui.st.progress) ui.st.progress = E.defaultProgress();
          ui.st.progress.stats.contractsClaimed = (ui.st.progress.stats.contractsClaimed || 0) + 1;
          E.evaluateProgress(ui.st); A.playSignal(); E.refreshContracts(ui.st);
          saveState(true); setMsg(`Contract #${c.id} paid (+${fmtMoney(c.reward)}).`); renderAll();
        }
      };
    });
  }

  function renderAll() {
    updateChrome(true);
    renderDock();
    setMsg(ui.msg);
    const ws = document.getElementById("workspace");
    if (ui.surfaceMode === "mission") renderMissionControl(ws);
    else if (ui.app === "track") renderTrack(ws);
    else if (ui.app === "agency") renderAgency(ws);
    else if (ui.app === "flight") renderGrouped(ws, OPS_TABS, "flight", renderFlight);
    else if (ui.app === "traject") renderGrouped(ws, OPS_TABS, "traject", renderTraject);
    else if (ui.app === "launch") renderGrouped(ws, OPS_TABS, "launch", renderLaunch);
    else if (ui.app === "network") renderGrouped(ws, OPS_TABS, "network", renderNetwork);
    else if (ui.app === "catlog") renderGrouped(ws, REC_TABS, "catlog", renderCatlog);
    else if (ui.app === "spectra") renderGrouped(ws, REC_TABS, "spectra", renderSpectra);
    else renderGrouped(ws, REC_TABS, "archive", renderArchive);
    if (Orbi) Orbi.render();
  }

  // ---- MODALS: HANDOVER (NO TIMER!), SHIFT GUIDE, SETTINGS/SAFE RESET, RETURN DIGEST ----
  function closeModal(el) {
    if (!el) return;
    el.classList.add("hidden");
    setTimeout(() => { if (el.parentNode) el.parentNode.removeChild(el); }, 210);
  }

  function openHandoverModal(isFirstVisit) {
    if (document.querySelector(".handover-banner:not(.hidden)")) return;
    const ov = document.createElement("div");
    ov.className = "handover-banner";
    ov.innerHTML = `
      <div class="handover-card">
        <div class="hk">0RB1T DEEP SPACE NETWORK // ${E.VERSION.toUpperCase()} · SHIFT B HANDOVER</div>
        <div class="ht">WELCOME TO STATION 01</div>
        <div class="hl">
          You have live access to 1,540+ real-time Solar System orbits. There is no scripted story or forced path — the universe keeps moving while you're offline.
        </div>
        <ul class="handover-bullets">
          <li><b>1. Follow ORBI's 5-step roadmap</b> (Dockbot-Series Orbital Division) — observe an unidentified track, sell calibrated science, and claim your first contract.</li>
          <li><b>2. Launch your own earning satellite</b> — your one-time <b>-$1.00M First-Launch Grant</b> puts a passive-income Relay Satellite into orbit fast.</li>
          ${Acct
            ? `<li><b>3. Sync across devices anytime</b> — play free as Guest, or click <b>GUEST · SIGN IN</b> in the top bar to save your agency on our Proxmox server.</li>`
            : `<li><b>3. Automatic local persistence</b> — your fleet, contracts, and orbital clock auto-save in this browser and keep advancing while you're offline.</li>`}
        </ul>
        <div class="modal-actions">
          <button class="btn cta" id="ho-audio">ENTER WORKSTATION (AUDIO ON)</button>
          <button class="btn" id="ho-silent">ENTER SILENT</button>
        </div>
      </div>`;
    document.body.appendChild(ov);
    let closed = false;
    const finish = (enableAudio) => {
      if (closed) return;
      closed = true;
      if (isFirstVisit) { try { localStorage.setItem(ONBOARD_KEY, "1"); } catch (_) {} }
      if (enableAudio === true) A.setEnabled(true);
      else if (enableAudio === false) A.setEnabled(false);
      closeModal(ov);
      if (ui.app === "track") renderTrack(document.getElementById("workspace"));
    };
    ov.onclick = ev => { if (ev.target === ov) finish(null); };
    ov.querySelector("#ho-audio").onclick = () => finish(true);
    ov.querySelector("#ho-silent").onclick = () => finish(false);
  }

  function openShiftGuide() {
    const ov = document.createElement("div");
    ov.className = "modal-backdrop";
    ov.innerHTML = `
      <div class="modal-card">
        <div class="hk">0RB1T ${E.VERSION.toUpperCase()} // SHIFT GUIDE</div>
        <div class="ht">HOW THE WORKSTATION WORKS</div>
        <ul class="handover-bullets">
          <li><b>3D Navigation:</b> Drag to orbit · Pinch or scroll to zoom · Single-tap any dot to inspect · Press <b>FOLLOW IN 3D</b> (or double-tap) to lock camera.</li>
          <li><b>Operations &amp; Reach:</b> Actions take real orbital time and show live orange lock beams in 3D. Owned craft give <b>$0 local dispatch</b> around their planet or within ${E.LOCAL_HELIO_REACH_AU} AU in Solar orbit. Use <b>NEXT OP ▸</b> or <b>60x</b> anytime during short sessions.</li>
          <li><b>Science &amp; Economy:</b> Level-4 spectral assays create a one-time Calibrated Science Package to sell in <b>RECORDS → SPECTRA</b>. Refineries require Solar Array capacity &amp; station supply.</li>
          <li><b>Dotted Terms:</b> Tap any orange-underlined term (${gTerm("UNID")}, ${gTerm("dv")}, ${gTerm("LT")}, ${gTerm("TCA")}) for an instant definition.</li>
        </ul>
        <div class="modal-actions">
          <button class="btn on" id="sg-show-wl">SHOW SHIFT WATCHLIST</button>
          <button class="btn" id="sg-close">CLOSE GUIDE</button>
        </div>
      </div>`;
    document.body.appendChild(ov);
    ov.onclick = ev => { if (ev.target === ov) closeModal(ov); };
    ov.querySelector("#sg-close").onclick = () => closeModal(ov);
    ov.querySelector("#sg-show-wl").onclick = () => {
      ui.wl.dismissed = false; saveWatchlistPrefs(); closeModal(ov);
      if (ui.app === "track") updateTrackInspector();
    };
  }

  function openSettingsModal() {
    const ov = document.createElement("div");
    ov.className = "modal-backdrop";
    const alive = ui.st.objects.filter(o => o.alive).length;
    const days = Math.floor((ui.st.nowS - ui.st.epoch) / 86400);
    const curTheme = Theme ? Theme.getTheme() : "dark";
    const curAccent = Theme ? Theme.getAccent() : "#e27d4c";
    const surfLabel = ui.surfaceMode === "mission" ? "MISSION CONTROL (ALL-IN-ONE)" : (ui.surfaceMode === "guided" ? "GUIDED (4 TABS)" : "FULL (9 APPS)");
    ov.innerHTML = `
      <div class="modal-card">
        <div class="hk">0RB1T ${E.VERSION.toUpperCase()} // SYSTEM &amp; PREFERENCES</div>
        <div class="ht">WORKSTATION SETTINGS</div>
        <div class="kv-list">
          <div class="kv-row"><span class="k">Release Version</span><span class="v ok">${E.VERSION} (v1 → v2 → v3 → v4 ...)</span></div>
          <div class="kv-row"><span class="k">Active Save</span><span class="v">T+${days}d · ${alive} tracks · ${fmtMoney(ui.st.agency.funds)}</span></div>
          <div class="kv-row"><span class="k">Console Audio</span><span class="v"><button class="btn sm ${A.isOn() ? "on" : ""}" id="sys-audio">${A.isOn() ? "AUDIO ON" : "AUDIO OFF"}</button></span></div>
          <div class="kv-row"><span class="k">Navigation Layout</span><span class="v"><button class="btn sm" id="sys-surf">${surfLabel}</button></span></div>
        </div>
        ${Theme ? `
        <div class="sec-rule">
          <div class="sec-label"><span>APPEARANCE // THEME &amp; HIGHLIGHT COLOR</span><span class="dim">${curAccent.toUpperCase()}</span></div>
          <div class="seg-strip three" style="margin-bottom:10px;">
            ${Theme.THEMES.map(t => `<button type="button" data-sys-theme="${t.id}" class="${t.id === curTheme ? "on" : ""}">${t.short}</button>`).join("")}
          </div>
          <div class="ap-swatches" style="grid-template-columns:repeat(8, 1fr);margin-bottom:8px;">
            ${Theme.ACCENT_PRESETS.map(p => `<button type="button" class="ap-dot ${p.hex === curAccent ? "on" : ""}" data-sys-accent="${p.hex}" title="${p.name}" style="background:${p.hex};"></button>`).join("")}
          </div>
          <div class="toolbar" style="margin-bottom:0;">
            <label class="dim" for="sys-color-inp" style="font-size:11px;">CUSTOM HEX:</label>
            <input type="color" id="sys-color-inp" value="${curAccent}" style="width:48px;height:28px;border:1px solid var(--rule);background:transparent;cursor:pointer;">
            <button class="btn sm" id="sys-accent-reset" type="button">DEFAULT ORANGE</button>
          </div>
        </div>` : ""}
        <div class="sec-rule">
          <div class="sec-label"><span class="crit">DANGER ZONE // RESET UNIVERSE SAVE</span></div>
          <div class="readout-lines">Erases your local save (<b>T+${days}d, ${fmtMoney(ui.st.agency.funds)}</b>) and seeds a fresh ${E.VERSION} Solar System. Type <b>RESET</b> below to enable.</div>
          <div class="toolbar">
            <input class="search" id="sys-reset-inp" placeholder="Type RESET to confirm">
            <button class="btn danger" id="sys-reset-go" disabled>WIPE &amp; RESEED</button>
          </div>
        </div>
        <div class="modal-actions" style="margin-top:10px;">
          <button class="btn" id="sys-close">CLOSE</button>
        </div>
      </div>`;
    document.body.appendChild(ov);
    ov.onclick = ev => { if (ev.target === ov) closeModal(ov); };
    ov.querySelector("#sys-close").onclick = () => closeModal(ov);
    ov.querySelector("#sys-audio").onclick = () => { A.toggle(); closeModal(ov); openSettingsModal(); if (ui.app === "track") renderTrack(document.getElementById("workspace")); };
    ov.querySelector("#sys-surf").onclick = () => {
      const order = ["guided", "mission", "full"];
      ui.surfaceMode = order[(order.indexOf(ui.surfaceMode) + 1) % order.length];
      saveSurfaceMode(); renderAll(); closeModal(ov); openSettingsModal();
    };
    if (Theme) {
      ov.querySelectorAll("[data-sys-theme]").forEach(b => {
        b.onclick = () => { Theme.setTheme(b.getAttribute("data-sys-theme")); closeModal(ov); openSettingsModal(); };
      });
      ov.querySelectorAll("[data-sys-accent]").forEach(b => {
        b.onclick = () => { Theme.setAccent(b.getAttribute("data-sys-accent")); closeModal(ov); openSettingsModal(); };
      });
      const ci = ov.querySelector("#sys-color-inp");
      if (ci) ci.oninput = ev => { Theme.setAccent(ev.target.value); };
      const cr = ov.querySelector("#sys-accent-reset");
      if (cr) cr.onclick = () => { Theme.setAccent(Theme.DEFAULT_ACCENT); closeModal(ov); openSettingsModal(); };
    }
    const inp = ov.querySelector("#sys-reset-inp");
    const btn = ov.querySelector("#sys-reset-go");
    inp.oninput = () => { btn.disabled = inp.value.trim().toUpperCase() !== "RESET"; };
    btn.onclick = () => {
      if (inp.value.trim().toUpperCase() !== "RESET") return;
      localStorage.removeItem(SAVE_KEY);
      if (Orbi && Orbi.resetSeen) Orbi.resetSeen();
      ui.st = E.seedState(2026, 365);
      lastPhysicsS = ui.st.nowS;
      const w0 = ui.st.objects.find(o => o.designation === "WREN-01") || ui.st.objects[0];
      ui.selectedObjId = w0.id; ui.selectedProbeId = w0.id; ui.previewOffsetS = 0; ui.latestRewardCard = null;
      V3.setPreset(ui.cam, "Earth_LEO");
      saveStateNow(); closeModal(ov);
      setMsg(`Fresh ${E.VERSION} Solar System seeded (${ui.st.objects.filter(o => o.alive).length} tracks · ${fmtMoney(ui.st.agency.funds)}).`);
      renderAll();
    };
  }

  function openReturnDigest(digest, titlePrefix = "SINCE LAST SHIFT") {
    if (!digest || digest.elapsedS < 300) return;
    const ov = document.createElement("div");
    ov.className = "modal-backdrop";
    const topEvs = (digest.newEvents || []).slice(-5).reverse();
    const pendingDec = (ui.st.decisions || []).find(d => !d.resolved);
    const unsoldSci = (ui.st.scienceQueue || []);
    const readyCtr = (ui.st.agency.contracts || []).find(c => !c.completed && c.accepted && E.contractFulfilled(ui.st, c));

    let inviteHtml = "";
    if (pendingDec) {
      inviteHtml = `<div class="decision-card" style="margin:10px 0 12px;"><div class="dt">OPTIONAL INVITATION: ${pendingDec.title}</div><div class="dd">${pendingDec.detail}</div></div>`;
    } else if (readyCtr) {
      inviteHtml = `<div class="result-card" style="margin:10px 0 12px;"><div class="rt">CONTRACT READY TO CLAIM: ${readyCtr.title}</div><div class="rd">Open AGENCY to collect +${fmtMoney(readyCtr.reward)}.</div></div>`;
    } else if (unsoldSci.length > 0) {
      const tot = unsoldSci.reduce((s, p) => s + p.amount, 0);
      inviteHtml = `<div class="result-card" style="margin:10px 0 12px;"><div class="rt">${unsoldSci.length} CALIBRATED SCIENCE PACKAGE(S) READY</div><div class="rd">Broker in RECORDS → SPECTRA for +${fmtMoney(tot)}.</div></div>`;
    }

    ov.innerHTML = `
      <div class="modal-card">
        <div class="hk">0RB1T ${E.VERSION.toUpperCase()} // ${titlePrefix}</div>
        <div class="ht">ELAPSED ${fmtDur(digest.elapsedS).toUpperCase()}</div>
        <div class="kv-list">
          <div class="kv-row"><span class="k">Net treasury change</span><span class="v ${digest.netFunds >= 0 ? "ok" : "sig"}">${digest.netFunds >= 0 ? "+" : ""}${fmtMoney(digest.netFunds)}</span></div>
          <div class="kv-row"><span class="k">Upkeep / Passive income</span><span class="v">-${fmtMoney(digest.burn)} / +${fmtMoney(digest.passive)}</span></div>
          <div class="kv-row"><span class="k">Operations completed</span><span class="v">${(digest.completedOps || []).length}</span></div>
        </div>
        ${topEvs.length > 0 ? `<div class="sec-label"><span>NOTABLE EVENTS (${topEvs.length})</span><span class="dim">TAP TO FOCUS</span></div>` +
          topEvs.map(e => `<div class="ev-row" ${e.objId ? `style="cursor:pointer;" data-dig-focus="${e.objId}"` : ""}><div class="h ${e.kind === "COLLISION" ? "crit" : (e.kind === "INTERSTELLAR" || e.kind === "GRAVITY" ? "sig" : "")}">${e.headline}</div><div class="d">${e.detail}</div></div>`).join("")
          : (!pendingDec ? `<div class="dim" style="margin-bottom:10px;">Quiet orbital window — all probes nominal and offline grace active.</div>` : "")}
        ${inviteHtml}
        <div class="modal-actions">
          <button class="btn cta" id="dig-ok">RESUME WORKSTATION</button>
        </div>
      </div>`;
    document.body.appendChild(ov);
    ov.onclick = ev => { if (ev.target === ov) closeModal(ov); };
    ov.querySelector("#dig-ok").onclick = () => closeModal(ov);
    ov.querySelectorAll("[data-dig-focus]").forEach(el => {
      el.onclick = () => { closeModal(ov); focusSelectedInTrack(Number(el.getAttribute("data-dig-focus"))); };
    });
  }

  // ---- TOP UTILITY & SIMPLIFIED TAPE-DECK CONTROLS ----
  const btnSkyMode = document.getElementById("btn-sky-mode");
  if (btnSkyMode) btnSkyMode.onclick = () => { A.playClick(); toggleSharedSkyMode(); };
  const btnRealSky = document.getElementById("btn-realsky");
  if (btnRealSky && RS) btnRealSky.onclick = () => {
    A.playClick();
    const m = RS.cycleMode();
    if (m !== "OFF" && !window.ORBIT_STANDALONE) RS.refreshFromServer(mpBaseUrl());
    if (m === "OFF") { ui.selectedRealId = null; if (ui.cam.focusRealId) V3.exitFocus(ui.cam); }
    setMsg(`Real-World Sky set to ${m} (${RS.getMeta().count} real spacecraft & NASA/JPL NEOs).`);
    renderAll();
  };
  document.getElementById("btn-guide").onclick = () => { A.playClick(); openShiftGuide(); };
  document.getElementById("btn-sys").onclick = () => { A.playClick(); openSettingsModal(); };
  const btnClockPolicy = document.getElementById("btn-clock-policy");
  if (btnClockPolicy) btnClockPolicy.onclick = () => {
    const next = ui.st.clockPolicy === "MULTIPLAYER_REALTIME" ? "SOLO_SANDBOX" : "MULTIPLAYER_REALTIME";
    ui.st.clockPolicy = next;
    if (next === "MULTIPLAYER_REALTIME" && ui.timeRate !== 1) ui.timeRate = 1;
    A.playClick(); saveState();
    setMsg(next === "MULTIPLAYER_REALTIME" ? "Strict 1:1 Live Multiplayer clock enabled (warp locked)." : "Solo Sandbox clock enabled (time warp available).");
    renderAll();
  };

  for (const [id, rate] of [["spd-0", 0], ["spd-1", 1], ["spd-60", 60], ["spd-1k", 1000], ["spd-10k", 10000]]) {
    document.getElementById(id).onclick = () => {
      if (ui.st.clockPolicy === "MULTIPLAYER_REALTIME" && rate !== 1) {
        setMsg("LIVE 1:1 MULTIPLAYER CLOCK: Speed locked at 1x.");
        return;
      }
      ui.timeRate = rate;
      ui.advOpen = false;
      document.getElementById("adv-popover").classList.remove("open");
      updateChrome(true);
      setMsg(rate === 0 ? "Simulation paused." : `Orbital propagation running at ${rate}x.`);
    };
  }
  document.getElementById("btn-next-op").onclick = fastForwardNextOp;
  document.getElementById("btn-adv-toggle").onclick = ev => {
    ev.stopPropagation();
    ui.advOpen = !ui.advOpen;
    document.getElementById("adv-popover").classList.toggle("open", ui.advOpen);
  };
  document.getElementById("btn-step-1h").onclick = () => {
    ui.advOpen = false; document.getElementById("adv-popover").classList.remove("open");
    ui.previewOffsetS = 0;
    const dig = advanceSimTo(ui.st.nowS + 3600);
    if (dig.completedOps.length) handleCompletedOps(dig.completedOps);
    saveState(); setMsg("Advanced simulation +1 hour."); renderAll();
  };
  document.getElementById("btn-step-12h").onclick = () => {
    ui.advOpen = false; document.getElementById("adv-popover").classList.remove("open");
    ui.previewOffsetS = 0;
    const dig = advanceSimTo(ui.st.nowS + 12 * 3600);
    if (dig.completedOps.length) handleCompletedOps(dig.completedOps);
    saveState(); renderAll();
    openReturnDigest(dig, "12-HOUR SHIFT SUMMARY");
  };
  document.getElementById("btn-step-90d").onclick = () => {
    const pending = (ui.st.decisions || []).filter(d => !d.resolved);
    if (pending.length > 0 && !ui.warn90dConfirmed) {
      ui.warn90dConfirmed = true;
      setMsg("Active Universe Alert pending in TRACK — click +90d again to advance anyway.");
      return;
    }
    ui.warn90dConfirmed = false;
    ui.advOpen = false; document.getElementById("adv-popover").classList.remove("open");
    ui.previewOffsetS = 0;
    const dig = advanceSimTo(ui.st.nowS + 90 * 86400);
    if (dig.completedOps.length) handleCompletedOps(dig.completedOps);
    saveState(); renderAll();
    openReturnDigest(dig, "90-DAY TRANSIT DIGEST");
  };

  // Visual-only Orbit Preview Scrubber (±3h without mutating live simulation clock or economy!)
  const tl = document.getElementById("timeline-track");
  let scrubbing = false;
  function scrubAt(ev) {
    const rc = tl.getBoundingClientRect();
    const frac = Math.max(0, Math.min(1, (ev.clientX - rc.left) / Math.max(1, rc.width)));
    const off = Math.round((frac - 0.5) * 21600);
    ui.previewOffsetS = Math.abs(off) < 180 ? 0 : off;
    A.playTapeTick();
    updateChrome(true);
  }
  tl.onpointerdown = ev => { scrubbing = true; tl.setPointerCapture(ev.pointerId); scrubAt(ev); };
  tl.onpointermove = ev => { if (scrubbing) scrubAt(ev); };
  tl.onpointerup = ev => { scrubbing = false; try { tl.releasePointerCapture(ev.pointerId); } catch (_) {} };
  document.getElementById("btn-preview-live").onclick = () => {
    ui.previewOffsetS = 0; A.playClick(); updateChrome(true);
    setMsg("Returned viewport to live simulation time.");
  };

  window.addEventListener("keydown", ev => {
    if (ev.target && (ev.target.tagName === "INPUT" || ev.target.tagName === "TEXTAREA")) return;
    if (ev.key === "Escape") {
      if (activeGlossEl) { closeGlossary(); return; }
      const modal = document.querySelector(".modal-backdrop:not(.hidden), .handover-banner:not(.hidden)");
      if (modal) { closeModal(modal); return; }
      if (ui.cam.focusObjId != null) {
        V3.exitFocus(ui.cam);
        if (ui.app === "track") { renderTrack(document.getElementById("workspace")); updateChrome(true); }
        return;
      }
    }
    if ((ev.key === "f" || ev.key === "F") && ui.app === "track") { focusSelectedInTrack(ui.selectedObjId); return; }
    if (ev.key === "g" || ev.key === "G") { ui.cam.gridOn = !ui.cam.gridOn; if (ui.app === "track") renderTrack(document.getElementById("workspace")); return; }
    const idx = parseInt(ev.key, 10) - 1;
    if (idx >= 0 && idx < ALL_APPS.length) navigateTo(ALL_APPS[idx].id);
  });
  window.addEventListener("resize", () => { if (ui.app === "traject" || ui.app === "spectra") renderAll(); });

  // Battery-friendly visibility handling + Return Digest after >=10min away
  let hiddenAtMs = 0;
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) {
      hiddenAtMs = Date.now();
      saveStateNow();
    } else if (hiddenAtMs > 0) {
      const awayS = Math.floor((Date.now() - hiddenAtMs) / 1000);
      hiddenAtMs = 0;
      if (awayS > 5 && ui.timeRate > 0) {
        const dig = advanceSimTo(ui.st.nowS + Math.min(awayS, 90 * E.DAY_S));
        if (dig.completedOps.length) handleCompletedOps(dig.completedOps);
        updateChrome(true);
        if (ui.app === "track") { updateTrackInspector(); updateQuickBar(); }
        if (awayS >= 600) openReturnDigest(dig, "SINCE LAST SHIFT");
      }
      lastMs = performance.now();
    }
  });
  window.addEventListener("pagehide", saveStateNow);

  // Smooth 60 FPS continuous 3D animation + live operation completions!
  let lastMs = performance.now();
  let lastChromeTick = 0;
  let lastInspTick = 0;
  function animFrame(nowMs) {
    requestAnimationFrame(animFrame);
    if (document.hidden) return;
    const dt = Math.min(0.1, Math.max(0, (nowMs - lastMs) / 1000));
    lastMs = nowMs;

    if (ui.timeRate > 0) {
      const nextS = ui.st.nowS + dt * ui.timeRate;
      const dueCmd = Array.isArray(ui.st.cmdQueue) && ui.st.cmdQueue.some(c => !c.executed && nextS >= c.deliverAtS);
      const dueTr = Array.isArray(ui.st.transfers) && ui.st.transfers.some(t => !t.completed && nextS >= t.arriveS);
      const dueShuttle = Array.isArray(ui.st.shuttleLoops) && ui.st.shuttleLoops.some(s => s.active && nextS >= s.lastHaulS + s.intervalS);
      const duePeriodic = (nextS - lastPhysicsS) >= 300 && (nowMs - lastPhysicsWallMs) >= 250;

      let stateChanged = false;
      if (dueCmd || dueTr || dueShuttle || duePeriodic) {
        const dig = advanceSimTo(nextS);
        if (dig.completedOps.length) handleCompletedOps(dig.completedOps);
        if (dueCmd || dueTr || dueShuttle || dig.completedOps.length || dig.newDecisions.length) {
          saveState();
          stateChanged = true;
        }
      } else {
        ui.st.nowS = nextS;
        if (ui.st.operations && ui.st.operations.some(op => !op.completed && ui.st.nowS >= op.endS)) {
          const done = E.advanceOperations(ui.st, ui.st.nowS);
          if (done.length) { handleCompletedOps(done); stateChanged = true; }
        }
      }
      if (stateChanged) renderAll();
    }

    if (nowMs - lastChromeTick >= 180) {
      lastChromeTick = nowMs;
      updateChrome(false);
    }

    if (ui.app === "track" || ui.surfaceMode === "mission") {
      V3.stepCamera(ui.cam, dt);
      const c = document.getElementById("track-canvas");
      let frameInfo = null;
      if (c) frameInfo = V3.renderViewport3D(c, ui.st, ui.cam, ui.selectedObjId, ui.previewOffsetS, ui.selectedRealId);

      const isClose = !!(ui.cam.focusObjId != null && ui.cam.distKm < 260);
      const focO = isClose ? findObj(ui.cam.focusObjId) : null;
      A.updateAmbient(isClose, !!(focO && (focO.kind === "DER" || focO.kind === "UNID")));

      if (nowMs - lastInspTick > 450) {
        lastInspTick = nowMs;
        // Live tick active operation bars smoothly without rebuilding the inspector DOM
        for (const op of (ui.st.operations || [])) {
          if (op.completed) continue;
          const bar = document.querySelector(`[data-op-bar="${op.id}"]`);
          if (bar) {
            const rem = Math.max(0, op.endS - ui.st.nowS);
            const pct = Math.min(100, Math.max(4, ((ui.st.nowS - op.startS) / Math.max(1, op.durationS)) * 100));
            const fill = bar.querySelector(".bar-fill");
            const spans = bar.querySelectorAll(".bar-txt span");
            if (fill) fill.style.width = `${pct.toFixed(1)}%`;
            if (spans.length >= 2) spans[1].textContent = fmtDur(rem);
          }
        }
        const obj = findObj(ui.selectedObjId);
        if (obj) {
          const par = E.BODIES[obj.orbit.parent];
          const oRel = E.keplerToState(obj.orbit, ui.st.nowS);
          const eP = E.bodyHelio("Earth", ui.st.nowS).p;
          const oH = E.objHelio(obj.orbit, ui.st.nowS);
          const altKm = Math.max(0, E.vLen(oRel.p) - par.r);
          const lt = E.vDist(eP, oH.p) / E.C_KM_S;
          const elAlt = document.getElementById("kv-alt");
          const elVel = document.getElementById("kv-vel");
          const elLt = document.getElementById("kv-lt");
          if (elAlt) elAlt.textContent = altKm >= 1e6 ? `${(altKm / E.AU_KM).toFixed(3)} AU` : `${altKm.toFixed(1)} km`;
          if (elVel) elVel.textContent = `${E.vLen(oRel.v).toFixed(2)} km/s`;
          if (elLt) elLt.textContent = lt < 120 ? `${lt.toFixed(1)} s` : `${(lt / 60).toFixed(2)} min`;
          const elLink = (frameInfo && frameInfo.selTelemetry) || V3.computeEclipseAndLink(ui.st, obj, ui.st.nowS);
          const lnkEl = document.getElementById("insp-link");
          if (lnkEl) { lnkEl.textContent = elLink.linkLabel; lnkEl.className = "v" + (elLink.linkOk ? (elLink.viaRelay ? " ok" : "") : " sig"); }
        }
      }
    } else {
      A.updateAmbient(false, false);
    }

    if ((ui.st.nextEventSeq || 0) > ui.lastEventSeqSeen) {
      const fresh = ui.st.events.filter(e => e.seq > ui.lastEventSeqSeen && !e.historical);
      ui.lastEventSeqSeen = ui.st.nextEventSeq || 0;
      if (fresh.some(e => e.kind === "COLLISION" || e.kind === "GRAVITY" || e.kind === "INTERSTELLAR")) {
        A.playAlert();
      }
    }
  }

  // First-visit non-auto-dismissing Handover Modal (explicit Audio On / Silent choice!)
  let isFirstVisit = false;
  try { isFirstVisit = localStorage.getItem(ONBOARD_KEY) !== "1"; } catch (_) {}

  if (ui.mp.connected && mpBaseUrl()) mpSyncNow(true);
  if (RS && !window.ORBIT_STANDALONE) RS.refreshFromServer(mpBaseUrl());
  setInterval(() => { if (!document.hidden && ui.mp.connected && mpBaseUrl()) mpSyncNow(false); }, 10000);

  saveStateNow();
  if (Acct) {
    Acct.init({
      getState: () => ui.st,
      applyCloudState: cloudSt => {
        if (!cloudSt || cloudSt.version !== 1 || !Array.isArray(cloudSt.objects) || cloudSt.objects.length < 50) return;
        ui.st = E.migrateState(cloudSt);
        lastPhysicsS = ui.st.nowS;
        const w0 = ui.st.objects.find(o => o.alive && o.owner === ui.st.agency.id && o.kind === "PRB") || ui.st.objects[0];
        if (w0) { ui.selectedObjId = w0.id; ui.selectedProbeId = w0.id; }
        ui.previewOffsetS = 0;
        ui.latestRewardCard = null;
        try { localStorage.setItem(SAVE_KEY, JSON.stringify(ui.st)); } catch (_) {}
        renderAll();
      },
      onMessage: setMsg,
      onPlayClick: () => A.playClick(),
      onPlaySignal: () => A.playSignal(),
    });
  }
  if (Orbi) {
    Orbi.init({
      getState: () => ui.st,
      getApp: () => ui.app,
      navigateTo,
      focusObj: (id, opKind) => {
        focusSelectedInTrack(id);
        if (opKind) {
          ui.selectedOpKind = opKind;
          if (ui.app === "track") updateTrackInspector();
        }
      },
      selectStarterPreset: () => {
        ui.launchTarget = "Earth";
        ui.bp = {
          name: "0RB1T-SAT-1", bus: "MicroSat", prop: "Hydrazine", propKg: 400,
          powerSource: "Solar", heatShieldKg: 0, radHardening: 0.25,
          instruments: ["Optical", "RelayDish"], launcher: "Small",
        };
      },
      onMessage: setMsg,
      onPlayClick: () => A.playClick(),
      onPlaySignal: () => A.playSignal(),
      openAccountModal: () => { if (Acct) Acct.openModal("register"); },
    });
  }
  if (Theme && Theme.subscribe) {
    Theme.subscribe(() => {
      if (ui.app === "traject" || ui.app === "spectra" || ui.surfaceMode === "mission") renderAll();
    });
  }
  renderAll();
  if (openAccountOnBoot && Acct) Acct.openModal();
  else if (isFirstVisit) openHandoverModal(true);
  else if (initialOfflineDigest) openReturnDigest(initialOfflineDigest, "SINCE LAST SHIFT");
  requestAnimationFrame(animFrame);
})();
