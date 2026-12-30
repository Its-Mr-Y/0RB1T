// 0RB1T v5 (0RB1T.MR-Y.DEV) -- Real-World Sky Layer (Live CelesTrak GP + NASA/JPL SBDB/CAD + JWST SE-L2)
// Propagates real spacecraft and Near-Earth Objects at real wall-clock UTC time alongside (or instead of) the game fleet.
// Zero impact on game economy or saves; 100% offline-safe via baked ORBIT_REALSKY_BAKED baseline.
(function (global) {
  "use strict";

  const MODE_KEY = "0rb1t_realsky_mode_v5";
  const MODES = ["OFF", "OVERLAY", "ONLY"];
  const MU_EARTH = 398600.4418;
  const R_EARTH = 6371.0;
  const J2_EARTH = 1.08262668e-3;
  const DAY_S = 86400.0;
  const DEG2RAD = Math.PI / 180;

  let mode = loadMode();
  let catalog = normalizeCatalog(global.ORBIT_REALSKY_BAKED);
  let lastEtag = "";
  let liveFetched = false;
  let byIdMap = new Map();
  const listeners = new Set();

  function rebuildIndex() {
    byIdMap = new Map();
    for (const o of (catalog.objects || [])) byIdMap.set(o.id, o);
  }
  rebuildIndex();

  function loadMode() {
    try {
      const v = localStorage.getItem(MODE_KEY);
      if (v === "OFF" || v === "OVERLAY" || v === "ONLY") return v;
    } catch (_) {}
    return "OFF";
  }

  function wrap2Pi(r) {
    const m = r % (2 * Math.PI);
    return m < 0 ? m + 2 * Math.PI : m;
  }

  function normalizeCatalog(raw) {
    if (!raw || !Array.isArray(raw.objects)) {
      return { schema: 1, generated_utc: "", generated_s: 0, sources: [], research_url: "https://mr-y.dev/research/", count: 0, objects: [] };
    }
    const objs = [];
    for (const r of raw.objects) {
      if (!r || !r.id || !r.name) continue;
      const parent = r.parent === "Earth" ? "Earth" : "Sun";
      let aKm = Number(r.a_km || 0);
      const mm = Number(r.mean_motion_rev_day || 0);
      const ecc = Number(r.e || 0);
      if (parent === "Earth" && mm > 0) {
        const nRadS = (mm * 2 * Math.PI) / DAY_S;
        aKm = Math.cbrt(MU_EARTH / (nRadS * nRadS));
      }
      if (!Number.isFinite(aKm) || aKm <= 0 || !Number.isFinite(ecc) || ecc < 0 || ecc >= 0.999) continue;
      const epochS = Number(r.epoch_s || raw.generated_s || Math.floor(Date.now() / 1000));
      objs.push({
        id: String(r.id),
        name: String(r.name),
        category: String(r.category || (parent === "Earth" ? "SAT" : "NEO")),
        parent,
        noradId: Number(r.norad_id || 0),
        cospar: String(r.cospar || ""),
        source: String(r.source || "CelesTrak / NASA JPL"),
        epochUtc: String(r.epoch_utc || ""),
        epochS,
        meanMotion: mm,
        lagrange: String(r.lagrange || ""),
        caDate: String(r.ca_date || ""),
        caDistAu: Number(r.ca_dist_au || 0),
        vRelKms: Number(r.v_rel_kms || 0),
        hMag: Number(r.h_mag || 0),
        pha: Boolean(r.pha),
        note: String(r.note || ""),
        isRealSky: true,
        orbit: {
          parent,
          a: aKm,
          e: ecc,
          i: Number(r.i_deg || 0) * DEG2RAD,
          lan: wrap2Pi(Number(r.lan_deg || 0) * DEG2RAD),
          argp: wrap2Pi(Number(r.argp_deg || 0) * DEG2RAD),
          m0: wrap2Pi(Number(r.ma_deg || 0) * DEG2RAD),
          epoch: epochS,
        },
        iDeg: Number(r.i_deg || 0),
        lanDeg: Number(r.lan_deg || 0),
        argpDeg: Number(r.argp_deg || 0),
        maDeg: Number(r.ma_deg || 0),
      });
    }
    return {
      schema: raw.schema || 1,
      generated_utc: String(raw.generated_utc || ""),
      generated_s: Number(raw.generated_s || 0),
      sources: Array.isArray(raw.sources) ? raw.sources : ["CelesTrak GP JSON", "NASA/JPL SBDB & CAD"],
      research_url: String(raw.research_url || "https://mr-y.dev/research/"),
      count: objs.length,
      objects: objs,
    };
  }

  // Exact J2-secular Earth GP + JWST Sun-Earth L2 Halo + NASA/JPL Heliocentric Kepler propagator (mirrors phys_realsky.odin 1:1)
  function effectiveOrbitAt(obj, nowUtcS) {
    const el = obj.orbit;
    if (el.parent !== "Earth" || obj.lagrange === "SE-L2" || el.a <= R_EARTH || el.e >= 0.99) return el;
    const dt = nowUtcS - el.epoch;
    if (Math.abs(dt) < 1) return el;
    const n = Math.sqrt(MU_EARTH / (el.a * el.a * el.a));
    const p = el.a * (1 - el.e * el.e);
    if (p <= 100) return el;
    const fac = 1.5 * n * J2_EARTH * (R_EARTH / p) * (R_EARTH / p);
    const ci = Math.cos(el.i);
    return {
      parent: el.parent,
      a: el.a,
      e: el.e,
      i: el.i,
      lan: wrap2Pi(el.lan - fac * ci * dt),
      argp: wrap2Pi(el.argp + 0.5 * fac * (5 * ci * ci - 1) * dt),
      m0: el.m0,
      epoch: el.epoch,
    };
  }

  function propagateState(obj, nowUtcS, bodyCache) {
    const E = global.OrbitEngine;
    if (!obj || !E) return { helio: [0, 0, 0], rel: [0, 0, 0], vel: [0, 0, 0] };

    if (obj.lagrange === "SE-L2") {
      const earthState = E.bodyHelio("Earth", nowUtcS);
      const ep = bodyCache && bodyCache.Earth ? bodyCache.Earth : earthState.p;
      const ev = earthState.v;
      const re = Math.hypot(ep[0], ep[1], ep[2]) || 1;
      const rHat = [ep[0] / re, ep[1] / re, ep[2] / re];
      const hVec = E.vCross(ep, ev);
      const hHat = E.vNorm(hVec);
      const tHat = E.vNorm(E.vCross(hHat, rHat));
      const l2Base = [rHat[0] * re * 1.010034, rHat[1] * re * 1.010034, rHat[2] * re * 1.010034];
      const omega = (2 * Math.PI) / (180 * DAY_S);
      const phase = omega * (nowUtcS - 1640433600);
      const cP = Math.cos(phase), sP = Math.sin(phase), sP2 = Math.sin(phase + 0.5), cP2 = Math.cos(phase + 0.5);
      const helio = [
        l2Base[0] + rHat[0] * 250000 * cP + tHat[0] * 500000 * sP + hHat[0] * 240000 * sP2,
        l2Base[1] + rHat[1] * 250000 * cP + tHat[1] * 500000 * sP + hHat[1] * 240000 * sP2,
        l2Base[2] + rHat[2] * 250000 * cP + tHat[2] * 500000 * sP + hHat[2] * 240000 * sP2,
      ];
      const vel = [
        ev[0] * 1.010034 + (-250000 * omega * sP) * rHat[0] + (500000 * omega * cP) * tHat[0] + (240000 * omega * cP2) * hHat[0],
        ev[1] * 1.010034 + (-250000 * omega * sP) * rHat[1] + (500000 * omega * cP) * tHat[1] + (240000 * omega * cP2) * hHat[1],
        ev[2] * 1.010034 + (-250000 * omega * sP) * rHat[2] + (500000 * omega * cP) * tHat[2] + (240000 * omega * cP2) * hHat[2],
      ];
      return { helio, rel: helio, vel };
    }

    const eff = effectiveOrbitAt(obj, nowUtcS);
    const st = E.keplerToState(eff, nowUtcS);
    if (eff.parent === "Sun") {
      return { helio: st.p, rel: st.p, vel: st.v };
    }
    const par = (bodyCache && bodyCache[eff.parent]) ? bodyCache[eff.parent] : E.bodyHelio(eff.parent, nowUtcS).p;
    return {
      helio: [par[0] + st.p[0], par[1] + st.p[1], par[2] + st.p[2]],
      rel: st.p,
      vel: st.v,
    };
  }

  function periodMinutes(obj) {
    const E = global.OrbitEngine;
    if (!obj || !E) return 0;
    if (obj.lagrange === "SE-L2") return 180 * 1440;
    if (obj.meanMotion > 0) return 1440 / obj.meanMotion;
    return E.keplerPeriod(obj.orbit) / 60;
  }

  function perigeeApogeeKm(obj) {
    const a = obj.orbit.a, e = obj.orbit.e;
    const peri = a * (1 - e), apo = a * (1 + e);
    if (obj.parent === "Earth") {
      return { periAltKm: Math.max(0, peri - R_EARTH), apoAltKm: Math.max(0, apo - R_EARTH) };
    }
    const au = (global.OrbitEngine && global.OrbitEngine.AU_KM) || 149597870.7;
    return { periAu: peri / au, apoAu: apo / au };
  }

  function notify() {
    listeners.forEach(fn => { try { fn(mode, catalog); } catch (_) {} });
  }

  function setMode(next) {
    if (!MODES.includes(next)) return;
    mode = next;
    try { localStorage.setItem(MODE_KEY, mode); } catch (_) {}
    notify();
  }

  function cycleMode() {
    const idx = MODES.indexOf(mode);
    setMode(MODES[(idx + 1) % MODES.length]);
    return mode;
  }

  let lastFetchMs = 0;

  async function refreshFromServer(apiBase, force = false) {
    if (global.ORBIT_STANDALONE) return false;
    if (typeof fetch !== "function") return false;
    if (!force && liveFetched && (Date.now() - lastFetchMs) < 300000) return true;
    const base = String(apiBase || "").replace(/\/+$/, "");
    const url = `${base}/api/v1/realsky`;
    try {
      const headers = {};
      if (lastEtag) headers["If-None-Match"] = lastEtag;
      const res = await fetch(url, { headers });
      if (res.status === 304) { liveFetched = true; lastFetchMs = Date.now(); return true; }
      if (!res.ok) return false;
      const et = res.headers.get("etag") || "";
      const data = await res.json();
      if (data && Array.isArray(data.objects) && data.objects.length >= 15) {
        catalog = normalizeCatalog(data);
        rebuildIndex();
        if (et) lastEtag = et;
        liveFetched = true;
        lastFetchMs = Date.now();
        notify();
        return true;
      }
    } catch (_) {}
    return false;
  }

  function modeLabel(m) {
    const v = m || mode;
    if (v === "OVERLAY") return "REAL SKY: OVERLAY";
    if (v === "ONLY") return "REAL SKY: ONLY";
    return "REAL SKY: OFF";
  }

  global.OrbitRealSky = {
    MODES,
    getMode: () => mode,
    setMode,
    cycleMode,
    modeLabel,
    isActive: () => mode !== "OFF",
    isOnly: () => mode === "ONLY",
    isLiveFetched: () => liveFetched,
    getObjects: () => catalog.objects || [],
    getById: id => byIdMap.get(id) || null,
    getMeta: () => ({
      generatedUtc: catalog.generated_utc,
      generatedS: catalog.generated_s,
      sources: catalog.sources,
      researchUrl: catalog.research_url,
      count: catalog.count,
      liveFetched,
    }),
    effectiveOrbitAt,
    propagateState,
    periodMinutes,
    perigeeApogeeKm,
    refreshFromServer,
    subscribe: fn => { listeners.add(fn); return () => listeners.delete(fn); },
  };
  if (typeof module !== "undefined" && module.exports) module.exports = global.OrbitRealSky;
})(typeof window !== "undefined" ? window : globalThis);
