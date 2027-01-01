// 0RB1T v6 — Display Formatters, In-Place Aerospace Glossary & Dossier Presenter

const GLOSSARY = {
  UNID:        "Unidentified Object: an orbital track whose true class is unknown until you run Observe + Classify.",
  DER:         "Derelict Spacecraft: a silent orbital hull. Detumble and repurpose it into an active relay probe.",
  PRB:         "Space Probe: an owned spacecraft providing $0 local operations in its planet's zone (or within 0.45 AU in Solar orbit).",
  STN:         "Space Station: an orbital hub hosting solar-powered Ore Refineries, ISRU propellant depots, and Shipyards.",
  COM:         "Comet: a volatile icy body on an elongated or hyperbolic orbit yielding high-value coma samples.",
  AST:         "Asteroid: a rocky or metallic body. M-type metallic asteroids rich in Platinum (Pt) pay far more to assay and mine.",
  DEB:         "Space Debris: fast-moving shrapnel from orbital breakups. Salvage it to clear conjunction hazards.",
  SAT:         "Artificial Satellite: commercial or scientific spacecraft. Degraded units (<80% health) pay well to service.",
  LEO:         "Low Earth Orbit (160–2,000 km altitude). Crowded shell where commercial tugs and WREN-01 operate.",
  GEO:         "Geostationary Orbit (42,164 km radius). Ideal altitude for continuous deep-space communication relays.",
  AU:          "Astronomical Unit (~149.6M km): average Earth–Sun distance. Main Asteroid Belt sits at 2.1–3.3 AU.",
  RAAN:        "Right Ascension of the Ascending Node: angle locating where an orbit crosses its reference plane northbound.",
  L2:          "L2: the second Sun–Earth Lagrange region, useful for space telescopes with stable observing geometry.",
  LOS:         "Line of Sight: an unobstructed geometric path between an observer and a target.",
  Occultation: "Occultation: an object passing behind another body from the observer’s viewpoint.",
  "Light-Time": "Light-Time: the interval a radio signal takes to travel between two locations.",
  "Delta-V":   "Delta-v (Δv): the change in velocity a spacecraft can produce, measured in metres per second.",
  "Spectral Class": "Spectral Class: a classification inferred from an object's reflected or emitted light.",
  Perigee:     "Perigee: the point in an Earth orbit closest to Earth.",
  Apogee:      "Apogee: the point in an Earth orbit farthest from Earth.",
  Eccentricity: "Eccentricity: a unitless measure of how much an orbit differs from a circle.",
  Inclination: "Inclination: the angle between an orbit plane and its reference plane.",
  Keplerian:   "Keplerian elements: six parameters describing the size, shape, and orientation of an orbit.",
  dv:          "Delta-v (m/s): total velocity-change budget from onboard propellant via the Tsiolkovsky rocket equation.",
  Isp:         "Specific Impulse (s): propulsion efficiency. Hall Ion drives (2,800s) yield massive deep-space reach.",
  Pt:          "Platinum-Group Metals (ppm): precious-metal concentration in metallic asteroids (>100 ppm is prime).",
  SOI:         "Sphere of Influence: gravitational region around a planet where close flybys permanently bend orbits.",
  Sigma:       "Orbit Uncertainty (km): positional covariance error. Grows over time on neglected tracks; shrinks with observations.",
  TCA:         "Time of Closest Approach: predicted moment two orbiting objects pass closest (risking a Kessler breakup).",
  Hohmann:     "Hohmann Transfer: classical two-burn elliptical transfer between circular orbits.",
  Lambert:     "3D Lambert Solver: exact boundary-value transfer accounting for live planetary phasing and porkchop launch windows.",
  Tsiolkovsky: "Rocket Equation: Δv = Isp × g0 × ln(wet mass / dry mass).",
  LT:          "One-Way Light-Time: real radio delay at c = 299,792 km/s (Earth→Jupiter takes 35–50 minutes).",
  Eclipse:     "Planetary Umbra Eclipse: target sits inside its host planet's shadow, drawing on onboard batteries.",
  Relay:       "Communications Relay: bounces RF uplinks around planetary horizons and cuts deep-space DSN ops fees.",
  LVL:         "Knowledge Level (0–4): 0 Unknown → 1–2 Tracked → 3 Identified → 4 Spectral Assayed (unlocks science sale).",
  J2:          "J2 Oblateness Precession: planetary equatorial bulge rotates orbital planes over days, enabling SSO.",
  Aerocapture: "Aerocapture: skimming an atmosphere behind a TPS heat shield to brake into orbit without burning capture Δv.",
  ISRU:        "In-Situ Resource Utilization: electrolyzing asteroid water ice into station depot rocket propellant.",
  Kp:          "Geomagnetic Storm Index (0–9): solar storms heat upper atmospheres, multiplying LEO drag and radiation risk.",
  MCC:         "Mid-Course Correction: small transit burn removing departure burn error before planetary arrival.",
};

export function escHtml(s) {
  return String(s == null ? "" : s)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

export function gTerm(key, display) {
  return `<span class="gloss" data-gloss="${escHtml(key)}" role="button" tabindex="0">${escHtml(display || key)}</span>`;
}

export function fmtMoney(n) {
  const num = Number(n) || 0;
  const sign = num < 0 ? "-" : "";
  const a = Math.abs(num);
  if (a >= 1e6) return `${sign}$${(a / 1e6).toFixed(2)}M`;
  if (a >= 1e3) return `${sign}$${(a / 1e3).toFixed(1)}k`;
  return `${sign}$${Math.round(a)}`;
}

export function fmtDur(sec) {
  const s = Math.max(0, Math.round(Number(sec) || 0));
  if (s < 90) return `${s}s`;
  if (s < 5400) return `${(s / 60).toFixed(1)}m`;
  if (s < 172800) return `${(s / 3600).toFixed(1)}h`;
  return `${(s / 86400).toFixed(1)}d`;
}

export function fmtClock(elapsedS) {
  const neg = elapsedS < 0;
  const s = Math.abs(Math.floor(Number(elapsedS) || 0));
  const days = Math.floor(s / 86400);
  const hrs = Math.floor((s % 86400) / 3600);
  const mins = Math.floor((s % 3600) / 60);
  const secs = s % 60;
  return `${neg ? "-" : ""}T+ ${String(days).padStart(2, "0")}d ${String(hrs).padStart(2, "0")}:${String(mins).padStart(2, "0")}:${String(secs).padStart(2, "0")}`;
}

export function plainRoleSentence(bodies, snap, obj) {
  const parName = bodies[obj.parent]?.name || obj.parent;
  if (obj.own === snap.agency.id) {
    if (obj.kind === "STN") {
      return `Your orbital station around ${parName} · Power ${obj.ref}/${Math.max(1, obj.sol)} refineries · Supply ${Math.round(obj.sup)}%.`;
    }
    if (obj.parent === "Sun") {
      return `Your deep-space spacecraft in Solar orbit · enables $0 physical operations within 0.45 AU.`;
    }
    return `Your spacecraft orbiting ${parName} · enables $0 physical operations across the ${parName} zone.`;
  }
  if (obj.kind === "UNID" || obj.lvl < 3) {
    return `Unidentified contact around ${parName} · observe and classify to reveal its true nature and dossier.`;
  }
  switch (obj.kind) {
    case "SAT":
      return obj.hp < 80
        ? `Degraded satellite (${Math.round(obj.hp)}% health) around ${parName} · eligible for a paid servicing run.`
        : `Active commercial satellite (${obj.own || "Commercial"}) orbiting ${parName}.`;
    case "AST":
      return obj.lvl >= 4
        ? `Assayed asteroid (${obj.pt.toFixed(0)} ppm Pt) · ${Math.round(obj.ore).toLocaleString()} kg accessible ore.`
        : `Asteroid orbiting ${parName} · run a Spectral Assay to reveal Platinum & Water Ice value.`;
    case "DEB":  return `Orbital debris hazard around ${parName} · salvage for alloy value and safer shells.`;
    case "DER":  return `Silent derelict spacecraft around ${parName} · detumble and repurpose into an owned 15% relay.`;
    case "COM":  return obj.e >= 1 ? "Rare hyperbolic interstellar visitor crossing the Solar System!" : "Comet orbiting the Sun · collect a volatile coma sample for high science payout.";
    case "MOON": return `Natural moon of ${parName} · ${Math.round(obj.map)}% radar mapped · ${obj.out} outpost(s).`;
    case "STN":  return `Space station (${obj.own || "Consortium"}) around ${parName}${obj.rel ? ` · ${obj.rDisc}% public relay` : ""}.`;
    case "PRB":  return `Partner/rival probe (${obj.own || "Unknown"}) operating around ${parName}.`;
    default:     return `Tracked orbital contact around ${parName}.`;
  }
}

export function formatDossierHtml(dossiers, obj) {
  if (!dossiers || !obj) return "";
  const idx = obj.id || 0;
  if (obj.kind === "DER" && dossiers.derelicts?.length) {
    const d = dossiers.derelicts[idx % dossiers.derelicts.length];
    return `<div><b>FORMER:</b> ${escHtml(d.former_name)} (${escHtml(d.operator)}, lost ${d.year_lost})</div><div><b>FAULT:</b> ${escHtml(d.failure_mode)}</div><div><b>RECOVERY:</b> ${escHtml(d.repurpose_note)}</div>`;
  }
  if (obj.kind === "UNID" && dossiers.unids?.length) {
    const d = dossiers.unids[idx % dossiers.unids.length];
    return `<div class="sig"><b>TRACKING:</b> ${escHtml(d.initial_sig)}</div><div><b>SPECTRA:</b> ${escHtml(d.spectral_hint)}</div>` +
      (obj.lvl >= 4 ? `<div class="ok"><b>CLASSIFIED:</b> ${escHtml(d.classified_note)}</div>` : `<div class="dim">[RUN OBSERVE / CLASSIFY OPERATION TO DECODE]</div>`);
  }
  if ((obj.kind === "AST" || obj.kind === "COM") && dossiers.small_bodies?.length) {
    const want = obj.kind === "COM" ? "comet" : "asteroid";
    const pool = dossiers.small_bodies.filter(x => x.kind === want);
    const d = (pool.length ? pool : dossiers.small_bodies)[idx % (pool.length || dossiers.small_bodies.length)];
    return `<div><b>CATALOG ALIAS:</b> ${escHtml(d.nickname)} (${escHtml(d.kind)})</div><div><b>SURVEY:</b> ${escHtml(d.survey_note)}</div><div class="dim"><b>DYNAMICS:</b> ${escHtml(d.hazard_note)}</div>`;
  }
  if (obj.kind === "SAT" && dossiers.satellites?.length) {
    const d = dossiers.satellites[idx % dossiers.satellites.length];
    return `<div><b>MISSION:</b> ${escHtml(d.mission)} · <b>BUS:</b> ${escHtml(d.bus_tag)}</div><div><b>DIAGNOSTIC:</b> ${escHtml(d.service_note)}</div>`;
  }
  if ((obj.kind === "STN" || obj.kind === "MOON") && dossiers.infrastructure?.length) {
    const d = dossiers.infrastructure[idx % dossiers.infrastructure.length];
    return `<div><b>FACILITY:</b> ${escHtml(d.site_name)} (${escHtml(d.body)})</div><div><b>ISRU/OPS:</b> ${escHtml(d.resource_note)}</div>`;
  }
  return `<div class="dim">Continuously tracked by the 0RB1T Deep Space Network surveillance array.</div>`;
}

// Shared inline glossary popover handler
let activeGlossEl = null;
export function closeGlossary() {
  if (activeGlossEl?.parentNode) activeGlossEl.parentNode.removeChild(activeGlossEl);
  activeGlossEl = null;
}

export function openGlossary(termKey, anchorEl) {
  const def = GLOSSARY[termKey];
  if (!def) return;
  closeGlossary();
  const pop = document.createElement("div");
  pop.className = "gloss-pop";
  pop.innerHTML = `<div class="gp-head"><span>${escHtml(termKey)}</span><button type="button" id="gp-x">×</button></div><div>${escHtml(def)}</div>`;
  document.body.appendChild(pop);
  const r = anchorEl.getBoundingClientRect();
  const top = r.bottom + 8 + pop.offsetHeight > window.innerHeight ? Math.max(10, r.top - pop.offsetHeight - 8) : r.bottom + 8;
  const left = Math.min(window.innerWidth - pop.offsetWidth - 12, Math.max(12, r.left));
  pop.style.top = `${top}px`;
  pop.style.left = `${left}px`;
  pop.querySelector("#gp-x").onclick = closeGlossary;
  activeGlossEl = pop;
}
