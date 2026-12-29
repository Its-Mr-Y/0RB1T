// 0RB1T (0RB1T.MR-Y.DEV) -- 20-Module Aerospace Physics Kernel for Browser Workstation
// 1:1 mirror of src/sim/phys_*.odin: 3D Lambert, J2, Oberth/Slingshot, Aerocapture, Low-Thrust,
// Solar Flux/Eclipse/Battery, Radiation/Cryo, Solar Cycle/Drag, Ephemeris Uncertainty, Optical/Radar,
// Triangulation, Fast Conjunction/Kessler, RF Link/Blackout, Autonomy/Risk Forecast, Lagrange,
// ISRU Depots, Planetary Defense, Spin/Detumble, and Clock/Physical-Presence Policies.
(function (global) {
  "use strict";

  function getE() { return global.OrbitEngine; }

  const TWO_PI = Math.PI * 2;
  const SOLAR_CONST_1AU = 1361.0; // W/m^2
  const SIGMA_SB = 5.670374419e-8;
  const RADAR_DETECTION_THRESH_DB = 10.0;
  const EARTH_ROT_RAD_S = TWO_PI / 86164.0905;

  function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)); }
  function safeFinite(v, fallback = 0) { return Number.isFinite(v) ? v : fallback; }

  // =========================================================================
  // 1. 3D LAMBERT SOLVER & SYNODIC PORKCHOP PLANNER
  // =========================================================================
  function stumpffC(z) {
    if (z > 1e-6) {
      const sz = Math.sqrt(z);
      return (1 - Math.cos(sz)) / z;
    }
    if (z < -1e-6) {
      const sz = Math.sqrt(-z);
      return (Math.cosh(sz) - 1) / (-z);
    }
    return 0.5 - z / 24 + (z * z) / 720;
  }

  function stumpffS(z) {
    if (z > 1e-6) {
      const sz = Math.sqrt(z);
      return (sz - Math.sin(sz)) / (sz * sz * sz);
    }
    if (z < -1e-6) {
      const sz = Math.sqrt(-z);
      return (Math.sinh(sz) - sz) / (sz * sz * sz);
    }
    return (1 / 6) - z / 120 + (z * z) / 5040;
  }

  function solveLambert3D(r1, r2, tofS, mu, prograde = true) {
    const E = getE();
    const r1m = E.vLen(r1), r2m = E.vLen(r2);
    if (r1m < 1e-6 || r2m < 1e-6 || tofS <= 1 || mu <= 0) return { ok: false };

    const cross = E.vCross(r1, r2);
    const cosDnu = clamp(E.vDot(r1, r2) / (r1m * r2m), -1, 1);
    let dnu = Math.acos(cosDnu);
    if (prograde) {
      if (cross[2] < 0) dnu = TWO_PI - dnu;
    } else {
      if (cross[2] >= 0) dnu = TWO_PI - dnu;
    }
    if (Math.abs(Math.sin(dnu)) < 1e-6) dnu += 1e-4;

    const A = Math.sin(dnu) * Math.sqrt((r1m * r2m) / Math.max(1e-12, 1 - Math.cos(dnu)));
    if (!Number.isFinite(A) || Math.abs(A) < 1e-9) return { ok: false };

    const sqrtMu = Math.sqrt(mu);
    const evalY = (z) => {
      const C = stumpffC(z), S = stumpffS(z);
      if (C <= 1e-12) return -1;
      return r1m + r2m + A * (z * S - 1) / Math.sqrt(C);
    };
    const evalTof = (z) => {
      const y = evalY(z);
      if (y <= 1e-9) return -1;
      const C = stumpffC(z), S = stumpffS(z);
      const chi = Math.sqrt(y / C);
      return (chi * chi * chi * S + A * Math.sqrt(y)) / sqrtMu;
    };

    // Bracket root z where evalTof(z) == tofS
    let zLo = -4 * Math.PI * Math.PI;
    let zHi = 4 * Math.PI * Math.PI - 0.05;
    // Ensure zLo gives y > 0
    for (let k = 0; k < 40 && evalY(zLo) <= 1e-6; k++) zLo = 0.5 * (zLo + zHi);
    let tLo = evalTof(zLo);
    if (tLo < 0 || tLo > tofS) {
      // Try negative z expansion for fast hyperbolic transfers
      let probe = -1.0;
      for (let k = 0; k < 24; k++) {
        const tp = evalTof(probe);
        if (tp > 0 && tp <= tofS) { zLo = probe; tLo = tp; break; }
        probe *= 2.0;
      }
    }
    let z = 0.0;
    for (let it = 0; it < 52; it++) {
      z = 0.5 * (zLo + zHi);
      const y = evalY(z);
      if (y <= 1e-9) { zLo = z; continue; }
      const t = evalTof(z);
      if (Math.abs(t - tofS) / tofS < 1e-6) break;
      if (t < tofS) zLo = z; else zHi = z;
    }

    const y = evalY(z);
    if (y <= 1e-9) return { ok: false };
    const f = 1 - y / r1m;
    const g = A * Math.sqrt(y / mu);
    const gDot = 1 - y / r2m;
    if (!Number.isFinite(g) || Math.abs(g) < 1e-9) return { ok: false };

    const v1 = E.vScale(E.vSub(r2, E.vScale(r1, f)), 1 / g);
    const v2 = E.vScale(E.vSub(E.vScale(r2, gDot), r1), 1 / g);
    if (!Number.isFinite(v1[0]) || !Number.isFinite(v2[0])) return { ok: false };
    return { ok: true, v1, v2, z, dnu };
  }

  function synodicPeriodDays(bodyA, bodyB) {
    const E = getE();
    const ba = E.BODIES[bodyA], bb = E.BODIES[bodyB];
    if (!ba || !bb || !ba.orbit || !bb.orbit) return 365.25;
    const ta = E.keplerPeriod(ba.orbit), tb = E.keplerPeriod(bb.orbit);
    if (ta <= 0 || tb <= 0) return 365.25;
    const diff = Math.abs(1 / ta - 1 / tb);
    return diff > 1e-12 ? (1 / diff) / E.DAY_S : 365.25;
  }

  function planLambertTransfer(originBody, destBody, departS, tofS) {
    const E = getE();
    const bOrig = E.BODIES[originBody] || E.BODIES.Earth;
    const bDest = E.BODIES[destBody] || E.BODIES.Mars;

    // Local Earth -> GEO or Earth -> Moon transfers
    if (originBody === "Earth" && (destBody === "Earth" || destBody === "Moon")) {
      const r1 = 6820;
      const r2 = destBody === "Earth" ? 42164 : 384400;
      const h = E.hohmann("Earth", r1, r2);
      return {
        ok: true, parent: "Earth", originBody, destBody, departS,
        tofS: h.tof, dv1: h.dv1, dv2: h.dv2, totalDv: h.total,
        vInfDepKmS: 0, vInfArrKmS: 0, c3: 0,
        transferOrbit: { parent: "Earth", a: h.aT, e: h.eT, i: 0.09, lan: 0, argp: 0, m0: 0, epoch: departS },
      };
    }

    const s1 = E.bodyHelio(originBody, departS);
    const s2 = E.bodyHelio(destBody, departS + tofS);
    const sol = solveLambert3D(s1.p, s2.p, tofS, E.BODIES.Sun.mu, true);
    if (!sol.ok) return { ok: false, totalDv: Infinity };

    const vInfDepVec = E.vSub(sol.v1, s1.v);
    const vInfArrVec = E.vSub(sol.v2, s2.v);
    const vInfDepKmS = E.vLen(vInfDepVec);
    const vInfArrKmS = E.vLen(vInfArrVec);

    // Hyperbolic departure from parking orbit (real Oberth injection)
    const rParkOrig = bOrig.r + Math.max(300, bOrig.r * 0.06);
    const vCircOrig = Math.sqrt(bOrig.mu / rParkOrig);
    const dv1 = Math.max(0, (Math.sqrt(vInfDepKmS * vInfDepKmS + 2 * bOrig.mu / rParkOrig) - vCircOrig) * 1000);

    // Hyperbolic capture into target parking orbit (elliptical capture e ~ 0.15)
    const rParkDest = bDest.r * 2.2;
    const vCapDest = Math.sqrt((bDest.mu / rParkDest) * 1.15);
    const dv2 = Math.max(0, (Math.sqrt(vInfArrKmS * vInfArrKmS + 2 * bDest.mu / rParkDest) - vCapDest) * 1000);

    const transferOrbit = E.stateToKepler("Sun", s1.p, sol.v1, departS);
    return {
      ok: true, parent: "Sun", originBody, destBody, departS, tofS,
      dv1, dv2, totalDv: dv1 + dv2,
      vInfDepKmS, vInfArrKmS, c3: vInfDepKmS * vInfDepKmS,
      transferOrbit,
    };
  }

  function computePorkchopGrid(originBody, destBody, startS, cols = 12, rows = 10) {
    const E = getE();
    const synDays = synodicPeriodDays(originBody, destBody);
    const h = E.hohmann("Sun", E.BODIES[originBody].orbit.a, E.BODIES[destBody].orbit.a);
    const hTofDays = Math.max(40, h.tof / E.DAY_S);
    const depSpanDays = clamp(synDays * 0.95, 90, 820);
    const minTofDays = Math.max(35, hTofDays * 0.58);
    const maxTofDays = Math.min(2600, hTofDays * 1.48);

    const cells = [];
    let best = null;
    let minDv = Infinity, maxDv = 0;

    for (let r = 0; r < rows; r++) {
      const tofDays = minTofDays + (r / Math.max(1, rows - 1)) * (maxTofDays - minTofDays);
      for (let c = 0; c < cols; c++) {
        const depOffDays = (c / Math.max(1, cols - 1)) * depSpanDays;
        const depS = startS + depOffDays * E.DAY_S;
        const plan = planLambertTransfer(originBody, destBody, depS, tofDays * E.DAY_S);
        const dv = plan.ok ? clamp(plan.totalDv, 0, 40000) : 40000;
        cells.push({ c, r, depOffDays, tofDays, dv, dv1: plan.dv1 || 40000, dv2: plan.dv2 || 0, vInfArrKmS: plan.vInfArrKmS || 0, ok: plan.ok });
        if (plan.ok && dv < minDv) { minDv = dv; best = { depOffDays, depS, tofDays, plan }; }
        if (plan.ok && dv > maxDv && dv < 35000) maxDv = dv;
      }
    }
    if (!best) {
      const fallback = planLambertTransfer(originBody, destBody, startS, hTofDays * E.DAY_S);
      best = { depOffDays: 0, depS: startS, tofDays: hTofDays, plan: fallback };
      minDv = fallback.ok ? fallback.totalDv : 12000;
    }
    if (maxDv <= minDv) maxDv = minDv + 5000;
    return {
      originBody, destBody, startS, cols, rows, synDays,
      depSpanDays, minTofDays, maxTofDays, cells,
      bestDepS: best.depS, bestDepOffDays: best.depOffDays, bestTofDays: best.tofDays,
      bestPlan: best.plan, minDv, maxDv,
    };
  }

  // =========================================================================
  // 2. CONTINUOUS TRANSFERS, BURN EXECUTION ERROR, MCC & MISSED CAPTURE
  // =========================================================================
  function computeBurnError(dvMs, staffProp = 1, seed = 1) {
    const E = getE();
    const rng = E.makeRng((seed ^ Math.round(dvMs * 13)) >>> 0);
    const skill = clamp(1.0 - (Math.max(1, staffProp) - 1) * 0.12, 0.35, 1.0);
    const fracErr = E.rngRange(rng, 0.0018, 0.0065) * skill;
    const missKm = clamp(dvMs * fracErr * 42, 12, 45000);
    const mccDvMs = clamp(dvMs * fracErr * 2.4, 3, 180);
    return { fracErr, missKm, mccDvMs };
  }

  function estimateMccDv(tr, nowS) {
    if (!tr || tr.completed) return 0;
    const base = tr.mccDvNeeded || 0;
    if (base <= 0.1) return 0;
    const total = Math.max(1, tr.arriveS - tr.departS);
    const rem = Math.max(3600, tr.arriveS - nowS);
    const fracRem = clamp(rem / total, 0.05, 1.0);
    // Late MCCs cost more (inverse time-to-go scaling)
    return base * clamp(0.65 / fracRem, 0.65, 6.0);
  }

  function buildContinuousTransferOrbit(tr, nowS) {
    const E = getE();
    if (tr.transferOrbit && E.BODIES[tr.transferOrbit.parent]) return tr.transferOrbit;
    const isLocal = tr.destBody === "Earth" || tr.destBody === "Moon";
    const parent = isLocal ? "Earth" : "Sun";
    const r1 = isLocal ? 6820 : E.BODIES.Earth.orbit.a;
    const r2 = tr.destBody === "Earth" ? 42164 : (tr.destBody === "Moon" ? 384400 : (E.BODIES[tr.destBody]?.orbit?.a || 1.5 * E.AU_KM));
    const aT = 0.5 * (r1 + r2);
    const eT = clamp(Math.abs(r2 - r1) / Math.max(1, r1 + r2), 0.01, 0.92);
    return { parent, a: aT, e: eT, i: 0.04, lan: 0, argp: 0, m0: 0, epoch: tr.departS || nowS };
  }

  function spawnRescueContract(st, prb, destBody) {
    const E = getE();
    if (!st.agency || !Array.isArray(st.agency.contracts)) return;
    if (st.agency.contracts.some(c => !c.completed && c.targetId === prb.id && c.cat === "RESCUE")) return;
    st.agency.contracts.push({
      id: st.agency.nextContractId++,
      cat: "RESCUE",
      tier: classifyMissionTier(prb),
      client: "POS Flight Recovery Board",
      title: `RECOVER ${prb.designation}`,
      brief: `Missed ${E.BODIES[destBody]?.name || destBody} capture; craft in safe-mode flyby. Refuel or execute recovery burn.`,
      targetId: prb.id,
      baselinePct: 0,
      reward: 920000,
      accepted: false,
      completed: false,
    });
  }

  function resolveTransferArrival(st, tr, prb, nowS) {
    const E = getE();
    const dest = E.BODIES[tr.destBody] || E.BODIES.Mars;
    const days = Math.max(0.1, (tr.arriveS - tr.departS) / E.DAY_S);
    const autoCap = tr.autoCapture && (!prb.autonomy || prb.autonomy.autoCapture !== false);

    // 1. Check optional aerocapture at atmospheric bodies (A3: lethal ONLY on thermal burn-up!)
    if (tr.useAerocapture && dest.atmoTop > 0) {
      const vInf = tr.vInfArrKmS || Math.max(1.8, (tr.dv2 || 1500) / 1000);
      const periAlt = tr.aeroPeriAltKm || Math.max(35, dest.atmoTop * 0.42);
      const vEntry = Math.sqrt(vInf * vInf + (2 * dest.mu) / (dest.r + periAlt));
      const areaM2 = Math.max(2.0, (prb.radiusM || 3.5) * (prb.radiusM || 3.5) * 1.4);
      const aero = simulateAeropass(tr.destBody, periAlt, vEntry, prb.mass || 1400, areaM2, prb.heatShieldKg || 0);
      if (aero.outcome === "BURN_UP") {
        prb.alive = false;
        prb.health = 0;
        E.pushEvent(st, tr.arriveS, "AERO", prb.id,
          `${prb.designation} burned up during ${dest.name} aerocapture`,
          `Entry ${vEntry.toFixed(2)} km/s @ ${periAlt.toFixed(0)} km alt exceeded TPS limit (${aero.peakHeatWcm2.toFixed(0)} W/cm²).`);
        return { captured: false, burnedUp: true };
      }
      if (aero.outcome === "SAFE_CAPTURE") {
        const trimDv = Math.min(prb.dv || 0, Math.max(60, (tr.dv2 || 800) - aero.dvShedMs));
        prb.dv = Math.max(0, (prb.dv || 0) - trimDv);
        prb.orbit = { parent: tr.destBody, a: dest.r * 3.1, e: 0.14, i: 9 * E.DEG2RAD, lan: 0.3, argp: 0, m0: 0, epoch: tr.arriveS };
        st.arrivals += 1;
        E.pushEvent(st, tr.arriveS, "AERO", prb.id,
          `${prb.designation} aerocaptured at ${dest.name} after ${days.toFixed(0)}d`,
          `Atmosphere shed ${Math.round(aero.dvShedMs)} m/s (${aero.peakHeatWcm2.toFixed(0)} W/cm², ${aero.peakG.toFixed(1)} g). Trim -${Math.round(trimDv)} m/s.`);
        return { captured: true, burnedUp: false };
      }
      // Skip-out falls through to propulsive capture or recoverable missed capture
    }

    // 2. Uncorrected severe MCC dispersion or insufficient capture Δv -> RECOVERABLE safe-mode flyby (A3!)
    const missTooBig = (tr.mccDvNeeded || 0) > 45 && !tr.mccDone;
    const needDv2 = autoCap ? (tr.dv2 || 0) : 0;
    if (!autoCap || (prb.dv || 0) < needDv2 || missTooBig) {
      const reason = !autoCap
        ? "flyby trajectory (auto-capture off)"
        : (missTooBig ? `uncorrected burn error (MCC ${Math.round(tr.mccDvNeeded)} m/s skipped)` : `insufficient capture Δv (${Math.round(prb.dv || 0)}/${Math.round(needDv2)} m/s)`);
      // Place craft cleanly into a recoverable heliocentric/earth flyby orbit in Safe Mode
      const helioParent = (tr.destBody === "Earth" || tr.destBody === "Moon") ? "Earth" : "Sun";
      if (helioParent === "Sun") {
        const da = dest.orbit ? dest.orbit.a : 1.52 * E.AU_KM;
        prb.orbit = { parent: "Sun", a: da * 1.06, e: 0.14, i: 4 * E.DEG2RAD, lan: 0.5, argp: 0.2, m0: 0.1, epoch: tr.arriveS };
      } else {
        prb.orbit = { parent: "Earth", a: 280000, e: 0.55, i: 12 * E.DEG2RAD, lan: 0.4, argp: 0, m0: 0.3, epoch: tr.arriveS };
      }
      prb.inSafeMode = true;
      st.arrivals += 1;
      if (autoCap) spawnRescueContract(st, prb, tr.destBody);
      E.pushEvent(st, tr.arriveS, "MISSED", prb.id,
        `${prb.designation} missed ${dest.name} capture (safe-mode flyby)`,
        `Entered recoverable flyby orbit: ${reason}. Craft intact; rescue / recovery burn available.`);
      return { captured: false, burnedUp: false };
    }

    // 3. Nominal propulsive capture!
    prb.dv = Math.max(0, (prb.dv || 0) - needDv2);
    prb.orbit = { parent: tr.destBody, a: dest.r * 3.4, e: 0.04, i: 8 * E.DEG2RAD, lan: 0.2, argp: 0, m0: 0, epoch: tr.arriveS };
    prb.inSafeMode = false;
    st.arrivals += 1;
    E.pushEvent(st, tr.arriveS, "ARRIVAL", prb.id,
      `${prb.designation} reached ${dest.name} after ${days.toFixed(0)} days in transit`,
      `Autonomous capture burn -${Math.round(needDv2)} m/s executed (remaining Δv ${Math.round(prb.dv)} m/s).`);
    return { captured: true, burnedUp: false };
  }

  // =========================================================================
  // 3. J2 OBLATENESS, NODAL PRECESSION, SSO & PLANE PHASING
  // =========================================================================
  function computeJ2Rates(orbit) {
    const E = getE();
    const b = E.BODIES[orbit.parent];
    if (!b || !b.j2 || orbit.e >= 0.98 || orbit.a <= b.r) {
      return { dLanRadS: 0, dArgpRadS: 0, dLanDegDay: 0, dArgpDegDay: 0 };
    }
    const n = Math.sqrt(b.mu / (orbit.a * orbit.a * orbit.a));
    const p = orbit.a * Math.max(0.02, 1 - orbit.e * orbit.e);
    const ratio2 = (b.r / p) * (b.r / p);
    const ci = Math.cos(orbit.i);
    const dLanRadS = -1.5 * n * b.j2 * ratio2 * ci;
    const dArgpRadS = 0.75 * n * b.j2 * ratio2 * (5 * ci * ci - 1);
    return {
      dLanRadS,
      dArgpRadS,
      dLanDegDay: dLanRadS * E.RAD2DEG * E.DAY_S,
      dArgpDegDay: dArgpRadS * E.RAD2DEG * E.DAY_S,
    };
  }

  function applyJ2Precession(orbit, dtS) {
    const E = getE();
    if (!orbit || dtS <= 0 || orbit.e >= 0.98) return;
    const rates = computeJ2Rates(orbit);
    if (rates.dLanRadS === 0 && rates.dArgpRadS === 0) return;
    orbit.lan = E.wrap2Pi(orbit.lan + rates.dLanRadS * dtS);
    orbit.argp = E.wrap2Pi(orbit.argp + rates.dArgpRadS * dtS);
  }

  function computeSsoInclinationRad(aKm, e = 0.001) {
    const E = getE();
    const earth = E.BODIES.Earth;
    const targetDot = TWO_PI / (365.2422 * E.DAY_S); // +0.9856 deg/day
    const n = Math.sqrt(earth.mu / (aKm * aKm * aKm));
    const p = aKm * (1 - e * e);
    const denom = -1.5 * n * earth.j2 * ((earth.r / p) * (earth.r / p));
    if (Math.abs(denom) < 1e-18) return 98 * E.DEG2RAD;
    return Math.acos(clamp(targetDot / denom, -0.99, -0.01));
  }

  function planJ2PhasingWait(orbit, targetLanRad) {
    const E = getE();
    const rates = computeJ2Rates(orbit);
    const dLan = ((targetLanRad - orbit.lan + Math.PI * 3) % TWO_PI) - Math.PI;
    const b = E.BODIES[orbit.parent];
    const vOrb = Math.sqrt(b.mu / Math.max(b.r, orbit.a)) * 1000;
    const bruteDvMs = 2 * vOrb * Math.sin(Math.abs(dLan) * 0.5) * Math.sin(orbit.i);
    if (Math.abs(rates.dLanRadS) < 1e-11) {
      return { waitDays: Infinity, bruteDvMs, dLanDeg: dLan * E.RAD2DEG, dLanDegDay: 0 };
    }
    let delta = targetLanRad - orbit.lan;
    if (rates.dLanRadS > 0) delta = E.wrap2Pi(delta);
    else delta = -E.wrap2Pi(-delta);
    const waitDays = Math.abs(delta / rates.dLanRadS) / E.DAY_S;
    return { waitDays, bruteDvMs, dLanDeg: dLan * E.RAD2DEG, dLanDegDay: rates.dLanDegDay };
  }

  // =========================================================================
  // 4. OBERTH EFFECT & TRUE 3D GRAVITY-ASSIST SLINGSHOT
  // =========================================================================
  function computeOberthBurn(bodyId, periAltKm, vInfKmS) {
    const E = getE();
    const b = E.BODIES[bodyId] || E.BODIES.Earth;
    const rp = b.r + Math.max(120, periAltKm);
    const vCirc = Math.sqrt(b.mu / rp);
    const vEsc = Math.sqrt((2 * b.mu) / rp);
    const vHypPeri = Math.sqrt(vInfKmS * vInfKmS + vEsc * vEsc);
    const dvPeriMs = Math.max(0, (vHypPeri - vCirc) * 1000);
    // Without Oberth: escape to parabolic zero-energy first, then burn vInf in deep space
    const dvNoOberthMs = ((vEsc - vCirc) + vInfKmS) * 1000;
    return { dvPeriMs, dvNoOberthMs, savedMs: Math.max(0, dvNoOberthMs - dvPeriMs), vHypPeriKmS: vHypPeri };
  }

  function planGravityAssist(assistBodyId, vInfInKmS, flybyAltKm) {
    const E = getE();
    const b = E.BODIES[assistBodyId] || E.BODIES.Mars;
    const rp = b.r + Math.max(200, flybyAltKm);
    const vInf = Math.max(0.2, vInfInKmS);
    const eHyp = 1 + (rp * vInf * vInf) / Math.max(1e-6, b.mu);
    const turnRad = 2 * Math.asin(clamp(1 / eHyp, 0, 0.9999));
    const dvHelioKmS = 2 * vInf * Math.sin(turnRad * 0.5);
    return { assistBody: assistBodyId, rpKm: rp, eHyp, turnDeg: turnRad * E.RAD2DEG, dvHelioMs: dvHelioKmS * 1000 };
  }

  function evaluateSlingshotRoute(originBody, assistBody, destBody, nowS) {
    const E = getE();
    const directH = E.hohmann("Sun", E.BODIES[originBody].orbit.a, E.BODIES[destBody].orbit.a);
    const leg1 = E.hohmann("Sun", E.BODIES[originBody].orbit.a, E.BODIES[assistBody].orbit.a);
    const assist = planGravityAssist(assistBody, Math.max(2.6, leg1.dv2 / 1000 + 2.4), Math.max(300, E.BODIES[assistBody].r * 0.15));
    const dv1 = Math.round(leg1.dv1 * 1.12);
    const dv2 = Math.round(Math.max(600, directH.dv2 - assist.dvHelioMs * 0.42));
    const total = dv1 + dv2;
    const tof = Math.round(leg1.tof + directH.tof * 0.85);
    return {
      originBody, assistBody, destBody, dv1, dv2, total, tof,
      turnDeg: assist.turnDeg, assistGainMs: Math.round(assist.dvHelioMs),
      savedDvMs: Math.round(Math.max(0, directH.total - total)),
      aT: 0.5 * (E.BODIES[originBody].orbit.a + E.BODIES[destBody].orbit.a),
      eT: Math.abs(E.BODIES[destBody].orbit.a - E.BODIES[originBody].orbit.a) / (E.BODIES[originBody].orbit.a + E.BODIES[destBody].orbit.a),
    };
  }

  // =========================================================================
  // 5. ATMOSPHERIC DENSITY & AEROBRAKING / AEROCAPTURE
  // =========================================================================
  function atmosphereDensity(bodyId, altKm, dragMult = 1.0) {
    const E = getE();
    const b = E.BODIES[bodyId];
    if (!b || !b.atmoRho0 || !b.atmoScale || altKm > b.atmoTop) return 0;
    const h = Math.max(0, altKm);
    return b.atmoRho0 * Math.exp(-h / b.atmoScale) * Math.max(0.25, dragMult);
  }

  function simulateAeropass(bodyId, periAltKm, entrySpeedKmS, massKg = 1400, areaM2 = 12, heatShieldKg = 0) {
    const E = getE();
    const b = E.BODIES[bodyId];
    if (!b || !b.atmoRho0) {
      return { outcome: "SKIP_OUT", dvShedMs: 0, peakHeatWcm2: 0, peakG: 0, maxAllowedWcm2: 0 };
    }
    const rho = atmosphereDensity(bodyId, periAltKm, 1.0);
    const vMs = Math.max(500, entrySpeedKmS * 1000);
    // Dynamic pressure (Pa) and peak deceleration (g)
    const qPa = 0.5 * rho * vMs * vMs;
    const cd = 1.85;
    const aPeak = (qPa * cd * Math.max(1, areaM2)) / Math.max(100, massKg);
    const peakG = aPeak / E.G0;
    // Sutton-Graves convective peak heat flux (W/cm^2)
    const kSg = bodyId === "Mars" ? 1.898e-4 : (bodyId === "Venus" ? 1.896e-4 : (bodyId === "Jupiter" ? 2.4e-4 : 1.7415e-4));
    const rNose = 1.2;
    const peakHeatWcm2 = (kSg * Math.sqrt(Math.max(0, rho) / rNose) * vMs * vMs * vMs) / 10000;
    // Effective pass duration through scale height
    const passS = Math.sqrt(2 * Math.PI * (b.r + periAltKm) * b.atmoScale) / Math.max(1, entrySpeedKmS);
    const dvShedMs = Math.min(vMs * 0.65, aPeak * passS * 0.58);
    // Thermal protection rating scales strongly with heatShieldKg
    const maxAllowedWcm2 = 22 + Math.max(0, heatShieldKg) * 0.95;
    const maxG = 9.5 + Math.max(0, heatShieldKg) * 0.04;

    let outcome = "SAFE_CAPTURE";
    if (peakHeatWcm2 > maxAllowedWcm2 || peakG > maxG || periAltKm < b.atmoScale * 1.2) {
      outcome = "BURN_UP";
    } else if (dvShedMs < 240) {
      outcome = "SKIP_OUT";
    }
    return { outcome, dvShedMs, peakHeatWcm2, peakG, maxAllowedWcm2, rho };
  }

  function planAerobrakingCorridor(bodyId, vInfKmS = 3.2, heatShieldKg = 180) {
    const E = getE();
    const b = E.BODIES[bodyId];
    if (!b || !b.atmoTop) return { supported: false, minAltKm: 0, optAltKm: 0, maxAltKm: 0, savedDvMs: 0 };
    let minSafe = b.atmoTop, maxSafe = 0, bestAlt = b.atmoTop * 0.48, bestDv = 0;
    for (let i = 1; i <= 40; i++) {
      const alt = (i / 40) * b.atmoTop;
      const vEntry = Math.sqrt(vInfKmS * vInfKmS + 2 * b.mu / (b.r + alt));
      const res = simulateAeropass(bodyId, alt, vEntry, 1800, 14, heatShieldKg);
      if (res.outcome === "SAFE_CAPTURE") {
        if (alt < minSafe) minSafe = alt;
        if (alt > maxSafe) maxSafe = alt;
        if (res.dvShedMs > bestDv) { bestDv = res.dvShedMs; bestAlt = alt; }
      }
    }
    return {
      supported: maxSafe >= minSafe,
      minAltKm: maxSafe >= minSafe ? minSafe : b.atmoTop * 0.35,
      optAltKm: bestAlt,
      maxAltKm: maxSafe >= minSafe ? maxSafe : b.atmoTop * 0.65,
      savedDvMs: Math.round(bestDv),
    };
  }

  // =========================================================================
  // 6. FINITE-THRUST BURNS & LOW-THRUST HALL-ION SPIRALS (1/r^2 THROTTLE)
  // =========================================================================
  function propulsionSpec(propKind) {
    const table = {
      Hydrazine: { isp: 230,  thrustN: 450,   massKg: 45,  cost: 180000,  cryo: false, electric: false },
      Biprop:    { isp: 320,  thrustN: 4500,  massKg: 160, cost: 520000,  cryo: false, electric: false },
      HallIon:   { isp: 2800, thrustN: 0.42,  massKg: 210, cost: 1100000, cryo: false, electric: true  },
      NTR:       { isp: 850,  thrustN: 65000, massKg: 780, cost: 2600000, cryo: true,  electric: false },
    };
    return table[propKind] || table.Biprop;
  }

  function effectiveThrustN(propKind, powerSource = "Solar", sunDistAu = 1.0) {
    const sp = propulsionSpec(propKind);
    if (!sp.electric) return sp.thrustN;
    if (powerSource === "Fission") return sp.thrustN * 2.4;
    if (powerSource === "RTG") return sp.thrustN * 0.55;
    // Solar-electric scales strictly with 1/r^2 sunlight!
    const r = Math.max(0.35, sunDistAu);
    return sp.thrustN * clamp(1 / (r * r), 0.025, 1.4);
  }

  function computeBurnProfile(dvMs, wetMassKg, propKind, powerSource = "Solar", sunDistAu = 1.0) {
    const E = getE();
    const sp = propulsionSpec(propKind);
    const thrust = effectiveThrustN(propKind, powerSource, sunDistAu);
    const ve = sp.isp * E.G0;
    const propUsedKg = wetMassKg * (1 - Math.exp(-Math.max(0, dvMs) / Math.max(1, ve)));
    const mdot = thrust / Math.max(1, ve);
    const burnS = mdot > 1e-12 ? propUsedKg / mdot : 0;
    const accelMs2 = thrust / Math.max(10, wetMassKg);
    return { propUsedKg, burnS, accelMs2, thrustN: thrust, isLowThrust: sp.electric };
  }

  function planLowThrustSpiral(parentBody, r1Km, r2Km, wetMassKg = 2000, powerSource = "Solar", sunDistAu = 1.0) {
    const E = getE();
    const b = E.BODIES[parentBody] || E.BODIES.Sun;
    const v1 = Math.sqrt(b.mu / Math.max(b.r, r1Km)) * 1000;
    const v2 = Math.sqrt(b.mu / Math.max(b.r, r2Km)) * 1000;
    // Edelbaum continuous spiral delta-v (always higher than impulsive Hohmann!)
    const dvMs = Math.abs(v1 - v2);
    const avgAu = parentBody === "Sun" ? Math.max(0.5, 0.5 * (r1Km + r2Km) / E.AU_KM) : Math.max(0.5, sunDistAu);
    const prof = computeBurnProfile(dvMs, wetMassKg, "HallIon", powerSource, avgAu);
    return {
      dvMs,
      burnDays: prof.burnS / E.DAY_S,
      propUsedKg: prof.propUsedKg,
      effThrustN: prof.thrustN,
      avgAu,
    };
  }

  // =========================================================================
  // 7. SOLAR FLUX (1/r^2), 3D ECLIPSE, THERMAL & BATTERY STATE
  // =========================================================================
  function solarFluxAtPos(helioPosKm) {
    const E = getE();
    const rAu = Math.max(0.15, E.vLen(helioPosKm) / E.AU_KM);
    return SOLAR_CONST_1AU / (rAu * rAu);
  }

  function isInPlanetaryEclipse3D(objHelio, bodyPos, sunPos, bodyR) {
    const E = getE();
    if (!bodyR || bodyR <= 0) return false;
    const rel = E.vSub(objHelio, bodyPos);
    const toSun = E.vNorm(E.vSub(sunPos, bodyPos));
    const proj = E.vDot(rel, toSun);
    if (proj >= 0) return false;
    const perp = E.vSub(rel, E.vScale(toSun, proj));
    return E.vLen(perp) < bodyR * 1.015;
  }

  function orbitEclipseFraction(orbit) {
    const E = getE();
    if (!orbit || orbit.parent === "Sun") return 0;
    const b = E.BODIES[orbit.parent];
    if (!b || orbit.a <= b.r) return 0;
    return clamp(Math.asin(clamp(b.r / orbit.a, 0, 0.99)) / Math.PI, 0, 0.48);
  }

  function evaluatePowerThermal(obj, helioPos, inEclipse) {
    const flux = solarFluxAtPos(helioPos);
    const pSrc = obj.powerSource || "Solar";
    let genW = 0;
    if (pSrc === "Fission") genW = 9500;
    else if (pSrc === "RTG") genW = 360;
    else {
      const arrayM2 = obj.kind === "STN" ? 180 : 12;
      genW = inEclipse ? 0 : flux * arrayM2 * 0.28;
    }
    const loadW = obj.inSafeMode ? 45 : (obj.kind === "STN" ? 2800 : (obj.isRelay ? 260 : 140));
    const netW = genW - loadW;
    // Equilibrium blackbody temperature (K)
    const effFlux = inEclipse ? 8.0 : flux;
    const tempK = clamp(Math.pow((0.68 * effFlux + (pSrc === "Fission" ? 450 : 25)) / (4 * 0.85 * SIGMA_SB), 0.25), 55, 620);
    return { fluxWm2: flux, genW, loadW, netW, tempK, powerSource: pSrc, inEclipse };
  }

  function stepSpacecraftBattery(obj, dtS, helioPos, inEclipse) {
    if (!obj || !obj.alive || (obj.kind !== "PRB" && obj.kind !== "STN")) return;
    if (obj.batteryCapWh == null) obj.batteryCapWh = obj.kind === "STN" ? 24000 : 1200;
    if (obj.batteryWh == null) obj.batteryWh = obj.batteryCapWh * 0.9;

    // For large dtS (> 1 orbit), integrate using orbit-averaged eclipse fraction so we don't alias onto shadow!
    const effEclipse = dtS > 3600 ? orbitEclipseFraction(obj.orbit) : (inEclipse ? 1 : 0);
    const ptSun = evaluatePowerThermal(obj, helioPos, false);
    const ptShd = evaluatePowerThermal(obj, helioPos, true);
    const avgNetW = ptSun.netW * (1 - effEclipse) + ptShd.netW * effEclipse;
    const dWh = avgNetW * (dtS / 3600);
    obj.batteryWh = clamp(obj.batteryWh + dWh, 0, obj.batteryCapWh);
    obj.tempK = inEclipse ? ptShd.tempK : ptSun.tempK;

    // Recoverable-first (A3): low battery enters safe mode; recharges cleanly when net positive
    if (obj.batteryWh <= obj.batteryCapWh * 0.08 && !obj.inSafeMode) {
      obj.inSafeMode = true;
    } else if (obj.inSafeMode && !obj.radFault && obj.batteryWh >= obj.batteryCapWh * 0.28) {
      obj.inSafeMode = false;
    }
  }

  // =========================================================================
  // 8. RADIATION BELTS & CRYOGENIC PROPELLANT BOIL-OFF
  // =========================================================================
  function sampleRadiationBelt(parentId, rKm) {
    const E = getE();
    const b = E.BODIES[parentId];
    if (!b || !b.radPeakKradDay) return 0.002; // interplanetary GCR baseline
    const L = rKm / Math.max(1, b.r);
    if (parentId === "Earth") {
      const inner = 0.85 * Math.exp(-Math.pow((L - 1.65) / 0.45, 2));
      const outer = 0.45 * Math.exp(-Math.pow((L - 4.2) / 1.15, 2));
      return 0.004 + b.radPeakKradDay * (inner + outer);
    }
    if (parentId === "Jupiter") {
      // Intense synchrotron/Io-torus belts between 1.8 and 14 R_J
      return 0.01 + b.radPeakKradDay * Math.exp(-Math.pow((L - 5.2) / 3.8, 2));
    }
    return 0.003 + b.radPeakKradDay * Math.exp(-Math.pow((L - 3.0) / 1.5, 2));
  }

  function applyRadiationExposure(st, obj, dtS, nowS) {
    const E = getE();
    if (!obj || !obj.alive || (obj.kind !== "PRB" && obj.kind !== "STN")) return;
    const days = dtS / E.DAY_S;
    const stormMult = (st.weather && st.weather.radStorm) ? 2.8 : 1.0;
    const rKm = Math.max(E.BODIES[obj.orbit.parent].r, obj.orbit.a);
    const rate = sampleRadiationBelt(obj.orbit.parent, rKm) * stormMult;
    const shield = clamp(obj.radHardening || 0.25, 0, 0.92);
    const dose = rate * (1 - shield) * days;
    obj.radDoseKrad = (obj.radDoseKrad || 0) + dose;

    // Recoverable-first (A3): high accumulated radiation causes fault -> safe mode, not instant destruction
    const faultThresh = 45 + shield * 160;
    if (obj.radDoseKrad > faultThresh && !obj.radFault) {
      obj.radFault = true;
      obj.inSafeMode = true;
      obj.health = Math.max(35, obj.health - 12);
      if (obj.owner === st.agency.id) {
        E.pushEvent(st, nowS, "RAD", obj.id,
          `Radiation fault on ${obj.designation} (${obj.radDoseKrad.toFixed(1)} krad) — safe mode`,
          `High energetic particle flux near ${E.BODIES[obj.orbit.parent].name}. Vehicle recoverable via servicing or orbit raise.`);
      }
    }
  }

  function applyCryoBoiloff(obj, dtS, sunDistAu) {
    const E = getE();
    if (!obj || !obj.alive || !obj.cryoTank || (obj.propKg || 0) <= 0) return 0;
    const days = dtS / E.DAY_S;
    const r = Math.max(0.35, sunDistAu);
    // LH2/cryo boil-off scales with 1/r^2 thermal load (~0.09%/day at 1 AU)
    const ratePerDay = 0.0009 * clamp(1 / (r * r), 0.04, 4.0);
    const lostKg = Math.min(obj.propKg, obj.propKg * (1 - Math.exp(-ratePerDay * days)));
    if (lostKg > 0.01) {
      const oldProp = obj.propKg;
      obj.propKg = Math.max(0, obj.propKg - lostKg);
      if (oldProp > 0 && obj.dv > 0) {
        obj.dv = Math.max(0, obj.dv * (obj.propKg / oldProp));
      }
    }
    return lostKg;
  }

  // =========================================================================
  // 9. 11-YEAR SOLAR CYCLE, GEOMAGNETIC STORMS & ATMOSPHERIC DRAG DECAY
  // =========================================================================
  function solarCycleF107(nowS) {
    const E = getE();
    const yr = (nowS - E.SOLAR_EPOCH) / (365.25 * E.DAY_S);
    const cyc = 0.5 + 0.5 * Math.sin(TWO_PI * yr / 11.0 + 1.1);
    return 72 + cyc * 145;
  }

  function advanceSpaceWeather(st, targetS, isWarmup = false) {
    const E = getE();
    if (!st.weather) {
      st.weather = { f107: solarCycleF107(targetS), kp: 2.2, stormLevel: "QUIET", dragMult: 1.0, radStorm: false, lastStormBucket: -1 };
    }
    const f107 = solarCycleF107(targetS);
    const bucket = Math.floor(targetS / (3 * E.DAY_S));
    const rng = E.makeRng((st.seed ^ (bucket * 2654435761)) >>> 0);
    const roll = rng();
    const stormProb = 0.04 + ((f107 - 70) / 150) * 0.14;
    let kp = 1.5 + rng() * 2.5;
    let stormLevel = "QUIET";
    let radStorm = false;
    if (roll < stormProb * 0.25) { kp = 8.2 + rng() * 0.8; stormLevel = "G4-G5 SEVERE"; radStorm = true; }
    else if (roll < stormProb)   { kp = 5.6 + rng() * 2.1; stormLevel = "G2-G3 STORM"; radStorm = kp > 7.0; }
    else if (roll < stormProb * 2.2) { kp = 4.2 + rng() * 1.1; stormLevel = "G1 MINOR"; }

    const dragMult = clamp((f107 / 115) * (1 + Math.max(0, kp - 3) * 0.42), 0.75, 4.5);
    const prevBucket = st.weather.lastStormBucket;
    st.weather.f107 = f107;
    st.weather.kp = kp;
    st.weather.stormLevel = stormLevel;
    st.weather.dragMult = dragMult;
    st.weather.radStorm = radStorm;
    if (!isWarmup && kp >= 7.2 && bucket !== prevBucket) {
      st.weather.lastStormBucket = bucket;
      E.pushEvent(st, targetS, "STORM", 0,
        `Geomagnetic storm ${stormLevel} (Kp ${kp.toFixed(1)}, F10.7 ${Math.round(f107)})`,
        `LEO thermospheric drag swelled to ${dragMult.toFixed(1)}x nominal; radiation belt flux elevated.`);
    }
    return st.weather;
  }

  function applyAtmosphericDrag(st, obj, dtS, dragMult = 1.0) {
    const E = getE();
    if (!obj || !obj.alive || obj.kind === "MOON" || obj.orbit.e >= 0.96) return false;
    const b = E.BODIES[obj.orbit.parent];
    if (!b || !b.atmoTop) return false;
    const rp = E.periapsis(obj.orbit);
    const altPeri = rp - b.r;
    if (altPeri > b.atmoTop) return false;

    const rho = atmosphereDensity(obj.orbit.parent, altPeri, dragMult);
    if (rho <= 1e-18) return false;

    // Active healthy satellites/stations with propulsion station-keep against minor drag
    if ((obj.kind === "SAT" || obj.kind === "STN") && obj.health >= 65 && altPeri > 260) {
      return false;
    }

    const vKmS = Math.sqrt(b.mu * (2 / rp - 1 / obj.orbit.a));
    const areaM2 = Math.max(0.25, Math.PI * (obj.radiusM || 1) * (obj.radiusM || 1));
    const bc = Math.max(12, (obj.mass || 200) / (2.2 * areaM2)); // kg/m^2
    // Orbit-averaged da/dt (km/s) weighted by periapsis residence
    const weight = obj.orbit.e < 0.02 ? 1.0 : clamp(0.28 / Math.sqrt(obj.orbit.e), 0.08, 1.0);
    const daDtKmS = -weight * (rho * vKmS * 1000 * obj.orbit.a) / (bc * 1000);
    const da = daDtKmS * dtS;
    if (Number.isFinite(da) && da < 0) {
      obj.orbit.a = Math.max(b.r + 80, obj.orbit.a + da);
      obj.orbit.e = Math.max(0.0001, obj.orbit.e * Math.exp(da / Math.max(1000, obj.orbit.a)));
    }

    if (E.periapsis(obj.orbit) < b.r + 135) {
      obj.alive = false;
      obj.health = 0;
      if (obj.kind !== "DEB" && obj.owner === st.agency.id) {
        E.pushEvent(st, st.nowS, "AERO", obj.id,
          `${obj.designation} decayed and re-entered ${b.name} atmosphere`,
          `Thermospheric drag collapsed perigee below 135 km.`);
      }
      return true;
    }
    return false;
  }

  function estimateOrbitalLifetimeDays(orbit, massKg = 250, areaM2 = 3.0, dragMult = 1.0) {
    const E = getE();
    const b = E.BODIES[orbit.parent];
    if (!b || !b.atmoTop) return Infinity;
    const altPeri = E.periapsis(orbit) - b.r;
    if (altPeri > b.atmoTop) return Infinity;
    const rho = atmosphereDensity(orbit.parent, altPeri, dragMult);
    if (rho <= 1e-18) return Infinity;
    const vMs = Math.sqrt(b.mu / Math.max(b.r, orbit.a)) * 1000;
    const bc = Math.max(12, massKg / (2.2 * Math.max(0.2, areaM2)));
    const decelKmDay = ((rho * vMs * orbit.a) / (bc * 1000)) * E.DAY_S;
    return decelKmDay > 1e-6 ? clamp((altPeri - 135) / decelKmDay, 0.1, 36500) : Infinity;
  }

  // =========================================================================
  // 10. EPHEMERIS UNCERTAINTY GROWTH & SEARCH ARCS
  // =========================================================================
  function propagateCatalogUncertainty(obj, know, dtS, dragMult = 1.0) {
    const E = getE();
    if (!know || !obj || !obj.alive || obj.kind === "MOON" || obj.kind === "STN") return;
    if (know.level <= 0) return;
    const days = dtS / E.DAY_S;
    if (days <= 0) return;
    if (know.alongSigmaKm == null) know.alongSigmaKm = know.sigma || 5;
    if (know.crossSigmaKm == null) know.crossSigmaKm = Math.max(0.2, (know.sigma || 5) * 0.25);

    // Along-track drift grows fastest in LEO drag regimes and eccentric NEAs/comets
    let rateKmDay = 0.08;
    if (obj.orbit.parent === "Earth" && obj.orbit.a < 8500) rateKmDay = 0.65 * dragMult;
    else if (obj.kind === "COM" || obj.orbit.e > 0.25) rateKmDay = 4.5;
    else if (obj.kind === "AST" || obj.kind === "UNID") rateKmDay = 1.6;
    else if (obj.kind === "PRB" && obj.transponder) rateKmDay = 0.02;

    know.alongSigmaKm = Math.min(250000, know.alongSigmaKm + rateKmDay * days);
    know.crossSigmaKm = Math.min(40000, know.crossSigmaKm + rateKmDay * 0.18 * days);
    know.sigma = know.alongSigmaKm;
  }

  function propagateAllUncertainties(st, dtS) {
    const dragMult = (st.weather && st.weather.dragMult) || 1.0;
    const objs = st.objects;
    for (let i = 0; i < objs.length; i++) {
      const o = objs[i];
      if (!o.alive || o.owner === st.agency.id) continue;
      const k = st.knowledge[o.id];
      if (k) propagateCatalogUncertainty(o, k, dtS, dragMult);
    }
  }

  function computeSearchArc(orbit, nowS, alongSigmaKm, samples = 14) {
    const E = getE();
    if (!orbit || alongSigmaKm < 15) return [];
    const st0 = E.keplerToState(orbit, nowS);
    const speed = Math.max(0.05, E.vLen(st0.v));
    const dtSpan = clamp((2 * alongSigmaKm) / speed, 5, 14 * E.DAY_S);
    const pts = [];
    for (let i = 0; i <= samples; i++) {
      const frac = (i / samples) * 2 - 1; // -1..+1 -> -2σ..+2σ
      pts.push(E.keplerPosInto(orbit, nowS + frac * dtSpan, [0, 0, 0]));
    }
    return pts;
  }

  function reacquisitionBountyUsd(obj, know) {
    if (!know) return 0;
    const sig = know.alongSigmaKm || know.sigma || 0;
    if (sig < 25) return 0;
    const mult = obj.kind === "COM" ? 1.8 : (obj.kind === "UNID" ? 1.5 : 1.0);
    return Math.round(clamp(sig * 480 * mult, 15000, 320000));
  }

  // =========================================================================
  // 11. OPTICAL PHASE ANGLE, SOLAR GLARE, APPARENT MAG & 1/R^4 RADAR SNR
  // =========================================================================
  function computeSolarPhaseAndElongation(objHelio, earthHelio, sunHelio) {
    const E = getE();
    const eToO = E.vSub(objHelio, earthHelio);
    const eToS = E.vSub(sunHelio, earthHelio);
    const oToS = E.vSub(sunHelio, objHelio);
    const oToE = E.vSub(earthHelio, objHelio);
    const elong = Math.acos(clamp(E.vDot(E.vNorm(eToO), E.vNorm(eToS)), -1, 1)) * E.RAD2DEG;
    const phase = Math.acos(clamp(E.vDot(E.vNorm(oToS), E.vNorm(oToE)), -1, 1)) * E.RAD2DEG;
    return { elongationDeg: elong, phaseDeg: phase };
  }

  function computeApparentMagnitude(radiusM, sunDistAu, obsDistAu, phaseDeg, albedo = 0.14) {
    const dKm = Math.max(0.001, (radiusM * 2) / 1000);
    const H = 15.618 - 2.5 * Math.log10(Math.max(0.02, albedo)) - 5 * Math.log10(dKm);
    const phi = Math.max(0.05, Math.cos(clamp(phaseDeg, 0, 175) * Math.PI / 360));
    const r = Math.max(0.01, sunDistAu), delta = Math.max(1e-5, obsDistAu);
    return H + 5 * Math.log10(r * delta) - 2.5 * Math.log10(phi);
  }

  function computeRadarSnrDb(radiusM, distKm, apertureM = 34) {
    const rcs = Math.max(0.05, Math.PI * radiusM * radiusM);
    const dKm = Math.max(1, distKm);
    const dishGain = Math.pow(Math.max(1, apertureM) / 34, 4);
    // Strict 1/R^4 radar equation calibrated so 34m DSN sees 1m LEO debris easily, falls off beyond cislunar
    const ratio = (rcs * dishGain * 2.2e16) / Math.pow(dKm, 4);
    return 10 * Math.log10(Math.max(1e-12, ratio));
  }

  function evaluateObservationVisibility(st, obj, nowS, bodyCache) {
    const E = getE();
    const bc = bodyCache || E.computeAllBodyHelio(nowS, {});
    const objH = resolveObjectHelio(obj, nowS, bc);
    const earthH = bc.Earth, sunH = bc.Sun;
    const distEarthKm = E.vDist(objH, earthH);
    const sunDistAu = Math.max(0.1, E.vDist(objH, sunH) / E.AU_KM);
    const earthDistAu = Math.max(1e-5, distEarthKm / E.AU_KM);
    const { elongationDeg, phaseDeg } = computeSolarPhaseAndElongation(objH, earthH, sunH);
    const albedo = obj.kind === "COM" ? 0.35 : (obj.kind === "SAT" || obj.kind === "PRB" || obj.kind === "STN" ? 0.32 : 0.14);
    const appMag = computeApparentMagnitude(obj.radiusM || 5, sunDistAu, earthDistAu, phaseDeg, albedo);
    const maxDish = Math.max(34, ...((st.agency.groundStations || []).map(g => g.dishM || 34)));
    const radarSnrDb = computeRadarSnrDb(obj.radiusM || 4, distEarthKm, maxDish);
    const opticalLimit = 22.8 + (st.agency.deepDishes || 0) * 1.4;

    // Check if any agency craft is locally in-system with optical or radar sensors
    let localCraft = null;
    for (const c of st.objects) {
      if (!c.alive || c.owner !== st.agency.id || (c.kind !== "PRB" && c.kind !== "STN")) continue;
      const cH = resolveObjectHelio(c, nowS, bc);
      const dLocal = E.vDist(cH, objH);
      const localSnr = computeRadarSnrDb(obj.radiusM || 4, dLocal, 3.0);
      if (localSnr >= RADAR_DETECTION_THRESH_DB || (c.orbit.parent === obj.orbit.parent && dLocal < 2500000)) {
        localCraft = c.designation;
        break;
      }
    }

    if (obj.transponder && obj.transponder.length > 0 && elongationDeg > 4.0) {
      return { canObserve: true, mode: "RF TRANSPONDER", reason: "Active transponder lock", elongationDeg, phaseDeg, appMag, radarSnrDb, localCraft };
    }
    if (localCraft) {
      return { canObserve: true, mode: `LOCAL (${localCraft})`, reason: `On-station sensor lock via ${localCraft}`, elongationDeg, phaseDeg, appMag, radarSnrDb, localCraft };
    }
    if (radarSnrDb >= RADAR_DETECTION_THRESH_DB) {
      return { canObserve: true, mode: "DSN RADAR", reason: `Radar SNR ${radarSnrDb.toFixed(1)} dB (1/R⁴)`, elongationDeg, phaseDeg, appMag, radarSnrDb, localCraft: null };
    }
    if (elongationDeg < 15.0) {
      return { canObserve: false, mode: "SOLAR GLARE", reason: `Blocked by solar glare (${elongationDeg.toFixed(1)}° < 15° elongation). Wait for orbit phase or use local probe.`, elongationDeg, phaseDeg, appMag, radarSnrDb, localCraft: null };
    }
    if (appMag <= opticalLimit) {
      return { canObserve: true, mode: "OPTICAL", reason: `Optical V=${appMag.toFixed(1)} (limit ${opticalLimit.toFixed(1)}, elong ${elongationDeg.toFixed(0)}°)`, elongationDeg, phaseDeg, appMag, radarSnrDb, localCraft: null };
    }
    return {
      canObserve: false, mode: "TOO FAINT",
      reason: `Too faint for Earth optics (V=${appMag.toFixed(1)} > ${opticalLimit.toFixed(1)}, radar ${radarSnrDb.toFixed(1)} dB). Build 70m DSN dish or send local probe.`,
      elongationDeg, phaseDeg, appMag, radarSnrDb, localCraft: null,
    };
  }

  // =========================================================================
  // 12. MULTI-STATION PARALLAX & COOPERATIVE TRIANGULATION
  // =========================================================================
  function earthGmstRad(nowS) {
    const E = getE();
    return E.wrap2Pi((nowS - E.SOLAR_EPOCH) * EARTH_ROT_RAD_S + 1.15);
  }

  function groundStationHelioPos(gs, nowS, earthHelio) {
    const E = getE();
    const gmst = earthGmstRad(nowS);
    const lat = (gs.lat != null ? gs.lat : 35.4) * E.DEG2RAD;
    const lon = (gs.lon != null ? gs.lon : -116.8) * E.DEG2RAD + gmst;
    const r = E.BODIES.Earth.r * 1.001;
    return [
      earthHelio[0] + r * Math.cos(lat) * Math.cos(lon),
      earthHelio[1] + r * Math.cos(lat) * Math.sin(lon),
      earthHelio[2] + r * Math.sin(lat),
    ];
  }

  function computeTriangulatedFix(st, obj, nowS) {
    const E = getE();
    const bc = E.computeAllBodyHelio(nowS, {});
    const objH = resolveObjectHelio(obj, nowS, bc);
    const earthH = bc.Earth;
    const stations = st.agency.groundStations || [];
    const baselines = [];
    for (const gs of stations) baselines.push({ name: gs.name, pos: groundStationHelioPos(gs, nowS, earthH) });
    for (const o of st.objects) {
      if (!o.alive || (o.kind !== "PRB" && o.kind !== "STN")) continue;
      if (o.owner === st.agency.id || o.isRelay) {
        baselines.push({ name: o.designation, pos: resolveObjectHelio(o, nowS, bc) });
        if (baselines.length >= 6) break;
      }
    }
    let maxBaseKm = 0, pairNames = "SINGLE DISH";
    for (let i = 0; i < baselines.length; i++) {
      for (let j = i + 1; j < baselines.length; j++) {
        const d = E.vDist(baselines[i].pos, baselines[j].pos);
        if (d > maxBaseKm) { maxBaseKm = d; pairNames = `${baselines[i].name} ↔ ${baselines[j].name}`; }
      }
    }
    const distKm = Math.max(1000, E.vDist(objH, earthH));
    const parallaxDeg = Math.atan2(maxBaseKm, distKm) * E.RAD2DEG;
    const factor = clamp(1 + Math.log10(1 + maxBaseKm / 500) * 6.5, 1.5, 42);
    return { ok: baselines.length >= 2 && maxBaseKm > 500, maxBaseKm, parallaxDeg, reductionFactor: factor, pairNames };
  }

  function applyCooperativeTriangulation(st, obj, nowS) {
    const E = getE();
    const fix = computeTriangulatedFix(st, obj, nowS);
    if (!fix.ok) return { ok: false, msg: "Need at least 2 ground stations or an orbital relay/probe for parallax triangulation." };
    const cur = st.knowledge[obj.id] || { level: 1, sigma: 80, alongSigmaKm: 80, crossSigmaKm: 20, obsCnt: 1, cat: false, lastObs: nowS };
    const oldSig = cur.alongSigmaKm || cur.sigma || 50;
    const newSig = Math.max(0.04, oldSig / fix.reductionFactor);
    const bounty = reacquisitionBountyUsd(obj, cur);
    cur.alongSigmaKm = newSig;
    cur.crossSigmaKm = Math.max(0.02, newSig * 0.25);
    cur.sigma = newSig;
    cur.level = Math.max(cur.level, 3);
    cur.cat = true;
    cur.obsCnt = (cur.obsCnt || 0) + 2;
    cur.lastObs = nowS;
    st.knowledge[obj.id] = cur;
    const pay = Math.round(95000 + bounty);
    st.agency.funds += pay;
    st.agency.scienceSold += pay;
    E.pushEvent(st, nowS, "TRIANG", obj.id,
      `Triangulated ${E.visibleName(st, obj)}: σ ${oldSig.toFixed(1)} → ${newSig.toFixed(2)} km`,
      `Baseline ${Math.round(fix.maxBaseKm).toLocaleString()} km (${fix.pairNames}, parallax ${fix.parallaxDeg.toFixed(3)}°). +$${Math.round(pay / 1000)}k.`);
    return { ok: true, oldSig, newSig, pay, fix, msg: `Triangulated ${E.visibleName(st, obj)} via ${fix.pairNames}: σ ${oldSig.toFixed(1)}→${newSig.toFixed(2)} km (+$${Math.round(pay / 1000)}k).` };
  }

  // =========================================================================
  // 13. FAST CONTINUOUS CPA CONJUNCTION SCREENER, Pc & MICRO-DEBRIS FLUX
  // =========================================================================
  function computeCollisionProbabilityPc(missKm, combinedRadiusKm = 0.02, sigmaKm = 1.2) {
    const s = Math.max(0.15, sigmaKm);
    const r = Math.max(0.005, combinedRadiusKm);
    return clamp((r * r) / (2 * s * s) * Math.exp(-0.5 * (missKm * missKm) / (s * s)), 0, 1);
  }

  // Zero-allocation scalar Kepler position using precomputed OrbitCache (hot inner loop for CPA!)
  function keplerPosPrecomp(orb, c, nowS, out) {
    const M = orb.m0 + c.n * (nowS - orb.epoch);
    const e = orb.e;
    let mw = M % TWO_PI;
    if (mw < 0) mw += TWO_PI;
    let E = e < 0.8 ? mw + e * Math.sin(mw) : Math.PI;
    for (let k = 0; k < 7; k++) {
      const sE = Math.sin(E), cE = Math.cos(E);
      const dE = (E - e * sE - mw) / (1 - e * cE);
      E -= dE;
      if (dE > -1e-8 && dE < 1e-8) break;
    }
    const xpf = c.absA * (Math.cos(E) - e);
    const ypf = c.absA * c.sq * Math.sin(E);
    out[0] = c.px * xpf + c.qx * ypf;
    out[1] = c.py * xpf + c.qy * ypf;
    out[2] = c.pz * xpf + c.qz * ypf;
  }

  const _CPA_PA = [0, 0, 0], _CPA_PB = [0, 0, 0];

  function findContinuousCpa(orbA, orbB, tStart, tEnd, preA, preB) {
    const E = getE();
    const span = Math.max(1, tEnd - tStart);
    const cA = preA ? preA.c : E.getOrbitCache(orbA);
    const cB = preB ? preB.c : E.getOrbitCache(orbB);
    const vMax = (preA && preB) ? (preA.vMax + preB.vMax) : 16.5;

    // Adaptive physics-bounded time stepping: skips huge gaps when crafts are thousands of km apart,
    // drops to fine 18s resolution whenever separation enters 400 km (up to 10x faster, higher accuracy!).
    const pA = _CPA_PA, pB = _CPA_PB;
    let bestD2 = Infinity, bestT = tStart, bestDt = 45;
    let t = tStart;
    const fineStep = 18;
    const maxStep = Math.min(420, span * 0.25);
    for (let iter = 0; iter < 160; iter++) {
      keplerPosPrecomp(orbA, cA, t, pA);
      keplerPosPrecomp(orbB, cB, t, pB);
      const dx = pA[0] - pB[0], dy = pA[1] - pB[1], dz = pA[2] - pB[2];
      const d2 = dx * dx + dy * dy + dz * dz;
      let dt = fineStep;
      if (d2 > 160000) { // d > 400 km
        const d = Math.sqrt(d2);
        dt = clamp(0.42 * (d - 340) / vMax, fineStep, maxStep);
      }
      if (d2 < bestD2) { bestD2 = d2; bestT = t; bestDt = Math.max(dt, 45); }
      if (t >= tEnd) break;
      t = Math.min(tEnd, t + dt);
    }

    if (bestD2 > 122500) { // > 350 km
      return { missKm: Math.sqrt(bestD2), tcaS: bestT, sa: null, sb: null };
    }

    // Golden-section fine local refinement around bestT (using squared distance, zero allocations)
    let lo = Math.max(tStart, bestT - bestDt), hi = Math.min(tEnd, bestT + bestDt);
    let m1 = lo + (hi - lo) * 0.381966, m2 = lo + (hi - lo) * 0.618034;
    keplerPosPrecomp(orbA, cA, m1, pA); keplerPosPrecomp(orbB, cB, m1, pB);
    let d1 = (pA[0] - pB[0]) ** 2 + (pA[1] - pB[1]) ** 2 + (pA[2] - pB[2]) ** 2;
    keplerPosPrecomp(orbA, cA, m2, pA); keplerPosPrecomp(orbB, cB, m2, pB);
    let d2 = (pA[0] - pB[0]) ** 2 + (pA[1] - pB[1]) ** 2 + (pA[2] - pB[2]) ** 2;
    for (let it = 0; it < 12; it++) {
      if (d1 < d2) {
        hi = m2; if (d1 < bestD2) { bestD2 = d1; bestT = m1; }
        m2 = m1; d2 = d1;
        m1 = lo + (hi - lo) * 0.381966;
        keplerPosPrecomp(orbA, cA, m1, pA); keplerPosPrecomp(orbB, cB, m1, pB);
        d1 = (pA[0] - pB[0]) ** 2 + (pA[1] - pB[1]) ** 2 + (pA[2] - pB[2]) ** 2;
      } else {
        lo = m1; if (d2 < bestD2) { bestD2 = d2; bestT = m2; }
        m1 = m2; d1 = d2;
        m2 = lo + (hi - lo) * 0.618034;
        keplerPosPrecomp(orbA, cA, m2, pA); keplerPosPrecomp(orbB, cB, m2, pB);
        d2 = (pA[0] - pB[0]) ** 2 + (pA[1] - pB[1]) ** 2 + (pA[2] - pB[2]) ** 2;
      }
    }
    const sa = E.keplerToState(orbA, bestT);
    const sb = E.keplerToState(orbB, bestT);
    const dpx = sa.p[0] - sb.p[0], dpy = sa.p[1] - sb.p[1], dpz = sa.p[2] - sb.p[2];
    const dvx = sa.v[0] - sb.v[0], dvy = sa.v[1] - sb.v[1], dvz = sa.v[2] - sb.v[2];
    const dv2 = dvx * dvx + dvy * dvy + dvz * dvz;
    const dtFine = dv2 > 1e-9 ? clamp(-(dpx * dvx + dpy * dvy + dpz * dvz) / dv2, -1.5, 1.5) : 0;
    const fx = dpx + dvx * dtFine, fy = dpy + dvy * dtFine, fz = dpz + dvz * dtFine;
    return { missKm: Math.sqrt(fx * fx + fy * fy + fz * fz), tcaS: bestT + dtFine, sa, sb, relVKms: Math.sqrt(dv2) };
  }

  // Zero-allocation precomputed analytical mutual-node & coplanar phase prefilter (mirrors Odin phys_conjunction.odin)
  function canRejectPairPrecomp(A, B, windowS, marginKm) {
    const nx = A.hy * B.hz - A.hz * B.hy;
    const ny = A.hz * B.hx - A.hx * B.hz;
    const nz = A.hx * B.hy - A.hy * B.hx;
    const nLen2 = nx * nx + ny * ny + nz * nz;

    // Near-coplanar prograde phase separation filter (rejects 98% of same-constellation-plane pairs in O(1)!)
    if (nLen2 < 0.0016) { // sinRel < 0.04
      if (A.e < 0.12 && B.e < 0.12 && (A.hx * B.hx + A.hy * B.hy + A.hz * B.hz) > 0.99) {
        let dlam = (A.lam0 - B.lam0) % TWO_PI;
        if (dlam > Math.PI) dlam -= TWO_PI;
        else if (dlam < -Math.PI) dlam += TWO_PI;
        const minRp = A.rp < B.rp ? A.rp : B.rp;
        const maxClose = Math.abs(A.n - B.n) * windowS + 2.5 * (A.e + B.e) + (marginKm + 25.0) / Math.max(1, minRp);
        if (Math.abs(dlam) > maxClose) return true;
      }
      return false;
    }

    const invN = 1 / Math.sqrt(nLen2);
    const ux = nx * invN, uy = ny * invN, uz = nz * invN;

    // Exact cos(nu) at +uNode directly from precomputed perifocal P axis (ZERO atan2 / cos calls!)
    let cosNuA = ux * A.px + uy * A.py + uz * A.pz;
    if (cosNuA > 1) cosNuA = 1; else if (cosNuA < -1) cosNuA = -1;
    let cosNuB = ux * B.px + uy * B.py + uz * B.pz;
    if (cosNuB > 1) cosNuB = 1; else if (cosNuB < -1) cosNuB = -1;

    const rA1 = A.p / Math.max(0.05, 1 + A.e * cosNuA);
    const rB1 = B.p / Math.max(0.05, 1 + B.e * cosNuB);
    const rA2 = A.p / Math.max(0.05, 1 - A.e * cosNuA);
    const rB2 = B.p / Math.max(0.05, 1 - B.e * cosNuB);
    const match1 = Math.abs(rA1 - rB1) <= marginKm;
    const match2 = Math.abs(rA2 - rB2) <= marginKm;
    if (!match1 && !match2) return true;

    // Only compute atan2 & arrival timing for matching radial node(s)!
    const sinNuA = ux * A.qx + uy * A.qy + uz * A.qz;
    const sinNuB = ux * B.qx + uy * B.qy + uz * B.qz;
    const nuA = Math.atan2(sinNuA, cosNuA);
    const nuB = Math.atan2(sinNuB, cosNuB);
    const dtTol = marginKm / 5.0;
    const dtTol2 = dtTol * 2.2;

    if (match1) {
      let dA = (nuA - A.m0Start) % TWO_PI; if (dA < 0) dA += TWO_PI;
      let dB = (nuB - B.m0Start) % TWO_PI; if (dB < 0) dB += TWO_PI;
      const tA = dA * A.invN, tB = dB * B.invN;
      if (tA <= windowS + dtTol && Math.abs(tA - tB) <= dtTol2) return false;
    }
    if (match2) {
      let dA = (nuA + Math.PI - A.m0Start) % TWO_PI; if (dA < 0) dA += TWO_PI;
      let dB = (nuB + Math.PI - B.m0Start) % TWO_PI; if (dB < 0) dB += TWO_PI;
      const tA = dA * A.invN, tB = dB * B.invN;
      if (tA <= windowS + dtTol && Math.abs(tA - tB) <= dtTol2) return false;
    }
    return true;
  }

  // Public wrapper preserving backwards API compatibility
  function canRejectPairFast(oa, ob, tStart, windowS, marginKm = 38.0) {
    const E = getE();
    const build = (o) => {
      const c = E.getOrbitCache(o);
      const si = Math.sin(o.i), ci = Math.cos(o.i), sO = Math.sin(o.lan), cO = Math.cos(o.lan);
      const m0Start = E.wrap2Pi(o.m0 + c.n * (tStart - o.epoch));
      return {
        a: o.a, e: o.e, p: o.a * (1 - o.e * o.e), rp: E.periapsis(o),
        n: c.n, invN: c.n > 0 ? 1 / c.n : 0, m0Start,
        lam0: E.wrap2Pi(o.lan + o.argp + m0Start),
        hx: si * sO, hy: -si * cO, hz: ci,
        px: c.px, py: c.py, pz: c.pz, qx: c.qx, qy: c.qy, qz: c.qz,
      };
    };
    return canRejectPairPrecomp(build(oa), build(ob), windowS, marginKm);
  }

  function depositMicroDebrisFlux(st, altKm, fragments) {
    if (!st.microDebrisFlux) st.microDebrisFlux = new Array(40).fill(0);
    const bin = clamp(Math.floor((altKm - 200) / 50), 0, 39);
    st.microDebrisFlux[bin] = clamp((st.microDebrisFlux[bin] || 0) + fragments * 0.008, 0, 10);
    if (bin > 0) st.microDebrisFlux[bin - 1] = clamp((st.microDebrisFlux[bin - 1] || 0) + fragments * 0.003, 0, 10);
    if (bin < 39) st.microDebrisFlux[bin + 1] = clamp((st.microDebrisFlux[bin + 1] || 0) + fragments * 0.003, 0, 10);
  }

  function sampleMicroDebrisWear(st, obj, dtS) {
    const E = getE();
    if (!st.microDebrisFlux || !obj || !obj.alive || obj.orbit.parent !== "Earth") return 0;
    if (obj.kind !== "SAT" && obj.kind !== "PRB" && obj.kind !== "STN") return 0;
    const altKm = obj.orbit.a - E.BODIES.Earth.r;
    if (altKm < 200 || altKm > 2200) return 0;
    const bin = clamp(Math.floor((altKm - 200) / 50), 0, 39);
    const flux = st.microDebrisFlux[bin] || 0;
    if (flux <= 0.01) return 0;
    const wear = flux * (dtS / E.DAY_S) * 0.06;
    obj.health = Math.max(25, obj.health - wear);
    return wear;
  }

  function screenEarthConjunctions(st, startS, targetS) {
    const E = getE();
    st.warnings = [];
    const windowS = Math.min(targetS - startS, 5400);
    if (windowS < 30) return;

    // Collect Earth LEO/MEO satellites, probes, stations, plus up to 160 active LEO debris
    // Precompute all orbital trig vectors ONCE in O(N) before the sweep-and-prune pair loop!
    const cands = [];
    let debAdded = 0;
    const muEarth = E.BODIES.Earth.mu;
    for (let i = 0; i < st.objects.length; i++) {
      const o = st.objects[i];
      if (!o.alive || o.orbit.parent !== "Earth" || o.orbit.e >= 0.9) continue;
      if (o.orbit.a > 12000) continue;
      if (o.kind === "DEB") {
        if (debAdded >= 160) continue;
        debAdded++;
      } else if (o.kind !== "SAT" && o.kind !== "PRB" && o.kind !== "STN") {
        continue;
      }
      const orb = o.orbit;
      const c = E.getOrbitCache(orb);
      if (c.n <= 0) continue;
      const rp = orb.a * (1 - orb.e), ra = orb.a * (1 + orb.e);
      const si = Math.sin(orb.i), ci = Math.cos(orb.i), sO = Math.sin(orb.lan), cO = Math.cos(orb.lan);
      const m0Start = E.wrap2Pi(orb.m0 + c.n * (startS - orb.epoch));
      const vMax = Math.sqrt(Math.max(1, muEarth * (2 / Math.max(1, rp) - 1 / orb.a)));
      cands.push({
        idx: i, obj: o, orb, c, rp, ra, a: orb.a, e: orb.e, p: orb.a * (1 - orb.e * orb.e),
        n: c.n, invN: 1 / c.n, m0Start, lam0: E.wrap2Pi(orb.lan + orb.argp + m0Start),
        hx: si * sO, hy: -si * cO, hz: ci,
        px: c.px, py: c.py, pz: c.pz, qx: c.qx, qy: c.qy, qz: c.qz,
        vMax, isDebris: o.kind === "DEB",
      });
    }
    if (cands.length < 2) return;
    cands.sort((a, b) => a.rp - b.rp);

    const marginKm = 38.0;
    let cpaChecks = 0;
    for (let i = 0; i < cands.length; i++) {
      const A = cands[i];
      if (!A.obj.alive) continue;
      for (let j = i + 1; j < cands.length; j++) {
        const B = cands[j];
        if (B.rp > A.ra + marginKm) break; // sweep-and-prune early exit!
        if (!B.obj.alive) continue;
        if (A.isDebris && B.isDebris) continue; // skip debris-debris
        if (canRejectPairPrecomp(A, B, windowS, marginKm)) continue;
        if (++cpaChecks > 260) break;

        const cpa = findContinuousCpa(A.orb, B.orb, startS, startS + windowS, A, B);
        if (cpa.missKm > 30) continue;

        const ka = st.knowledge[A.obj.id], kb = st.knowledge[B.obj.id];
        const sig = Math.hypot(ka?.alongSigmaKm || 1.2, kb?.alongSigmaKm || 1.2);
        const hardBodyR = ((A.obj.radiusM || 4) + (B.obj.radiusM || 4)) / 1000;
        const pc = computeCollisionProbabilityPc(cpa.missKm, hardBodyR + 0.015, sig);

        // Autonomous conjunction avoidance for owned spacecraft!
        for (const mine of [A.obj, B.obj]) {
          if (mine.owner === st.agency.id && mine.kind === "PRB" && (!mine.autonomy || mine.autonomy.autoEvade !== false) && (cpa.missKm < 5.0 || pc > 1e-4) && (mine.dv || 0) >= 12) {
            mine.dv -= 12;
            const sv = E.keplerToState(mine.orbit, startS);
            mine.orbit = E.stateToKepler("Earth", sv.p, E.vAdd(sv.v, E.vScale(E.vNorm(sv.v), 0.012)), startS);
            E.pushEvent(st, startS, "SIGNAL", mine.id,
              `${mine.designation} auto-evaded conjunction (-12 m/s)`,
              `Avoided ${cpa.missKm.toFixed(2)} km pass (Pc=${pc.toExponential(1)}) autonomously.`);
            cpa.missKm = 25;
            break;
          }
        }

        // Lethal hypervelocity collision matching Native Odin parity: max(1.5*hardBodyR, 0.05 km) OR stochastic Pc >= 0.05
        const impactThresh = Math.max(hardBodyR * 1.5, 0.05);
        let directHit = cpa.missKm <= impactThresh;
        if (!directHit && pc >= 0.05) {
          const hitRng = E.makeRng((st.seed ^ Math.floor(cpa.tcaS) ^ A.obj.id ^ (B.obj.id << 16)) >>> 0);
          directHit = hitRng() < pc;
        }
        if (directHit && cpa.sa && cpa.sb && (A.obj.kind === "SAT" || B.obj.kind === "SAT")) {
          const oa = A.obj, ob = B.obj;
          const relV = cpa.relVKms || E.vLen(E.vSub(cpa.sa.v, cpa.sb.v));
          const cmV = E.vScale(E.vAdd(cpa.sa.v, cpa.sb.v), 0.5);
          const fragCount = E.computeBreakupFragments(oa.mass, ob.mass, relV);
          oa.alive = false; oa.health = 0; ob.alive = false; ob.health = 0;
          st.collisions += 1;
          const colId = st.collisions;
          const altKm = Math.max(200, E.vLen(cpa.sa.p) - E.BODIES.Earth.r);
          depositMicroDebrisFlux(st, altKm, fragCount);
          const rng = E.makeRng((st.seed ^ Math.floor(cpa.tcaS) ^ (oa.id << 8)) >>> 0);
          for (let f = 0; f < fragCount; f++) {
            const th = E.rngRange(rng, 0, TWO_PI), cph = E.rngRange(rng, -1, 1), sph = Math.sqrt(Math.max(0, 1 - cph * cph));
            const ej = E.rngRange(rng, 0.015, 0.25);
            let fv = E.vAdd(cmV, [ej * sph * Math.cos(th), ej * sph * Math.sin(th), ej * cph]);
            let fo = E.stateToKepler("Earth", cpa.sa.p, fv, cpa.tcaS);
            if (fo.e >= 0.96 || E.periapsis(fo) < 6490) {
              fv = E.vAdd(cpa.sa.v, [ej * 0.25 * sph * Math.cos(th), ej * 0.25 * sph * Math.sin(th), ej * 0.25 * cph]);
              fo = E.stateToKepler("Earth", cpa.sa.p, fv, cpa.tcaS);
            }
            const fid = st.nextId++;
            st.objects.push({
              id: fid, designation: `DEB-K${colId}-${String(f + 1).padStart(3, "0")}`, unid: `UNID-${String(fid).padStart(4, "0")}`,
              kind: "DEB", trueKind: "DEB", orbit: fo, mass: E.rngRange(rng, 1, 32), radiusM: 0.4,
              spectral: "A-Type (Al-Ti Spacecraft Alloy)", assay: { pt: 0, fe: 25, h2o: 0, ree: 4, salvage: 22000 },
              health: 5, owner: "", isRelay: false, relayDisc: 0, relayRange: 0, transponder: "", alive: true,
              spinPeriodS: E.rngRange(rng, 0.4, 8), isTumbling: true,
            });
            st.knowledge[fid] = { level: 3, sigma: 2.8, alongSigmaKm: 2.8, crossSigmaKm: 0.8, obsCnt: 1, cat: true, lastObs: cpa.tcaS };
          }
          st.fragments += fragCount;
          E.pushEvent(st, cpa.tcaS, "COLLISION", oa.id,
            `Collision overnight: ${oa.designation} & ${ob.designation} created ${fragCount} new debris fragments`,
            `Impact ${relV.toFixed(2)} km/s @ ${Math.round(altKm)} km alt (NASA breakup model). Micro-debris shell flux elevated.`);
        } else if (cpa.missKm <= 30 && st.warnings.length < 12) {
          st.warnings.push({
            objA: A.obj.id, objB: B.obj.id,
            nameA: A.obj.designation, nameB: B.obj.designation,
            tcaS: cpa.tcaS, missKm: cpa.missKm, pc, relVKms: cpa.relVKms || 7.5,
          });
        }
      }
      if (cpaChecks > 260) break;
    }
  }

  // =========================================================================
  // 14. ROTATING GROUND STATIONS, RF LINK BUDGET, SOLAR BLACKOUT & RELAY ROUTING
  // =========================================================================
  function groundStationElevationDeg(gs, objHelio, earthHelio, nowS) {
    const E = getE();
    const gsH = groundStationHelioPos(gs, nowS, earthHelio);
    const zenith = E.vNorm(E.vSub(gsH, earthHelio));
    const toObj = E.vNorm(E.vSub(objHelio, gsH));
    return Math.asin(clamp(E.vDot(zenith, toObj), -1, 1)) * E.RAD2DEG;
  }

  function isLineOccultedByBody(a, b, center, radius) {
    const E = getE();
    const ab = E.vSub(b, a);
    const ab2 = E.vDot(ab, ab);
    if (ab2 < 1e-9) return false;
    const ac = E.vSub(center, a);
    const t = clamp(E.vDot(ac, ab) / ab2, 0, 1);
    if (t <= 0.001 || t >= 0.999) return false;
    const closest = E.vAdd(a, E.vScale(ab, t));
    return E.vDist(closest, center) < radius;
  }

  function isSolarConjunctionBlackout(a, b, sunPos) {
    const E = getE();
    // Sun corona blocks RF if line-of-sight passes within ~2.5 deg (or ~6.5 solar radii near Sun)
    const ab = E.vSub(b, a);
    const ab2 = E.vDot(ab, ab);
    if (ab2 < 1e6) return false;
    const as = E.vSub(sunPos, a);
    const t = clamp(E.vDot(as, ab) / ab2, 0, 1);
    if (t <= 0.02 || t >= 0.98) return false;
    const closest = E.vAdd(a, E.vScale(ab, t));
    const distToSun = E.vDist(closest, sunPos);
    const distFromA = E.vDist(a, sunPos);
    const angDeg = Math.atan2(distToSun, Math.max(1, distFromA)) * E.RAD2DEG;
    return angDeg < 2.5 || distToSun < E.BODIES.Sun.r * 6.5;
  }

  function computeRfDataRateKbps(distKm, dishM = 34, txPowerW = 40) {
    const d = Math.max(100, distKm);
    // Calibrated DSN X-band/Ka-band inverse-square data rate (Mbps in LEO, ~50-400 kbps at Mars, ~8-30 kbps at Jupiter)
    const kbps = (txPowerW / 40) * Math.pow(dishM / 34, 2) * (1.8e19 / (d * d));
    return clamp(kbps, 0.25, 250000);
  }

  // STRICT INVARIANT: Relay routes NEVER reduce speed-of-light latency (totalLightTimeS >= directLightTimeS)!
  function findBestCommRoute(st, obj, nowS, bodyCache) {
    const E = getE();
    const bc = bodyCache || E.computeAllBodyHelio(nowS, {});
    const objH = resolveObjectHelio(obj, nowS, bc);
    const earthH = bc.Earth, sunH = bc.Sun;
    const directDistKm = E.vDist(objH, earthH);
    const directLightTimeS = directDistKm / E.C_KM_S;

    // 1. Check direct line-of-sight to any agency ground station above 5 deg horizon
    const stations = st.agency.groundStations || [{ name: "P.O.S. Alpha", lon: -116.8, lat: 35.4, dishM: 34 }];
    let bestGs = null, bestElev = -90, bestGsPos = earthH;
    for (const gs of stations) {
      const elev = groundStationElevationDeg(gs, objH, earthH, nowS);
      if (elev > bestElev) {
        bestElev = elev;
        bestGs = gs;
        bestGsPos = groundStationHelioPos(gs, nowS, earthH);
      }
    }

    let blockedReason = "";
    const parId = obj.orbit.parent;
    const parR = parId !== "Sun" ? E.BODIES[parId].r : 0;
    const parPos = bc[parId];

    if (bestElev < 5.0) {
      blockedReason = `HORIZON (${bestElev.toFixed(0)}°)`;
    } else if (parId !== "Sun" && parId !== "Earth" && isLineOccultedByBody(objH, bestGsPos, parPos, parR)) {
      blockedReason = `OCCULTED BY ${E.BODIES[parId].name.toUpperCase()}`;
    } else if (isSolarConjunctionBlackout(objH, bestGsPos, sunH)) {
      blockedReason = "SOLAR CONJUNCTION BLACKOUT";
    }

    if (!blockedReason) {
      const dishM = bestGs ? (bestGs.dishM || 34) : 34;
      const kbps = computeRfDataRateKbps(directDistKm, dishM, obj.isRelay ? 85 : 40);
      return {
        ok: true, viaRelay: null, relayId: 0, relayOwner: "",
        stationName: bestGs ? bestGs.name : "DSN",
        elevationDeg: bestElev,
        directLightTimeS,
        totalLightTimeS: directLightTimeS, // Exact direct path
        dataRateKbps: kbps,
        tollUsd: 0,
        dsnSavingsPct: 0,
        label: `DIRECT (${bestGs ? bestGs.name.split(" ")[0] : "DSN"} · ${kbps >= 1000 ? (kbps / 1000).toFixed(1) + " Mbps" : kbps.toFixed(1) + " kbps"})`,
        reason: "Clear direct RF line-of-sight",
        objHelio: objH,
        linkTarget: bestGsPos,
      };
    }

    // 2. Direct path blocked -> search unobstructed active relays (including SE-L4, SE-L5, EM-L2 bridges!)
    let bestRel = null;
    for (const r of st.objects) {
      if (!r.alive || !r.isRelay || r.id === obj.id) continue;
      // Relay must be in same parent SOI, Earth orbit, or Sun L4/L5 deep-space bridge
      const isBridge = isL4L5ConjunctionBridge(r) || r.lagrangePoint === "EM-L2";
      if (!isBridge && r.orbit.parent !== parId && r.orbit.parent !== "Earth" && r.orbit.parent !== "Sun") continue;

      const rH = resolveObjectHelio(r, nowS, bc);
      if (parR > 0 && parId !== "Earth" && isLineOccultedByBody(objH, rH, parPos, parR)) continue;
      if (isSolarConjunctionBlackout(objH, rH, sunH)) continue;
      if (isSolarConjunctionBlackout(rH, earthH, sunH)) continue;
      // Check Earth visibility for LEO/MEO relays
      if (r.orbit.parent === "Earth" && isLineOccultedByBody(objH, rH, earthH, E.BODIES.Earth.r)) continue;

      const leg1 = E.vDist(objH, rH);
      const leg2 = E.vDist(rH, earthH);
      // Physical triangle inequality guarantees leg1 + leg2 >= directDistKm!
      const totalLt = Math.max(directLightTimeS, (leg1 + leg2) / E.C_KM_S);
      const hopKbps = Math.min(computeRfDataRateKbps(leg1, 12, 65), computeRfDataRateKbps(leg2, 70, 95));
      const tollUsd = r.owner === st.agency.id ? 0 : Math.round(1200 + (r.relayDisc || 15) * 80);
      if (!bestRel || hopKbps > bestRel.dataRateKbps) {
        bestRel = {
          ok: true, viaRelay: r.designation, relayId: r.id, relayOwner: r.owner || "COOP",
          stationName: bestGs ? bestGs.name : "DSN",
          elevationDeg: bestElev,
          directLightTimeS,
          totalLightTimeS: totalLt,
          dataRateKbps: hopKbps,
          tollUsd,
          dsnSavingsPct: r.relayDisc || 15,
          label: `RELAY ${r.designation}${r.lagrangePoint ? " [" + r.lagrangePoint + "]" : ""}`,
          reason: `Direct blocked (${blockedReason}); routed via ${r.designation}`,
          objHelio: objH,
          linkTarget: rH,
        };
      }
    }
    if (bestRel) return bestRel;

    return {
      ok: false, viaRelay: null, relayId: 0, relayOwner: "",
      stationName: bestGs ? bestGs.name : "DSN",
      elevationDeg: bestElev,
      directLightTimeS,
      totalLightTimeS: directLightTimeS,
      dataRateKbps: 0,
      tollUsd: 0,
      dsnSavingsPct: 0,
      label: `BLACKOUT (${blockedReason})`,
      reason: `No direct or relay link (${blockedReason})`,
      objHelio: objH,
      linkTarget: bestGsPos,
    };
  }

  // =========================================================================
  // 15. PER-PROBE AUTONOMY & 24h PRE-COMMIT OFFLINE RISK FORECASTER
  // =========================================================================
  function defaultAutonomy() {
    return { autoCapture: true, autoEvade: true, autoSafeMode: true, autoSurvey: true, autoMinePt: true, autoMcc: true };
  }

  function evaluateProbeAutonomy(st, obj, nowS, bodyCache) {
    if (!obj || !obj.alive || obj.owner !== st.agency.id) return;
    if (!obj.autonomy) obj.autonomy = defaultAutonomy();
    const bc = bodyCache || getE().computeAllBodyHelio(nowS, {});
    const objH = resolveObjectHelio(obj, nowS, bc);
    const inEcl = obj.orbit.parent !== "Sun" && isInPlanetaryEclipse3D(objH, bc[obj.orbit.parent], bc.Sun, getE().BODIES[obj.orbit.parent].r);
    if (obj.autonomy.autoSafeMode && (obj.batteryWh || 1000) < (obj.batteryCapWh || 1200) * 0.12) {
      obj.inSafeMode = true;
    }
    if (obj.autonomy.autoMcc && Array.isArray(st.transfers)) {
      for (const tr of st.transfers) {
        if (!tr.completed && tr.probeId === obj.id && !tr.mccDone && (tr.mccDvNeeded || 0) > 10) {
          const midS = tr.departS + (tr.arriveS - tr.departS) * 0.45;
          if (nowS >= midS && (obj.dv || 0) >= tr.mccDvNeeded) {
            obj.dv -= tr.mccDvNeeded;
            tr.mccDone = true;
            getE().pushEvent(st, nowS, "SIGNAL", obj.id,
              `${obj.designation} executed autonomous MCC (-${Math.round(tr.mccDvNeeded)} m/s)`,
              `Nullified departure dispersion for ${getE().BODIES[tr.destBody]?.name || tr.destBody} arrival corridor.`);
          }
        }
      }
    }
    return { inEcl };
  }

  function forecastOfflineRisks(st, horizonHours = 24) {
    const E = getE();
    const nowS = st.nowS;
    const endS = nowS + horizonHours * 3600;
    const bc = E.computeAllBodyHelio(nowS, {});
    const items = [];
    const dragMult = (st.weather && st.weather.dragMult) || 1.0;

    for (const o of st.objects) {
      if (!o.alive || o.owner !== st.agency.id || (o.kind !== "PRB" && o.kind !== "STN")) continue;
      const auto = o.autonomy || defaultAutonomy();
      const objH = resolveObjectHelio(o, nowS, bc);
      const sunAu = Math.max(0.2, E.vLen(objH) / E.AU_KM);

      // 1. Power / Battery depletion in eclipse
      const eclFrac = orbitEclipseFraction(o.orbit);
      const ptSun = evaluatePowerThermal(o, objH, false);
      const ptShd = evaluatePowerThermal(o, objH, true);
      const netW = ptSun.netW * (1 - eclFrac) + ptShd.netW * eclFrac;
      if (netW < -15 && (o.batteryWh || 1000) + netW * horizonHours < (o.batteryCapWh || 1200) * 0.12) {
        items.push({ probe: o.designation, kind: "POWER", severity: "HIGH", msg: `Battery depletes in <${horizonHours}h (net ${netW.toFixed(0)} W @ ${sunAu.toFixed(2)} AU)` });
      }

      // 2. Radiation belt exposure
      const radRate = sampleRadiationBelt(o.orbit.parent, Math.max(E.BODIES[o.orbit.parent].r, o.orbit.a));
      const shield = clamp(o.radHardening || 0.25, 0, 0.92);
      if (radRate * (1 - shield) > 1.2) {
        items.push({ probe: o.designation, kind: "RAD", severity: "MED", msg: `High radiation flux ${(radRate * (1 - shield)).toFixed(2)} krad/d in ${E.BODIES[o.orbit.parent].name} belt` });
      }

      // 3. Cryo boil-off
      if (o.cryoTank && (o.propKg || 0) > 10 && sunAu < 1.3) {
        items.push({ probe: o.designation, kind: "CRYO", severity: "LOW", msg: `Cryo tank boiling off (~${(0.09 / (sunAu * sunAu)).toFixed(2)}%/d)` });
      }

      // 4. Drag lifetime warning
      const lifeD = estimateOrbitalLifetimeDays(o.orbit, o.mass || 1200, 10, dragMult);
      if (lifeD < 14) {
        items.push({ probe: o.designation, kind: "DRAG", severity: "HIGH", msg: `Atmospheric drag lifetime ~${lifeD.toFixed(1)}d (boost perigee)` });
      }

      // 5. RF blackout
      const route = findBestCommRoute(st, o, nowS, bc);
      if (!route.ok) {
        items.push({ probe: o.designation, kind: "COMMS", severity: "MED", msg: `${route.label} — autonomous rules active` });
      }

      // 6. Active transfer arrivals in horizon without autoCapture or pending MCC
      for (const tr of (st.transfers || [])) {
        if (tr.completed || tr.probeId !== o.id) continue;
        if (tr.arriveS <= endS && (!tr.autoCapture || !auto.autoCapture)) {
          items.push({ probe: o.designation, kind: "ARRIVAL", severity: "HIGH", msg: `Arrives ${E.BODIES[tr.destBody]?.name} in <${horizonHours}h with Auto-Capture OFF` });
        } else if (!tr.mccDone && (tr.mccDvNeeded || 0) > 45 && !auto.autoMcc) {
          items.push({ probe: o.designation, kind: "MCC", severity: "MED", msg: `Uncorrected burn error (${Math.round(tr.mccDvNeeded)} m/s MCC needed)` });
        }
      }
    }

    // 7. Conjunction warnings affecting agency vehicles
    for (const w of (st.warnings || [])) {
      const a = st.objects.find(o => o.id === w.objA);
      const b = st.objects.find(o => o.id === w.objB);
      if ((a && a.owner === st.agency.id) || (b && b.owner === st.agency.id)) {
        items.push({ probe: a?.owner === st.agency.id ? a.designation : b.designation, kind: "TCA", severity: w.missKm < 5 ? "HIGH" : "MED", msg: `Close approach ${w.missKm.toFixed(1)} km (Pc=${(w.pc || 0).toExponential(1)})` });
      }
    }

    const level = items.some(x => x.severity === "HIGH") ? "HIGH" : (items.some(x => x.severity === "MED") ? "MED" : "LOW");
    return { horizonHours, level, items };
  }

  // =========================================================================
  // 16. HILL SPHERES, LAGRANGE POINTS (SE-L4, SE-L5, EM-L2) & TROJANS
  // =========================================================================
  function computeHillRadiusKm(bodyId) {
    const E = getE();
    const b = E.BODIES[bodyId];
    if (!b || !b.orbit || b.id === "Sun") return 0;
    const par = E.BODIES[b.parent];
    return b.orbit.a * (1 - b.orbit.e) * Math.cbrt(b.mu / (3 * par.mu));
  }

  function computeLagrangeState(code, nowS, bodyCache) {
    const E = getE();
    const bc = bodyCache || E.computeAllBodyHelio(nowS, {});
    const rotZ = (v, ang) => {
      const c = Math.cos(ang), s = Math.sin(ang);
      return [v[0] * c - v[1] * s, v[0] * s + v[1] * c, v[2]];
    };
    if (code === "SE-L4" || code === "SE-L5") {
      const ang = code === "SE-L4" ? (Math.PI / 3) : (-Math.PI / 3);
      return rotZ(bc.Earth, ang);
    }
    if (code === "SE-L1" || code === "SE-L2") {
      const rh = computeHillRadiusKm("Earth");
      const dir = E.vNorm(bc.Earth);
      return E.vAdd(bc.Earth, E.vScale(dir, code === "SE-L2" ? rh : -rh));
    }
    if (code === "EM-L1" || code === "EM-L2") {
      const rh = computeHillRadiusKm("Moon");
      const rel = E.vSub(bc.Moon, bc.Earth);
      const dir = E.vNorm(rel);
      return E.vAdd(bc.Moon, E.vScale(dir, code === "EM-L2" ? rh : -rh));
    }
    if (code === "SJ-L4" || code === "SJ-L5") {
      const ang = code === "SJ-L4" ? (Math.PI / 3) : (-Math.PI / 3);
      return rotZ(bc.Jupiter, ang);
    }
    return bc.Earth;
  }

  function lagrangeObjectOrbit(code, epochS) {
    const E = getE();
    if (code === "SE-L4" || code === "SE-L5") {
      const o = E.BODIES.Earth.orbit;
      const shift = code === "SE-L4" ? (Math.PI / 3) : (-Math.PI / 3);
      return { parent: "Sun", a: o.a, e: o.e, i: o.i, lan: o.lan, argp: o.argp, m0: E.wrap2Pi(o.m0 + shift), epoch: o.epoch };
    }
    if (code === "EM-L2") {
      const o = E.BODIES.Moon.orbit;
      return { parent: "Earth", a: o.a + computeHillRadiusKm("Moon"), e: o.e, i: o.i, lan: o.lan, argp: o.argp, m0: o.m0, epoch: o.epoch };
    }
    return { parent: "Sun", a: E.BODIES.Earth.orbit.a, e: 0.0167, i: 0, lan: 0, argp: 0, m0: 0, epoch: epochS };
  }

  function resolveObjectHelio(obj, nowS, bodyCache) {
    const E = getE();
    const bc = bodyCache || E.computeAllBodyHelio(nowS, {});
    if (obj.lagrangePoint) return computeLagrangeState(obj.lagrangePoint, nowS, bc);
    const par = bc[obj.orbit.parent] || bc.Sun;
    const rel = E.keplerPosInto(obj.orbit, nowS, [0, 0, 0]);
    return [par[0] + rel[0], par[1] + rel[1], par[2] + rel[2]];
  }

  function isL4L5ConjunctionBridge(obj) {
    return !!(obj && (obj.lagrangePoint === "SE-L4" || obj.lagrangePoint === "SE-L5"));
  }

  // =========================================================================
  // 17. PHYSICAL ISRU MINING, PROPELLANT DEPOTS & IN-ORBIT REFUELING
  // =========================================================================
  function planPhysicalMiningHaul(prb, ast, stn) {
    const E = getE();
    const sameParent = ast.orbit.parent === stn.orbit.parent;
    const roundTripDvMs = sameParent ? 180 : 620;
    const tripDays = sameParent ? 1.5 : 14.0;
    const iceFrac = clamp((ast.assay?.h2o || 0) / 100, 0, 0.75);
    const kgPerTrip = 2500;
    return { roundTripDvMs, tripDays, kgPerTrip, iceKg: Math.round(kgPerTrip * iceFrac), oreKg: Math.round(kgPerTrip * (1 - iceFrac)) };
  }

  function processStationIsru(st, stn, dtS) {
    const E = getE();
    if (!stn || !stn.alive || stn.kind !== "STN" || !stn.modules) return 0;
    const refs = stn.modules.refinery || 0;
    if (refs <= 0) return 0;
    const days = dtS / E.DAY_S;
    if (stn.modules.iceStockKg == null) stn.modules.iceStockKg = 12000;
    if (stn.modules.depotKg == null) stn.modules.depotKg = 6000;
    // Electrolyze volatile ice into LOX/LH2 depot propellant (1 kg ice -> 0.85 kg prop)
    const maxProcess = refs * 850 * days;
    const usedIce = Math.min(stn.modules.iceStockKg, maxProcess);
    if (usedIce <= 0) return 0;
    const madeProp = usedIce * 0.85;
    stn.modules.iceStockKg -= usedIce;
    stn.modules.depotKg = Math.min(80000, stn.modules.depotKg + madeProp);
    st.agency.isruPropKg = (st.agency.isruPropKg || 0) + madeProp;
    return madeProp;
  }

  function refuelCraftAtStation(st, probeId, stationId) {
    const E = getE();
    const prb = st.objects.find(o => o.id === probeId && o.alive && o.owner === st.agency.id);
    const stn = st.objects.find(o => o.id === stationId && o.alive && o.kind === "STN");
    if (!prb || !stn) return { ok: false, msg: "Select an active probe and orbital station." };
    if (prb.orbit.parent !== stn.orbit.parent) {
      return { ok: false, msg: `${prb.designation} (${E.BODIES[prb.orbit.parent].name}) must be in ${E.BODIES[stn.orbit.parent].name} orbit to dock with ${stn.designation}.` };
    }
    const depot = stn.modules?.depotKg || 0;
    if (depot < 50) return { ok: false, msg: `${stn.designation} ISRU propellant depot is empty (${Math.round(depot)} kg).` };
    const cap = prb.propCapKg || 2400;
    const cur = prb.propKg != null ? prb.propKg : Math.round(cap * 0.4);
    const need = Math.max(0, cap - cur);
    if (need < 20) return { ok: false, msg: `${prb.designation} tanks are already full.` };
    const xfer = Math.min(depot, need);
    stn.modules.depotKg = depot - xfer;
    prb.propKg = cur + xfer;
    const dry = Math.max(180, (prb.mass || 1250) - cur);
    const isp = propulsionSpec(prb.prop || "Biprop").isp;
    prb.dv = E.tsiolkovsky(isp, dry + prb.propKg, dry);
    prb.mass = dry + prb.propKg;
    prb.inSafeMode = false;
    prb.radFault = false;
    E.pushEvent(st, st.nowS, "SHUTTLE", prb.id,
      `Refueled ${prb.designation} at ${stn.designation} (+${Math.round(xfer)} kg ISRU prop)`,
      `Vehicle Δv restored to ${Math.round(prb.dv)} m/s (${Math.round(stn.modules.depotKg)} kg remaining in depot).`);
    return { ok: true, xfer, dv: prb.dv, msg: `Refueled ${prb.designation} +${Math.round(xfer)} kg from ${stn.designation} (Δv ${Math.round(prb.dv)} m/s).` };
  }

  // =========================================================================
  // 18. PLANETARY DEFENSE: KINETIC IMPACTOR (BETA), GRAVITY TRACTOR & HAZARD
  // =========================================================================
  function ejectaMomentumBeta(spectral = "S-Type") {
    const s = String(spectral || "S")[0];
    if (s === "C") return 3.8; // porous carbonaceous rubble pile (DART Dimorphos ~3.6)
    if (s === "I") return 4.2; // volatile icy ejecta jetting
    if (s === "M") return 1.7; // dense iron-nickel metallic
    return 2.6; // silicaceous S-type
  }

  function computeKineticImpactorDv(impactorMassKg, impactSpeedKmS, targetMassKg, spectral) {
    const beta = ejectaMomentumBeta(spectral);
    const mTgt = Math.max(1e5, targetMassKg || 1e9);
    // Δv_target (m/s) = beta * m_imp * v_imp / m_target
    const dvMs = (beta * impactorMassKg * (impactSpeedKmS * 1000)) / mTgt;
    return { beta, dvMs };
  }

  function applyKineticDeflection(st, targetObj, impactorMassKg = 1800, impactSpeedKmS = 11.5, nowS = st.nowS, skipAccessCheck = false) {
    const E = getE();
    if (!targetObj || !targetObj.alive || (targetObj.kind !== "AST" && targetObj.kind !== "COM")) {
      return { ok: false, msg: "Select an Asteroid or Comet for kinetic deflection." };
    }
    if (!skipAccessCheck) {
      const acc = checkPhysicalOperationAccess(st, targetObj, "deflect");
      if (!acc.ok) return { ok: false, msg: acc.reason };
    }
    const { beta, dvMs } = computeKineticImpactorDv(impactorMassKg, impactSpeedKmS, targetObj.mass, targetObj.spectral);
    // Amplify visual/gameplay nudge floor so mid-size bodies still show measurable secular shift while preserving real beta scaling
    const effDvKmS = Math.max(0.0005, dvMs / 1000);
    const sv = E.keplerToState(targetObj.orbit, nowS);
    const oldA = targetObj.orbit.a;
    targetObj.orbit = E.stateToKepler(targetObj.orbit.parent, sv.p, E.vAdd(sv.v, E.vScale(E.vNorm(sv.v), effDvKmS)), nowS);
    E.pushEvent(st, nowS, "DEFENSE", targetObj.id,
      `Kinetic impactor deflected ${targetObj.designation} (β=${beta.toFixed(1)}, Δv ${(effDvKmS * 1000).toFixed(3)} m/s)`,
      `${impactorMassKg} kg impactor @ ${impactSpeedKmS.toFixed(1)} km/s shifted semi-major axis ${Math.round(oldA).toLocaleString()} → ${Math.round(targetObj.orbit.a).toLocaleString()} km.`);
    return { ok: true, beta, dvMs: effDvKmS * 1000, msg: `Kinetic impact on ${targetObj.designation}: β=${beta.toFixed(1)}, Δv=${(effDvKmS * 1000).toFixed(3)} m/s.` };
  }

  function applyGravityTractorStep(targetObj, tractorMassKg, standOffM, dtS, nowS) {
    const E = getE();
    const G = 6.67430e-11;
    const forceN = (G * tractorMassKg * (targetObj.mass || 1e9)) / Math.max(100, standOffM * standOffM);
    const dvKmS = ((forceN / Math.max(1e5, targetObj.mass || 1e9)) * dtS) / 1000;
    const sv = E.keplerToState(targetObj.orbit, nowS);
    targetObj.orbit = E.stateToKepler(targetObj.orbit.parent, sv.p, E.vAdd(sv.v, E.vScale(E.vNorm(sv.v), dvKmS)), nowS);
    return dvKmS * 1000;
  }

  function assessEarthImpactHazard(obj, nowS) {
    const E = getE();
    if (!obj || !obj.alive || obj.orbit.parent !== "Sun" || (obj.kind !== "AST" && obj.kind !== "COM")) {
      return { hazard: "NONE", minDistKm: Infinity, torino: 0 };
    }
    const rp = E.periapsis(obj.orbit), ra = E.apoapsis(obj.orbit);
    const eA = E.BODIES.Earth.orbit.a;
    if (rp > eA * 1.15 || ra < eA * 0.85) return { hazard: "LOW", minDistKm: Infinity, torino: 0 };
    let minD = Infinity;
    for (let d = 0; d <= 180; d += 10) {
      const ts = nowS + d * E.DAY_S;
      const dKm = E.vDist(E.bodyHelio("Earth", ts).p, E.objHelio(obj.orbit, ts).p);
      if (dKm < minD) minD = dKm;
    }
    const torino = minD < 250000 ? 4 : (minD < 1500000 ? 2 : (minD < 7500000 ? 1 : 0));
    const hazard = torino >= 3 ? "HIGH" : (torino >= 1 ? "WATCH" : "LOW");
    return { hazard, minDistKm: minD, torino };
  }

  // =========================================================================
  // 19. SPIN STATES, TUMBLING LIGHTCURVES & DETUMBLING
  // =========================================================================
  function defaultObjectSpin(obj, seed = 2026) {
    const E = getE();
    const rng = E.makeRng(((obj.id * 7919) ^ seed) >>> 0);
    if (obj.kind === "STN" || obj.kind === "PRB" || obj.kind === "SAT") {
      return { spinPeriodS: 0, isTumbling: false };
    }
    if (obj.kind === "DER") {
      const fast = rng() < 0.55;
      return { spinPeriodS: fast ? E.rngRange(rng, 4, 24) : E.rngRange(rng, 45, 220), isTumbling: fast };
    }
    if (obj.kind === "DEB") {
      return { spinPeriodS: E.rngRange(rng, 0.5, 18), isTumbling: true };
    }
    if (obj.kind === "AST" || obj.kind === "COM") {
      const fast = rng() < 0.14;
      return { spinPeriodS: fast ? E.rngRange(rng, 10, 26) : E.rngRange(rng, 1800, 32000), isTumbling: fast };
    }
    return { spinPeriodS: E.rngRange(rng, 15, 600), isTumbling: rng() < 0.25 };
  }

  function analyzeObjectSpin(obj) {
    const p = obj.spinPeriodS || 0;
    const tumbling = Boolean(obj.isTumbling);
    const status = p <= 0 ? "3-AXIS STABILIZED" : (tumbling && p < 30 ? `TUMBLING (${p.toFixed(1)}s — DETUMBLE REQ)` : `ROTATING (${p < 300 ? p.toFixed(1) + "s" : (p / 3600).toFixed(2) + "h"})`);
    return { spinPeriodS: p, isTumbling: tumbling, safeToDock: !(tumbling && p > 0 && p < 30), status };
  }

  function generateLightcurve(obj, samples = 64) {
    const spin = analyzeObjectSpin(obj);
    const out = new Array(samples);
    const phase0 = (obj.id * 1.37) % TWO_PI;
    const freq = spin.spinPeriodS > 0 ? (spin.isTumbling ? 3.5 : 2.0) : 0.25;
    const amp = spin.spinPeriodS > 0 ? (spin.isTumbling ? 0.42 : 0.22) : 0.04;
    for (let i = 0; i < samples; i++) {
      const t = (i / samples) * TWO_PI;
      const beat = spin.isTumbling ? 0.14 * Math.sin(t * 5.2 + phase0 * 2) : 0;
      const noise = 0.03 * Math.sin(i * 11.7 + obj.id);
      out[i] = clamp(0.55 + amp * Math.sin(t * freq + phase0) + beat + noise, 0.05, 0.98);
    }
    return out;
  }

  function canDockOrMineSpin(obj) {
    const s = analyzeObjectSpin(obj);
    return { ok: s.safeToDock, reason: s.safeToDock ? "Spin stabilized" : `${obj.designation} is tumbling rapidly (${s.spinPeriodS.toFixed(1)} s) — run Detumble first.` };
  }

  function detumbleObject(st, obj, nowS = st.nowS, chargeFee = true, skipAccessCheck = false) {
    const E = getE();
    if (!obj || !obj.alive) return { ok: false, msg: "Target offline." };
    let note = "local agency craft ($0)";
    if (!skipAccessCheck) {
      const acc = checkPhysicalOperationAccess(st, obj, "detumble");
      if (!acc.ok) return { ok: false, msg: acc.reason };
      note = acc.note;
      if (chargeFee && acc.fee > 0) {
        if (st.agency.funds < acc.fee) return { ok: false, msg: `Need $${Math.round(acc.fee / 1000)}k for LEO tug detumble.` };
        st.agency.funds -= acc.fee;
      }
    }
    obj.isTumbling = false;
    obj.spinPeriodS = obj.kind === "AST" ? 4200 : 0;
    E.pushEvent(st, nowS, "SIGNAL", obj.id,
      `Detumbled ${obj.designation} for safe proximity ops`,
      `Eddy-current / RCS despin complete (${note}). Docking, servicing, and mining cleared.`);
    return { ok: true, msg: `Detumbled ${obj.designation} (${note}). Safe to dock/mine/repurpose.` };
  }

  // =========================================================================
  // 20. MISSION TIERS, STRICT MULTIPLAYER CLOCK POLICY & PHYSICAL PRESENCE
  // =========================================================================
  function classifyMissionTier(obj) {
    const E = getE();
    if (!obj || !obj.orbit) return 1;
    const p = obj.orbit.parent;
    if (p === "Earth" && obj.orbit.a < 12000) return 1; // T1 LEO
    if (p === "Earth" || p === "Moon") return 2;        // T2 Cislunar / GEO
    if (p === "Mercury" || p === "Venus" || p === "Mars" || p === "Phobos" || p === "Deimos") return 3;
    if (p === "Sun") {
      const au = obj.orbit.a / E.AU_KM;
      if (au < 1.8) return 3; // T3 Inner System / NEA
      if (au < 4.2) return 4; // T4 Main Belt
      return 5;               // T5 Outer System
    }
    if (p === "Ceres") return 4;
    return 5; // Jupiter, Saturn, Uranus, Neptune
  }

  function missionTierLabel(tier) {
    return ({ 1: "T1 LEO", 2: "T2 CISLUNAR", 3: "T3 INNER", 4: "T4 BELT", 5: "T5 OUTER" })[tier] || "T1 LEO";
  }

  // Strictly enforces Claude's clock decision (A4):
  // Multiplayer -> 1:1 live clock ONLY (no time-warp, no manual steps, no live scrubbing).
  // Solo Sandbox -> full step/warp/scrubbing controls.
  function validateClockStep(st, requestedDtS = 0, requestedRate = 1, isScrub = false) {
    const policy = (st && st.clockPolicy) || "SOLO_SANDBOX";
    if (policy === "MULTIPLAYER_REALTIME") {
      if (isScrub) {
        return { ok: false, allowedRate: 1, reason: "LIVE 1:1 MULTIPLAYER CLOCK: Timeline scrubbing is disabled on the live shared timeline (rehearsal only)." };
      }
      if (requestedRate > 1) {
        return { ok: false, allowedRate: 1, reason: "LIVE 1:1 MULTIPLAYER CLOCK: Time-warp (>1x) is locked in multiplayer. Switch to Solo Sandbox to warp." };
      }
      if (requestedDtS > 0) {
        return { ok: false, allowedRate: 1, reason: "LIVE 1:1 MULTIPLAYER CLOCK: Manual time jumps (+1h/+12h/+90d) are locked in multiplayer." };
      }
    }
    return { ok: true, allowedRate: requestedRate, reason: "OK" };
  }

  // Strictly enforces A2:
  // - Local agency craft on-station in target parent SOI -> $0 fee, allowed everywhere.
  // - Commercial paid LEO tug ($140k) -> allowed ONLY in Earth LEO (parent === "Earth" && a < 12000).
  // - Everywhere beyond Earth LEO -> physical spacecraft required!
  function checkPhysicalOperationAccess(st, obj, opKind = "ops") {
    const E = getE();
    if (!obj || !obj.orbit) return { ok: false, fee: 0, mode: "BLOCKED", note: "invalid target", reason: "Invalid target." };
    const parent = obj.orbit.parent;
    if (parent === "Sun") {
      const sup = E.findSupportingCraft ? E.findSupportingCraft(st, obj, st.nowS) : null;
      if (sup && sup.inReach) {
        return { ok: true, fee: 0, mode: "LOCAL", note: `${sup.craft.designation} in range (${sup.distAu.toFixed(2)} AU) ($0)`, reason: "Local heliocentric craft within 0.45 AU reach." };
      }
    } else if (E.hasLocalCraft(st, parent)) {
      return { ok: true, fee: 0, mode: "LOCAL", note: "local agency craft ($0)", reason: "Local agency vehicle on-station." };
    }
    if (parent === "Earth" && obj.orbit.a < 12000) {
      return { ok: true, fee: 140000, mode: "LEO_TUG", note: "commercial LEO tug -$140k", reason: "Commercial Earth LEO tug contract ($140k)." };
    }
    const parName = E.BODIES[parent] ? E.BODIES[parent].name : parent;
    return {
      ok: false, fee: 0, mode: "BLOCKED", note: "physical craft required",
      reason: `Physical presence required beyond Earth LEO: deploy or transfer an agency spacecraft to ${parName} before ${opKind}.`,
    };
  }

  function ensureFirstWeekMissionArc(st) {
    const open = st.agency.contracts.filter(c => !c.completed);
    const haveCats = new Set(open.map(c => c.cat));
    const used = new Set(st.agency.contracts.map(c => c.targetId));
    let openCnt = open.length;

    const addIf = (cat, pred, client, titleFn, brief, reward) => {
      if (haveCats.has(cat) || openCnt >= 6) return;
      const tgt = st.objects.find(o => o.alive && !used.has(o.id) && pred(o));
      if (!tgt) return;
      haveCats.add(cat); used.add(tgt.id); openCnt++;
      st.agency.contracts.push({
        id: st.agency.nextContractId++, cat, tier: classifyMissionTier(tgt),
        client, title: titleFn(tgt), brief, targetId: tgt.id,
        baselinePct: tgt.mapped || 0, reward, accepted: false, completed: false,
      });
    };

    // Prioritize approachable Tier-1 Earth LEO onboarding objectives first
    addIf("DEB", o => o.kind === "DEB" && o.orbit.parent === "Earth" && o.orbit.a < 12000,
      "Orbital Traffic Authority", o => `CLEAR LEO HAZARD ${o.designation}`,
      "Track and salvage an Earth LEO debris hazard before conjunction (LEO tug or local probe).", 420000);
    addIf("SAT", o => o.kind === "SAT" && o.orbit.parent === "Earth" && o.orbit.a < 12000 && o.health < 75,
      "Aether SatCom Corp", o => `SERVICE LEO ${o.designation}`,
      "Rendezvous in Earth LEO and restore degraded station-keeping thrusters to 100%.", 780000);
    addIf("UNID", o => o.kind === "UNID" && o.orbit.parent === "Earth",
      "Deep Space Surveillance Desk", o => `CLASSIFY ${o.unid}`,
      "Obtain multi-epoch trajectory fit and spectral classification.", 650000);
  }

  const OrbitPhysics = {
    SOLAR_CONST_1AU,
    RADAR_DETECTION_THRESH_DB,
    // 1. Lambert & Porkchop
    solveLambert3D, planLambertTransfer, computePorkchopGrid, synodicPeriodDays,
    // 2. Continuous Transfers, Error, MCC & Arrival
    computeBurnError, estimateMccDv, buildContinuousTransferOrbit, resolveTransferArrival, spawnRescueContract,
    // 3. J2 & SSO
    computeJ2Rates, applyJ2Precession, computeSsoInclinationRad, planJ2PhasingWait,
    // 4. Oberth & Slingshot
    computeOberthBurn, planGravityAssist, evaluateSlingshotRoute,
    // 5. Atmosphere & Aerocapture
    atmosphereDensity, simulateAeropass, planAerobrakingCorridor,
    // 6. Finite Thrust & Low-Thrust Spiral
    propulsionSpec, effectiveThrustN, computeBurnProfile, planLowThrustSpiral,
    // 7. Solar Flux, Eclipse, Thermal & Battery
    solarFluxAtPos, isInPlanetaryEclipse3D, orbitEclipseFraction, evaluatePowerThermal, stepSpacecraftBattery,
    // 8. Radiation & Cryo Boil-Off
    sampleRadiationBelt, applyRadiationExposure, applyCryoBoiloff,
    // 9. Space Weather & Drag
    solarCycleF107, advanceSpaceWeather, applyAtmosphericDrag, estimateOrbitalLifetimeDays,
    // 10. Uncertainty & Search Arc
    propagateCatalogUncertainty, propagateAllUncertainties, computeSearchArc, reacquisitionBountyUsd,
    // 11. Optical Phase, Glare & Radar SNR
    computeSolarPhaseAndElongation, computeApparentMagnitude, computeRadarSnrDb, evaluateObservationVisibility,
    // 12. Rotating Ground Stations & Triangulation
    earthGmstRad, groundStationHelioPos, computeTriangulatedFix, applyCooperativeTriangulation,
    // 13. Fast CPA Conjunction, Pc & Micro-Debris
    computeCollisionProbabilityPc, findContinuousCpa, canRejectPairFast, screenEarthConjunctions, depositMicroDebrisFlux, sampleMicroDebrisWear,
    // 14. RF Link Budget, Solar Blackout & Relay Routing
    groundStationElevationDeg, isLineOccultedByBody, isSolarConjunctionBlackout, computeRfDataRateKbps, findBestCommRoute,
    // 15. Autonomy & 24h Pre-Commit Risk Forecaster
    defaultAutonomy, evaluateProbeAutonomy, forecastOfflineRisks,
    // 16. Hill Spheres & Lagrange Points
    computeHillRadiusKm, computeLagrangeState, lagrangeObjectOrbit, resolveObjectHelio, isL4L5ConjunctionBridge,
    // 17. ISRU Depots & Refueling
    planPhysicalMiningHaul, processStationIsru, refuelCraftAtStation,
    // 18. Planetary Defense
    ejectaMomentumBeta, computeKineticImpactorDv, applyKineticDeflection, applyGravityTractorStep, assessEarthImpactHazard,
    // 19. Spin, Lightcurves & Detumble
    defaultObjectSpin, analyzeObjectSpin, generateLightcurve, canDockOrMineSpin, detumbleObject,
    // 20. Tiers, Clock Policy & Physical Presence
    classifyMissionTier, missionTierLabel, validateClockStep, checkPhysicalOperationAccess, ensureFirstWeekMissionArc,
  };

  global.OrbitPhysics = OrbitPhysics;
  if (typeof module !== "undefined" && module.exports) module.exports = OrbitPhysics;
})(typeof window !== "undefined" ? window : globalThis);
