// 0RB1T v6 — CATLOG View (Searchable Catalog of 1,540+ Tracks + Dossier Side Pane)

import { escHtml, formatDossierHtml, plainRoleSentence } from "../format.js";

const KINDS = ["ALL", "UNID", "SAT", "DER", "AST", "COM", "DEB", "PRB", "STN", "MOON"];
const PARENTS = ["ALL", "Earth", "Moon", "Mars", "Jupiter", "Saturn", "Sun"];
const PAGE_SIZE = 160;

function getFiltered(objects, ui) {
  const q = (ui.catSearch || "").trim().toLowerCase();
  let aliveCount = 0;
  const filtered = [];
  for (const o of objects) {
    if (!o.alive) continue;
    aliveCount++;
    if (ui.catKind !== "ALL" && o.kind !== ui.catKind) continue;
    if (ui.catParent !== "ALL" && o.parent !== ui.catParent) continue;
    if (q && !o.vis.toLowerCase().includes(q) && !o.des.toLowerCase().includes(q) && !o.parent.toLowerCase().includes(q) && !o.kind.toLowerCase().includes(q)) continue;
    filtered.push(o);
  }
  return { filtered, aliveCount };
}

function resultRows(filtered, sel, snap, limit) {
  return filtered.slice(0, limit).map(o => `
    <tr class="${sel && o.id === sel.id ? "sel" : ""}" data-cid="${o.id}">
      <td>${escHtml(o.vis)}${o.own === snap.agency.id ? " ★" : ""}</td><td>${escHtml(o.kind)}</td><td>${escHtml(o.parent)}</td>
      <td>${o.lvl}/4</td><td>${o.sig.toFixed(1)} km</td><td>${o.kind === "AST" ? `${o.pt.toFixed(0)} ppm Pt` : `${Math.round(o.hp)}% HP`}</td>
    </tr>`).join("");
}

function dossierHtml(sel, bodies, snap, dossiers) {
  if (!sel) return `<div class="dim">No matching tracks.</div>`;
  return `<div class="lead-card"><div class="lead-top"><span class="lead-name">${escHtml(sel.vis)}</span><span class="status-pill">${escHtml(sel.kind)} · LVL ${sel.lvl}/4</span></div>
    <div class="lead-role">${escHtml(plainRoleSentence(bodies, snap, sel))}</div><div class="lead-actions"><button class="btn sm on" id="cat-track" type="button">TRACK IN 3D ▸</button><button class="btn sm" id="cat-lab" type="button">TEST IN LAB ▸</button></div></div>
    <div class="kv-list"><div class="kv-row"><span class="k">Central Body</span><span class="v">${escHtml(sel.parent)}</span></div><div class="kv-row"><span class="k">Semi-Major Axis (a)</span><span class="v">${Math.round(sel.a).toLocaleString()} km</span></div>
    <div class="kv-row"><span class="k">Eccentricity / Inc</span><span class="v">${sel.e.toFixed(4)} / ${((sel.i * 180) / Math.PI).toFixed(1)}°</span></div><div class="kv-row"><span class="k">Covariance Sigma</span><span class="v">${sel.sig.toFixed(2)} km</span></div><div class="kv-row"><span class="k">Owner / Discovered By</span><span class="v">${escHtml(sel.own || "—")} / ${escHtml(sel.discBy || "Unclaimed")}</span></div></div>
    <div class="dossier-box">${formatDossierHtml(dossiers, sel)}</div>`;
}

export function renderCatlogView(workspace, ctx) {
  const { core, ui, actions } = ctx;
  const snap = core.getSnapshot();
  const bodies = core.getBodies();
  const dossiers = core.getDossiers();
  ui.catLimit = ui.catLimit || PAGE_SIZE;
  const { filtered, aliveCount } = getFiltered(snap.objects, ui);
  let sel = filtered.find(o => o.id === ui.selectedObjId) || filtered[0] || null;
  if (sel && sel.id !== ui.selectedObjId) ui.selectedObjId = sel.id;

  const bindRows = () => workspace.querySelectorAll("[data-cid]").forEach(tr => {
    tr.onclick = () => { actions.playClick(); ui.selectedObjId = Number(tr.dataset.cid); updateResults(); };
  });
  const bindDossier = current => {
    const tb = workspace.querySelector("#cat-track");
    if (tb && current) tb.onclick = () => { actions.playLock(); actions.focusObject(current.id); actions.navigateTo("track"); };
    const lb = workspace.querySelector("#cat-lab");
    if (lb && current) lb.onclick = () => { actions.playClick(); const bR = bodies[current.parent]?.r || 6371; actions.openInLab({ label: current.vis, parent: current.parent, altKm: Math.max(180, Math.round(current.a - bR)), ecc: Number(current.e.toFixed(4)), incDeg: Number(((current.i * 180) / Math.PI).toFixed(2)) }); };
  };
  const bindMore = () => {
    const more = workspace.querySelector("#cat-more");
    if (more) more.onclick = () => { ui.catLimit += PAGE_SIZE; updateResults(); };
  };
  const updateResults = () => {
    const s = core.getSnapshot();
    const data = getFiltered(s.objects, ui);
    const current = data.filtered.find(o => o.id === ui.selectedObjId) || data.filtered[0] || null;
    if (current) ui.selectedObjId = current.id;
    const summary = workspace.querySelector("#cat-summary");
    if (summary) summary.textContent = `${data.filtered.length ? `Showing 1–${Math.min(data.filtered.length, ui.catLimit)} of ${data.filtered.length} matches` : "Showing 0 matches"} · ${data.aliveCount.toLocaleString()} live tracks`;
    const tbody = workspace.querySelector("#cat-results");
    if (tbody) tbody.innerHTML = resultRows(data.filtered, current, s, ui.catLimit);
    const mw = workspace.querySelector("#cat-more-wrap");
    if (mw) mw.innerHTML = data.filtered.length > ui.catLimit ? `<button class="btn sm" id="cat-more" type="button">SHOW MORE (+160)</button>` : "";
    const selEl = workspace.querySelector("#cat-selected");
    if (selEl) selEl.textContent = current ? `#${current.id}` : "NONE";
    const dosEl = workspace.querySelector("#cat-dossier");
    if (dosEl) dosEl.innerHTML = dossierHtml(current, bodies, s, dossiers);
    workspace.querySelectorAll("[data-ckind]").forEach(b => b.classList.toggle("on", b.dataset.ckind === ui.catKind));
    bindRows();
    bindDossier(current);
    bindMore();
  };

  // Preserve mounted search bar & focus across background simulation ticks!
  if (workspace.querySelector("#cat-search")) {
    const searchEl = workspace.querySelector("#cat-search");
    if (document.activeElement !== searchEl && searchEl.value !== (ui.catSearch || "")) {
      searchEl.value = ui.catSearch || "";
    }
    const parEl = workspace.querySelector("#cat-par");
    if (parEl && parEl.value !== ui.catParent) parEl.value = ui.catParent;
    updateResults();
    return;
  }

  const countLine = filtered.length ? `Showing 1–${Math.min(filtered.length, ui.catLimit)} of ${filtered.length} matches` : "Showing 0 matches";
  workspace.className = "sub-workspace split-wide";
  workspace.innerHTML = `<section class="pane"><div class="pane-head"><span class="title">SOLAR SYSTEM OBJECT CATALOG</span><span class="meta" id="cat-summary">${countLine} · ${aliveCount.toLocaleString()} live tracks</span></div>
    <div class="pane-body flush"><div style="padding:10px 12px;border-bottom:1px solid var(--rule-soft);"><div class="toolbar" style="margin-bottom:6px;">
      <input class="search" id="cat-search" value="${escHtml(ui.catSearch || "")}" placeholder="Filter designation, UNID, body, or class…"><select class="mono-select" id="cat-par" style="max-width:160px;">${PARENTS.map(p => `<option value="${p}" ${ui.catParent === p ? "selected" : ""}>Zone: ${p}</option>`).join("")}</select></div>
      <div class="toolbar" style="margin-bottom:0;">${KINDS.map(k => `<button class="btn sm ${ui.catKind === k ? "on" : ""}" data-ckind="${k}" type="button">${k}</button>`).join("")}</div></div>
      <div class="table-scroll"><table class="tbl"><thead><tr><th>DESIGNATION</th><th>CLASS</th><th>BODY</th><th>LVL</th><th>SIGMA</th><th>VALUE / HEALTH</th></tr></thead><tbody id="cat-results">${resultRows(filtered, sel, snap, ui.catLimit)}</tbody></table>
      <div id="cat-more-wrap" style="padding:8px;text-align:center;">${filtered.length > ui.catLimit ? `<button class="btn sm" id="cat-more" type="button">SHOW MORE (+160)</button>` : ""}</div></div></div></section>
    <aside class="pane"><div class="pane-head"><span class="title">SELECTED DOSSIER</span><span class="meta" id="cat-selected">${sel ? `#${sel.id}` : "NONE"}</span></div><div class="pane-body" id="cat-dossier">${dossierHtml(sel, bodies, snap, dossiers)}</div></aside>`;

  workspace.querySelector("#cat-search").oninput = e => { ui.catSearch = e.target.value; ui.catLimit = PAGE_SIZE; updateResults(); };
  workspace.querySelector("#cat-par").onchange = e => { ui.catParent = e.target.value; ui.catLimit = PAGE_SIZE; updateResults(); };
  workspace.querySelectorAll("[data-ckind]").forEach(b => { b.onclick = () => { actions.playClick(); ui.catKind = b.dataset.ckind; ui.catLimit = PAGE_SIZE; updateResults(); }; });
  bindRows(); bindDossier(sel); bindMore();
}
