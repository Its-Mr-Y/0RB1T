// 0RB1T (0RB1T.DEV) -- True 3D Perspective Orbital Viewport, Exact Spherical Horizon Optics & Target Follow-Zoom
// Pure Canvas2D + 3D projective math (zero external CDN dependencies; works offline & on restricted networks).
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

  // Fixed celestial starfield on the unit sphere (archival monochrome stars)
  const STARS = [];
  (function initStars() {
    const rng = mulberry(90421);
    for (let i = 0; i < 460; i++) {
      const u = rng() * 2 - 1;
      const th = rng() * Math.PI * 2;
      const s = Math.sqrt(Math.max(0, 1 - u*u));
      STARS.push({
        dir: [s * Math.cos(th), s * Math.sin(th), u],
        alpha: 0.14 + Math.pow(rng(), 2.2) * 0.56,
        size: rng() > 0.88 ? 1.6 : 1.0,
      });
    }
  })();

  // Cached monochrome archival photogrammetry textures (spheres + seamless scrolling horizon terrain)
  const BODY_SPRITES = {};
  const HORIZON_TILES = {};

  // Seamless periodic 2D value noise for photorealistic monochrome Earth continents/clouds & lunar regolith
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

  function fbmPeriodic(u, v, baseX, baseY, seed) {
    let val = 0, amp = 0.52, fx = baseX, fy = baseY;
    for (let o = 0; o < 5; o++) {
      val += amp * periodicNoise(u, v, fx, fy, seed + o * 97);
      fx *= 2; fy *= 2; amp *= 0.5;
    }
    return val;
  }

  function getHorizonTile(bodyId) {
    if (HORIZON_TILES[bodyId]) return HORIZON_TILES[bodyId];
    const tw = 640, th = 360;
    const cv = document.createElement("canvas");
    cv.width = tw; cv.height = th;
    const g = cv.getContext("2d");

    let seed = 4219;
    for (let i = 0; i < bodyId.length; i++) seed = (seed * 37 + bodyId.charCodeAt(i)) >>> 0;
    const rng = mulberry(seed);

    const isEarth = bodyId === "Earth";
    const isGas = bodyId === "Jupiter" || bodyId === "Saturn" || bodyId === "Uranus" || bodyId === "Neptune";

    if (isEarth) {
      // Seamless archival Tiros/Apollo monochrome satellite Earth photography (zero seams, zero ovals!)
      const nw = 320, nh = 180;
      const tmp = document.createElement("canvas");
      tmp.width = nw; tmp.height = nh;
      const tg = tmp.getContext("2d");
      const img = tg.createImageData(nw, nh);
      const data = img.data;
      for (let py = 0; py < nh; py++) {
        const v = py / nh;
        for (let px = 0; px < nw; px++) {
          const u = px / nw;
          const land = fbmPeriodic(u, v, 4, 2, seed);
          const detail = fbmPeriodic(u, v, 10, 6, seed + 511);
          // Swirling zonal cloud bands (domain-warped fBM)
          const warp = (fbmPeriodic(u, v, 6, 3, seed + 999) - 0.5) * 0.22;
          const cloud = fbmPeriodic(u + warp, v * 1.15 - warp * 0.5, 6, 4, seed + 1777);
          let lum = land > 0.52 ? (86 + (land - 0.52) * 185 + detail * 28) : (30 + land * 42);
          if (cloud > 0.53) {
            const cAmt = clamp((cloud - 0.53) * 2.9, 0, 0.92);
            lum = lum * (1 - cAmt) + 226 * cAmt;
          }
          // Subtle archival film grain
          lum = clamp(Math.round(lum + (periodicNoise(u, v, 160, 90, seed + 33) - 0.5) * 14), 14, 240);
          const idx = (py * nw + px) * 4;
          data[idx] = lum;
          data[idx + 1] = lum;
          data[idx + 2] = Math.max(0, lum - 3);
          data[idx + 3] = 255;
        }
      }
      tg.putImageData(img, 0, 0);
      g.drawImage(tmp, 0, 0, tw, th);
      HORIZON_TILES[bodyId] = cv;
      return cv;
    }

    g.fillStyle = isGas ? "#929492" : "#9c9d9a";
    g.fillRect(0, 0, tw, th);

    if (isGas) {
      const nw = 320, nh = 180;
      const tmp = document.createElement("canvas");
      tmp.width = nw; tmp.height = nh;
      const tg = tmp.getContext("2d");
      const img = tg.createImageData(nw, nh);
      const data = img.data;
      for (let py = 0; py < nh; py++) {
        const v = py / nh;
        for (let px = 0; px < nw; px++) {
          const u = px / nw;
          const turb = (fbmPeriodic(u, v, 8, 6, seed + 77) - 0.5) * 0.08;
          const band = 0.5 + 0.35 * Math.sin((v + turb) * Math.PI * 14) + 0.15 * Math.cos((v - turb) * Math.PI * 26);
          const lum = clamp(Math.round(58 + band * 150), 22, 228);
          const idx = (py * nw + px) * 4;
          data[idx] = lum; data[idx + 1] = lum; data[idx + 2] = Math.max(0, lum - 3); data[idx + 3] = 255;
        }
      }
      tg.putImageData(img, 0, 0);
      g.drawImage(tmp, 0, 0, tw, th);
    } else {
      // High-contrast Lunar Orbiter / Apollo cratered regolith (seamless periodic noise + crisp shaded craters!)
      const nw = 320, nh = 180;
      const tmp = document.createElement("canvas");
      tmp.width = nw; tmp.height = nh;
      const tg = tmp.getContext("2d");
      const img = tg.createImageData(nw, nh);
      const data = img.data;
      for (let py = 0; py < nh; py++) {
        const v = py / nh;
        for (let px = 0; px < nw; px++) {
          const u = px / nw;
          const maria = fbmPeriodic(u, v, 4, 2, seed + 19);
          const grit = fbmPeriodic(u, v, 18, 10, seed + 211);
          const lum = clamp(Math.round(74 + maria * 72 + (grit - 0.5) * 44), 30, 200);
          const idx = (py * nw + px) * 4;
          data[idx] = lum; data[idx + 1] = lum; data[idx + 2] = Math.max(0, lum - 3); data[idx + 3] = 255;
        }
      }
      tg.putImageData(img, 0, 0);
      g.drawImage(tmp, 0, 0, tw, th);

      // Crisp shaded craters with dramatic sunlit left rim & deep dark interior shadow (matching reference!)
      for (let c = 0; c < 135; c++) {
        const x = rng() * tw, y = rng() * th;
        const r = c < 22 ? (22 + rng() * 34) : (c < 60 ? (9 + rng() * 16) : (3 + rng() * 6));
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
    const q = Math.round((((lightAngleRad % (Math.PI * 2)) + Math.PI * 2) % (Math.PI * 2)) / (Math.PI * 2) * 36) % 36;
    const key = `${bodyId}_${q}`;
    if (BODY_SPRITES[key]) return BODY_SPRITES[key];

    const size = 256, half = 128, rad = 126;
    const cv = document.createElement("canvas");
    cv.width = size; cv.height = size;
    const g = cv.getContext("2d");

    const lx = Math.cos((q / 36) * Math.PI * 2);
    const ly = Math.sin((q / 36) * Math.PI * 2);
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
      BODY_SPRITES[key] = cv;
      return cv;
    }

    g.save();
    g.beginPath(); g.arc(half, half, rad, 0, Math.PI * 2); g.clip();
    const tile = getHorizonTile(bodyId);
    g.drawImage(tile, 0, 0, 360, 360, 0, 0, size, size);

    // Sunlit spherical falloff + high-contrast terminator shadow
    const shGrad = g.createRadialGradient(
      half + L[0] * rad * 0.42,
      half - L[1] * rad * 0.42,
      rad * 0.12,
      half + L[0] * rad * 0.25,
      half - L[1] * rad * 0.25,
      rad * 1.18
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

    BODY_SPRITES[key] = cv;
    return cv;
  }

  // Procedural 3D faceted rotating asteroid mesh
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

  function createCamera() {
    const p = PRESETS.Earth_LEO;
    return {
      preset: "Earth_LEO",
      centerBody: p.body,
      localOnly: p.localOnly,
      focusObjId: null,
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
      hits: [],
      hoverId: null,
      lastScaleKmPerPx: 1,
    };
  }

  function setPreset(cam, presetId) {
    const p = PRESETS[presetId] || PRESETS.Earth_LEO;
    cam.preset = presetId;
    cam.centerBody = p.body;
    cam.localOnly = p.localOnly;
    cam.focusObjId = null;
    cam.targetYaw = p.yaw;
    cam.targetPitch = p.pitch;
    cam.targetDistKm = p.dist;
    cam.panKm = [0, 0, 0];
  }

  function focusObject(cam, st, obj) {
    if (!obj || !obj.alive) return;
    cam.focusObjId = obj.id;
    cam.centerBody = obj.orbit.parent;
    cam.localOnly = obj.orbit.parent !== "Sun";
    cam.panKm = [0, 0, 0];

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
      // Satellites, probes, derelicts, debris, UNID: dramatic 3/4 chase frame so both 3D solar wings
      // and parabolic dish show depth while the curved planetary horizon sweeps below!
      cam.targetDistKm = 0.30;
      cam.targetYaw = -Math.PI * 0.36;
      cam.targetPitch = 0.34;
    }
  }

  function exitFocus(cam) {
    if (cam.focusObjId == null) return;
    cam.focusObjId = null;
    const presetForBody = {
      Earth: "Earth_LEO", Moon: "Luna_System", Mars: "Mars_System",
      Jupiter: "Jupiter_System", Sun: "Belt_Jupiter"
    }[cam.centerBody] || "Earth_LEO";
    setPreset(cam, presetForBody);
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

  // Exact 3D spherical limb renderer: handles BOTH distant planet spheres AND sweeping low-orbit curved horizons!
  function drawBody3D(ctx, body, bodyPosRel, camOffset, fwd, right, up, focal, w, h, sunHelio, bodyHelioPos, nowS, orbitAngle) {
    const D = vSub(bodyPosRel, camOffset);
    const L = vLen(D);
    const R = body.r;
    if (L <= R * 1.001) return null;

    const dHat = vScale(D, 1 / L);
    const czCenter = vDot(D, fwd);
    const sinAlpha = clamp(R / L, 0, 0.9999);
    const alpha = Math.asin(sinAlpha);

    // Sun direction in screen-space for terminator orientation
    const toSun = body.id === "Sun" ? [1, 0, 0] : vNorm(vSub(sunHelio, bodyHelioPos));
    const lightAngle = Math.atan2(vDot(toSun, up), vDot(toSun, right));

    // Distant / medium sphere: standard centered projection (accurate whenever L > 2.2*R and center in front)
    if (L > R * 2.15 && czCenter > L * 0.25) {
      const cx = vDot(D, right), cy = vDot(D, up);
      const sx = w * 0.5 + (cx / czCenter) * focal;
      const sy = h * 0.5 - (cy / czCenter) * focal;
      const radPx = (R / Math.sqrt(Math.max(1, L*L - R*R))) * focal * (L / czCenter);
      const drawR = Math.max(body.id === "Sun" ? 5 : (body.isMoon ? 3 : 4), radPx);
      if (sx < -drawR - 20 || sx > w + drawR + 20 || sy < -drawR - 20 || sy > h + drawR + 20) return null;

      if (drawR >= 6 && drawR <= 1200) {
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

    // CLOSE ORBITAL HORIZON MODE (exact 3D tangent limb circle projection!)
    // Limb circle center C_limb = D - dHat*(R^2/L), radius R_limb = R*sqrt(1 - R^2/L^2)
    const cLimb = vScale(dHat, L - (R * R) / L);
    const rLimb = R * Math.sqrt(Math.max(0.0001, 1 - sinAlpha * sinAlpha));
    const tmp = Math.abs(vDot(dHat, [0, 0, 1])) < 0.9 ? [0, 0, 1] : [1, 0, 0];
    const uLimb = vNorm(vCross(dHat, tmp));
    const vLimb = vCross(dHat, uLimb);

    const pts = [];
    const segs = 96;
    for (let i = 0; i <= segs; i++) {
      const t = (i / segs) * Math.PI * 2;
      const p3 = vAdd(cLimb, vAdd(vScale(uLimb, Math.cos(t) * rLimb), vScale(vLimb, Math.sin(t) * rLimb)));
      const cz = vDot(p3, fwd);
      if (cz <= 0.1) continue;
      const sx = w * 0.5 + (vDot(p3, right) / cz) * focal;
      const sy = h * 0.5 - (vDot(p3, up) / cz) * focal;
      if (sx >= -w && sx <= w * 2 && sy >= -h && sy <= h * 2) {
        pts.push({ x: sx, y: sy });
      }
    }
    if (pts.length < 4) return null;

    // Sort visible horizon arc left-to-right along screen X (or close loop if full sphere fits)
    // Check which side of the limb points toward planet center in screen space!
    const downX = vDot(dHat, right);
    const downY = -vDot(dHat, up);
    // Keep only the upper/front-facing visible ridge (sort by angle around screen-projected center direction)
    pts.sort((a, b) => a.x - b.x);
    // Deduplicate to clean upper/closest horizon silhouette curve
    const ridge = [];
    let minY = Infinity, maxY = -Infinity;
    for (const p of pts) {
      if (p.y < minY) minY = p.y;
      if (p.y > maxY) maxY = p.y;
    }
    // Bin across X to extract exact top/bottom horizon ridge facing camera
    const bins = 64;
    const binExt = new Array(bins).fill(null);
    for (const p of pts) {
      const bi = clamp(Math.floor(((p.x + 80) / (w + 160)) * bins), 0, bins - 1);
      const cur = binExt[bi];
      if (!cur || (downY >= 0 ? p.y < cur.y : p.y > cur.y)) binExt[bi] = p;
    }
    for (const p of binExt) if (p) ridge.push(p);
    if (ridge.length < 3) return null;

    const tile = getHorizonTile(body.id);
    ctx.save();
    ctx.beginPath();
    ctx.moveTo(ridge[0].x, ridge[0].y);
    for (let i = 1; i < ridge.length; i++) ctx.lineTo(ridge[i].x, ridge[i].y);
    // Close polygon toward the planet interior direction
    const closeY = downY >= 0 ? h + 40 : -40;
    ctx.lineTo(ridge[ridge.length - 1].x, closeY);
    ctx.lineTo(ridge[0].x, closeY);
    ctx.closePath();
    ctx.clip();

    // Draw seamlessly scrolling monochrome cratered/orbital surface moving beneath the spacecraft!
    const scrollPx = (((orbitAngle * 1400) % tile.width) + tile.width) % tile.width;
    const topY = downY >= 0 ? Math.max(-40, minY - 12) : Math.min(h + 40, maxY - tile.height + 12);
    for (let x = -scrollPx - tile.width; x < w + tile.width; x += tile.width) {
      ctx.drawImage(tile, x, topY, tile.width, Math.max(tile.height, h - topY + 60));
    }

    // Terminator shadow gradient sweeping smoothly across the curved planetary limb (just like the reference image!)
    const termGrad = ctx.createLinearGradient(w * 0.15, topY, w * 0.85, topY + h * 0.55);
    termGrad.addColorStop(0, "rgba(244,242,236,0.16)");
    termGrad.addColorStop(0.45, "rgba(18,20,22,0.14)");
    termGrad.addColorStop(0.78, "rgba(10,12,13,0.78)");
    termGrad.addColorStop(1, "rgba(8,10,11,0.96)");
    ctx.fillStyle = termGrad;
    ctx.fillRect(0, 0, w, h);
    ctx.restore();

    // Crisp monochrome horizon limb edge hairline
    ctx.strokeStyle = "rgba(229,227,221,0.34)";
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.moveTo(ridge[0].x, ridge[0].y);
    for (let i = 1; i < ridge.length; i++) ctx.lineTo(ridge[i].x, ridge[i].y);
    ctx.stroke();

    // Pick a crisp landmark callout point right on the curved surface (echoing "NORTH NOTCH" in the reference!)
    const midIdx = Math.floor(ridge.length * 0.54);
    const lm = ridge[midIdx];
    return { sx: lm.x, sy: lm.y + (downY >= 0 ? 58 : -58), drawR: 999, isHorizon: true, bodyName: body.name };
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
        const cross2 = (p1.x - p0.x) * (p2.y - p0.y) - (p1.y - p0.y) * (p2.x - p0.x);
        if (cross2 > 0) continue;
        const n = vNorm(vCross(vSub(v1, v0), vSub(v2, v0)));
        const lit = clamp(vDot(n, sunDirFromObj) * 0.8 + 0.2, 0.08, 1.0);
        const lum = Math.round(24 + lit * 204);
        tris.push({ z: (p0.z + p1.z + p2.z) / 3, pts: [p0, p1, p2], lum });
      }
      tris.sort((a, b) => b.z - a.z);
      for (const t of tris) {
        ctx.fillStyle = `rgb(${t.lum},${t.lum},${Math.max(0, t.lum - 4)})`;
        ctx.strokeStyle = "rgba(16,18,20,0.52)";
        ctx.lineWidth = 0.7;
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
        drawPoly([[sx-0.2, 0.25, 0], [sx+0.2, 0.25, 0], [sx+0.2, 1.85, 0], [sx-0.2, 1.85, 0]],
          "rgba(56,62,66,0.9)", "#d0d2ce", 1);
        drawPoly([[sx-0.2, -0.25, 0], [sx+0.2, -0.25, 0], [sx+0.2, -1.85, 0], [sx-0.2, -1.85, 0]],
          "rgba(56,62,66,0.9)", "#d0d2ce", 1);
      }
      drawPoly([[-0.65,-0.28,0.28],[0.65,-0.28,0.28],[0.65,0.28,0.28],[-0.65,0.28,0.28]], "#cecfc9", "#121415", 1);
      drawPoly([[-0.65,-0.28,-0.28],[0.65,-0.28,-0.28],[0.65,-0.28,0.28],[-0.65,-0.28,0.28]], "#7c8285", "#121415", 1);
      drawPoly([[-0.25,-0.85,0.22],[0.25,-0.85,0.22],[0.25,0.85,0.22],[-0.25,0.85,0.22]], "#e2e0da", "#121415", 1);
      drawSeg([0, 0, 0.28], [0, 0, 0.95], "#e27d4c", 1.6);
      return;
    }

    // Artificial Satellite, Player Probe, or Derelict Spacecraft
    const tumble = obj.kind === "DER" ? nowS * 0.25 : 0;
    const ct = Math.cos(tumble), stn = Math.sin(tumble);
    const R = (p) => tumble ? [p[0]*ct - p[1]*stn, p[0]*stn + p[1]*ct, p[2]] : p;

    drawPoly([R([-0.24, 0.45, 0]), R([0.24, 0.45, 0]), R([0.24, 2.25, 0]), R([-0.24, 2.25, 0])],
      "rgba(42,48,52,0.94)", "#d2d4d0", 1);
    drawSeg(R([0, 0.45, 0]), R([0, 2.25, 0]), "#7b8185", 0.9);

    const bend = obj.kind === "DER" ? 0.42 : 0;
    drawPoly([R([-0.24, -0.45, 0]), R([0.24, -0.45, 0]), R([0.24 + bend, -2.05, bend]), R([-0.24 + bend, -2.05, bend])],
      "rgba(42,48,52,0.94)", obj.kind === "DER" ? "#7c8185" : "#d2d4d0", 1);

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

  function renderViewport3D(canvas, st, cam, selectedObjId) {
    if (!canvas) return;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const cssW = canvas.clientWidth || 780;
    const cssH = canvas.clientHeight || 520;
    if (canvas.width !== Math.round(cssW * dpr) || canvas.height !== Math.round(cssH * dpr)) {
      canvas.width = Math.round(cssW * dpr);
      canvas.height = Math.round(cssH * dpr);
    }
    const ctx = canvas.getContext("2d");
    ctx.save();
    ctx.scale(dpr, dpr);
    const w = cssW, h = cssH;

    // 1. Deep archival charcoal-black void
    ctx.fillStyle = "#0a0c0d";
    ctx.fillRect(0, 0, w, h);

    const focusObj = cam.focusObjId != null ? st.objects.find(o => o.id === cam.focusObjId && o.alive) : null;
    if (cam.focusObjId != null && !focusObj) cam.focusObjId = null;

    const nowS = st.nowS;
    let pivotHelio, focusStateRel = null, focusParent = cam.centerBody;
    // Reference frame basis (U_x, U_y, U_z) for camera orbit sphere
    let Ux = [1, 0, 0], Uy = [0, 1, 0], Uz = [0, 0, 1];
    let orbitAngle = 0;

    if (focusObj) {
      focusParent = focusObj.orbit.parent;
      const fh = E.objHelio(focusObj.orbit, nowS);
      pivotHelio = fh.p;
      focusStateRel = E.keplerToState(focusObj.orbit, nowS);
      orbitAngle = Math.atan2(focusStateRel.p[1], focusStateRel.p[0]);
      // When following an orbiter around a planet/moon, align local vertical Z = radial outward from planet,
      // X = prograde velocity, Y = orbital normal — so the parent horizon sweeps naturally beneath the craft!
      if (focusObj.orbit.parent !== "Sun" && focusObj.kind !== "MOON") {
        Uz = vNorm(focusStateRel.p);
        Ux = vNorm(vSub(focusStateRel.v, vScale(Uz, vDot(focusStateRel.v, Uz))));
        Uy = vCross(Uz, Ux);
      }
    } else {
      pivotHelio = E.bodyHelio(cam.centerBody, nowS).p;
    }

    // 3D Camera position & basis expressed in (Ux, Uy, Uz)
    const cp = Math.cos(cam.pitch), sp = Math.sin(cam.pitch);
    const cy = Math.cos(cam.yaw), sy = Math.sin(cam.yaw);
    const camLocal = [cam.distKm * cp * cy, cam.distKm * cp * sy, cam.distKm * sp];
    const camOffset = vAdd(orientPoint(camLocal, Ux, Uy, Uz), cam.panKm);
    const fwd = vNorm(vSub(cam.panKm, camOffset));
    const right = vNorm(vCross(fwd, Uz));
    const up = vCross(right, fwd);

    const fovRad = 44 * Math.PI / 180;
    const focal = (Math.min(w, h) * 0.5) / Math.tan(fovRad * 0.5);
    const nearClip = Math.max(0.0005, cam.distKm * 0.002);
    cam.lastScaleKmPerPx = cam.distKm / focal;

    function projectRel(relKm) {
      const d = vSub(relKm, camOffset);
      const cz = vDot(d, fwd);
      if (cz <= nearClip) return null;
      const cx = vDot(d, right);
      const cyv = vDot(d, up);
      return {
        x: w * 0.5 + (cx / cz) * focal,
        y: h * 0.5 - (cyv / cz) * focal,
        z: cz,
        scale: focal / cz,
      };
    }

    // 2. 3D Starfield
    for (const s of STARS) {
      const cz = vDot(s.dir, fwd);
      if (cz <= 0.05) continue;
      const sx = w * 0.5 + (vDot(s.dir, right) / cz) * focal;
      const syv = h * 0.5 - (vDot(s.dir, up) / cz) * focal;
      if (sx < 0 || sx > w || syv < 0 || syv > h) continue;
      ctx.fillStyle = `rgba(229,227,221,${s.alpha.toFixed(2)})`;
      ctx.fillRect(sx, syv, s.size, s.size);
    }

    // 3. Reference-style `+` crosshair registration grid & subtle 3D ecliptic plane grid
    if (cam.gridOn) {
      const step = 46;
      ctx.strokeStyle = "rgba(130,138,144,0.24)";
      ctx.lineWidth = 1;
      for (let gx = 28; gx < w - 12; gx += step) {
        for (let gy = 54; gy < h - 16; gy += step) {
          ctx.beginPath();
          ctx.moveTo(gx - 3, gy); ctx.lineTo(gx + 3, gy);
          ctx.moveTo(gx, gy - 3); ctx.lineTo(gx, gy + 3);
          ctx.stroke();
        }
      }
      if (!focusObj || cam.distKm > 160) {
        const ringBase = Math.pow(10, Math.floor(Math.log10(Math.max(10, cam.distKm * 0.45))));
        ctx.strokeStyle = "rgba(116,124,130,0.16)";
        ctx.lineWidth = 1;
        for (const mult of [0.5, 1, 2]) {
          const rad = ringBase * mult;
          if (rad < 5) continue;
          ctx.beginPath();
          let started = false;
          for (let i = 0; i <= 72; i++) {
            const a = (i / 72) * Math.PI * 2;
            const p = projectRel([rad * Math.cos(a), rad * Math.sin(a), 0]);
            if (!p) { started = false; continue; }
            if (!started) { ctx.moveTo(p.x, p.y); started = true; } else ctx.lineTo(p.x, p.y);
          }
          ctx.stroke();
        }
        const axLen = ringBase * 2.2;
        for (const seg of [[[-axLen,0,0],[axLen,0,0]], [[0,-axLen,0],[0,axLen,0]]]) {
          const p0 = projectRel(seg[0]), p1 = projectRel(seg[1]);
          if (p0 && p1) {
            ctx.beginPath(); ctx.moveTo(p0.x, p0.y); ctx.lineTo(p1.x, p1.y); ctx.stroke();
          }
        }
      }
    }

    // Calibrated ruler ticks along viewport top edge (matching reference image!)
    ctx.strokeStyle = "rgba(150,156,160,0.44)";
    ctx.lineWidth = 1;
    for (let tx = 14; tx < w - 14; tx += 10) {
      const major = ((tx - 14) % 50) === 0;
      ctx.beginPath();
      ctx.moveTo(tx, 36);
      ctx.lineTo(tx, major ? 44 : 40);
      ctx.stroke();
    }

    // 4. Planetary/Moon orbital rings (3D true inclined ellipses)
    const sunHelio = [0, 0, 0];
    if (cam.orbitsOn && (!focusObj || cam.distKm > 60)) {
      const refBody = focusObj ? focusParent : cam.centerBody;
      const refPos = E.bodyHelio(refBody, nowS).p;
      for (const b of Object.values(E.BODIES)) {
        if (b.id === refBody || b.parent !== refBody) continue;
        const per = E.keplerPeriod(b.orbit);
        if (per <= 0) continue;
        ctx.strokeStyle = "rgba(140,146,150,0.22)";
        ctx.lineWidth = 1;
        ctx.beginPath();
        let started = false;
        const segs = 96;
        for (let i = 0; i <= segs; i++) {
          const ts = nowS + (i / segs) * per;
          const posRel = E.keplerToState(b.orbit, ts).p;
          const p = projectRel(vSub(vAdd(refPos, posRel), pivotHelio));
          if (!p) { started = false; continue; }
          if (!started) { ctx.moveTo(p.x, p.y); started = true; } else ctx.lineTo(p.x, p.y);
        }
        ctx.stroke();
      }
    }

    // 5. Celestial Bodies (depth-sorted, using exact spherical limb horizon optics!)
    const bodiesToDraw = [];
    for (const b of Object.values(E.BODIES)) {
      const bp = E.bodyHelio(b.id, nowS).p;
      const rel = vSub(bp, pivotHelio);
      const dist = vLen(vSub(rel, camOffset));
      const isKey = b.id === cam.centerBody || b.id === focusParent || b.parent === cam.centerBody;
      if (!isKey && (b.r / Math.max(1, dist)) * focal < 1.2) continue;
      bodiesToDraw.push({ b, bp, rel, dist });
    }
    bodiesToDraw.sort((a, b) => b.dist - a.dist);

    let horizonLandmark = null;
    for (const item of bodiesToDraw) {
      const res = drawBody3D(ctx, item.b, item.rel, camOffset, fwd, right, up, focal, w, h, sunHelio, item.bp, nowS, orbitAngle);
      if (!res) continue;
      if (res.isHorizon) {
        horizonLandmark = res;
      } else if (cam.labelsOn && res.sx > 16 && res.sx < w - 60 && res.sy > 46 && res.sy < h - 18 && res.drawR < 160) {
        ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
        ctx.fillStyle = "#b6b8b5";
        ctx.fillText(item.b.name.toUpperCase(), res.sx + Math.min(res.drawR, 28) + 6, res.sy + 3);
      }
    }

    // If a close planetary horizon is filling the lower viewport, show a crisp surface reference callout (like "NORTH NOTCH"!)
    if (horizonLandmark && focusObj && horizonLandmark.sy > 60 && horizonLandmark.sy < h - 46) {
      const subLon = Math.round((((orbitAngle * 180 / Math.PI) % 360) + 360) % 360);
      drawCallout(ctx, horizonLandmark.sx, horizonLandmark.sy,
        `${horizonLandmark.bodyName.toUpperCase()} SUBPOINT ${String(subLon).padStart(3,"0")}°E`, -36, 18, "#e8e6e0");
    }

    // 6. Selected / Focused Object 3D Orbit Arc:
    //    Solid warm-ivory PAST trajectory (□ LAST FIX) + Dashed signal-orange FUTURE trajectory (- - PREDICTED)
    const selObj = st.objects.find(o => o.id === selectedObjId && o.alive) || focusObj;
    if (selObj && cam.orbitsOn) {
      const per = E.keplerPeriod(selObj.orbit);
      const parPos = E.bodyHelio(selObj.orbit.parent, nowS).p;
      const speedKmS = Math.max(0.05, E.vLen(E.keplerToState(selObj.orbit, nowS).v));
      const closeArcS = Math.min(per > 0 ? per * 0.45 : 7200, Math.max(20, (cam.distKm * 4.5) / speedKmS));
      const isFocusedSel = focusObj && focusObj.id === selObj.id;
      const arcSpanS = (isFocusedSel && cam.distKm < 2500) ? closeArcS : (per > 0 ? per * 0.48 : 86400 * 12);

      // Past solid warm-ivory curve (LAST FIX)
      ctx.strokeStyle = "#e8e6e0";
      ctx.lineWidth = isFocusedSel ? 1.8 : 1.3;
      ctx.beginPath();
      let started = false;
      const steps = 64;
      for (let i = -steps; i <= 0; i++) {
        const dt = (i / steps) * arcSpanS;
        const relParent = E.keplerToState(selObj.orbit, nowS + dt).p;
        const p = projectRel(vSub(vAdd(parPos, relParent), pivotHelio));
        if (!p) { started = false; continue; }
        if (!started) { ctx.moveTo(p.x, p.y); started = true; } else ctx.lineTo(p.x, p.y);
      }
      ctx.stroke();

      // Future dashed signal-orange curve (- - PREDICTED)
      ctx.save();
      ctx.strokeStyle = "#e27d4c";
      ctx.lineWidth = isFocusedSel ? 1.8 : 1.3;
      ctx.setLineDash([6, 5]);
      ctx.beginPath();
      started = false;
      for (let i = 0; i <= steps; i++) {
        const dt = (i / steps) * arcSpanS;
        const relParent = E.keplerToState(selObj.orbit, nowS + dt).p;
        const p = projectRel(vSub(vAdd(parPos, relParent), pivotHelio));
        if (!p) { started = false; continue; }
        if (!started) { ctx.moveTo(p.x, p.y); started = true; } else ctx.lineTo(p.x, p.y);
      }
      ctx.stroke();
      ctx.restore();

      // Moving milepost ticks along focused orbit so live velocity through space is unmistakable even at 1x!
      if (isFocusedSel) {
        const tickSpacingS = Math.max(0.5, Math.pow(10, Math.floor(Math.log10(Math.max(0.5, arcSpanS / 8)))));
        const firstTick = Math.floor((nowS - arcSpanS) / tickSpacingS) * tickSpacingS;
        for (let ts = firstTick; ts <= nowS + arcSpanS; ts += tickSpacingS) {
          const dt = ts - nowS;
          if (Math.abs(dt) < tickSpacingS * 0.1) continue;
          const relParent = E.keplerToState(selObj.orbit, ts).p;
          const p = projectRel(vSub(vAdd(parPos, relParent), pivotHelio));
          if (!p || p.x < 10 || p.x > w - 10 || p.y < 44 || p.y > h - 10) continue;
          ctx.fillStyle = dt > 0 ? "rgba(226,125,76,0.8)" : "rgba(232,230,224,0.68)";
          ctx.fillRect(p.x - 1.5, p.y - 1.5, 3, 3);
        }
      }
    }

    // 7. Tracked Objects (dots & 3D close-up models)
    cam.hits = [];
    let plotted = 0;
    const isCloseFocus = focusObj != null && cam.distKm < 260;

    for (const o of st.objects) {
      if (!o.alive) continue;
      if (cam.localOnly && o.orbit.parent !== focusParent && o.id !== selectedObjId) continue;

      const oh = E.objHelio(o.orbit, nowS);
      const rel = vSub(oh.p, pivotHelio);
      const p = projectRel(rel);
      if (!p) continue;
      if (p.x < 4 || p.x > w - 4 || p.y < 40 || p.y > h - 4) continue;

      plotted++;
      const isSel = o.id === selectedObjId;
      const isHov = o.id === cam.hoverId;
      const isMine = o.owner === st.agency.id;

      if (focusObj && o.id === focusObj.id && isCloseFocus && o.kind !== "MOON") {
        const sunDir = vNorm(vSub(sunHelio, oh.p));
        const radDir = vNorm(focusStateRel.p);
        const modelScaleKm = o.kind === "AST" || o.kind === "COM"
          ? Math.max(0.25, (o.radiusM || 500) / 1000)
          : (o.kind === "STN" ? 0.085 : 0.025);
        const modelPx = (modelScaleKm / Math.max(0.01, cam.distKm)) * focal;
        if (modelPx >= 3.5) {
          drawCloseUpObject3D(ctx, o, nowS, projectRel, sunDir, focusStateRel.v, radDir, modelScaleKm);
        } else {
          ctx.fillStyle = "#e8e6e0";
          ctx.fillRect(p.x - 2, p.y - 2, 4, 4);
        }

        // Prograde velocity vector arrow with clean non-overlapping pill badge above the trajectory line
        const vHat = vNorm(focusStateRel.v);
        const pTip = projectRel(vScale(vHat, cam.distKm * 0.24));
        if (pTip) {
          ctx.strokeStyle = "rgba(226,125,76,0.85)";
          ctx.lineWidth = 1.4;
          ctx.beginPath(); ctx.moveTo(p.x, p.y); ctx.lineTo(pTip.x, pTip.y); ctx.stroke();
          ctx.fillStyle = "#e27d4c";
          ctx.fillRect(pTip.x - 2, pTip.y - 2, 4, 4);
          const vLbl = `+V ${E.vLen(focusStateRel.v).toFixed(2)} km/s`;
          ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
          const vtw = ctx.measureText(vLbl).width + 10;
          const vlx = pTip.x + 8, vly = pTip.y - 16;
          ctx.fillStyle = "rgba(10,12,13,0.88)";
          ctx.fillRect(vlx - 4, vly - 10, vtw, 15);
          ctx.fillStyle = "#e27d4c";
          ctx.fillText(vLbl, vlx + 1, vly + 1);
        }

        // Crisp square reticle + clean callsign placed well above the top antenna dish
        const boxR = clamp(Math.round(modelPx * 0.9), 8, 22);
        ctx.strokeStyle = "#e8e6e0";
        ctx.lineWidth = 1.2;
        ctx.strokeRect(p.x - boxR, p.y - boxR, boxR * 2, boxR * 2);
        const vn = E.visibleName(st, o);
        ctx.font = '11px ui-monospace, "Cascadia Mono", Consolas, monospace';
        const vnw = ctx.measureText(vn).width + 12;
        const lblY = Math.max(58, p.y - Math.max(boxR + 28, modelPx * 1.15 + 14));
        ctx.fillStyle = "rgba(10,12,13,0.86)";
        ctx.fillRect(p.x - vnw * 0.5, lblY - 11, vnw, 16);
        ctx.fillStyle = "#e8e6e0";
        ctx.fillText(vn, p.x - (vnw - 12) * 0.5, lblY + 1);
      } else {
        // Minimal monochrome dots & distinct shapes (color retained ONLY where necessary!)
        if (o.kind === "DEB") {
          ctx.fillStyle = isSel ? "#e27d4c" : "rgba(130,136,142,0.52)";
          ctx.fillRect(p.x - 1, p.y - 1, 2, 2);
        } else if (o.kind === "AST") {
          const isPt = o.assay.pt >= 100 && st.knowledge[o.id]?.level >= 4;
          ctx.fillStyle = isSel ? "#e8e6e0" : (isPt ? "#88b594" : "rgba(182,184,181,0.68)");
          const sz = isPt ? 3 : 2;
          ctx.fillRect(p.x - sz/2, p.y - sz/2, sz, sz);
        } else if (o.kind === "COM") {
          ctx.strokeStyle = "rgba(229,227,221,0.6)";
          ctx.lineWidth = 1;
          ctx.beginPath(); ctx.moveTo(p.x, p.y); ctx.lineTo(p.x + 7, p.y - 5); ctx.stroke();
          ctx.fillStyle = "#e8e6e0";
          ctx.fillRect(p.x - 1.5, p.y - 1.5, 3, 3);
        } else if (o.kind === "STN") {
          ctx.strokeStyle = "#e8e6e0"; ctx.lineWidth = 1;
          ctx.strokeRect(p.x - 4, p.y - 4, 8, 8);
          ctx.fillStyle = "#e8e6e0"; ctx.fillRect(p.x - 1.5, p.y - 1.5, 3, 3);
        } else if (o.kind === "UNID") {
          ctx.strokeStyle = "#e27d4c"; ctx.lineWidth = 1;
          ctx.beginPath();
          ctx.moveTo(p.x, p.y - 3.5); ctx.lineTo(p.x + 3.5, p.y);
          ctx.lineTo(p.x, p.y + 3.5); ctx.lineTo(p.x - 3.5, p.y); ctx.closePath();
          ctx.stroke();
        } else if (o.kind === "DER") {
          ctx.strokeStyle = "#9da2a6"; ctx.lineWidth = 1;
          ctx.beginPath();
          ctx.moveTo(p.x, p.y - 3); ctx.lineTo(p.x + 3, p.y);
          ctx.lineTo(p.x, p.y + 3); ctx.lineTo(p.x - 3, p.y); ctx.closePath();
          ctx.stroke();
        } else if (o.kind === "PRB") {
          ctx.fillStyle = isMine ? "#e8e6e0" : "#b6b8b5";
          ctx.beginPath();
          ctx.moveTo(p.x, p.y - 4); ctx.lineTo(p.x + 4, p.y);
          ctx.lineTo(p.x, p.y + 4); ctx.lineTo(p.x - 4, p.y); ctx.closePath();
          ctx.fill();
          if (isMine && cam.labelsOn && !isSel) {
            ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
            ctx.fillStyle = "#e8e6e0";
            ctx.fillText(o.designation, p.x + 7, p.y + 3);
          }
        } else if (o.kind === "SAT") {
          ctx.fillStyle = o.health < 70 ? "#e27d4c" : "rgba(229,227,221,0.85)";
          ctx.fillRect(p.x - 1.5, p.y - 1.5, 3, 3);
        } else {
          ctx.strokeStyle = "rgba(229,227,221,0.45)";
          ctx.beginPath(); ctx.arc(p.x, p.y, 4.5, 0, Math.PI * 2); ctx.stroke();
        }

        if (isSel) {
          ctx.strokeStyle = "#e8e6e0";
          ctx.lineWidth = 1.4;
          ctx.strokeRect(p.x - 6, p.y - 6, 12, 12);
          const vn = E.visibleName(st, o);
          ctx.font = '11px ui-monospace, "Cascadia Mono", Consolas, monospace';
          ctx.fillStyle = "#e8e6e0";
          ctx.fillText(vn, clamp(p.x - ctx.measureText(vn).width * 0.5, 10, w - 120), Math.max(54, p.y - 12));
        } else if (isHov) {
          ctx.strokeStyle = "rgba(229,227,221,0.75)";
          ctx.lineWidth = 1;
          ctx.strokeRect(p.x - 5, p.y - 5, 10, 10);
          ctx.font = '10px ui-monospace, "Cascadia Mono", Consolas, monospace';
          ctx.fillStyle = "#e8e6e0";
          ctx.fillText(E.visibleName(st, o), p.x + 9, p.y + 3);
        }
      }

      if (cam.hits.length < 1800) {
        cam.hits.push({ x: p.x, y: p.y, id: o.id, z: p.z });
      }
    }

    // 8. Bottom-left technical telemetry badge matching "ALT 100.0 km" in the reference image
    let altBadge = "";
    if (selObj) {
      const rel = E.keplerToState(selObj.orbit, nowS);
      const par = E.BODIES[selObj.orbit.parent];
      const altKm = Math.max(0, E.vLen(rel.p) - par.r);
      const altStr = altKm >= 1e6 ? `${(altKm / E.AU_KM).toFixed(3)} AU` : `${altKm.toFixed(1)} km`;
      altBadge = `ALT  ${altStr}   ·   VEL ${E.vLen(rel.v).toFixed(2)} km/s`;
    } else {
      altBadge = `CAM  ${cam.distKm >= 1e6 ? (cam.distKm/E.AU_KM).toFixed(2) + " AU" : Math.round(cam.distKm).toLocaleString() + " km"}`;
    }
    ctx.font = '11px ui-monospace, "Cascadia Mono", Consolas, monospace';
    const bw = ctx.measureText(altBadge).width + 20;
    ctx.fillStyle = "rgba(10,12,13,0.92)";
    ctx.fillRect(14, h - 34, bw, 22);
    ctx.strokeStyle = "#3a3f43";
    ctx.lineWidth = 1;
    ctx.strokeRect(14, h - 34, bw, 22);
    ctx.fillStyle = "#e8e6e0";
    ctx.fillText(altBadge, 24, h - 19);

    const yawDeg = Math.round(((cam.yaw * 180 / Math.PI) % 360 + 360) % 360);
    const pitchDeg = Math.round(cam.pitch * 180 / Math.PI);
    const camBadge = `3D AZ ${String(yawDeg).padStart(3,"0")}° EL ${pitchDeg >= 0 ? "+" : ""}${pitchDeg}° · ${plotted} TRACKS`;
    const cw = ctx.measureText(camBadge).width + 16;
    ctx.fillStyle = "rgba(10,12,13,0.85)";
    ctx.fillRect(w - cw - 14, h - 34, cw, 22);
    ctx.fillStyle = "#7c8185";
    ctx.fillText(camBadge, w - cw - 6, h - 19);

    ctx.restore();
    return { plotted, focusObj };
  }

  function bindViewportControls(canvas, cam, callbacks) {
    let dragging = false, moved = false, panMode = false;
    let startX = 0, startY = 0, lastX = 0, lastY = 0;

    function hitTest(mx, my) {
      let bestD = 15, best = null;
      for (const h of cam.hits) {
        const d = Math.hypot(mx - h.x, my - h.y);
        if (d < bestD) { bestD = d; best = h; }
      }
      return best ? best.id : null;
    }

    canvas.oncontextmenu = ev => ev.preventDefault();

    canvas.onpointerdown = ev => {
      dragging = true;
      moved = false;
      panMode = ev.button === 2 || ev.shiftKey;
      startX = lastX = ev.clientX;
      startY = lastY = ev.clientY;
      canvas.setPointerCapture(ev.pointerId);
    };

    canvas.onpointermove = ev => {
      const rc = canvas.getBoundingClientRect();
      const mx = ev.clientX - rc.left, my = ev.clientY - rc.top;
      if (!dragging) {
        cam.hoverId = hitTest(mx, my);
        canvas.style.cursor = cam.hoverId != null ? "pointer" : "grab";
        return;
      }
      const dx = ev.clientX - lastX, dy = ev.clientY - lastY;
      lastX = ev.clientX; lastY = ev.clientY;
      if (Math.hypot(ev.clientX - startX, ev.clientY - startY) > 4) moved = true;

      if (panMode) {
        const scale = cam.lastScaleKmPerPx || (cam.distKm / 400);
        const cp = Math.cos(cam.pitch), sp = Math.sin(cam.pitch);
        const cy = Math.cos(cam.yaw), sy = Math.sin(cam.yaw);
        const fwd = vNorm([-cp*cy, -cp*sy, -sp]);
        const right = vNorm(vCross(fwd, [0, 0, 1]));
        const up = vCross(right, fwd);
        cam.panKm = vAdd(cam.panKm, vAdd(vScale(right, -dx * scale), vScale(up, dy * scale)));
      } else {
        cam.targetYaw -= dx * 0.0068;
        cam.targetPitch = clamp(cam.targetPitch + dy * 0.0068, -1.48, 1.48);
      }
    };

    canvas.onpointerup = ev => {
      if (!dragging) return;
      dragging = false;
      try { canvas.releasePointerCapture(ev.pointerId); } catch (_) {}
      if (!moved && ev.button === 0) {
        const rc = canvas.getBoundingClientRect();
        const id = hitTest(ev.clientX - rc.left, ev.clientY - rc.top);
        if (id != null && callbacks.onSelect) callbacks.onSelect(id);
      }
    };

    canvas.ondblclick = ev => {
      const rc = canvas.getBoundingClientRect();
      const id = hitTest(ev.clientX - rc.left, ev.clientY - rc.top);
      if (id != null && callbacks.onFocus) callbacks.onFocus(id);
    };

    canvas.onwheel = ev => {
      ev.preventDefault();
      // If user scrolls IN directly over a dot on the map, seamlessly lock & fly straight to it!
      if (ev.deltaY < 0 && cam.focusObjId == null) {
        const rc = canvas.getBoundingClientRect();
        const hid = hitTest(ev.clientX - rc.left, ev.clientY - rc.top);
        if (hid != null && callbacks.onFocus) {
          callbacks.onFocus(hid);
          return;
        }
      }
      const factor = Math.pow(1.0015, clamp(ev.deltaY, -240, 240));
      const minD = cam.focusObjId != null ? 0.05 : 650;
      const maxD = 85 * E.AU_KM;
      cam.targetDistKm = clamp(cam.targetDistKm * factor, minD, maxD);
      if (callbacks.onZoom) callbacks.onZoom(cam.targetDistKm, ev.deltaY);
    };
  }

  global.OrbitViewport3D = {
    PRESETS,
    createCamera,
    setPreset,
    focusObject,
    exitFocus,
    stepCamera,
    renderViewport3D,
    bindViewportControls,
  };
})(window);
