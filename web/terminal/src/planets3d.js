// 0RB1T v7 — Physically Oriented 3D Planetary Globe & Ring Renderer
// Renders true rotating 3D globes using NASA/Solar System Scope equirectangular
// surface maps (Earth Blue Marble + Black Marble night lights + drifting clouds,
// Moon LRO, Mars Viking/MGS, Mercury, Venus, Jupiter, Saturn, Uranus, Neptune,
// Sun, Ceres) plus procedural outer moons, real axial obliquity, sidereal rotation
// from simNowS, real-time 3D solar terminator, ocean sun-glint, Rayleigh limb glow,
// and depth-sorted 3D rings for Saturn & Uranus.

const TWO_PI = Math.PI * 2;
const DEG = Math.PI / 180;
const J2000_UNIX_S = 946728000; // 2000-01-01T12:00:00Z

// Real astronomical parameters per Solar System body:
// obliq: axial obliquity (deg), periodS: sidereal rotation (negative = retrograde),
// flat: polar oblateness (b/a), atmo: limb glow RGB + strength, tex: bundled asset key.
const BODY_SPECS = {
  Sun:       { obliq: 7.25,   periodS: 2192832,   flat: 1.0,   tex: "sun",       emissive: true,  atmo: [255, 224, 155, 0.55] },
  Mercury:   { obliq: 0.03,   periodS: 5067014,   flat: 1.0,   tex: "mercury",   emissive: false, atmo: null },
  Venus:     { obliq: 177.36, periodS: -345600,   flat: 1.0,   tex: "venus",     emissive: false, atmo: [246, 220, 158, 0.42] },
  Earth:     { obliq: 23.439, periodS: 86164.09,  flat: 0.996, tex: "earth_day", nightTex: "earth_night", cloudTex: "earth_clouds", emissive: false, atmo: [108, 178, 255, 0.52], oceanSpec: true },
  Moon:      { obliq: 6.68,   periodS: 2360591,   flat: 1.0,   tex: "moon",      emissive: false, atmo: null },
  Mars:      { obliq: 25.19,  periodS: 88642.68,  flat: 0.994, tex: "mars",      emissive: false, atmo: [232, 138, 92, 0.34] },
  Phobos:    { obliq: 0.0,    periodS: 27553,     flat: 0.88,  proc: "rock",     base: [138, 128, 120] },
  Deimos:    { obliq: 0.0,    periodS: 109123,    flat: 0.86,  proc: "rock",     base: [148, 140, 130] },
  Ceres:     { obliq: 4.0,    periodS: 32667,     flat: 0.96,  tex: "ceres",     emissive: false, atmo: null },
  Jupiter:   { obliq: 3.13,   periodS: 35730,     flat: 0.935, tex: "jupiter",   emissive: false, atmo: [222, 198, 162, 0.22] },
  Io:        { obliq: 0.05,   periodS: 152853,    flat: 1.0,   proc: "io",       base: [228, 204, 108] },
  Europa:    { obliq: 0.1,    periodS: 306822,    flat: 1.0,   proc: "europa",   base: [212, 204, 188] },
  Ganymede:  { obliq: 0.2,    periodS: 618153,    flat: 1.0,   proc: "icy",      base: [168, 162, 152] },
  Callisto:  { obliq: 0.2,    periodS: 1441931,   flat: 1.0,   proc: "cratered", base: [122, 114, 104] },
  Saturn:    { obliq: 26.73,  periodS: 38052,     flat: 0.902, tex: "saturn",    emissive: false, atmo: [228, 212, 172, 0.24], rings: { inner: 1.24, outer: 2.32, style: "saturn" } },
  Titan:     { obliq: 0.3,    periodS: 1377648,   flat: 1.0,   proc: "titan",    base: [218, 168, 86], atmo: [240, 178, 76, 0.52] },
  Enceladus: { obliq: 0.0,    periodS: 118387,    flat: 1.0,   proc: "enceladus",base: [236, 242, 248], atmo: [176, 214, 245, 0.22] },
  Uranus:    { obliq: 97.77,  periodS: -62064,    flat: 0.977, tex: "uranus",    emissive: false, atmo: [162, 226, 232, 0.35], rings: { inner: 1.55, outer: 1.98, style: "uranus" } },
  Neptune:   { obliq: 28.32,  periodS: 57996,     flat: 0.983, tex: "neptune",   emissive: false, atmo: [94, 148, 245, 0.40] },
};

const TEX_FILES = {
  earth_day:    { url: "./assets/planets/earth_day.jpg",    w: 768, h: 384 },
  earth_night:  { url: "./assets/planets/earth_night.jpg",  w: 768, h: 384 },
  earth_clouds: { url: "./assets/planets/earth_clouds.jpg", w: 512, h: 256 },
  moon:         { url: "./assets/planets/moon.jpg",         w: 512, h: 256 },
  mars:         { url: "./assets/planets/mars.jpg",         w: 512, h: 256 },
  mercury:      { url: "./assets/planets/mercury.jpg",      w: 384, h: 192 },
  venus:        { url: "./assets/planets/venus.jpg",        w: 384, h: 192 },
  jupiter:      { url: "./assets/planets/jupiter.jpg",      w: 512, h: 256 },
  saturn:       { url: "./assets/planets/saturn.jpg",       w: 384, h: 192 },
  uranus:       { url: "./assets/planets/uranus.jpg",       w: 256, h: 128 },
  neptune:      { url: "./assets/planets/neptune.jpg",      w: 256, h: 128 },
  sun:          { url: "./assets/planets/sun.jpg",          w: 384, h: 192 },
  ceres:        { url: "./assets/planets/ceres.jpg",        w: 256, h: 128 },
};

const texStore = new Map();
const texRequested = new Set();
const procStore = new Map();
const spriteCache = new Map();
let texGeneration = 0;
let onReadyCallback = null;

export function setOnPlanetTextureReady(fn) {
  onReadyCallback = fn;
}

function requestTexture(key) {
  if (!key || texStore.has(key) || texRequested.has(key)) return;
  const spec = TEX_FILES[key];
  if (!spec || typeof Image === "undefined" || typeof document === "undefined") return;
  texRequested.add(key);
  const img = new Image();
  img.decoding = "async";
  img.onload = () => {
    try {
      const c = document.createElement("canvas");
      c.width = spec.w;
      c.height = spec.h;
      const g = c.getContext("2d", { willReadFrequently: true });
      g.drawImage(img, 0, 0, spec.w, spec.h);
      const data = g.getImageData(0, 0, spec.w, spec.h).data;
      texStore.set(key, { w: spec.w, h: spec.h, data });
      texGeneration++;
      if (onReadyCallback) onReadyCallback();
    } catch (_) {}
  };
  img.onerror = () => {};
  img.src = spec.url;
}

// Fast deterministic hash noise for procedural moons & instant pre-load fallbacks
function hash3(x, y, z) {
  const n = Math.sin(x * 127.1 + y * 311.7 + z * 74.7) * 43758.5453123;
  return n - Math.floor(n);
}

function fbm(x, y, z) {
  let v = 0, a = 0.5, f = 1.0;
  for (let i = 0; i < 4; i++) {
    const xi = Math.floor(x * f), yi = Math.floor(y * f), zi = Math.floor(z * f);
    const xf = x * f - xi, yf = y * f - yi, zf = z * f - zi;
    const u = xf * xf * (3 - 2 * xf), w = yf * yf * (3 - 2 * yf), q = zf * zf * (3 - 2 * zf);
    const n000 = hash3(xi, yi, zi), n100 = hash3(xi + 1, yi, zi);
    const n010 = hash3(xi, yi + 1, zi), n110 = hash3(xi + 1, yi + 1, zi);
    const n001 = hash3(xi, yi, zi + 1), n101 = hash3(xi + 1, yi, zi + 1);
    const n011 = hash3(xi, yi + 1, zi + 1), n111 = hash3(xi + 1, yi + 1, zi + 1);
    const nx00 = n000 + (n100 - n000) * u, nx10 = n010 + (n110 - n010) * u;
    const nx01 = n001 + (n101 - n001) * u, nx11 = n011 + (n111 - n011) * u;
    const nxy0 = nx00 + (nx10 - nx00) * w, nxy1 = nx01 + (nx11 - nx01) * w;
    v += (nxy0 + (nxy1 - nxy0) * q) * a;
    a *= 0.5; f *= 2.05;
  }
  return v;
}

function getProceduralTex(bodyId) {
  if (procStore.has(bodyId)) return procStore.get(bodyId);
  const spec = BODY_SPECS[bodyId] || { base: [160, 165, 170], proc: "rock" };
  const w = 128, h = 64;
  const data = new Uint8ClampedArray(w * h * 4);
  const base = spec.base || [150, 160, 170];
  const kind = spec.proc || bodyId.toLowerCase();

  for (let py = 0; py < h; py++) {
    const lat = (0.5 - (py + 0.5) / h) * Math.PI;
    const cl = Math.cos(lat), sl = Math.sin(lat);
    for (let px = 0; px < w; px++) {
      const lon = ((px + 0.5) / w - 0.5) * TWO_PI;
      const sx = cl * Math.cos(lon), sy = cl * Math.sin(lon), sz = sl;
      const n1 = fbm(sx * 2.4 + 3.1, sy * 2.4 - 1.7, sz * 2.4 + 0.9);
      const n2 = fbm(sx * 6.5 - 2.2, sy * 6.5 + 4.3, sz * 6.5 - 3.0);
      let r = base[0], g = base[1], b = base[2];

      if (kind === "io") {
        // Volcanic sulfur plains + orange pyroclastic rings + dark calderas
        r = 215 + (n1 - 0.5) * 70;
        g = 192 + (n1 - 0.5) * 78 - Math.max(0, n2 - 0.55) * 140;
        b = 82 + (n1 - 0.5) * 55;
        if (n2 > 0.72) { r *= 0.25; g *= 0.22; b *= 0.2; }
      } else if (kind === "europa") {
        // Smooth water ice crisscrossed with reddish-brown tectonic lineae
        const crack = Math.abs(Math.sin(sx * 11 + sy * 7 + n1 * 5.5) * Math.cos(sz * 13 - sx * 5 + n2 * 4.2));
        const line = crack < 0.08 ? (1 - crack / 0.08) : 0;
        r = 216 + (n1 - 0.5) * 24 - line * 52;
        g = 208 + (n1 - 0.5) * 26 - line * 92;
        b = 192 + (n1 - 0.5) * 28 - line * 105;
      } else if (kind === "titan") {
        // Thick banded golden-orange methane/nitrogen atmospheric haze
        const band = Math.sin(lat * 4.5 + n1 * 0.8) * 10;
        const polar = Math.max(0, Math.abs(sl) - 0.72) * 85;
        r = 218 + band - polar * 0.45;
        g = 166 + band * 0.8 - polar * 0.55;
        b = 84 + band * 0.4 - polar * 0.25;
      } else if (kind === "enceladus") {
        // High-albedo snow ice + blue south polar tiger stripes
        const stripe = lat < -0.95 ? Math.max(0, Math.sin(lon * 4 + n2 * 3) * 0.6) : 0;
        r = 236 + (n1 - 0.5) * 18 - stripe * 65;
        g = 241 + (n1 - 0.5) * 16 - stripe * 28;
        b = 248 + (n1 - 0.5) * 12;
      } else if (kind === "earth") {
        // Instant pre-decode fallback before Blue Marble JPEG finishes loading
        const land = n1 + (n2 - 0.5) * 0.28 > 0.53;
        const ice = Math.abs(sl) > 0.86;
        if (ice) { r = 234; g = 240; b = 246; }
        else if (land) { r = 74 + n2 * 78; g = 104 + n1 * 48; b = 62 + n2 * 24; }
        else { r = 18 + n1 * 18; g = 46 + n1 * 32; b = 96 + n1 * 48; }
      } else {
        // Cratered icy/silicate worlds (Ganymede, Callisto, Phobos, Deimos, fallback)
        const shade = 0.72 + n1 * 0.42 + (n2 - 0.5) * 0.26;
        r = base[0] * shade; g = base[1] * shade; b = base[2] * shade;
      }

      const idx = (py * w + px) * 4;
      data[idx]     = Math.max(0, Math.min(255, r | 0));
      data[idx + 1] = Math.max(0, Math.min(255, g | 0));
      data[idx + 2] = Math.max(0, Math.min(255, b | 0));
      data[idx + 3] = 255;
    }
  }
  const tex = { w, h, data };
  procStore.set(bodyId, tex);
  return tex;
}

// Kick off eager Earth + Moon + Mars + Jupiter + Saturn texture loads immediately on boot
export function preloadCorePlanets() {
  for (const k of ["earth_day", "earth_night", "earth_clouds", "moon", "mars", "jupiter", "saturn", "sun", "mercury", "venus", "uranus", "neptune", "ceres"]) {
    requestTexture(k);
  }
}

function getSprite(bodyId, size) {
  let rec = spriteCache.get(bodyId);
  if (!rec) {
    const canvas = document.createElement("canvas");
    rec = { canvas, ctx: canvas.getContext("2d"), imgData: null, key: "", size: 0 };
    spriteCache.set(bodyId, rec);
  }
  if (rec.size !== size) {
    rec.canvas.width = size;
    rec.canvas.height = size;
    rec.imgData = rec.ctx.createImageData(size, size);
    rec.size = size;
    rec.key = "";
  }
  return rec;
}

// Computes real sidereal spin angle (radians) at simNowS relative to J2000
function computeSpinAngle(bodyId, spec, simNowS) {
  const period = spec.periodS || 86164.09;
  const dt = simNowS - J2000_UNIX_S;
  // Earth GMST at J2000.0 is 280.46061837 deg
  const epochOffset = bodyId === "Earth" ? 280.4606 * DEG : (bodyId.charCodeAt(0) * 0.7);
  return epochOffset + (dt / period) * TWO_PI;
}

function drawTiltedRings(ctx, x, y, rPx, spec, rx, ry, rz, ux, uy, uz, fx, fy, fz, sunX, sunY, sunZ, frontHalf) {
  const ring = spec.rings;
  if (!ring) return;
  const ob = spec.obliq * DEG;
  const co = Math.cos(ob), so = Math.sin(ob);
  // Ring plane basis in world coords: R1 = (1, 0, 0), R2 = (0, cos(ob), sin(ob))
  const r1x = 1, r1y = 0, r1z = 0;
  const r2x = 0, r2y = co, r2z = so;

  // Determine which ring bands to draw
  const bands = ring.style === "saturn"
    ? [
        { r0: 1.24, r1: 1.48, col: "rgba(170,156,128,0.22)" }, // C Ring (crepe)
        { r0: 1.49, r1: 1.94, col: "rgba(226,210,174,0.72)" }, // B Ring (bright dense)
        // 1.94..2.02 = Cassini Division gap!
        { r0: 2.02, r1: 2.24, col: "rgba(202,188,158,0.52)" }, // A Ring
        { r0: 2.26, r1: 2.31, col: "rgba(186,174,148,0.34)" }, // Outer A / F edge
      ]
    : [
        { r0: 1.56, r1: 1.66, col: "rgba(154,204,214,0.18)" },
        { r0: 1.84, r1: 1.96, col: "rgba(172,222,230,0.26)" },
      ];

  const steps = 64;
  ctx.save();
  for (const band of bands) {
    const rMid = (band.r0 + band.r1) * 0.5;
    const widthPx = Math.max(1.0, (band.r1 - band.r0) * rPx);
    ctx.strokeStyle = band.col;
    ctx.lineWidth = widthPx;
    ctx.beginPath();
    let drawing = false;
    for (let i = 0; i <= steps; i++) {
      const a = (i / steps) * TWO_PI;
      const ca = Math.cos(a), sa = Math.sin(a);
      const wx = (ca * r1x + sa * r2x) * rMid;
      const wy = (ca * r1y + sa * r2y) * rMid;
      const wz = (ca * r1z + sa * r2z) * rMid;
      // Depth along camera forward: > 0 is behind planet center, <= 0 is in front
      const depth = wx * fx + wy * fy + wz * fz;
      const want = frontHalf ? (depth <= 0.02) : (depth >= -0.02);
      const sx = x + (wx * rx + wy * ry + wz * rz) * rPx;
      const sy = y - (wx * ux + wy * uy + wz * uz) * rPx;
      if (want) {
        if (!drawing) { ctx.moveTo(sx, sy); drawing = true; }
        else ctx.lineTo(sx, sy);
      } else {
        drawing = false;
      }
    }
    ctx.stroke();
  }

  // Subtle planet shadow cast across the anti-solar back arc of Saturn's rings
  if (!frontHalf && ring.style === "saturn") {
    ctx.strokeStyle = "rgba(4,6,10,0.72)";
    ctx.lineWidth = Math.max(2, (ring.outer - ring.inner) * rPx * 0.92);
    const rMid = (ring.inner + ring.outer) * 0.5;
    ctx.beginPath();
    let drawing = false;
    for (let i = 0; i <= steps; i++) {
      const a = (i / steps) * TWO_PI;
      const ca = Math.cos(a), sa = Math.sin(a);
      const wx = (ca * r1x + sa * r2x) * rMid;
      const wy = (ca * r1y + sa * r2y) * rMid;
      const wz = (ca * r1z + sa * r2z) * rMid;
      const depth = wx * fx + wy * fy + wz * fz;
      const sunDot = wx * sunX + wy * sunY + wz * sunZ;
      // Anti-solar cylinder intersection: point behind planet wrt Sun AND perpendicular distance < 1.0
      const px = wx - sunDot * sunX, py = wy - sunDot * sunY, pz = wz - sunDot * sunZ;
      const perp2 = px * px + py * py + pz * pz;
      const inShadow = depth >= -0.02 && sunDot < 0 && perp2 < 1.02;
      const sx = x + (wx * rx + wy * ry + wz * rz) * rPx;
      const sy = y - (wx * ux + wy * uy + wz * uz) * rPx;
      if (inShadow) {
        if (!drawing) { ctx.moveTo(sx, sy); drawing = true; }
        else ctx.lineTo(sx, sy);
      } else {
        drawing = false;
      }
    }
    ctx.stroke();
  }
  ctx.restore();
}

export function drawPlanet3D(ctx, x, y, rPx, bodyId, pal, camBasis, sunDir, simNowS, weather) {
  const spec = BODY_SPECS[bodyId] || { obliq: 0, periodS: 86400, flat: 1.0, base: [160, 165, 170] };
  if (spec.tex) requestTexture(spec.tex);
  if (spec.nightTex) requestTexture(spec.nightTex);
  if (spec.cloudTex) requestTexture(spec.cloudTex);

  const { rx, ry, rz, ux, uy, uz, fx, fy, fz } = camBasis;
  const sunX = sunDir[0], sunY = sunDir[1], sunZ = sunDir[2];

  // Sun coronal glow behind solar disk
  if (bodyId === "Sun") {
    const stormBoost = weather?.stormActive ? 1.22 : 1.0;
    const g = ctx.createRadialGradient(x, y, rPx * 0.4, x, y, rPx * 3.1 * stormBoost);
    g.addColorStop(0, "rgba(255,248,220,0.92)");
    g.addColorStop(0.28, "rgba(255,212,132,0.52)");
    g.addColorStop(0.62, "rgba(242,158,76,0.16)");
    g.addColorStop(1, "rgba(242,158,76,0)");
    ctx.fillStyle = g;
    ctx.beginPath();
    ctx.arc(x, y, rPx * 3.1 * stormBoost, 0, TWO_PI);
    ctx.fill();
  }

  // Far-side rings drawn BEFORE the planet sphere
  if (spec.rings && rPx >= 5) {
    drawTiltedRings(ctx, x, y, rPx, spec, rx, ry, rz, ux, uy, uz, fx, fy, fz, sunX, sunY, sunZ, false);
  }

  // Tiny distant bodies (< 6.5 px): crisp lit dot with directional terminator gradient
  if (rPx < 6.5 || typeof document === "undefined") {
    const sunScrX = sunX * rx + sunY * ry + sunZ * rz;
    const sunScrY = -(sunX * ux + sunY * uy + sunZ * uz);
    const gx = x + sunScrX * rPx * 0.45;
    const gy = y + sunScrY * rPx * 0.45;
    const c = spec.base || (bodyId === "Earth" ? [98, 152, 208] : bodyId === "Mars" ? [204, 114, 78] : bodyId === "Jupiter" ? [206, 178, 140] : bodyId === "Saturn" ? [216, 200, 158] : bodyId === "Venus" ? [226, 204, 154] : bodyId === "Neptune" ? [92, 134, 214] : bodyId === "Uranus" ? [154, 208, 216] : bodyId === "Sun" ? [255, 240, 196] : [170, 174, 178]);
    const grad = ctx.createRadialGradient(gx, gy, Math.max(0.5, rPx * 0.1), x, y, rPx);
    grad.addColorStop(0, `rgb(${c[0]},${c[1]},${c[2]})`);
    grad.addColorStop(1, bodyId === "Sun" ? "#f0b458" : "#12161c");
    ctx.fillStyle = grad;
    ctx.beginPath();
    ctx.arc(x, y, rPx, 0, TWO_PI);
    ctx.fill();
    if (spec.rings && rPx >= 5) {
      drawTiltedRings(ctx, x, y, rPx, spec, rx, ry, rz, ux, uy, uz, fx, fy, fz, sunX, sunY, sunZ, true);
    }
    return;
  }

  // Atmospheric outer limb halo behind sphere (subtle Rayleigh scattering glow)
  if (spec.atmo && !spec.emissive) {
    const [ar, ag, ab, aa] = spec.atmo;
    const haloR = rPx * (bodyId === "Earth" || bodyId === "Titan" ? 1.11 : 1.07);
    const hg = ctx.createRadialGradient(x, y, rPx * 0.88, x, y, haloR);
    hg.addColorStop(0, `rgba(${ar},${ag},${ab},${(aa * 0.55).toFixed(2)})`);
    hg.addColorStop(0.55, `rgba(${ar},${ag},${ab},${(aa * 0.22).toFixed(2)})`);
    hg.addColorStop(1, `rgba(${ar},${ag},${ab},0)`);
    ctx.fillStyle = hg;
    ctx.beginPath();
    ctx.arc(x, y, haloR, 0, TWO_PI);
    ctx.fill();
  }

  // True 3D ray-cast textured sphere into cached offscreen sprite
  const spriteSize = Math.max(24, Math.min(280, Math.ceil(rPx * 2.02)));
  const rec = getSprite(bodyId, spriteSize);
  const spin = computeSpinAngle(bodyId, spec, simNowS);
  const isPaper = pal.bg === "#f6f4ee";

  // Quantize cache key tightly enough for silky 60fps spin/orbit while avoiding useless re-rasters when static
  const q = v => Math.round(v * 140);
  const cacheKey = `${spriteSize}|${texGeneration}|${isPaper ? 1 : 0}|${q(fx)}:${q(fy)}:${q(fz)}|${q(rx)}:${q(ry)}|${q(sunX)}:${q(sunY)}:${q(sunZ)}|${Math.round(spin * 90)}`;

  if (rec.key !== cacheKey) {
    rec.key = cacheKey;
    const dayTex = (spec.tex && texStore.get(spec.tex)) || getProceduralTex(bodyId);
    const nightTex = spec.nightTex ? texStore.get(spec.nightTex) : null;
    const cloudTex = spec.cloudTex ? texStore.get(spec.cloudTex) : null;

    const dw = dayTex.w, dh = dayTex.h, dd = dayTex.data;
    const nw = nightTex ? nightTex.w : 0, nh = nightTex ? nightTex.h : 0, nd = nightTex ? nightTex.data : null;
    const cw = cloudTex ? cloudTex.w : 0, ch = cloudTex ? cloudTex.h : 0, cd = cloudTex ? cloudTex.data : null;

    const ob = spec.obliq * DEG;
    const co = Math.cos(ob), so = Math.sin(ob);
    const invFlat = 1.0 / (spec.flat || 1.0);
    const atmo = spec.atmo;
    const isEmissive = Boolean(spec.emissive);
    const oceanSpec = Boolean(spec.oceanSpec);
    const cloudSpin = spin * 1.06 + 0.4;

    // Half-vector between view direction (-fwd) and Sun direction for ocean specular glint
    let hvx = sunX - fx, hvy = sunY - fy, hvz = sunZ - fz;
    const hvl = Math.hypot(hvx, hvy, hvz) || 1;
    hvx /= hvl; hvy /= hvl; hvz /= hvl;

    const out = rec.imgData.data;
    const half = (spriteSize - 1) * 0.5;
    const rad = spriteSize * 0.485;
    const invRad = 1.0 / rad;
    const invTwoPi = 1.0 / TWO_PI;
    const invPi = 1.0 / Math.PI;
    // Ambient floor keeps dark side subtly visible against void/paper while letting night lights pop
    const nightFloor = isPaper ? 0.14 : 0.065;

    for (let py = 0; py < spriteSize; py++) {
      const ny = (half - py) * invRad;
      const nyFlat = ny * invFlat;
      const ny2 = nyFlat * nyFlat;
      const rowOff = py * spriteSize * 4;
      for (let px = 0; px < spriteSize; px++) {
        const nx = (px - half) * invRad;
        const r2 = nx * nx + ny2;
        const idx = rowOff + px * 4;
        if (r2 > 1.0) {
          out[idx + 3] = 0;
          continue;
        }
        const nz = Math.sqrt(1.0 - r2);
        // Anti-aliased soft edge over outer ~1.4px
        const edgeAlpha = r2 > 0.94 ? Math.max(0, Math.min(1, (1.0 - r2) / 0.06)) : 1.0;

        // World-space unit surface normal (camera looks along +fwd, so front face points -fwd)
        const wx = nx * rx + ny * ux - nz * fx;
        const wy = nx * ry + ny * uy - nz * fy;
        const wz = nx * rz + ny * uz - nz * fz;

        // Rotate into planet body-fixed frame (-obliquity around world X)
        const bx = wx;
        const by = wy * co + wz * so;
        const bz = -wy * so + wz * co;

        const lat = Math.asin(bz < -1 ? -1 : (bz > 1 ? 1 : bz));
        let u = (Math.atan2(by, bx) - spin) * invTwoPi;
        u = u - Math.floor(u);
        const v = 0.5 - lat * invPi;

        const tx = ((u * dw) | 0) % dw;
        const ty = Math.max(0, Math.min(dh - 1, (v * dh) | 0));
        const ti = (ty * dw + tx) * 4;
        let cr = dd[ti], cg = dd[ti + 1], cb = dd[ti + 2];

        if (isEmissive) {
          // Solar limb darkening: center bright white-gold, limb rich orange-amber
          const limb = 0.55 + 0.45 * Math.pow(nz, 0.55);
          out[idx]     = Math.min(255, (cr * limb * 1.12) | 0);
          out[idx + 1] = Math.min(255, (cg * limb * 1.04) | 0);
          out[idx + 2] = Math.min(255, (cb * limb * 0.95) | 0);
          out[idx + 3] = (edgeAlpha * 255) | 0;
          continue;
        }

        // Exact 3D solar illumination
        const ndotl = wx * sunX + wy * sunY + wz * sunZ;
        // Smooth twilight transition across solar terminator
        const tRaw = (ndotl + 0.12) / 0.24;
        const dayMask = tRaw <= 0 ? 0 : (tRaw >= 1 ? 1 : tRaw * tRaw * (3 - 2 * tRaw));
        const diffuse = nightFloor + (1.0 - nightFloor) * Math.max(0, ndotl);

        // Earth drifting clouds
        let cloudCov = 0;
        if (cd) {
          let cu = (Math.atan2(by, bx) - cloudSpin) * invTwoPi;
          cu = cu - Math.floor(cu);
          const ctxX = ((cu * cw) | 0) % cw;
          const ctyY = Math.max(0, Math.min(ch - 1, (v * ch) | 0));
          cloudCov = cd[(ctyY * cw + ctxX) * 4] / 255.0;
          const cAlpha = cloudCov * 0.52;
          cr = cr + (248 - cr) * cAlpha;
          cg = cg + (250 - cg) * cAlpha;
          cb = cb + (255 - cb) * cAlpha;
        }

        // Apply solar illumination
        let fr = cr * diffuse;
        let fg = cg * diffuse;
        let fb = cb * diffuse;

        // Earth ocean specular sun-glint (masked to ocean pixels where blue dominates red and clouds are thin)
        if (oceanSpec && ndotl > 0.05 && cb > cr + 16 && cloudCov < 0.45) {
          const ndoth = wx * hvx + wy * hvy + wz * hvz;
          if (ndoth > 0.65) {
            const specPow = Math.pow(ndoth, 28) * 105 * (1.0 - cloudCov * 1.4);
            fr += specPow;
            fg += specPow * 0.96;
            fb += specPow * 0.88;
          }
        }

        // Earth warm twilight scattering band right along sunrise/sunset terminator
        if (oceanSpec && ndotl > -0.15 && ndotl < 0.15) {
          const tw = 1.0 - Math.abs(ndotl) / 0.15;
          const tw2 = tw * tw * 26;
          fr += tw2 * 1.2;
          fg += tw2 * 0.52;
          fb += tw2 * 0.18;
        }

        // Earth NASA Black Marble city lights on the night hemisphere!
        if (nd && dayMask < 0.95) {
          const ntx = ((u * nw) | 0) % nw;
          const nty = Math.max(0, Math.min(nh - 1, (v * nh) | 0));
          const nti = (nty * nw + ntx) * 4;
          const nightW = (1.0 - dayMask) * (1.0 - cloudCov * 0.35) * 1.45;
          fr += nd[nti] * nightW;
          fg += nd[nti + 1] * nightW * 0.92;
          fb += nd[nti + 2] * nightW * 0.72;
        }

        // Atmospheric Fresnel limb scattering (stronger on sunlit edge!)
        if (atmo) {
          const fres = Math.pow(1.0 - nz, 2.7) * atmo[3] * (0.28 + 0.85 * dayMask);
          fr += (atmo[0] - fr) * fres;
          fg += (atmo[1] - fg) * fres;
          fb += (atmo[2] - fb) * fres;
        }

        out[idx]     = fr > 255 ? 255 : (fr < 0 ? 0 : fr | 0);
        out[idx + 1] = fg > 255 ? 255 : (fg < 0 ? 0 : fg | 0);
        out[idx + 2] = fb > 255 ? 255 : (fb < 0 ? 0 : fb | 0);
        out[idx + 3] = (edgeAlpha * 255) | 0;
      }
    }
    rec.ctx.putImageData(rec.imgData, 0, 0);
  }

  ctx.drawImage(rec.canvas, x - rPx, y - rPx, rPx * 2, rPx * 2);

  // Subtle aerospace contour hairline on Paper theme
  if (isPaper && rPx >= 10) {
    ctx.save();
    ctx.strokeStyle = "rgba(20,22,24,0.35)";
    ctx.lineWidth = 0.85;
    ctx.beginPath();
    ctx.arc(x, y, rPx, 0, TWO_PI);
    ctx.stroke();
    ctx.restore();
  }

  // Near-side rings drawn IN FRONT of the planet sphere
  if (spec.rings && rPx >= 5) {
    drawTiltedRings(ctx, x, y, rPx, spec, rx, ry, rz, ux, uy, uz, fx, fy, fz, sunX, sunY, sunZ, true);
  }
}
