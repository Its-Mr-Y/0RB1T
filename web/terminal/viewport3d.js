// 0RB1T (0RB1T.MR-Y.DEV) -- High-Performance 3D Orbital Viewport, Spherical Horizon Optics & Multi-Touch Follow-Zoom
// Zero external dependencies; zero-allocation hot loop; full desktop mouse + mobile pinch/pan/double-tap support.
(function (global) {
  "use strict";

  const E = global.OrbitEngine;

  function mulberry(seed) {
    let a = seed >>> 0;
    return function () {
      a |= 0; a = (a + 0x6D2B79F5) | 0;
      let t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }

  function vAdd(a, b) { return [a[0]+b[0], a[1]+b[1], a[2]+b[2]]; }
  function vSub(a, b) { return [a[0]-b[0], a[1]-b[1], a[2]-b[2]]; }
  function vScale(a, s) { return [a[0]*s, a[1]*s, a[2]*s]; }
  function vDot(a, b) { return a[0]*b[0] + a[1]*b[1] + a[2]*b[2]; }
  function vCross(a, b) { return [a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]]; }
  function vLen(a) { return Math.hypot(a[0], a[1], a[2]); }
  function vNorm(a) { const l = vLen(a); return l < 1e-12 ? [1,0,0] : [a[0]/l, a[1]/l, a[2]/l]; }
  function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)); }

  // Exact 3D line-segment vs sphere occlusion test (used for RF telemetry occultation behind planets/moons!)
  function segmentBlockedBySphere(a, b, center, radius) {
    const abX = b[0] - a[0], abY = b[1] - a[1], abZ = b[2] - a[2];
    const ab2 = abX * abX + abY * abY + abZ * abZ;
    if (ab2 < 1e-9) return false;
    const acX = center[0] - a[0], acY = center[1] - a[1], acZ = center[2] - a[2];
    const t = clamp((acX * abX + acY * abY + acZ * abZ) / ab2, 0, 1);
    if (t <= 0.001 || t >= 0.999) return false;
    const dx = a[0] + abX * t - center[0];
    const dy = a[1] + abY * t - center[1];
    const dz = a[2] + abZ * t - center[2];
    return (dx * dx + dy * dy + dz * dz) < (radius * radius);
  }

  // Exact 3D planetary eclipse (umbra cylinder) + RF line-of-sight occultation with real rotating stations & relay fallback!
  function computeEclipseAndLink(st, obj, nowS, bodyCache) {
    const P = global.OrbitPhysics;
    const bc = bodyCache || E.computeAllBodyHelio(nowS, {});
    const parId = obj.orbit.parent;
    const parPos = bc[parId];
    const sunPos = bc.Sun;
    const objHelio = P ? P.resolveObjectHelio(obj, nowS, bc) : (() => {
      const rel = E.keplerToState(obj.orbit, nowS).p;
      return [parPos[0] + rel[0], parPos[1] + rel[1], parPos[2] + rel[2]];
    })();

    // 1. Solar illumination vs Planetary Umbra Eclipse
    let inEclipse = false;
    if (parId !== "Sun") {
      inEclipse = P
        ? P.isInPlanetaryEclipse3D(objHelio, parPos, sunPos, E.BODIES[parId].r)
        : (() => {
            const rel = [objHelio[0] - parPos[0], objHelio[1] - parPos[1], objHelio[2] - parPos[2]];
            const parR = E.BODIES[parId].r;
            const toSun = vNorm([sunPos[0] - parPos[0], sunPos[1] - parPos[1], sunPos[2] - parPos[2]]);
            const proj = rel[0] * toSun[0] + rel[1] * toSun[1] + rel[2] * toSun[2];
            if (proj >= 0) return false;
            const px = rel[0] - toSun[0] * proj, py = rel[1] - toSun[1] * proj, pz = rel[2] - toSun[2] * proj;
            return Math.hypot(px, py, pz) < parR * 1.02;
          })();
    }

    // 2. Real rotating Earth ground station + solar conjunction blackout + Lagrange/orbital relay routing!
    if (P && st) {
      const rt = P.findBestCommRoute(st, obj, nowS, bc);
      return {
        inEclipse,
        sunLabel: inEclipse ? "IN ECLIPSE" : "SUNLIT",
        linkOk: rt.ok,
        linkLabel: rt.label,
        viaRelay: rt.viaRelay,
        route: rt,
        objHelio: rt.objHelio,
        linkTarget: rt.linkTarget,
      };
    }

    return {
      inEclipse,
      sunLabel: inEclipse ? "IN ECLIPSE" : "SUNLIT",
      linkOk: true,
      linkLabel: "LINK UP (DIRECT)",
      viaRelay: null,
      route: null,
      objHelio,
      linkTarget: bc.Earth,
    };
  }

  // Fixed monochrome starfield (packed Float32Arrays for cache locality & fast iteration)
  const STAR_COUNT = 420;
  const STAR_X = new Float32Array(STAR_COUNT);
  const STAR_Y = new Float32Array(STAR_COUNT);
  const STAR_Z = new Float32Array(STAR_COUNT);
  const STAR_A = new Float32Array(STAR_COUNT);
  const STAR_S = new Float32Array(STAR_COUNT);
  (function initStars() {
    const rng = mulberry(90421);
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

  // LRU-bounded sprite & seamless horizon texture caches (keeps mobile GPU memory lean!)
  const BODY_SPRITES = new Map();
  const MAX_SPRITES = 48;
  const HORIZON_TILES = {};
  const BODY_POS_CACHE = {};
  const SCRATCH_REL = [0, 0, 0];

  function periodicNoise(u, v, freqX, freqY, seed) {
    const x = ((u % 1) + 1) % 1 * freqX;
    const y = ((v % 1) + 1) % 1 * freqY;
    const xi = Math.floor(x), yi = Math.floor(y);
    const xf = x - xi, yf = y - yi;
    const sx = xf * xf * (3 - 2 * xf), sy = yf * yf * (3 - 2 * yf);
    const h = (ix, iy) => {
      const wx = ((ix % freqX) + freqX) % freqX;
      const wy = ((iy % freqY) + freqY) % freqY;
      let n = (wx * 374761393 + wy * 668265263 + seed * 1442695041) | 0;
      n = Math.imul(n ^ (n >>> 13), 1274126177);
      return ((n ^ (n >>> 16)) >>> 0) / 4294967296;
    };
    const a = h(xi, yi), b = h(xi + 1, yi), c = h(xi, yi + 1), d = h(xi + 1, yi + 1);
    return a + (b - a) * sx + (c - a) * sy + (a - b - c + d) * sx * sy;
  }

  function fbmPeriodic(u, v, baseX, baseY, seed, octaves) {
    let val = 0, amp = 0.52, fx = baseX, fy = baseY;
    for (let o = 0; o < octaves; o++) {
      val += amp * periodicNoise(u, v, fx, fy, seed + o * 97);
      fx *= 2; fy *= 2; amp *= 0.5;
    }
    return val;
  }

  function getHorizonTile(bodyId) {
    if (HORIZON_TILES[bodyId]) return HORIZON_TILES[bodyId];
    const isNarrow = (window.innerWidth || 1024) < 768;
    const tw = isNarrow ? 512 : 640;
    const th = isNarrow ? 288 : 360;
    const nw = isNarrow ? 224 : 300;
    const nh = isNarrow ? 126 : 168;
    const oct = isNarrow ? 4 : 5;

    const cv = document.createElement("canvas");
    cv.width = tw; cv.height = th;
    const g = cv.getContext("2d");

    let seed = 4219;
    for (let i = 0; i < bodyId.length; i++) seed = (seed * 37 + bodyId.charCodeAt(i)) >>> 0;
    const rng = mulberry(seed);

    const isEarth = bodyId === "Earth";
    const isGas = bodyId === "Jupiter" || bodyId === "Saturn" || bodyId === "Uranus" || bodyId === "Neptune";

    const tmp = document.createElement("canvas");
    tmp.width = nw; tmp.height = nh;
    const tg = tmp.getContext("2d");
    const img = tg.createImageData(nw, nh);
    const data = img.data;

    if (isEarth) {
      for (let py = 0; py < nh; py++) {
        const v = py / nh;
        for (let px = 0; px < nw; px++) {
          const u = px / nw;
          const land = fbmPeriodic(u, v, 4, 2, seed, oct);
          const detail = fbmPeriodic(u, v, 10, 6, seed + 511, 3);
          const warp = (fbmPeriodic(u, v, 6, 3, seed + 999, 3) - 0.5) * 0.22;
          const cloud = fbmPeriodic(u + warp, v * 1.15 - warp * 0.5, 6, 4, seed + 1777, oct);
          let lum = land > 0.52 ? (86 + (land - 0.52) * 185 + detail * 28) : (30 + land * 42);
          if (cloud > 0.53) {
            const cAmt = clamp((cloud - 0.53) * 2.9, 0, 0.92);
            lum = lum * (1 - cAmt) + 226 * cAmt;
          }
          lum = clamp(Math.round(lum + (periodicNoise(u, v, 128, 72, seed + 33) - 0.5) * 14), 14, 240);
          const idx = (py * nw + px) * 4;
          data[idx] = lum; data[idx + 1] = lum; data[idx + 2] = Math.max(0, lum - 3); data[idx + 3] = 255;
        }
      }
      tg.putImageData(img, 0, 0);
      g.drawImage(tmp, 0, 0, tw, th);
    } else if (isGas) {
      for (let py = 0; py < nh; py++) {
        const v = py / nh;
        for (let px = 0; px < nw; px++) {
          const u = px / nw;
          const turb = (fbmPeriodic(u, v, 8, 6, seed + 77, 3) - 0.5) * 0.08;
          const band = 0.5 + 0.35 * Math.sin((v + turb) * Math.PI * 14) + 0.15 * Math.cos((v - turb) * Math.PI * 26);
          const lum = clamp(Math.round(58 + band * 150), 22, 228);
          const idx = (py * nw + px) * 4;
          data[idx] = lum; data[idx + 1] = lum; data[idx + 2] = Math.max(0, lum - 3); data[idx + 3] = 255;
        }
      }
      tg.putImageData(img, 0, 0);
      g.drawImage(tmp, 0, 0, tw, th);
    } else {
      for (let py = 0; py < nh; py++) {
        const v = py / nh;
        for (let px = 0; px < nw; px++) {
          const u = px / nw;
          const maria = fbmPeriodic(u, v, 4, 2, seed + 19, oct);
          const grit = fbmPeriodic(u, v, 16, 9, seed + 211, 3);
          const lum = clamp(Math.round(74 + maria * 72 + (grit - 0.5) * 44), 30, 200);
          const idx = (py * nw + px) * 4;
          data[idx] = lum; data[idx + 1] = lum; data[idx + 2] = Math.max(0, lum - 3); data[idx + 3] = 255;
        }
      }
      tg.putImageData(img, 0, 0);
      g.drawImage(tmp, 0, 0, tw, th);

      // Shaded impact craters with dramatic sunlit left rim & dark bowl shadow
      const craterCount = isNarrow ? 95 : 130;
      for (let c = 0; c < craterCount; c++) {
        const x = rng() * tw, y = rng() * th;
        const r = c < 20 ? (20 + rng() * 32) : (c < 55 ? (8 + rng() * 15) : (3 + rng() * 6));
        for (const ox of [-tw, 0, tw]) {
          const cx = x + ox;
          if (cx + r < -10 || cx - r > tw + 10) continue;
          g.strokeStyle = "rgba(236,234,228,0.34)";
          g.lineWidth = Math.max(1.2, r * 0.14);
          g.beginPath(); g.arc(cx, y, r * 1.05, 0, Math.PI * 2); g.stroke();
          const cg = g.createLinearGradient(cx - r, y - r * 0.3, cx + r, y + r * 0.3);
          cg.addColorStop(0, "rgba(18,20,21,0.82)");
          cg.addColorStop(0.48, "rgba(110,112,110,0.45)");
          cg.addColorStop(1, "rgba(236,234,228,0.68)");
          g.fillStyle = cg;
          g.beginPath(); g.arc(cx, y, r * 0.94, 0, Math.PI * 2); g.fill();
          g.strokeStyle = "rgba(244,242,236,0.65)";
          g.lineWidth = Math.max(1, r * 0.08);
          g.beginPath(); g.arc(cx, y, r, -Math.PI * 0.72, Math.PI * 0.25); g.stroke();
          g.strokeStyle = "rgba(10,12,13,0.75)";
          g.lineWidth = Math.max(1, r * 0.09);
          g.beginPath(); g.arc(cx + r * 0.06, y + r * 0.05, r * 0.96, Math.PI * 0.45, Math.PI * 1.25); g.stroke();
        }
      }
    }
    HORIZON_TILES[bodyId] = cv;
    return cv;
  }

  function getBodySprite(bodyId, lightAngleRad) {
    // 18 angular buckets (20 deg) keeps cache small & smooth while cutting GPU memory in half
    const q = Math.round((((lightAngleRad % (Math.PI * 2)) + Math.PI * 2) % (Math.PI * 2)) / (Math.PI * 2) * 18) % 18;
    const key = `${bodyId}_${q}`;
    if (BODY_SPRITES.has(key)) return BODY_SPRITES.get(key);
    if (BODY_SPRITES.size >= MAX_SPRITES) {
      BODY_SPRITES.delete(BODY_SPRITES.keys().next().value);
    }

    const size = 224, half = 112, rad = 110;
    const cv = document.createElement("canvas");
    cv.width = size; cv.height = size;
    const g = cv.getContext("2d");

    const lx = Math.cos((q / 18) * Math.PI * 2);
    const ly = Math.sin((q / 18) * Math.PI * 2);
    const lz = 0.42;
    const lLen = Math.hypot(lx, ly, lz);
    const L = [lx / lLen, ly / lLen, lz / lLen];

    if (bodyId === "Sun") {
      const grad = g.createRadialGradient(half, half, 2, half, half, rad);
      grad.addColorStop(0, "#f5f3ec");
      grad.addColorStop(0.68, "#e3e0d8");
      grad.addColorStop(1, "rgba(227,224,216,0)");
      g.fillStyle = grad;
      g.beginPath(); g.arc(half, half, rad, 0, Math.PI * 2); g.fill();
      BODY_SPRITES.set(key, cv);
      return cv;
    }

    g.save();
    g.beginPath(); g.arc(half, half, rad, 0, Math.PI * 2); g.clip();
    const tile = getHorizonTile(bodyId);
    const crop = Math.min(tile.width, tile.height);
    g.drawImage(tile, 0, 0, crop, crop, 0, 0, size, size);

    const shGrad = g.createRadialGradient(
      half + L[0] * rad * 0.42, half - L[1] * rad * 0.42, rad * 0.12,
      half + L[0] * rad * 0.25, half - L[1] * rad * 0.25, rad * 1.18
    );
    shGrad.addColorStop(0, "rgba(245,243,237,0.28)");
    shGrad.addColorStop(0.55, "rgba(18,20,22,0.18)");
    shGrad.addColorStop(0.84, "rgba(10,12,13,0.88)");
    shGrad.addColorStop(1, "rgba(8,10,11,0.98)");
    g.fillStyle = shGrad;
    g.fillRect(0, 0, size, size);

    g.strokeStyle = "rgba(230,228,222,0.26)";
    g.lineWidth = 1;
    g.beginPath(); g.arc(half, half, rad - 0.5, 0, Math.PI * 2); g.stroke();
    g.restore();

    BODY_SPRITES.set(key, cv);
    return cv;
  }

  const AST_MESHES = {};
  function getAsteroidMesh(id) {
    if (AST_MESHES[id]) return AST_MESHES[id];
    const rng = mulberry((id * 2654435761) >>> 0);
    const rings = 5, segs = 9, verts = [];
    const ax = 0.85 + rng() * 0.45, ay = 0.72 + rng() * 0.4, az = 0.65 + rng() * 0.35;
    for (let r = 0; r <= rings; r++) {
      const phi = (r / rings) * Math.PI;
      for (let s = 0; s < segs; s++) {
        const th = (s / segs) * Math.PI * 2;
        const bump = 0.76 + 0.36 * rng() + 0.14 * Math.sin(th * 3 + r);
        verts.push([
          ax * bump * Math.sin(phi) * Math.cos(th),
          ay * bump * Math.sin(phi) * Math.sin(th),
          az * bump * Math.cos(phi),
        ]);
      }
    }
    const faces = [];
    for (let r = 0; r < rings; r++) {
      for (let s = 0; s < segs; s++) {
        const ns = (s + 1) % segs;
        const i0 = r * segs + s, i1 = r * segs + ns, i2 = (r + 1) * segs + ns, i3 = (r + 1) * segs + s;
        faces.push([i0, i1, i2], [i0, i2, i3]);
      }
    }
    const mesh = { verts, faces, spin: 0.25 + rng() * 0.45 };
    AST_MESHES[id] = mesh;
    return mesh;
  }

  const PRESETS = {
    Earth_LEO:      { body: "Earth",   dist: 24000,            yaw: 0.72, pitch: 0.44, localOnly: true,  label: "EARTH LEO" },
    Luna_System:    { body: "Moon",    dist: 10500,            yaw: 0.85, pitch: 0.36, localOnly: true,  label: "LUNA" },
    Mars_System:    { body: "Mars",    dist: 32000,            yaw: 0.75, pitch: 0.44, localOnly: true,  label: "MARS" },
    Jupiter_System: { body: "Jupiter", dist: 2700000,          yaw: 0.88, pitch: 0.38, localOnly: true,  label: "JUPITER" },
    Inner_System:   { body: "Sun",     dist: 3.1 * E.AU_KM,    yaw: 0.65, pitch: 0.56, localOnly: false, label: "INNER SYSTEM" },
    Belt_Jupiter:   { body: "Sun",     dist: 10.5 * E.AU_KM,   yaw: 0.72, pitch: 0.55, localOnly: false, label: "BELT + JUPITER" },
    Solar_Full:     { body: "Sun",     dist: 48.0 * E.AU_KM,   yaw: 0.80, pitch: 0.60, localOnly: false, label: "SOLAR SYSTEM" },
  };

  const MAX_HITS = 2200;

  function createCamera() {
    const p = PRESETS.Earth_LEO;
    return {
      preset: "Earth_LEO",
      centerBody: p.body,
      localOnly: p.localOnly,
      focusObjId: null,
      focusRealId: null,
      yaw: p.yaw,
      pitch: p.pitch,
      targetYaw: p.yaw,
      targetPitch: p.pitch,
      distKm: p.dist,
      targetDistKm: p.dist,
      panKm: [0, 0, 0],
      gridOn: true,
      orbitsOn: true,
      labelsOn: true,
      // Zero-allocation flat typed hit buffers!
      hitCount: 0,
      hitX: new Float32Array(MAX_HITS),
      hitY: new Float32Array(MAX_HITS),
      hitId: new Uint32Array(MAX_HITS),
      realHits: [],
      hoverId: null,
      hoverRealId: null,
      lastScaleKmPerPx: 1,
    };
  }

  function setPreset(cam, presetId) {
    const p = PRESETS[presetId] || PRESETS.Earth_LEO;
    cam.preset = presetId;
    cam.centerBody = p.body;
    cam.localOnly = p.localOnly;
    cam.focusObjId = null;
    cam.focusRealId = null;
    cam.targetYaw = p.yaw;
    cam.targetPitch = p.pitch;
    cam.targetDistKm = p.dist;
    cam.panKm[0] = 0; cam.panKm[1] = 0; cam.panKm[2] = 0;
  }

  function focusRealObject(cam, realObj) {
    if (!realObj) return;
    cam.focusObjId = null;
    cam.focusRealId = realObj.id;
    cam.centerBody = realObj.lagrange === "SE-L2" ? "Sun" : realObj.parent;
    cam.localOnly = realObj.parent === "Earth" && !realObj.lagrange;
    cam.panKm[0] = 0; cam.panKm[1] = 0; cam.panKm[2] = 0;
    if (realObj.parent === "Earth") {
      cam.targetDistKm = realObj.category === "GEO" ? 18000 : (realObj.category === "NAV" ? 12000 : 2800);
      cam.targetYaw = -Math.PI * 0.36;
      cam.targetPitch = 0.34;
    } else if (realObj.lagrange === "SE-L2") {
      cam.targetDistKm = 1800000;
      cam.targetYaw = 0.65;
      cam.targetPitch = 0.32;
    } else {
      cam.targetDistKm = 0.45 * E.AU_KM;
      cam.targetYaw = 0.68;
      cam.targetPitch = 0.42;
    }
  }

  function focusObject(cam, st, obj) {
    if (!obj || !obj.alive) return;
    cam.focusRealId = null;
    cam.focusObjId = obj.id;
    cam.centerBody = obj.orbit.parent;
    cam.localOnly = obj.orbit.parent !== "Sun";
    cam.panKm[0] = 0; cam.panKm[1] = 0; cam.panKm[2] = 0;

    if (obj.kind === "MOON") {
      const b = E.BODIES[obj.moonBody];
      cam.targetDistKm = (b ? b.r : 1200) * 3.8;
      cam.targetYaw = -Math.PI * 0.38;
      cam.targetPitch = 0.24;
    } else if (obj.kind === "AST" || obj.kind === "COM") {
      const rKm = Math.max(0.45, (obj.radiusM || 500) / 1000);
      cam.targetDistKm = clamp(rKm * 6.5, 2.8, 180.0);
      cam.targetYaw = -Math.PI * 0.45;
      cam.targetPitch = 0.22;
    } else if (obj.kind === "STN") {
      cam.targetDistKm = 0.78;
      cam.targetYaw = -Math.PI * 0.36;
      cam.targetPitch = 0.30;
    } else {
      cam.targetDistKm = 0.30;
      cam.targetYaw = -Math.PI * 0.36;
      cam.targetPitch = 0.34;
    }
  }

  function exitFocus(cam) {
    if (cam.focusObjId == null && cam.focusRealId == null) return;
    cam.focusObjId = null;
    cam.focusRealId = null;
    const presetForBody = {
      Earth: "Earth_LEO", Moon: "Luna_System", Mars: "Mars_System",
      Jupiter: "Jupiter_System", Sun: "Belt_Jupiter"
    }[cam.centerBody] || "Earth_LEO";
    setPreset(cam, presetForBody);
  }

  function zoomByFactor(cam, factor) {
    const minD = (cam.focusObjId != null || cam.focusRealId != null) ? 0.05 : 650;
    const maxD = 85 * E.AU_KM;
    cam.targetDistKm = clamp(cam.targetDistKm * factor, minD, maxD);
  }

  function stepCamera(cam, dtSec) {
    const k = 1 - Math.exp(-Math.min(0.1, dtSec) * 9.5);
    cam.yaw += (cam.targetYaw - cam.yaw) * k;
    cam.pitch += (cam.targetPitch - cam.pitch) * k;
    const logCur = Math.log(Math.max(0.02, cam.distKm));
    const logTgt = Math.log(Math.max(0.02, cam.targetDistKm));
    cam.distKm = Math.exp(logCur + (logTgt - logCur) * k);
  }

  function orientPoint(local, xAxis, yAxis, zAxis) {
    return [
      local[0]*xAxis[0] + local[1]*yAxis[0] + local[2]*zAxis[0],
      local[0]*xAxis[1] + local[1]*yAxis[1] + local[2]*zAxis[1],
      local[0]*xAxis[2] + local[1]*yAxis[2] + local[2]*zAxis[2],
    ];
  }

  // Exact 3D spherical limb renderer (supports both dark space shading and 04C archival paper vector globe!)
  function drawBody3D(ctx, body, bodyPosRel, camOffset, fwd, right, up, focal, w, h, sunHelio, bodyHelioPos, orbitAngle, pal) {
    const D = vSub(bodyPosRel, camOffset);
    const L = vLen(D);
    const R = body.r;
    if (L <= R * 1.001) return null;

    const dHat = vScale(D, 1 / L);
    const czCenter = vDot(D, fwd);
    const sinAlpha = clamp(R / L, 0, 0.9999);

    const toSun = body.id === "Sun" ? [1, 0, 0] : vNorm(vSub(sunHelio, bodyHelioPos));
    const lightAngle = Math.atan2(vDot(toSun, up), vDot(toSun, right));

    // Use centered sphere projection whenever looking toward the planet globe (even very close up),
    // and switch to curved horizon ridge optics when orbiting tangentially above a nearby planet/moon!
    if ((L > R * 2.15 && czCenter > L * 0.25) || czCenter > L * 0.62) {
      const cx = vDot(D, right), cy = vDot(D, up);
      const sx = w * 0.5 + (cx / czCenter) * focal;
      const sy = h * 0.5 - (cy / czCenter) * focal;
      const radPx = (R / Math.sqrt(Math.max(1, L*L - R*R))) * focal * (L / czCenter);
      const drawR = Math.max(body.id === "Sun" ? 5 : (body.isMoon ? 3 : 4), radPx);
      if (sx < -drawR - 20 || sx > w + drawR + 20 || sy < -drawR - 20 || sy > h + drawR + 20) return null;

      if (pal && pal.isPaper) {
        if (body.id === "Sun") {
          ctx.fillStyle = pal.sunFill;
          ctx.beginPath(); ctx.arc(sx, sy, Math.max(5, Math.min(drawR, 26)), 0, Math.PI * 2); ctx.fill();
          ctx.strokeStyle = pal.bodyGrid; ctx.lineWidth = 1;
          ctx.beginPath(); ctx.arc(sx, sy, Math.max(9, Math.min(drawR * 1.45, 36)), 0, Math.PI * 2); ctx.stroke();
        } else if (drawR >= 6 && drawR <= 2800) {
          ctx.save();
          ctx.beginPath(); ctx.arc(sx, sy, drawR, 0, Math.PI * 2); ctx.fillStyle = pal.bodyFill; ctx.fill();
          ctx.clip();
          // Subtle archival paper meridian/parallel grid lines
          ctx.strokeStyle = pal.bodyGrid;
          ctx.lineWidth = 0.9;
          for (const f of [-0.6, -0.3, 0, 0.3, 0.6]) {
            const ry = drawR * Math.sqrt(Math.max(0.02, 1 - f * f));
            ctx.beginPath();
            ctx.ellipse(sx, sy + f * drawR, ry, Math.max(1.5, ry * 0.16), 0, 0, Math.PI * 2);
            ctx.stroke();
          }
          for (const mf of [0.28, 0.62, 0.88]) {
            ctx.beginPath();
            ctx.ellipse(sx, sy, drawR * mf, drawR, 0, 0, Math.PI * 2);
            ctx.stroke();
          }
          // Soft graphite night-side shade opposite sun direction
          const gx = sx - Math.cos(lightAngle) * drawR * 0.45;
          const gy = sy + Math.sin(lightAngle) * drawR * 0.45;
          const sg = ctx.createRadialGradient(gx, gy, drawR * 0.1, sx, sy, drawR * 1.15);
          sg.addColorStop(0, "rgba(20,24,28,0.22)");
          sg.addColorStop(0.55, "rgba(20,24,28,0.08)");
          sg.addColorStop(1, "rgba(246,244,238,0)");
          ctx.fillStyle = sg;
          ctx.fillRect(sx - drawR, sy - drawR, drawR * 2, drawR * 2);
          ctx.restore();

          ctx.strokeStyle = pal.bodyStroke;
          ctx.lineWidth = 1.25;
          ctx.beginPath(); ctx.arc(sx, sy, drawR, 0, Math.PI * 2); ctx.stroke();
          if (body.id === "Saturn") {
            ctx.strokeStyle = "rgba(24,28,32,0.55)";
            ctx.lineWidth = Math.max(1.4, drawR * 0.14);
            ctx.beginPath();
            ctx.ellipse(sx, sy, drawR * 2.15, drawR * 0.55, -0.22, 0, Math.PI * 2);
            ctx.stroke();
          }
        } else if (drawR < 6) {
          ctx.fillStyle = body.isMoon ? "#6d747b" : "#1c2024";
          ctx.beginPath(); ctx.arc(sx, sy, drawR, 0, Math.PI * 2); ctx.fill();
        }
        return { sx, sy, drawR, isHorizon: false };
      }

      if (drawR >= 6 && drawR <= 2800) {
        const sprite = getBodySprite(body.id, lightAngle);
        ctx.drawImage(sprite, sx - drawR, sy - drawR, drawR * 2, drawR * 2);
        if (body.id === "Saturn") {
          ctx.strokeStyle = "rgba(220,218,212,0.52)";
          ctx.lineWidth = Math.max(1.5, drawR * 0.17);
          ctx.beginPath();
          ctx.ellipse(sx, sy, drawR * 2.15, drawR * 0.55, -0.22, 0, Math.PI * 2);
          ctx.stroke();
        }
      } else if (drawR < 6) {
        ctx.fillStyle = body.id === "Sun" ? "#f2f0ea" : (body.isMoon ? "#9ea2a5" : "#d8d6cf");
        ctx.beginPath(); ctx.arc(sx, sy, drawR, 0, Math.PI * 2); ctx.fill();
      }
      return { sx, sy, drawR, isHorizon: false };
    }

    // Close orbital horizon mode: exact 3D tangent limb circle projection
    const cLimb = vScale(dHat, L - (R * R) / L);
    const rLimb = R * Math.sqrt(Math.max(0.0001, 1 - sinAlpha * sinAlpha));
    const tmp = Math.abs(vDot(dHat, [0, 0, 1])) < 0.9 ? [0, 0, 1] : [1, 0, 0];
    const uLimb = vNorm(vCross(dHat, tmp));
    const vLimb = vCross(dHat, uLimb);

    const downY = -vDot(dHat, up);
    const bins = 56;
    const binX = new Float32Array(bins);
    const binY = new Float32Array(bins);
    const binHas = new Uint8Array(bins);
    let minY = Infinity, maxY = -Infinity;
    const segs = 72;

    for (let i = 0; i <= segs; i++) {
      const t = (i / segs) * Math.PI * 2;
      const ct = Math.cos(t) * rLimb, st = Math.sin(t) * rLimb;
      const p3x = cLimb[0] + uLimb[0]*ct + vLimb[0]*st;
      const p3y = cLimb[1] + uLimb[1]*ct + vLimb[1]*st;
      const p3z = cLimb[2] + uLimb[2]*ct + vLimb[2]*st;
      const cz = p3x*fwd[0] + p3y*fwd[1] + p3z*fwd[2];
      if (cz <= 0.1) continue;
      const sx = w * 0.5 + ((p3x*right[0] + p3y*right[1] + p3z*right[2]) / cz) * focal;
      const sy = h * 0.5 - ((p3x*up[0] + p3y*up[1] + p3z*up[2]) / cz) * focal;
      if (sx < -w || sx > w * 2 || sy < -h || sy > h * 2) continue;
      if (sy < minY) minY = sy;
      if (sy > maxY) maxY = sy;
      const bi = clamp(Math.floor(((sx + 80) / (w + 160)) * bins), 0, bins - 1);
      if (!binHas[bi] || (downY >= 0 ? sy < binY[bi] : sy > binY[bi])) {
        binHas[bi] = 1; binX[bi] = sx; binY[bi] = sy;
      }
    }

    const ridge = [];
    for (let i = 0; i < bins; i++) if (binHas[i]) ridge.push([binX[i], binY[i]]);
    if (ridge.length < 3) return null;

    const tile = getHorizonTile(body.id);
    ctx.save();
    ctx.beginPath();
    ctx.moveTo(ridge[0][0], ridge[0][1]);
    for (let i = 1; i < ridge.length; i++) ctx.lineTo(ridge[i][0], ridge[i][1]);
    const closeY = downY >= 0 ? h + 40 : -40;
    ctx.lineTo(ridge[ridge.length - 1][0], closeY);
    ctx.lineTo(ridge[0][0], closeY);
    ctx.closePath();
    ctx.clip();

    const scrollPx = (((orbitAngle * 1400) % tile.width) + tile.width) % tile.width;
    const topY = downY >= 0 ? Math.max(-40, minY - 12) : Math.min(h + 40, maxY - tile.height + 12);
    for (let x = -scrollPx - tile.width; x < w + tile.width; x += tile.width) {
      ctx.drawImage(tile, x, topY, tile.width, Math.max(tile.height, h - topY + 60));
    }

    const termGrad = ctx.createLinearGradient(w * 0.15, topY, w * 0.85, topY + h * 0.55);
    termGrad.addColorStop(0, "rgba(244,242,236,0.16)");
    termGrad.addColorStop(0.45, "rgba(18,20,22,0.14)");
    termGrad.addColorStop(0.78, "rgba(10,12,13,0.78)");
    termGrad.addColorStop(1, "rgba(8,10,11,0.96)");
    ctx.fillStyle = termGrad;
    ctx.fillRect(0, 0, w, h);
    ctx.restore();

    ctx.strokeStyle = "rgba(229,227,221,0.34)";
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.moveTo(ridge[0][0], ridge[0][1]);
    for (let i = 1; i < ridge.length; i++) ctx.lineTo(ridge[i][0], ridge[i][1]);
    ctx.stroke();

    const mid = ridge[Math.floor(ridge.length * 0.54)];
    return { sx: mid[0], sy: mid[1] + (downY >= 0 ? 54 : -54), drawR: 999, isHorizon: true, bodyName: body.name };
  }

  function drawCloseUpObject3D(ctx, obj, nowS, projectPt, sunDirFromObj, velDir, radDir, scaleKm) {
    const xA = vNorm(velDir);
    const zA = vNorm(vSub(radDir, vScale(xA, vDot(radDir, xA))));
    const yA = vCross(zA, xA);

    const drawSeg = (a, b, col, lw) => {
      const pa = projectPt(vScale(orientPoint(a, xA, yA, zA), scaleKm));
      const pb = projectPt(vScale(orientPoint(b, xA, yA, zA), scaleKm));
      if (!pa || !pb) return;
      ctx.strokeStyle = col; ctx.lineWidth = lw;
      ctx.beginPath(); ctx.moveTo(pa.x, pa.y); ctx.lineTo(pb.x, pb.y); ctx.stroke();
    };
    const drawPoly = (pts, fill, stroke, lw = 1) => {
      const scr = [];
      for (const p of pts) {
        const sp = projectPt(vScale(orientPoint(p, xA, yA, zA), scaleKm));
        if (!sp) return;
        scr.push(sp);
      }
      ctx.beginPath();
      ctx.moveTo(scr[0].x, scr[0].y);
      for (let i = 1; i < scr.length; i++) ctx.lineTo(scr[i].x, scr[i].y);
      ctx.closePath();
      if (fill) { ctx.fillStyle = fill; ctx.fill(); }
      if (stroke) { ctx.strokeStyle = stroke; ctx.lineWidth = lw; ctx.stroke(); }
    };

    if (obj.kind === "AST" || obj.kind === "COM") {
      const mesh = getAsteroidMesh(obj.id);
      const ang = (nowS * 0.035 * mesh.spin) % (Math.PI * 2);
      const ca = Math.cos(ang), sa = Math.sin(ang);
      const rotV = mesh.verts.map(v => [v[0]*ca - v[1]*sa, v[0]*sa + v[1]*ca, v[2]]);
      const tris = [];
      for (const f of mesh.faces) {
        const v0 = orientPoint(rotV[f[0]], xA, yA, zA);
        const v1 = orientPoint(rotV[f[1]], xA, yA, zA);
        const v2 = orientPoint(rotV[f[2]], xA, yA, zA);
        const p0 = projectPt(vScale(v0, scaleKm));
        const p1 = projectPt(vScale(v1, scaleKm));
        const p2 = projectPt(vScale(v2, scaleKm));
        if (!p0 || !p1 || !p2) continue;
        if ((p1.x - p0.x) * (p2.y - p0.y) - (p1.y - p0.y) * (p2.x - p0.x) > 0) continue;
        const n = vNorm(vCross(vSub(v1, v0), vSub(v2, v0)));
        const lit = clamp(vDot(n, sunDirFromObj) * 0.8 + 0.2, 0.08, 1.0);
        tris.push({ z: (p0.z + p1.z + p2.z) / 3, pts: [p0, p1, p2], lum: Math.round(24 + lit * 204) });
      }
      tris.sort((a, b) => b.z - a.z);
      ctx.strokeStyle = "rgba(16,18,20,0.52)";
      ctx.lineWidth = 0.7;
      for (const t of tris) {
        ctx.fillStyle = `rgb(${t.lum},${t.lum},${Math.max(0, t.lum - 4)})`;
        ctx.beginPath();
        ctx.moveTo(t.pts[0].x, t.pts[0].y);
        ctx.lineTo(t.pts[1].x, t.pts[1].y);
        ctx.lineTo(t.pts[2].x, t.pts[2].y);
        ctx.closePath();
        ctx.fill(); ctx.stroke();
      }
      if (obj.kind === "COM") {
        const tailDir = vScale(sunDirFromObj, -1);
        const p0 = projectPt([0, 0, 0]);
        const p1 = projectPt(vScale(tailDir, scaleKm * 9.5));
        if (p0 && p1) {
          const grad = ctx.createLinearGradient(p0.x, p0.y, p1.x, p1.y);
          grad.addColorStop(0, "rgba(232,230,224,0.5)");
          grad.addColorStop(1, "rgba(232,230,224,0)");
          ctx.strokeStyle = grad; ctx.lineWidth = 14;
          ctx.beginPath(); ctx.moveTo(p0.x, p0.y); ctx.lineTo(p1.x, p1.y); ctx.stroke();
        }
      }
      return;
    }

    if (obj.kind === "DEB") {
      const ang = nowS * 0.85 + obj.id;
      const ca = Math.cos(ang), sa = Math.sin(ang);
      const R = (p) => [p[0]*ca - p[2]*sa, p[1], p[0]*sa + p[2]*ca];
      drawPoly([R([-0.9,-0.25,0.1]), R([0.8,-0.4,-0.1]), R([0.5,0.5,0.2]), R([-0.6,0.35,-0.15])],
        "#7d8387", "#e8e6e0", 1.2);
      drawSeg(R([-0.5,0,0]), R([0.6,0.1,0.1]), "#141719", 1);
      return;
    }

    if (obj.kind === "UNID") {
      const ang = nowS * 0.45;
      const c = Math.cos(ang), s = Math.sin(ang);
      const pts = [[c,s,0],[-s,c,0],[-c,-s,0],[s,-c,0],[0,0,1.1],[0,0,-1.1]];
      for (let i = 0; i < 4; i++) {
        drawSeg(pts[i], pts[(i+1)%4], "#e27d4c", 1.2);
        drawSeg(pts[i], pts[4], "#e8e6e0", 1);
        drawSeg(pts[i], pts[5], "#8a9094", 1);
      }
      return;
    }

    if (obj.kind === "STN") {
      drawSeg([-2.4, 0, 0], [2.4, 0, 0], "#e8e6e0", 2.2);
      for (const sx of [-1.9, -1.35, 1.35, 1.9]) {
        drawPoly([[sx-0.2, 0.25, 0], [sx+0.2, 0.25, 0], [sx+0.2, 1.85, 0], [sx-0.2, 1.85, 0]], "rgba(56,62,66,0.9)", "#d0d2ce", 1);
        drawPoly([[sx-0.2, -0.25, 0], [sx+0.2, -0.25, 0], [sx+0.2, -1.85, 0], [sx-0.2, -1.85, 0]], "rgba(56,62,66,0.9)", "#d0d2ce", 1);
      }
      drawPoly([[-0.65,-0.28,0.28],[0.65,-0.28,0.28],[0.65,0.28,0.28],[-0.65,0.28,0.28]], "#cecfc9", "#121415", 1);
      drawPoly([[-0.65,-0.28,-0.28],[0.65,-0.28,-0.28],[0.65,-0.28,0.28],[-0.65,-0.28,0.28]], "#7c8285", "#121415", 1);
      drawPoly([[-0.25,-0.85,0.22],[0.25,-0.85,0.22],[0.25,0.85,0.22],[-0.25,0.85,0.22]], "#e2e0da", "#121415", 1);
      drawSeg([0, 0, 0.28], [0, 0, 0.95], "#e27d4c", 1.6);
      return;
    }

    const tumble = obj.kind === "DER" ? nowS * 0.25 : 0;
    const ct = Math.cos(tumble), stn = Math.sin(tumble);
    const R = (p) => tumble ? [p[0]*ct - p[1]*stn, p[0]*stn + p[1]*ct, p[2]] : p;

    drawPoly([R([-0.24, 0.45, 0]), R([0.24, 0.45, 0]), R([0.24, 2.25, 0]), R([-0.24, 2.25, 0])], "rgba(42,48,52,0.94)", "#d2d4d0", 1);
    drawSeg(R([0, 0.45, 0]), R([0, 2.25, 0]), "#7b8185", 0.9);
    const bend = obj.kind === "DER" ? 0.42 : 0;
    drawPoly([R([-0.24, -0.45, 0]), R([0.24, -0.45, 0]), R([0.24 + bend, -2.05, bend]), R([-0.24 + bend, -2.05, bend])], "rgba(42,48,52,0.94)", obj.kind === "DER" ? "#7c8185" : "#d2d4d0", 1);

    const bx = 0.44, by = 0.38, bz = 0.36;
    drawPoly([R([-bx,-by,bz]), R([bx,-by,bz]), R([bx,by,bz]), R([-bx,by,bz])], "#e8e6e0", "#111315", 1.1);
    drawPoly([R([-bx,-by,-bz]), R([bx,-by,-bz]), R([bx,-by,bz]), R([-bx,-by,bz])], "#7c8286", "#111315", 1.1);
    drawPoly([R([bx,-by,-bz]), R([bx,by,-bz]), R([bx,by,bz]), R([bx,-by,bz])], "#a9adaa", "#111315", 1.1);

    drawSeg(R([0, 0, bz]), R([0.15, 0, bz + 0.56]), "#e8e6e0", 1.5);
    const dishPts = [];
    for (let i = 0; i < 8; i++) {
      const a = (i / 8) * Math.PI * 2;
      dishPts.push(R([0.15 + Math.cos(a)*0.32, Math.sin(a)*0.32, bz + 0.54]));
    }
    drawPoly(dishPts, "rgba(232,230,224,0.22)", "#e8e6e0", 1.1);
    drawSeg(R([-bx, 0, 0]), R([-bx - 0.42, 0.16, 0]), "#b6b8b5", 1.1);
    drawSeg(R([-bx, 0, 0]), R([-bx - 0.42, -0.16, 0]), "#b6b8b5", 1.1);
    drawSeg(R([-bx - 0.42, 0.16, 0]), R([-bx - 0.42, -0.16, 0]), "#e27d4c", 1.2);
  }

  function drawCallout(ctx, x, y, text, dx, dy, accentColor) {
    const bx = x + dx, by = y + dy;
    ctx.strokeStyle = accentColor || "#e8e6e0";
    ctx.lineWidth = 1.2;
    ctx.strokeRect(x - 4, y - 4, 8, 8);

    const elbowX = bx + (dx < 0 ? 14 : -14);
    ctx.strokeStyle = "rgba(232,230,224,0.7)";
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(x + (dx < 0 ? -4 : 4), y);
    ctx.lineTo(elbowX, by);
    ctx.lineTo(bx, by);
    ctx.stroke();

    ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
    const tw = ctx.measureText(text).width + 14;
    const rx = dx < 0 ? bx - tw : bx;
    ctx.fillStyle = "rgba(10,12,13,0.92)";
    ctx.fillRect(rx, by - 9, tw, 18);
    ctx.strokeStyle = accentColor || "#4b5054";
    ctx.strokeRect(rx, by - 9, tw, 18);
    ctx.fillStyle = accentColor || "#e8e6e0";
    ctx.fillText(text, rx + 7, by + 3.5);
  }

  const REAL_BODY_CACHE = {};

  function renderViewport3D(canvas, st, cam, selectedObjId, previewOffsetS = 0, selectedRealId = null) {
    if (!canvas) return;
    const cssW = canvas.clientWidth || 780;
    const cssH = canvas.clientHeight || 480;
    const isMobile = cssW < 640;
    // Cap DPR at 1.5 on phones (saves 75% fill-rate on 3x OLED screens!) and 2.0 on desktop
    const dpr = Math.min(window.devicePixelRatio || 1, isMobile ? 1.5 : 2);
    const tgtW = Math.round(cssW * dpr), tgtH = Math.round(cssH * dpr);
    if (canvas.width !== tgtW || canvas.height !== tgtH) {
      canvas.width = tgtW;
      canvas.height = tgtH;
    }
    const ctx = canvas.getContext("2d", { alpha: false });
    ctx.save();
    ctx.scale(dpr, dpr);
    const w = cssW, h = cssH;
    const halfW = w * 0.5, halfH = h * 0.5;

    const pal = (global.OrbitTheme && global.OrbitTheme.getPalette)
      ? global.OrbitTheme.getPalette()
      : {
          isPaper: false, signal: "#e27d4c", signalRgb: "226,125,76", ok: "#88b594", okRgb: "136,181,148",
          bg: "#0a0c0d", starLo: "rgba(229,227,221,0.26)", starHi: "rgba(229,227,221,0.58)",
          grid: "rgba(130,138,144,0.22)", ecliptic: "rgba(116,124,130,0.16)", ruler: "rgba(150,156,160,0.42)",
          orbit: "rgba(140,146,150,0.22)", ink: "#e8e6e0", inkMid: "#b6b8b5", inkDim: "#7c8185",
          badgeBg: "rgba(10,12,13,0.92)", badgeRule: "#3a3f43", umbraFill: "rgba(6,8,10,0.44)",
          umbraStroke: "rgba(120,126,132,0.22)", satFill: "rgba(229,227,221,0.85)", debFill: "rgba(130,136,142,0.52)",
          astFill: "rgba(182,184,181,0.68)", derStroke: "#9da2a6", prbMine: "#e8e6e0", prbOther: "#b6b8b5",
          linkDirect: "rgba(232,230,224,0.34)",
        };

    ctx.fillStyle = pal.bg;
    ctx.fillRect(0, 0, w, h);

    const RS = global.OrbitRealSky || null;
    const rsMode = RS ? RS.getMode() : "OFF";
    const rsActive = rsMode !== "OFF";
    const rsOnly = rsMode === "ONLY";
    const nowUtcS = (Date.now() / 1000) + (previewOffsetS || 0);
    const nowS = rsOnly ? nowUtcS : (st.nowS + (previewOffsetS || 0));
    // Compute all 19 Solar System body positions ONCE per frame!
    E.computeAllBodyHelio(nowS, BODY_POS_CACHE);
    if (rsActive) E.computeAllBodyHelio(nowUtcS, REAL_BODY_CACHE);

    const _fObj = (!rsOnly && cam.focusObjId != null) ? E.getObjectById(st, cam.focusObjId) : null;
    const focusObj = (_fObj && _fObj.alive) ? _fObj : null;
    if (!rsOnly && cam.focusObjId != null && !focusObj) cam.focusObjId = null;
    const focusRealObj = (rsActive && cam.focusRealId && RS) ? RS.getById(cam.focusRealId) : null;
    if (cam.focusRealId && !focusRealObj) cam.focusRealId = null;

    let pivotHelio, focusStateRel = null, focusParent = cam.centerBody;
    let Ux = [1, 0, 0], Uy = [0, 1, 0], Uz = [0, 0, 1];
    let orbitAngle = 0;

    const P0 = global.OrbitPhysics;
    if (focusRealObj && RS) {
      focusParent = focusRealObj.parent;
      const rsState = RS.propagateState(focusRealObj, nowUtcS, REAL_BODY_CACHE);
      // Anchor Earth-orbiting Real Sky objects relative to the rendered Earth globe so both match seamlessly!
      if (focusRealObj.parent === "Earth") {
        const ep = BODY_POS_CACHE.Earth;
        pivotHelio = [ep[0] + rsState.rel[0], ep[1] + rsState.rel[1], ep[2] + rsState.rel[2]];
      } else if (focusRealObj.lagrange === "SE-L2") {
        const rs2 = RS.propagateState(focusRealObj, nowS, BODY_POS_CACHE);
        pivotHelio = rs2.helio;
      } else {
        pivotHelio = rsState.helio;
      }
      focusStateRel = { p: rsState.rel, v: rsState.vel };
      orbitAngle = Math.atan2(rsState.rel[1], rsState.rel[0]);
    } else if (focusObj) {
      focusParent = focusObj.orbit.parent;
      focusStateRel = E.keplerToState(focusObj.orbit, nowS);
      const fp = BODY_POS_CACHE[focusParent];
      if (P0 && focusObj.lagrangePoint) {
        pivotHelio = P0.computeLagrangeState(focusObj.lagrangePoint, nowS, BODY_POS_CACHE);
        focusStateRel = { p: [pivotHelio[0] - fp[0], pivotHelio[1] - fp[1], pivotHelio[2] - fp[2]], v: focusStateRel.v };
      } else {
        pivotHelio = [fp[0] + focusStateRel.p[0], fp[1] + focusStateRel.p[1], fp[2] + focusStateRel.p[2]];
      }
      orbitAngle = Math.atan2(focusStateRel.p[1], focusStateRel.p[0]);
      if (focusObj.orbit.parent !== "Sun" && focusObj.kind !== "MOON") {
        Uz = vNorm(focusStateRel.p);
        Ux = vNorm(vSub(focusStateRel.v, vScale(Uz, vDot(focusStateRel.v, Uz))));
        Uy = vCross(Uz, Ux);
      }
    } else {
      pivotHelio = BODY_POS_CACHE[cam.centerBody];
    }

    const cp = Math.cos(cam.pitch), sp = Math.sin(cam.pitch);
    const cy = Math.cos(cam.yaw), sy = Math.sin(cam.yaw);
    const camLocal = [cam.distKm * cp * cy, cam.distKm * cp * sy, cam.distKm * sp];
    const camOffset = vAdd(orientPoint(camLocal, Ux, Uy, Uz), cam.panKm);
    const fwd = vNorm(vSub(cam.panKm, camOffset));
    const right = vNorm(vCross(fwd, Uz));
    const up = vCross(right, fwd);

    const fx = fwd[0], fy = fwd[1], fz = fwd[2];
    const rx = right[0], ry = right[1], rz = right[2];
    const uxv = up[0], uyv = up[1], uzv = up[2];
    const coX = camOffset[0], coY = camOffset[1], coZ = camOffset[2];
    const pivX = pivotHelio[0], pivY = pivotHelio[1], pivZ = pivotHelio[2];

    const focal = (Math.min(w, h) * 0.5) / Math.tan(22 * Math.PI / 180);
    const nearClip = Math.max(0.0005, cam.distKm * 0.002);
    cam.lastScaleKmPerPx = cam.distKm / focal;

    function projectRel(relKm) {
      const dx = relKm[0] - coX, dy = relKm[1] - coY, dz = relKm[2] - coZ;
      const cz = dx * fx + dy * fy + dz * fz;
      if (cz <= nearClip) return null;
      const inv = focal / cz;
      return {
        x: halfW + (dx * rx + dy * ry + dz * rz) * inv,
        y: halfH - (dx * uxv + dy * uyv + dz * uzv) * inv,
        z: cz,
        scale: inv,
      };
    }

    // 1. Batched 3D Starfield (2 opacity buckets -> minimal fillStyle swaps)
    ctx.fillStyle = pal.starLo;
    for (let i = 0; i < STAR_COUNT; i++) {
      if (STAR_A[i] >= 0.36) continue;
      const sx3 = STAR_X[i], sy3 = STAR_Y[i], sz3 = STAR_Z[i];
      const cz = sx3 * fx + sy3 * fy + sz3 * fz;
      if (cz <= 0.05) continue;
      const inv = focal / cz;
      const sx = halfW + (sx3 * rx + sy3 * ry + sz3 * rz) * inv;
      const syv = halfH - (sx3 * uxv + sy3 * uyv + sz3 * uzv) * inv;
      if (sx >= 0 && sx <= w && syv >= 0 && syv <= h) ctx.fillRect(sx, syv, STAR_S[i], STAR_S[i]);
    }
    ctx.fillStyle = pal.starHi;
    for (let i = 0; i < STAR_COUNT; i++) {
      if (STAR_A[i] < 0.36) continue;
      const sx3 = STAR_X[i], sy3 = STAR_Y[i], sz3 = STAR_Z[i];
      const cz = sx3 * fx + sy3 * fy + sz3 * fz;
      if (cz <= 0.05) continue;
      const inv = focal / cz;
      const sx = halfW + (sx3 * rx + sy3 * ry + sz3 * rz) * inv;
      const syv = halfH - (sx3 * uxv + sy3 * uyv + sz3 * uzv) * inv;
      if (sx >= 0 && sx <= w && syv >= 0 && syv <= h) ctx.fillRect(sx, syv, STAR_S[i], STAR_S[i]);
    }

    // 2. Single-path batched `+` crosshair registration grid & subtle 3D ecliptic plane
    if (cam.gridOn) {
      const step = isMobile ? 54 : 46;
      ctx.strokeStyle = pal.grid;
      ctx.lineWidth = 1;
      ctx.beginPath();
      for (let gx = 26; gx < w - 12; gx += step) {
        for (let gy = 56; gy < h - 16; gy += step) {
          ctx.moveTo(gx - 3, gy); ctx.lineTo(gx + 3, gy);
          ctx.moveTo(gx, gy - 3); ctx.lineTo(gx, gy + 3);
        }
      }
      ctx.stroke();

      if (!focusObj || cam.distKm > 160) {
        const ringBase = Math.pow(10, Math.floor(Math.log10(Math.max(10, cam.distKm * 0.45))));
        ctx.strokeStyle = pal.ecliptic;
        ctx.beginPath();
        const segs = isMobile ? 48 : 64;
        for (const mult of [0.5, 1, 2]) {
          const rad = ringBase * mult;
          if (rad < 5) continue;
          let started = false;
          for (let i = 0; i <= segs; i++) {
            const a = (i / segs) * Math.PI * 2;
            const p = projectRel([rad * Math.cos(a), rad * Math.sin(a), 0]);
            if (!p) { started = false; continue; }
            if (!started) { ctx.moveTo(p.x, p.y); started = true; } else ctx.lineTo(p.x, p.y);
          }
        }
        const axLen = ringBase * 2.2;
        for (const seg of [[[-axLen,0,0],[axLen,0,0]], [[0,-axLen,0],[0,axLen,0]]]) {
          const p0 = projectRel(seg[0]), p1 = projectRel(seg[1]);
          if (p0 && p1) { ctx.moveTo(p0.x, p0.y); ctx.lineTo(p1.x, p1.y); }
        }
        ctx.stroke();
      }
    }

    // Single-path calibrated top ruler ticks
    ctx.strokeStyle = pal.ruler;
    ctx.lineWidth = 1;
    ctx.beginPath();
    for (let tx = 14; tx < w - 14; tx += 10) {
      const major = ((tx - 14) % 50) === 0;
      ctx.moveTo(tx, 34);
      ctx.lineTo(tx, major ? 42 : 38);
    }
    ctx.stroke();

    // 3. Planetary/Moon orbital rings (batched single stroke)
    const sunHelio = BODY_POS_CACHE.Sun;
    if (cam.orbitsOn && (!focusObj || cam.distKm > 60)) {
      const refBody = focusObj ? focusParent : cam.centerBody;
      const refPos = BODY_POS_CACHE[refBody];
      ctx.strokeStyle = pal.orbit;
      ctx.lineWidth = 1;
      ctx.beginPath();
      const segs = isMobile ? 56 : 80;
      for (const b of Object.values(E.BODIES)) {
        if (b.id === refBody || b.parent !== refBody) continue;
        const per = E.keplerPeriod(b.orbit);
        if (per <= 0) continue;
        let started = false;
        for (let i = 0; i <= segs; i++) {
          const ts = nowS + (i / segs) * per;
          E.keplerPosInto(b.orbit, ts, SCRATCH_REL);
          const dx = refPos[0] + SCRATCH_REL[0] - pivX - coX;
          const dy = refPos[1] + SCRATCH_REL[1] - pivY - coY;
          const dz = refPos[2] + SCRATCH_REL[2] - pivZ - coZ;
          const cz = dx * fx + dy * fy + dz * fz;
          if (cz <= nearClip) { started = false; continue; }
          const inv = focal / cz;
          const sx = halfW + (dx * rx + dy * ry + dz * rz) * inv;
          const sy = halfH - (dx * uxv + dy * uyv + dz * uzv) * inv;
          if (!started) { ctx.moveTo(sx, sy); started = true; } else ctx.lineTo(sx, sy);
        }
      }
      ctx.stroke();
    }

    // 4. Celestial Bodies (depth-sorted)
    const bodiesToDraw = [];
    for (const b of Object.values(E.BODIES)) {
      const bp = BODY_POS_CACHE[b.id];
      const rel = [bp[0] - pivX, bp[1] - pivY, bp[2] - pivZ];
      const dist = Math.hypot(rel[0] - coX, rel[1] - coY, rel[2] - coZ);
      const isKey = b.id === cam.centerBody || b.id === focusParent || b.parent === cam.centerBody;
      if (!isKey && (b.r / Math.max(1, dist)) * focal < 1.2) continue;
      bodiesToDraw.push({ b, bp, rel, dist });
    }
    bodiesToDraw.sort((a, b) => b.dist - a.dist);

    let horizonLandmark = null;
    for (const item of bodiesToDraw) {
      // Draw subtle 3D planetary umbra shadow cone extending anti-solar behind local bodies!
      if (item.b.id !== "Sun" && (item.b.id === cam.centerBody || item.b.id === focusParent) && item.dist > item.b.r * 2.2) {
        const antiSun = vNorm([item.bp[0] - sunHelio[0], item.bp[1] - sunHelio[1], item.bp[2] - sunHelio[2]]);
        const perp1 = vNorm(vCross(antiSun, Math.abs(antiSun[2]) < 0.9 ? [0, 0, 1] : [1, 0, 0]));
        const coneLen = item.b.r * 6.5;
        const pL0 = projectRel([item.rel[0] + perp1[0] * item.b.r, item.rel[1] + perp1[1] * item.b.r, item.rel[2] + perp1[2] * item.b.r]);
        const pR0 = projectRel([item.rel[0] - perp1[0] * item.b.r, item.rel[1] - perp1[1] * item.b.r, item.rel[2] - perp1[2] * item.b.r]);
        const pL1 = projectRel([item.rel[0] + antiSun[0] * coneLen + perp1[0] * item.b.r * 0.92, item.rel[1] + antiSun[1] * coneLen + perp1[1] * item.b.r * 0.92, item.rel[2] + antiSun[2] * coneLen + perp1[2] * item.b.r * 0.92]);
        const pR1 = projectRel([item.rel[0] + antiSun[0] * coneLen - perp1[0] * item.b.r * 0.92, item.rel[1] + antiSun[1] * coneLen - perp1[1] * item.b.r * 0.92, item.rel[2] + antiSun[2] * coneLen - perp1[2] * item.b.r * 0.92]);
        if (pL0 && pR0 && pL1 && pR1) {
          ctx.save();
          ctx.fillStyle = pal.umbraFill;
          ctx.beginPath();
          ctx.moveTo(pL0.x, pL0.y); ctx.lineTo(pL1.x, pL1.y);
          ctx.lineTo(pR1.x, pR1.y); ctx.lineTo(pR0.x, pR0.y);
          ctx.closePath();
          ctx.fill();
          ctx.setLineDash([4, 6]);
          ctx.strokeStyle = pal.umbraStroke;
          ctx.lineWidth = 1;
          ctx.beginPath();
          ctx.moveTo(pL0.x, pL0.y); ctx.lineTo(pL1.x, pL1.y);
          ctx.moveTo(pR0.x, pR0.y); ctx.lineTo(pR1.x, pR1.y);
          ctx.stroke();
          ctx.restore();
        }
      }
      const res = drawBody3D(ctx, item.b, item.rel, camOffset, fwd, right, up, focal, w, h, sunHelio, item.bp, orbitAngle, pal);
      if (!res) continue;
      if (res.isHorizon) {
        horizonLandmark = res;
      } else if (cam.labelsOn && res.sx > 16 && res.sx < w - 60 && res.sy > 46 && res.sy < h - 18 && res.drawR < 160) {
        ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
        ctx.fillStyle = pal.inkMid;
        ctx.fillText(item.b.name.toUpperCase(), res.sx + Math.min(res.drawR, 28) + 6, res.sy + 3);
      }
    }

    if (horizonLandmark && focusObj && horizonLandmark.sy > 60 && horizonLandmark.sy < h - 46) {
      const subLon = Math.round((((orbitAngle * 180 / Math.PI) % 360) + 360) % 360);
      drawCallout(ctx, horizonLandmark.sx, horizonLandmark.sy,
        `${horizonLandmark.bodyName.toUpperCase()} SUBPOINT ${String(subLon).padStart(3,"0")}°E`, isMobile ? -18 : -36, 18, pal.ink);
    }

    // 4b. Lagrange Point Stability Markers (SE-L4, SE-L5, EM-L2)
    const P = global.OrbitPhysics;
    if (P && (!focusObj || cam.distKm > 12000)) {
      const lCodes = (cam.centerBody === "Earth" || cam.centerBody === "Moon")
        ? ["EM-L2"]
        : ["SE-L4", "SE-L5"];
      ctx.font = '9px ui-monospace, "Cascadia Mono", Consolas, monospace';
      for (const code of lCodes) {
        const lp = P.computeLagrangeState(code, nowS, BODY_POS_CACHE);
        const sp = projectRel([lp[0] - pivX, lp[1] - pivY, lp[2] - pivZ]);
        if (!sp || sp.x < 12 || sp.x > w - 12 || sp.y < 44 || sp.y > h - 12) continue;
        ctx.strokeStyle = `rgba(${pal.okRgb},0.78)`;
        ctx.lineWidth = 1.1;
        ctx.beginPath();
        ctx.moveTo(sp.x, sp.y - 5); ctx.lineTo(sp.x + 5, sp.y);
        ctx.lineTo(sp.x, sp.y + 5); ctx.lineTo(sp.x - 5, sp.y);
        ctx.closePath();
        ctx.stroke();
        if (cam.labelsOn) {
          ctx.fillStyle = `rgba(${pal.okRgb},0.92)`;
          ctx.fillText(code, sp.x + 7, sp.y + 3);
        }
      }
    }

    // 5. Selected / Focused Object 3D Orbit Arc (`LAST FIX` solid + `- - PREDICTED` dashed accent) + Live 3D RF Link
    const _sObj = (!rsOnly && !selectedRealId && selectedObjId != null) ? E.getObjectById(st, selectedObjId) : null;
    const selObj = (_sObj && _sObj.alive) ? _sObj : (!rsOnly && !selectedRealId ? focusObj : null);
    let selTelemetry = null;
    if (selObj) {
      selTelemetry = computeEclipseAndLink(st, selObj, nowS, BODY_POS_CACHE);
      // Draw live 3D RF telemetry beam from selected craft to Earth station or active relay!
      if (cam.orbitsOn && selObj.kind !== "MOON") {
        const pObj = projectRel([selTelemetry.objHelio[0] - pivX, selTelemetry.objHelio[1] - pivY, selTelemetry.objHelio[2] - pivZ]);
        const pTgt = projectRel([selTelemetry.linkTarget[0] - pivX, selTelemetry.linkTarget[1] - pivY, selTelemetry.linkTarget[2] - pivZ]);
        if (pObj && pTgt) {
          ctx.save();
          ctx.setLineDash(selTelemetry.linkOk ? [3, 5] : [2, 6]);
          ctx.strokeStyle = selTelemetry.linkOk ? pal.linkDirect : `rgba(${pal.signalRgb},0.48)`;
          ctx.lineWidth = 1;
          ctx.beginPath();
          ctx.moveTo(pObj.x, pObj.y);
          ctx.lineTo(pTgt.x, pTgt.y);
          ctx.stroke();
          if (selTelemetry.viaRelay) {
            ctx.fillStyle = pal.ink;
            ctx.strokeRect(pTgt.x - 4, pTgt.y - 4, 8, 8);
          }
          ctx.restore();
        }
      }
      // Draw growing [-2σ .. +2σ] along-track ephemeris uncertainty search-arc corridor!
      const selKnow = st.knowledge && st.knowledge[selObj.id];
      const alongSig = selKnow ? (selKnow.alongSigmaKm || selKnow.sigma || 0) : 0;
      if (P && cam.orbitsOn && alongSig > 20 && selObj.kind !== "MOON") {
        const arcPts = P.computeSearchArc(selObj.orbit, nowS, alongSig, 16);
        const parPos = BODY_POS_CACHE[selObj.orbit.parent];
        if (arcPts.length >= 2) {
          ctx.save();
          ctx.strokeStyle = `rgba(${pal.signalRgb},0.42)`;
          ctx.lineWidth = 5.0;
          ctx.lineCap = "round";
          ctx.beginPath();
          let started = false;
          for (const ap of arcPts) {
            const sp = projectRel([parPos[0] + ap[0] - pivX, parPos[1] + ap[1] - pivY, parPos[2] + ap[2] - pivZ]);
            if (!sp) { started = false; continue; }
            if (!started) { ctx.moveTo(sp.x, sp.y); started = true; } else ctx.lineTo(sp.x, sp.y);
          }
          ctx.stroke();
          ctx.restore();
        }
      }
    }
    if (selObj && cam.orbitsOn) {
      const per = E.keplerPeriod(selObj.orbit);
      const parPos = BODY_POS_CACHE[selObj.orbit.parent];
      const speedKmS = Math.max(0.05, E.vLen(E.keplerToState(selObj.orbit, nowS).v));
      const closeArcS = Math.min(per > 0 ? per * 0.45 : 7200, Math.max(20, (cam.distKm * 4.5) / speedKmS));
      const isFocusedSel = focusObj && focusObj.id === selObj.id;
      const arcSpanS = (isFocusedSel && cam.distKm < 2500) ? closeArcS : (per > 0 ? per * 0.48 : 86400 * 12);
      const steps = isMobile ? 42 : 60;

      ctx.strokeStyle = pal.ink;
      ctx.lineWidth = isFocusedSel ? 1.8 : 1.3;
      ctx.beginPath();
      let started = false;
      for (let i = -steps; i <= 0; i++) {
        E.keplerPosInto(selObj.orbit, nowS + (i / steps) * arcSpanS, SCRATCH_REL);
        const dx = parPos[0] + SCRATCH_REL[0] - pivX - coX;
        const dy = parPos[1] + SCRATCH_REL[1] - pivY - coY;
        const dz = parPos[2] + SCRATCH_REL[2] - pivZ - coZ;
        const cz = dx * fx + dy * fy + dz * fz;
        if (cz <= nearClip) { started = false; continue; }
        const inv = focal / cz;
        const sx = halfW + (dx * rx + dy * ry + dz * rz) * inv;
        const sy = halfH - (dx * uxv + dy * uyv + dz * uzv) * inv;
        if (!started) { ctx.moveTo(sx, sy); started = true; } else ctx.lineTo(sx, sy);
      }
      ctx.stroke();

      ctx.save();
      ctx.strokeStyle = pal.signal;
      ctx.lineWidth = isFocusedSel ? 1.8 : 1.3;
      ctx.setLineDash([6, 5]);
      ctx.beginPath();
      started = false;
      for (let i = 0; i <= steps; i++) {
        E.keplerPosInto(selObj.orbit, nowS + (i / steps) * arcSpanS, SCRATCH_REL);
        const dx = parPos[0] + SCRATCH_REL[0] - pivX - coX;
        const dy = parPos[1] + SCRATCH_REL[1] - pivY - coY;
        const dz = parPos[2] + SCRATCH_REL[2] - pivZ - coZ;
        const cz = dx * fx + dy * fy + dz * fz;
        if (cz <= nearClip) { started = false; continue; }
        const inv = focal / cz;
        const sx = halfW + (dx * rx + dy * ry + dz * rz) * inv;
        const sy = halfH - (dx * uxv + dy * uyv + dz * uzv) * inv;
        if (!started) { ctx.moveTo(sx, sy); started = true; } else ctx.lineTo(sx, sy);
      }
      ctx.stroke();
      ctx.restore();

      if (isFocusedSel) {
        const tickSpacingS = Math.max(0.5, Math.pow(10, Math.floor(Math.log10(Math.max(0.5, arcSpanS / 8)))));
        const firstTick = Math.floor((nowS - arcSpanS) / tickSpacingS) * tickSpacingS;
        for (let ts = firstTick; ts <= nowS + arcSpanS; ts += tickSpacingS) {
          const dt = ts - nowS;
          if (Math.abs(dt) < tickSpacingS * 0.1) continue;
          E.keplerPosInto(selObj.orbit, ts, SCRATCH_REL);
          const dx = parPos[0] + SCRATCH_REL[0] - pivX - coX;
          const dy = parPos[1] + SCRATCH_REL[1] - pivY - coY;
          const dz = parPos[2] + SCRATCH_REL[2] - pivZ - coZ;
          const cz = dx * fx + dy * fy + dz * fz;
          if (cz <= nearClip) continue;
          const inv = focal / cz;
          const sx = halfW + (dx * rx + dy * ry + dz * rz) * inv;
          const sy = halfH - (dx * uxv + dy * uyv + dz * uzv) * inv;
          if (sx < 10 || sx > w - 10 || sy < 44 || sy > h - 10) continue;
          ctx.fillStyle = dt > 0 ? `rgba(${pal.signalRgb},0.82)` : pal.inkMid;
          ctx.fillRect(sx - 1.5, sy - 1.5, 3, 3);
        }
      }
    }

    // 6. Zero-allocation hot loop for all 1,540–1,880+ tracked 3D objects (skipped in REAL SKY ONLY mode)!
    cam.hitCount = 0;
    cam.realHits.length = 0;
    let plotted = 0;
    const isCloseFocus = focusObj != null && cam.distKm < 260;
    const objs = rsOnly ? [] : st.objects;
    const myAgency = st.agency.id;
    let lastFill = "";

    for (let idx = 0, len = objs.length; idx < len; idx++) {
      const o = objs[idx];
      if (!o.alive) continue;
      if (cam.localOnly && o.orbit.parent !== focusParent && o.id !== selectedObjId) continue;

      let wx, wy, wz;
      if (P && o.lagrangePoint) {
        const lp = P.computeLagrangeState(o.lagrangePoint, nowS, BODY_POS_CACHE);
        wx = lp[0]; wy = lp[1]; wz = lp[2];
      } else {
        const par = BODY_POS_CACHE[o.orbit.parent];
        E.keplerPosInto(o.orbit, nowS, SCRATCH_REL);
        wx = par[0] + SCRATCH_REL[0];
        wy = par[1] + SCRATCH_REL[1];
        wz = par[2] + SCRATCH_REL[2];
      }
      const dx = wx - pivX - coX;
      const dy = wy - pivY - coY;
      const dz = wz - pivZ - coZ;
      const cz = dx * fx + dy * fy + dz * fz;
      if (cz <= nearClip) continue;
      const inv = focal / cz;
      const sx = halfW + (dx * rx + dy * ry + dz * rz) * inv;
      const sy = halfH - (dx * uxv + dy * uyv + dz * uzv) * inv;
      if (sx < 4 || sx > w - 4 || sy < 40 || sy > h - 4) continue;

      plotted++;
      const isSel = o.id === selectedObjId;
      const isHov = o.id === cam.hoverId;

      if (focusObj && o.id === focusObj.id && isCloseFocus && o.kind !== "MOON") {
        const sunDir = vNorm([sunHelio[0] - wx, sunHelio[1] - wy, sunHelio[2] - wz]);
        const radDir = vNorm(focusStateRel.p);
        const modelScaleKm = o.kind === "AST" || o.kind === "COM"
          ? Math.max(0.25, (o.radiusM || 500) / 1000)
          : (o.kind === "STN" ? 0.085 : 0.025);
        const modelPx = (modelScaleKm / Math.max(0.01, cam.distKm)) * focal;
        if (modelPx >= 3.5) {
          drawCloseUpObject3D(ctx, o, nowS, projectRel, sunDir, focusStateRel.v, radDir, modelScaleKm);
        } else {
          ctx.fillStyle = "#e8e6e0"; ctx.fillRect(sx - 2, sy - 2, 4, 4);
        }

        const vHat = vNorm(focusStateRel.v);
        const pTip = projectRel(vScale(vHat, cam.distKm * 0.24));
        if (pTip) {
          ctx.strokeStyle = `rgba(${pal.signalRgb},0.85)`;
          ctx.lineWidth = 1.4;
          ctx.beginPath(); ctx.moveTo(sx, sy); ctx.lineTo(pTip.x, pTip.y); ctx.stroke();
          ctx.fillStyle = pal.signal;
          ctx.fillRect(pTip.x - 2, pTip.y - 2, 4, 4);
          const vLbl = `+V ${E.vLen(focusStateRel.v).toFixed(2)} km/s`;
          ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
          const vtw = ctx.measureText(vLbl).width + 10;
          const vlx = clamp(pTip.x + 8, 12, w - vtw - 8), vly = clamp(pTip.y - 16, 56, h - 42);
          ctx.fillStyle = pal.badgeBg;
          ctx.fillRect(vlx - 4, vly - 10, vtw, 15);
          ctx.fillStyle = pal.signal;
          ctx.fillText(vLbl, vlx + 1, vly + 1);
        }

        const boxR = clamp(Math.round(modelPx * 0.9), 8, 22);
        ctx.strokeStyle = pal.ink;
        ctx.lineWidth = 1.2;
        ctx.strokeRect(sx - boxR, sy - boxR, boxR * 2, boxR * 2);
        const vn = E.visibleName(st, o);
        ctx.font = '11px ui-monospace, "Cascadia Mono", Consolas, monospace';
        const vnw = ctx.measureText(vn).width + 12;
        const lblY = Math.max(58, sy - Math.max(boxR + 28, modelPx * 1.15 + 14));
        ctx.fillStyle = pal.badgeBg;
        ctx.fillRect(sx - vnw * 0.5, lblY - 11, vnw, 16);
        ctx.fillStyle = pal.ink;
        ctx.fillText(vn, sx - (vnw - 12) * 0.5, lblY + 1);
        lastFill = pal.ink;
      } else {
        const kind = o.kind;
        if (kind === "DEB") {
          const f = isSel ? pal.signal : pal.debFill;
          if (f !== lastFill) { ctx.fillStyle = f; lastFill = f; }
          ctx.fillRect(sx - 1, sy - 1, 2, 2);
        } else if (kind === "AST") {
          const isPt = o.assay.pt >= 100 && st.knowledge[o.id]?.level >= 4;
          const f = isSel ? pal.ink : (isPt ? pal.ok : pal.astFill);
          if (f !== lastFill) { ctx.fillStyle = f; lastFill = f; }
          const sz = isPt ? 3 : 2;
          ctx.fillRect(sx - sz * 0.5, sy - sz * 0.5, sz, sz);
        } else if (kind === "SAT") {
          const f = o.health < 70 ? pal.signal : pal.satFill;
          if (f !== lastFill) { ctx.fillStyle = f; lastFill = f; }
          ctx.fillRect(sx - 1.5, sy - 1.5, 3, 3);
        } else if (kind === "COM") {
          ctx.strokeStyle = pal.inkMid; ctx.lineWidth = 1;
          ctx.beginPath(); ctx.moveTo(sx, sy); ctx.lineTo(sx + 7, sy - 5); ctx.stroke();
          if (pal.ink !== lastFill) { ctx.fillStyle = pal.ink; lastFill = pal.ink; }
          ctx.fillRect(sx - 1.5, sy - 1.5, 3, 3);
        } else if (kind === "STN") {
          ctx.strokeStyle = pal.ink; ctx.lineWidth = 1;
          ctx.strokeRect(sx - 4, sy - 4, 8, 8);
          if (pal.ink !== lastFill) { ctx.fillStyle = pal.ink; lastFill = pal.ink; }
          ctx.fillRect(sx - 1.5, sy - 1.5, 3, 3);
        } else if (kind === "UNID") {
          ctx.strokeStyle = pal.signal; ctx.lineWidth = 1.1;
          ctx.beginPath();
          ctx.moveTo(sx, sy - 3.5); ctx.lineTo(sx + 3.5, sy);
          ctx.lineTo(sx, sy + 3.5); ctx.lineTo(sx - 3.5, sy); ctx.closePath();
          ctx.stroke();
        } else if (kind === "DER") {
          ctx.strokeStyle = pal.derStroke; ctx.lineWidth = 1;
          ctx.beginPath();
          ctx.moveTo(sx, sy - 3); ctx.lineTo(sx + 3, sy);
          ctx.lineTo(sx, sy + 3); ctx.lineTo(sx - 3, sy); ctx.closePath();
          ctx.stroke();
        } else if (kind === "PRB") {
          const isMine = o.owner === myAgency;
          const isRemoteLive = Boolean(o.remoteSyncKey && !isMine);
          const f = isRemoteLive ? (pal.isPaper ? "#197278" : "#4ecb90") : (isMine ? pal.prbMine : pal.prbOther);
          if (f !== lastFill) { ctx.fillStyle = f; lastFill = f; }
          const rSz = isRemoteLive ? 4.5 : 4;
          ctx.beginPath();
          ctx.moveTo(sx, sy - rSz); ctx.lineTo(sx + rSz, sy);
          ctx.lineTo(sx, sy + rSz); ctx.lineTo(sx - rSz, sy); ctx.closePath();
          ctx.fill();
          if (isRemoteLive) {
            ctx.strokeStyle = o.isRelay ? pal.signal : f;
            ctx.lineWidth = 1.1;
            ctx.beginPath(); ctx.arc(sx, sy, o.isRelay ? 8 : 6.5, 0, Math.PI * 2); ctx.stroke();
            if (cam.labelsOn && !isSel && !isMobile) {
              ctx.font = '9.5px ui-monospace, "Cascadia Mono", Consolas, monospace';
              ctx.fillStyle = f; lastFill = f;
              ctx.fillText(`@${o.owner}:${o.designation}${o.isRelay ? " [REL]" : ""}`, sx + 10, sy + 3);
            }
          } else if (isMine && cam.labelsOn && !isSel && !isMobile) {
            ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
            ctx.fillText(o.designation, sx + 7, sy + 3);
          }
        } else {
          ctx.strokeStyle = pal.inkMid;
          ctx.beginPath(); ctx.arc(sx, sy, 4.5, 0, Math.PI * 2); ctx.stroke();
        }

        if (isSel) {
          ctx.strokeStyle = pal.ink; ctx.lineWidth = 1.4;
          ctx.strokeRect(sx - 6, sy - 6, 12, 12);
          const vn = E.visibleName(st, o);
          ctx.font = '11px ui-monospace, "Cascadia Mono", Consolas, monospace';
          ctx.fillStyle = pal.ink; lastFill = pal.ink;
          const lblX = clamp(sx - ctx.measureText(vn).width * 0.5, 10, w - 120);
          const lblY = Math.max(54, sy - 12);
          ctx.fillText(vn, lblX, lblY);
          if (o.discoveredBy) {
            const discTag = `★ FIRST OBSERVED BY @${String(o.discoveredBy).toUpperCase()}`;
            ctx.font = '9px ui-monospace, "Cascadia Mono", Consolas, monospace';
            ctx.fillStyle = pal.ok; lastFill = pal.ok;
            ctx.fillText(discTag, clamp(sx - ctx.measureText(discTag).width * 0.5, 10, w - 180), lblY + 26);
          }
        } else if (isHov) {
          ctx.strokeStyle = pal.inkMid; ctx.lineWidth = 1;
          ctx.strokeRect(sx - 5, sy - 5, 10, 10);
          ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
          ctx.fillStyle = pal.ink; lastFill = pal.ink;
          ctx.fillText(E.visibleName(st, o), sx + 9, sy + 3);
        }
      }

      // Reserve last 600 hit slots exclusively for non-debris objects so large Kessler clouds never block clicking craft!
      if (cam.hitCount < MAX_HITS && (o.kind !== "DEB" || cam.hitCount < MAX_HITS - 600)) {
        const hi = cam.hitCount++;
        cam.hitX[hi] = sx;
        cam.hitY[hi] = sy;
        cam.hitId[hi] = o.id;
      }
    }

    // 6b. V2 3D Operation Beams, Progress Rings, Completion Pulses & Contract/Alert Markers (Lagrange-aware!)
    const wallNowMs = Date.now();
    const projectObjId = (oid) => {
      const ob = E.getObjectById(st, oid);
      if (!ob || !ob.alive) return null;
      let ox, oy, oz;
      if (P0 && ob.lagrangePoint) {
        const lp = P0.computeLagrangeState(ob.lagrangePoint, nowS, BODY_POS_CACHE);
        ox = lp[0]; oy = lp[1]; oz = lp[2];
      } else {
        const pp = BODY_POS_CACHE[ob.orbit.parent];
        if (!pp) return null;
        E.keplerPosInto(ob.orbit, nowS, SCRATCH_REL);
        ox = pp[0] + SCRATCH_REL[0]; oy = pp[1] + SCRATCH_REL[1]; oz = pp[2] + SCRATCH_REL[2];
      }
      const pr = projectRel([ox - pivX, oy - pivY, oz - pivZ]);
      return pr ? { x: pr.x, y: pr.y, obj: ob } : null;
    };

    if (st.agency && Array.isArray(st.agency.contracts)) {
      for (const c of st.agency.contracts) {
        if (!c.accepted || c.completed) continue;
        const pt = projectObjId(c.targetId);
        if (!pt || pt.x < 12 || pt.x > w - 12 || pt.y < 44 || pt.y > h - 12) continue;
        ctx.strokeStyle = pal.ok; ctx.lineWidth = 1.2;
        ctx.strokeRect(pt.x - 9, pt.y - 9, 18, 18);
        if (!isMobile) {
          ctx.font = '9px ui-monospace, "Cascadia Mono", Consolas, monospace';
          ctx.fillStyle = pal.ok;
          ctx.fillText("CONTRACT", pt.x + 12, pt.y - 5);
        }
      }
    }

    if (Array.isArray(st.operations)) {
      const earthP = BODY_POS_CACHE.Earth;
      const stnLon = ((nowS * (2 * Math.PI / 86164)) - 116.8 * E.DEG2RAD);
      const stnR = E.BODIES.Earth.r * 1.005;
      const gndRel = [earthP[0] + stnR * Math.cos(stnLon) - pivX, earthP[1] + stnR * Math.sin(stnLon) - pivY, earthP[2] - pivZ];
      for (const op of st.operations) {
        if (op.completed) continue;
        const tgt = projectObjId(op.objId);
        if (!tgt) continue;
        const pct = clamp((st.nowS - op.startS) / Math.max(1, op.durationS), 0.04, 1);
        const actorPt = op.actorId ? projectObjId(op.actorId) : projectRel(gndRel);
        if (actorPt) {
          ctx.save();
          ctx.strokeStyle = `rgba(${pal.signalRgb},0.75)`;
          ctx.lineWidth = 1.4;
          ctx.setLineDash([5, 5]);
          ctx.lineDashOffset = -((wallNowMs * 0.03) % 20);
          ctx.beginPath();
          ctx.moveTo(actorPt.x, actorPt.y);
          ctx.lineTo(tgt.x, tgt.y);
          ctx.stroke();
          ctx.restore();
        }
        if (tgt.x >= 10 && tgt.x <= w - 10 && tgt.y >= 44 && tgt.y <= h - 10) {
          ctx.save();
          ctx.strokeStyle = `rgba(${pal.signalRgb},0.28)`;
          ctx.lineWidth = 2;
          ctx.beginPath(); ctx.arc(tgt.x, tgt.y, 13, 0, Math.PI * 2); ctx.stroke();
          ctx.strokeStyle = pal.signal;
          ctx.lineWidth = 2.2;
          ctx.beginPath();
          ctx.arc(tgt.x, tgt.y, 13, -Math.PI * 0.5, -Math.PI * 0.5 + pct * Math.PI * 2);
          ctx.stroke();
          const tag = `${op.kind.toUpperCase()} ${Math.round(pct * 100)}%`;
          ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
          const tw = ctx.measureText(tag).width + 10;
          const tx = clamp(tgt.x + 17, 10, w - tw - 10);
          const ty = clamp(tgt.y - 6, 56, h - 34);
          ctx.fillStyle = pal.badgeBg;
          ctx.fillRect(tx, ty - 10, tw, 16);
          ctx.strokeStyle = pal.signal; ctx.lineWidth = 1;
          ctx.strokeRect(tx, ty - 10, tw, 16);
          ctx.fillStyle = pal.signal;
          ctx.fillText(tag, tx + 5, ty + 1);
          ctx.restore();
        }
      }
    }

    if (Array.isArray(st.lastOpResults)) {
      for (const res of st.lastOpResults) {
        const ageMs = wallNowMs - (res.atMs || 0);
        if (ageMs < 0 || ageMs > 5500) continue;
        const pt = projectObjId(res.objId);
        if (!pt || pt.x < 10 || pt.x > w - 10 || pt.y < 44 || pt.y > h - 10) continue;
        const frac = ageMs / 5500;
        const alpha = clamp(1 - frac, 0, 1);
        const rad = 10 + frac * 34;
        ctx.save();
        ctx.strokeStyle = `rgba(${pal.okRgb},${(alpha * 0.9).toFixed(2)})`;
        ctx.lineWidth = 1.6;
        ctx.beginPath(); ctx.arc(pt.x, pt.y, rad, 0, Math.PI * 2); ctx.stroke();
        const label = res.deltaUsd > 0
          ? `+$${Math.round(res.deltaUsd / 1000)}k · ${res.objName}`
          : (res.sciencePkg ? `PKG READY +$${Math.round(res.sciencePkg.amount / 1000)}k` : `DONE · ${res.objName}`);
        ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
        const tw = ctx.measureText(label).width + 12;
        const lx = clamp(pt.x - tw * 0.5, 10, w - tw - 10);
        const ly = clamp(pt.y - 22 - frac * 18, 56, h - 38);
        ctx.fillStyle = pal.badgeBg;
        ctx.fillRect(lx, ly - 11, tw, 17);
        ctx.strokeStyle = `rgba(${pal.okRgb},${(alpha * 0.85).toFixed(2)})`;
        ctx.lineWidth = 1;
        ctx.strokeRect(lx, ly - 11, tw, 17);
        ctx.fillStyle = `rgba(${pal.okRgb},${alpha.toFixed(2)})`;
        ctx.fillText(label, lx + 6, ly + 1);
        ctx.restore();
      }
    }

    if (previewOffsetS && Math.abs(previewOffsetS) >= 1) {
      const sign = previewOffsetS > 0 ? "+" : "-";
      const absM = Math.round(Math.abs(previewOffsetS) / 60);
      const pvLbl = `ORBIT PREVIEW ${sign}${absM}m (VISUAL ONLY · LIVE CLOCK UNCHANGED)`;
      ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
      const pw = ctx.measureText(pvLbl).width + 16;
      const px = Math.max(10, (w - pw) * 0.5);
      ctx.fillStyle = pal.badgeBg;
      ctx.fillRect(px, 72, pw, 20);
      ctx.strokeStyle = pal.signal; ctx.lineWidth = 1;
      ctx.strokeRect(px, 72, pw, 20);
      ctx.fillStyle = pal.signal;
      ctx.fillText(pvLbl, px + 8, 85);
    }

    // 6c. Pillar 2: Real-World Sky Layer (Live CelesTrak GP spacecraft, JWST SE-L2 & NASA/JPL NEOs!)
    let realPlotted = 0;
    const selRealObj = (rsActive && RS && selectedRealId) ? RS.getById(selectedRealId) : null;
    if (rsActive && RS) {
      const realColSat = pal.isPaper ? "#0f6e8c" : "#3cb4d8";
      const realColNeo = pal.isPaper ? "#9e6214" : "#e5a43b";
      const realColL2  = pal.isPaper ? "#6a3fb5" : "#b892ff";
      const realObjs = RS.getObjects();
      const earthPos = BODY_POS_CACHE.Earth;

      // Draw full 3D orbit ring for selected Real Sky object!
      if (selRealObj && cam.orbitsOn && selRealObj.lagrange !== "SE-L2") {
        const effOrb = RS.effectiveOrbitAt(selRealObj, nowUtcS);
        const perS = E.keplerPeriod(effOrb);
        if (perS > 0) {
          const parPos = selRealObj.parent === "Earth" ? earthPos : BODY_POS_CACHE.Sun;
          ctx.save();
          ctx.strokeStyle = selRealObj.parent === "Earth" ? realColSat : realColNeo;
          ctx.lineWidth = 1.5;
          ctx.setLineDash([5, 4]);
          ctx.beginPath();
          const segs = isMobile ? 48 : 72;
          let started = false;
          for (let s = 0; s <= segs; s++) {
            E.keplerPosInto(effOrb, nowUtcS + (s / segs) * perS, SCRATCH_REL);
            const dx = parPos[0] + SCRATCH_REL[0] - pivX - coX;
            const dy = parPos[1] + SCRATCH_REL[1] - pivY - coY;
            const dz = parPos[2] + SCRATCH_REL[2] - pivZ - coZ;
            const cz = dx * fx + dy * fy + dz * fz;
            if (cz <= nearClip) { started = false; continue; }
            const inv = focal / cz;
            const sx = halfW + (dx * rx + dy * ry + dz * rz) * inv;
            const sy = halfH - (dx * uxv + dy * uyv + dz * uzv) * inv;
            if (!started) { ctx.moveTo(sx, sy); started = true; } else ctx.lineTo(sx, sy);
          }
          ctx.stroke();
          ctx.restore();
        }
      }

      const ICONIC_SHOW_LABELS = new Set([25544, 48274, 20580, 50463]);
      for (let i = 0; i < realObjs.length; i++) {
        const ro = realObjs[i];
        const isEarthSat = ro.parent === "Earth";
        const isL2 = ro.lagrange === "SE-L2";
        if (cam.localOnly && !isEarthSat && !isL2 && ro.id !== selectedRealId) continue;
        if (cam.localOnly && cam.centerBody !== "Earth" && isEarthSat && ro.id !== selectedRealId) continue;

        let wx, wy, wz;
        if (isEarthSat) {
          const stR = RS.propagateState(ro, nowUtcS, REAL_BODY_CACHE);
          wx = earthPos[0] + stR.rel[0];
          wy = earthPos[1] + stR.rel[1];
          wz = earthPos[2] + stR.rel[2];
        } else if (isL2) {
          const stR = RS.propagateState(ro, nowS, BODY_POS_CACHE);
          wx = stR.helio[0]; wy = stR.helio[1]; wz = stR.helio[2];
        } else {
          const stR = RS.propagateState(ro, nowUtcS, REAL_BODY_CACHE);
          wx = stR.helio[0]; wy = stR.helio[1]; wz = stR.helio[2];
        }

        const dx = wx - pivX - coX;
        const dy = wy - pivY - coY;
        const dz = wz - pivZ - coZ;
        const cz = dx * fx + dy * fy + dz * fz;
        if (cz <= nearClip) continue;
        const inv = focal / cz;
        const sx = halfW + (dx * rx + dy * ry + dz * rz) * inv;
        const sy = halfH - (dx * uxv + dy * uyv + dz * uzv) * inv;
        if (sx < 6 || sx > w - 6 || sy < 42 || sy > h - 6) continue;

        realPlotted++;
        const isSelR = ro.id === selectedRealId;
        const isHovR = ro.id === cam.hoverRealId;
        const col = isL2 ? realColL2 : (isEarthSat ? realColSat : realColNeo);

        ctx.strokeStyle = col;
        ctx.fillStyle = col;
        ctx.lineWidth = isSelR ? 1.8 : 1.2;

        if (ro.category === "STATION") {
          ctx.fillRect(sx - 3, sy - 3, 6, 6);
          ctx.strokeRect(sx - 6, sy - 6, 12, 12);
        } else if (isL2 || ro.category === "SCIENCE") {
          ctx.beginPath();
          ctx.moveTo(sx, sy - 4.5); ctx.lineTo(sx + 4.5, sy);
          ctx.lineTo(sx, sy + 4.5); ctx.lineTo(sx - 4.5, sy); ctx.closePath();
          ctx.fill();
        } else if (!isEarthSat) {
          // Crisp upward triangle for NASA/JPL NEOs & Comets
          ctx.beginPath();
          ctx.moveTo(sx, sy - 4.5); ctx.lineTo(sx + 4.2, sy + 3.5); ctx.lineTo(sx - 4.2, sy + 3.5);
          ctx.closePath();
          if (ro.category === "NEO-APPROACH" || ro.pha) ctx.fill();
          else ctx.stroke();
        } else {
          ctx.beginPath(); ctx.arc(sx, sy, 2.8, 0, Math.PI * 2); ctx.fill();
        }

        const showLbl = isSelR || isHovR || (cam.labelsOn && !isMobile && (ICONIC_SHOW_LABELS.has(ro.noradId) || ro.id === "JPL-99942" || ro.category === "NEO-APPROACH"));
        if (isSelR) {
          ctx.strokeStyle = pal.ink; ctx.lineWidth = 1.4;
          ctx.strokeRect(sx - 8, sy - 8, 16, 16);
        }
        if (showLbl) {
          const tag = isSelR ? `[REAL] ${ro.name}` : ro.name;
          ctx.font = isSelR ? '10.5px ui-monospace, "Cascadia Mono", Consolas, monospace' : '9.5px ui-monospace, "Cascadia Mono", Consolas, monospace';
          ctx.fillStyle = isSelR ? pal.ink : col;
          ctx.fillText(tag, clamp(sx + 9, 10, w - 165), clamp(sy + 3, 56, h - 22));
        }

        cam.realHits.push({ x: sx, y: sy, id: ro.id });
      }

      // Live UTC Real Sky pill at top center
      const utcIso = new Date(nowUtcS * 1000).toISOString().slice(0, 19).replace("T", " ") + " UTC";
      const rsBadge = `REAL SKY (${rsOnly ? "ONLY" : "OVERLAY"}) · ${realPlotted} LIVE · ${utcIso}`;
      ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
      const rbw = ctx.measureText(rsBadge).width + 16;
      const rbx = Math.max(10, (w - rbw) * 0.5);
      const rby = (previewOffsetS && Math.abs(previewOffsetS) >= 1) ? 96 : 72;
      ctx.fillStyle = pal.badgeBg;
      ctx.fillRect(rbx, rby, rbw, 19);
      ctx.strokeStyle = realColSat; ctx.lineWidth = 1;
      ctx.strokeRect(rbx, rby, rbw, 19);
      ctx.fillStyle = realColSat;
      ctx.fillText(rsBadge, rbx + 8, rby + 12.5);
    }

    // 7. Bottom-left technical telemetry badge (`ALT ... · VEL ...`)
    let altBadge = "";
    if (selRealObj && RS) {
      const stR = RS.propagateState(selRealObj, nowUtcS, REAL_BODY_CACHE);
      const spd = E.vLen(stR.vel);
      if (selRealObj.parent === "Earth") {
        const altKm = Math.max(0, E.vLen(stR.rel) - E.BODIES.Earth.r);
        altBadge = `REAL ${selRealObj.name} · ALT ${altKm.toFixed(1)} km · VEL ${spd.toFixed(2)} km/s`;
      } else {
        const rAu = E.vLen(stR.helio) / E.AU_KM;
        altBadge = `REAL ${selRealObj.name} · ${rAu.toFixed(3)} AU · VEL ${spd.toFixed(2)} km/s`;
      }
    } else if (selObj) {
      const rel = E.keplerToState(selObj.orbit, nowS);
      const par = E.BODIES[selObj.orbit.parent];
      const altKm = Math.max(0, E.vLen(rel.p) - par.r);
      const altStr = altKm >= 1e6 ? `${(altKm / E.AU_KM).toFixed(3)} AU` : `${altKm.toFixed(1)} km`;
      altBadge = isMobile ? `ALT ${altStr} · ${E.vLen(rel.v).toFixed(1)}km/s` : `ALT  ${altStr}   ·   VEL ${E.vLen(rel.v).toFixed(2)} km/s${selTelemetry && selTelemetry.inEclipse ? "   ·   ECLIPSE" : ""}`;
    } else {
      altBadge = `CAM  ${cam.distKm >= 1e6 ? (cam.distKm / E.AU_KM).toFixed(2) + " AU" : Math.round(cam.distKm).toLocaleString() + " km"}`;
    }
    ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
    const bw = ctx.measureText(altBadge).width + 16;
    ctx.fillStyle = pal.badgeBg;
    ctx.fillRect(10, h - 30, bw, 20);
    ctx.strokeStyle = pal.badgeRule; ctx.lineWidth = 1;
    ctx.strokeRect(10, h - 30, bw, 20);
    ctx.fillStyle = pal.ink;
    ctx.fillText(altBadge, 18, h - 16.5);

    if (!isMobile) {
      const yawDeg = Math.round(((cam.yaw * 180 / Math.PI) % 360 + 360) % 360);
      const pitchDeg = Math.round(cam.pitch * 180 / Math.PI);
      const camBadge = `3D AZ ${String(yawDeg).padStart(3,"0")}° EL ${pitchDeg >= 0 ? "+" : ""}${pitchDeg}° · ${plotted} TRACKS`;
      const cw = ctx.measureText(camBadge).width + 16;
      ctx.fillStyle = pal.badgeBg;
      ctx.fillRect(w - cw - 82, h - 30, cw, 20);
      ctx.fillStyle = pal.inkDim;
      ctx.fillText(camBadge, w - cw - 74, h - 16.5);
    }

    ctx.restore();
    return { plotted: plotted + realPlotted, realPlotted, focusObj, focusRealObj, selTelemetry };
  }

  // Full desktop mouse + mobile multi-touch (1-finger 3D orbit, 2-finger pinch zoom & pan, double-tap focus)
  function bindViewportControls(canvas, cam, callbacks) {
    const ptrs = new Map(); // pointerId -> { x, y, sx, sy, type }
    let moved = false;
    let panMode = false;
    let lastPinchDist = 0;
    let lastPinchMidX = 0, lastPinchMidY = 0;
    let lastTapTime = 0, lastTapX = 0, lastTapY = 0, lastTapKey = null;

    function hitTest(mx, my, isTouch) {
      let bestD = isTouch ? 24 : 15;
      let bestRealId = null;
      const rh = cam.realHits || [];
      for (let i = 0; i < rh.length; i++) {
        const d = Math.hypot(mx - rh[i].x, my - rh[i].y);
        if (d < bestD) { bestD = d; bestRealId = rh[i].id; }
      }
      let bestId = null;
      const n = cam.hitCount;
      const hx = cam.hitX, hy = cam.hitY, hid = cam.hitId;
      for (let i = 0; i < n; i++) {
        const d = Math.hypot(mx - hx[i], my - hy[i]);
        if (d < bestD) { bestD = d; bestId = hid[i]; bestRealId = null; }
      }
      if (bestRealId != null) return { realId: bestRealId, id: null };
      if (bestId != null) return { realId: null, id: bestId };
      return null;
    }

    canvas.oncontextmenu = ev => ev.preventDefault();

    canvas.onpointerdown = ev => {
      try { canvas.setPointerCapture(ev.pointerId); } catch (_) {}
      ptrs.set(ev.pointerId, { x: ev.clientX, y: ev.clientY, sx: ev.clientX, sy: ev.clientY, type: ev.pointerType });
      if (ptrs.size === 1) {
        moved = false;
        panMode = ev.button === 2 || ev.shiftKey;
      } else if (ptrs.size === 2) {
        moved = true;
        const [a, b] = Array.from(ptrs.values());
        lastPinchDist = Math.hypot(a.x - b.x, a.y - b.y);
        lastPinchMidX = (a.x + b.x) * 0.5;
        lastPinchMidY = (a.y + b.y) * 0.5;
      }
    };

    canvas.onpointermove = ev => {
      const rc = canvas.getBoundingClientRect();
      const mx = ev.clientX - rc.left, my = ev.clientY - rc.top;
      if (!ptrs.has(ev.pointerId)) {
        if (ev.pointerType !== "touch") {
          const hit = hitTest(mx, my, false);
          cam.hoverId = hit ? hit.id : null;
          cam.hoverRealId = hit ? hit.realId : null;
          canvas.style.cursor = hit ? "pointer" : "grab";
        }
        return;
      }
      const p = ptrs.get(ev.pointerId);
      const dx = ev.clientX - p.x, dy = ev.clientY - p.y;
      p.x = ev.clientX; p.y = ev.clientY;

      if (ptrs.size >= 2) {
        const [a, b] = Array.from(ptrs.values());
        const dist = Math.hypot(a.x - b.x, a.y - b.y);
        const midX = (a.x + b.x) * 0.5, midY = (a.y + b.y) * 0.5;
        if (lastPinchDist > 6 && dist > 6) {
          zoomByFactor(cam, lastPinchDist / dist);
        }
        const mdx = midX - lastPinchMidX, mdy = midY - lastPinchMidY;
        const scale = cam.lastScaleKmPerPx || (cam.distKm / 400);
        const cp = Math.cos(cam.pitch), sp = Math.sin(cam.pitch);
        const cy = Math.cos(cam.yaw), sy = Math.sin(cam.yaw);
        const fwd = vNorm([-cp*cy, -cp*sy, -sp]);
        const right = vNorm(vCross(fwd, [0, 0, 1]));
        const up = vCross(right, fwd);
        cam.panKm[0] += (-mdx * right[0] + mdy * up[0]) * scale;
        cam.panKm[1] += (-mdx * right[1] + mdy * up[1]) * scale;
        cam.panKm[2] += (-mdx * right[2] + mdy * up[2]) * scale;
        lastPinchDist = dist; lastPinchMidX = midX; lastPinchMidY = midY;
        return;
      }

      if (Math.hypot(ev.clientX - p.sx, ev.clientY - p.sy) > 6) moved = true;
      if (panMode) {
        const scale = cam.lastScaleKmPerPx || (cam.distKm / 400);
        const cp = Math.cos(cam.pitch), sp = Math.sin(cam.pitch);
        const cy = Math.cos(cam.yaw), sy = Math.sin(cam.yaw);
        const fwd = vNorm([-cp*cy, -cp*sy, -sp]);
        const right = vNorm(vCross(fwd, [0, 0, 1]));
        const up = vCross(right, fwd);
        cam.panKm[0] += (-dx * right[0] + dy * up[0]) * scale;
        cam.panKm[1] += (-dx * right[1] + dy * up[1]) * scale;
        cam.panKm[2] += (-dx * right[2] + dy * up[2]) * scale;
      } else {
        const sens = ev.pointerType === "touch" ? 0.0085 : 0.0068;
        cam.targetYaw -= dx * sens;
        cam.targetPitch = clamp(cam.targetPitch + dy * sens, -1.48, 1.48);
      }
    };

    function endPointer(ev) {
      const p = ptrs.get(ev.pointerId);
      ptrs.delete(ev.pointerId);
      try { canvas.releasePointerCapture(ev.pointerId); } catch (_) {}
      if (ptrs.size === 1) {
        // Reset anchor for remaining finger after pinch
        const rem = ptrs.values().next().value;
        rem.sx = rem.x; rem.sy = rem.y;
        moved = true;
        return;
      }
      if (p && !moved && (ev.button === 0 || ev.pointerType === "touch")) {
        const rc = canvas.getBoundingClientRect();
        const mx = ev.clientX - rc.left, my = ev.clientY - rc.top;
        const isTouch = ev.pointerType === "touch";
        const hit = hitTest(mx, my, isTouch);
        const now = performance.now();
        if (hit) {
          const key = hit.realId ? `R:${hit.realId}` : `G:${hit.id}`;
          if (key === lastTapKey && (now - lastTapTime) < 360 && Math.hypot(mx - lastTapX, my - lastTapY) < 32) {
            lastTapTime = 0; lastTapKey = null;
            if (hit.realId && callbacks.onFocusReal) callbacks.onFocusReal(hit.realId);
            else if (hit.id != null && callbacks.onFocus) callbacks.onFocus(hit.id);
          } else {
            lastTapTime = now; lastTapX = mx; lastTapY = my; lastTapKey = key;
            if (hit.realId && callbacks.onSelectReal) callbacks.onSelectReal(hit.realId);
            else if (hit.id != null && callbacks.onSelect) callbacks.onSelect(hit.id);
          }
        }
      }
    }

    canvas.onpointerup = endPointer;
    canvas.onpointercancel = endPointer;

    canvas.onwheel = ev => {
      ev.preventDefault();
      if (ev.deltaY < 0 && cam.focusObjId == null && cam.focusRealId == null) {
        const rc = canvas.getBoundingClientRect();
        const hit = hitTest(ev.clientX - rc.left, ev.clientY - rc.top, false);
        if (hit) {
          if (hit.realId && callbacks.onFocusReal) { callbacks.onFocusReal(hit.realId); return; }
          if (hit.id != null && callbacks.onFocus) { callbacks.onFocus(hit.id); return; }
        }
      }
      zoomByFactor(cam, Math.pow(1.0015, clamp(ev.deltaY, -240, 240)));
      if (callbacks.onZoom) callbacks.onZoom(cam.targetDistKm, ev.deltaY);
    };
  }

  global.OrbitViewport3D = {
    PRESETS,
    createCamera,
    setPreset,
    focusObject,
    focusRealObject,
    exitFocus,
    zoomByFactor,
    stepCamera,
    computeEclipseAndLink,
    renderViewport3D,
    bindViewportControls,
  };
})(window);
