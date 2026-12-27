// 0RB1T (0RB1T.DEV) -- 9-Application Restricted-Access Workstation UI
(function () {
  "use strict";
  const E = window.OrbitEngine;
  const D = window.ORBIT_DOSSIERS || {};
  const SAVE_KEY = "0rb1t_workstation_save_v1";

  const APPS = [
    { id:"track",   label:"1:TRACK" },
    { id:"catlog",  label:"2:CATLOG" },
    { id:"flight",  label:"3:FLIGHT" },
    { id:"traject", label:"4:TRAJECT" },
    { id:"spectra", label:"5:SPECTRA" },
    { id:"launch",  label:"6:LAUNCH" },
    { id:"network", label:"7:NETWORK" },
    { id:"agency",  label:"8:AGENCY" },
    { id:"archive", label:"9:ARCHIVE" },
  ];

  const KIND_COLORS = {
    SAT:"#5cd6e8", AST:"#f4bc44", COM:"#7ce8ff", DEB:"#7f97ae",
    DER:"#f0924c", STN:"#66e294", UNID:"#f06862", PRB:"#80faaa", MOON:"#ba8eec"
  };

  function fmtMoney(n) {
    if (Math.abs(n) >= 1e6) return `$${(n/1e6).toFixed(2)}M`;
    if (Math.abs(n) >= 1e3) return `$${(n/1e3).toFixed(1)}k`;
    return `$${n}`;
  }

  function loadOrSeed() {
    try {
      const raw = localStorage.getItem(SAVE_KEY);
      if (raw) {
        const parsed = JSON.parse(raw);
        if (parsed && parsed.version === 1 && Array.isArray(parsed.objects) && parsed.objects.length > 100) {
          // Real offline catch-up across wall-clock time since tab was last closed!
          const elapsedS = Math.floor((Date.now() - (parsed.lastWallMs || Date.now())) / 1000);
          if (elapsedS > 5) {
            E.advanceUniverse(parsed, parsed.nowS + Math.min(elapsedS, 90 * E.DAY_S));
          }
          return parsed;
        }
      }
    } catch (_) {}
    return E.seedState(2026);
  }

  function saveState() {
    try {
      ui.st.lastWallMs = Date.now();
      localStorage.setItem(SAVE_KEY, JSON.stringify(ui.st));
    } catch (_) {}
  }

  const stInit = loadOrSeed();
  const wren = stInit.objects.find(o => o.designation === "WREN-01") || stInit.objects[0];
  const psyche = stInit.objects.find(o => o.designation === "16-Psyche-B") || wren;

  const ui = {
    st: stInit,
    app: (location.hash || "#track").replace("#", "").toLowerCase(),
    trackView: "Earth_LEO",
    zoom: 1.0,
    selectedObjId: psyche.id,
    selectedProbeId: wren.id,
    catFilter: "ALL",
    catSearch: "",
    catPage: 0,
    trajectDest: "Jupiter",
    launchTarget: "Jupiter",
    bp: {
      name: "0RB1T-JOVE-1", bus: "DeepSpace", prop: "HallIon", propKg: 2400,
      instruments: ["Optical", "MassSpec", "RelayDish"], launcher: "Medium"
    },
    autonomy: { capture:true, survey:true, minePt:true, evade:true, safeMode:true },
    msg: "RESTRICTED ACCESS GRANTED. 1,540+ Solar System objects propagating live. Use [1-9] to switch apps.",
    mapHits: [],
  };
  if (!APPS.some(a => a.id === ui.app)) ui.app = "track";

  function setMsg(m) {
    ui.msg = m;
    document.getElementById("sys-prompt").textContent = "0RB1T> " + m;
  }

  function updateHeader() {
    const days = ((ui.st.nowS - ui.st.epoch) / E.DAY_S).toFixed(2);
    const alive = ui.st.objects.filter(o => o.alive).length;
    document.getElementById("top-stats").textContent =
      `T+${days}d | FUNDS ${fmtMoney(ui.st.agency.funds)} | TRACKS ${alive} | ALERTS ${ui.st.events.length}`;
  }

  function renderDock() {
    const dock = document.getElementById("app-dock");
    dock.innerHTML = "";
    for (const a of APPS) {
      const b = document.createElement("button");
      b.textContent = a.label;
      if (ui.app === a.id) b.classList.add("active");
      b.onclick = () => { ui.app = a.id; location.hash = a.id; renderAll(); };
      dock.appendChild(b);
    }
  }

  function findObj(id) { return ui.st.objects.find(o => o.id === id); }

  function getDossier(obj) {
    const idx = obj.id;
    if (obj.kind === "DER" && D.derelicts?.length) {
      const d = D.derelicts[idx % D.derelicts.length];
      return `<div><b class="c-cyn">FORMER:</b> ${d.former_name} (${d.operator}, lost ${d.year_lost})</div><div><b>FAULT:</b> ${d.failure_mode}</div><div class="c-grn"><b>RECOVERY:</b> ${d.repurpose_note}</div>`;
    }
    if (obj.kind === "UNID" && D.unids?.length) {
      const d = D.unids[idx % D.unids.length];
      const know = ui.st.knowledge[obj.id];
      return `<div class="c-red"><b>TRACKING:</b> ${d.initial_sig}</div><div class="c-amb"><b>SPECTRA:</b> ${d.spectral_hint}</div>` +
        (know && know.level >= 4 ? `<div class="c-grn"><b>CLASSIFIED:</b> ${d.classified_note}</div>` : `<div class="c-dim">[OBSERVE TWICE THEN CLASSIFY TO DECODE]</div>`);
    }
    if ((obj.kind === "AST" || obj.kind === "COM") && D.small_bodies?.length) {
      const want = obj.kind === "COM" ? "comet" : "asteroid";
      const pool = D.small_bodies.filter(x => x.kind === want);
      const d = (pool.length ? pool : D.small_bodies)[idx % (pool.length || D.small_bodies.length)];
      return `<div class="c-amb"><b>CATALOG ALIAS:</b> ${d.nickname} (${d.kind})</div><div><b>SURVEY:</b> ${d.survey_note}</div><div class="c-cyn"><b>DYNAMICS:</b> ${d.hazard_note}</div>`;
    }
    if (obj.kind === "SAT" && D.satellites?.length) {
      const d = D.satellites[idx % D.satellites.length];
      return `<div class="c-cyn"><b>MISSION:</b> ${d.mission} &nbsp; <b>BUS:</b> ${d.bus_tag}</div><div><b>DIAGNOSTIC:</b> ${d.service_note}</div>`;
    }
    if ((obj.kind === "STN" || obj.kind === "MOON") && D.infrastructure?.length) {
      const d = D.infrastructure[idx % D.infrastructure.length];
      return `<div class="c-grn"><b>FACILITY:</b> ${d.site_name} (${d.body})</div><div><b>ISRU/OPS:</b> ${d.resource_note}</div>`;
    }
    return `<div class="c-dim">Continuously tracked by the 0RB1T.DEV Solar System radar & optical surveillance array.</div>`;
  }

  function doAction(kind, objId) {
    const obj = findObj(objId);
    if (!obj || !obj.alive) return setMsg("Target no longer intact.");
    const now = ui.st.nowS;
    const ePos = E.bodyHelio("Earth", now).p;
    const oPos = E.objHelio(obj.orbit, now).p;
    const lt = E.vDist(ePos, oPos) / E.C_KM_S;

    if (kind === "observe") {
      const cur = ui.st.knowledge[obj.id] || { level:0, sigma:1e6, obsCnt:0, cat:false, lastObs:now };
      cur.obsCnt += 1; cur.lastObs = now;
      let rew = 15000;
      if (cur.level === 0) { cur.level = 1; cur.sigma = 60; }
      else if (cur.level === 1) { cur.level = 2; cur.sigma = 8; rew = 45000; }
      else if (cur.level === 2) { cur.level = 3; cur.sigma = 1; cur.cat = true; rew = 85000; }
      else cur.sigma = Math.max(0.1, cur.sigma * 0.5);
      if (!obj.discoveredBy && obj.kind !== "MOON" && obj.kind !== "STN") {
        obj.discoveredBy = ui.st.agency.id; rew += 120000;
        E.pushEvent(ui.st, now, "DISCOVERY", obj.id, `First discovery logged: ${obj.unid}`, `${ui.st.agency.id} established initial track (light-time ${lt.toFixed(1)} s).`);
      }
      ui.st.knowledge[obj.id] = cur;
      ui.st.agency.funds += rew; ui.st.agency.scienceSold += rew;
      setMsg(`Observed ${E.visibleName(ui.st, obj)} (level ${cur.level}, sigma ${cur.sigma.toFixed(1)} km, 1-way LT ${lt.toFixed(1)} s, +${fmtMoney(rew)}).`);
    } else if (kind === "survey") {
      if (obj.kind === "UNID") {
        obj.kind = obj.trueKind;
        obj.spectral = obj.kind === "AST" ? "M-Type (Metallic / Pt-Group)" : "A-Type (Al-Ti Spacecraft Alloy)";
        ui.st.knowledge[obj.id] = { level:4, sigma:0.5, obsCnt:3, cat:true, lastObs:now };
        ui.st.agency.funds += 175000; ui.st.agency.scienceSold += 175000;
        E.pushEvent(ui.st, now, "CLASSIFIED", obj.id, `${obj.unid} classified as ${obj.kind} (${obj.designation})`, `Trajectory fit & spectral return verified by ${ui.st.agency.id}.`);
        setMsg(`Classified ${obj.unid} as ${obj.designation} (+$175k).`);
      } else {
        ui.st.knowledge[obj.id] = { level:4, sigma:0.4, obsCnt:4, cat:true, lastObs:now };
        const rew = Math.round(90000 + obj.assay.pt * 1500);
        ui.st.agency.funds += rew; ui.st.agency.scienceSold += rew;
        if (obj.kind === "AST" && obj.assay.pt >= 100) {
          E.pushEvent(ui.st, now, "PLATINUM", obj.id, `Platinum-rich asteroid surveyed: ${obj.designation} (${obj.assay.pt.toFixed(1)} ppm Pt)`, `M-type metallic assay confirmed (${obj.assay.fe.toFixed(1)}% Fe).`);
        }
        setMsg(`Spectral assay complete on ${obj.designation}: Pt ${obj.assay.pt.toFixed(1)} ppm, H2O ${obj.assay.h2o.toFixed(1)}% (+${fmtMoney(rew)}).`);
      }
    } else if (kind === "service_mine") {
      if (obj.kind === "SAT") {
        const pay = Math.round(180000 + (100 - obj.health) * 6000);
        obj.health = 100; ui.st.agency.funds += pay;
        setMsg(`Serviced ${obj.designation} back to 100% health (+${fmtMoney(pay)}).`);
      } else if (obj.kind === "AST") {
        const kg = 3000; obj.minedKg = (obj.minedKg || 0) + kg;
        const val = Math.round(kg * (45 + obj.assay.pt * 3.2 + obj.assay.h2o * 4));
        ui.st.agency.funds += val; ui.st.agency.oreRevenue += val;
        setMsg(`Extracted ${kg} kg ore from ${obj.designation} (+${fmtMoney(val)}).`);
      } else setMsg("Select an Artificial Satellite to service or Asteroid to mine.");
    } else if (kind === "redirect") {
      if (obj.kind !== "AST") return setMsg("Select an Asteroid to apply an orbital redirect impulse.");
      const sv = E.keplerToState(obj.orbit, now);
      const dir = [sv.v[0]/E.vLen(sv.v), sv.v[1]/E.vLen(sv.v), sv.v[2]/E.vLen(sv.v)];
      const oldA = obj.orbit.a;
      obj.orbit = E.stateToKepler(obj.orbit.parent, sv.p, [sv.v[0]+dir[0]*0.015, sv.v[1]+dir[1]*0.015, sv.v[2]+dir[2]*0.015], now);
      setMsg(`Redirected ${obj.designation} +15 m/s: a ${Math.round(oldA).toLocaleString()} -> ${Math.round(obj.orbit.a).toLocaleString()} km.`);
    } else if (kind === "salvage") {
      if (obj.kind === "DEB") {
        obj.alive = false; const val = Math.max(25000, obj.assay.salvage); ui.st.agency.funds += val;
        setMsg(`Salvaged debris hazard ${obj.designation} (+${fmtMoney(val)}).`);
      } else if (obj.kind === "COM") {
        obj.sampleCollected = true; ui.st.agency.funds += 620000; ui.st.agency.scienceSold += 620000;
        setMsg(`Collected volatile coma sample from ${obj.designation} (+$620k).`);
      } else setMsg("Select Space Debris to salvage or a Comet to sample.");
    } else if (kind === "repurpose") {
      if (obj.kind === "DER") {
        obj.kind = "PRB"; obj.owner = ui.st.agency.id; obj.health = 75; obj.isRelay = true; obj.relayDisc = 15; obj.relayRange = 5e8;
        setMsg(`Repurposed derelict ${obj.designation} into an active agency relay probe!`);
      } else if (obj.kind === "MOON") {
        obj.mapped = Math.min(100, (obj.mapped || 0) + 20); obj.outposts = (obj.outposts || 0) + 1;
        obj.isRelay = true; obj.relayDisc = Math.min(40, obj.outposts * 10);
        setMsg(`${obj.designation} mapped to ${obj.mapped}% and infrastructure outpost #${obj.outposts} established!`);
      } else setMsg("Select a Derelict to repurpose or Natural Moon to map & build outposts.");
    }
    saveState();
    renderAll();
  }

  // ---- APP RENDERERS ----
  function renderTrack(ws) {
    ws.className = "workspace split-wide";
    const obj = findObj(ui.selectedObjId) || ui.st.objects[0];
    const vis = E.visibleName(ui.st, obj);
    const know = ui.st.knowledge[obj.id] || { level:0, sigma:1e6 };
    const eP = E.bodyHelio("Earth", ui.st.nowS).p;
    const oS = E.objHelio(obj.orbit, ui.st.nowS);
    const dist = E.vDist(eP, oS.p), lt = dist / E.C_KM_S, perH = E.keplerPeriod(obj.orbit) / 3600;

    ws.innerHTML = `
      <section class="panel c-cyan">
        <div class="panel-head"><span>TRACK // LIVE ORBITAL VISUALIZATION NETWORK (CLICK OBJECT TO SELECT · SCROLL TO ZOOM)</span><span id="track-meta" class="c-dim"></span></div>
        <div class="panel-body" style="display:flex;flex-direction:column;overflow:hidden;">
          <div class="toolbar" id="tv-bar"></div>
          <div style="flex:1;min-height:0;position:relative;"><canvas class="radar" id="track-canvas"></canvas></div>
        </div>
      </section>
      <div class="stack">
        <section class="panel c-amber" style="flex:1.15;">
          <div class="panel-head"><span>SELECTED TRACK INSPECTOR (FOG-OF-KNOWLEDGE)</span></div>
          <div class="panel-body">
            <div style="font-size:15px;font-weight:800;color:var(--amber);margin-bottom:8px;">${vis} [${know.level>=3 ? obj.kind : "UNID"}]</div>
            <div class="kv">
              <div class="k">KNOWLEDGE</div><div class="c-cyn">LVL ${know.level}/4 (sigma ${know.sigma.toFixed(1)} km)</div>
              <div class="k">PARENT / STATUS</div><div>${E.BODIES[obj.orbit.parent].name} · ${obj.alive ? "ACTIVE" : "DESTROYED"}</div>
              <div class="k">SEMI-MAJOR</div><div>${Math.round(obj.orbit.a).toLocaleString()} km (${(obj.orbit.a/E.AU_KM).toFixed(3)} AU)</div>
              <div class="k">ECC / INC</div><div>e=${obj.orbit.e.toFixed(4)} · i=${(obj.orbit.i*E.RAD2DEG).toFixed(2)}°</div>
              <div class="k">PERIOD</div><div>${perH.toFixed(1)} h (${(perH/24).toFixed(1)} d)</div>
              <div class="k">EARTH RANGE</div><div>${Math.round(dist).toLocaleString()} km</div>
              <div class="k">1-WAY LIGHT-TIME</div><div class="c-cyn">${lt.toFixed(2)} s (${(lt/60).toFixed(2)} min)</div>
              <div class="k">OWNER / HEALTH</div><div>${obj.owner || "UNCLAIMED"} · ${Math.round(obj.health)}%</div>
              <div class="k">SPECTRA</div><div class="${know.level>=4?"c-grn":"c-dim"}">${know.level>=4 ? `${obj.spectral} | Pt ${obj.assay.pt.toFixed(1)}ppm H2O ${obj.assay.h2o.toFixed(1)}%` : "[UNSURVEYED — OBSERVE/SURVEY]"}</div>
            </div>
            <div class="toolbar">
              <button class="btn" id="tr-obs">OBSERVE / TRACK</button>
              <button class="btn green" id="tr-srv">CLASSIFY / SURVEY</button>
              <button class="btn purple" id="tr-spc">OPEN SPECTRA</button>
              <button class="btn amber" id="tr-trj">PLAN TRAJECT</button>
              <button class="btn" id="tr-cat">FULL DOSSIER</button>
            </div>
          </div>
        </section>
        <section class="panel c-green" style="flex:0.85;">
          <div class="panel-head"><span>UNSCRIPTED ANOMALY & OVERNIGHT FEED</span><span class="c-dim">${ui.st.events.length} LOGGED</span></div>
          <div class="panel-body" id="track-feed"></div>
        </section>
      </div>`;

    const views = [["Solar_Full","SOLAR"],["Inner_System","INNER"],["Belt_Jupiter","BELT+JUP"],["Earth_LEO","EARTH LEO"],["Luna_System","LUNA"],["Mars_System","MARS"],["Jupiter_System","JUPITER"]];
    const bar = document.getElementById("tv-bar");
    for (const [vid, lbl] of views) {
      const b = document.createElement("button");
      b.className = "btn" + (ui.trackView === vid ? " on" : "");
      b.textContent = lbl;
      b.onclick = () => { ui.trackView = vid; ui.zoom = 1.0; drawTrackCanvas(); renderDock(); renderTrack(ws); };
      bar.appendChild(b);
    }

    document.getElementById("tr-obs").onclick = () => doAction("observe", obj.id);
    document.getElementById("tr-srv").onclick = () => doAction("survey", obj.id);
    document.getElementById("tr-spc").onclick = () => { ui.app = "spectra"; renderAll(); };
    document.getElementById("tr-trj").onclick = () => { ui.app = "traject"; renderAll(); };
    document.getElementById("tr-cat").onclick = () => { ui.app = "catlog"; renderAll(); };

    const feed = document.getElementById("track-feed");
    if (!ui.st.events.length) {
      feed.innerHTML = `<div class="c-dim">No overnight events yet. Click <b>+12H OVERNIGHT</b> or <b>+90D</b> in the top bar to observe live collisions, planetary gravity perturbations, and arrivals.</div>`;
    } else {
      feed.innerHTML = ui.st.events.slice(-6).reverse().map(ev =>
        `<div class="ev-row"><div class="h ${ev.kind==="COLLISION"?"c-red":(ev.kind==="PLATINUM"||ev.kind==="ARRIVAL"?"c-grn":"c-amb")}">#${ev.seq} ${ev.headline}</div><div class="d">${ev.detail}</div></div>`
      ).join("");
    }

    const canvas = document.getElementById("track-canvas");
    canvas.onwheel = ev => { ev.preventDefault(); ui.zoom = Math.max(0.25, Math.min(8, ui.zoom * (ev.deltaY > 0 ? 1.15 : 0.87))); drawTrackCanvas(); };
    canvas.onclick = ev => {
      const rc = canvas.getBoundingClientRect();
      const mx = ev.clientX - rc.left, my = ev.clientY - rc.top;
      let best = 16, bestId = null;
      for (const h of ui.mapHits) {
        const d = Math.hypot(mx - h.x, my - h.y);
        if (d < best) { best = d; bestId = h.id; }
      }
      if (bestId != null) { ui.selectedObjId = bestId; renderAll(); }
    };
    drawTrackCanvas();
  }

  function drawTrackCanvas() {
    const c = document.getElementById("track-canvas");
    if (!c) return;
    const w = c.width = c.clientWidth || 760;
    const h = c.height = c.clientHeight || 520;
    const ctx = c.getContext("2d");
    const cx = w * 0.5, cy = h * 0.5;
    ctx.fillStyle = "#080c11"; ctx.fillRect(0, 0, w, h);

    ctx.strokeStyle = "#1a2634"; ctx.lineWidth = 1;
    for (let r = 65; r <= 300; r += 65) { ctx.beginPath(); ctx.arc(cx, cy, r, 0, Math.PI*2); ctx.stroke(); }
    ctx.beginPath(); ctx.moveTo(0, cy); ctx.lineTo(w, cy); ctx.moveTo(cx, 0); ctx.lineTo(cx, h); ctx.stroke();

    const cfg = {
      Solar_Full:     ["Sun", (31.5*E.AU_KM)/270, false],
      Inner_System:   ["Sun", (1.75*E.AU_KM)/250, false],
      Belt_Jupiter:   ["Sun", (5.8*E.AU_KM)/260,  false],
      Earth_LEO:      ["Earth", 45000/255, true],
      Luna_System:    ["Moon", 12000/240, true],
      Mars_System:    ["Mars", 28000/240, true],
      Jupiter_System: ["Jupiter", 2100000/250, true],
    }[ui.trackView];
    const centerBody = cfg[0], kmPerPx = cfg[1] * ui.zoom, localOnly = cfg[2];
    const cPos = E.bodyHelio(centerBody, ui.st.nowS).p;

    ctx.fillStyle = centerBody==="Sun"?"#f4bc44":(centerBody==="Earth"?"#5cd6e8":(centerBody==="Mars"?"#f06862":"#ba8eec"));
    const cr = centerBody==="Earth" ? 22 / Math.sqrt(ui.zoom) : (centerBody==="Sun" ? 8 : 14);
    ctx.beginPath(); ctx.arc(cx, cy, Math.max(4, cr), 0, Math.PI*2); ctx.fill();
    ctx.fillStyle = "#dce7f2"; ctx.font = "11px monospace";
    ctx.fillText(E.BODIES[centerBody].name, cx + Math.max(6, cr) + 5, cy + 4);

    for (const b of Object.values(E.BODIES)) {
      if (b.id === centerBody || b.parent !== centerBody) continue;
      const rp = b.orbit.a / kmPerPx;
      if (rp > 6 && rp < Math.max(w, h)) {
        ctx.strokeStyle = "#26384a"; ctx.beginPath(); ctx.arc(cx, cy, rp, 0, Math.PI*2); ctx.stroke();
      }
      const bp = E.bodyHelio(b.id, ui.st.nowS).p;
      const sx = cx + (bp[0]-cPos[0])/kmPerPx, sy = cy - (bp[1]-cPos[1])/kmPerPx;
      if (sx > 4 && sx < w-4 && sy > 4 && sy < h-4) {
        ctx.fillStyle = b.isMoon ? "#ba8eec" : "#5cd6e8";
        ctx.beginPath(); ctx.arc(sx, sy, b.isMoon ? 3.5 : 4.5, 0, Math.PI*2); ctx.fill();
        ctx.fillStyle = "#dce7f2"; ctx.fillText(b.name, sx + 6, sy + 3);
      }
    }

    ui.mapHits = [];
    let plotted = 0;
    for (const o of ui.st.objects) {
      if (!o.alive) continue;
      if (localOnly && o.orbit.parent !== centerBody) continue;
      const op = E.objHelio(o.orbit, ui.st.nowS).p;
      const sx = cx + (op[0]-cPos[0])/kmPerPx, sy = cy - (op[1]-cPos[1])/kmPerPx;
      if (sx < 4 || sx > w-4 || sy < 4 || sy > h-4) continue;
      plotted++;
      const col = KIND_COLORS[o.kind] || "#dce7f2";
      ctx.fillStyle = col; ctx.strokeStyle = col;
      if (o.kind === "PRB" || o.kind === "DER" || o.kind === "UNID") {
        ctx.beginPath(); ctx.moveTo(sx, sy-4); ctx.lineTo(sx+4, sy); ctx.lineTo(sx, sy+4); ctx.lineTo(sx-4, sy); ctx.closePath();
        if (o.kind === "PRB") ctx.fill(); else ctx.stroke();
        if (o.owner === ui.st.agency.id) ctx.fillText(o.designation, sx + 6, sy + 3);
      } else if (o.kind === "STN") {
        ctx.fillRect(sx-3, sy-3, 6, 6); ctx.strokeRect(sx-5, sy-5, 10, 10);
      } else if (o.kind === "DEB") {
        ctx.fillRect(sx-1, sy-1, 2, 2);
      } else {
        const sz = (o.kind==="AST" && o.assay.pt>=100) ? 4 : 2.5;
        ctx.fillStyle = (o.kind==="AST" && o.assay.pt>=100) ? "#66e294" : col;
        ctx.fillRect(sx-sz/2, sy-sz/2, sz, sz);
      }
      if (o.id === ui.selectedObjId) {
        ctx.strokeStyle = "#f4bc44"; ctx.strokeRect(sx-9, sy-9, 18, 18);
        ctx.fillStyle = "#f4bc44"; ctx.fillText(E.visibleName(ui.st, o), Math.min(w-110, sx+12), sy+3);
      }
      if (ui.mapHits.length < 800) ui.mapHits.push({ x:sx, y:sy, id:o.id });
    }
    const meta = document.getElementById("track-meta");
    if (meta) meta.textContent = `PLOTTED: ${plotted} / ${ui.st.objects.length} · ${Math.round(kmPerPx).toLocaleString()} km/px`;
  }

  function renderCatlog(ws) {
    ws.className = "workspace split-cat";
    const obj = findObj(ui.selectedObjId) || ui.st.objects[0];
    const vis = E.visibleName(ui.st, obj);
    const know = ui.st.knowledge[obj.id] || { level:0, sigma:1e6 };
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

    ws.innerHTML = `
      <section class="panel c-cyan">
        <div class="panel-head"><span>CATLOG // SOLAR SYSTEM OBJECT DATABASE (ALL 9 CLASSES)</span><span>${matched.length} MATCHING · PAGE ${ui.catPage+1}/${maxP+1}</span></div>
        <div class="panel-body" style="display:flex;flex-direction:column;">
          <div class="toolbar" id="cat-bar"></div>
          <div style="flex:1;overflow-y:auto;">
            <table class="tbl">
              <thead><tr><th>ID</th><th>DESIGNATION</th><th>CLS</th><th>PARENT</th><th>SEMI-MAJ (km)</th><th>ECC</th><th>KNOWLEDGE</th><th>HEALTH</th></tr></thead>
              <tbody id="cat-rows"></tbody>
            </table>
          </div>
        </div>
      </section>
      <section class="panel c-amber">
        <div class="panel-head"><span>FIELD DOSSIER & OPERATIONS</span></div>
        <div class="panel-body">
          <div style="font-size:15px;font-weight:800;color:var(--amber);">${vis} (ID #${obj.id})</div>
          <div class="c-cyn" style="margin:4px 0 8px;">CLASS: ${E.KIND_NAMES[obj.kind]} · KNOWLEDGE LVL ${know.level}/4</div>
          <div class="c-grn" style="margin-bottom:6px;">DISCOVERED BY: ${obj.discoveredBy || "UNCLAIMED (+120k FIRST-TO-CATALOG BONUS)"}</div>
          <div class="dossier-box">${getDossier(obj)}</div>
          <div class="toolbar" style="margin-top:10px;">
            <button class="btn" id="c-obs">OBSERVE / TRACK</button>
            <button class="btn green" id="c-srv">CLASSIFY / SURVEY</button>
            <button class="btn amber" id="c-svc">SERVICE SAT / MINE AST</button>
            <button class="btn red" id="c-red">REDIRECT AST (+15 m/s)</button>
            <button class="btn amber" id="c-slv">SALVAGE DEB / SAMPLE COM</button>
            <button class="btn purple" id="c-rep">REPURPOSE DER / BUILD MOON</button>
          </div>
        </div>
      </section>`;

    const bar = document.getElementById("cat-bar");
    const inp = document.createElement("input");
    inp.className = "search"; inp.placeholder = "Search UNID, SAT, Psyche, Jupiter..."; inp.value = ui.catSearch;
    inp.oninput = () => { ui.catSearch = inp.value; ui.catPage = 0; renderCatlog(ws); };
    bar.appendChild(inp);
    for (const k of ["ALL", ...E.KINDS]) {
      const b = document.createElement("button");
      b.className = "btn" + (ui.catFilter === k ? " on" : ""); b.textContent = k;
      b.onclick = () => { ui.catFilter = k; ui.catPage = 0; renderCatlog(ws); };
      bar.appendChild(b);
    }
    const prev = document.createElement("button"); prev.className="btn amber"; prev.textContent="PREV";
    prev.onclick = () => { ui.catPage = Math.max(0, ui.catPage-1); renderCatlog(ws); };
    const next = document.createElement("button"); next.className="btn amber"; next.textContent="NEXT";
    next.onclick = () => { ui.catPage = Math.min(maxP, ui.catPage+1); renderCatlog(ws); };
    bar.append(prev, next);

    const tbody = document.getElementById("cat-rows");
    for (const r of pageRows) {
      const tr = document.createElement("tr");
      if (r.id === ui.selectedObjId) tr.className = "sel";
      const rk = ui.st.knowledge[r.id] || { level:0 };
      const vn = E.visibleName(ui.st, r);
      tr.innerHTML = `<td>${r.id}</td><td style="color:${KIND_COLORS[r.kind]}">${vn}</td><td>${rk.level>=3?r.kind:"UNID"}</td><td>${E.BODIES[r.orbit.parent].name}</td><td>${Math.round(r.orbit.a).toLocaleString()}</td><td>${r.orbit.e.toFixed(4)}</td><td>LVL ${rk.level}</td><td>${Math.round(r.health)}%</td>`;
      tr.onclick = () => { ui.selectedObjId = r.id; renderCatlog(ws); };
      tbody.appendChild(tr);
    }
    document.getElementById("c-obs").onclick = () => doAction("observe", obj.id);
    document.getElementById("c-srv").onclick = () => doAction("survey", obj.id);
    document.getElementById("c-svc").onclick = () => doAction("service_mine", obj.id);
    document.getElementById("c-red").onclick = () => doAction("redirect", obj.id);
    document.getElementById("c-slv").onclick = () => doAction("salvage", obj.id);
    document.getElementById("c-rep").onclick = () => doAction("repurpose", obj.id);
  }

  function renderFlight(ws) {
    ws.className = "workspace split-flt";
    const fleet = ui.st.objects.filter(o => o.alive && o.owner === ui.st.agency.id);
    const prb = fleet.find(o => o.id === ui.selectedProbeId) || fleet[0];
    if (prb) ui.selectedProbeId = prb.id;
    const eP = E.bodyHelio("Earth", ui.st.nowS).p;
    const pS = prb ? E.objHelio(prb.orbit, ui.st.nowS) : { p:[0,0,0], v:[0,0,0] };
    const lt = prb ? E.vDist(eP, pS.p) / E.C_KM_S : 0;

    ws.innerHTML = `
      <section class="panel c-green">
        <div class="panel-head"><span>FLIGHT // AGENCY FLEET (${fleet.length})</span></div>
        <div class="panel-body" id="flt-list"></div>
      </section>
      <div class="stack">
        <section class="panel c-cyan" style="flex:1.1;">
          <div class="panel-head"><span>LIGHT-TIME TELEMETRY & AUTONOMOUS FLIGHT RULES</span></div>
          <div class="panel-body">
            ${prb ? `
            <div style="font-size:15px;font-weight:800;color:var(--amber);margin-bottom:8px;">ACTIVE VEHICLE: ${prb.designation} (${prb.kind})</div>
            <div class="kv">
              <div class="k">1-WAY LIGHT-TIME</div><div class="c-cyn">${lt.toFixed(2)} s (${(lt/60).toFixed(2)} min) · RTT ${(lt*2).toFixed(2)} s</div>
              <div class="k">CONFIRMED ORBIT</div><div>${E.BODIES[prb.orbit.parent].name} · a=${Math.round(prb.orbit.a).toLocaleString()} km · v=${E.vLen(pS.v).toFixed(2)} km/s</div>
            </div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100,(prb.dv||0)/150)}%;background:var(--green);"></div><div class="bar-txt">PROPELLANT DELTA-V: ${Math.round(prb.dv||0)} m/s</div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${prb.health}%;background:var(--cyan);"></div><div class="bar-txt">BUS INTEGRITY: ${Math.round(prb.health)}%</div></div>
            <div class="c-amb" style="margin:10px 0 6px;font-weight:700;">ARMED AUTONOMOUS FLIGHT RULES (EXECUTE OFFLINE):</div>
            <div id="auto-rules" style="display:flex;flex-direction:column;gap:4px;margin-bottom:10px;"></div>
            <div class="toolbar">
              <button class="btn amber" id="fl-trj">PLOT TRANSFER IN TRAJECT</button>
              <button class="btn green" id="fl-coop">LINK WITH RIVAL PLAYER PROBE</button>
            </div>` : "No active spacecraft."}
          </div>
        </section>
        <section class="panel c-amber" style="flex:0.9;">
          <div class="panel-head"><span>REAL-TIME OFFLINE TRANSFER QUEUE</span></div>
          <div class="panel-body" id="flt-tr"></div>
        </section>
      </div>`;

    const flist = document.getElementById("flt-list");
    for (const f of fleet) {
      const div = document.createElement("div");
      div.className = "ev-row";
      div.style.borderColor = f.id === ui.selectedProbeId ? "var(--green)" : "var(--border)";
      div.style.cursor = "pointer";
      div.innerHTML = `<div class="h c-grn">${f.designation} [${f.kind}] · ${E.BODIES[f.orbit.parent].name}</div><div class="d">a=${Math.round(f.orbit.a).toLocaleString()} km · dv=${Math.round(f.dv||0)} m/s · Relay: ${f.isRelay?"ACTIVE":"NONE"}</div>`;
      div.onclick = () => { ui.selectedProbeId = f.id; ui.selectedObjId = f.id; renderAll(); };
      flist.appendChild(div);
    }
    const rulesEl = document.getElementById("auto-rules");
    if (rulesEl) {
      for (const [k, txt] of [["capture","AUTO_CAPTURE_BURN -- Orbit insertion on planetary SOI arrival"],["survey","AUTO_SURVEY_ON_ARRIVAL -- Spectral & optical scan at rendezvous"],["minePt","AUTO_MINE_AND_FLAG_PLATINUM -- Flag metallic ore >= 100 ppm Pt"],["evade","AUTO_EVADE_CONJUNCTION -- 12 m/s burn if debris miss < 5 km"],["safeMode","AUTO_LOW_POWER_SAFE_MODE -- Protect 20 Wh reserve in eclipse"]]) {
        const lbl = document.createElement("label");
        lbl.style.cursor = "pointer";
        lbl.innerHTML = `<input type="checkbox" ${ui.autonomy[k]?"checked":""}> <span class="c-grn">${txt}</span>`;
        lbl.querySelector("input").onchange = ev => { ui.autonomy[k] = ev.target.checked; };
        rulesEl.appendChild(lbl);
      }
      document.getElementById("fl-trj").onclick = () => { ui.app = "traject"; renderAll(); };
      document.getElementById("fl-coop").onclick = () => {
        const riv = ui.st.objects.find(o => o.alive && o.kind === "PRB" && o.owner !== ui.st.agency.id);
        if (riv) {
          const rLt = E.vDist(eP, E.objHelio(riv.orbit, ui.st.nowS).p) / E.C_KM_S;
          ui.st.agency.funds += 40000; saveState();
          setMsg(`Linked with ${riv.designation} (${riv.owner}), 1-way LT ${rLt.toFixed(1)} s. Shared telemetry (+$40k).`);
          renderAll();
        }
      };
    }
    const trEl = document.getElementById("flt-tr");
    trEl.innerHTML = ui.st.transfers.length === 0 ? `<div class="c-dim">No active transfers. Use 4:TRAJECT to plot a Lunar, Mars, Belt, or Jupiter flight.</div>` :
      ui.st.transfers.map(tr => {
        const remD = Math.max(0, (tr.arriveS - ui.st.nowS) / E.DAY_S);
        const pct = tr.completed ? 100 : Math.min(100, Math.max(2, (1 - remD / Math.max(0.1, (tr.arriveS-tr.departS)/E.DAY_S))*100));
        return `<div class="bar-wrap"><div class="bar-fill" style="width:${pct}%;background:${tr.completed?"var(--green)":"var(--amber)"}"></div><div class="bar-txt">TR#${tr.id} Probe #${tr.probeId} -> ${E.BODIES[tr.destBody].name} (${tr.completed?"ARRIVED":`ETA ${remD.toFixed(1)}d`} | dv ${Math.round(tr.dv1)}+${Math.round(tr.dv2)} m/s)</div></div>`;
      }).join("");
  }

  function renderTraject(ws) {
    ws.className = "workspace split-even";
    const dest = ui.trajectDest;
    const isLocal = dest === "Earth" || dest === "Moon";
    const parent = isLocal ? "Earth" : "Sun";
    const r1 = isLocal ? 6820 : E.BODIES.Earth.orbit.a;
    const r2 = dest === "Earth" ? 42164 : (dest === "Moon" ? 384400 : E.BODIES[dest].orbit.a);
    const plan = E.hohmann(parent, r1, r2);
    const prb = findObj(ui.selectedProbeId);
    const canCap = prb && (prb.dv||0) >= plan.total;
    const canFly = prb && (prb.dv||0) >= plan.dv1;

    ws.innerHTML = `
      <section class="panel c-amber">
        <div class="panel-head"><span>TRAJECT // HOHMANN & PATCHED-CONIC TRANSFER VISUALIZER</span></div>
        <div class="panel-body" style="display:flex;flex-direction:column;"><canvas class="radar" id="trj-canvas"></canvas></div>
      </section>
      <section class="panel c-cyan">
        <div class="panel-head"><span>TRANSFER PARAMETERS & PROPELLANT CHECK</span></div>
        <div class="panel-body">
          <div class="c-amb" style="margin-bottom:6px;font-weight:700;">SELECT DESTINATION:</div>
          <div class="toolbar" id="trj-dests"></div>
          <div class="kv" style="margin-top:10px;">
            <div class="k">DEPARTURE (DV1)</div><div class="c-cyn">${plan.dv1.toFixed(1)} m/s</div>
            <div class="k">CAPTURE (DV2)</div><div class="c-grn">${plan.dv2.toFixed(1)} m/s</div>
            <div class="k">TOTAL DELTA-V</div><div class="c-amb">${plan.total.toFixed(1)} m/s</div>
            <div class="k">TRANSFER SEMI-MAJ</div><div>${Math.round(plan.aT).toLocaleString()} km (e=${plan.eT.toFixed(4)})</div>
            <div class="k">REAL-TIME TRANSIT</div><div>${(plan.tof/E.DAY_S).toFixed(1)} days (${(plan.tof/3600).toFixed(1)} hours)</div>
          </div>
          ${prb ? `
          <div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100,(prb.dv/Math.max(1,plan.total))*100)}%;background:${canCap?"var(--green)":(canFly?"var(--amber)":"var(--red)")}"></div>
          <div class="bar-txt">${prb.designation} BUDGET: ${Math.round(prb.dv)} / ${Math.round(plan.total)} m/s (${canCap?"CAPTURE VIABLE":(canFly?"FLYBY ONLY":"LAUNCH HIGHER-DV CRAFT IN 6:LAUNCH")})</div></div>
          <div class="toolbar">
            <button class="btn green solid" id="trj-cap">EXECUTE ORBIT CAPTURE</button>
            <button class="btn amber" id="trj-fly">EXECUTE FLYBY</button>
          </div>` : ""}
        </div>
      </section>`;

    const dbar = document.getElementById("trj-dests");
    for (const [b, l] of [["Earth","EARTH GEO"],["Moon","LUNA"],["Mars","MARS"],["Ceres","MAIN BELT"],["Jupiter","JUPITER"],["Saturn","SATURN"]]) {
      const btn = document.createElement("button");
      btn.className = "btn" + (dest === b ? " on" : ""); btn.textContent = l;
      btn.onclick = () => { ui.trajectDest = b; renderTraject(ws); };
      dbar.appendChild(btn);
    }
    const launchTr = (autoCapture) => {
      if (!prb) return;
      const need = autoCapture ? plan.total : plan.dv1;
      if (prb.dv < need) return setMsg(`Insufficient delta-v on ${prb.designation}: need ${Math.round(need)} m/s (design a Hall Ion craft in 6:LAUNCH!).`);
      prb.dv -= plan.dv1;
      ui.st.transfers.push({ id:ui.st.nextTransferId++, probeId:prb.id, destBody:dest, departS:ui.st.nowS, arriveS:ui.st.nowS + Math.round(plan.tof), dv1:plan.dv1, dv2:plan.dv2, autoCapture, completed:false });
      saveState();
      setMsg(`Transfer scheduled for ${prb.designation} -> ${E.BODIES[dest].name} (ETA ${(plan.tof/E.DAY_S).toFixed(1)} days).`);
      ui.app = "flight"; renderAll();
    };
    if (prb) {
      document.getElementById("trj-cap").onclick = () => launchTr(true);
      document.getElementById("trj-fly").onclick = () => launchTr(false);
    }

    const c = document.getElementById("trj-canvas");
    const w = c.width = c.clientWidth || 560, h = c.height = c.clientHeight || 520;
    const ctx = c.getContext("2d"), cx = w*0.5, cy = h*0.5;
    ctx.fillStyle = "#080c11"; ctx.fillRect(0, 0, w, h);
    const scale = Math.min(w, h) * 0.41 / Math.max(r1, r2);
    const p1 = Math.max(18, r1*scale), p2 = Math.max(30, r2*scale);
    ctx.fillStyle = parent==="Sun"?"#f4bc44":"#5cd6e8"; ctx.beginPath(); ctx.arc(cx, cy, 8, 0, Math.PI*2); ctx.fill();
    ctx.strokeStyle = "#5cd6e8"; ctx.beginPath(); ctx.arc(cx, cy, p1, 0, Math.PI*2); ctx.stroke();
    ctx.strokeStyle = "#66e294"; ctx.beginPath(); ctx.arc(cx, cy, p2, 0, Math.PI*2); ctx.stroke();
    const aPx = 0.5*(p1+p2), cOff = aPx - p1, bPx = Math.sqrt(Math.max(40, aPx*aPx - cOff*cOff));
    ctx.save(); ctx.setLineDash([6,5]); ctx.strokeStyle = "#f4bc44";
    ctx.beginPath(); ctx.ellipse(cx - cOff, cy, aPx, bPx, 0, 0, Math.PI*2); ctx.stroke(); ctx.restore();
    ctx.fillStyle = "#5cd6e8"; ctx.fillRect(cx+p1-4, cy-4, 8, 8); ctx.fillText("DEPART", cx+p1+8, cy+4);
    ctx.fillStyle = "#66e294"; ctx.fillRect(cx-p2-4, cy-4, 8, 8); ctx.fillText("CAPTURE", cx-p2-62, cy-8);
  }

  function renderSpectra(ws) {
    ws.className = "workspace split-cat";
    const obj = findObj(ui.selectedObjId) || ui.st.objects[0];
    const know = ui.st.knowledge[obj.id] || { level:0 };
    const profs = D.spectra || [];
    const prof = profs[obj.id % Math.max(1, profs.length)] || { band:"SWIR 1.5um", signature_code:"SPEC-001", diagnostic:"Nominal reflectance band.", value_mult:1.4 };

    ws.innerHTML = `
      <section class="panel c-purple">
        <div class="panel-head"><span>SPECTRA // OPTICAL REFLECTANCE & RF TRANSPONDER ANALYZER</span><span>${E.visibleName(ui.st, obj)} · ${prof.band}</span></div>
        <div class="panel-body">
          <canvas class="radar" id="spc-canvas" style="height:240px;margin-bottom:10px;"></canvas>
          <div class="c-amb" style="font-weight:700;margin-bottom:8px;">CLASS: ${know.level>=4 ? obj.spectral : "UNASSAYED -- RUN SPECTRAL ASSAY"} (${prof.value_mult}x VALUE)</div>
          ${know.level>=4 ? `
            <div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100,obj.assay.pt/2)}%;background:var(--green)"></div><div class="bar-txt">PLATINUM-GROUP METALS: ${obj.assay.pt.toFixed(1)} ppm</div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${obj.assay.h2o}%;background:var(--cyan)"></div><div class="bar-txt">WATER ICE / VOLATILES: ${obj.assay.h2o.toFixed(1)} %</div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${obj.assay.fe}%;background:var(--amber)"></div><div class="bar-txt">IRON-NICKEL / ALLOYS: ${obj.assay.fe.toFixed(1)} %</div></div>
            <div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100,obj.assay.ree/2)}%;background:var(--purple)"></div><div class="bar-txt">RARE EARTH ELEMENTS: ${obj.assay.ree.toFixed(1)} ppm</div></div>
            <div class="dossier-box"><b>ANALYST DIAGNOSTIC:</b> ${prof.diagnostic}</div>
          ` : `<div class="c-red" style="margin-bottom:10px;">[RAW UNCALIBRATED SPECTRUM — CLICK RUN SPECTRAL ASSAY BELOW TO DECODE]</div>`}
          <div class="toolbar">
            <button class="btn green solid" id="sp-run">RUN SPECTRAL ASSAY / CLASSIFY</button>
            <button class="btn amber" id="sp-sell">SELL SCIENCE PACKAGE (+$120k)</button>
            <button class="btn" id="sp-mine">EXTRACT ORE (24h MINE)</button>
          </div>
        </div>
      </section>
      <section class="panel c-cyan">
        <div class="panel-head"><span>SIGNAL & TRANSPONDER LIBRARY (${profs.length} PROFILES)</span></div>
        <div class="panel-body">${profs.slice(0,18).map(p => `<div class="ev-row"><div class="h c-amb">${p.signature_code} · <span class="c-cyn">${p.band}</span> (${p.value_mult}x)</div><div class="d">${p.diagnostic}</div></div>`).join("")}</div>
      </section>`;

    document.getElementById("sp-run").onclick = () => doAction("survey", obj.id);
    document.getElementById("sp-sell").onclick = () => { ui.st.agency.funds += 120000; ui.st.agency.scienceSold += 120000; saveState(); setMsg("Sold calibrated spectral science package (+$120k)."); renderAll(); };
    document.getElementById("sp-mine").onclick = () => doAction("service_mine", obj.id);

    const c = document.getElementById("spc-canvas");
    const w = c.width = c.clientWidth || 700, h = c.height = 240;
    const ctx = c.getContext("2d");
    ctx.fillStyle = "#080c11"; ctx.fillRect(0, 0, w, h);
    const bins = 64, bw = (w - 24) / bins;
    for (let b = 0; b < bins; b++) {
      let val = 24 + 14 * Math.sin(b*0.25 + obj.id);
      if (know.level >= 4) {
        if (b===18||b===19) val += obj.assay.pt * 0.9;
        if (b===34||b===35) val += obj.assay.h2o * 1.9;
        if (b===48||b===49) val += obj.assay.fe * 1.8;
        if (obj.transponder && (b===56||b===57)) val += 140;
      } else val = 18 + ((b*37 + obj.id*13) % 45);
      const bh = Math.min(h - 36, Math.max(8, val));
      ctx.fillStyle = know.level >= 4 ? (b>=54?"#66e294":(b>=30&&b<=38?"#5cd6e8":"#f4bc44")) : "#566a7f";
      ctx.fillRect(12 + b*bw, h - 22 - bh, Math.max(2, bw-2), bh);
    }
    ctx.fillStyle = "#7f97ae"; ctx.font = "11px monospace";
    ctx.fillText("0.4um UV           Pt-GROUP (0.9um)           H2O ICE (1.5um)           Fe-Ni (2.2um)           RF CARRIER", 14, h - 6);
  }

  function renderLaunch(ws) {
    ws.className = "workspace split-cat";
    const m = E.evalBlueprint(ui.st, ui.bp, ui.launchTarget);
    ws.innerHTML = `
      <section class="panel c-green">
        <div class="panel-head"><span>LAUNCH // MODULAR SPACECRAFT ASSEMBLY BAY (P.O.S. CERTIFIED)</span><span>FUNDS: ${fmtMoney(ui.st.agency.funds)}</span></div>
        <div class="panel-body">
          <div class="c-amb" style="margin-bottom:5px;font-weight:700;">1. BUS CHASSIS:</div>
          <div class="toolbar" id="lb-bar"></div>
          <div class="c-amb" style="margin:8px 0 5px;font-weight:700;">2. PROPULSION (TSIOLKOVSKY ISP):</div>
          <div class="toolbar" id="lp-bar"></div>
          <div class="c-amb" style="margin:8px 0 5px;font-weight:700;">3. PROPELLANT LOAD: ${ui.bp.propKg} kg</div>
          <div class="toolbar"><button class="btn" id="pm5">-500 kg</button><button class="btn" id="pm1">-100 kg</button><button class="btn" id="pp1">+100 kg</button><button class="btn" id="pp5">+500 kg</button></div>
          <div class="c-amb" style="margin:8px 0 5px;font-weight:700;">4. PAYLOAD INSTRUMENTS:</div>
          <div class="toolbar" id="li-bar"></div>
          <div class="c-amb" style="margin:8px 0 5px;font-weight:700;">5. LAUNCH VEHICLE:</div>
          <div class="toolbar" id="ll-bar"></div>
          <div class="bar-wrap" style="margin-top:10px;"><div class="bar-fill" style="width:${Math.min(100,(m.wet/m.maxCap)*100)}%;background:${m.fits?"var(--green)":"var(--red)"}"></div><div class="bar-txt">WET MASS: ${m.wet} / ${m.maxCap} kg (DRY ${m.dry} kg) ${m.fits?"FITS FAIRING":"OVERWEIGHT!"}</div></div>
          <div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100,(m.dv/16000)*100)}%;background:var(--cyan)"></div><div class="bar-txt">TSIOLKOVSKY DELTA-V: ${Math.round(m.dv)} m/s (Isp ${m.isp} s)</div></div>
          <div style="margin:10px 0;">BASE COST: <b>${fmtMoney(m.baseCost)}</b> · SHARED RELAY DISCOUNT: <b class="c-grn">-${m.relayPct}% (${m.relayProv})</b> → FINAL: <b class="c-amb">${fmtMoney(m.finalCost)}</b></div>
          <button class="btn green solid" id="exec-launch" style="padding:10px 22px;font-size:13px;">DEPLOY ${ui.bp.name} TO EARTH LEO</button>
        </div>
      </section>
      <section class="panel c-cyan">
        <div class="panel-head"><span>BLUEPRINT READINESS</span></div>
        <div class="panel-body">
          <div class="kv">
            <div class="k">CALLSIGN</div><div class="c-amb">${ui.bp.name}</div>
            <div class="k">CAPABLE RANGE</div><div class="c-grn">${m.dv > 9000 ? "OUTER SOLAR SYSTEM (JUPITER / SATURN)" : (m.dv > 4500 ? "MARS / MAIN BELT" : "EARTH / LUNA")}</div>
            <div class="k">RELAY CAPABLE</div><div>${ui.bp.instruments.includes("RelayDish") ? "YES (24% PUBLIC RELAY)" : "STANDARD COMMS"}</div>
            <div class="k">INSTRUMENTS</div><div>${ui.bp.instruments.join(", ") || "NONE"}</div>
          </div>
          <div class="dossier-box c-dim">Precision Orbital Systems Assembly Spec: Every kilogram of payload trades against delta-v via the Tsiolkovsky rocket equation. Combine Hall Ion Drives with DeepSpace buses for 90-day Jupiter transfers.</div>
        </div>
      </section>`;

    const addGroup = (elId, items, cur, onPick, cls="") => {
      const el = document.getElementById(elId);
      for (const [k, l] of items) {
        const b = document.createElement("button");
        b.className = `btn ${cls}` + (cur === k ? " on" : ""); b.textContent = l;
        b.onclick = () => { onPick(k); renderLaunch(ws); };
        el.appendChild(b);
      }
    };
    addGroup("lb-bar",[["MicroSat","MICROSAT 180kg"],["Explorer","EXPLORER 620kg"],["DeepSpace","DEEPSPACE 1.4t"],["MiningRig","MINING RIG 2.6t"],["StationCore","STATION 6.5t"]], ui.bp.bus, v => ui.bp.bus = v);
    addGroup("lp-bar",[["Hydrazine","HYDRAZINE 230s"],["Biprop","BIPROP 320s"],["HallIon","HALL ION 2800s"],["NTR","NTR 850s"]], ui.bp.prop, v => ui.bp.prop = v, "green");
    addGroup("ll-bar",[["Small","SMALL LEO (1.2t/$1.4M)"],["Medium","MEDIUM GTO (5.5t/$3.2M)"],["Heavy","HEAVY INTERPLAN (18t/$6.8M)"]], ui.bp.launcher, v => ui.bp.launcher = v, "amber");
    const libar = document.getElementById("li-bar");
    for (const [k, l] of [["Optical","OPTICAL IMAGER"],["Radar","SYNTHETIC RADAR"],["MassSpec","MASS SPEC"],["Drill","MINING DRILL"],["ServiceArm","SERVICING ARM"],["SampleCap","SAMPLE CAPSULE"],["RelayDish","DEEP RELAY DISH"]]) {
      const has = ui.bp.instruments.includes(k);
      const b = document.createElement("button");
      b.className = "btn purple" + (has ? " on" : ""); b.textContent = l;
      b.onclick = () => {
        ui.bp.instruments = has ? ui.bp.instruments.filter(x => x !== k) : [...ui.bp.instruments, k];
        renderLaunch(ws);
      };
      libar.appendChild(b);
    }
    document.getElementById("pm5").onclick = () => { ui.bp.propKg = Math.max(0, ui.bp.propKg-500); renderLaunch(ws); };
    document.getElementById("pm1").onclick = () => { ui.bp.propKg = Math.max(0, ui.bp.propKg-100); renderLaunch(ws); };
    document.getElementById("pp1").onclick = () => { ui.bp.propKg = Math.min(12000, ui.bp.propKg+100); renderLaunch(ws); };
    document.getElementById("pp5").onclick = () => { ui.bp.propKg = Math.min(12000, ui.bp.propKg+500); renderLaunch(ws); };
    document.getElementById("exec-launch").onclick = () => {
      if (!m.fits) return setMsg("Cannot launch: spacecraft exceeds fairing payload limit.");
      if (ui.st.agency.funds < m.finalCost) return setMsg("Insufficient agency funds.");
      ui.st.agency.funds -= m.finalCost;
      const id = ui.st.nextId++;
      const isRel = ui.bp.instruments.includes("RelayDish");
      const name = `0RB1T-${id}`;
      ui.st.objects.push({
        id, designation:name, unid:`UNID-${String(id).padStart(4,"0")}`,
        kind: ui.bp.bus==="StationCore" ? "STN" : "PRB", trueKind: ui.bp.bus==="StationCore" ? "STN" : "PRB",
        orbit:{ parent:"Earth", a:6820, e:0.002, i:28.5*E.DEG2RAD, lan:0.3, argp:0, m0:0, epoch:ui.st.nowS },
        mass:m.wet, radiusM:4.5, spectral:"A-Type (Al-Ti Spacecraft Alloy)", assay:{pt:0,fe:20,h2o:0,ree:10,salvage:0},
        health:100, owner:ui.st.agency.id, isRelay:isRel, relayDisc:isRel?24:0, relayRange:isRel?1e9:5e5,
        modules:{hab:1,fuel:1,solar:1,comms:1,refinery:0,shipyard:0,lab:0,supply:100},
        transponder:`0RB1T-${id}`, dv:m.dv, alive:true
      });
      ui.st.knowledge[id] = { level:4, sigma:0.02, obsCnt:1, cat:true, lastObs:ui.st.nowS };
      ui.selectedProbeId = id; ui.selectedObjId = id;
      saveState();
      setMsg(`Launched ${name} into Earth LEO (dv ${Math.round(m.dv)} m/s, paid ${fmtMoney(m.finalCost)}).`);
      ui.app = "flight"; renderAll();
    };
  }

  function renderNetwork(ws) {
    ws.className = "workspace split-even";
    const eP = E.bodyHelio("Earth", ui.st.nowS).p;
    const rel = E.bestRelayDiscount(ui.st, "Jupiter");
    const relays = ui.st.objects.filter(o => o.alive && o.isRelay);
    ws.innerHTML = `
      <section class="panel c-cyan">
        <div class="panel-head"><span>NETWORK // GROUND STATIONS & LIVE SPEED-OF-LIGHT LATENCY</span></div>
        <div class="panel-body">
          <div class="c-amb" style="font-weight:700;margin-bottom:6px;">AGENCY GROUND STATIONS:</div>
          ${ui.st.agency.groundStations.map(g => `<div class="c-grn" style="margin-bottom:8px;">[GND] ${g.name} · Lon ${g.lon}° · Dish ${g.dishM}m · Radar ${(g.rangeKm/1000).toFixed(0)}k km</div>`).join("")}
          <div class="c-amb" style="font-weight:700;margin:10px 0 6px;">LIVE 1-WAY LIGHT-TIME FROM EARTH (c = 299,792 km/s):</div>
          ${["Moon","Venus","Mars","Ceres","Jupiter","Saturn","Uranus","Neptune"].map(bid => {
            const bp = E.bodyHelio(bid, ui.st.nowS).p, dist = E.vDist(eP, bp), lt = dist / E.C_KM_S;
            return `<div class="bar-wrap"><div class="bar-fill" style="width:${Math.min(100, (lt/16000)*100)}%;background:var(--cyan)"></div><div class="bar-txt">${E.BODIES[bid].name.padEnd(8)} ${(dist/E.AU_KM).toFixed(3)} AU · 1-Way ${lt.toFixed(1)}s (${(lt/60).toFixed(1)} min) · RTT ${(lt/30).toFixed(1)} min</div></div>`;
          }).join("")}
          <div class="c-grn" style="margin:12px 0 8px;font-weight:700;">BEST DEEP-SPACE RELAY DISCOUNT: ${rel.pct}% (VIA ${rel.provider})</div>
          <button class="btn amber" id="net-deploy">SIMULATE PARTNER AGENCY DEPLOYING JUPITER RELAY (38%)</button>
        </div>
      </section>
      <section class="panel c-green">
        <div class="panel-head"><span>ACTIVE PUBLIC & AGENCY RELAY DIRECTORY (${relays.length})</span></div>
        <div class="panel-body">
          <table class="tbl"><thead><tr><th>RELAY</th><th>OWNER</th><th>ZONE</th><th>DISCOUNT</th></tr></thead>
          <tbody>${relays.slice(0,32).map(r => `<tr><td class="${r.owner===ui.st.agency.id?"c-grn":"c-cyn"}">${r.designation}</td><td>${r.owner}</td><td>${E.BODIES[r.orbit.parent].name}</td><td class="c-amb">${r.relayDisc}%</td></tr>`).join("")}</tbody></table>
        </div>
      </section>`;
    document.getElementById("net-deploy").onclick = () => {
      const id = ui.st.nextId++;
      ui.st.objects.push({
        id, designation:`COOP-JOVE-REL-${id}`, unid:`UNID-${id}`, kind:"PRB", trueKind:"PRB",
        orbit:{parent:"Jupiter",a:920000,e:0.01,i:0.03,lan:0,argp:0,m0:0,epoch:ui.st.nowS},
        mass:1850, radiusM:6, spectral:"A-Type (Al-Ti Spacecraft Alloy)", assay:{pt:0,fe:20,h2o:0,ree:10,salvage:0},
        health:100, owner:"COOP-PARTNER", isRelay:true, relayDisc:38, relayRange:1.2e9, transponder:`PUB-REL-${id}`, dv:1200, alive:true
      });
      E.pushEvent(ui.st, ui.st.nowS, "RELAY", id, `COOP-PARTNER brought COOP-JOVE-REL-${id} online (38% mission savings)`, "Public deep-space relay active around Jupiter.");
      saveState();
      setMsg("Another player brought a Jupiter relay online — your mission launch costs just dropped by 38%!");
      renderAll();
    };
  }

  function renderAgency(ws) {
    ws.className = "workspace split-flt";
    const stns = ui.st.objects.filter(o => o.alive && o.kind === "STN");
    ws.innerHTML = `
      <div class="stack">
        <section class="panel c-green">
          <div class="panel-head"><span>AGENCY // FINANCES & PERSONNEL</span></div>
          <div class="panel-body">
            <div style="font-size:15px;font-weight:800;color:var(--amber);margin-bottom:8px;">${ui.st.agency.name} [${ui.st.agency.id}]</div>
            <div class="kv">
              <div class="k">TREASURY</div><div class="c-grn" style="font-weight:700;">${fmtMoney(ui.st.agency.funds)}</div>
              <div class="k">DAILY BURN</div><div class="c-red">-${fmtMoney(ui.st.agency.dailyBurn)} / day</div>
              <div class="k">SCIENCE SOLD</div><div class="c-cyn">${fmtMoney(ui.st.agency.scienceSold)}</div>
              <div class="k">ORE REVENUE</div><div class="c-amb">${fmtMoney(ui.st.agency.oreRevenue)}</div>
            </div>
            <div id="staff-list"></div>
          </div>
        </section>
        <section class="panel c-cyan">
          <div class="panel-head"><span>ORBITAL STATIONS (${stns.length})</span></div>
          <div class="panel-body">
            ${stns.slice(0,8).map(s => `<div style="margin-bottom:4px;" class="${s.owner===ui.st.agency.id?"c-grn":""}">${s.designation.padEnd(17)} ${E.BODIES[s.orbit.parent].name.padEnd(7)} H:${s.modules.hab} F:${s.modules.fuel} R:${s.modules.refinery} Sup:${s.modules.supply}%</div>`).join("")}
            <div class="toolbar" style="margin-top:10px;">
              <button class="btn" id="ag-build-stn">BUILD LEO STATION ($2M)</button>
              <button class="btn amber" id="ag-exp-stn">EXPAND REFINERY</button>
            </div>
          </div>
        </section>
      </div>
      <section class="panel c-amber">
        <div class="panel-head"><span>GOVERNMENT & COMMERCIAL CONTRACT BOARD</span></div>
        <div class="panel-body" id="ctr-list"></div>
      </section>`;

    const sl = document.getElementById("staff-list");
    for (const [k, lbl] of [["flight","Flight Dynamics"],["comms","Deep Space Comms"],["spectra","Spectroscopy"],["prop","Propulsion Eng"],["autonomy","Autonomy Systems"]]) {
      const row = document.createElement("div");
      row.style.cssText = "display:flex;justify-content:space-between;align-items:center;margin-bottom:5px;";
      row.innerHTML = `<span>${lbl}: <b>${ui.st.agency.staff[k]}</b></span><button class="btn green">HIRE +1 ($250k)</button>`;
      row.querySelector("button").onclick = () => {
        if (ui.st.agency.funds < 250000) return setMsg("Insufficient funds to hire staff.");
        ui.st.agency.funds -= 250000; ui.st.agency.staff[k] += 1; ui.st.agency.dailyBurn += 8000;
        saveState(); setMsg(`Hired +1 ${lbl} engineer.`); renderAll();
      };
      sl.appendChild(row);
    }
    document.getElementById("ag-build-stn").onclick = () => {
      if (ui.st.agency.funds < 2000000) return setMsg("Need $2.0M to construct a new LEO station.");
      ui.st.agency.funds -= 2000000;
      const id = ui.st.nextId++;
      ui.st.objects.push({
        id, designation:`STN-0RB1T-${id}`, unid:`UNID-${id}`, kind:"STN", trueKind:"STN",
        orbit:{parent:"Earth",a:7020,e:0.001,i:28.5*E.DEG2RAD,lan:0.4,argp:0,m0:0,epoch:ui.st.nowS},
        mass:180000, radiusM:32, spectral:"A-Type (Al-Ti Spacecraft Alloy)", assay:{pt:0,fe:30,h2o:0,ree:10,salvage:0},
        health:100, owner:ui.st.agency.id, isRelay:true, relayDisc:20, relayRange:4e8,
        modules:{hab:1,fuel:1,solar:1,comms:1,refinery:0,shipyard:0,lab:0,supply:100}, transponder:`STN-${id}`, alive:true
      });
      E.pushEvent(ui.st, ui.st.nowS, "STATION", id, `Orbital station constructed: STN-0RB1T-${id}`, "Core Hab + Solar + Comms hub online in Earth LEO.");
      saveState(); setMsg(`Constructed station STN-0RB1T-${id}!`); renderAll();
    };
    document.getElementById("ag-exp-stn").onclick = () => {
      const mine = ui.st.objects.find(o => o.alive && o.kind === "STN" && o.owner === ui.st.agency.id);
      if (!mine) return setMsg("No owned station to expand.");
      mine.modules.refinery += 1; mine.modules.supply = 100; saveState();
      setMsg(`Supplied ${mine.designation} and installed Ore Refinery module #${mine.modules.refinery}.`);
      renderAll();
    };
    const cl = document.getElementById("ctr-list");
    for (const c of ui.st.agency.contracts) {
      const d = document.createElement("div");
      d.className = "ev-row";
      d.style.borderColor = c.completed ? "var(--green)" : (c.accepted ? "var(--cyan)" : "var(--border)");
      d.innerHTML = `<div class="h c-amb">#${c.id} ${c.title} <span class="c-dim">[${c.client}]</span></div><div style="margin:3px 0;">${c.brief}</div><div style="display:flex;justify-content:space-between;align-items:center;"><span class="c-grn">REWARD: ${fmtMoney(c.reward)} · TARGET #${c.targetId} · ${c.completed?"PAID":(c.accepted?"ACTIVE":"OPEN")}</span>${!c.completed?`<button class="btn ${c.accepted?"green solid":""}">${c.accepted?"COMPLETE & CLAIM":"ACCEPT CONTRACT"}</button>`:""}</div>`;
      const b = d.querySelector("button");
      if (b) b.onclick = () => {
        if (!c.accepted) { c.accepted = true; ui.selectedObjId = c.targetId; setMsg(`Accepted contract #${c.id}: ${c.title}.`); }
        else { c.completed = true; ui.st.agency.funds += c.reward; E.pushEvent(ui.st, ui.st.nowS, "CONTRACT", c.targetId, `Contract paid: ${c.title} (+${fmtMoney(c.reward)})`, c.brief); setMsg(`Contract #${c.id} completed! Paid +${fmtMoney(c.reward)}.`); }
        saveState(); renderAll();
      };
      cl.appendChild(d);
    }
  }

  function renderArchive(ws) {
    ws.className = "workspace split-cat";
    const rivals = D.rival_agencies || [];
    ws.innerHTML = `
      <section class="panel c-amber">
        <div class="panel-head"><span>ARCHIVE // UNSCRIPTED OVERNIGHT EVENT LOG & MISSION RECORDS</span><span>${ui.st.events.length} EVENTS</span></div>
        <div class="panel-body">
          ${ui.st.events.length === 0 ? `<div class="c-dim">No unscripted events yet. Click <b>+12H OVERNIGHT</b> or <b>+90D</b> above to simulate overnight collisions, planetary gravity perturbations, and deep-space arrivals.</div>` :
            ui.st.events.slice().reverse().map(ev =>
              `<div class="ev-row"><div class="h ${ev.kind==="COLLISION"?"c-red":(ev.kind==="PLATINUM"||ev.kind==="ARRIVAL"?"c-grn":"c-amb")}">EV#${String(ev.seq).padStart(3,"0")} · T+${Math.floor((ev.occurredS-ui.st.epoch)/86400)}d · [${ev.kind}] ${ev.headline}</div><div class="d">${ev.detail}</div></div>`
            ).join("")}
        </div>
      </section>
      <section class="panel c-cyan">
        <div class="panel-head"><span>KNOWN SPACE AGENCIES & RELAY CONSORTIA (0RB1T.DEV)</span></div>
        <div class="panel-body">${rivals.map(r => `<div class="ev-row"><div class="h c-amb">${r.callsign} · <span class="c-text">${r.full_name}</span></div><div class="c-cyn" style="font-size:11px;">Focus: ${r.specialty}</div><div class="d">Relay: ${r.relay_policy}</div></div>`).join("")}</div>
      </section>`;
  }

  function renderAll() {
    updateHeader();
    renderDock();
    setMsg(ui.msg);
    const ws = document.getElementById("workspace");
    if (ui.app === "track") renderTrack(ws);
    else if (ui.app === "catlog") renderCatlog(ws);
    else if (ui.app === "flight") renderFlight(ws);
    else if (ui.app === "traject") renderTraject(ws);
    else if (ui.app === "spectra") renderSpectra(ws);
    else if (ui.app === "launch") renderLaunch(ws);
    else if (ui.app === "network") renderNetwork(ws);
    else if (ui.app === "agency") renderAgency(ws);
    else renderArchive(ws);
  }

  document.getElementById("btn-step-1h").onclick = () => { E.advanceUniverse(ui.st, ui.st.nowS + 3600); saveState(); setMsg("Advanced Solar System +1 hour."); renderAll(); };
  document.getElementById("btn-step-12h").onclick = () => { E.advanceUniverse(ui.st, ui.st.nowS + 12*3600); saveState(); setMsg(`Simulated +12h overnight (${ui.st.events.length} unscripted events logged).`); renderAll(); };
  document.getElementById("btn-step-90d").onclick = () => { E.advanceUniverse(ui.st, ui.st.nowS + 90*86400); saveState(); setMsg(`Simulated +90 days (3 months). Active tracks: ${ui.st.objects.filter(o=>o.alive).length}.`); renderAll(); };
  document.getElementById("btn-reset").onclick = () => { localStorage.removeItem(SAVE_KEY); ui.st = E.seedState(2026); saveState(); setMsg("Fresh Solar System universe seeded (1,540 objects)."); renderAll(); };

  window.addEventListener("keydown", ev => {
    if (ev.target && (ev.target.tagName === "INPUT" || ev.target.tagName === "TEXTAREA")) return;
    const idx = parseInt(ev.key, 10) - 1;
    if (idx >= 0 && idx < APPS.length) { ui.app = APPS[idx].id; location.hash = ui.app; renderAll(); }
  });
  window.addEventListener("resize", () => { if (ui.app === "track" || ui.app === "traject" || ui.app === "spectra") renderAll(); });

  // Live 1 Hz real-time tick so the universe literally never stops while open!
  setInterval(() => {
    ui.st.nowS += 1;
    updateHeader();
    if (ui.app === "track") drawTrackCanvas();
  }, 1000);

  renderAll();
})();
