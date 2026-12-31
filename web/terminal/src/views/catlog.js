// 0RB1T v6 — CATLOG View (Searchable Catalog of 1,540+ Tracks + Dossier Side Pane)

import { escHtml, formatDossierHtml, plainRoleSentence } from "../format.js";

const KINDS = ["ALL", "UNID", "SAT", "DER", "AST", "COM", "DEB", "PRB", "STN", "MOON"];
const PARENTS = ["ALL", "Earth", "Moon", "Mars", "Jupiter", "Saturn", "Sun"];

export function renderCatlogView(workspace, ctx) {
  const { core, ui, actions } = ctx;
  const snap = core.getSnapshot();
  const bodies = core.getBodies();
  const dossiers = core.getDossiers();
  const q = (ui.catSearch || "").trim().toLowerCase();

  const filtered = snap.objects.filter(o => {
    if (!o.alive) return false;
    if (ui.catKind !== "ALL" && o.kind !== ui.catKind) return false;
    if (ui.catParent !== "ALL" && o.parent !== ui.catParent) return false;
    if (q && !o.vis.toLowerCase().includes(q) && !o.des.toLowerCase().includes(q) && !o.parent.toLowerCase().includes(q) && !o.kind.toLowerCase().includes(q)) {
      return false;
    }
    return true;
  });

  const sel = core.getObjectById(ui.selectedObjId) || filtered[0] || null;

  workspace.className = "sub-workspace split-wide";
  workspace.innerHTML = `
    <section class="pane">
      <div class="pane-head">
        <span class="title">SOLAR SYSTEM OBJECT CATALOG</span>
        <span class="meta">${filtered.length.toLocaleString()} / ${snap.objects.filter(o => o.alive).length.toLocaleString()} TRACKS</span>
      </div>
      <div class="pane-body flush">
        <div style="padding:10px 12px;border-bottom:1px solid var(--rule-soft);">
          <div class="toolbar" style="margin-bottom:6px;">
            <input class="search" id="cat-q" value="${escHtml(ui.catSearch)}" placeholder="Filter designation, UNID, body, or class…">
            <select class="mono-select" id="cat-par" style="max-width:160px;">
              ${PARENTS.map(p => `<option value="${p}" ${ui.catParent === p ? "selected" : ""}>Zone: ${p}</option>`).join("")}
            </select>
          </div>
          <div class="toolbar" style="margin-bottom:0;">
            ${KINDS.map(k => `<button class="btn sm ${ui.catKind === k ? "on" : ""}" data-ckind="${k}" type="button">${k}</button>`).join("")}
          </div>
        </div>
        <div class="table-scroll">
          <table class="tbl">
            <thead>
              <tr><th>DESIGNATION</th><th>CLASS</th><th>BODY</th><th>LVL</th><th>SIGMA</th><th>VALUE / HEALTH</th></tr>
            </thead>
            <tbody>
              ${filtered.slice(0, 160).map(o => `
                <tr class="${sel && o.id === sel.id ? "sel" : ""}" data-cid="${o.id}">
                  <td>${escHtml(o.vis)}${o.own === snap.agency.id ? " ★" : ""}</td>
                  <td>${escHtml(o.kind)}</td>
                  <td>${escHtml(o.parent)}</td>
                  <td>${o.lvl}/4</td>
                  <td>${o.sig.toFixed(1)} km</td>
                  <td>${o.kind === "AST" ? `${o.pt.toFixed(0)} ppm Pt` : `${Math.round(o.hp)}% HP`}</td>
                </tr>`).join("")}
            </tbody>
          </table>
        </div>
      </div>
    </section>

    <aside class="pane">
      <div class="pane-head"><span class="title">SELECTED DOSSIER</span><span class="meta">${sel ? `#${sel.id}` : "NONE"}</span></div>
      <div class="pane-body">
        ${sel ? `
          <div class="lead-card">
            <div class="lead-top"><span class="lead-name">${escHtml(sel.vis)}</span><span class="status-pill">${escHtml(sel.kind)} · LVL ${sel.lvl}/4</span></div>
            <div class="lead-role">${escHtml(plainRoleSentence(bodies, snap, sel))}</div>
            <div class="lead-actions">
              <button class="btn sm on" id="cat-track" type="button">TRACK IN 3D ▸</button>
              <button class="btn sm" id="cat-lab" type="button">TEST IN LAB ▸</button>
            </div>
          </div>
          <div class="kv-list">
            <div class="kv-row"><span class="k">Central Body</span><span class="v">${escHtml(sel.parent)}</span></div>
            <div class="kv-row"><span class="k">Semi-Major Axis (a)</span><span class="v">${Math.round(sel.a).toLocaleString()} km</span></div>
            <div class="kv-row"><span class="k">Eccentricity / Inc</span><span class="v">${sel.e.toFixed(4)} / ${((sel.i * 180) / Math.PI).toFixed(1)}°</span></div>
            <div class="kv-row"><span class="k">Covariance Sigma</span><span class="v">${sel.sig.toFixed(2)} km</span></div>
            <div class="kv-row"><span class="k">Owner / Discovered By</span><span class="v">${escHtml(sel.own || "—")} / ${escHtml(sel.discBy || "Unclaimed")}</span></div>
          </div>
          <div class="dossier-box">${formatDossierHtml(dossiers, sel)}</div>` : `<div class="dim">No matching tracks.</div>`}
      </div>
    </aside>`;

  const qEl = workspace.querySelector("#cat-q");
  qEl.oninput = () => { ui.catSearch = qEl.value; actions.render(); };
  workspace.querySelector("#cat-par").onchange = e => { ui.catParent = e.target.value; actions.render(); };
  workspace.querySelectorAll("[data-ckind]").forEach(b => {
    b.onclick = () => { actions.playClick(); ui.catKind = b.dataset.ckind; actions.render(); };
  });
  workspace.querySelectorAll("[data-cid]").forEach(tr => {
    tr.onclick = () => { actions.playClick(); ui.selectedObjId = Number(tr.dataset.cid); actions.render(); };
  });
  const tb = workspace.querySelector("#cat-track");
  if (tb && sel) tb.onclick = () => { actions.playLock(); actions.focusObject(sel.id); actions.navigateTo("track"); };
  const lb = workspace.querySelector("#cat-lab");
  if (lb && sel) lb.onclick = () => {
    actions.playClick();
    const bR = bodies[sel.parent]?.r || 6371;
    actions.openInLab({ label: sel.vis, parent: sel.parent, altKm: Math.max(180, Math.round(sel.a - bR)), ecc: Number(sel.e.toFixed(4)), incDeg: Number(((sel.i * 180) / Math.PI).toFixed(2)) });
  };
}
