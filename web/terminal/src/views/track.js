// 0RB1T v6 — TRACK View (Interactive 3D Viewport + Live Odin Target Inspector + Real-Sky + Watchlist)

import { escHtml, fmtDur, fmtMoney, formatDossierHtml, gTerm, plainRoleSentence } from "../format.js";
import { bindViewportControls, exitFocus, focusObject, focusRealObject, PRESETS, setPreset, zoomByFactor } from "../viewport3d.js";

export function buildViewportHtml(ui, snap) {
  const rsActive = ui.realSkyMode !== "OFF";
  const presets = Object.entries(PRESETS).map(([k, p]) =>
    `<button class="btn sm ${ui.cam.preset === k && !ui.cam.focusObjId && !ui.cam.focusRealId ? "on" : ""}" data-preset="${k}" type="button">${p.label}</button>`
  ).join("");

  const realJumps = rsActive ? `
    <span style="width:1px;background:var(--rule);margin:0 2px;"></span>
    <button class="btn sm ${ui.selectedRealId === "NORAD-25544" ? "on" : ""}" data-rjump="NORAD-25544" type="button" style="border-color:#3cb4d8;color:#6fd4ff;">ISS</button>
    <button class="btn sm ${ui.selectedRealId === "NORAD-48274" ? "on" : ""}" data-rjump="NORAD-48274" type="button" style="border-color:#3cb4d8;color:#6fd4ff;">TIANGONG</button>
    <button class="btn sm ${ui.selectedRealId === "NORAD-20580" ? "on" : ""}" data-rjump="NORAD-20580" type="button" style="border-color:#3cb4d8;color:#6fd4ff;">HUBBLE</button>
    <button class="btn sm ${ui.selectedRealId === "NORAD-50463" ? "on" : ""}" data-rjump="NORAD-50463" type="button" style="border-color:#3cb4d8;color:#6fd4ff;">JWST L2</button>
    <button class="btn sm ${ui.selectedRealId === "JPL-99942" ? "on" : ""}" data-rjump="JPL-99942" type="button" style="border-color:var(--signal);color:var(--signal);">APOPHIS</button>` : "";

  const focused = ui.cam.focusObjId != null || ui.cam.focusRealId != null;
  const focusLabel = ui.cam.focusRealId
    ? `REAL · ${ui.cam.focusRealId}`
    : (ui.cam.focusObjId != null ? `FOLLOW · #${ui.cam.focusObjId}` : (PRESETS[ui.cam.preset]?.label || "EARTH LEO"));

  return `
    <div class="vp-wrap">
      <canvas class="space-canvas" id="track-canvas"></canvas>
      <div class="vp-hud-top">
        <div class="vp-title" id="vp-title-bar">0RB1T 3D <span class="slash">/</span> ${escHtml(focusLabel)}${ui.realSkyMode !== "OFF" ? ` <span class="slash">/</span> <span class="realsky-tag">REAL SKY: ${ui.realSkyMode}</span>` : ""}</div>
        <div class="vp-controls" id="vp-controls-bar">
          ${focused ? `<button class="btn sm signal" id="vp-exit-focus" type="button">EXIT FOLLOW</button>` : ""}
          <button class="btn sm ${ui.cam.orbitsOn ? "on" : ""}" id="vp-orbits" type="button">ORBITS</button>
          <button class="btn sm ${ui.cam.gridOn ? "on" : ""}" id="vp-grid" type="button">GRID</button>
          <button class="btn sm" id="vp-reset-cam" type="button">RESET</button>
        </div>
      </div>
      <div class="vp-views" id="vp-views-bar">${presets}</div>
      <div class="vp-real-mode" id="vp-real-bar" title="Live CelesTrak/NASA ISS, Hubble, JWST &amp; NEOs"><span>REAL SKY</span>${["OFF", "OVERLAY", "ONLY"].map(mode => `<button class="btn sm ${ui.realSkyMode === mode ? "on" : ""}" data-rsmode="${mode}" type="button">${mode}</button>`).join("")}${realJumps || `<span class="dim">Live CelesTrak/NASA ISS, Hubble, JWST &amp; NEOs</span>`}</div>
      <div class="vp-gesture-hint">Drag: Orbit · Wheel/Pinch: Zoom · Click: Select</div>
      <div class="vp-quickbar" id="vp-quickbar"></div>
      <div class="vp-zoom-pad">
        <button class="btn" id="vp-zoom-in" type="button" title="Zoom in">+</button>
        <button class="btn" id="vp-zoom-out" type="button" title="Zoom out">−</button>
      </div>
    </div>
    <div class="vp-legend">
      <div id="vp-legend-left"><span class="leg-fix">■</span> FLEET / SAT · <span class="leg-pred">◆</span> UNID / DERELICT${rsActive ? ` · <span class="realsky-tag">◇</span> REAL SKY (UTC)` : ""}</div>
      <div id="vp-scale-note">KP ${snap.weather.kp.toFixed(1)} · F10.7 ${snap.weather.f107.toFixed(0)} SFU · ${snap.weather.stormActive ? "SOLAR STORM" : "NOMINAL"}</div>
    </div>`;
}

export function updateViewportBar(root, ctx) {
  const { ui, core, actions } = ctx;
  const snap = core.getSnapshot();
  const rsActive = ui.realSkyMode !== "OFF";
  const focused = ui.cam.focusObjId != null || ui.cam.focusRealId != null;
  const focusLabel = ui.cam.focusRealId
    ? `REAL · ${ui.cam.focusRealId}`
    : (ui.cam.focusObjId != null ? `FOLLOW · #${ui.cam.focusObjId}` : (PRESETS[ui.cam.preset]?.label || "EARTH LEO"));

  const titleEl = root.querySelector("#vp-title-bar");
  if (titleEl) {
    titleEl.innerHTML = `0RB1T 3D <span class="slash">/</span> ${escHtml(focusLabel)}${rsActive ? ` <span class="slash">/</span> <span class="realsky-tag">REAL SKY: ${ui.realSkyMode}</span>` : ""}`;
  }
  const ctrlBar = root.querySelector("#vp-controls-bar");
  if (ctrlBar) {
    let exitBtn = ctrlBar.querySelector("#vp-exit-focus");
    if (focused && !exitBtn) {
      exitBtn = document.createElement("button");
      exitBtn.className = "btn sm signal";
      exitBtn.id = "vp-exit-focus";
      exitBtn.type = "button";
      exitBtn.textContent = "EXIT FOLLOW";
      exitBtn.onclick = () => { actions.playClick(); exitFocus(ui.cam); actions.render(); };
      ctrlBar.prepend(exitBtn);
    } else if (!focused && exitBtn) {
      exitBtn.remove();
    }
    const orbBtn = ctrlBar.querySelector("#vp-orbits");
    if (orbBtn) orbBtn.classList.toggle("on", Boolean(ui.cam.orbitsOn));
    const grdBtn = ctrlBar.querySelector("#vp-grid");
    if (grdBtn) grdBtn.classList.toggle("on", Boolean(ui.cam.gridOn));
  }
  root.querySelectorAll("#vp-views-bar [data-preset]").forEach(btn => {
    btn.classList.toggle("on", ui.cam.preset === btn.dataset.preset && !ui.cam.focusObjId && !ui.cam.focusRealId);
  });
  const realBar = root.querySelector("#vp-real-bar");
  const realSig = `${ui.realSkyMode}|${ui.selectedRealId || ""}`;
  if (realBar && realBar.dataset.sig !== realSig) {
    realBar.dataset.sig = realSig;
    const realJumps = rsActive ? `
      <span style="width:1px;background:var(--rule);margin:0 2px;"></span>
      <button class="btn sm ${ui.selectedRealId === "NORAD-25544" ? "on" : ""}" data-rjump="NORAD-25544" type="button" style="border-color:#3cb4d8;color:#6fd4ff;">ISS</button>
      <button class="btn sm ${ui.selectedRealId === "NORAD-48274" ? "on" : ""}" data-rjump="NORAD-48274" type="button" style="border-color:#3cb4d8;color:#6fd4ff;">TIANGONG</button>
      <button class="btn sm ${ui.selectedRealId === "NORAD-20580" ? "on" : ""}" data-rjump="NORAD-20580" type="button" style="border-color:#3cb4d8;color:#6fd4ff;">HUBBLE</button>
      <button class="btn sm ${ui.selectedRealId === "NORAD-50463" ? "on" : ""}" data-rjump="NORAD-50463" type="button" style="border-color:#3cb4d8;color:#6fd4ff;">JWST L2</button>
      <button class="btn sm ${ui.selectedRealId === "JPL-99942" ? "on" : ""}" data-rjump="JPL-99942" type="button" style="border-color:var(--signal);color:var(--signal);">APOPHIS</button>` : "";
    realBar.innerHTML = `<span>REAL SKY</span>${["OFF", "OVERLAY", "ONLY"].map(mode => `<button class="btn sm ${ui.realSkyMode === mode ? "on" : ""}" data-rsmode="${mode}" type="button">${mode}</button>`).join("")}${realJumps || `<span class="dim">Live CelesTrak/NASA ISS, Hubble, JWST &amp; NEOs</span>`}`;
    realBar.querySelectorAll("[data-rsmode]").forEach(btn => {
      btn.onclick = () => {
        const mode = btn.dataset.rsmode;
        if (actions.setRealSkyMode) actions.setRealSkyMode(mode);
        else { ui.realSkyMode = mode; try { localStorage.setItem("0rb1t_realsky_mode_v5", mode); } catch (_) {} actions.render(); }
      };
    });
    realBar.querySelectorAll("[data-rjump]").forEach(btn => {
      btn.onclick = () => {
        actions.playLock();
        const ro = core.getRealSkyById(btn.dataset.rjump);
        if (ro) {
          ui.selectedRealId = ro.id;
          focusRealObject(ui.cam, ro);
          actions.render();
        }
      };
    });
  }
  const legLeft = root.querySelector("#vp-legend-left");
  if (legLeft) {
    legLeft.innerHTML = `<span class="leg-fix">■</span> FLEET / SAT · <span class="leg-pred">◆</span> UNID / DERELICT${rsActive ? ` · <span class="realsky-tag">◇</span> REAL SKY (UTC)` : ""}`;
  }
  const scaleNote = root.querySelector("#vp-scale-note");
  if (scaleNote) {
    scaleNote.textContent = `KP ${snap.weather.kp.toFixed(1)} · F10.7 ${snap.weather.f107.toFixed(0)} SFU · ${snap.weather.stormActive ? "SOLAR STORM" : "NOMINAL"}`;
  }
  renderQuickbar(root, ctx);
}

export function bindViewportBar(root, ctx) {
  const { ui, core, actions } = ctx;
  const canvas = root.querySelector("#track-canvas");
  const bodies = core.getBodies();

  bindViewportControls(canvas, ui.cam, {
    onSelect: id => { actions.playClick(); actions.selectObject(id); },
    onFocus: id => { actions.playLock(); actions.focusObject(id); },
    onSelectReal: id => { actions.playClick(); actions.selectRealObject(id); },
    onFocusReal: id => { actions.playLock(); actions.focusRealObject(id); },
    onSelectBody: () => { actions.playClick(); actions.render(); },
  });

  root.querySelectorAll("[data-rsmode]").forEach(btn => {
    btn.onclick = () => {
      const mode = btn.dataset.rsmode;
      if (actions.setRealSkyMode) actions.setRealSkyMode(mode);
      else { ui.realSkyMode = mode; try { localStorage.setItem("0rb1t_realsky_mode_v5", mode); } catch (_) {} actions.render(); }
    };
  });

  root.querySelectorAll("[data-preset]").forEach(btn => {
    btn.onclick = () => {
      actions.playClick();
      setPreset(ui.cam, btn.dataset.preset);
      actions.render();
    };
  });

  root.querySelectorAll("[data-rjump]").forEach(btn => {
    btn.onclick = () => {
      actions.playLock();
      const ro = core.getRealSkyById(btn.dataset.rjump);
      if (ro) {
        ui.selectedRealId = ro.id;
        focusRealObject(ui.cam, ro);
        actions.render();
      }
    };
  });

  const ex = root.querySelector("#vp-exit-focus");
  if (ex) ex.onclick = () => { actions.playClick(); exitFocus(ui.cam); actions.render(); };
  const orb = root.querySelector("#vp-orbits");
  if (orb) orb.onclick = () => { actions.playClick(); ui.cam.orbitsOn = !ui.cam.orbitsOn; actions.render(); };
  const grd = root.querySelector("#vp-grid");
  if (grd) grd.onclick = () => { actions.playClick(); ui.cam.gridOn = !ui.cam.gridOn; actions.render(); };
  const rst = root.querySelector("#vp-reset-cam");
  if (rst) rst.onclick = () => { actions.playClick(); setPreset(ui.cam, ui.cam.preset || "Earth_LEO"); actions.render(); };
  const zi = root.querySelector("#vp-zoom-in");
  if (zi) zi.onclick = () => { actions.playClick(); zoomByFactor(ui.cam, 0.72); actions.render(); };
  const zo = root.querySelector("#vp-zoom-out");
  if (zo) zo.onclick = () => { actions.playClick(); zoomByFactor(ui.cam, 1.38); actions.render(); };

  renderQuickbar(root, ctx);
}

function renderQuickbar(root, ctx) {
  const { ui, core, actions } = ctx;
  const bodies = core.getBodies();
  // Floating quickbar inside the 3D viewport for selected target
  const qb = root.querySelector("#vp-quickbar");
  if (!qb) return;
  if (ui.selectedRealId && ui.realSkyMode !== "OFF") {
    const ro = core.getRealSkyById(ui.selectedRealId);
    if (ro) {
      qb.innerHTML = `<div class="vp-quickbar-inner compact">
        <span class="qb-name" style="color:#6fd4ff;">REAL · ${escHtml(ro.name)}</span>
        <span class="qb-role">${escHtml(ro.category)} · ${escHtml(ro.parent)}</span>
        <button class="btn sm" id="qb-real-follow" type="button">FOLLOW</button>
        <button class="btn sm signal" id="qb-real-lab" type="button">TEST IN LAB ▸</button>
      </div>`;
      qb.querySelector("#qb-real-follow").onclick = () => { actions.playLock(); focusRealObject(ui.cam, ro); actions.render(); };
      qb.querySelector("#qb-real-lab").onclick = () => {
        actions.playClick();
        actions.openInLab(realSkyLabConfig(ro, bodies, actions));
      };
      return;
    }
  } else if (ui.selectedObjId != null && ui.realSkyMode !== "ONLY") {
    const obj = core.getObjectById(ui.selectedObjId);
    if (obj && obj.alive) {
      qb.innerHTML = `<div class="vp-quickbar-inner compact">
        <span class="qb-name">${escHtml(obj.vis)}</span>
        <span class="qb-role">${escHtml(obj.kind)} · ${escHtml(obj.parent)}</span>
        <button class="btn sm" id="qb-follow" type="button">${ui.cam.focusObjId === obj.id ? "EXIT FOLLOW" : "FOLLOW 3D"}</button>
        <button class="btn sm" id="qb-lab" type="button">TEST IN LAB ▸</button>
      </div>`;
      qb.querySelector("#qb-follow").onclick = () => {
        actions.playLock();
        if (ui.cam.focusObjId === obj.id) exitFocus(ui.cam);
        else focusObject(ui.cam, bodies, obj);
        actions.render();
      };
      qb.querySelector("#qb-lab").onclick = () => {
        actions.playClick();
        const bR = bodies[obj.parent]?.r || 6371;
        actions.openInLab({
          label: obj.vis,
          parent: obj.parent,
          altKm: Math.max(180, Math.round(obj.a - bR)),
          ecc: Number(obj.e.toFixed(4)),
          incDeg: Number(((obj.i * 180) / Math.PI).toFixed(2)),
          powerSource: obj.pwr || "Solar",
          batteryWh: Math.max(400, Math.round(obj.batCap || 1200)),
          radHardening: obj.radH || 0.25,
          heatShieldKg: obj.tps || 0,
        });
      };
      return;
    }
  }
  qb.innerHTML = "";
}

function realSkyLabConfig(ro, bodies, actions) {
  if (ro.parent === "Sun") actions.setPrompt("Heliocentric target: Orbit Lab uses an Earth-orbit proxy; the real solar orbit is not simulated there.");
  const parent = ro.parent === "Sun" || !bodies[ro.parent] ? "Earth" : ro.parent;
  const bR = bodies[parent]?.r || 6371;
  return { label: ro.name, parent, altKm: Math.min(45000, Math.max(180, Math.round(ro.aKm - (ro.parent === "Sun" ? 149597870.7 : bR)))), ecc: Number(ro.e.toFixed(4)), incDeg: Number(ro.iDeg.toFixed(2)) };
}

function renderRealSkyInspector(ro, bodies) {
  const bR = bodies[ro.parent]?.r || 6371;
  const isEarth = ro.parent === "Earth";
  const periDisp = isEarth ? `${Math.max(0, ro.periKm - bR).toFixed(1)} km alt` : `${(ro.periKm / 149_597_870.7).toFixed(3)} AU`;
  const apoDisp = isEarth ? `${Math.max(0, ro.apoKm - bR).toFixed(1)} km alt` : `${(ro.apoKm / 149_597_870.7).toFixed(3)} AU`;
  return `
    <div class="realsky-card">
      <div class="realsky-tag">REAL-WORLD SKY TELEMETRY · LIVE UTC</div>
      <div class="lead-name" style="margin:4px 0;">${escHtml(ro.name)}</div>
      <div class="lead-meta">${escHtml(ro.category)} · ${escHtml(ro.source)}${ro.noradId ? ` · NORAD ${ro.noradId}` : ""}${ro.cospar ? ` · ${escHtml(ro.cospar)}` : ""}</div>
      <div class="kv-list">
        <div class="kv-row"><span class="k">Central Body</span><span class="v">${escHtml(ro.parent)}${ro.lagrange ? ` (${escHtml(ro.lagrange)})` : ""}</span></div>
        <div class="kv-row"><span class="k">Periapsis / Apoapsis</span><span class="v">${periDisp} / ${apoDisp}</span></div>
        <div class="kv-row"><span class="k">Inclination / Ecc</span><span class="v">${ro.iDeg.toFixed(2)}° / ${ro.e.toFixed(4)}</span></div>
        <div class="kv-row"><span class="k">Orbital Period</span><span class="v">${ro.periodMin >= 2880 ? `${(ro.periodMin / 1440).toFixed(1)} days` : `${ro.periodMin.toFixed(1)} min`}</span></div>
        ${ro.caDate ? `<div class="kv-row"><span class="k">Close Approach</span><span class="v sig">${escHtml(ro.caDate)} · ${ro.caDistAu.toFixed(5)} AU (${ro.vRelKms.toFixed(1)} km/s)</span></div>` : ""}
        ${ro.pha ? `<div class="kv-row"><span class="k">NASA/JPL Status</span><span class="v crit">POTENTIALLY HAZARDOUS ASTEROID</span></div>` : ""}
      </div>
      ${ro.note ? `<div class="dossier-box">${escHtml(ro.note)}</div>` : ""}
      <div class="lead-actions">
        <button class="btn sm" id="rs-follow" type="button">FOLLOW 3D</button>
        <button class="btn sm signal" id="rs-to-lab" type="button">TEST IN LAB ▸</button>
        <button class="btn sm" id="rs-clear" type="button">SIM TARGET</button>
      </div>
    </div>`;
}

function renderWatchlist(snap, ctx) {
  if (ctx.ui.wl.dismissed) return `<button class="btn sm" id="wl-restore" type="button">WATCHLIST ▸</button>`;
  const unid = snap.objects.find(o => o.alive && o.kind === "UNID" && o.parent === "Earth");
  const degSat = snap.objects.find(o => o.alive && o.kind === "SAT" && o.hp < 80 && o.parent === "Earth");
  const deb = snap.objects.find(o => o.alive && o.kind === "DEB" && o.parent === "Earth");
  const items = [
    unid && { id: unid.id, op: "observe", title: `Classify ${unid.vis}`, sub: "Earth orbit · Unidentified contact" },
    degSat && { id: degSat.id, op: "service", title: `Service ${degSat.vis}`, sub: `Health ${Math.round(degSat.hp)}% · Owned station/craft or contractor` },
    deb && { id: deb.id, op: "salvage", title: `Salvage ${deb.vis}`, sub: "Clears orbital conjunction hazard" },
  ].filter(Boolean);
  if (!items.length) return "";

  return `
    <div class="watchlist-box">
      <div class="wl-head">
        <span>SHIFT B LIVE OPPORTUNITIES</span>
        <button class="meta-btn" id="wl-dismiss" type="button">HIDE</button>
      </div>
      ${items.map(it => `
        <div class="wl-item">
          <div><div class="wt">${escHtml(it.title)}</div><div class="ws">${escHtml(it.sub)}</div></div>
          <button class="btn sm" data-wl-id="${it.id}" data-wl-op="${it.op}" type="button">LOCK ▸</button>
        </div>`).join("")}
    </div>`;
}

export function renderTrackView(workspace, ctx) {
  const { core, ui, actions } = ctx;
  const snap = core.getSnapshot();
  const bodies = core.getBodies();
  const dossiers = core.getDossiers();

  // Preserve mounted 3D canvas across 1 Hz simulation ticks so pointer drag/orbit NEVER cuts off!
  const alreadyMounted = workspace.dataset.mountedView === "track" && Boolean(workspace.querySelector("#track-canvas"));
  if (!alreadyMounted) {
    workspace.dataset.mountedView = "track";
    workspace.className = "workspace split-ref";
    workspace.innerHTML = `
      <section class="pane viewport-pane">${buildViewportHtml(ui, snap)}</section>
      <aside class="pane">
        <div class="pane-head">
          <span class="title">TARGET INSPECTOR</span>
          <span class="meta" id="track-insp-meta">${fmtMoney(snap.agency.funds)} · ${snap.cashflow.netDaily >= 0 ? "+" : ""}${fmtMoney(snap.cashflow.netDaily)}/d</span>
        </div>
        <div class="pane-body" id="track-inspector"></div>
      </aside>`;
    bindViewportBar(workspace, ctx);
  } else {
    updateViewportBar(workspace, ctx);
    const metaEl = workspace.querySelector("#track-insp-meta");
    if (metaEl) metaEl.textContent = `${fmtMoney(snap.agency.funds)} · ${snap.cashflow.netDaily >= 0 ? "+" : ""}${fmtMoney(snap.cashflow.netDaily)}/d`;
  }

  const insp = workspace.querySelector("#track-inspector");
  const prevDrawerOpen = Boolean(insp?.querySelector("details.tech-drawer")?.open);
  let html = "";

  // Open decisions banner
  const openDecs = (snap.decisions || []).filter(d => !d.resolved);
  for (const d of openDecs) {
    html += `
      <div class="decision-card">
        <div class="dt">▲ ${escHtml(d.title)}</div>
        <div class="dd">${escHtml(d.detail)}</div>
        <div class="toolbar" style="margin-bottom:0;">
          <button class="btn sm signal" data-dec-id="${d.id}" data-dec-ch="primary" type="button">${escHtml(d.primaryLabel)}</button>
          <button class="btn sm" data-dec-id="${d.id}" data-dec-ch="dismiss" type="button">${escHtml(d.secondaryLabel)}</button>
        </div>
      </div>`;
  }

  // Active timed operations
  const activeOps = (snap.operations || []).filter(op => !op.completed);
  if (activeOps.length) {
    html += activeOps.map(op => {
      const rem = Math.max(0, op.endS - snap.nowS);
      const pct = Math.min(100, Math.max(4, Math.round(((snap.nowS - op.startS) / Math.max(1, op.durationS)) * 100)));
      return `
        <div class="op-card">
          <div class="kv-row" style="margin-bottom:5px;">
            <span class="sig"><b>${escHtml(op.title)}</b> · ${escHtml(op.objName)}</span>
            <span class="v">ETA ${fmtDur(rem)}</span>
          </div>
          <div class="bar-wrap" style="margin-bottom:0;">
            <div class="bar-fill sig" style="width:${pct}%;"></div>
            <div class="bar-txt"><span>${escHtml(op.actorName)}</span><span>${pct}%</span></div>
          </div>
        </div>`;
    }).join("");
  }

  // Recent completed op result
  const latestRes = snap.lastOpResults?.[snap.lastOpResults.length - 1];
  if (latestRes && (snap.nowS - latestRes.completedS) < 15) {
    html += `
      <div class="result-card">
        <div class="rt">✓ ${escHtml(latestRes.headline)}</div>
        <div class="rd">${escHtml(latestRes.detail)}</div>
      </div>`;
  }

  // Real-World Sky target selected?
  const selReal = ui.realSkyMode !== "OFF" && ui.selectedRealId ? core.getRealSkyById(ui.selectedRealId) : null;
  if (selReal) {
    html += renderRealSkyInspector(selReal, bodies);
  }

  // Simulated object selected
  const obj = ui.selectedObjId != null ? core.getObjectById(ui.selectedObjId) : null;
  if (obj && obj.alive && (!selReal || ui.realSkyMode !== "ONLY")) {
    const det = core.dispatch({ cmd: "get_object_detail", objId: obj.id });
    const ops = det.validOps || [];
    if (ops.length && !ops.some(o => o.kind === ui.selectedOp)) {
      ui.selectedOp = ops[0].kind;
    }
    const chosen = ops.find(o => o.kind === ui.selectedOp) || ops[0];
    const isDeep = ui.selectedMode === "deep";
    const statusCls = obj.inSafe ? "crit" : (obj.tumb || obj.hp < 75 ? "warn" : "ok");
    const statusTxt = obj.safe ? "SAFE MODE" : (obj.tumb ? "TUMBLING" : (obj.own === snap.agency.id ? "FLEET" : `LVL ${obj.lvl}/4`));

    html += `
      <div class="lead-card">
        <div class="lead-top">
          <span class="lead-name">${escHtml(obj.vis)}</span>
          <span class="status-pill ${statusCls}">${statusTxt}</span>
        </div>
        <div class="lead-role">${escHtml(plainRoleSentence(bodies, snap, obj))}</div>
        <div class="lead-meta">
          ${gTerm(obj.kind)} · ${escHtml(bodies[obj.parent]?.name || obj.parent)} ·
          ${gTerm("LT")} ${det.ltS < 2 ? `${(det.ltS * 1000).toFixed(0)} ms` : `${det.ltS.toFixed(1)}s`} ·
          ${det.linkOk ? (det.viaRelay ? `<span class="ok">RELAY LINK</span>` : `<span class="ok">DIRECT RF</span>`) : `<span class="sig">OCCULTED (${escHtml(det.occultedBy)})</span>`}
          ${det.inEclipse ? ` · <span class="sig">${gTerm("Eclipse", "IN ECLIPSE")}</span>` : ""}
        </div>
        <div class="lead-actions">
          <button class="btn sm" id="insp-follow" type="button">${ui.cam.focusObjId === obj.id ? "EXIT FOLLOW" : "FOLLOW 3D"}</button>
          <button class="btn sm" id="insp-lab" type="button">TEST IN LAB ▸</button>
          ${obj.own === snap.agency.id ? `<button class="btn sm" id="insp-fleet" type="button">FLEET OPS ▸</button>` : ""}
        </div>
      </div>`;

    if (chosen) {
      const deepDiffers = chosen.deepDurS !== chosen.durS || chosen.deepEstPay !== chosen.estPay;
      const effectiveDeep = isDeep && deepDiffers;
      const dur = effectiveDeep ? chosen.deepDurS : chosen.durS;
      const pay = effectiveDeep ? chosen.deepEstPay : chosen.estPay;
      const fee = chosen.fee || 0;
      const title = effectiveDeep ? `DEEP ${chosen.title}` : chosen.title;
      const opInfo = {
        observe: ["Observe", "Identify unknown track & unlock dossier"], survey: ["Spectral Assay", "Run Spectral Assay → sellable Level-4 science package"],
        service: ["Service", "Restore spacecraft health and reliability"], salvage: ["Salvage", "Recover materials and clear orbital debris"],
        classify: ["Classify", "Improve the track solution and identify the object"], map_moon: ["Map Surface", "Survey lunar surface and locate useful sites"],
        triangulate: ["Triangulate", "Combine observations for a more precise orbit"], deflect: ["Deflect", "Nudge a hazardous object away from impact"],
        resupply: ["Resupply", "Deliver supplies to the selected asset"], repurpose: ["Repurpose", "Convert the asset to a useful new role"],
      };
      const opBtns = ops.map(o => {
        const info = opInfo[o.kind] || [o.kind.replace(/_/g, " ").replace(/\b\w/g, c => c.toUpperCase()), "Perform the selected orbital operation"];
        return `<button class="btn sm ${o.kind === chosen.kind ? "on" : ""}" data-pick-op="${o.kind}" title="${escHtml(info[1])}" type="button">${escHtml(info[0])}</button>`;
      }).join("");
      html += `
        <div class="sec-rule" style="margin-top:0;border-top:none;padding-top:0;">
          <div class="sec-label"><span>ORBITAL OPERATIONS</span><span class="dim">${det.dispatchInReach ? "OWNED CRAFT ($0)" : (det.dispatchAllowed ? (obj.parent === "Earth" ? "EARTH GROUND OPS" : "CISLUNAR TUG") : "DEEP SPACE LOCKED")}</span></div>
          <div class="toolbar">${opBtns}</div>
          <div class="op-practical">${escHtml((opInfo[chosen.kind] || ["", "Perform the selected orbital operation"])[1])}</div>
          ${deepDiffers ? `<div class="seg-strip">
            <button type="button" id="mode-std" class="${!effectiveDeep ? "on" : ""}" title="Baseline duration and return">STANDARD · ${fmtDur(chosen.durS)}</button>
            <button type="button" id="mode-deep" class="${effectiveDeep ? "on" : ""}" title="Longer/deeper pass; estimates may differ">DEEP PASS · ${fmtDur(chosen.deepDurS)}</button>
          </div>` : `<div class="dim">Standard pass · no distinct deep-pass benefit for this operation</div>`}
          <div class="readout-lines">
            ${chosen.ok
              ? `<strong>${escHtml(title)}</strong><br>${escHtml(chosen.note)}${chosen.ok && !chosen.canAfford ? `<br><span class="sig">Need ${fmtMoney(fee)} · Have ${fmtMoney(snap.agency.funds)}</span>` : ""}<br>Fee ${fee > 0 ? fmtMoney(fee) : "$0"}${pay > 0 ? ` · Est. Payout ${fmtMoney(pay)} · Net ${pay - fee >= 0 ? "+" : "−"}${fmtMoney(Math.abs(pay - fee))}` : ""}`
              : `<span class="sig">▲ ${escHtml(chosen.err || det.dispatchNote)}</span>`}
          </div>
          <button class="btn cta" id="insp-start-op" type="button" ${chosen.ok && chosen.canAfford ? "" : "disabled"}>
            ${chosen.ok && !chosen.canAfford ? "INSUFFICIENT FUNDS" : (chosen.ok ? `EXECUTE ${escHtml(title)} (${fmtDur(dur)})` : (chosen.blocked ? "DEPLOY SPACECRAFT TO UNLOCK ZONE" : "UNAVAILABLE"))}
          </button>
          ${chosen.blocked ? `<button class="btn sm signal" id="insp-go-launch" type="button" style="width:100%;margin-top:6px;">OPEN LAUNCH BAY TO BUILD DEEP-SPACE PROBE ▸</button>` : ""}
        </div>`;
    }

    html += `
      <div class="dossier-box">${formatDossierHtml(dossiers, obj)}</div>
      <details class="tech-drawer"${prevDrawerOpen ? " open" : ""}>
        <summary><span>EPHEMERIS, J2 &amp; RF TELEMETRY</span><span>▾</span></summary>
        <div class="tech-inner">
          <div class="kv-list" style="margin-bottom:0;">
            <div class="kv-row"><span class="k">Altitude / Speed</span><span class="v">${Math.round(det.altKm).toLocaleString()} km · ${det.velKmS.toFixed(2)} km/s</span></div>
            <div class="kv-row"><span class="k">Orbit (a / e / i)</span><span class="v">${Math.round(obj.a).toLocaleString()} km · ${obj.e.toFixed(4)} · ${((obj.i * 180) / Math.PI).toFixed(1)}°</span></div>
            <div class="kv-row"><span class="k">Period / ${gTerm("J2")} Ω̇</span><span class="v">${det.periodH >= 48 ? `${(det.periodH / 24).toFixed(1)} d` : `${det.periodH.toFixed(2)} h`} · ${det.j2LanDegDay.toFixed(2)}°/d</span></div>
            <div class="kv-row"><span class="k">${gTerm("Sigma")} / Track Arc</span><span class="v ${det.lostTrack ? "sig" : ""}">${obj.sig.toFixed(1)} km (${det.alongSigmaKm.toFixed(0)} km arc)</span></div>
            <div class="kv-row"><span class="k">RF Data Rate</span><span class="v">${det.dataRateKbps.toFixed(1)} kbps · ${det.eqTempK.toFixed(0)} K</span></div>
            <div class="kv-row"><span class="k">Spin Rate</span><span class="v ${det.isTumbling ? "sig" : ""}">${det.isTumbling ? `TUMBLING (${det.spinPeriodS.toFixed(1)}s)` : "STABILIZED"}</span></div>
            ${obj.lvl >= 4 ? `<div class="kv-row"><span class="k">Assay (${escHtml(obj.spec)})</span><span class="v ok">${obj.pt.toFixed(0)} ppm Pt · ${obj.h2o.toFixed(0)}% H₂O</span></div>` : ""}
          </div>
        </div>
      </details>`;
  }

  html += renderWatchlist(snap, ctx);
  insp.innerHTML = html;

  // Bind inspector buttons
  insp.querySelectorAll("[data-dec-id]").forEach(b => {
    b.onclick = () => {
      actions.playSignal();
      const res = actions.dispatchAndRefresh({
        cmd: "resolve_decision",
        decisionId: Number(b.dataset.decId),
        choice: b.dataset.decCh,
      });
      if (res?.msg) actions.setPrompt(res.msg);
      if (res?.openApp) actions.navigateTo(res.openApp);
    };
  });

  if (selReal) {
    const rf = insp.querySelector("#rs-follow");
    if (rf) rf.onclick = () => { actions.playLock(); focusRealObject(ui.cam, selReal); actions.render(); };
    const rl = insp.querySelector("#rs-to-lab");
    if (rl) rl.onclick = () => {
      actions.playClick();
      actions.openInLab(realSkyLabConfig(selReal, bodies, actions));
    };
    const rc = insp.querySelector("#rs-clear");
    if (rc) rc.onclick = () => { actions.playClick(); ui.selectedRealId = null; actions.render(); };
  }

  if (obj && obj.alive) {
    const fl = insp.querySelector("#insp-follow");
    if (fl) fl.onclick = () => {
      actions.playLock();
      if (ui.cam.focusObjId === obj.id) exitFocus(ui.cam);
      else focusObject(ui.cam, bodies, obj);
      actions.render();
    };
    const lb = insp.querySelector("#insp-lab");
    if (lb) lb.onclick = () => {
      actions.playClick();
      const bR = bodies[obj.parent]?.r || 6371;
      actions.openInLab({
        label: obj.vis,
        parent: obj.parent,
        altKm: Math.max(180, Math.round(obj.a - bR)),
        ecc: Number(obj.e.toFixed(4)),
        incDeg: Number(((obj.i * 180) / Math.PI).toFixed(2)),
        powerSource: obj.pwr || "Solar",
        batteryWh: Math.max(400, Math.round(obj.batCap || 1200)),
        radHardening: obj.radH || 0.25,
        heatShieldKg: obj.tps || 0,
      });
    };
    const gf = insp.querySelector("#insp-fleet");
    if (gf) gf.onclick = () => { actions.playClick(); actions.navigateTo("flight"); };
    const gl = insp.querySelector("#insp-go-launch");
    if (gl) gl.onclick = () => { actions.playClick(); actions.navigateTo("launch"); };

    insp.querySelectorAll("[data-pick-op]").forEach(b => {
      b.onclick = () => { actions.playClick(); ui.selectedOp = b.dataset.pickOp; actions.render(); };
    });
    const ms = insp.querySelector("#mode-std");
    if (ms) ms.onclick = () => { actions.playClick(); ui.selectedMode = "standard"; actions.render(); };
    const md = insp.querySelector("#mode-deep");
    if (md) md.onclick = () => { actions.playClick(); ui.selectedMode = "deep"; actions.render(); };

    const startBtn = insp.querySelector("#insp-start-op");
    if (startBtn) {
      startBtn.onclick = () => {
        const res = actions.dispatchAndRefresh({
          cmd: "start_op",
          kind: ui.selectedOp,
          objId: obj.id,
          mode: ui.selectedMode,
        });
        if (res?.ok) {
          actions.playSignal();
          actions.setPrompt(res.msg);
        } else {
          actions.playAlert();
          actions.setPrompt(res?.msg || "Unable to start operation.");
        }
      };
    }
  }

  const wd = insp.querySelector("#wl-dismiss");
  if (wd) wd.onclick = () => { actions.playClick(); ui.wl.dismissed = true; actions.saveWatchlist(); actions.render(); };
  const wr = insp.querySelector("#wl-restore");
  if (wr) wr.onclick = () => { actions.playClick(); ui.wl.dismissed = false; actions.saveWatchlist(); actions.render(); };
  insp.querySelectorAll("[data-wl-id]").forEach(b => {
    b.onclick = () => { actions.playLock(); actions.focusObject(Number(b.dataset.wlId), b.dataset.wlOp); };
  });
}
