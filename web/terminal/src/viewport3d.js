// 0RB1T v6 — Zero-Copy WASM 3D Orbital Viewport (Canvas 2D Software Projector)
// All orbital propagation, J2 precession, Lagrange halos, eclipse shadows, and RF
// geometry execute inside `0rb1t-core.wasm`; this module is pure camera + projection + drawing.

import { AU_KM, BODY_INDEX, BODY_ORDER } from "./wasm_core.js";

const STAR_COUNT = 420;
const ORBIT_SAMPLES = 64;
const UNIT_CIRCLE = new Float32Array((ORBIT_SAMPLES + 1) * 2);
for (let k = 0; k <= ORBIT_SAMPLES; k++) { const a = k / ORBIT_SAMPLES * Math.PI * 2; UNIT_CIRCLE[k * 2] = Math.cos(a); UNIT_CIRCLE[k * 2 + 1] = Math.sin(a); }
const PROJ = { x: 0, y: 0, z: 0, scale: 0 };
const BODY_DRAWS = [];
const LABEL_BOXES = [];
const orbitCache = new Map();
const completionSeen = new Map();
const completionPulses = new Map();
const STAR_X = new Float32Array(STAR_COUNT);
const STAR_Y = new Float32Array(STAR_COUNT);
const STAR_Z = new Float32Array(STAR_COUNT);
const STAR_A = new Float32Array(STAR_COUNT);
const STAR_S = new Float32Array(STAR_COUNT);

(function initStars() {
  let a = 90421 >>> 0;
  const rng = () => {
    a = (a + 0x6D2B79F5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  for (let i = 0; i < STAR_COUNT; i++) {
    const u = rng() * 2 - 1;
    const th = rng() * Math.PI * 2;
    const s = Math.sqrt(Math.max(0, 1 - u * u));
    STAR_X[i] = s * Math.cos(th);
    STAR_Y[i] = s * Math.sin(th);
    STAR_Z[i] = u;
    STAR_A[i] = 0.14 + Math.pow(rng(), 2.2) * 0.56;
    STAR_S[i] = rng() > 0.88 ? 1.6 : 1.0;
  }
})();

export const PRESETS = {
  Earth_LEO:      { label: "EARTH LEO",   centerBody: "Earth",   distKm: 24_000,      yaw: 0.72, pitch: 0.42, localOnly: true  },
  Luna_System:    { label: "LUNA SYSTEM", centerBody: "Moon",    distKm: 11_000,      yaw: 0.72, pitch: 0.42, localOnly: true  },
  Mars_System:    { label: "MARS SYSTEM", centerBody: "Mars",    distKm: 32_000,      yaw: 0.72, pitch: 0.42, localOnly: true  },
  Jupiter_System: { label: "JOVIAN SYS",  centerBody: "Jupiter", distKm: 2_600_000,   yaw: 0.72, pitch: 0.44, localOnly: true  },
  Inner_System:   { label: "INNER SOLAR", centerBody: "Sun",     distKm: 3.1 * AU_KM, yaw: 0.72, pitch: 0.52, localOnly: false },
  Belt_Jupiter:   { label: "BELT / JOVE", centerBody: "Sun",     distKm: 11.0 * AU_KM, yaw: 0.72, pitch: 0.54, localOnly: false },
  Solar_Full:     { label: "SOLAR FULL",  centerBody: "Sun",     distKm: 48.0 * AU_KM, yaw: 0.72, pitch: 0.58, localOnly: false },
};

const BODY_PALETTE = {
  Sun:       "#f3e8c8", Mercury: "#a8a49c", Venus: "#d8cbb0", Earth: "#8cb4c8",
  Moon:      "#c4c1b8", Mars: "#c88664", Phobos: "#9a958c", Deimos: "#9a958c",
  Ceres:     "#a5a29c", Jupiter: "#d2be9e", Io: "#d4c48a", Europa: "#cfd6db",
  Ganymede:  "#ada79e", Callisto: "#8e887e", Saturn: "#d8cba8", Titan: "#cfa86c",
  Enceladus: "#dfe5e8", Uranus: "#a6ced4", Neptune: "#7fa4d4",
};

const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
const vNorm = a => { const l = Math.hypot(a[0], a[1], a[2]); return l < 1e-12 ? [1, 0, 0] : [a[0] / l, a[1] / l, a[2] / l]; };
const vCross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];

export function createCamera(preset = "Earth_LEO") {
  const p = PRESETS[preset] || PRESETS.Earth_LEO;
  return {
    preset,
    centerBody: p.centerBody,
    distKm: p.distKm,
    yaw: p.yaw,
    pitch: p.pitch,
    panKm: [0, 0, 0],
    focusObjId: null,
    focusRealId: null,
    gridOn: true,
    orbitsOn: true,
    localOnly: p.localOnly,
    hits: [],
    realHits: [],
  };
}

export function setPreset(cam, preset) {
  const p = PRESETS[preset] || PRESETS.Earth_LEO;
  cam.preset = preset;
  cam.centerBody = p.centerBody;
  cam.distKm = p.distKm;
  cam.yaw = p.yaw;
  cam.pitch = p.pitch;
  cam.panKm = [0, 0, 0];
  cam.focusObjId = null;
  cam.focusRealId = null;
  cam.localOnly = p.localOnly;
}

export function exitFocus(cam) {
  cam.focusObjId = null;
  cam.focusRealId = null;
  setPreset(cam, cam.preset || "Earth_LEO");
}

export function focusObject(cam, bodies, obj) {
  if (!obj) return;
  cam.focusObjId = obj.id;
  cam.focusRealId = null;
  cam.centerBody = obj.parent;
  cam.panKm = [0, 0, 0];
  cam.localOnly = obj.parent !== "Sun";
  if (obj.kind === "MOON") {
    cam.distKm = (bodies[obj.des]?.r || 1800) * 4.5;
  } else if (obj.kind === "AST" || obj.kind === "COM") {
    cam.distKm = clamp(Math.max(1.5, (obj.rM / 1000) * 8), 8, 1200);
  } else if (obj.kind === "STN") {
    cam.distKm = 6.0;
  } else {
    cam.distKm = 4.5;
  }
  cam.yaw = -1.1;
  cam.pitch = 0.28;
}

export function focusRealObject(cam, realObj) {
  if (!realObj) return;
  cam.focusRealId = realObj.id;
  cam.focusObjId = null;
  cam.centerBody = realObj.parent;
  cam.panKm = [0, 0, 0];
  cam.localOnly = realObj.parent === "Earth";
  cam.distKm = realObj.parent === "Earth" ? 2800 : 1.4e6;
  cam.yaw = -1.05;
  cam.pitch = 0.30;
}

export function zoomByFactor(cam, factor) {
  cam.distKm = clamp(cam.distKm * factor, 0.25, 110 * AU_KM);
}

function getPalette() {
  if (globalThis.OrbitTheme?.getPalette) return globalThis.OrbitTheme.getPalette();
  return {
    bg: "#0a0c0d", signal: "#e27d4c", signalRgb: "226,125,76", ok: "#88b594", okRgb: "136,181,148",
    starLo: "rgba(229,227,221,0.26)", starHi: "rgba(229,227,221,0.58)",
    grid: "rgba(130,138,144,0.20)", orbit: "rgba(140,146,150,0.24)",
    ink: "#e8e6e0", inkMid: "#b6b8b5", inkDim: "#7c8185",
    badgeBg: "rgba(10,12,13,0.92)", badgeRule: "#3a3f43",
    satFill: "rgba(229,227,221,0.85)", debFill: "rgba(130,136,142,0.50)",
    astFill: "rgba(182,184,181,0.68)", prbMine: "#e8e6e0", prbOther: "#b6b8b5",
  };
}

function drawPlanet(ctx, x, y, rPx, bodyId, pal) {
  const base = BODY_PALETTE[bodyId] || pal.inkMid;
  ctx.save();
  if (bodyId === "Sun") {
    const g = ctx.createRadialGradient(x, y, rPx * 0.2, x, y, rPx * 2.8);
    g.addColorStop(0, "#fff8e1");
    g.addColorStop(0.35, "rgba(243,232,200,0.72)");
    g.addColorStop(1, "rgba(243,232,200,0)");
    ctx.fillStyle = g;
    ctx.beginPath();
    ctx.arc(x, y, rPx * 2.8, 0, Math.PI * 2);
    ctx.fill();
  }
  const grad = ctx.createRadialGradient(x - rPx * 0.35, y - rPx * 0.35, Math.max(1, rPx * 0.1), x, y, rPx);
  grad.addColorStop(0, base);
  grad.addColorStop(1, "#14181c");
  ctx.fillStyle = grad;
  ctx.beginPath();
  ctx.arc(x, y, rPx, 0, Math.PI * 2);
  ctx.fill();
  ctx.strokeStyle = pal.bodyStroke || pal.ink;
  ctx.lineWidth = 1;
  ctx.stroke();

  if (bodyId === "Saturn" && rPx >= 5) {
    ctx.strokeStyle = "rgba(216,203,168,0.55)";
    ctx.lineWidth = Math.max(1.2, rPx * 0.22);
    ctx.beginPath();
    ctx.ellipse(x, y, rPx * 2.15, rPx * 0.65, -0.22, 0, Math.PI * 2);
    ctx.stroke();
  }
  ctx.restore();
}

function drawReticleBadge(ctx, x, y, label, color, pal) {
  ctx.strokeStyle = color;
  ctx.lineWidth = 1.25;
  ctx.strokeRect(x - 6, y - 6, 12, 12);
  ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
  const tw = ctx.measureText(label).width + 12;
  const rx = x + 11;
  const ry = y - 9;
  ctx.fillStyle = pal.badgeBg || "rgba(10,12,13,0.92)";
  ctx.fillRect(rx, ry, tw, 18);
  ctx.strokeStyle = color;
  ctx.lineWidth = 1;
  ctx.strokeRect(rx, ry, tw, 18);
  ctx.fillStyle = color;
  ctx.fillText(label, rx + 6, ry + 12.5);
}

export function renderViewport3D(canvas, core, cam, opts = {}) {
  if (!canvas || !core) return;
  const {
    selectedObjId = null,
    selectedRealId = null,
    previewOffsetS = 0,
    realSkyMode = "OFF",
  } = opts;

  const cssW = canvas.clientWidth || 780;
  const cssH = canvas.clientHeight || 480;
  const dpr = Math.min(window.devicePixelRatio || 1, cssW < 640 ? 1.5 : 2);
  const tgtW = Math.round(cssW * dpr);
  const tgtH = Math.round(cssH * dpr);
  if (canvas.width !== tgtW || canvas.height !== tgtH) {
    canvas.width = tgtW;
    canvas.height = tgtH;
  }

  const ctx = canvas.getContext("2d", { alpha: false });
  ctx.save();
  ctx.scale(dpr, dpr);

  const w = cssW, h = cssH, halfW = w * 0.5, halfH = h * 0.5;
  const pal = getPalette();
  ctx.fillStyle = pal.bg;
  ctx.fillRect(0, 0, w, h);

  const snap = core.getSnapshot();
  const bodies = core.getBodies();
  const rsActive = realSkyMode !== "OFF";
  const rsOnly = realSkyMode === "ONLY";
  const nowUtcS = (Date.now() / 1000) + previewOffsetS;
  const simNowS = rsOnly ? nowUtcS : (snap.nowS + previewOffsetS);

  // ONE single zero-GC WASM call fills all 19 bodies + 1,540+ sim objects + 67 Real-Sky objects!
  const frame = core.computeFrame(simNowS, nowUtcS, rsActive);
  const { bodyPos, objPos, realPos } = frame;

  // Determine camera pivot in heliocentric km
  let pivX = 0, pivY = 0, pivZ = 0;
  const focusObj = !rsOnly && cam.focusObjId != null ? core.getObjectById(cam.focusObjId) : null;
  const focusReal = rsActive && cam.focusRealId ? core.getRealSkyById(cam.focusRealId) : null;

  if (focusReal && focusReal.idx < frame.realCount) {
    const ri = focusReal.idx * 6;
    pivX = realPos[ri]; pivY = realPos[ri + 1]; pivZ = realPos[ri + 2];
  } else if (focusObj && focusObj.alive && focusObj.idx < frame.objCount) {
    const oi = focusObj.idx * 3;
    pivX = objPos[oi]; pivY = objPos[oi + 1]; pivZ = objPos[oi + 2];
  } else {
    const bi = (BODY_INDEX[cam.centerBody] ?? BODY_INDEX.Earth) * 3;
    pivX = bodyPos[bi]; pivY = bodyPos[bi + 1]; pivZ = bodyPos[bi + 2];
  }

  // Camera basis vectors
  const cp = Math.cos(cam.pitch), sp = Math.sin(cam.pitch);
  const cy = Math.cos(cam.yaw), sy = Math.sin(cam.yaw);
  const coX = cam.distKm * cp * cy + cam.panKm[0];
  const coY = cam.distKm * cp * sy + cam.panKm[1];
  const coZ = cam.distKm * sp + cam.panKm[2];

  const fwd = vNorm([cam.panKm[0] - coX, cam.panKm[1] - coY, cam.panKm[2] - coZ]);
  const right = vNorm(vCross(fwd, [0, 0, 1]));
  const up = vCross(right, fwd);
  const [fx, fy, fz] = fwd;
  const [rx, ry, rz] = right;
  const [ux, uy, uz] = up;

  const focal = (Math.min(w, h) * 0.5) / Math.tan((22 * Math.PI) / 180);
  const nearClip = Math.max(0.001, cam.distKm * 0.002);
  function projectHelio(hx, hy, hz) {
    const dx = hx - pivX - coX;
    const dy = hy - pivY - coY;
    const dz = hz - pivZ - coZ;
    const cz = dx * fx + dy * fy + dz * fz;
    if (cz <= nearClip) return false;
    const inv = focal / cz;
    PROJ.x = halfW + (dx * rx + dy * ry + dz * rz) * inv;
    PROJ.y = halfH - (dx * ux + dy * uy + dz * uz) * inv;
    PROJ.z = cz; PROJ.scale = inv;
    return true;
  }

  function drawProjectedCurve(curve, stride = 3) {
    if (!curve) return;
    ctx.beginPath(); let started = false;
    for (let i = 0; i < curve.length; i += stride) {
      if (!projectHelio(curve[i], curve[i + 1], curve[i + 2])) { started = false; continue; }
      if (!started) { ctx.moveTo(PROJ.x, PROJ.y); started = true; } else ctx.lineTo(PROJ.x, PROJ.y);
    }
    ctx.stroke();
  }

  // 1. Starfield
  for (let pass = 0; pass < 2; pass++) {
    ctx.fillStyle = pass === 0 ? pal.starLo : pal.starHi;
    for (let i = 0; i < STAR_COUNT; i++) {
      if ((STAR_A[i] >= 0.36 ? 1 : 0) !== pass) continue;
      const cz = STAR_X[i] * fx + STAR_Y[i] * fy + STAR_Z[i] * fz;
      if (cz <= 0.05) continue;
      const inv = focal / cz;
      const sx = halfW + (STAR_X[i] * rx + STAR_Y[i] * ry + STAR_Z[i] * rz) * inv;
      const syv = halfH - (STAR_X[i] * ux + STAR_Y[i] * uy + STAR_Z[i] * uz) * inv;
      if (sx >= 0 && sx <= w && syv >= 0 && syv <= h) ctx.fillRect(sx, syv, STAR_S[i], STAR_S[i]);
    }
  }

  // 2. Style 04 crosshair registration grid
  if (cam.gridOn) {
    ctx.strokeStyle = pal.grid;
    ctx.lineWidth = 1;
    ctx.beginPath();
    for (let gx = 32; gx < w - 16; gx += 48) {
      for (let gy = 56; gy < h - 24; gy += 48) {
        ctx.moveTo(gx - 3, gy); ctx.lineTo(gx + 3, gy);
        ctx.moveTo(gx, gy - 3); ctx.lineTo(gx, gy + 3);
      }
    }
    ctx.stroke();
  }

  // 3. Draw selected/focused orbit curve + planetary rings via WASM curve sampler
  if (cam.orbitsOn) {
    // Draw subtle reference rings for Solar System planets in heliocentric views
    if (!cam.localOnly) {
      ctx.strokeStyle = pal.orbit;
      ctx.lineWidth = 1;
      for (const bid of ["Mercury", "Venus", "Earth", "Mars", "Ceres", "Jupiter", "Saturn", "Uranus", "Neptune"]) {
        const aKm = bodies[bid]?.aKm || 0;
        if (aKm <= 0) continue;
        ctx.beginPath();
        let started = false;
        for (let k = 0; k <= ORBIT_SAMPLES; k++) {
          const p = projectHelio(UNIT_CIRCLE[k * 2] * aKm, UNIT_CIRCLE[k * 2 + 1] * aKm, 0);
          if (!p) { started = false; continue; }
          if (!started) { ctx.moveTo(PROJ.x, PROJ.y); started = true; } else ctx.lineTo(PROJ.x, PROJ.y);
        }
        ctx.stroke();
      }
    }

    // Selected simulation object orbit + covariance search arc
    const selObj = !rsOnly && selectedObjId != null ? core.getObjectById(selectedObjId) : null;
    if (selObj && selObj.alive) {
      const curveKey = `sim:${selectedObjId}:${selObj.idx}:${simNowS}`;
      let curve = orbitCache.get(curveKey);
      if (!curve) { curve = core.sampleObjectOrbit(selObj.idx, simNowS, 120); if (curve) { orbitCache.clear(); orbitCache.set(curveKey, curve); } }
      if (curve) {
        ctx.save();
        ctx.strokeStyle = selObj.own === snap.agency.id ? pal.ok : pal.signal;
        ctx.lineWidth = 1.35;
        ctx.setLineDash([5, 4]);
        drawProjectedCurve(curve);
        ctx.restore();
      }

      if (selObj.sig > 5.0) {
        const arc = core.sampleSearchArc(selObj.idx, simNowS);
        if (arc) {
          ctx.save();
          ctx.strokeStyle = `rgba(${pal.signalRgb},0.72)`;
          ctx.lineWidth = 2.4;
          drawProjectedCurve(arc);
          ctx.restore();
        }
      }
    }

    // Selected Real-World Sky object orbit
    const selReal = rsActive && selectedRealId ? core.getRealSkyById(selectedRealId) : null;
    if (selReal) {
      const curveKey = `real:${selectedRealId}:${selReal.idx}:${simNowS}`;
      let rCurve = orbitCache.get(curveKey);
      if (!rCurve) { rCurve = core.sampleRealSkyOrbit(selReal.idx, simNowS, nowUtcS, 120); if (rCurve) { orbitCache.clear(); orbitCache.set(curveKey, rCurve); } }
      if (rCurve) {
        ctx.save();
        ctx.strokeStyle = "#6fd4ff";
        ctx.lineWidth = 1.45;
        ctx.setLineDash([6, 3]);
        drawProjectedCurve(rCurve);
        ctx.restore();
      }
    }
  }

  // 4. Planets & natural bodies (depth-sorted)
  const bodyDraws = BODY_DRAWS;
  bodyDraws.length = 0;
  cam._bodyHits = cam._bodyHits || []; cam._bodyHits.length = 0;
  for (let i = 0; i < BODY_ORDER.length; i++) {
    const bid = BODY_ORDER[i];
    const b = bodies[bid];
    if (!b) continue;
    if (cam.localOnly && bid !== cam.centerBody && b.parent !== cam.centerBody) continue;
    if (!projectHelio(bodyPos[i * 3], bodyPos[i * 3 + 1], bodyPos[i * 3 + 2])) continue;
    const rPx = Math.max(bid === "Sun" ? 6 : (b.isMoon ? 2.5 : 4), Math.min(w * 0.42, b.r * PROJ.scale));
    if (PROJ.x + rPx < 0 || PROJ.x - rPx > w || PROJ.y + rPx < 0 || PROJ.y - rPx > h) continue;
    const di = bodyDraws.length, d = bodyDraws[di] || (bodyDraws[di] = {});
    d.bid = bid; d.b = b; d.x = PROJ.x; d.y = PROJ.y; d.z = PROJ.z; d.rPx = rPx;
  }
  bodyDraws.sort((a, b) => b.z - a.z);
  const sunVisible = projectHelio(bodyPos[BODY_INDEX.Sun * 3], bodyPos[BODY_INDEX.Sun * 3 + 1], bodyPos[BODY_INDEX.Sun * 3 + 2]);
  const sunX = sunVisible ? PROJ.x : halfW, sunY = sunVisible ? PROJ.y : halfH;
  const bgHex = String(pal.bg || "#0a0c0d").match(/[0-9a-f]{6}/i)?.[0] || "0a0c0d";
  const bgLum = (Number.parseInt(bgHex.slice(0, 2), 16) * 0.2126 + Number.parseInt(bgHex.slice(2, 4), 16) * 0.7152 + Number.parseInt(bgHex.slice(4, 6), 16) * 0.0722) / 255;
  const shadowFill = pal.shadowFill || (bgLum > 0.55 ? "rgba(18,24,28,0.13)" : "rgba(2,6,10,0.25)");
  const inkDimHex = String(pal.inkDim || "#828c96").replace("#", "");
  const shadowStroke = pal.shadowStroke || (bgLum > 0.55 ? "rgba(35,42,46,0.34)" : `rgba(${Number.parseInt(inkDimHex.slice(0, 2), 16)},${Number.parseInt(inkDimHex.slice(2, 4), 16)},${Number.parseInt(inkDimHex.slice(4, 6), 16)},0.32)`);
  const labelBoxes = LABEL_BOXES; labelBoxes.length = 0;
  for (const d of bodyDraws) {
    if (sunVisible && d.bid !== "Sun" && d.rPx >= 3) {
      const vx = d.x - sunX, vy = d.y - sunY, vl = Math.hypot(vx, vy) || 1;
      const ex = d.x + vx / vl * Math.max(18, d.rPx * 5), ey = d.y + vy / vl * Math.max(18, d.rPx * 5);
      ctx.fillStyle = shadowFill;
      ctx.strokeStyle = shadowStroke;
      ctx.beginPath(); ctx.moveTo(d.x - vy / vl * d.rPx, d.y + vx / vl * d.rPx);
      ctx.lineTo(d.x + vy / vl * d.rPx, d.y - vx / vl * d.rPx); ctx.lineTo(ex, ey); ctx.closePath(); ctx.fill(); ctx.stroke();
    }
    drawPlanet(ctx, d.x, d.y, d.rPx, d.bid, pal);
    if (!cam._bodyHits) cam._bodyHits = [];
    const bh = cam._bodyHits[cam._bodyHits.length] || (cam._bodyHits[cam._bodyHits.length] = {});
    bh.x = d.x; bh.y = d.y; bh.id = d.bid; bh.prio = 4;
    if (d.rPx < w * 0.25) {
      ctx.fillStyle = pal.inkMid;
      ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
      const label = d.b.name.toUpperCase(); const lx = d.x + d.rPx + 6, ly = d.y + 3;
      const tw = ctx.measureText(label).width; const box = [lx, ly - 10, lx + tw, ly + 3];
      if (!labelBoxes.some(b => box[0] < b[2] && box[2] > b[0] && box[1] < b[3] && box[3] > b[1])) { ctx.fillText(label, lx, ly); labelBoxes.push(box); }
    }
  }

  // 5. Simulated Solar System objects (1,540–1,900+ bodies from flat WASM Float64Array)
  cam.hits.length = 0;
  cam.realHits.length = 0;
  cam._bodyHits.length = bodyDraws.length;
  const operations = snap.operations || [];
  if (cam._operationsRef !== operations) {
    cam._operationsRef = operations; cam._opByObj = new Map();
    for (const op of operations) if (!op.completed) cam._opByObj.set(op.objId, op);
  }
  const opByObj = cam._opByObj;
  const wallNow = performance.now();
  for (const op of operations) {
    const oid = op.id ?? `${op.objId}:${op.startS}`;
    const was = completionSeen.get(oid);
    if (op.completed && !was) completionPulses.set(oid, { objId: op.objId, at: wallNow });
    completionSeen.set(oid, !!op.completed);
  }
  for (const result of snap.recentResults || []) {
    if (!result || !(result.completed || result.ok || result.status === "completed")) continue;
    const oid = result.id ?? result.opId ?? result.operationId;
    const objId = result.objId ?? result.targetId;
    if (oid != null && objId != null && !completionSeen.has(oid)) {
      completionSeen.set(oid, true); completionPulses.set(oid, { objId, at: wallNow });
    }
  }
  for (const result of snap.lastOpResults || []) {
    const oid = result?.id, objId = result?.objId;
    if (oid != null && objId != null && !completionSeen.has(oid)) {
      completionSeen.set(oid, true); completionPulses.set(oid, { objId, at: wallNow });
    }
  }
  let selScreen = null;
  let selObjMeta = null;

  if (!rsOnly) {
    const objs = snap.objects || [];
    for (let i = 0; i < objs.length && i < frame.objCount; i++) {
      const o = objs[i];
      if (!o.alive) continue;
      if (cam.localOnly && o.parent !== cam.centerBody && o.id !== selectedObjId) continue;

      if (!projectHelio(objPos[i * 3], objPos[i * 3 + 1], objPos[i * 3 + 2])) continue;
      if (PROJ.x < -20 || PROJ.x > w + 20 || PROJ.y < -20 || PROJ.y > h + 20) continue;
      const px = PROJ.x, py = PROJ.y;

      const isMine = o.own === snap.agency.id;
      const isSel = o.id === selectedObjId;
      const isUnid = o.kind === "UNID";
      const op = opByObj.get(o.id);

      let sz = 2.0;
      if (o.kind === "DEB") { ctx.fillStyle = pal.debFill; sz = 1.6; }
      else if (isUnid) { ctx.fillStyle = pal.signal; sz = 3.0; }
      else if (isMine) { ctx.fillStyle = pal.ok; sz = o.kind === "STN" ? 4.4 : 3.4; }
      else if (o.kind === "AST" || o.kind === "COM") { ctx.fillStyle = pal.astFill; sz = o.e >= 1 ? 4.0 : 2.1; }
      else if (o.kind === "DER") { ctx.fillStyle = pal.signal; sz = 2.8; }
      else { ctx.fillStyle = pal.satFill; sz = 2.3; }

      if (isMine && o.kind === "STN") {
        ctx.fillRect(px - 3, py - 3, 6, 6);
      } else if (isUnid || o.e >= 1) {
        ctx.beginPath();
        ctx.moveTo(px, py - sz); ctx.lineTo(px + sz, py);
        ctx.lineTo(px, py + sz); ctx.lineTo(px - sz, py);
        ctx.closePath();
        ctx.fill();
      } else {
        ctx.fillRect(px - sz * 0.5, py - sz * 0.5, sz, sz);
      }

      for (const [pulseId, pulse] of completionPulses) {
        const age = wallNow - pulse.at;
        if (age >= 2500) { completionPulses.delete(pulseId); continue; }
        if (pulse.objId === o.id) {
          const t = age / 2500; ctx.save(); ctx.strokeStyle = `rgba(${pal.okRgb},${(1 - t) * 0.85})`;
          ctx.lineWidth = 1.5; ctx.beginPath(); ctx.arc(px, py, 7 + t * 24, 0, Math.PI * 2); ctx.stroke(); ctx.restore();
        }
      }
      // Live active-operation beam + radial progress ring
      if (op) {
        const pct = clamp((snap.nowS - op.startS) / Math.max(1, op.durationS), 0.05, 1);
        let epx, epy, ep;
        const craftId = op.probeId ?? op.craftId ?? op.executorId ?? op.actorId;
        const craft = craftId != null ? core.getObjectById(craftId) : null;
        if (craft && craft.alive && craft.kind !== "STN" && craft.idx < frame.objCount) ep = projectHelio(objPos[craft.idx * 3], objPos[craft.idx * 3 + 1], objPos[craft.idx * 3 + 2]);
        else { const eIdx = BODY_INDEX.Earth * 3; ep = projectHelio(bodyPos[eIdx], bodyPos[eIdx + 1], bodyPos[eIdx + 2]); }
        epx = PROJ.x; epy = PROJ.y;
        if (ep) {
          ctx.save();
          ctx.strokeStyle = `rgba(${pal.signalRgb},0.55)`;
          ctx.lineWidth = 1.25;
          ctx.setLineDash([4, 3]);
          ctx.beginPath();
          ctx.moveTo(epx, epy);
          ctx.lineTo(px, py);
          ctx.stroke();
          ctx.restore();
        }
        ctx.strokeStyle = pal.signal;
        ctx.lineWidth = 2;
        ctx.beginPath();
        ctx.arc(px, py, 10, -Math.PI * 0.5, -Math.PI * 0.5 + pct * Math.PI * 2);
        ctx.stroke();
      }

      if (isMine || isSel || o.e >= 1) {
        const hitIndex = cam.hits.length; const hit = cam.hits[hitIndex] || (cam.hits[hitIndex] = {});
        hit.x = px; hit.y = py; hit.id = o.id; hit.prio = isSel ? 3 : 2;
      } else {
        const hitIndex = cam.hits.length; const hit = cam.hits[hitIndex] || (cam.hits[hitIndex] = {});
        hit.x = px; hit.y = py; hit.id = o.id; hit.prio = 1;
      }
      if (isSel) { selScreen = { x: px, y: py }; selObjMeta = o; }
    }
  }

  // 6. Selected object RF telemetry beam & reticle badge (powered directly by Odin WASM optics!)
  if (selScreen && selObjMeta) {
    const optics = core.evalObjectOptics(selObjMeta.idx, simNowS);
    if (optics) {
      const lp = projectHelio(optics.linkTarget[0], optics.linkTarget[1], optics.linkTarget[2]);
      const lpx = PROJ.x, lpy = PROJ.y;
      if (lp) {
        ctx.save();
        ctx.strokeStyle = optics.linkOk ? (optics.viaRelay ? pal.ok : `rgba(${pal.okRgb},0.45)`) : `rgba(${pal.signalRgb},0.35)`;
        ctx.lineWidth = 1.1;
        ctx.setLineDash(optics.linkOk ? [3, 3] : [2, 5]);
        ctx.beginPath();
        ctx.moveTo(lpx, lpy);
        ctx.lineTo(selScreen.x, selScreen.y);
        ctx.stroke();
        ctx.restore();
      }
    }
    const badgeCol = selObjMeta.own === snap.agency.id ? pal.ok : pal.signal;
    drawReticleBadge(ctx, selScreen.x, selScreen.y, selObjMeta.vis, badgeCol, pal);
  }

  // 7. Real-World Sky Layer (live CelesTrak GP + NASA/JPL NEOs + JWST SE-L2)
  if (rsActive) {
    const rsCat = core.getRealSkyCatalog();
    const rObjs = rsCat.objects || [];
    for (let i = 0; i < rObjs.length && i < frame.realCount; i++) {
      const ro = rObjs[i];
      if (cam.localOnly && ro.parent !== cam.centerBody && ro.id !== selectedRealId) continue;
      const ri = i * 6;
      if (!projectHelio(realPos[ri], realPos[ri + 1], realPos[ri + 2])) continue;
      const px = PROJ.x, py = PROJ.y;
      if (px < -20 || px > w + 20 || py < -20 || py > h + 20) continue;

      const isSel = ro.id === selectedRealId;
      const col = ro.pha ? pal.signal : "#6fd4ff";
      ctx.strokeStyle = col;
      ctx.fillStyle = col;
      ctx.lineWidth = 1.3;
      ctx.beginPath();
      ctx.moveTo(px, py - 4.5); ctx.lineTo(px + 4.5, py);
      ctx.lineTo(px, py + 4.5); ctx.lineTo(px - 4.5, py);
      ctx.closePath();
      ctx.stroke();
      if (isSel || ro.id === "NORAD-25544" || ro.id === "NORAD-50463" || ro.id === "JPL-99942") {
        ctx.fill();
        drawReticleBadge(ctx, px, py, `REAL · ${ro.name}`, col, pal);
      }
      const hi = cam.realHits.length; const hit = cam.realHits[hi] || (cam.realHits[hi] = {});
      hit.x = px; hit.y = py; hit.id = ro.id;
    }
  }

  if (cam._hoverTarget) {
    const t = cam._hoverTarget; ctx.save(); ctx.strokeStyle = `rgba(${pal.okRgb},0.72)`; ctx.lineWidth = 1;
    ctx.beginPath(); ctx.arc(t.x, t.y, 10, 0, Math.PI * 2); ctx.stroke();
    ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
    const label = String(t.name || t.id); ctx.fillStyle = pal.badgeBg; ctx.fillRect(t.x + 12, t.y - 17, ctx.measureText(label).width + 10, 16);
    ctx.fillStyle = pal.ink; ctx.fillText(label, t.x + 17, t.y - 6); ctx.restore();
  }
  ctx.restore();
}

export function bindViewportControls(canvas, cam, callbacks = {}) {
  if (!canvas || canvas._orbitBound) return;
  canvas._orbitBound = true;

  let dragging = false, moved = false, wasPinching = false, pinchCooldown = 0, lastX = 0, lastY = 0;
  let lastTapMs = 0, lastTapX = 0, lastTapY = 0, pinchDist = 0;
  const pointers = new Map();

  function nearest(x, y, radius = 22) {
    let best = null, bestScore = radius;
    const groups = [cam._bodyHits || [], cam.hits || [], cam.realHits || []];
    for (let g = 0; g < groups.length; g++) for (const h of groups[g]) {
      const d = Math.hypot(h.x - x, h.y - y); const score = d - (h.prio || 1) * 1.5;
      if (d <= radius && score < bestScore) { bestScore = score; best = { hit: h, group: g }; }
    }
    return best;
  }
  function pickAt(clientX, clientY, isDouble) {
    const rect = canvas.getBoundingClientRect(), x = clientX - rect.left, y = clientY - rect.top;
    const target = nearest(x, y, 22); if (!target) return;
    const h = target.hit;
    if (target.group === 0) {
      if (callbacks.onSelectBody) callbacks.onSelectBody(h.id, isDouble);
      else { cam.centerBody = h.id; cam.focusObjId = null; cam.focusRealId = null; cam.panKm = [0, 0, 0]; cam.localOnly = h.id !== "Sun"; }
      return;
    }
    if (target.group === 2) {
      if (isDouble && callbacks.onFocusReal) callbacks.onFocusReal(h.id);
      else if (callbacks.onSelectReal) callbacks.onSelectReal(h.id);
    } else if (isDouble && callbacks.onFocus) callbacks.onFocus(h.id);
    else if (callbacks.onSelect) callbacks.onSelect(h.id);
  }
  function hover(ev) {
    if (pointers.size) return;
    const r = canvas.getBoundingClientRect(), t = nearest(ev.clientX - r.left, ev.clientY - r.top);
    canvas.style.cursor = t ? "pointer" : "";
    cam._hoverTarget = t ? { ...t.hit, x: t.hit.x, y: t.hit.y, name: t.hit.name || t.hit.id } : null;
    if (callbacks.onHover) callbacks.onHover(t?.hit || null, ev.clientX - r.left, ev.clientY - r.top);
  }
  canvas.addEventListener("pointerdown", ev => {
    canvas.setPointerCapture?.(ev.pointerId);
    pointers.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
    if (pointers.size === 1) { dragging = true; moved = false; wasPinching = false; lastX = ev.clientX; lastY = ev.clientY; }
    else if (pointers.size === 2) { wasPinching = true; moved = true; const pts = [...pointers.values()]; pinchDist = Math.hypot(pts[0].x - pts[1].x, pts[0].y - pts[1].y); }
  });
  canvas.addEventListener("pointermove", ev => {
    if (!pointers.has(ev.pointerId)) { hover(ev); return; }
    pointers.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
    if (pointers.size === 2) { const pts = [...pointers.values()], d = Math.hypot(pts[0].x - pts[1].x, pts[0].y - pts[1].y); if (pinchDist > 4 && d > 4) { zoomByFactor(cam, pinchDist / d); pinchDist = d; moved = true; } return; }
    if (!dragging) return;
    const dx = ev.clientX - lastX, dy = ev.clientY - lastY; if (Math.hypot(dx, dy) > 3) moved = true;
    lastX = ev.clientX; lastY = ev.clientY; cam.yaw -= dx * 0.0075; cam.pitch = clamp(cam.pitch + dy * 0.0075, -1.48, 1.48);
  });
  canvas.addEventListener("pointerleave", () => { canvas.style.cursor = ""; cam._hoverTarget = null; if (callbacks.onHover) callbacks.onHover(null); });
  const endPointer = ev => {
    const normal = ev.type === "pointerup";
    pointers.delete(ev.pointerId);
    if (wasPinching) pinchCooldown = performance.now() + 350;
    if (pointers.size < 2) pinchDist = 0;
    if (pointers.size === 0) {
      if (normal && dragging && !moved && !wasPinching && performance.now() >= pinchCooldown) {
        const now = performance.now(), rect = canvas.getBoundingClientRect(), x = ev.clientX - rect.left, y = ev.clientY - rect.top;
        const isDouble = now - lastTapMs < 320 && Math.hypot(x - lastTapX, y - lastTapY) <= 16;
        lastTapMs = now; lastTapX = x; lastTapY = y; pickAt(ev.clientX, ev.clientY, isDouble);
      }
      dragging = false; wasPinching = false;
    }
  };
  canvas.addEventListener("pointerup", endPointer);
  canvas.addEventListener("pointercancel", endPointer);

  canvas.addEventListener("wheel", ev => {
    ev.preventDefault();
    zoomByFactor(cam, ev.deltaY > 0 ? 1.16 : 0.86);
  }, { passive: false });
}
