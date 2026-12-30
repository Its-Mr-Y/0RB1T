// 0RB1T (0RB1T.MR-Y.DEV) -- Browser Solar System Physics, 1,540+ Objects, Emergent Engine & Agency Economy
// Mirrors src/sim/{solar_system,universe,emergent,agency}.odin 1:1 with localStorage offline catch-up.
(function (global) {
  "use strict";

  const VERSION = "v4"; const VERSION_NUM = 4;
  const AU_KM = 149597870.7;
  const C_KM_S = 299792.458;
  const G0 = 9.80665;
  const DAY_S = 86400;
  const DEG2RAD = Math.PI / 180;
  const RAD2DEG = 180 / Math.PI;
  const SOLAR_EPOCH = 1700000000;
  const STARTING_FUNDS_USD = 4500000;
  const LOCAL_HELIO_REACH_AU = 0.45;
  const REFINERY_COST_USD = 1500000;
  const SOLAR_ARRAY_COST_USD = 600000;
  const RESUPPLY_COST_USD = 180000;
  const OFFLINE_GRACE_FLOOR_USD = 500000;
  const FIRST_LAUNCH_GRANT_USD = 1000000;

  const PROGRESS_RANKS = ["CADET", "OBSERVER", "ANALYST", "CONTRACTOR", "DIRECTOR", "ORBITAL MAGNATE"];

  function defaultProgress() {
    return {
      rank: "CADET",
      milestones: {
        observe: false,
        research: false,
        contract: false,
        launchSat: false,
        profitable: false,
      },
      firstLaunchGrantUsed: false,
      firstSatName: "",
      stats: {
        opsDone: 0,
        scienceSoldCount: 0,
        contractsClaimed: 0,
        satsLaunched: 0,
      },
    };
  }

  function computeDailyCashflow(st) {
    if (!st || !st.agency) {
      return { probes: 0, stations: 0, refineries: 0, relays: 0, burnDaily: 45000, refineryDaily: 0, tollDaily: 0, incomeDaily: 0, netDaily: -45000 };
    }
    let probes = 0, stations = 0, refineries = 0, relays = 0;
    for (const o of (st.objects || [])) {
      if (!o.alive || o.owner !== st.agency.id) continue;
      if (o.kind === "PRB") probes++;
      if (o.kind === "STN") {
        stations++;
        const refCnt = o.modules?.refinery || 0;
        if (refCnt > 0 && (o.modules?.supply == null ? 100 : o.modules.supply) > 10) refineries += refCnt;
      }
      if (o.isRelay && !o.inSafeMode) relays++;
    }
    const burnDaily = (st.agency.dailyBurn || 45000) + probes * 15000 + stations * 45000;
    const refineryDaily = refineries * 65000;
    const tollDaily = relays * 22000;
    const incomeDaily = refineryDaily + tollDaily;
    return {
      probes, stations, refineries, relays,
      burnDaily, refineryDaily, tollDaily, incomeDaily,
      netDaily: incomeDaily - burnDaily,
    };
  }

  function evaluateProgress(st) {
    if (!st) return defaultProgress();
    if (!st.progress || typeof st.progress !== "object") st.progress = defaultProgress();
    const pr = st.progress;
    if (!pr.milestones || typeof pr.milestones !== "object") pr.milestones = defaultProgress().milestones;
    if (!pr.stats || typeof pr.stats !== "object") pr.stats = defaultProgress().stats;

    const m = pr.milestones;
    const s = pr.stats;
    if (s.opsDone > 0 || (st.scienceQueue && st.scienceQueue.length > 0)) {
      m.observe = true;
    }
    const legacyAssaySold = Object.keys(st.scienceClaimed || {}).length > 0 && (st.scienceQueue || []).length === 0 && (st.agency?.scienceSold || 0) > 0;
    if (s.scienceSoldCount > 0 || legacyAssaySold) {
      m.observe = true;
      m.research = true;
    }
    if (s.contractsClaimed > 0 || (st.agency?.contracts || []).some(c => c.completed)) {
      m.contract = true;
    }
    const launchedSat = (st.objects || []).find(o => o.alive && o.owner === st.agency?.id && (o.kind === "PRB" || o.kind === "STN") && /^0RB1T-/.test(o.designation || ""));
    if (s.satsLaunched > 0 || pr.firstLaunchGrantUsed || launchedSat) {
      m.launchSat = true;
      if (!pr.firstSatName && launchedSat) pr.firstSatName = launchedSat.designation;
    }
    const cf = computeDailyCashflow(st);
    if (m.launchSat && (cf.netDaily >= 0 || (st.agency?.passiveRevenue || 0) >= 120000 || (cf.relays >= 2 && cf.refineries >= 1))) {
      m.profitable = true;
    }

    const doneCount = (m.observe ? 1 : 0) + (m.research ? 1 : 0) + (m.contract ? 1 : 0) + (m.launchSat ? 1 : 0) + (m.profitable ? 1 : 0);
    pr.rank = PROGRESS_RANKS[Math.min(PROGRESS_RANKS.length - 1, doneCount)];
    return pr;
  }

  const BODIES = {
    Sun:       { id:"Sun", name:"Sun", parent:"Sun", mu:1.3271244e11, r:696340, soi:1e13, isMoon:false, j2:2e-7, atmoTop:0, atmoScale:0, atmoRho0:0, radPeakKradDay:0 },
    Mercury:   { id:"Mercury", name:"Mercury", parent:"Sun", mu:22032, r:2439.7, soi:112000, j2:5.03e-5, atmoTop:0, atmoScale:0, atmoRho0:0, radPeakKradDay:0.01, orbit:{parent:"Sun",a:0.3871*AU_KM,e:0.2056,i:7*DEG2RAD,lan:48.33*DEG2RAD,argp:29.12*DEG2RAD,m0:3.05,epoch:SOLAR_EPOCH} },
    Venus:     { id:"Venus", name:"Venus", parent:"Sun", mu:324859, r:6051.8, soi:616000, j2:4.458e-6, atmoTop:260, atmoScale:15.9, atmoRho0:65.0, radPeakKradDay:0.005, orbit:{parent:"Sun",a:0.7233*AU_KM,e:0.0068,i:3.39*DEG2RAD,lan:76.68*DEG2RAD,argp:54.88*DEG2RAD,m0:0.87,epoch:SOLAR_EPOCH} },
    Earth:     { id:"Earth", name:"Earth", parent:"Sun", mu:398600.4418, r:6371, soi:924600, j2:1.08262668e-3, atmoTop:650, atmoScale:8.5, atmoRho0:1.225, radPeakKradDay:1.4, orbit:{parent:"Sun",a:1.0*AU_KM,e:0.0167,i:0,lan:0,argp:102.94*DEG2RAD,m0:1.75,epoch:SOLAR_EPOCH} },
    Moon:      { id:"Moon", name:"Luna", parent:"Earth", isMoon:true, mu:4902.8, r:1737.4, soi:66180, j2:2.027e-4, atmoTop:0, atmoScale:0, atmoRho0:0, radPeakKradDay:0.004, orbit:{parent:"Earth",a:384400,e:0.0549,i:5.145*DEG2RAD,lan:125.08*DEG2RAD,argp:318.15*DEG2RAD,m0:0.42,epoch:SOLAR_EPOCH} },
    Mars:      { id:"Mars", name:"Mars", parent:"Sun", mu:42828.37, r:3389.5, soi:577200, j2:1.96045e-3, atmoTop:180, atmoScale:11.1, atmoRho0:0.020, radPeakKradDay:0.006, orbit:{parent:"Sun",a:1.5237*AU_KM,e:0.0934,i:1.85*DEG2RAD,lan:49.56*DEG2RAD,argp:286.5*DEG2RAD,m0:0.34,epoch:SOLAR_EPOCH} },
    Phobos:    { id:"Phobos", name:"Phobos", parent:"Mars", isMoon:true, mu:0.00071, r:11.27, soi:20, j2:0, atmoTop:0, atmoScale:0, atmoRho0:0, radPeakKradDay:0, orbit:{parent:"Mars",a:9376,e:0.0151,i:1.09*DEG2RAD,lan:0,argp:0,m0:1.1,epoch:SOLAR_EPOCH} },
    Deimos:    { id:"Deimos", name:"Deimos", parent:"Mars", isMoon:true, mu:0.000096, r:6.2, soi:25, j2:0, atmoTop:0, atmoScale:0, atmoRho0:0, radPeakKradDay:0, orbit:{parent:"Mars",a:23463,e:0.0003,i:0.93*DEG2RAD,lan:0,argp:0,m0:2.4,epoch:SOLAR_EPOCH} },
    Ceres:     { id:"Ceres", name:"1 Ceres", parent:"Sun", mu:62.63, r:469.7, soi:28000, j2:0.02, atmoTop:0, atmoScale:0, atmoRho0:0, radPeakKradDay:0, orbit:{parent:"Sun",a:2.7675*AU_KM,e:0.0758,i:10.59*DEG2RAD,lan:80.33*DEG2RAD,argp:73.6*DEG2RAD,m0:1.35,epoch:SOLAR_EPOCH} },
    Jupiter:   { id:"Jupiter", name:"Jupiter", parent:"Sun", mu:126686534, r:69911, soi:48200000, j2:1.4736e-2, atmoTop:1200, atmoScale:27.0, atmoRho0:0.16, radPeakKradDay:18.5, orbit:{parent:"Sun",a:5.2044*AU_KM,e:0.0489,i:1.3*DEG2RAD,lan:100.46*DEG2RAD,argp:273.87*DEG2RAD,m0:0.35,epoch:SOLAR_EPOCH} },
    Io:        { id:"Io", name:"Io", parent:"Jupiter", isMoon:true, mu:5959.9, r:1821.6, soi:7800, j2:1.8e-3, atmoTop:0, atmoScale:0, atmoRho0:0, radPeakKradDay:14.0, orbit:{parent:"Jupiter",a:421700,e:0.0041,i:0.05*DEG2RAD,lan:0,argp:0,m0:0.5,epoch:SOLAR_EPOCH} },
    Europa:    { id:"Europa", name:"Europa", parent:"Jupiter", isMoon:true, mu:3202.7, r:1560.8, soi:10200, j2:4.3e-4, atmoTop:0, atmoScale:0, atmoRho0:0, radPeakKradDay:8.5, orbit:{parent:"Jupiter",a:671034,e:0.009,i:0.47*DEG2RAD,lan:0,argp:0,m0:1.9,epoch:SOLAR_EPOCH} },
    Ganymede:  { id:"Ganymede", name:"Ganymede", parent:"Jupiter", isMoon:true, mu:9887.8, r:2634.1, soi:24600, j2:1.2e-4, atmoTop:0, atmoScale:0, atmoRho0:0, radPeakKradDay:1.8, orbit:{parent:"Jupiter",a:1070412,e:0.0013,i:0.2*DEG2RAD,lan:0,argp:0,m0:3.8,epoch:SOLAR_EPOCH} },
    Callisto:  { id:"Callisto", name:"Callisto", parent:"Jupiter", isMoon:true, mu:7179.3, r:2410.3, soi:38700, j2:3.2e-5, atmoTop:0, atmoScale:0, atmoRho0:0, radPeakKradDay:0.25, orbit:{parent:"Jupiter",a:1882709,e:0.0074,i:0.19*DEG2RAD,lan:0,argp:0,m0:5.1,epoch:SOLAR_EPOCH} },
    Saturn:    { id:"Saturn", name:"Saturn", parent:"Sun", mu:37931187, r:58232, soi:54600000, j2:1.6298e-2, atmoTop:1600, atmoScale:59.5, atmoRho0:0.19, radPeakKradDay:2.2, orbit:{parent:"Sun",a:9.5826*AU_KM,e:0.0565,i:2.49*DEG2RAD,lan:113.67*DEG2RAD,argp:339.39*DEG2RAD,m0:5.53,epoch:SOLAR_EPOCH} },
    Titan:     { id:"Titan", name:"Titan", parent:"Saturn", isMoon:true, mu:8978.1, r:2574.7, soi:44300, j2:3.3e-5, atmoTop:600, atmoScale:40.0, atmoRho0:5.3, radPeakKradDay:0.05, orbit:{parent:"Saturn",a:1221870,e:0.0288,i:0.35*DEG2RAD,lan:0,argp:0,m0:1.2,epoch:SOLAR_EPOCH} },
    Enceladus: { id:"Enceladus", name:"Enceladus", parent:"Saturn", isMoon:true, mu:7.2, r:252.1, soi:520, j2:5.4e-3, atmoTop:0, atmoScale:0, atmoRho0:0, radPeakKradDay:0.3, orbit:{parent:"Saturn",a:237948,e:0.0047,i:0.02*DEG2RAD,lan:0,argp:0,m0:2.8,epoch:SOLAR_EPOCH} },
    Uranus:    { id:"Uranus", name:"Uranus", parent:"Sun", mu:5793939, r:25362, soi:51800000, j2:3.343e-3, atmoTop:800, atmoScale:27.7, atmoRho0:0.42, radPeakKradDay:0.6, orbit:{parent:"Sun",a:19.201*AU_KM,e:0.0457,i:0.77*DEG2RAD,lan:74*DEG2RAD,argp:96.99*DEG2RAD,m0:2.48,epoch:SOLAR_EPOCH} },
    Neptune:   { id:"Neptune", name:"Neptune", parent:"Sun", mu:6836529, r:24622, soi:86600000, j2:3.411e-3, atmoTop:700, atmoScale:19.7, atmoRho0:0.45, radPeakKradDay:0.4, orbit:{parent:"Sun",a:30.047*AU_KM,e:0.0113,i:1.77*DEG2RAD,lan:131.78*DEG2RAD,argp:276.34*DEG2RAD,m0:4.47,epoch:SOLAR_EPOCH} },
  };

  const KINDS = ["SAT", "AST", "COM", "DEB", "DER", "STN", "UNID", "PRB", "MOON"];
  const KIND_NAMES = {
    SAT: "Artificial Satellite", AST: "Asteroid", COM: "Comet", DEB: "Space Debris",
    DER: "Derelict Spacecraft", STN: "Space Station", UNID: "Unidentified Object",
    PRB: "Player Probe", MOON: "Natural Moon"
  };

  function vAdd(a, b) { return [a[0]+b[0], a[1]+b[1], a[2]+b[2]]; }
  function vSub(a, b) { return [a[0]-b[0], a[1]-b[1], a[2]-b[2]]; }
  function vScale(a, s) { return [a[0]*s, a[1]*s, a[2]*s]; }
  function vDot(a, b) { return a[0]*b[0] + a[1]*b[1] + a[2]*b[2]; }
  function vCross(a, b) { return [a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]]; }
  function vLen(a) { return Math.hypot(a[0], a[1], a[2]); }
  function vDist(a, b) { return vLen(vSub(a, b)); }
  function vNorm(a) { const l = vLen(a); return l < 1e-12 ? [1,0,0] : vScale(a, 1/l); }
  function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)); }
  function wrap2Pi(r) { const m = r % (2*Math.PI); return m < 0 ? m + 2*Math.PI : m; }

  function keplerPeriod(el) {
    if (el.e >= 1 || el.a <= 0) return 0;
    const mu = BODIES[el.parent].mu;
    return 2 * Math.PI * Math.sqrt((el.a * el.a * el.a) / mu);
  }
  function periapsis(el) { return el.e < 1 ? el.a * (1 - el.e) : Math.abs(el.a) * (el.e - 1); }
  function apoapsis(el) { return el.e >= 1 ? Infinity : el.a * (1 + el.e); }

  // WeakMap ephemeris cache: caches per-orbit trig matrix (P, Q) and mean motion n
  // without polluting JSON serialization or causing memory leaks.
  const ORBIT_CACHE = new WeakMap();

  function getOrbitCache(el) {
    let c = ORBIT_CACHE.get(el);
    if (c && c.a === el.a && c.e === el.e && c.i === el.i && c.lan === el.lan && c.argp === el.argp && c.parent === el.parent) {
      return c;
    }
    const mu = BODIES[el.parent].mu;
    const absA = Math.abs(el.a);
    const n = absA > 1e-6 && mu > 0 ? Math.sqrt(mu / (absA * absA * absA)) : 0;
    const sq = el.e < 1 ? Math.sqrt(Math.max(0, 1 - el.e * el.e)) : Math.sqrt(Math.max(1e-9, el.e * el.e - 1));
    const cO = Math.cos(el.lan), sO = Math.sin(el.lan);
    const cw = Math.cos(el.argp), sw = Math.sin(el.argp);
    const ci = Math.cos(el.i), si = Math.sin(el.i);
    c = {
      a: el.a, e: el.e, i: el.i, lan: el.lan, argp: el.argp, parent: el.parent,
      mu, absA, n, sq,
      px: cO * cw - sO * sw * ci,
      py: sO * cw + cO * sw * ci,
      pz: sw * si,
      qx: -cO * sw - sO * cw * ci,
      qy: -sO * sw + cO * cw * ci,
      qz: cw * si,
    };
    ORBIT_CACHE.set(el, c);
    return c;
  }

  // Zero-allocation fast 3D Kepler position writer (hot path for 60 FPS rendering of 1,880+ objects!)
  function keplerPosInto(el, nowS, out) {
    const c = getOrbitCache(el);
    if (c.n === 0) { out[0] = 0; out[1] = 0; out[2] = 0; return out; }
    const M = el.m0 + c.n * (nowS - el.epoch);
    let xpf, ypf;
    const e = el.e;
    if (e < 1) {
      const twoPi = 6.283185307179586;
      let mw = M % twoPi;
      if (mw < 0) mw += twoPi;
      let E = e < 0.8 ? mw + e * Math.sin(mw) : Math.PI;
      for (let k = 0; k < 8; k++) {
        const sE = Math.sin(E), cE = Math.cos(E);
        const dE = (E - e * sE - mw) / (1 - e * cE);
        E -= dE;
        if (dE > -1e-8 && dE < 1e-8) break;
      }
      xpf = c.absA * (Math.cos(E) - e);
      ypf = c.absA * c.sq * Math.sin(E);
    } else {
      let H = Math.asinh(M / Math.max(e, 1.0001));
      for (let k = 0; k < 12; k++) {
        const dH = (e * Math.sinh(H) - H - M) / (e * Math.cosh(H) - 1);
        H -= dH;
        if (dH > -1e-8 && dH < 1e-8) break;
      }
      xpf = c.absA * (e - Math.cosh(H));
      ypf = c.absA * c.sq * Math.sinh(H);
    }
    out[0] = c.px * xpf + c.qx * ypf;
    out[1] = c.py * xpf + c.qy * ypf;
    out[2] = c.pz * xpf + c.qz * ypf;
    return out;
  }

  // Compute all 19 Solar System body heliocentric positions ONCE per frame into a reusable map!
  // Transient O(1) object-by-id lookup index (WeakMap-backed so zero JSON save overhead)
  const OBJ_INDEX_CACHE = new WeakMap();

  function getObjectById(st, id) {
    if (!st || !Array.isArray(st.objects) || id == null) return null;
    let entry = OBJ_INDEX_CACHE.get(st);
    const objs = st.objects;
    if (!entry || entry.arr !== objs || entry.len !== objs.length) {
      const map = new Map();
      for (let i = 0; i < objs.length; i++) map.set(objs[i].id, objs[i]);
      entry = { arr: objs, len: objs.length, map };
      OBJ_INDEX_CACHE.set(st, entry);
    }
    let found = entry.map.get(id);
    if (found && found.id === id) return found;
    // Fallback rebuild in case an array element was mutated in place
    for (let i = 0; i < objs.length; i++) {
      if (objs[i].id === id) { entry.map.set(id, objs[i]); return objs[i]; }
    }
    return null;
  }

  // Reusable body position cache for non-reentrant internal queries
  const _ENGINE_BC = {};

  function computeAllBodyHelio(nowS, cache) {
    if (!cache) cache = {};
    if (!cache.Sun) cache.Sun = [0, 0, 0];
    else { cache.Sun[0] = 0; cache.Sun[1] = 0; cache.Sun[2] = 0; }
    // First pass: heliocentric planets & Ceres
    for (const id in BODIES) {
      const b = BODIES[id];
      if (id === "Sun" || b.parent !== "Sun") continue;
      if (!cache[id]) cache[id] = [0, 0, 0];
      keplerPosInto(b.orbit, nowS, cache[id]);
    }
    // Second pass: natural moons relative to their parent planet
    const tmp = [0, 0, 0];
    for (const id in BODIES) {
      const b = BODIES[id];
      if (id === "Sun" || b.parent === "Sun") continue;
      if (!cache[id]) cache[id] = [0, 0, 0];
      keplerPosInto(b.orbit, nowS, tmp);
      const par = cache[b.parent];
      cache[id][0] = par[0] + tmp[0];
      cache[id][1] = par[1] + tmp[1];
      cache[id][2] = par[2] + tmp[2];
    }
    return cache;
  }

  function keplerToState(el, nowS) {
    const c = getOrbitCache(el);
    if (c.n === 0) return { p:[0,0,0], v:[0,0,0] };
    const M = el.m0 + c.n * (nowS - el.epoch);
    const e = el.e;
    let xpf, ypf, vxpf, vypf;
    if (e < 1) {
      const mw = wrap2Pi(M);
      let E = e < 0.8 ? mw : Math.PI;
      for (let k = 0; k < 18; k++) {
        const dE = (E - e * Math.sin(E) - mw) / (1 - e * Math.cos(E));
        E -= dE;
        if (Math.abs(dE) < 1e-10) break;
      }
      const cE = Math.cos(E), sE = Math.sin(E);
      const r = c.absA * (1 - e * cE);
      const vf = Math.sqrt(c.mu * c.absA) / Math.max(r, 1e-6);
      xpf = c.absA * (cE - e); ypf = c.absA * c.sq * sE;
      vxpf = -vf * sE; vypf = vf * c.sq * cE;
    } else {
      let H = Math.asinh(M / Math.max(e, 1.0001));
      for (let k = 0; k < 24; k++) {
        const dH = (e * Math.sinh(H) - H - M) / (e * Math.cosh(H) - 1);
        H -= dH;
        if (Math.abs(dH) < 1e-10) break;
      }
      const cH = Math.cosh(H), sH = Math.sinh(H);
      const r = c.absA * (e * cH - 1);
      const vf = Math.sqrt(c.mu * c.absA) / Math.max(r, 1e-6);
      xpf = c.absA * (e - cH); ypf = c.absA * c.sq * sH;
      vxpf = -vf * sH; vypf = vf * c.sq * cH;
    }
    return {
      p: [c.px * xpf + c.qx * ypf, c.py * xpf + c.qy * ypf, c.pz * xpf + c.qz * ypf],
      v: [c.px * vxpf + c.qx * vypf, c.py * vxpf + c.qy * vypf, c.pz * vxpf + c.qz * vypf],
    };
  }

  function stateToKepler(parent, pos, vel, epochS) {
    const mu = BODIES[parent].mu;
    const r = vLen(pos), v = vLen(vel);
    if (r < 1e-6) return { parent, a:7000, e:0, i:0, lan:0, argp:0, m0:0, epoch:epochS };
    const h = vCross(pos, vel), hMag = vLen(h);
    const nVec = vCross([0,0,1], h), nMag = vLen(nVec);
    const eVec = vSub(vScale(vCross(vel, h), 1/mu), vScale(pos, 1/r));
    const e = vLen(eVec);
    const energy = 0.5*v*v - mu/r;
    const a = Math.abs(energy) > 1e-12 ? -mu/(2*energy) : 1e12;
    const inc = hMag > 1e-12 ? Math.acos(clamp(h[2]/hMag, -1, 1)) : 0;
    let lan = 0;
    if (nMag > 1e-9) {
      lan = Math.acos(clamp(nVec[0]/nMag, -1, 1));
      if (nVec[1] < 0) lan = 2*Math.PI - lan;
    }
    let argp = 0;
    if (e > 1e-7) {
      if (nMag > 1e-9) {
        argp = Math.acos(clamp(vDot(nVec, eVec)/(nMag*e), -1, 1));
        if (eVec[2] < 0) argp = 2*Math.PI - argp;
      } else {
        argp = wrap2Pi(h[2] < 0 ? -Math.atan2(eVec[1], eVec[0]) : Math.atan2(eVec[1], eVec[0]));
      }
    }
    let nu = 0;
    if (e > 1e-7) {
      nu = Math.acos(clamp(vDot(eVec, pos)/(e*r), -1, 1));
      if (vDot(pos, vel) < 0) nu = 2*Math.PI - nu;
    } else {
      nu = wrap2Pi(Math.atan2(pos[1], pos[0]));
    }
    let m0 = 0;
    if (e < 1) {
      const E = Math.atan2(Math.sqrt(Math.max(0, 1 - e*e)) * Math.sin(nu), e + Math.cos(nu));
      m0 = wrap2Pi(E - e * Math.sin(E));
    } else {
      const H = Math.asinh((Math.sqrt(Math.max(1e-9, e*e - 1)) * Math.sin(nu)) / Math.max(1e-9, 1 + e * Math.cos(nu)));
      m0 = e * Math.sinh(H) - H;
    }
    return { parent, a, e, i:inc, lan:wrap2Pi(lan), argp:wrap2Pi(argp), m0, epoch:epochS };
  }

  function bodyHelio(id, nowS) {
    if (id === "Sun") return { p:[0,0,0], v:[0,0,0] };
    const b = BODIES[id];
    const rel = keplerToState(b.orbit, nowS);
    if (b.parent === "Sun") return rel;
    const par = bodyHelio(b.parent, nowS);
    return { p: vAdd(par.p, rel.p), v: vAdd(par.v, rel.v) };
  }

  function objHelio(el, nowS) {
    const rel = keplerToState(el, nowS);
    if (el.parent === "Sun") return rel;
    const par = bodyHelio(el.parent, nowS);
    return { p: vAdd(par.p, rel.p), v: vAdd(par.v, rel.v) };
  }

  function hohmann(parent, r1, r2) {
    const mu = BODIES[parent].mu;
    const aT = 0.5 * (r1 + r2);
    const eT = Math.abs(r2 - r1) / (r1 + r2);
    const v1c = Math.sqrt(mu / r1), v2c = Math.sqrt(mu / r2);
    const v1t = Math.sqrt(mu * (2/r1 - 1/aT)), v2t = Math.sqrt(mu * (2/r2 - 1/aT));
    const dv1 = Math.abs(v1t - v1c) * 1000, dv2 = Math.abs(v2c - v2t) * 1000;
    const tof = Math.PI * Math.sqrt((aT*aT*aT) / mu);
    return { parent, r1, r2, dv1, dv2, total: dv1+dv2, tof, aT, eT };
  }

  function tsiolkovsky(isp, wet, dry) {
    if (isp <= 0 || dry <= 0 || wet <= dry) return 0;
    return isp * G0 * Math.log(wet / dry);
  }

  // Mulberry32 deterministic PRNG
  function makeRng(seed) {
    let a = seed >>> 0;
    return function () {
      a |= 0; a = (a + 0x6D2B79F5) | 0;
      let t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }
  function rngRange(rng, lo, hi) { return lo + (hi - lo) * rng(); }

  function seedState(seed = 2026, warmupDays = 365) {
    const nowUnix = Math.floor(Date.now() / 1000);
    const epoch = nowUnix - Math.max(0, warmupDays) * DAY_S;
    const rng = makeRng(seed);
    const objects = [];
    const knowledge = {};
    let nextId = 1;
    const alloc = () => nextId++;
    const AGENCY_ID = "POS-ALPHA";

    const setKnow = (id, level, sigma, obsCnt, cat) => {
      knowledge[id] = { level, sigma, obsCnt, cat, lastObs: epoch };
    };

    // 1. 9 Natural Moons
    for (const mId of ["Moon","Phobos","Deimos","Io","Europa","Ganymede","Callisto","Titan","Enceladus"]) {
      const b = BODIES[mId];
      const id = alloc();
      const icy = ["Europa","Enceladus","Titan","Ganymede","Callisto"].includes(mId);
      objects.push({
        id, designation: b.name, unid: `MOON-${String(id).padStart(4,"0")}`, kind:"MOON", trueKind:"MOON",
        orbit: { ...b.orbit, epoch }, mass:1e20, radiusM:b.r*1000, spectral: icy ? "I-Type (Volatile Ice)" : "S-Type (Silicaceous)",
        assay: { pt:4, fe:12, h2o: icy ? 62 : 4.5, ree:18, salvage:0 }, health:100, owner:"", isRelay:false, relayDisc:0, relayRange:0,
        moonBody:mId, mapped: mId === "Moon" ? 35 : 5, outposts:0, alive:true, transponder:""
      });
      setKnow(id, 3, 0.5, 1, true);
    }

    // 2. 220 Artificial Satellites (purely procedural crowded LEO shells, MEO, GEO, Luna, Mars — zero scripted crashes!)
    const leoShells = [6920, 7150, 7580];
    for (let i = 0; i < 220; i++) {
      const id = alloc();
      let parent = "Earth", a, e, inc, lan, argp, m0, owner = "COM-ORBITEL", isRelay = false, disc = 0;
      if (i < 150) {
        const shell = leoShells[i % leoShells.length];
        a = shell + rngRange(rng, -32, 32);
        e = rngRange(rng, 0.0002, 0.012);
        inc = (i % 4 === 0 ? rngRange(rng, 96.5, 99.2) : rngRange(rng, 42, 86)) * DEG2RAD;
        lan = rngRange(rng, 0, 2*Math.PI); argp = rngRange(rng, 0, 2*Math.PI); m0 = rngRange(rng, 0, 2*Math.PI);
        owner = i%3===0 ? "GOV-NAVNET" : (i%5===0 ? "COM-AETHER" : "COM-ORBITEL");
      }
      else if (i < 195) { a=i<170?rngRange(rng,20100,26600):42164; e=rngRange(rng,0.0001,0.004); inc=rngRange(rng,0.1,55)*DEG2RAD; lan=rngRange(rng,0,2*Math.PI); argp=rngRange(rng,0,2*Math.PI); m0=rngRange(rng,0,2*Math.PI); isRelay = i>=175; disc = isRelay?12:0; owner = isRelay?"COOP-GEORELAY":"COM-BROADCAST"; }
      else { parent = i<208?"Moon":"Mars"; a = parent==="Moon"?rngRange(rng,1900,4500):rngRange(rng,3800,12000); e=rngRange(rng,0.001,0.04); inc=rngRange(rng,10,88)*DEG2RAD; lan=rngRange(rng,0,2*Math.PI); argp=rngRange(rng,0,2*Math.PI); m0=rngRange(rng,0,2*Math.PI); isRelay=true; disc=15; owner=parent==="Moon"?"LUNA-COMMS":"ARES-NET"; }
      const health = i % 11 === 0 ? rngRange(rng,38,68) : rngRange(rng,84,100);
      objects.push({
        id, designation:`SAT-${String(i+1).padStart(4,"0")}`, unid:`UNID-${String(id).padStart(4,"0")}`, kind:"SAT", trueKind:"SAT",
        orbit:{parent,a,e,i:inc,lan,argp,m0,epoch}, mass:rngRange(rng,320,4800), radiusM:4, spectral:"A-Type (Al-Ti Spacecraft Alloy)",
        assay:{pt:2,fe:18,h2o:0,ree:12,salvage:240000}, health, owner, isRelay, relayDisc:disc, relayRange:isRelay?600000:12000,
        transponder:`POS-XPDR-${String(i+1).padStart(4,"0")}`, alive:true
      });
      if (parent==="Earth" && i < 160) setKnow(id, i<120?3:1, i<120?1.2:18, i<120?3:1, i<120);
    }

    // 3. 650 Procedural Asteroids (NEAs, Main Belt, Jupiter Trojans — zero rigged Earth flybys or fixed veins)
    for (let i = 0; i < 650; i++) {
      const id = alloc();
      let aAu, e, incDeg, spec, pt, h2o, fe;
      if (i < 95) {
        aAu = rngRange(rng, 0.82, 1.52); e = rngRange(rng, 0.04, 0.44); incDeg = rngRange(rng, 0.3, 12);
        const r = rng(); spec = r<0.14?"M-Type (Metallic / Pt-Group)":(r<0.52?"S-Type (Silicaceous)":"C-Type (Carbonaceous)");
        const u = rng(); pt = spec[0]==="M" ? (35 + u*u*u*175) : rngRange(rng,1,18);
        h2o = spec[0]==="C"?rngRange(rng,8,26):1.5; fe = spec[0]==="M"?rngRange(rng,60,82):18;
      } else if (i < 560) {
        aAu = rngRange(rng, 2.1, 3.32); e = rngRange(rng, 0.02, 0.24); incDeg = rngRange(rng, 0.4, 18);
        const r = rng(); spec = r<0.12?"M-Type (Metallic / Pt-Group)":(r<0.45?"S-Type (Silicaceous)":"C-Type (Carbonaceous)");
        const u = rng(); pt = spec[0]==="M" ? (40 + u*u*u*185) : rngRange(rng,1,15);
        h2o = spec[0]==="C"?rngRange(rng,10,28):2; fe = spec[0]==="M"?rngRange(rng,60,85):16;
      } else {
        aAu = rngRange(rng, 5.05, 5.35); e = rngRange(rng, 0.02, 0.15); incDeg = rngRange(rng, 2, 28);
        spec = "C-Type (Carbonaceous)"; pt = rngRange(rng,2,20); h2o = rngRange(rng,15,35); fe = 12;
      }
      const des = `AST-${String(i+1).padStart(4,"0")}`;
      const m0 = rngRange(rng, 0, 2*Math.PI);
      const lan = rngRange(rng, 0, 2*Math.PI);
      const argp = rngRange(rng, 0, 2*Math.PI);
      const rad = rngRange(rng,50,14000);
      objects.push({
        id, designation:des, unid:`UNID-${String(id).padStart(4,"0")}`, kind:"AST", trueKind:"AST",
        orbit:{parent:"Sun",a:aAu*AU_KM,e,i:incDeg*DEG2RAD,lan,argp,m0,epoch}, mass:rad*rad*rad*8, radiusM:rad, spectral:spec,
        assay:{pt,fe,h2o,ree:rngRange(rng,5,115),salvage:Math.round(pt*8500+h2o*4000)}, health:100, owner:"", isRelay:false, relayDisc:0, relayRange:0,
        minedKg:0, oreRemKg:clamp(Math.round(rad * 14), 12000, 160000), transponder:"", alive:true
      });
      if (i < 40) setKnow(id, 2, 420, 2, true);
    }

    // 4. 45 Comets
    for (let i = 0; i < 45; i++) {
      const id = alloc();
      objects.push({
        id, designation:`C/2026-P${String(i+1).padStart(2,"0")}`, unid:`UNID-${String(id).padStart(4,"0")}`, kind:"COM", trueKind:"COM",
        orbit:{parent:"Sun",a:rngRange(rng,2.8,16)*AU_KM,e:rngRange(rng,0.52,0.91),i:rngRange(rng,4,58)*DEG2RAD,lan:rngRange(rng,0,2*Math.PI),argp:rngRange(rng,0,2*Math.PI),m0:rngRange(rng,0,2*Math.PI),epoch},
        mass:4e12, radiusM:rngRange(rng,400,6000), spectral:"I-Type (Volatile Ice)",
        assay:{pt:2,fe:5,h2o:72,ree:30,salvage:450000}, health:100, owner:"", isRelay:false, relayDisc:0, relayRange:0, sampleCollected:false, transponder:"", alive:true
      });
      if (i < 8) setKnow(id, 3, 1200, 3, true);
    }

    // 5. 450 Space Debris
    for (let i = 0; i < 450; i++) {
      const id = alloc();
      const a = i < 380 ? rngRange(rng,6760,8400) : rngRange(rng,41800,42600);
      objects.push({
        id, designation:`DEB-${String(i+1).padStart(4,"0")}`, unid:`UNID-${String(id).padStart(4,"0")}`, kind:"DEB", trueKind:"DEB",
        orbit:{parent:"Earth",a,e:rngRange(rng,0.0005,0.06),i:rngRange(rng,5,102)*DEG2RAD,lan:rngRange(rng,0,2*Math.PI),argp:rngRange(rng,0,2*Math.PI),m0:rngRange(rng,0,2*Math.PI),epoch},
        mass:rngRange(rng,3,900), radiusM:0.6, spectral:"A-Type (Al-Ti Spacecraft Alloy)",
        assay:{pt:0,fe:30,h2o:0,ree:5,salvage:Math.round(rngRange(rng,18000,180000))}, health:10, owner:"", isRelay:false, relayDisc:0, relayRange:0, transponder:"", alive:true
      });
      if (i < 90) setKnow(id, 3, 3.5, 2, true);
    }

    // 6. 35 Derelict Spacecraft
    const derDossiers = (global.ORBIT_DOSSIERS && global.ORBIT_DOSSIERS.derelicts) || [];
    for (let i = 0; i < 35; i++) {
      const id = alloc();
      const parent = i<15 ? "Earth" : (i<24 ? "Moon" : "Sun");
      const a = parent==="Earth"?rngRange(rng,42450,44200):(parent==="Moon"?rngRange(rng,2200,9000):rngRange(rng,1.05,3.1)*AU_KM);
      const dd = derDossiers[i % Math.max(1, derDossiers.length)];
      objects.push({
        id, designation:`DER-POS-${String(i+1).padStart(3,"0")}`, unid:`UNID-${String(id).padStart(4,"0")}`, kind:"DER", trueKind:"DER",
        orbit:{parent,a,e:rngRange(rng,0.005,0.14),i:rngRange(rng,1,35)*DEG2RAD,lan:rngRange(rng,0,2*Math.PI),argp:rngRange(rng,0,2*Math.PI),m0:rngRange(rng,0,2*Math.PI),epoch},
        mass:rngRange(rng,650,6400), radiusM:5, spectral:"A-Type (Al-Ti Spacecraft Alloy)",
        assay:{pt:35,fe:20,h2o:0,ree:95,salvage:Math.round(rngRange(rng,350000,1450000))}, health:rngRange(rng,18,52),
        owner:"", isRelay:false, relayDisc:0, relayRange:0, derelictState:"Silent",
        transponder: dd ? dd.transponder : `DEAD-BCN-${String(i+1).padStart(3,"0")}`, alive:true
      });
      if (i < 8) setKnow(id, 1, 24, 1, false);
    }

    // 7. 12 Space Stations
    const stns = [
      ["STN-ORBITAL-1","Earth",6791,AGENCY_ID], ["STN-HIGHPORT-GEO","Earth",42164,"CONSORTIUM-A"],
      ["STN-LUNA-GATE","Moon",2600,"LUNA-AUTHORITY"], ["STN-PHOBOS-DEPOT","Mars",10200,"ARES-LOGISTICS"],
      ["STN-CERES-REFIN","Ceres",1200,"BELT-SYNDICATE"], ["STN-EUROPA-RING","Jupiter",690000,"JOVIAN-SCI"],
      ["STN-TITAN-BASE","Saturn",1250000,"SATURN-CORP"], ["STN-LEO-YARD-2","Earth",6920,"POS-SHIPYARD"],
      ["STN-LEO-LAB-3","Earth",7040,"SCI-COALITION"], ["STN-GEO-RELAY-HQ","Earth",42164,"RELAY-GUILD"],
      ["STN-LUNA-REFIN","Moon",3400,"HELIUM-COOP"], ["STN-MARS-ORBITAL","Mars",6200,"RED-FRONTIER"],
    ];
    stns.forEach((sp, i) => {
      const id = alloc();
      objects.push({
        id, designation:sp[0], unid:`UNID-${String(id).padStart(4,"0")}`, kind:"STN", trueKind:"STN",
        orbit:{parent:sp[1],a:sp[2],e:0.0008,i:28.5*DEG2RAD,lan:i*0.5,argp:0,m0:i*0.7,epoch},
        mass:420000, radiusM:55, spectral:"A-Type (Al-Ti Spacecraft Alloy)",
        assay:{pt:5,fe:40,h2o:10,ree:15,salvage:0}, health:96, owner:sp[3],
        isRelay:true, relayDisc:18, relayRange:2500000,
        modules:{hab:2,fuel:1,solar:2,comms:1,refinery:0,shipyard:0,lab:0,supply:78}, transponder:`STN-${i+1}`, alive:true
      });
      setKnow(id, 3, 0.2, 10, true);
    });

    // 8. 95 Unidentified Objects
    for (let i = 0; i < 95; i++) {
      const id = alloc();
      const tk = i % 3 === 0 ? "AST" : (i % 3 === 1 ? "DER" : "SAT");
      const parent = tk === "AST" ? "Sun" : "Earth";
      const a = parent === "Sun" ? rngRange(rng,0.92,3.8)*AU_KM : rngRange(rng,7400,45000);
      objects.push({
        id, designation:`OBJ-${String(id).padStart(4,"0")}`, unid:`UNID-${String(id).padStart(4,"0")}`, kind:"UNID", trueKind:tk,
        orbit:{parent,a,e:rngRange(rng,0.02,0.38),i:rngRange(rng,3,48)*DEG2RAD,lan:rngRange(rng,0,2*Math.PI),argp:rngRange(rng,0,2*Math.PI),m0:rngRange(rng,0,2*Math.PI),epoch},
        mass:rngRange(rng,800,1e7), radiusM:25, spectral:"X-Type (High-Albedo Anomalous)",
        assay:{pt:rngRange(rng,25,140),fe:30,h2o:5,ree:135,salvage:520000}, health:100, owner:"", isRelay:false, relayDisc:0, relayRange:0,
        transponder: tk==="AST" ? "" : `ANOM-RF-${String(id).padStart(4,"0")}`, alive:true
      });
      if (i < 22) setKnow(id, 1, 85, 1, false);
    }

    // 9. 24 Player & Rival Probes
    for (let i = 0; i < 24; i++) {
      const id = alloc();
      const mine = i < 2;
      const owner = mine ? AGENCY_ID : `PLAYER-${String((i%8)+2).padStart(2,"0")}`;
      const parent = i===0 ? "Earth" : (i===1 ? "Sun" : (i<10 ? "Earth" : (i<16 ? "Mars" : "Jupiter")));
      const rngA = rngRange(rng,7100,38000);
      const a = parent==="Earth" ? (i===0 ? 6980 : rngA) : (parent==="Mars" ? rngRange(rng,4200,15000) : (parent==="Jupiter" ? rngRange(rng,520000,1950000) : (i===1 ? 2.38*AU_KM : rngRange(rng,1.1,4.8)*AU_KM)));
      const isRel = !mine && (i % 4 === 0);
      objects.push({
        id, designation: i===0 ? "WREN-01" : (i===1 ? "PROSPECTOR-1" : `PRB-${String(i+1).padStart(2,"0")}`),
        unid:`UNID-${String(id).padStart(4,"0")}`, kind:"PRB", trueKind:"PRB",
        orbit:{parent,a,e:0.02,i:12*DEG2RAD,lan:i*0.4,argp:0,m0:i*0.6,epoch},
        mass:1250, radiusM:3.5, spectral:"A-Type (Al-Ti Spacecraft Alloy)",
        assay:{pt:4,fe:22,h2o:0,ree:20,salvage:200000}, health:100, owner,
        isRelay:isRel, relayDisc:isRel?28:0, relayRange:isRel?900000000:250000,
        transponder:`AGENCY-PING-${String(i+1).padStart(2,"0")}`, dv: mine ? 4600 : 2200, alive:true
      });
      if (mine || i < 12) setKnow(id, 3, mine?0.05:4.5, mine?50:3, true);
    }

    // 9b. 3 Lagrange Point Deep-Space & Farside Relays (SE-L4, SE-L5, EM-L2)
    for (const [des, lp, par, aKm, disc] of [
      ["RELAY-SE-L4", "SE-L4", "Sun", AU_KM, 22],
      ["RELAY-SE-L5", "SE-L5", "Sun", AU_KM, 22],
      ["RELAY-EM-L2", "EM-L2", "Earth", 449000, 18],
    ]) {
      const id = alloc();
      const P = global.OrbitPhysics;
      const orb = P ? P.lagrangeObjectOrbit(lp, epoch) : { parent: par, a: aKm, e: 0.0167, i: 0, lan: 0, argp: 0, m0: 0, epoch };
      objects.push({
        id, designation: des, unid: `UNID-${String(id).padStart(4, "0")}`, kind: "PRB", trueKind: "PRB",
        orbit: orb, lagrangePoint: lp, mass: 1650, radiusM: 6, spectral: "A-Type (Al-Ti Spacecraft Alloy)",
        assay: { pt: 0, fe: 20, h2o: 0, ree: 10, salvage: 0 }, health: 100, owner: "COOP-LAGRANGE",
        isRelay: true, relayDisc: disc, relayRange: 1.5e9, transponder: `LAG-${lp}`, dv: 1400, alive: true,
        powerSource: "Solar", prop: "HallIon", propKg: 420, propCapKg: 600, batteryWh: 1600, batteryCapWh: 1800,
      });
      setKnow(id, 3, 0.2, 5, true);
    }

    const agency = {
      id: AGENCY_ID,
      name: "Meridian Orbital Dynamics",
      funds: STARTING_FUNDS_USD,
      dailyBurn: 45000,
      scienceSold: 0,
      oreRevenue: 0,
      passiveRevenue: 0,
      relayTollRev: 0,
      isruPropKg: 0,
      totalBurnPaid: 0,
      deepDishes: 0,
      shipyards: 0,
      capturedAst: 0,
      staff: { flight:2, comms:2, spectra:1, prop:1, autonomy:1 },
      groundStations: [{ name:"P.O.S. Tracking Station Alpha", lat:35.4, lon:-116.8, dishM:34, rangeKm:50000 }],
      contracts: [],
      nextContractId: 1,
    };

    const st = {
      version: 1,
      appVersion: VERSION,
      seed,
      epoch,
      nowS: epoch,
      lastWallMs: Date.now(),
      clockPolicy: "SOLO_SANDBOX",
      nextId,
      nextEventSeq: 0,
      nextTransferId: 1,
      nextCmdId: 1,
      nextShuttleId: 1,
      nextOpId: 1,
      nextDecisionId: 1,
      nextScienceId: 1,
      lastConjunctionDecS: 0,
      collisions: 0,
      fragments: 0,
      perturbations: 0,
      arrivals: 0,
      visitors: 0,
      rivalEvents: 0,
      aerobrakesDone: 0,
      radFaults: 0,
      missedCaptures: 0,
      deflections: 0,
      triangulations: 0,
      weather: { f107: 115, kp: 2.4, stormLevel: "QUIET", dragMult: 1.0, radStorm: false, lastStormBucket: -1 },
      microDebrisFlux: new Array(40).fill(0),
      perturbed: {},
      scienceClaimed: {},
      scienceQueue: [],
      operations: [],
      decisions: [],
      lastOpResults: [],
      objects,
      knowledge,
      events: [],
      transfers: [],
      cmdQueue: [],
      shuttleLoops: [],
      warnings: [],
      progress: defaultProgress(),
      agency,
    };

    hydratePhysicsState(st);

    // Progress the newly seeded Solar System forward across Year 0 (365 days) in realistic 7-day physics windows
    // so Shift B opens with a labeled historical Station Log and balanced $4.50M starting agency treasury!
    if (warmupDays > 0) {
      const stepS = 7 * DAY_S;
      while (st.nowS < nowUnix) {
        const nxt = Math.min(nowUnix, st.nowS + stepS);
        advanceUniverse(st, nxt, true);
      }
      for (const ev of st.events) ev.historical = true;
      st.decisions = [];
      st.agency.funds = STARTING_FUNDS_USD;
      st.agency.totalBurnPaid = 0;
      st.agency.passiveRevenue = 0;
      st.agency.relayTollRev = 0;
      st.progress = defaultProgress();
      st.lastWallMs = Date.now();
    }
    refreshContracts(st);
    evaluateProgress(st);
    return st;
  }

  function migrateState(st) {
    if (!st || typeof st !== "object") return seedState(2026, 365);
    st.appVersion = VERSION;
    if (!Array.isArray(st.operations)) st.operations = [];
    if (!Array.isArray(st.decisions)) st.decisions = [];
    if (!Array.isArray(st.scienceQueue)) st.scienceQueue = [];
    if (!Array.isArray(st.lastOpResults)) st.lastOpResults = [];
    if (!Array.isArray(st.cmdQueue)) st.cmdQueue = [];
    if (!Array.isArray(st.shuttleLoops)) st.shuttleLoops = [];
    if (!Array.isArray(st.warnings)) st.warnings = [];
    if (!st.scienceClaimed || typeof st.scienceClaimed !== "object") st.scienceClaimed = {};
    if (!st.nextOpId) st.nextOpId = 1;
    if (!st.nextDecisionId) st.nextDecisionId = 1;
    if (!st.nextScienceId) st.nextScienceId = 1;
    if (st.lastConjunctionDecS == null) st.lastConjunctionDecS = 0;
    if (!st.agency.staff) st.agency.staff = { flight:2, comms:2, spectra:1, prop:1, autonomy:1 };
    hydratePhysicsState(st);
    for (const o of st.objects) {
      if (o.kind === "STN" && o.modules) {
        if (o.modules.solar == null) o.modules.solar = Math.max(1, o.modules.refinery || 1);
        if (o.modules.supply == null) o.modules.supply = 100;
      }
    }
    refreshContracts(st);
    evaluateProgress(st);
    return st;
  }

  // Seamlessly hydrates older v2 localStorage saves and newly seeded states with all 20 physics fields!
  function hydratePhysicsState(st) {
    if (!st) return st;
    const P = global.OrbitPhysics;
    if (!st.clockPolicy) st.clockPolicy = "SOLO_SANDBOX";
    if (!st.weather) st.weather = { f107: 115, kp: 2.2, stormLevel: "QUIET", dragMult: 1.0, radStorm: false, lastStormBucket: -1 };
    if (!Array.isArray(st.microDebrisFlux) || st.microDebrisFlux.length !== 40) st.microDebrisFlux = new Array(40).fill(0);
    if (st.agency) {
      if (st.agency.relayTollRev == null) st.agency.relayTollRev = 0;
      if (st.agency.isruPropKg == null) st.agency.isruPropKg = 0;
      if (Array.isArray(st.agency.groundStations)) {
        for (const gs of st.agency.groundStations) if (gs.lat == null) gs.lat = 35.4;
      }
    }
    for (let i = 0; i < (st.objects || []).length; i++) {
      const o = st.objects[i];
      if (o.spinPeriodS == null || o.isTumbling == null) {
        const sp = P ? P.defaultObjectSpin(o, st.seed || 2026) : { spinPeriodS: 0, isTumbling: false };
        o.spinPeriodS = sp.spinPeriodS;
        o.isTumbling = sp.isTumbling;
      }
      if (o.kind === "PRB" || o.kind === "STN") {
        if (!o.powerSource) o.powerSource = (o.orbit.parent === "Jupiter" || o.orbit.parent === "Saturn" || o.designation === "PROSPECTOR-1") ? "RTG" : "Solar";
        if (!o.prop) o.prop = o.designation === "PROSPECTOR-1" ? "HallIon" : "Biprop";
        if (o.propCapKg == null) o.propCapKg = o.kind === "STN" ? 12000 : 2400;
        if (o.propKg == null) o.propKg = Math.round(o.propCapKg * 0.72);
        if (o.batteryCapWh == null) o.batteryCapWh = o.kind === "STN" ? 24000 : 1200;
        if (o.batteryWh == null) o.batteryWh = Math.round(o.batteryCapWh * 0.92);
        if (o.heatShieldKg == null) o.heatShieldKg = o.designation === "PROSPECTOR-1" ? 220 : 0;
        if (o.radHardening == null) o.radHardening = (o.orbit.parent === "Jupiter" || o.designation === "PROSPECTOR-1") ? 0.75 : 0.35;
        if (o.radDoseKrad == null) o.radDoseKrad = 0;
        if (o.radFault == null) o.radFault = false;
        if (o.inSafeMode == null) o.inSafeMode = false;
        if (o.cryoTank == null) o.cryoTank = o.prop === "NTR";
        if (!o.autonomy && P) o.autonomy = P.defaultAutonomy();
      }
      if (o.kind === "STN" && o.modules) {
        if (o.modules.depotKg == null) o.modules.depotKg = o.owner === st.agency?.id ? 8000 : 4000;
        if (o.modules.iceStockKg == null) o.modules.iceStockKg = o.owner === st.agency?.id ? 4000 : 2000;
        if (o.modules.oreStockKg == null) o.modules.oreStockKg = 0;
      }
      const k = st.knowledge && st.knowledge[o.id];
      if (k) {
        if (k.alongSigmaKm == null) k.alongSigmaKm = k.sigma || 1.0;
        if (k.crossSigmaKm == null) k.crossSigmaKm = Math.max(0.1, (k.sigma || 1.0) * 0.25);
      }
    }
    return st;
  }

  function pushEvent(st, occurredS, kind, objId, headline, detail, historical = false) {
    st.nextEventSeq += 1;
    st.events.push({ seq: st.nextEventSeq, occurredS, kind, objId, headline, detail, historical: Boolean(historical) });
    // Keep browser event log bounded to latest 350 entries so localStorage stays compact across 10,000+ hours!
    if (st.events.length > 350) st.events.splice(0, st.events.length - 350);
  }

  function staffBonuses(st) {
    const s = (st && st.agency && st.agency.staff) || { flight:2, comms:2, spectra:1, prop:1, autonomy:1 };
    return {
      opTimeMult:      clamp(1 - Math.max(0, (s.flight || 1) - 1) * 0.08, 0.55, 1.0),
      dispatchMult:    clamp(1 - Math.max(0, (s.flight || 1) - 1) * 0.06, 0.70, 1.0),
      scanTimeMult:    clamp(1 - Math.max(0, (s.comms || 1) - 1) * 0.10, 0.50, 1.0),
      scienceMult:     (1 + (st.agency.deepDishes || 0) * 0.25) * (1 + Math.min(7, (s.spectra || 0)) * 0.12),
      sigmaMult:       clamp(1 - Math.max(0, (s.spectra || 1) - 1) * 0.12, 0.45, 1.0),
      launchDvMult:    1 + Math.min(6, Math.max(0, (s.prop || 1) - 1)) * 0.05,
      mineYieldMult:   1 + Math.min(6, Math.max(0, (s.prop || 1) - 1)) * 0.10,
      shuttleMult:     1 + Math.min(6, Math.max(0, (s.autonomy || 1) - 1)) * 0.10,
      pushWearDmg:     Math.max(1, 4 - Math.floor((s.autonomy || 1) / 2)),
    };
  }

  function checkVisibility(st, obj, nowS, bodyCache) {
    const t = nowS != null ? nowS : st.nowS;
    const P = global.OrbitPhysics;
    const bc = bodyCache || computeAllBodyHelio(t, _ENGINE_BC);
    const earthPos = bc.Earth;
    const oHelio = P ? P.resolveObjectHelio(obj, t, bc) : objHelio(obj.orbit, t).p;
    const lt = vDist(earthPos, oHelio) / C_KM_S;
    if (P) {
      const rt = P.findBestCommRoute(st, obj, t, bc);
      const visInfo = P.evaluateObservationVisibility(st, obj, t, bc);
      return {
        directOk: rt.ok && !rt.viaRelay,
        linkOk: rt.ok,
        viaRelay: rt.relayId ? getObjectById(st, rt.relayId) : (rt.viaRelay ? st.objects.find(o => o.designation === rt.viaRelay) : null),
        reason: visInfo.canObserve ? (rt.viaRelay ? `RELAY (${rt.viaRelay}) · ${visInfo.mode}` : `${rt.stationName || "DIRECT"} · ${visInfo.mode}`) : visInfo.reason,
        lt: Math.max(lt, rt.totalLightTimeS || lt),
        visInfo,
        route: rt,
      };
    }
    return { directOk: true, linkOk: true, viaRelay: null, reason: "DIRECT PASS", lt, visInfo: { canObserve: true, mode: "OPTICAL" }, route: null };
  }

  function findSupportingCraft(st, obj, nowS, bodyCache) {
    const t = nowS != null ? nowS : st.nowS;
    const P = global.OrbitPhysics;
    if (!obj) return { craft: null, distKm: Infinity, distAu: Infinity, inReach: false };
    const par = obj.orbit.parent;
    const bc = bodyCache || computeAllBodyHelio(t, _ENGINE_BC);
    const oPos = P ? P.resolveObjectHelio(obj, t, bc) : objHelio(obj.orbit, t).p;
    let bestCraft = null, bestDistKm = Infinity;
    const objs = st.objects;
    for (let i = 0; i < objs.length; i++) {
      const c = objs[i];
      if (!c.alive || c.owner !== st.agency.id || (c.kind !== "PRB" && c.kind !== "STN") || c.id === obj.id) continue;
      if (par !== "Sun" && c.orbit.parent === par) {
        const d = vDist(P ? P.resolveObjectHelio(c, t, bc) : objHelio(c.orbit, t).p, oPos);
        if (d < bestDistKm) { bestDistKm = d; bestCraft = c; }
      } else if (par === "Sun" && c.orbit.parent === "Sun") {
        const d = vDist(P ? P.resolveObjectHelio(c, t, bc) : objHelio(c.orbit, t).p, oPos);
        if (d < bestDistKm) { bestDistKm = d; bestCraft = c; }
      }
    }
    const distAu = bestDistKm / AU_KM;
    const inReach = Boolean(bestCraft) && (par !== "Sun" || distAu <= LOCAL_HELIO_REACH_AU);
    return { craft: bestCraft, distKm: bestDistKm, distAu, inReach };
  }

  function dispatchInfo(st, obj, nowS, bodyCache) {
    const t = nowS != null ? nowS : st.nowS;
    const bon = staffBonuses(st);
    const par = obj ? obj.orbit.parent : "Earth";
    const sup = obj ? findSupportingCraft(st, obj, t, bodyCache) : { craft: null, distAu: Infinity, inReach: hasLocalCraft(st, par) };
    if (sup.inReach && sup.craft) {
      const note = par === "Sun"
        ? `${sup.craft.designation} in range (${sup.distAu.toFixed(2)} AU) · $0`
        : `${sup.craft.designation} on-station · $0`;
      return { fee: 0, craft: sup.craft, inReach: true, distAu: sup.distAu, note };
    }
    const rel = bestRelayDiscount(st, par);
    let rawFee;
    if (par === "Sun" && Number.isFinite(sup.distAu)) {
      rawFee = clamp(Math.round(140000 + (sup.distAu - LOCAL_HELIO_REACH_AU) * 190000), 160000, 580000);
    } else {
      rawFee = ({ Earth: 140000, Moon: 240000, Mars: 340000, Ceres: 440000, Sun: 480000 })[par] || 600000;
    }
    const fee = Math.round(rawFee * bon.dispatchMult * (1 - rel.pct / 200));
    const note = par === "Sun" && sup.craft
      ? `Deep-space dispatch (${sup.distAu.toFixed(2)} AU from ${sup.craft.designation})`
      : `Contractor dispatch in ${BODIES[par].name}`;
    return { fee, craft: sup.craft, inReach: false, distAu: sup.distAu, note };
  }

  function visibleName(st, obj) {
    if (obj.kind === "MOON" || obj.owner === st.agency.id) return obj.designation;
    const k = st.knowledge[obj.id];
    return (k && k.level >= 3) ? obj.designation : obj.unid;
  }

  // Geometric zone-aware relay discount for DSN ground-ops & telemetry support (NEVER discounts rocket steel!)
  function bestRelayDiscount(st, targetBody) {
    const P = global.OrbitPhysics;
    let best = 0, prov = "NONE";
    for (const o of st.objects) {
      if (!o.alive || !o.isRelay || o.inSafeMode) continue;
      const sameZone = o.orbit.parent === targetBody;
      const isBridge = P ? P.isL4L5ConjunctionBridge(o) : (o.lagrangePoint === "SE-L4" || o.lagrangePoint === "SE-L5");
      const isCisBridge = (targetBody === "Moon" && (o.lagrangePoint === "EM-L2" || o.orbit.parent === "Earth"));
      if (!sameZone && !isBridge && !isCisBridge) continue;
      const base = sameZone ? o.relayDisc : Math.round(o.relayDisc * 0.65);
      const eff = o.owner === st.agency.id ? Math.min(45, base + 8) : base;
      if (eff > best) { best = eff; prov = o.designation; }
    }
    return { pct: best, provider: prov };
  }

  function hasLocalCraft(st, parent) {
    return st.objects.some(o => o.alive && o.owner === st.agency.id && (o.kind === "PRB" || o.kind === "STN") && o.orbit.parent === parent);
  }

  function dispatchFee(st, parent, obj = null) {
    const P = global.OrbitPhysics;
    if (P && obj) {
      const acc = P.checkPhysicalOperationAccess(st, obj);
      return acc.ok ? acc.fee : -1;
    }
    if (hasLocalCraft(st, parent)) return 0;
    return parent === "Earth" ? 140000 : -1;
  }

  function hasShipyard(st) {
    return st.objects.some(o => o.alive && o.kind === "STN" && o.owner === st.agency.id && o.modules && o.modules.shipyard > 0);
  }

  function contractFulfilled(st, c) {
    const obj = getObjectById(st, c.targetId);
    if (c.cat === "DEB") return !obj || !obj.alive;
    if (c.cat === "AST") return !!(obj && obj.alive && st.knowledge[obj.id] && st.knowledge[obj.id].level >= 4);
    if (c.cat === "SAT") return !!(obj && obj.alive && obj.health >= 98);
    if (c.cat === "UNID") return !!(obj && obj.alive && obj.kind !== "UNID");
    if (c.cat === "COM") return !!(obj && obj.alive && obj.sampleCollected);
    if (c.cat === "MOON") return !!(obj && obj.alive && (obj.mapped || 0) >= Math.min(100, (c.baselinePct || 0) + 20));
    if (c.cat === "RESCUE") return !!(obj && obj.alive && !obj.inSafeMode && !obj.radFault && (obj.dv || 0) >= 400);
    return false;
  }

  function executeCommand(st, cmd, execS) {
    const P = global.OrbitPhysics;
    const prb = getObjectById(st, cmd.probeId);
    if (!prb || !prb.alive) return "Target vehicle offline before signal arrived.";
    if (cmd.kind === "TRANSFER") {
      const need = cmd.autoCapture && !cmd.useAerocapture ? (cmd.dv1 + cmd.dv2) : cmd.dv1;
      if ((prb.dv || 0) < need) return `Insufficient Δv on ${prb.designation} when signal arrived (${Math.round(prb.dv || 0)}/${Math.round(need)} m/s).`;
      prb.dv -= cmd.dv1;
      const burnErr = P ? P.computeBurnError(cmd.dv1, st.agency.staff?.prop || 1, (st.seed || 2026) ^ cmd.id) : { mccDvMs: 0, missKm: 0 };
      const tr = {
        id: st.nextTransferId++, probeId: prb.id, destBody: cmd.destBody,
        departS: execS, arriveS: execS + Math.round(cmd.tof),
        dv1: cmd.dv1, dv2: cmd.dv2, autoCapture: Boolean(cmd.autoCapture),
        useAerocapture: Boolean(cmd.useAerocapture),
        aeroPeriAltKm: cmd.aeroPeriAltKm || 0,
        vInfArrKmS: cmd.vInfArrKmS || 0,
        transferOrbit: cmd.transferOrbit || null,
        mccDvNeeded: burnErr.mccDvMs,
        mccDone: false,
        completed: false,
      };
      // Move vehicle immediately onto its real continuous transfer orbit (no teleport!)
      if (P) prb.orbit = P.buildContinuousTransferOrbit(tr, execS);
      prb.inSafeMode = false;
      st.transfers.push(tr);
      return `${prb.designation} burned +${Math.round(cmd.dv1)} m/s toward ${BODIES[cmd.destBody].name} (ETA ${(cmd.tof / DAY_S).toFixed(1)}d${tr.useAerocapture ? ", AEROCAPTURE" : ""}${burnErr.mccDvMs > 10 ? `, est MCC ${Math.round(burnErr.mccDvMs)} m/s` : ""}).`;
    }
    if (cmd.kind === "MCC") {
      const tr = (st.transfers || []).find(t => !t.completed && t.probeId === prb.id);
      if (!tr) return `${prb.designation} has no active transfer requiring MCC.`;
      const cost = P ? P.estimateMccDv(tr, execS) : (tr.mccDvNeeded || 15);
      if ((prb.dv || 0) < cost) return `Insufficient Δv on ${prb.designation} for MCC (${Math.round(cost)} m/s).`;
      prb.dv -= cost;
      tr.mccDone = true;
      tr.mccDvNeeded = 0;
      return `${prb.designation} executed mid-course correction (-${Math.round(cost)} m/s); target corridor locked.`;
    }
    if (cmd.kind === "EVADE") {
      const b = clamp(cmd.dv1 || 12, 5, 40);
      if ((prb.dv || 0) < b) return `Insufficient dv for ${prb.designation} evasion.`;
      prb.dv -= b;
      const sv = keplerToState(prb.orbit, execS);
      const vhat = vNorm(sv.v);
      prb.orbit = stateToKepler(prb.orbit.parent, sv.p, vAdd(sv.v, vScale(vhat, b / 1000)), execS);
      return `${prb.designation} executed +${b.toFixed(0)} m/s conjunction evasion burn.`;
    }
    if (cmd.kind === "TOGGLE_RELAY") {
      prb.isRelay = !prb.isRelay;
      if (prb.isRelay && !prb.relayDisc) { prb.relayDisc = 20; prb.relayRange = 8e8; }
      return `${prb.designation} deep-space relay ${prb.isRelay ? "ONLINE (earns relay tolls + DSN ops savings)" : "STANDBY"}.`;
    }
    if (cmd.kind === "SAFE_RECOVER") {
      prb.inSafeMode = false;
      prb.radFault = false;
      prb.batteryWh = Math.max(prb.batteryWh || 0, (prb.batteryCapWh || 1200) * 0.45);
      return `${prb.designation} rebooted out of safe mode; nominal bus control restored.`;
    }
    return "Command acknowledged.";
  }

  function queueCommand(st, probeId, kind, params) {
    const P = global.OrbitPhysics;
    if (!st.cmdQueue) st.cmdQueue = [];
    if (!st.nextCmdId) st.nextCmdId = 1;
    const prb = st.objects.find(o => o.id === probeId && o.alive);
    if (!prb) return { ok: false, immediate: false, lt: 0, msg: "Probe not found." };

    let lt = vDist(bodyHelio("Earth", st.nowS).p, objHelio(prb.orbit, st.nowS).p) / C_KM_S;
    let routeNote = "DIRECT";
    if (P) {
      const route = P.findBestCommRoute(st, prb, st.nowS);
      if (!route.ok) {
        return { ok: false, immediate: false, lt: route.directLightTimeS, msg: `Uplink blocked: ${route.reason}. Deploy a relay or wait for station pass.` };
      }
      // Strictly enforces totalLightTimeS >= directLightTimeS!
      lt = Math.max(route.directLightTimeS, route.totalLightTimeS);
      routeNote = route.viaRelay ? `via ${route.viaRelay}` : route.stationName;
      if (route.tollUsd > 0 && st.agency.funds >= route.tollUsd) {
        st.agency.funds -= route.tollUsd;
      }
    }

    const cmd = Object.assign({
      id: st.nextCmdId++, probeId, kind, sentS: st.nowS,
      deliverAtS: st.nowS + Math.ceil(lt), lt, routeNote, executed: false,
    }, params || {});
    if (lt < 2.0) {
      cmd.executed = true;
      return { ok: true, immediate: true, lt, msg: executeCommand(st, cmd, st.nowS) };
    }
    st.cmdQueue.push(cmd);
    return {
      ok: true, immediate: false, lt,
      msg: `Signal #${cmd.id} transmitted (${routeNote}) to ${prb.designation} (1-way LT ${lt < 120 ? lt.toFixed(1) + "s" : (lt / 60).toFixed(1) + "m"}).`,
    };
  }

  // Physics-derived NASA Standard Breakup Model fragment count from colliding masses & closing speed
  function computeBreakupFragments(massA, massB, relVKms) {
    const mSmall = Math.min(Math.max(10, massA || 500), Math.max(10, massB || 500));
    const mBig = Math.max(Math.max(10, massA || 500), Math.max(10, massB || 500));
    const relVMs = Math.max(0.05, relVKms) * 1000;
    const specJPerG = (0.5 * mSmall * relVMs * relVMs) / (mBig * 1000);
    if (specJPerG >= 40) {
      const raw = 0.24 * Math.pow((mSmall + mBig) * relVKms * relVKms, 0.44);
      return clamp(Math.round(raw), 48, 380);
    }
    return clamp(Math.round(14 + relVKms * 5), 14, 48);
  }

  function createShuttleLoop(st, probeId, asteroidId, stationId) {
    const P = global.OrbitPhysics;
    if (!st.shuttleLoops) st.shuttleLoops = [];
    if (!st.nextShuttleId) st.nextShuttleId = 1;
    const prb = st.objects.find(o => o.id === probeId && o.alive && o.owner === st.agency.id);
    if (!prb) return { ok: false, msg: "Select an active owned probe first." };
    const ast = st.objects.find(o => o.id === asteroidId && o.alive && o.kind === "AST");
    if (!ast) return { ok: false, msg: "Target must be an intact asteroid." };
    if (P) {
      const spOk = P.canDockOrMineSpin(ast);
      if (!spOk.ok) return { ok: false, msg: spOk.reason };
    }
    if ((ast.oreRemKg != null ? ast.oreRemKg : 40000) <= 0) return { ok: false, msg: `${ast.designation} ore vein is depleted.` };
    const stn = st.objects.find(o => o.id === stationId && o.alive && o.kind === "STN");
    if (!stn) return { ok: false, msg: "Destination must be an active space station." };
    if (st.shuttleLoops.some(s => s.active && s.probeId === probeId)) {
      return { ok: false, msg: `${prb.designation} is already running an active shuttle loop.` };
    }
    const plan = P ? P.planPhysicalMiningHaul(prb, ast, stn) : { roundTripDvMs: 180, tripDays: 1, kgPerTrip: 2500 };
    const depotKg = stn.modules?.depotKg || 0;
    if ((prb.dv || 0) < plan.roundTripDvMs && depotKg < 250) {
      return {
        ok: false,
        msg: `${prb.designation} needs ${Math.round(plan.roundTripDvMs)} m/s Δv for ${ast.designation} ↔ ${stn.designation} (has ${Math.round(prb.dv || 0)} m/s and depot is low).`,
      };
    }
    const loop = {
      id: st.nextShuttleId++,
      probeId, asteroidId, stationId,
      probeName: prb.designation,
      astName: ast.designation,
      stnName: stn.designation,
      lastHaulS: st.nowS,
      intervalS: Math.round(plan.tripDays * DAY_S),
      kgPerTrip: plan.kgPerTrip,
      roundTripDvMs: plan.roundTripDvMs,
      totalKg: 0,
      totalRev: 0,
      active: true,
    };
    st.shuttleLoops.push(loop);
    pushEvent(st, st.nowS, "SHUTTLE", ast.id,
      `Mining shuttle loop #${loop.id} online: ${prb.designation}`,
      `Physical ${plan.tripDays.toFixed(1)}d hauls (${plan.roundTripDvMs} m/s RT) from ${ast.designation} to ${stn.designation} depot.`);
    return { ok: true, loop, msg: `Assigned ${prb.designation} to physical ISRU mining loop: ${ast.designation} ↔ ${stn.designation}.` };
  }

  function cancelShuttleLoop(st, loopId) {
    if (!st.shuttleLoops) return false;
    const lp = st.shuttleLoops.find(s => s.id === loopId);
    if (!lp) return false;
    lp.active = false;
    return true;
  }

  function refreshContracts(st, forceRotate = false) {
    const P = global.OrbitPhysics;
    // Drop dead/missing-target open non-debris contracts so decayed or destroyed bodies never clog the board
    st.agency.contracts = st.agency.contracts.filter(c => {
      if (c.completed || c.cat === "DEB") return true;
      const tgt = getObjectById(st, c.targetId);
      return Boolean(tgt && tgt.alive);
    });
    // Prune oldest completed contracts beyond 24 history items
    let comp = 0;
    for (const c of st.agency.contracts) if (c.completed) comp++;
    if (comp > 24) {
      let drop = comp - 24;
      st.agency.contracts = st.agency.contracts.filter(c => {
        if (c.completed && drop > 0) { drop--; return false; }
        return true;
      });
    }
    if (forceRotate) {
      st.agency.contracts = st.agency.contracts.filter(c => c.completed || c.accepted);
    }
    // Seed approachable Tier-1 Earth LEO mission arc BEFORE filling deeper tiers (strictly capped at 6 open!)
    if (P && !forceRotate) P.ensureFirstWeekMissionArc(st);

    let openCnt = 0;
    const have = new Set();
    const used = new Set();
    for (const c of st.agency.contracts) {
      used.add(c.targetId);
      if (!c.completed) { openCnt++; have.add(c.cat); }
    }
    if (openCnt >= 6) return;

    const rivals = ["KRONOS-OPS", "COM-AETHER", "HELIOS-GROUP", "ARES-NET"];
    const add = (cat, client, title, brief, obj, reward, baselinePct = 0, withRival = false) => {
      if (have.has(cat) || openCnt >= 6) return;
      have.add(cat); openCnt++; used.add(obj.id);
      const cid = st.agency.nextContractId++;
      const tier = P ? P.classifyMissionTier(obj) : 1;
      const rival = withRival ? rivals[cid % rivals.length] : "";
      const rivalDeadlineS = withRival ? st.nowS + (14 + (cid % 10)) * DAY_S : 0;
      st.agency.contracts.push({
        id: cid, cat, tier, client, title, brief, targetId: obj.id, baselinePct, reward,
        rival, rivalBonusPct: withRival ? 25 : 0, rivalDeadlineS,
        accepted: false, completed: false,
      });
    };
    const startIdx = forceRotate ? (st.nextEventSeq * 7 + st.agency.nextContractId * 13) % Math.max(1, st.objects.length) : 0;
    for (let step = 0; step < st.objects.length; step++) {
      const o = st.objects[(startIdx + step) % st.objects.length];
      if (!o.alive || used.has(o.id)) continue;
      if (openCnt >= 6) break;
      if (o.kind==="DEB" && !have.has("DEB")) add("DEB","Orbital Traffic Authority",`CLEAR HAZARD ${o.designation}`,"Salvage Earth-orbit debris hazard before conjunction.",o,420000);
      else if (o.kind==="AST" && o.assay.pt>=100 && !have.has("AST")) add("AST","Helios Metals Consortium",`ASSAY METALLIC ${o.designation}`,"Deliver calibrated spectral assay for platinum-group valuation.",o,1150000,0,true);
      else if (o.kind==="SAT" && o.health<75 && !have.has("SAT")) add("SAT","Aether SatCom Corp",`SERVICE ${o.designation}`,"Restore degraded satellite station-keeping thrusters to 100%.",o,780000);
      else if (o.kind==="UNID" && !have.has("UNID")) add("UNID","Deep Space Surveillance Desk",`CLASSIFY ${o.unid}`,"Track and spectrally classify unidentified orbital contact.",o,650000,0,true);
      else if (o.kind==="COM" && !o.sampleCollected && !have.has("COM")) add("COM","Planetary Science Directorate",`COMA SAMPLE ${o.designation}`,"Collect volatile coma sample from target comet.",o,1650000,0,true);
      else if (o.kind==="MOON" && (o.mapped || 0) < 100 && !have.has("MOON")) add("MOON","Jovian Exploration Office",`MAP ${o.designation.toUpperCase()} SURFACE`,"Increase orbital radar surface mapping coverage of target moon.",o,1900000, o.mapped || 0);
    }
  }

  function pushDecision(st, kind, objId, title, detail, primaryLabel, secondaryLabel, meta) {
    if (!Array.isArray(st.decisions)) st.decisions = [];
    const active = st.decisions.filter(d => !d.resolved);
    if (active.length >= 3) return null;
    if (active.some(d => d.kind === kind && d.objId === objId)) return null;
    const dec = {
      id: (st.nextDecisionId = (st.nextDecisionId || 1) + 1) - 1,
      kind, objId, title, detail, primaryLabel, secondaryLabel,
      createdS: st.nowS, resolved: false, meta: meta || {},
    };
    st.decisions.push(dec);
    if (st.decisions.length > 24) st.decisions = st.decisions.filter(d => !d.resolved).concat(st.decisions.filter(d => d.resolved).slice(-8));
    return dec;
  }

  function resolveDecision(st, decId, choice) {
    const dec = (st.decisions || []).find(d => d.id === decId && !d.resolved);
    if (!dec) return { ok: false, msg: "Decision already resolved." };
    dec.resolved = true;
    dec.choice = choice;
    if (choice === "dismiss") return { ok: true, msg: `Logged & dismissed: ${dec.title}.` };
    if (dec.kind === "CONJUNCTION") {
      const prb = st.objects.find(o => o.id === (dec.meta.probeId || dec.objId) && o.alive && o.owner === st.agency.id);
      if (choice === "primary" && prb) {
        const res = queueCommand(st, prb.id, "EVADE", { dv1: 12 });
        pushEvent(st, st.nowS, "SIGNAL", prb.id, `Evasion burn ordered for ${prb.designation}`, res.msg);
        return { ok: true, msg: res.msg, focusId: prb.id };
      }
      return { ok: true, msg: `Holding current orbit on ${dec.meta.nameA || "contact"} — monitoring TCA.` };
    }
    if (dec.kind === "VISITOR") {
      if (choice === "primary") {
        return { ok: true, msg: `Locked interstellar visitor ${dec.meta.name || ""} — open TRAJECT to plot intercept.`, focusId: dec.objId, openApp: "traject", visitorId: dec.objId };
      }
      return { ok: true, msg: `Archived interstellar sighting ${dec.meta.name || ""}.` };
    }
    return { ok: true, msg: "Decision recorded." };
  }

  // ---- V2 OPERATIONS ENGINE (physics-aware: pass visibility, spin detumble, kinetic deflect, honest reach) ----
  function planOperation(st, kind, objId, mode = "standard") {
    const P = global.OrbitPhysics;
    const obj = getObjectById(st, objId);
    if (!obj || !obj.alive) return { ok: false, msg: "Target no longer intact." };
    const now = st.nowS;
    const bon = staffBonuses(st);
    const bc = computeAllBodyHelio(now, _ENGINE_BC);
    const vis = checkVisibility(st, obj, now, bc);
    const dp = dispatchInfo(st, obj, now, bc);
    const know = st.knowledge[obj.id] || { level: 0, sigma: 1e6, obsCnt: 0, cat: false, lastObs: now };
    const isDeep = mode === "deep";
    const par = obj.orbit.parent;
    const isLocal = par === "Earth" || par === "Moon";
    const spinOk = P ? P.canDockOrMineSpin(obj) : { ok: true, reason: "" };

    if ((st.operations || []).some(op => !op.completed && op.objId === obj.id)) {
      return { ok: false, msg: `An operation is already active on ${visibleName(st, obj)}.` };
    }

    let fee = 0, durationS = 18, title = "", actorName = "P.O.S. Station Alpha", actorId = 0, estPayout = 0, note = "";

    if (kind === "observe") {
      const baseDur = isLocal ? 14 : Math.min(420, Math.max(45, Math.round(vis.lt * 0.45)));
      const occMult = vis.directOk ? 1.0 : (vis.viaRelay ? 1.35 : 1.75);
      durationS = Math.max(8, Math.round(baseDur * occMult * bon.scanTimeMult * (isDeep ? 1.7 : 1.0)));
      const baseRew = know.level === 0 ? 20000 : (know.level === 1 ? 45000 : (know.level === 2 ? 85000 : 12000));
      const discBonus = (!obj.discoveredBy && obj.kind !== "MOON" && obj.kind !== "STN") ? 100000 : 0;
      const bounty = P ? P.reacquisitionBountyUsd(obj, know) : 0;
      estPayout = Math.round((baseRew + discBonus + bounty) * (isDeep ? 1.3 : 1.0));
      title = isDeep ? "DEEP OBSERVATION PASS" : "QUICK TRACKING FIX";
      actorName = vis.viaRelay ? vis.viaRelay.designation : "P.O.S. Station Alpha";
      actorId = vis.viaRelay ? vis.viaRelay.id : 0;
      note = `${vis.reason} · raises Knowledge to LVL ${Math.min(3, know.level + 1)}/4${bounty > 0 ? ` (+$${Math.round(bounty / 1000)}k reacquisition bounty)` : ""}`;
    } else if (kind === "triangulate") {
      if (P) {
        const fix = P.computeTriangulatedFix(st, obj, now);
        if (!fix.ok) return { ok: false, msg: "Need at least 2 ground stations or an orbital relay/probe for parallax triangulation." };
      }
      const bounty = P ? P.reacquisitionBountyUsd(obj, know) : 0;
      durationS = Math.max(12, Math.round((isLocal ? 18 : 120) * bon.scanTimeMult));
      title = "COOP TRIANGULATION FIX";
      actorName = "DSN Multi-Station Net";
      estPayout = Math.round(95000 + bounty);
      note = `${vis.reason} · sharpens cross-track & along-track ephemeris sigma`;
    } else if (kind === "survey") {
      const baseDur = isLocal ? 22 : Math.min(600, Math.max(60, Math.round(vis.lt * 0.6)));
      const occMult = vis.directOk ? 1.0 : (vis.viaRelay ? 1.35 : 1.75);
      durationS = Math.max(12, Math.round(baseDur * occMult * bon.scanTimeMult * (isDeep ? 1.7 : 1.0)));
      const alreadySold = Boolean(st.scienceClaimed && st.scienceClaimed[obj.id]);
      estPayout = alreadySold ? 0 : Math.round((110000 + obj.assay.pt * 1800 + obj.assay.h2o * 1400 + obj.assay.ree * 600) * bon.scienceMult * (isDeep ? 1.35 : 1.0));
      title = obj.kind === "UNID" ? (isDeep ? "DEEP UNID CLASSIFICATION" : "CLASSIFY UNID CONTACT") : (isDeep ? "DEEP SPECTRAL ASSAY" : "SPECTRAL ASSAY");
      actorName = dp.inReach && dp.craft ? dp.craft.designation : (vis.viaRelay ? vis.viaRelay.designation : "P.O.S. Station Alpha");
      actorId = dp.inReach && dp.craft ? dp.craft.id : (vis.viaRelay ? vis.viaRelay.id : 0);
      note = alreadySold
        ? `${vis.reason} · refines orbit sigma (science package already sold for this body)`
        : `${vis.reason} · yields one-time Calibrated Science Package`;
    } else if (kind === "detumble") {
      fee = dp.fee;
      durationS = Math.max(16, Math.round((isLocal ? 32 : 180) * bon.opTimeMult));
      title = "DETUMBLE TARGET";
      actorName = dp.inReach && dp.craft ? dp.craft.designation : "Contract Servicer";
      actorId = dp.inReach && dp.craft ? dp.craft.id : 0;
      note = `${dp.note} · stabilizes spin rate for safe docking, mining, or repurposing`;
    } else if (kind === "service") {
      if (obj.kind !== "SAT") return { ok: false, msg: "Select an Artificial Satellite to service." };
      fee = dp.fee;
      durationS = Math.max(18, Math.round((isLocal ? 45 : 300) * bon.opTimeMult * (isDeep ? 1.55 : 1.0)));
      estPayout = Math.round((180000 + (100 - obj.health) * 6000) * (isDeep ? 1.3 : 1.0));
      title = isDeep ? "OVERHAUL SATELLITE" : "SERVICE THRUSTERS";
      actorName = dp.inReach && dp.craft ? dp.craft.designation : "Contract Servicer";
      actorId = dp.inReach && dp.craft ? dp.craft.id : 0;
      note = `${dp.note} · restores bus health to 100%`;
    } else if (kind === "mine") {
      if (obj.kind !== "AST") return { ok: false, msg: "Select an Asteroid to mine." };
      if (!spinOk.ok) return { ok: false, msg: spinOk.reason + " Run DETUMBLE first." };
      const rem = obj.oreRemKg != null ? obj.oreRemKg : 40000;
      if (rem <= 0) return { ok: false, msg: `Surface ore vein on ${obj.designation} is depleted.` };
      fee = dp.fee;
      durationS = Math.max(24, Math.round((isLocal ? 60 : 480) * bon.opTimeMult * (isDeep ? 1.65 : 1.0)));
      const kg = Math.min(Math.round(3000 * bon.mineYieldMult * (isDeep ? 1.4 : 1.0)), rem);
      estPayout = Math.round(kg * (14 + obj.assay.pt * 1.2 + obj.assay.h2o * 1.8));
      title = isDeep ? "HIGH-YIELD ORE EXTRACTION" : "STANDARD ORE EXTRACTION";
      actorName = dp.inReach && dp.craft ? dp.craft.designation : "Contract Mining Tug";
      actorId = dp.inReach && dp.craft ? dp.craft.id : 0;
      note = `${dp.note} · extracts ~${kg.toLocaleString()} kg`;
    } else if (kind === "salvage") {
      if (obj.kind !== "DEB") return { ok: false, msg: "Select Space Debris to salvage." };
      fee = dp.fee;
      durationS = Math.max(15, Math.round(35 * bon.opTimeMult * (isDeep ? 1.5 : 1.0)));
      estPayout = Math.round(Math.max(45000, obj.assay.salvage) * (isDeep ? 1.35 : 1.0));
      title = isDeep ? "FULL ALLOY RECOVERY" : "SALVAGE DEBRIS HAZARD";
      actorName = dp.inReach && dp.craft ? dp.craft.designation : "Contract Recovery Tug";
      actorId = dp.inReach && dp.craft ? dp.craft.id : 0;
      note = `${dp.note} · clears orbital hazard`;
    } else if (kind === "sample") {
      if (obj.kind !== "COM") return { ok: false, msg: "Select a Comet to sample." };
      fee = dp.fee;
      durationS = Math.max(30, Math.round(420 * bon.opTimeMult * (isDeep ? 1.6 : 1.0)));
      estPayout = Math.round(620000 * bon.scienceMult * (isDeep ? 1.3 : 1.0));
      title = isDeep ? "DEEP COMA CORE SAMPLE" : "COLLECT COMA SAMPLE";
      actorName = dp.inReach && dp.craft ? dp.craft.designation : "Contract Sample Return";
      actorId = dp.inReach && dp.craft ? dp.craft.id : 0;
      note = `${dp.note} · volatile ice science return`;
    } else if (kind === "repurpose") {
      if (obj.kind !== "DER") return { ok: false, msg: "Select a Derelict Spacecraft to repurpose." };
      if (!spinOk.ok) return { ok: false, msg: spinOk.reason + " Run DETUMBLE first." };
      fee = dp.fee;
      durationS = Math.max(25, Math.round((isLocal ? 65 : 360) * bon.opTimeMult));
      title = "REPURPOSE DERELICT RELAY";
      actorName = dp.inReach && dp.craft ? dp.craft.designation : "Contract Salvage Crew";
      actorId = dp.inReach && dp.craft ? dp.craft.id : 0;
      note = `${dp.note} · converts hulk into owned 15% relay probe`;
    } else if (kind === "map_moon") {
      if (obj.kind !== "MOON") return { ok: false, msg: "Select a Natural Moon to map." };
      fee = dp.fee;
      durationS = Math.max(25, Math.round((isLocal ? 60 : 360) * bon.opTimeMult * (isDeep ? 1.5 : 1.0)));
      title = isDeep ? "HIGH-RES RADAR MAPPING" : "MAP SURFACE & OUTPOST";
      actorName = dp.inReach && dp.craft ? dp.craft.designation : "Orbital Radar Contractor";
      actorId = dp.inReach && dp.craft ? dp.craft.id : 0;
      note = `${dp.note} · +${isDeep ? 30 : 20}% surface map & outpost relay`;
    } else if (kind === "redirect" || kind === "deflect") {
      if (obj.kind !== "AST") return { ok: false, msg: "Select an Asteroid to deflect." };
      fee = dp.fee;
      durationS = Math.max(25, Math.round(240 * bon.opTimeMult));
      title = kind === "deflect" ? "KINETIC IMPACTOR DEFLECT" : "ORBITAL REDIRECT (+15 m/s)";
      actorName = dp.inReach && dp.craft ? dp.craft.designation : "Kinetic Deflector";
      actorId = dp.inReach && dp.craft ? dp.craft.id : 0;
      note = `${dp.note} · applies physical momentum transfer impulse`;
    } else if (kind === "resupply") {
      if (obj.kind !== "STN" || obj.owner !== st.agency.id) return { ok: false, msg: "Select an owned station to resupply." };
      fee = RESUPPLY_COST_USD;
      durationS = Math.max(15, Math.round(40 * bon.opTimeMult));
      title = "RESUPPLY ORBITAL STATION";
      actorName = "Cargo Ferry";
      note = `Restores ${obj.designation} consumables to 100%`;
    } else {
      return { ok: false, msg: "Unsupported operation." };
    }

    return {
      ok: true, kind, mode: isDeep ? "deep" : "standard", objId: obj.id, objName: visibleName(st, obj),
      title, fee, durationS, estPayout, actorName, actorId, vis, dp, note,
      canAfford: st.agency.funds >= fee,
    };
  }

  function startOperation(st, kind, objId, mode = "standard") {
    const plan = planOperation(st, kind, objId, mode);
    if (!plan.ok) return plan;
    if (!plan.canAfford) {
      return { ok: false, msg: `Need $${Math.round(plan.fee / 1000)}k for ${plan.title} (agency has $${Math.round(st.agency.funds / 1000)}k).` };
    }
    if (plan.fee > 0) st.agency.funds -= plan.fee;
    if (!Array.isArray(st.operations)) st.operations = [];
    const op = {
      id: (st.nextOpId = (st.nextOpId || 1) + 1) - 1,
      kind: plan.kind, mode: plan.mode, objId: plan.objId, objName: plan.objName,
      title: plan.title, actorName: plan.actorName, actorId: plan.actorId,
      fee: plan.fee, startS: st.nowS, endS: st.nowS + plan.durationS,
      durationS: plan.durationS, estPayout: plan.estPayout, completed: false,
    };
    st.operations.push(op);
    return { ok: true, op, msg: `Started ${op.title} on ${op.objName} via ${op.actorName} (ETA ${op.durationS < 120 ? op.durationS + "s" : (op.durationS / 60).toFixed(1) + "m"}).` };
  }

  function completeOperation(st, op, execS) {
    const P = global.OrbitPhysics;
    op.completed = true;
    const obj = getObjectById(st, op.objId);
    if (!obj || !obj.alive) return { op, headline: `${op.title} aborted`, detail: "Target no longer intact.", deltaUsd: 0, objId: op.objId };
    const bon = staffBonuses(st);
    const isDeep = op.mode === "deep";
    let deltaUsd = 0, headline = "", detail = "", unlockDossier = false, sciencePkg = null;

    if (op.kind === "observe") {
      const cur = st.knowledge[obj.id] || { level: 0, sigma: 1e6, alongSigmaKm: 1e6, crossSigmaKm: 250000, obsCnt: 0, cat: false, lastObs: execS };
      const bounty = P ? P.reacquisitionBountyUsd(obj, cur) : 0;
      cur.obsCnt += 1; cur.lastObs = execS;
      const dishDiv = Math.pow(0.5, st.agency.deepDishes || 0) * bon.sigmaMult * (isDeep ? 0.65 : 1.0);
      let rew = 12000;
      if (cur.level === 0) { cur.level = 1; cur.sigma = 60 * dishDiv; rew = 20000; }
      else if (cur.level === 1) { cur.level = 2; cur.sigma = 8 * dishDiv; rew = 45000; }
      else if (cur.level === 2) { cur.level = 3; cur.sigma = 1 * dishDiv; cur.cat = true; rew = 85000; unlockDossier = true; }
      else cur.sigma = Math.max(0.05, cur.sigma * 0.55);
      cur.alongSigmaKm = cur.sigma; cur.crossSigmaKm = Math.max(0.02, cur.sigma * 0.25);
      if (!obj.discoveredBy && obj.kind !== "MOON" && obj.kind !== "STN") {
        obj.discoveredBy = st.agency.id; rew += 100000; unlockDossier = true;
        pushEvent(st, execS, "DISCOVERY", obj.id, `First discovery logged: ${obj.unid}`, `${st.agency.id} locked initial ephemeris via ${op.actorName}.`);
      }
      rew = Math.round((rew + bounty) * (isDeep ? 1.3 : 1.0));
      st.knowledge[obj.id] = cur;
      st.agency.funds += rew; st.agency.scienceSold += rew; deltaUsd = rew;
      headline = `Fix acquired: ${visibleName(st, obj)} (LVL ${cur.level}/4)`;
      detail = `Sigma ${cur.sigma.toFixed(1)} km · tracking stipend +$${Math.round(rew / 1000)}k${bounty > 0 ? " (incl. reacquisition bounty)" : ""}.`;
    } else if (op.kind === "triangulate") {
      if (P) {
        const r = P.applyCooperativeTriangulation(st, obj, execS);
        if (r.ok) {
          st.triangulations = (st.triangulations || 0) + 1;
          deltaUsd = r.pay || 0; // applyCooperativeTriangulation already credits st.agency.funds
        }
        headline = r.ok ? `Triangulated ${visibleName(st, obj)}` : `Triangulation failed: ${visibleName(st, obj)}`;
        detail = r.msg || "Multi-station ephemeris sharpened.";
      } else {
        headline = `Triangulated ${visibleName(st, obj)}`;
        detail = "Multi-station ephemeris sharpened.";
      }
    } else if (op.kind === "detumble") {
      if (P) {
        // Fee & dispatch access already handled by startOperation; do not double-charge!
        const r = P.detumbleObject(st, obj, execS, false, true);
        headline = r.ok ? `Detumbled ${visibleName(st, obj)}` : `Detumble aborted: ${visibleName(st, obj)}`;
        detail = r.msg || "Spin stabilized for docking/mining.";
      } else {
        obj.isTumbling = false; obj.spinPeriodS = 0;
        headline = `Detumbled ${visibleName(st, obj)}`;
        detail = "Spin stabilized for docking/mining.";
      }
    } else if (op.kind === "survey") {
      unlockDossier = true;
      const wasUnid = obj.kind === "UNID";
      if (wasUnid) {
        obj.kind = obj.trueKind;
        obj.spectral = obj.kind === "AST" ? "M-Type (Metallic / Pt-Group)" : "A-Type (Al-Ti Spacecraft Alloy)";
        pushEvent(st, execS, "CLASSIFIED", obj.id, `${obj.unid} classified as ${obj.kind} (${obj.designation})`, `Trajectory fit & spectral return verified via ${op.actorName}.`);
      }
      const sig = 0.35 * bon.sigmaMult;
      st.knowledge[obj.id] = { level: 4, sigma: sig, alongSigmaKm: sig, crossSigmaKm: sig * 0.25, obsCnt: 4, cat: true, lastObs: execS };
      if (obj.kind === "AST" && obj.assay.pt >= 100) {
        pushEvent(st, execS, "PLATINUM", obj.id, `Platinum-rich asteroid surveyed: ${obj.designation} (${obj.assay.pt.toFixed(1)} ppm Pt)`, `M-type metallic assay confirmed (${obj.assay.fe.toFixed(1)}% Fe).`);
      }
      if (!st.scienceClaimed[obj.id]) {
        st.scienceClaimed[obj.id] = true;
        const pkgVal = Math.round((110000 + obj.assay.pt * 1800 + obj.assay.h2o * 1400 + obj.assay.ree * 600) * bon.scienceMult * (isDeep ? 1.35 : 1.0));
        sciencePkg = {
          id: (st.nextScienceId = (st.nextScienceId || 1) + 1) - 1,
          objId: obj.id, name: obj.designation, spectral: obj.spectral, amount: pkgVal,
        };
        st.scienceQueue.push(sciencePkg);
        headline = wasUnid ? `Classified ${obj.unid} → ${obj.designation}` : `Assay complete: ${obj.designation}`;
        detail = `Calibrated science package ready (+$${Math.round(pkgVal / 1000)}k) — broker once in SPECTRA/RECORDS.`;
      } else {
        headline = `Re-calibrated ${obj.designation}`;
        detail = `Orbit precision refined (science package already claimed for this object).`;
      }
    } else if (op.kind === "service") {
      const pay = Math.round((180000 + (100 - obj.health) * 6000) * (isDeep ? 1.3 : 1.0));
      obj.health = 100; obj.inSafeMode = false; obj.radFault = false;
      st.agency.funds += pay; deltaUsd = pay;
      if (isDeep && op.actorId) {
        const actor = st.objects.find(o => o.id === op.actorId && o.alive);
        if (actor) actor.health = Math.max(40, actor.health - bon.pushWearDmg);
      }
      headline = `Serviced ${obj.designation} to 100%`;
      detail = `Thrusters & bus restored via ${op.actorName} (+$${Math.round(pay / 1000)}k).`;
      pushEvent(st, execS, "CONTRACT", obj.id, headline, detail);
    } else if (op.kind === "mine") {
      const rem = obj.oreRemKg != null ? obj.oreRemKg : 40000;
      const kg = Math.min(Math.round(3000 * bon.mineYieldMult * (isDeep ? 1.4 : 1.0)), Math.max(0, rem));
      obj.oreRemKg = Math.max(0, rem - kg);
      obj.minedKg = (obj.minedKg || 0) + kg;
      const val = Math.round(kg * (14 + obj.assay.pt * 1.2 + obj.assay.h2o * 1.8));
      st.agency.funds += val; st.agency.oreRevenue += val; deltaUsd = val;
      if (isDeep && op.actorId) {
        const actor = st.objects.find(o => o.id === op.actorId && o.alive);
        if (actor) actor.health = Math.max(40, actor.health - bon.pushWearDmg);
      }
      headline = `Mined ${kg.toLocaleString()} kg from ${obj.designation}`;
      detail = `Revenue +$${Math.round(val / 1000)}k · ${Math.round(obj.oreRemKg).toLocaleString()} kg ore remaining.`;
    } else if (op.kind === "salvage") {
      obj.alive = false;
      const val = Math.round(Math.max(45000, obj.assay.salvage) * (isDeep ? 1.35 : 1.0));
      st.agency.funds += val; deltaUsd = val;
      headline = `Salvaged hazard ${obj.designation}`;
      detail = `Debris removed from orbit (+$${Math.round(val / 1000)}k).`;
      pushEvent(st, execS, "DISCOVERY", obj.id, headline, detail);
    } else if (op.kind === "sample") {
      obj.sampleCollected = true;
      const rew = Math.round(620000 * bon.scienceMult * (isDeep ? 1.3 : 1.0));
      st.agency.funds += rew; st.agency.scienceSold += rew; deltaUsd = rew; unlockDossier = true;
      headline = `Coma sample returned: ${obj.designation}`;
      detail = `Volatile analysis credited +$${Math.round(rew / 1000)}k.`;
      pushEvent(st, execS, "DISCOVERY", obj.id, headline, detail);
    } else if (op.kind === "repurpose") {
      obj.kind = "PRB"; obj.owner = st.agency.id; obj.health = 78; obj.isRelay = true; obj.relayDisc = 15; obj.relayRange = 5e8; obj.dv = 1800;
      obj.inSafeMode = false; obj.radFault = false; obj.isTumbling = false; obj.spinPeriodS = 0;
      unlockDossier = true;
      headline = `Repurposed ${obj.designation} into active relay`;
      detail = `Now part of your fleet with 15% relay discount & 1,800 m/s dv.`;
      pushEvent(st, execS, "RELAY", obj.id, headline, detail);
    } else if (op.kind === "map_moon") {
      obj.mapped = Math.min(100, (obj.mapped || 0) + (isDeep ? 30 : 20));
      obj.outposts = (obj.outposts || 0) + 1;
      obj.isRelay = true; obj.relayDisc = Math.min(40, obj.outposts * 10);
      unlockDossier = true;
      headline = `${obj.designation} mapped to ${obj.mapped}%`;
      detail = `Outpost #${obj.outposts} online (${obj.relayDisc}% local relay discount).`;
      pushEvent(st, execS, "STATION", obj.id, headline, detail);
    } else if (op.kind === "deflect" && P) {
      const r = P.applyKineticDeflection(st, obj, 1800, 11.5, execS, true);
      if (r.ok) {
        st.deflections = (st.deflections || 0) + 1;
        headline = `Kinetic Deflection on ${obj.designation}`;
        detail = r.msg || "Asteroid trajectory physically deflected.";
      } else {
        if (op.fee > 0) st.agency.funds += op.fee;
        headline = `Deflection aborted: ${obj.designation}`;
        detail = r.msg || "Unable to complete kinetic impact.";
      }
    } else if (op.kind === "redirect" || op.kind === "deflect") {
      const sv = keplerToState(obj.orbit, execS);
      const vL = vLen(sv.v);
      const dir = [sv.v[0] / vL, sv.v[1] / vL, sv.v[2] / vL];
      const oldA = obj.orbit.a;
      obj.orbit = stateToKepler(obj.orbit.parent, sv.p, [sv.v[0] + dir[0] * 0.015, sv.v[1] + dir[1] * 0.015, sv.v[2] + dir[2] * 0.015], execS);
      headline = `Redirected ${obj.designation} (+15 m/s)`;
      detail = `Semi-major axis shifted ${Math.round(oldA).toLocaleString()} → ${Math.round(obj.orbit.a).toLocaleString()} km.`;
    } else if (op.kind === "resupply") {
      if (obj.modules) obj.modules.supply = 100;
      obj.health = Math.min(100, (obj.health || 90) + 10);
      headline = `Resupplied ${obj.designation}`;
      detail = `Station consumables restored to 100% for continuous refinery ops.`;
    }

    const res = {
      id: op.id, kind: op.kind, objId: obj.id, objName: visibleName(st, obj), actorId: op.actorId,
      headline, detail, deltaUsd, sciencePkg, unlockDossier, completedS: execS, atMs: Date.now(),
    };
    if (!Array.isArray(st.lastOpResults)) st.lastOpResults = [];
    st.lastOpResults.push(res);
    if (st.lastOpResults.length > 10) st.lastOpResults.splice(0, st.lastOpResults.length - 10);
    if (!st.progress) st.progress = defaultProgress();
    st.progress.stats.opsDone = (st.progress.stats.opsDone || 0) + 1;
    evaluateProgress(st);
    return res;
  }

  function advanceOperations(st, targetS) {
    const done = [];
    if (!Array.isArray(st.operations)) return done;
    for (const op of st.operations) {
      if (op.completed || targetS < op.endS) continue;
      done.push(completeOperation(st, op, op.endS));
    }
    if (st.operations.length > 24) {
      st.operations = st.operations.filter(o => !o.completed).concat(st.operations.filter(o => o.completed).slice(-8));
    }
    return done;
  }

  function nextOperationEtaS(st) {
    let soonest = Infinity;
    for (const op of (st.operations || [])) {
      if (!op.completed && op.endS > st.nowS && op.endS < soonest) soonest = op.endS;
    }
    for (const cmd of (st.cmdQueue || [])) {
      if (!cmd.executed && cmd.deliverAtS > st.nowS && cmd.deliverAtS < soonest) soonest = cmd.deliverAtS;
    }
    return Number.isFinite(soonest) ? soonest : null;
  }

  function sellScienceQueue(st) {
    const q = Array.isArray(st.scienceQueue) ? st.scienceQueue : [];
    if (q.length === 0) return { ok: false, count: 0, total: 0, msg: "No calibrated science packages queued. Complete a Level-4 Spectral Assay first." };
    let total = 0;
    for (const p of q) total += (p.amount || 0);
    const count = q.length;
    st.scienceQueue = [];
    st.agency.funds += total;
    st.agency.scienceSold += total;
    if (!st.progress) st.progress = defaultProgress();
    st.progress.stats.scienceSoldCount = (st.progress.stats.scienceSoldCount || 0) + count;
    evaluateProgress(st);
    pushEvent(st, st.nowS, "DISCOVERY", 0, `Sold ${count} calibrated science package${count === 1 ? "" : "s"} (+$${Math.round(total / 1000)}k)`, "Verified Level-4 spectral assay data brokered to research consortia.");
    return { ok: true, count, total, msg: `Sold ${count} calibrated science package${count === 1 ? "" : "s"} for +$${Math.round(total / 1000)}k.` };
  }

  function addSolarArray(st, stnId) {
    const stn = st.objects.find(o => o.alive && o.kind === "STN" && o.owner === st.agency.id && (!stnId || o.id === stnId));
    if (!stn) return { ok: false, msg: "No owned station available." };
    if (st.agency.funds < SOLAR_ARRAY_COST_USD) return { ok: false, msg: `Need $${Math.round(SOLAR_ARRAY_COST_USD / 1000)}k to expand solar power.` };
    st.agency.funds -= SOLAR_ARRAY_COST_USD;
    stn.modules.solar = (stn.modules.solar || 1) + 1;
    pushEvent(st, st.nowS, "STATION", stn.id, `Expanded solar array on ${stn.designation} (-$600k)`, `Power capacity now supports up to ${stn.modules.solar} ore refineries.`);
    return { ok: true, msg: `Added Solar Array #${stn.modules.solar} to ${stn.designation} (-$600k).` };
  }

  function addRefinery(st, stnId) {
    const stn = st.objects.find(o => o.alive && o.kind === "STN" && o.owner === st.agency.id && (!stnId || o.id === stnId));
    if (!stn) return { ok: false, msg: "No owned station available." };
    const curRef = stn.modules.refinery || 0;
    const cap = stn.modules.solar || 1;
    if (curRef >= cap) return { ok: false, msg: `${stn.designation} power grid full (${curRef}/${cap} refineries). Add a Solar Array ($600k) first.` };
    if (st.agency.funds < REFINERY_COST_USD) return { ok: false, msg: `Need $1.50M to install an Ore Refinery module.` };
    st.agency.funds -= REFINERY_COST_USD;
    stn.modules.refinery = curRef + 1;
    pushEvent(st, st.nowS, "STATION", stn.id, `Installed Ore Refinery #${stn.modules.refinery} on ${stn.designation} (-$1.5M)`, `Generates +$65k/day while station supply > 10% (uses 2.5% supply/day).`);
    return { ok: true, msg: `Installed Ore Refinery #${stn.modules.refinery} on ${stn.designation} (-$1.50M · +$65k/day).` };
  }

  function getWatchlist(st) {
    const items = [];
    const unid = st.objects.find(o => o.alive && o.kind === "UNID" && o.orbit.parent === "Earth")
      || st.objects.find(o => o.alive && o.kind === "UNID");
    if (unid) {
      items.push({
        kind: "UNID", objId: unid.id, title: `Identify ${visibleName(st, unid)}`,
        sub: `${BODIES[unid.orbit.parent].name} orbit · Quick scan + spectral assay`,
        payout: "+$180k–$450k", action: "observe",
      });
    }
    const sat = st.objects.find(o => o.alive && o.kind === "SAT" && o.orbit.parent === "Earth" && o.health < 80);
    if (sat) {
      const estPay = Math.round(180000 + (100 - sat.health) * 6000);
      items.push({
        kind: "SAT", objId: sat.id, title: `Service ${sat.designation} (${Math.round(sat.health)}% health)`,
        sub: `Earth orbit · WREN-01 on-station ($0 dispatch)`,
        payout: `+$${Math.round(estPay / 1000)}k`, action: "service",
      });
    } else {
      const deb = st.objects.find(o => o.alive && o.kind === "DEB" && o.orbit.parent === "Earth");
      if (deb) {
        items.push({
          kind: "DEB", objId: deb.id, title: `Salvage ${deb.designation}`,
          sub: `Earth LEO hazard · $0 local dispatch`,
          payout: `+$${Math.round(Math.max(45000, deb.assay.salvage) / 1000)}k`, action: "salvage",
        });
      }
    }
    const ctr = (st.agency.contracts || []).find(c => !c.completed && !c.accepted)
      || (st.agency.contracts || []).find(c => !c.completed);
    if (ctr) {
      const ready = contractFulfilled(st, ctr);
      items.push({
        kind: "CONTRACT", objId: ctr.targetId, contractId: ctr.id,
        accepted: Boolean(ctr.accepted), ready,
        title: `Contract: ${ctr.title}`,
        sub: `${ctr.client}${ctr.rival ? ` · Rival ${ctr.rival} (+25% race)` : ""}`,
        payout: `+$${Math.round(ctr.reward / 1000)}k`, action: "contract",
      });
    }
    return items;
  }

  function advanceUniverse(st, targetS, isWarmup = false) {
    if (targetS <= st.nowS) {
      return { elapsedS: 0, netFunds: 0, burn: 0, passive: 0, completedOps: [], newEvents: [], newDecisions: [] };
    }
    hydratePhysicsState(st);
    const P = global.OrbitPhysics;
    const startS = st.nowS;
    const span = targetS - startS;
    const daysSpan = span / DAY_S;
    const prevEventSeq = st.nextEventSeq || 0;
    const prevDecCount = (st.decisions || []).length;
    const fundsBefore = st.agency.funds;
    let burnTotal = 0, passiveTotal = 0;

    // 0. Space Weather & 11-Year Solar Cycle (updates thermospheric dragMult & radiation storms)
    const weather = P ? P.advanceSpaceWeather(st, targetS, isWarmup) : { dragMult: 1.0, radStorm: false };
    const dragMult = weather.dragMult || 1.0;

    // 1. Fast Sweep-and-Prune Continuous CPA Conjunction Screening + Foster Pc + Auto-Evade + Kessler Breakup
    if (P) {
      P.screenEarthConjunctions(st, startS, targetS);
      if (!isWarmup && Array.isArray(st.warnings) && st.warnings.length > 0 && (targetS - (st.lastConjunctionDecS || 0)) >= 18 * 3600) {
        // Trigger a decision modal ONLY when an agency asset is involved OR a genuinely tight hazard (miss <= 5 km / high Pc)
        let criticalW = null;
        for (let wi = 0; wi < st.warnings.length; wi++) {
          const w = st.warnings[wi];
          const oa = getObjectById(st, w.objA), ob = getObjectById(st, w.objB);
          const involvesAgency = (oa && oa.owner === st.agency.id) || (ob && ob.owner === st.agency.id);
          if (involvesAgency || w.missKm <= 5.0 || (w.pc || 0) >= 5e-4) { criticalW = w; break; }
        }
        if (criticalW) {
          const wren = st.objects.find(o => o.alive && o.owner === st.agency.id && o.kind === "PRB" && o.orbit.parent === "Earth");
          if (wren) {
            const dec = pushDecision(st, "CONJUNCTION", criticalW.objA,
              `LEO Conjunction Alert: ${criticalW.nameA} / ${criticalW.nameB} (${criticalW.missKm.toFixed(1)} km miss)`,
              `Close pass in congested Earth shell near ${wren.designation}'s altitude band (Pc ${(criticalW.pc || 0).toExponential(1)}). Burn +12 m/s safety trim or hold?`,
              `BURN +12 m/s (${wren.designation})`, "HOLD & MONITOR",
              { probeId: wren.id, nameA: criticalW.nameA, nameB: criticalW.nameB, missKm: criticalW.missKm });
            if (dec) st.lastConjunctionDecS = targetS;
          }
        }
      }
    }

    // 1b. J2 Precession, Atmospheric Drag, Power/Battery/Eclipse, Radiation, Cryo Boil-Off, Micro-Debris Wear & ISRU
    if (P && span > 0) {
      const bc = computeAllBodyHelio(targetS, _ENGINE_BC);
      for (let i = 0; i < st.objects.length; i++) {
        const o = st.objects[i];
        if (!o.alive || o.kind === "MOON") continue;

        // J2 nodal & apsidal precession on planet-bound orbits
        if (o.orbit.parent !== "Sun" && !o.lagrangePoint) {
          P.applyJ2Precession(o.orbit, span);
        }

        // Atmospheric drag decay (primarily decaying debris, derelicts, and low unmaintained craft)
        if (o.orbit.parent !== "Sun" && !o.lagrangePoint && o.orbit.a < BODIES[o.orbit.parent].r + (BODIES[o.orbit.parent].atmoTop || 0)) {
          if (P.applyAtmosphericDrag(st, o, span, dragMult)) continue;
        }

        // Micro-debris shell wear in dirty Kessler altitudes
        if (o.orbit.parent === "Earth" && o.orbit.a < 8600) {
          P.sampleMicroDebrisWear(st, o, span);
        }

        // Active probes & stations: solar flux/eclipse/battery, radiation belts, cryo boil-off, autonomy, ISRU
        if (o.kind === "PRB" || o.kind === "STN") {
          const objH = P.resolveObjectHelio(o, targetS, bc);
          const sunAu = Math.max(0.2, vLen(objH) / AU_KM);
          const inEcl = o.orbit.parent !== "Sun" && P.isInPlanetaryEclipse3D(objH, bc[o.orbit.parent], bc.Sun, BODIES[o.orbit.parent].r);
          P.stepSpacecraftBattery(o, span, objH, inEcl);
          P.applyRadiationExposure(st, o, span, targetS);
          P.applyCryoBoiloff(o, span, sunAu);
          if (o.owner === st.agency.id) P.evaluateProbeAutonomy(st, o, targetS, bc);
          if (o.kind === "STN") P.processStationIsru(st, o, span);
        }
      }

      // Ephemeris uncertainty drift on un-observed catalog tracks
      P.propagateAllUncertainties(st, span);
    }

    // 2. Planetary SOI Gravity Perturbations (Earth, Mars, Jupiter) with precomputed planet positions
    const stepG = Math.min(6*3600, Math.max(3600, Math.floor(span / 24)));
    const gTimes = [];
    for (let ts = startS + stepG; ts <= targetS; ts += stepG) gTimes.push(ts);
    if (gTimes.length > 0) {
      const pls = ["Earth", "Mars", "Jupiter"];
      const plPos = gTimes.map(ts => pls.map(pl => keplerPosInto(BODIES[pl].orbit, ts, [0, 0, 0])));
      const tmpO = [0, 0, 0];
      for (const o of st.objects) {
        if (!o.alive || o.orbit.parent !== "Sun" || (o.kind !== "AST" && o.kind !== "COM")) continue;
        if (st.perturbed[o.id] && Math.abs(targetS - st.perturbed[o.id]) < 30 * DAY_S) continue;
        const rp = periapsis(o.orbit), ra = apoapsis(o.orbit);
        for (let pi = 0; pi < 3; pi++) {
          const pl = pls[pi], pb = BODIES[pl];
          if (ra < periapsis(pb.orbit) - pb.soi || rp > apoapsis(pb.orbit) + pb.soi) continue;
          for (let ti = 0; ti < gTimes.length; ti++) {
            keplerPosInto(o.orbit, gTimes[ti], tmpO);
            const dist = vDist(tmpO, plPos[ti][pi]);
            if (dist < pb.soi && dist > 10) {
              const ts = gTimes[ti];
              const ps = bodyHelio(pl, ts), os = objHelio(o.orbit, ts);
              const rRel = vSub(os.p, ps.p), vInf = vSub(os.v, ps.v), vMag = vLen(vInf);
              if (vMag < 0.05) break;
              const delta = clamp(2 * Math.atan(pb.mu / (Math.max(pb.r*2.5, dist) * vMag * vMag)), 0.03, 0.65);
              const nHat = vNorm(vCross(rRel, vInf)), perp = vNorm(vCross(nHat, vInf));
              const vOut = vAdd(vScale(vInf, Math.cos(delta)), vScale(perp, vMag * Math.sin(delta)));
              const oldA = o.orbit.a / AU_KM, oldE = o.orbit.e;
              o.orbit = stateToKepler("Sun", os.p, vAdd(ps.v, vOut), ts);
              st.perturbed[o.id] = ts;
              st.perturbations += 1;
              pushEvent(st, ts, "GRAVITY", o.id,
                `Gravitational encounter altered ${o.designation} trajectory near ${pb.name}`,
                `Flyby at ${Math.round(dist).toLocaleString()} km deflected orbit: a ${oldA.toFixed(3)}->${(o.orbit.a/AU_KM).toFixed(3)} AU, e ${oldE.toFixed(3)}->${o.orbit.e.toFixed(3)} (turn ${(delta*RAD2DEG).toFixed(1)} deg).`);
              break;
            }
          }
        }
      }
    }

    // 2b. Living Solar System maintenance & localStorage-safe dead-debris compaction across 10,000+ hours
    if (daysSpan > 0) {
      let unidAlive = 0, deadDebris = 0;
      for (const o of st.objects) {
        if (!o.alive) { if (o.kind === "DEB") deadDebris++; continue; }
        if (o.kind === "UNID") unidAlive++;
        else if (o.kind === "SAT" && o.owner && o.owner !== st.agency.id) {
          o.health = Math.max(35, o.health - daysSpan * 0.04);
        } else if (o.kind === "DEB" && o.orbit.parent === "Earth" && o.orbit.epoch > st.epoch) {
          if (periapsis(o.orbit) < BODIES.Earth.r + 320 && (targetS - o.orbit.epoch) > 45 * DAY_S) {
            o.alive = false; deadDebris++;
          }
        }
      }
      // Compact salvaged/re-entered debris entries so browser localStorage stays well under 5 MB forever!
      if (deadDebris > 80) {
        st.objects = st.objects.filter(o => {
          if (!o.alive && o.kind === "DEB") { delete st.knowledge[o.id]; return false; }
          return true;
        });
      }
      if (unidAlive < 25 && Math.floor(targetS / (14 * DAY_S)) > Math.floor(startS / (14 * DAY_S))) {
        const rng = makeRng((st.seed ^ Math.floor(targetS) ^ 0x9E3779B9) >>> 0);
        const nid = st.nextId++;
        const tk = nid % 2 === 0 ? "AST" : "DER";
        const par = tk === "AST" ? "Sun" : "Earth";
        const aKm = par === "Sun" ? rngRange(rng, 0.95, 3.6) * AU_KM : rngRange(rng, 7800, 44000);
        st.objects.push({
          id:nid, designation:`OBJ-${String(nid).padStart(4,"0")}`, unid:`UNID-${String(nid).padStart(4,"0")}`,
          kind:"UNID", trueKind:tk,
          orbit:{ parent:par, a:aKm, e:rngRange(rng,0.04,0.36), i:rngRange(rng,4,42)*DEG2RAD, lan:rngRange(rng,0,2*Math.PI), argp:rngRange(rng,0,2*Math.PI), m0:rngRange(rng,0,2*Math.PI), epoch:targetS },
          mass:rngRange(rng,900,5e6), radiusM:rngRange(rng,6,320), spectral:"X-Type (High-Albedo Anomalous)",
          assay:{ pt:rngRange(rng,30,160), fe:32, h2o:6, ree:110, salvage:480000 }, health:100, owner:"",
          isRelay:false, relayDisc:0, relayRange:0, oreRemKg:42000, transponder:"", alive:true,
          spinPeriodS: rngRange(rng, 18, 420), isTumbling: nid % 4 === 0,
        });
      }

      // Autonomous rival launches & derelict creation every ~18 days
      if (Math.floor(targetS / (18 * DAY_S)) > Math.floor(startS / (18 * DAY_S)) && st.objects.length < 2500) {
        const rng = makeRng((st.seed ^ Math.floor(targetS) ^ 0x517CC1B7) >>> 0);
        const derCnt = st.objects.filter(o => o.alive && o.kind === "DER").length;
        const aged = st.objects.find(o => o.alive && o.kind === "SAT" && o.owner && o.owner !== st.agency.id && o.health < 62);
        if (derCnt < 15 && aged) {
          aged.kind = "DER"; aged.trueKind = "DER"; aged.owner = ""; aged.isRelay = false; aged.health = 28; aged.derelictState = "Silent";
          aged.isTumbling = true; aged.spinPeriodS = rngRange(rng, 6, 22);
          st.rivalEvents = (st.rivalEvents || 0) + 1;
          pushEvent(st, targetS, "RIVAL", aged.id, `Commercial satellite ${aged.designation} lost attitude lock (now derelict)`, "Transponder drifted silent & tumbling; detumble/recovery authorized.");
        } else {
          const nid = st.nextId++;
          const owners = ["COM-AETHER", "KRONOS-OPS", "LUNA-AUTH", "ARES-NET"];
          const owner = owners[nid % owners.length];
          const isRel = nid % 3 === 0;
          st.objects.push({
            id:nid, designation:`RIV-SAT-${String(nid).padStart(4,"0")}`, unid:`UNID-${String(nid).padStart(4,"0")}`,
            kind:"SAT", trueKind:"SAT",
            orbit:{ parent:"Earth", a: isRel ? 42164 : rngRange(rng,6850,7950), e:rngRange(rng,0.0005,0.012), i:rngRange(rng,22,98)*DEG2RAD, lan:rngRange(rng,0,2*Math.PI), argp:rngRange(rng,0,2*Math.PI), m0:rngRange(rng,0,2*Math.PI), epoch:targetS },
            mass:rngRange(rng,600,3600), radiusM:4, spectral:"A-Type (Al-Ti Spacecraft Alloy)",
            assay:{ pt:2, fe:22, h2o:0, ree:12, salvage:260000 }, health:98, owner,
            isRelay:isRel, relayDisc:isRel?16:0, relayRange:isRel?600000:12000, transponder:`RIV-XPDR-${nid}`, alive:true,
            spinPeriodS: 0, isTumbling: false,
          });
          st.rivalEvents = (st.rivalEvents || 0) + 1;
          pushEvent(st, targetS, "RELAY", nid, `${owner} deployed RIV-SAT-${String(nid).padStart(4,"0")} into Earth orbit`, isRel ? "Commercial GEO relay online (16% DSN ops savings)." : "Added to active LEO traffic catalogue.");
        }
      }

      // Rare time-limited Hyperbolic Interstellar Visitor (e > 1.0) roughly every ~120 days (~3/year)!
      if (Math.floor(targetS / (120 * DAY_S)) > Math.floor(startS / (120 * DAY_S)) && st.objects.length < 2550) {
        const rng = makeRng((st.seed ^ Math.floor(targetS) ^ 0xCAFEBABE) >>> 0);
        const nid = st.nextId++;
        st.visitors = (st.visitors || 0) + 1;
        const exc = rngRange(rng, 1.22, 1.58);
        const periAu = rngRange(rng, 0.78, 1.65);
        const aKm = -(periAu * AU_KM) / (exc - 1);
        const nHyp = Math.sqrt(BODIES.Sun.mu / (Math.abs(aKm) ** 3));
        const m0 = -nHyp * (35 * DAY_S);
        const vname = `${st.visitors}I/2026-V${nid % 100}`;
        st.objects.push({
          id:nid, designation:vname, unid:`UNID-${String(nid).padStart(4,"0")}`, kind:"COM", trueKind:"COM",
          orbit:{ parent:"Sun", a:aKm, e:exc, i:rngRange(rng,18,68)*DEG2RAD, lan:rngRange(rng,0,2*Math.PI), argp:rngRange(rng,0,2*Math.PI), m0, epoch:targetS },
          mass:6e12, radiusM:rngRange(rng,250,1800), spectral:"X-Type (High-Albedo Anomalous)",
          assay:{ pt:48, fe:18, h2o:58, ree:190, salvage:1800000 }, health:100, owner:"", isRelay:false, relayDisc:0, relayRange:0, sampleCollected:false, transponder:"", alive:true,
          spinPeriodS: rngRange(rng, 600, 14000), isTumbling: true,
        });
        st.knowledge[nid] = { level:3, sigma:250, alongSigmaKm:250, crossSigmaKm:60, obsCnt:2, cat:true, lastObs:targetS };
        pushEvent(st, targetS, "INTERSTELLAR", nid, `Hyperbolic interstellar visitor detected: ${vname} (e=${exc.toFixed(2)})`, `Inbound perihelion ${periAu.toFixed(2)} AU in ~35 days. Narrow intercept window before escape.`);
        if (!isWarmup) {
          pushDecision(st, "VISITOR", nid,
            `Interstellar Visitor Inbound: ${vname} (e=${exc.toFixed(2)})`,
            `Hyperbolic trajectory passing ${periAu.toFixed(2)} AU in ~35 days before leaving the Solar System forever.`,
            "PLOT INTERCEPT IN TRAJECT", "LOG TO ARCHIVE", { name: vname });
        }
      }

      // Automatic offline economy tick (skipped during Year-0 warmup; protected by offline grace floor!)
      if (!isWarmup) {
        let probes = 0, stations = 0, refineries = 0, relays = 0;
        for (const o of st.objects) {
          if (!o.alive || o.owner !== st.agency.id) continue;
          if (o.kind === "PRB") probes++;
          if (o.kind === "STN") {
            stations++;
            const refCnt = o.modules?.refinery || 0;
            if (refCnt > 0 && o.modules) {
              if ((o.modules.supply == null ? 100 : o.modules.supply) > 10) {
                refineries += refCnt;
                o.modules.supply = Math.max(0, (o.modules.supply == null ? 100 : o.modules.supply) - daysSpan * 2.5 * refCnt);
              }
            }
          }
          if (o.isRelay && !o.inSafeMode) relays++;
        }
        const dailyCost = (st.agency.dailyBurn || 45000) + probes * 15000 + stations * 45000;
        const dailyRef = refineries * 65000;
        const dailyTolls = relays * 22000;
        const burn = Math.round(dailyCost * daysSpan);
        const refInc = Math.round(dailyRef * daysSpan);
        const tollInc = Math.round(dailyTolls * daysSpan);
        const passive = refInc + tollInc;
        let net = passive - burn;
        if (net < 0) {
          if (st.agency.funds <= OFFLINE_GRACE_FLOOR_USD) {
            net = 0;
          } else if ((st.agency.funds + net) < OFFLINE_GRACE_FLOOR_USD) {
            net = OFFLINE_GRACE_FLOOR_USD - st.agency.funds;
          }
        }
        st.agency.funds += net;
        burnTotal += burn;
        passiveTotal += passive;
        st.agency.totalBurnPaid = (st.agency.totalBurnPaid || 0) + burn;
        st.agency.passiveRevenue = (st.agency.passiveRevenue || 0) + passive;
        st.agency.relayTollRev = (st.agency.relayTollRev || 0) + tollInc;
        if (daysSpan >= 1.0) {
          pushEvent(st, targetS, "FINANCE", 0,
            `Offline ledger (${daysSpan.toFixed(1)}d): net ${net >= 0 ? "+" : "-"}$${Math.round(Math.abs(net) / 1000)}k`,
            `Upkeep -$${Math.round(burn / 1000)}k (${probes} probes, ${stations} stns) | Refineries +$${Math.round(refInc / 1000)}k | Relay tolls +$${Math.round(tollInc / 1000)}k.`);
        }
      }
    }

    // 2c. Complete active orbital operations whose timers elapsed!
    const completedOps = isWarmup ? [] : advanceOperations(st, targetS);

    // 2d. Deliver speed-of-light delayed commands whose signals have arrived!
    if (Array.isArray(st.cmdQueue)) {
      for (const cmd of st.cmdQueue) {
        if (cmd.executed || targetS < cmd.deliverAtS) continue;
        cmd.executed = true;
        const msg = executeCommand(st, cmd, cmd.deliverAtS);
        pushEvent(st, cmd.deliverAtS, "SIGNAL", cmd.probeId, `Signal #${cmd.id} delivered after ${cmd.lt < 120 ? cmd.lt.toFixed(1) + "s" : (cmd.lt / 60).toFixed(1) + "m"} light-time`, msg);
      }
      if (st.cmdQueue.length > 40) st.cmdQueue = st.cmdQueue.filter(c => !c.executed).concat(st.cmdQueue.filter(c => c.executed).slice(-12));
    }

    // 3. Complete overdue real-time transfers (aerocapture, propulsive capture, or recoverable safe-mode missed capture)
    for (const tr of st.transfers) {
      if (tr.completed || targetS < tr.arriveS) continue;
      tr.completed = true;
      const prb = getObjectById(st, tr.probeId);
      if (!prb || !prb.alive) continue;
      if (P) {
        const res = P.resolveTransferArrival(st, tr, prb, targetS);
        if (tr.useAerocapture && res.captured) st.aerobrakesDone = (st.aerobrakesDone || 0) + 1;
        if (!res.captured && !res.burnedUp) st.missedCaptures = (st.missedCaptures || 0) + 1;
      } else {
        if (tr.autoCapture && prb.dv >= tr.dv2) prb.dv -= tr.dv2;
        prb.orbit = { parent: tr.destBody, a: BODIES[tr.destBody].r * 3.4, e: 0.04, i: 8*DEG2RAD, lan: 0.2, argp: 0, m0: 0, epoch: tr.arriveS };
        st.arrivals += 1;
      }
    }
    if (st.transfers.length > 32) {
      st.transfers = st.transfers.filter(t => !t.completed).concat(st.transfers.filter(t => t.completed).slice(-16));
    }

    // 4. Recurring Physical Automated Mining Shuttle Loops (delivers ore & volatile ice to station ISRU depots!)
    if (Array.isArray(st.shuttleLoops)) {
      for (const sh of st.shuttleLoops) {
        if (!sh.active || targetS < sh.lastHaulS + sh.intervalS) continue;
        const prb = getObjectById(st, sh.probeId);
        const ast = getObjectById(st, sh.asteroidId);
        const stn = getObjectById(st, sh.stationId);
        if (!prb || !prb.alive || !ast || !ast.alive || !stn || !stn.alive) { sh.active = false; continue; }
        const maxTrips = Math.floor((targetS - sh.lastHaulS) / sh.intervalS);
        if (maxTrips <= 0) continue;
        sh.lastHaulS += maxTrips * sh.intervalS;
        const dvPerTrip = Math.max(80, sh.roundTripDvMs || 180);
        let trips = 0;
        let outOfFuel = false;
        for (let t = 0; t < maxTrips; t++) {
          if ((prb.dv || 0) < dvPerTrip) {
            // Auto-refuel from destination station's ISRU propellant depot if stocked!
            if (stn.modules && (stn.modules.depotKg || 0) >= 200) {
              const xfer = Math.min(stn.modules.depotKg, Math.max(250, (prb.propCapKg || 2400) * 0.35));
              stn.modules.depotKg -= xfer;
              prb.propKg = Math.min(prb.propCapKg || 2400, (prb.propKg || 0) + xfer);
              prb.dv = Math.min(6000, (prb.dv || 0) + xfer * 2.2);
            }
          }
          if ((prb.dv || 0) < dvPerTrip) {
            outOfFuel = true;
            break;
          }
          prb.dv = Math.max(0, (prb.dv || 0) - dvPerTrip);
          trips++;
        }
        if (trips <= 0) {
          sh.active = false;
          pushEvent(st, targetS, "SHUTTLE", prb.id,
            `Shuttle ${prb.designation} halted: low propellant (${Math.round(prb.dv || 0)}/${Math.round(dvPerTrip)} m/s)`,
            `Refuel ${prb.designation} or add ISRU refineries at ${stn.designation} to resume automated hauls.`);
          continue;
        }
        const rem = ast.oreRemKg != null ? ast.oreRemKg : 40000;
        const bon = staffBonuses(st);
        const hauled = Math.min(Math.round(trips * sh.kgPerTrip * bon.shuttleMult), Math.max(0, rem));
        if (hauled <= 0) {
          sh.active = false;
          pushEvent(st, targetS, "SHUTTLE", ast.id,
            `Shuttle ${prb.designation} halted: ${ast.designation} ore vein depleted`,
            `Total delivered to ${stn.designation}: ${Math.round(sh.totalKg).toLocaleString()} kg ($${Math.round(sh.totalRev / 1000)}k).`);
          continue;
        }
        ast.oreRemKg = rem - hauled;
        ast.minedKg = (ast.minedKg || 0) + hauled;
        // Deposit volatile water ice into station ISRU stockpile!
        if (stn.modules) {
          const iceKg = hauled * clamp((ast.assay.h2o || 0) / 100, 0, 0.75);
          stn.modules.iceStockKg = Math.min(120000, (stn.modules.iceStockKg || 0) + iceKg);
          stn.modules.oreStockKg = (stn.modules.oreStockKg || 0) + (hauled - iceKg);
        }
        const refMult = (stn.modules && stn.modules.refinery > 0) ? 1.25 : 1.0;
        const val = Math.round(hauled * (14 + ast.assay.pt * 1.2 + ast.assay.h2o * 1.8) * refMult);
        sh.totalKg += hauled;
        sh.totalRev += val;
        st.agency.funds += val;
        st.agency.oreRevenue = (st.agency.oreRevenue || 0) + val;
        if (ast.oreRemKg <= 0.5) {
          sh.active = false;
          pushEvent(st, targetS, "SHUTTLE", ast.id,
            `Shuttle ${prb.designation} finished mining ${ast.designation} (vein depleted)`,
            `Final haul ${Math.round(hauled).toLocaleString()} kg (+$${Math.round(val / 1000)}k) to ${stn.designation}.`);
        } else if (outOfFuel) {
          sh.active = false;
          pushEvent(st, targetS, "SHUTTLE", prb.id,
            `Shuttle ${prb.designation} paused after ${trips} haul(s): propellant exhausted`,
            `Delivered ${Math.round(hauled).toLocaleString()} kg (+$${Math.round(val / 1000)}k). Refuel at ${stn.designation} to resume.`);
        } else if (trips >= 3) {
          pushEvent(st, targetS, "SHUTTLE", ast.id,
            `Shuttle ${prb.designation}: ${trips} hauls from ${ast.designation} (+$${Math.round(val / 1000)}k)`,
            `Delivered ${Math.round(hauled).toLocaleString()} kg to ${stn.designation} (${Math.round(ast.oreRemKg).toLocaleString()} kg left).`);
        }
      }
    }

    st.nowS = targetS;
    st.lastWallMs = Date.now();
    refreshContracts(st);
    if (!isWarmup) evaluateProgress(st);
    const newEvents = st.events.filter(e => e.seq > prevEventSeq && !e.historical);
    const newDecisions = (st.decisions || []).slice(prevDecCount).filter(d => !d.resolved);
    return {
      elapsedS: span,
      netFunds: st.agency.funds - fundsBefore,
      burn: burnTotal,
      passive: passiveTotal,
      completedOps,
      newEvents,
      newDecisions,
    };
  }

  // Strictly enforces A4: Relays reduce DSN ground-ops & telemetry contract costs, NEVER Earth rocket steel!
  function evalBlueprint(st, bp, targetBody) {
    const P = global.OrbitPhysics;
    const buses = { MicroSat:[180,450000], Explorer:[620,1150000], DeepSpace:[1400,2400000], MiningRig:[2600,3600000], StationCore:[6500,5800000] };
    const props = { Hydrazine:[230,45,180000], Biprop:[320,160,520000], HallIon:[2800,210,1100000], NTR:[850,780,2600000] };
    const insts = { Optical:[65,220000], Radar:[110,340000], MassSpec:[55,280000], Drill:[420,650000], ServiceArm:[180,480000], SampleCap:[130,390000], RelayDish:[190,540000] };
    const lnchs = { Small:[1200,1400000], Medium:[5500,3200000], Heavy:[18000,6800000] };
    const powers = { Solar:[60, 120000, 4200], RTG:[115, 680000, 360], Fission:[460, 1950000, 9500] };
    const b = buses[bp.bus] || buses.DeepSpace;
    const p = props[bp.prop] || props.HallIon;
    const l = lnchs[bp.launcher] || lnchs.Medium;
    const pw = powers[bp.powerSource || "Solar"] || powers.Solar;

    let iMass = 0, iCost = 0;
    for (const k of (bp.instruments || [])) { if (insts[k]) { iMass += insts[k][0]; iCost += insts[k][1]; } }
    const tpsKg = clamp(Number(bp.heatShieldKg) || 0, 0, 1200);
    const radFrac = clamp(Number(bp.radHardening) || 0.25, 0, 0.9);
    const tpsCost = Math.round(tpsKg * 1400);
    const radMass = Math.round(radFrac * 240);
    const radCost = Math.round(radFrac * 850000);

    const dry = b[0] + p[1] + iMass + pw[0] + tpsKg + radMass;
    const wet = dry + Math.max(0, bp.propKg);
    const bon = staffBonuses(st);
    const dv = tsiolkovsky(p[0], wet, dry) * bon.launchDvMult;
    const yard = hasShipyard(st);
    const rocketCost = yard ? Math.round(l[1] * 0.5) : l[1];
    const hardwareCost = b[1] + p[2] + iCost + pw[1] + tpsCost + radCost + rocketCost;

    // Dedicated mission DSN ground-ops & tracking package (varies by target range; relays discount THIS portion!)
    const dsnBase = (targetBody === "Earth" || targetBody === "Moon") ? 450000 : (targetBody === "Mars" || targetBody === "Ceres" ? 1100000 : 1900000);
    const rel = bestRelayDiscount(st, targetBody);
    const dsnSavings = Math.round(dsnBase * (rel.pct / 100));
    const baseCost = hardwareCost + dsnBase;
    const preGrantCost = hardwareCost + (dsnBase - dsnSavings);
    const grantEligible = Boolean(st && (!st.progress || !st.progress.firstLaunchGrantUsed));
    const firstLaunchGrant = grantEligible ? Math.min(FIRST_LAUNCH_GRANT_USD, Math.max(0, preGrantCost - 450000)) : 0;
    const finalCost = preGrantCost - firstLaunchGrant;
    const thrustN = P ? P.effectiveThrustN(bp.prop, bp.powerSource || "Solar", 1.0) : 450;

    return {
      dry, wet, isp: p[0], dv, baseCost, hardwareCost, dsnBase, dsnSavings,
      relayPct: rel.pct, relayProv: rel.provider, firstLaunchGrant, finalCost,
      maxCap: l[0], fits: wet <= l[0], yard, thrustN, power1AuW: pw[2],
      propBonusPct: Math.round((bon.launchDvMult - 1) * 100),
    };
  }

  global.OrbitEngine = {
    VERSION, VERSION_NUM, STARTING_FUNDS_USD, LOCAL_HELIO_REACH_AU, REFINERY_COST_USD, SOLAR_ARRAY_COST_USD, RESUPPLY_COST_USD, FIRST_LAUNCH_GRANT_USD,
    AU_KM, C_KM_S, G0, DAY_S, DEG2RAD, RAD2DEG, SOLAR_EPOCH, BODIES, KINDS, KIND_NAMES,
    vAdd, vSub, vScale, vDot, vCross, vLen, vDist, vNorm, clamp, wrap2Pi, makeRng, rngRange,
    keplerPeriod, periapsis, apoapsis, getOrbitCache, getObjectById, keplerPosInto, computeAllBodyHelio, keplerToState,
    stateToKepler, bodyHelio, objHelio, hohmann, tsiolkovsky, seedState, hydratePhysicsState, migrateState,
    defaultProgress, computeDailyCashflow, evaluateProgress,
    advanceUniverse, pushEvent, visibleName, bestRelayDiscount, refreshContracts,
    evalBlueprint, hasLocalCraft, dispatchFee, dispatchInfo, findSupportingCraft,
    checkVisibility, staffBonuses, hasShipyard, contractFulfilled, queueCommand,
    planOperation, startOperation, advanceOperations, nextOperationEtaS,
    sellScienceQueue, addSolarArray, addRefinery, pushDecision, resolveDecision, getWatchlist,
    computeBreakupFragments, createShuttleLoop, cancelShuttleLoop,
  };
  if (typeof module !== "undefined" && module.exports) module.exports = global.OrbitEngine;
})(typeof window !== "undefined" ? window : globalThis);
