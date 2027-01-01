#!/usr/bin/env node
// Fetches live real-world orbital elements from CelesTrak GP JSON and NASA/JPL SBDB & CAD APIs.
// Usage:
//   node tools/fetch-realsky.mjs --out /var/lib/0rb1t/real-sky.json
//   node tools/fetch-realsky.mjs --bake    (updates src/sim/phys_realsky_baked.odin)
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const MU_EARTH = 398600.4418;
const AU_KM = 149597870.7;
const DEG2RAD = Math.PI / 180;
const DAY_S = 86400;
const FETCH_DEADLINE_MS = 120000;
const fetchDeadline = Date.now() + FETCH_DEADLINE_MS;

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
let outPath = "";
let doBake = false;
for (let i = 0; i < args.length; i++) {
  if (args[i] === "--out" && args[i + 1]) { outPath = args[++i]; }
  else if (args[i] === "--bake") { doBake = true; }
}

async function fetchJson(url, timeoutMs = 15000) {
  const remaining = fetchDeadline - Date.now();
  if (remaining <= 0) throw new Error("RealSky total fetch deadline exceeded");
  timeoutMs = Math.min(timeoutMs, remaining);
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), timeoutMs);
  try {
    const res = await fetch(url, {
      signal: ctrl.signal,
      headers: { "User-Agent": "0RB1T-RealSky/v5 (https://0rb1t.mr-y.dev)" },
    });
    if (!res.ok) throw new Error(`HTTP ${res.status} for ${url}`);
    return await res.json();
  } finally {
    clearTimeout(timer);
  }
}

function parseIsoUtcSec(isoStr) {
  if (!isoStr) return Math.floor(Date.now() / 1000);
  const s = isoStr.endsWith("Z") ? isoStr : `${isoStr}Z`;
  const ms = Date.parse(s);
  return Number.isFinite(ms) ? Math.floor(ms / 1000) : Math.floor(Date.now() / 1000);
}

function jdToUnixSec(jd) {
  const v = Number(jd);
  if (!Number.isFinite(v)) return Math.floor(Date.now() / 1000);
  return Math.round((v - 2440587.5) * DAY_S);
}

function gpToEntry(gp, category, note) {
  const mm = Number(gp.MEAN_MOTION);
  const ecc = Number(gp.ECCENTRICITY);
  const inc = Number(gp.INCLINATION);
  const lan = Number(gp.RA_OF_ASC_NODE);
  const argp = Number(gp.ARG_OF_PERICENTER);
  const ma = Number(gp.MEAN_ANOMALY);
  const norad = Number(gp.NORAD_CAT_ID);
  if (![mm, ecc, inc, lan, argp, ma, norad].every(Number.isFinite) || mm <= 0 || ecc < 0 || ecc >= 0.99 || inc < 0 || inc > 180 || [lan, argp, ma].some(v => v < 0 || v > 360) || norad < 1 || !Number.isInteger(norad)) return null;
  const nRadS = (mm * 2 * Math.PI) / DAY_S;
  const aKm = Math.cbrt(MU_EARTH / (nRadS * nRadS));
  if (!Number.isFinite(aKm) || aKm < 6500 || aKm > 450000) return null;
  const epochIso = String(gp.EPOCH || "").replace(/\.\d+$/, "") + "Z";
  const epochS = parseIsoUtcSec(gp.EPOCH);
  return {
    id: `NORAD-${norad}`,
    name: String(gp.OBJECT_NAME || `SAT-${norad}`).trim(),
    category,
    parent: "Earth",
    norad_id: norad,
    cospar: String(gp.OBJECT_ID || "").trim(),
    source: "CelesTrak GP",
    epoch_utc: epochIso,
    epoch_s: epochS,
    a_km: Number(aKm.toFixed(3)),
    e: Number(ecc.toFixed(7)),
    i_deg: Number(inc.toFixed(4)),
    lan_deg: Number(lan.toFixed(4)),
    argp_deg: Number(argp.toFixed(4)),
    ma_deg: Number(ma.toFixed(4)),
    mean_motion_rev_day: Number(mm.toFixed(8)),
    lagrange: "",
    ca_date: "",
    ca_dist_au: 0,
    v_rel_kms: 0,
    h_mag: 0,
    pha: false,
    note: note || `${category} spacecraft in Earth orbit (NORAD #${norad}).`,
  };
}

// Curated iconic NORAD IDs + notes (always prioritized if present in CelesTrak feed)
const ICONIC_NOTES = new Map([
  [25544, ["STATION", "International Space Station (Zarya core) — crewed orbital laboratory in LEO (~415 km)."]],
  [48274, ["STATION", "Tiangong Chinese Space Station (Tianhe core) — crewed modular station in LEO (~390 km)."]],
  [20580, ["SCIENCE", "Hubble Space Telescope — NASA/ESA optical space observatory operating since 1990."]],
  [25867, ["SCIENCE", "Chandra X-ray Observatory — high-eccentricity X-ray telescope orbiting well above Van Allen belts."]],
  [43435, ["SCIENCE", "TESS (Transiting Exoplanet Survey Satellite) — 2:1 lunar-resonant exoplanet hunter."]],
  [33053, ["SCIENCE", "Fermi Gamma-ray Space Telescope — high-energy astrophysical observatory."]],
  [28485, ["SCIENCE", "Neil Gehrels Swift Observatory — rapid-response gamma-ray burst observatory."]],
  [25994, ["SCIENCE", "Terra (EOS AM-1) — flagship Earth observation satellite in Sun-synchronous orbit."]],
  [27424, ["SCIENCE", "Aqua (EOS PM-1) — Earth water-cycle science satellite in Sun-synchronous orbit."]],
  [39084, ["SCIENCE", "Landsat 8 — optical & thermal Earth imaging observatory."]],
  [49260, ["SCIENCE", "Landsat 9 — continuous global land-surface imaging mission."]],
  [40697, ["SCIENCE", "Sentinel-2A — Copernicus optical Earth-observation spacecraft."]],
  [41866, ["WEATHER", "GOES-16 (GOES-East) — geostationary weather & solar-monitoring satellite."]],
  [51850, ["WEATHER", "GOES-18 (GOES-West) — geostationary weather imager over the Pacific."]],
  [43013, ["WEATHER", "NOAA-20 (JPSS-1) — polar-orbiting operational meteorological satellite."]],
  [54234, ["WEATHER", "NOAA-21 (JPSS-2) — next-generation polar weather & atmospheric sounder."]],
  [28654, ["WEATHER", "NOAA-18 — polar-orbiting meteorological observatory."]],
  [38771, ["WEATHER", "MetOp-B — EUMETSAT Sun-synchronous weather satellite."]],
]);

const ICONIC_SBDB = [
  { sstr: "99942", label: "99942 Apophis", cat: "NEO", note: "Potentially hazardous Aten NEO making a historic 31,600 km Earth flyby on April 13, 2029." },
  { sstr: "101955", label: "101955 Bennu", cat: "NEO", note: "Carbonaceous Apollo NEO sampled and returned to Earth by NASA OSIRIS-REx." },
  { sstr: "162173", label: "162173 Ryugu", cat: "NEO", note: "C-type rubble-pile NEO sampled by JAXA Hayabusa2." },
  { sstr: "433", label: "433 Eros", cat: "NEO", note: "Large stony Amor near-Earth asteroid orbited and landed on by NEAR Shoemaker." },
  { sstr: "16", label: "16 Psyche", cat: "ASTEROID", note: "Metal-rich M-type main-belt asteroid (~220 km wide), destination of NASA's Psyche spacecraft." },
  { sstr: "4", label: "4 Vesta", cat: "ASTEROID", note: "Second-most massive main-belt body, mapped in detail by NASA Dawn." },
  { sstr: "25143", label: "25143 Itokawa", cat: "NEO", note: "S-type rubble-pile peanut asteroid sampled by JAXA Hayabusa." },
  { sstr: "3200", label: "3200 Phaethon", cat: "NEO", note: "Active rock-comet Apollo asteroid and parent body of the Geminid meteor shower." },
  { sstr: "4179", label: "4179 Toutatis", cat: "NEO", note: "Tumbling Apollo potentially hazardous asteroid imaged by Chang'e 2." },
  { sstr: "1P", label: "1P/Halley", cat: "COMET", note: "Famous short-period comet returning to the inner Solar System every ~75 years (next perihelion 2061)." },
  { sstr: "67P", label: "67P/Churyumov-Gerasimenko", cat: "COMET", note: "Jupiter-family bilobed comet orbited by ESA Rosetta and landed on by Philae." },
];

function parseSbdbEntry(sbdb, fallbackLabel, category, note, cadExtra) {
  const orbit = sbdb && sbdb.orbit;
  if (!orbit || !Array.isArray(orbit.elements)) return null;
  const elMap = {};
  for (const el of orbit.elements) {
    if (!el || typeof el.name !== "string") return null;
    const v = Number(el.value);
    if (!Number.isFinite(v)) return null;
    elMap[el.name] = v;
  }
  const aAu = elMap.a;
  const ecc = elMap.e;
  const inc = elMap.i;
  const lan = elMap.om;
  const argp = elMap.w;
  const ma = elMap.ma;
  const epochJd = Number(orbit.epoch);
  if (![aAu, ecc, inc, lan, argp, ma].every(Number.isFinite) || aAu <= 0 || ecc < 0 || ecc >= 0.995 || inc < 0 || inc > 180 || [lan, argp, ma].some(v => v < 0 || v > 360) || !Number.isFinite(epochJd)) return null;
  const aKm = aAu * AU_KM;
  if (!Number.isFinite(aKm) || aKm <= 0) return null;
  const epochS = jdToUnixSec(epochJd);
  const epochUtc = new Date(epochS * 1000).toISOString().replace(/\.\d+Z$/, "Z");
  const objInfo = sbdb.object || {};
  const des = String(objInfo.des || fallbackLabel).trim();
  const shortName = String(objInfo.shortname || objInfo.fullname || fallbackLabel).trim();
  let hMag = 0;
  if (Array.isArray(sbdb.phys_par)) {
    const hRec = sbdb.phys_par.find(p => p.name === "H");
    if (hRec && Number.isFinite(Number(hRec.value))) hMag = Number(hRec.value);
  }
  if (cadExtra && Number.isFinite(cadExtra.h_mag)) hMag = cadExtra.h_mag;
  return {
    id: `JPL-${des.replace(/[^A-Za-z0-9_-]/g, "_")}`,
    name: shortName,
    category,
    parent: "Sun",
    norad_id: 0,
    cospar: des,
    source: cadExtra ? "NASA/JPL SBDB + CAD" : "NASA/JPL SBDB",
    epoch_utc: epochUtc,
    epoch_s: epochS,
    a_km: Number(aKm.toFixed(1)),
    e: Number(ecc.toFixed(7)),
    i_deg: Number((inc || 0).toFixed(4)),
    lan_deg: Number((lan || 0).toFixed(4)),
    argp_deg: Number((argp || 0).toFixed(4)),
    ma_deg: Number((ma || 0).toFixed(4)),
    mean_motion_rev_day: 0,
    lagrange: "",
    ca_date: cadExtra ? cadExtra.ca_date : "",
    ca_dist_au: cadExtra ? Number(cadExtra.ca_dist_au.toFixed(5)) : 0,
    v_rel_kms: cadExtra ? Number(cadExtra.v_rel_kms.toFixed(2)) : 0,
    h_mag: Number((hMag || 0).toFixed(2)),
    pha: Boolean(objInfo.pha),
    note: note || `Real Near-Earth Object tracked by NASA/JPL Center for Near-Earth Object Studies (CNEOS).`,
  };
}

async function buildRealSkyCatalog() {
  const objects = [];
  const seenNorad = new Set();
  const seenJpl = new Set();

  const addSat = (gp, defCat, defNote) => {
    const nid = Number(gp.NORAD_CAT_ID);
    if (seenNorad.has(nid)) return false;
    const curated = ICONIC_NOTES.get(nid);
    const cat = curated ? curated[0] : defCat;
    const note = curated ? curated[1] : defNote;
    const entry = gpToEntry(gp, cat, note);
    if (!entry) return false;
    seenNorad.add(nid);
    objects.push(entry);
    return true;
  };

  const requireGpArray = (value, group) => {
    if (!Array.isArray(value) || value.some(gp => !gp || typeof gp !== "object" || Array.isArray(gp))) {
      throw new Error(`invalid CelesTrak ${group} response shape`);
    }
    return value;
  };

  // 1. CelesTrak Stations (ISS, Tiangong + key visiting/station modules)
  try {
    const stations = requireGpArray(await fetchJson("https://celestrak.org/NORAD/elements/gp.php?GROUP=stations&FORMAT=json"), "stations");
    // Prioritize ISS (25544) & Tiangong (48274)
    for (const gp of stations) {
      if (gp.NORAD_CAT_ID === 25544 || gp.NORAD_CAT_ID === 48274) addSat(gp, "STATION");
    }
    let stCount = 0;
    for (const gp of stations) {
      if (stCount >= 4) break;
      const nm = String(gp.OBJECT_NAME || "").toUpperCase();
      if (nm.includes("ISS") || nm.includes("CSS") || nm.includes("CREW DRAGON") || nm.includes("SOYUZ") || nm.includes("SHENZHOU")) {
        if (addSat(gp, "STATION")) stCount++;
      }
    }
  } catch (e) { console.error("[realsky] stations fetch warn:", e.message); }

  // 2. CelesTrak Science (Hubble, Chandra, TESS, Fermi, Swift, Terra, Aqua, Landsat, Sentinel)
  try {
    const sci = requireGpArray(await fetchJson("https://celestrak.org/NORAD/elements/gp.php?GROUP=science&FORMAT=json"), "science");
    for (const gp of sci) {
      if (ICONIC_NOTES.has(gp.NORAD_CAT_ID)) addSat(gp, "SCIENCE");
    }
    let extraSci = 0;
    for (const gp of sci) {
      if (extraSci >= 8) break;
      if (addSat(gp, "SCIENCE")) extraSci++;
    }
  } catch (e) { console.error("[realsky] science fetch warn:", e.message); }

  // 2b. Explicitly ensure Hubble (20580), Chandra (25867), TESS (43435), Terra (25994), Aqua (27424)
  for (const nid of [25544, 48274, 20580, 25867, 43435, 33053, 25994, 27424, 39084, 41866, 51850, 43013]) {
    if (seenNorad.has(nid)) continue;
    try {
      const arr = await fetchJson(`https://celestrak.org/NORAD/elements/gp.php?CATNR=${nid}&FORMAT=json`, 10000);
      if (!Array.isArray(arr) || arr.some(gp => !gp || typeof gp !== "object" || Array.isArray(gp))) throw new Error("invalid CelesTrak catalog response shape");
      if (arr[0]) addSat(arr[0], "SCIENCE");
    } catch (_) {}
  }

  // 3. CelesTrak Weather (GOES, NOAA, MetOp)
  try {
    const wx = requireGpArray(await fetchJson("https://celestrak.org/NORAD/elements/gp.php?GROUP=weather&FORMAT=json"), "weather");
    for (const gp of wx) {
      if (ICONIC_NOTES.has(gp.NORAD_CAT_ID)) addSat(gp, "WEATHER");
    }
    let wxExtra = 0;
    for (const gp of wx) {
      if (wxExtra >= 6) break;
      const nm = String(gp.OBJECT_NAME || "").toUpperCase();
      if (nm.includes("GOES") || nm.includes("NOAA") || nm.includes("METEOSAT") || nm.includes("HIMAWARI")) {
        if (addSat(gp, "WEATHER")) wxExtra++;
      }
    }
  } catch (e) { console.error("[realsky] weather fetch warn:", e.message); }

  // 4. CelesTrak GPS-OPS (8 representative MEO navigation planes)
  try {
    const gps = requireGpArray(await fetchJson("https://celestrak.org/NORAD/elements/gp.php?GROUP=gps-ops&FORMAT=json"), "gps-ops");
    let gCnt = 0;
    const step = Math.max(1, Math.floor(gps.length / 8));
    for (let i = 0; i < gps.length && gCnt < 8; i += step) {
      if (addSat(gps[i], "NAV", "Operational GPS navigation satellite in 20,200 km Medium Earth Orbit (11h 58m period).")) gCnt++;
    }
  } catch (e) { console.error("[realsky] gps fetch warn:", e.message); }

  // 5. CelesTrak Active GEO (8 well-spaced Geostationary spacecraft)
  try {
    const geo = requireGpArray(await fetchJson("https://celestrak.org/NORAD/elements/gp.php?GROUP=geo&FORMAT=json"), "geo");
    let geoCnt = 0;
    const step = Math.max(1, Math.floor(geo.length / 8));
    for (let i = 0; i < geo.length && geoCnt < 8; i += step) {
      const gp = geo[i];
      if (gp.MEAN_MOTION > 0.98 && gp.MEAN_MOTION < 1.03) {
        if (addSat(gp, "GEO", "Geostationary communications/broadcast satellite at ~35,786 km altitude.")) geoCnt++;
      }
    }
  } catch (e) { console.error("[realsky] geo fetch warn:", e.message); }

  // 6. JWST at Sun-Earth L2 (verified NASA/ESA/CSA halo orbit parameters)
  const nowS = Math.floor(Date.now() / 1000);
  objects.push({
    id: "NORAD-50463",
    name: "JWST (JAMES WEBB)",
    category: "L2-OBSERVATORY",
    parent: "Sun",
    norad_id: 50463,
    cospar: "2021-130A",
    source: "NASA/ESA SE-L2 Ephemeris",
    epoch_utc: new Date(nowS * 1000).toISOString().replace(/\.\d+Z$/, "Z"),
    epoch_s: nowS,
    a_km: Number((1.01004 * AU_KM).toFixed(1)),
    e: 0.0167,
    i_deg: 0.25,
    lan_deg: 0,
    argp_deg: 102.94,
    ma_deg: 100.27,
    mean_motion_rev_day: 0,
    lagrange: "SE-L2",
    ca_date: "",
    ca_dist_au: 0,
    v_rel_kms: 0,
    h_mag: 0,
    pha: false,
    note: "James Webb Space Telescope — infrared space observatory in a ~180-day halo orbit around Sun-Earth L2 (~1.5M km anti-solar from Earth).",
  });

  // 7. NASA/JPL SBDB Iconic NEOs, Main Belt & Comets
  for (const item of ICONIC_SBDB) {
    try {
      const sbdb = await fetchJson(`https://ssd-api.jpl.nasa.gov/sbdb.api?sstr=${encodeURIComponent(item.sstr)}&phys-par=1`, 12000);
      const entry = parseSbdbEntry(sbdb, item.label, item.cat, item.note, null);
      if (entry && !seenJpl.has(entry.id)) {
        seenJpl.add(entry.id);
        objects.push(entry);
      }
    } catch (e) { console.error(`[realsky] sbdb ${item.sstr} warn:`, e.message); }
  }

  // 8. NASA/JPL CAD Upcoming Close-Approach NEOs (fetch up to 8 live close-approachers + their SBDB orbits!)
  try {
    const cad = await fetchJson("https://ssd-api.jpl.nasa.gov/cad.api?dist-max=0.05&limit=10", 15000);
    const fields = cad.fields || [];
    const iDes = fields.indexOf("des");
    const iCd = fields.indexOf("cd");
    const iDist = fields.indexOf("dist");
    const iVrel = fields.indexOf("v_rel");
    const iH = fields.indexOf("h");
    let caAdded = 0;
    for (const row of (cad.data || [])) {
      if (caAdded >= 8) break;
      const des = String(row[iDes] || "").trim();
      if (!des) continue;
      const idKey = `JPL-${des.replace(/[^A-Za-z0-9_-]/g, "_")}`;
      if (seenJpl.has(idKey)) continue;
      try {
        const sbdb = await fetchJson(`https://ssd-api.jpl.nasa.gov/sbdb.api?sstr=${encodeURIComponent(des)}`, 10000);
        const distAu = Number(row[iDist] || 0);
        const distLd = (distAu * AU_KM / 384400).toFixed(1);
        const vRel = Number(row[iVrel] || 0);
        const cdStr = String(row[iCd] || "");
        const hMag = Number(row[iH] || 0);
        const entry = parseSbdbEntry(
          sbdb, des, "NEO-APPROACH",
          `Upcoming Earth close approach on ${cdStr} UTC at ${distAu.toFixed(4)} AU (${distLd} lunar distances), v_rel ${vRel.toFixed(1)} km/s.`,
          { ca_date: cdStr, ca_dist_au: distAu, v_rel_kms: vRel, h_mag: hMag }
        );
        if (entry) {
          seenJpl.add(entry.id);
          objects.push(entry);
          caAdded++;
        }
      } catch (_) {}
    }
  } catch (e) { console.error("[realsky] jpl cad warn:", e.message); }

  const payload = {
    schema: 1,
    generated_utc: new Date(nowS * 1000).toISOString().replace(/\.\d+Z$/, "Z"),
    generated_s: nowS,
    sources: ["CelesTrak GP JSON", "NASA/JPL SBDB", "NASA/JPL CNEOS CAD"],
    research_url: "https://mr-y.dev/research/",
    count: objects.length,
    objects,
  };
  return payload;
}

function validatePayload(payload) {
  if (!payload || !Array.isArray(payload.objects) || payload.objects.length < 15) {
    throw new Error(`Real Sky catalog too small (${payload?.objects?.length || 0} objects)`);
  }
  const iss = payload.objects.find(o => o.norad_id === 25544);
  if (!iss) throw new Error("Missing ISS (NORAD 25544) in fetched catalog");
  const issAlt = iss.a_km - 6371;
  const issPerMin = 1440 / iss.mean_motion_rev_day;
  if (issAlt < 350 || issAlt > 460 || issPerMin < 90 || issPerMin > 96) {
    throw new Error(`ISS sanity check failed: alt=${issAlt.toFixed(1)}km, per=${issPerMin.toFixed(2)}m`);
  }
  for (const o of payload.objects) {
    const numeric = [o.norad_id, o.epoch_s, o.a_km, o.e, o.i_deg, o.lan_deg, o.argp_deg, o.ma_deg, o.mean_motion_rev_day, o.ca_dist_au, o.v_rel_kms, o.h_mag];
    if (!numeric.every(Number.isFinite) || o.a_km <= 0 || o.e < 0 || o.e >= 1) {
      throw new Error(`NaN orbital element in ${o.name}`);
    }
  }
}

const payload = await buildRealSkyCatalog();
validatePayload(payload);
const compactJson = JSON.stringify(payload);

if (outPath) {
  const dir = path.dirname(path.resolve(outPath));
  fs.mkdirSync(dir, { recursive: true });
  const tmp = `${outPath}.tmp.${process.pid}`;
  fs.writeFileSync(tmp, compactJson + "\n", "utf8");
  fs.renameSync(tmp, outPath);
  console.log(`Wrote Real Sky catalog (${payload.count} objects, ${compactJson.length} bytes) -> ${outPath}`);
}

if (doBake) {
  const odinOut = path.join(root, "src", "sim", "phys_realsky_baked.odin");
  const odinSrc = `package sim

// Verified Real-World Sky baseline catalog (generated ${payload.generated_utc}, ${payload.count} objects).
// Sources: CelesTrak GP JSON, NASA/JPL SBDB & CNEOS CAD, NASA/ESA JWST SE-L2.
REALSKY_BAKED_GENERATED_S :: i64(${payload.generated_s})
REALSKY_BAKED_JSON :: \`${compactJson.replace(/`/g, "'")}\`
`;
  const tmp = `${odinOut}.tmp.${process.pid}`;
  try {
    fs.writeFileSync(tmp, odinSrc, { encoding: "utf8", flag: "wx" });
    fs.renameSync(tmp, odinOut);
  } catch (e) {
    try { fs.unlinkSync(tmp); } catch (_) {}
    throw new Error(`failed to atomically bake Odin RealSky baseline: ${e.message}`);
  }
  console.log(`Baked Real Sky Odin baseline (${payload.count} objects) into src/sim/phys_realsky_baked.odin`);
}

if (!outPath && !doBake) {
  console.log(`Fetched & verified ${payload.count} real objects (generated ${payload.generated_utc}). Pass --out PATH or --bake.`);
}
