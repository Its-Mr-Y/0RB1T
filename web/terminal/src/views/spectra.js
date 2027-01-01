// 0RB1T v6 — SPECTRA View (Spectral Reflectance Curve & Calibrated Science Brokerage)

import { escHtml, fmtMoney } from "../format.js";

export function renderSpectraView(workspace, ctx) {
  const { core, ui, actions } = ctx;
  const snap = core.getSnapshot();
  const obj = core.getObjectById(ui.selectedObjId) || snap.objects.find(o => o.alive && o.kind === "AST") || snap.objects[0];
  const queue = snap.scienceQueue || [];
  const totalQ = queue.reduce((s, p) => s + (p.amount || 0), 0);

  workspace.className = "sub-workspace split-wide";
  workspace.innerHTML = `
    <section class="pane">
      <div class="pane-head">
        <span class="title">SPECTRAL REFLECTANCE ANALYZER</span>
        <span class="meta">${obj ? `${escHtml(obj.vis)} · ${escHtml(obj.spec)}` : "NO TARGET"}</span>
      </div>
      <div class="pane-body flush">
        <div style="flex:1;padding:12px;display:flex;flex-direction:column;">
          <canvas class="plot-canvas" id="sp-canvas" style="flex:1;"></canvas>
        </div>
        ${obj ? `
          <div style="padding:10px 14px;border-top:1px solid var(--rule-soft);">
            <div class="kv-list" style="margin-bottom:0;">
              <div class="kv-row"><span class="k">Spectral Class / Knowledge</span><span class="v">${escHtml(obj.spec)} · LVL ${obj.lvl}/4</span></div>
              <div class="kv-row"><span class="k">Platinum / Water Ice / Iron</span><span class="v ok">${obj.lvl >= 4 ? `${obj.pt.toFixed(1)} ppm Pt · ${obj.h2o.toFixed(1)}% H₂O · ${obj.fe.toFixed(1)}% Fe` : "[RUN SPECTRAL ASSAY IN TRACK TO UNLOCK]"}</span></div>
            </div>
          </div>` : ""}
      </div>
    </section>

    <aside class="pane">
      <div class="pane-head">
        <span class="title">CALIBRATED SCIENCE BROKERAGE</span>
        <span class="meta">${queue.length} QUEUED</span>
      </div>
      <div class="pane-body">
        <div class="lead-card">
          <div class="lead-top">
            <span class="lead-name">${fmtMoney(totalQ)}</span>
            <span class="status-pill ${queue.length ? "ok" : ""}">${queue.length} PACKAGES</span>
          </div>
          <div class="lead-role">Run a Spectral Assay in TRACK; completion raises knowledge to Level 4 and queues one calibrated package. One brokerable package per body; repeat assays refine covariance only.</div>
          <button class="btn cta" id="sp-sell" type="button" ${queue.length ? "" : "disabled"}>
            ${queue.length ? `BROKER ALL SCIENCE (+${fmtMoney(totalQ)})` : "NO PACKAGES QUEUED"}
          </button>
        </div>

        <div class="kv-list">
          <div class="kv-row"><span class="k">Lifetime Science Brokered</span><span class="v ok">${fmtMoney(snap.agency.scienceSold)}</span></div>
          <div class="kv-row"><span class="k">Spectroscopy Bonus</span><span class="v">${Math.round((snap.agency.bonuses.scienceMult - 1) * 100)}% (+${snap.agency.staff.spectra} staff)</span></div>
        </div>

        <div class="sec-rule">
          <div class="sec-label"><span>READY TO SELL</span></div>
          <div class="dim" style="font-size:11px;margin:8px 0;"><b>Spectral classes:</b> C Carbonaceous/Water · S Silicate · M Metallic/Platinum · D/P Primitive Organic · V Basaltic</div>
          ${queue.map(p => `
            <div class="ev-row">
              <div class="h ok">${escHtml(p.name)} · +${fmtMoney(p.amount)}</div>
              <div class="d">Class ${escHtml(p.spectral)} · Calibrated Level-4 Assay</div>
            </div>`).join("") || `<div class="dim">Queue empty: run a Spectral Assay on an unbrokered track in TRACK to create a sellable Level-4 package.</div>`}
        </div>
      </div>
    </aside>`;

  // Draw deterministic reflectance spectrum curve (0.4 – 2.5 µm)
  const cv = workspace.querySelector("#sp-canvas");
  if (cv && obj) {
    const w = cv.clientWidth || 520;
    const h = cv.clientHeight || 280;
    cv.width = w; cv.height = h;
    const g = cv.getContext("2d");
    const pal = globalThis.OrbitTheme?.getPalette?.() || { bg: "#0a0c0d", ink: "#e8e6e0", inkDim: "#7b8288", signal: "#e27d4c", ok: "#88b594" };
    g.fillStyle = pal.bg;
    g.fillRect(0, 0, w, h);

    const pad = 34;
    g.strokeStyle = "rgba(140,146,150,0.28)";
    const plotW = w - pad - 16, plotH = h - 52, plotTop = 20;
    g.strokeRect(pad, plotTop, plotW, plotH);
    g.fillStyle = pal.inkDim;
    g.font = '10px ui-monospace, Consolas, monospace';
    [0, 25, 50, 75, 100].forEach(value => {
      const y = plotTop + (1 - value / 100) * plotH;
      g.beginPath(); g.moveTo(pad - 3, y); g.lineTo(pad, y); g.strokeStyle = "rgba(140,146,150,0.55)"; g.stroke();
      g.fillText(`${value}%`, 2, y + 3);
    });
    [0.4, 0.8, 1.2, 1.6, 2.0, 2.5].forEach(wl => {
      const x = pad + ((wl - 0.4) / 2.1) * plotW;
      g.beginPath(); g.moveTo(x, plotTop + plotH); g.lineTo(x, plotTop + plotH + 3); g.stroke();
      g.fillText(wl.toFixed(1), x - 8, plotTop + plotH + 14);
    });
    g.fillText("Reflectance", 3, 12);
    g.fillText("Wavelength (µm): 0.4–2.5", Math.max(pad, w - 190), 12);

    const ptNorm = Math.min(1, obj.pt / 240);
    const h2oNorm = Math.min(1, obj.h2o / 55);
    const feNorm = Math.min(1, obj.fe / 80);

    g.strokeStyle = obj.lvl >= 4 ? pal.ok : pal.signal;
    g.lineWidth = 2;
    g.beginPath();
    for (let k = 0; k <= 120; k++) {
      const f = k / 120;
      const wl = 0.4 + f * 2.1; // 0.4..2.5 µm
      let refl = 0.35 + feNorm * 0.25 * f + ptNorm * 0.22 * Math.sin(wl * 2.4);
      // 1.0 µm pyroxene dip & 1.9 µm water-ice absorption trough
      refl -= feNorm * 0.16 * Math.exp(-Math.pow((wl - 0.96) / 0.14, 2));
      refl -= h2oNorm * 0.30 * Math.exp(-Math.pow((wl - 1.92) / 0.16, 2));
      if (obj.lvl < 4) refl += Math.sin(k * 1.9 + obj.id) * 0.04;
      refl = Math.max(0.05, Math.min(0.95, refl));
      const px = pad + f * (w - pad - 16);
      const py = 20 + (1 - refl) * (h - 52);
      if (k === 0) g.moveTo(px, py); else g.lineTo(px, py);
    }
    g.stroke();

    g.fillStyle = pal.inkDim;
    g.font = '10px ui-monospace, Consolas, monospace';

  }

  const sellBtn = workspace.querySelector("#sp-sell");
  if (sellBtn) {
    sellBtn.onclick = () => {
      const r = actions.dispatchAndRefresh({ cmd: "sell_science" });
      if (r?.ok) { actions.playSignal(); actions.setPrompt(r.msg); }
      else { actions.playAlert(); actions.setPrompt(r?.msg || "No science packages queued."); }
    };
  }
}
