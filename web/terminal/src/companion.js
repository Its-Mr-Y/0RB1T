// 0RB1T v6 — ORBI Companion (Dockbot-Series Orbital Division)
// Reads authoritative progress & cashflow directly from the Odin WASM snapshot.

import { escHtml, fmtMoney } from "./format.js";

const TUCK_KEY = "0rb1t_orbi_tucked_v4";
const SEEN_MILESTONE_KEY = "0rb1t_orbi_seen_ms_v4";

function readStore(key, fallback) {
  try { const v = localStorage.getItem(key); return v == null ? fallback : v; }
  catch (_) { return fallback; }
}
function writeStore(key, val) {
  try { localStorage.setItem(key, String(val)); } catch (_) {}
}

function orbiSvg(mood) {
  const pal = globalThis.OrbitTheme?.getPalette?.() || null;
  const isLight = Boolean(pal?.isLightUi);
  const sig = pal ? pal.signal : "#e27d4c";
  const ok = pal ? (isLight ? "#2d7a53" : "#88b594") : "#88b594";
  const line = isLight ? "#141618" : "#e8e6e0";
  const bodyFill = isLight ? "#fbfaf7" : "#1e2225";
  const wingFill = isLight ? "#ece9e1" : "#16191b";
  const gridLine = isLight ? "#b9b4a8" : "#4b5054";
  const visorFill = isLight ? "#141618" : "#0a0c0d";
  const eyeColor = mood === "celebrating" ? ok : (mood === "alert" || mood === "pointing" ? sig : "#e8e6e0");

  const eyes = mood === "celebrating"
    ? `<path d="M23 30 Q26 26 29 30" stroke="${eyeColor}" stroke-width="2.2" fill="none" stroke-linecap="round"/>
       <path d="M35 30 Q38 26 41 30" stroke="${eyeColor}" stroke-width="2.2" fill="none" stroke-linecap="round"/>`
    : `<g class="orbi-eyes">
         <rect x="23" y="27" width="5" height="6" rx="1" fill="${eyeColor}"/>
         <rect x="36" y="27" width="5" height="6" rx="1" fill="${eyeColor}"/>
         <rect x="24" y="28" width="1.8" height="1.8" fill="${visorFill}"/>
         <rect x="37" y="28" width="1.8" height="1.8" fill="${visorFill}"/>
       </g>`;

  const waves = (mood === "scanning" || mood === "pointing")
    ? `<path class="orbi-wave" d="M27 7 Q32 2 37 7" stroke="${sig}" stroke-width="1.5" fill="none"/>
       <path class="orbi-wave w2" d="M23 4 Q32 -2 41 4" stroke="${sig}" stroke-width="1.2" fill="none" opacity="0.6"/>`
    : "";

  return `
    <svg class="orbi-svg mood-${mood}" viewBox="0 0 64 58" width="54" height="49" aria-hidden="true">
      ${waves}
      <line x1="32" y1="13" x2="32" y2="18" stroke="${line}" stroke-width="1.8"/>
      <path d="M26 12 Q32 16 38 12" stroke="${line}" stroke-width="1.8" fill="none"/>
      <circle cx="32" cy="10.5" r="2" fill="${mood === "celebrating" ? ok : sig}"/>
      <g>
        <line x1="16" y1="30" x2="18" y2="30" stroke="${line}" stroke-width="1.8"/>
        <rect x="3" y="22" width="13" height="16" fill="${wingFill}" stroke="${line}" stroke-width="1.5"/>
        <line x1="7.5" y1="22" x2="7.5" y2="38" stroke="${gridLine}" stroke-width="1"/>
        <line x1="11.5" y1="22" x2="11.5" y2="38" stroke="${gridLine}" stroke-width="1"/>
        <line x1="3" y1="30" x2="16" y2="30" stroke="${gridLine}" stroke-width="1"/>
      </g>
      <g>
        <line x1="46" y1="30" x2="48" y2="30" stroke="${line}" stroke-width="1.8"/>
        <rect x="48" y="22" width="13" height="16" fill="${wingFill}" stroke="${line}" stroke-width="1.5"/>
        <line x1="52.5" y1="22" x2="52.5" y2="38" stroke="${gridLine}" stroke-width="1"/>
        <line x1="56.5" y1="22" x2="56.5" y2="38" stroke="${gridLine}" stroke-width="1"/>
        <line x1="48" y1="30" x2="61" y2="30" stroke="${gridLine}" stroke-width="1"/>
      </g>
      <rect x="18" y="18" width="28" height="25" fill="${bodyFill}" stroke="${line}" stroke-width="1.8"/>
      <rect x="21" y="22" width="22" height="16" fill="${visorFill}" stroke="${gridLine}" stroke-width="1.2"/>
      ${eyes}
      <rect x="21" y="40" width="5" height="1.6" fill="${ok}"/>
      <rect x="28" y="40" width="8" height="1.6" fill="${gridLine}"/>
      <rect x="38" y="40" width="5" height="1.6" fill="${sig}"/>
      <polygon class="orbi-puff" points="28,45 36,45 32,54" fill="${mood === "celebrating" ? ok : sig}" opacity="0.72"/>
    </svg>`;
}

export function createCompanion(hooks) {
  let tucked = readStore(TUCK_KEY, "0") === "1";
  let lastCountSeen = Number(readStore(SEEN_MILESTONE_KEY, "0")) || 0;
  let celebrateUntilMs = 0;
  let celebrateText = "";
  let spotlightTimer = null;
  let pendingSpotlightTimer = null;
  let spotlightEl = null;

  function clearSpotlight() {
    if (pendingSpotlightTimer) { clearTimeout(pendingSpotlightTimer); pendingSpotlightTimer = null; }
    if (spotlightTimer) { clearTimeout(spotlightTimer); spotlightTimer = null; }
    if (spotlightEl) { spotlightEl.classList.remove("orbi-spotlight"); spotlightEl = null; }
  }

  function spotlight(selector) {
    clearSpotlight();
    pendingSpotlightTimer = setTimeout(() => {
      pendingSpotlightTimer = null;
      const el = document.querySelector(selector);
      if (!el) return;
      spotlightEl = el;
      el.classList.add("orbi-spotlight");
      try { el.scrollIntoView({ block: "nearest", behavior: "smooth" }); } catch (_) {}
      spotlightTimer = setTimeout(clearSpotlight, 5000);
    }, 80);
  }

  function computeGuidance(snap) {
    if (!snap?.progress) return null;
    const pr = snap.progress;
    const m = pr.milestones || {};
    const done = (m.observe ? 1 : 0) + (m.research ? 1 : 0) + (m.contract ? 1 : 0) + (m.launchSat ? 1 : 0) + (m.profitable ? 1 : 0);
    const cf = snap.cashflow || { netDaily: 0, incomeDaily: 0, burnDaily: 0 };
    const activeOps = (snap.operations || []).filter(o => !o.completed);
    const sciQ = snap.scienceQueue || [];

    if (done > lastCountSeen) {
      const prev = lastCountSeen;
      lastCountSeen = done;
      writeStore(SEEN_MILESTONE_KEY, done);
      if (prev >= 0 && done > prev) {
        celebrateUntilMs = Date.now() + 5500;
        const cheers = [
          "",
          "First contact logged! Nice scan, Director.",
          "Science sold! Treasury topped up for your fleet.",
          "Contract verified & paid! Time to launch your own satellite.",
          `Your satellite ${pr.firstSatName || "0RB1T"} is in orbit earning +$22k/day in passive tolls!`,
          "Profitable Orbital Network achieved! Deep space awaits.",
        ];
        celebrateText = cheers[done] || "Milestone achieved!";
        hooks.playMilestone?.();
      }
    }

    const celebrating = Date.now() < celebrateUntilMs;
    const base = { rank: pr.rank, done, total: 5, milestones: m, cashflow: cf, celebrating, celebrateText };

    if (activeOps.length > 0 && done < 4) {
      const op = activeOps[0];
      return {
        ...base,
        stepIdx: Math.min(5, done + 1),
        mood: celebrating ? "celebrating" : "scanning",
        title: `OPERATION IN PROGRESS · ${op.objName}`,
        body: `Running <b>${escHtml(op.title)}</b>! Watch the scan beam live, or click <b>NEXT OP ▸</b> on the bottom deck to jump right to completion.`,
        cta: "FOCUS NEXT OP ▸",
        guide: () => spotlight("#btn-next-op"),
      };
    }

    if (!m.observe) {
      const unid = snap.objects.find(o => o.alive && o.kind === "UNID" && o.parent === "Earth")
        || snap.objects.find(o => o.alive && o.kind === "UNID");
      return {
        ...base,
        stepIdx: 1,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 1/5 · OBSERVE & CLASSIFY",
        body: `ORBI online! Let's focus <b>${escHtml(unid?.vis || "an unidentified track")}</b> in Earth orbit and run your first observation pass.`,
        cta: "GUIDE ME TO TARGET ▸",
        guide: () => {
          hooks.navigateTo("track");
          if (unid) hooks.focusObject(unid.id, "observe");
          spotlight("#insp-start-op, [data-mc-op]");
        },
      };
    }

    if (!m.research) {
      if (sciQ.length > 0) {
        const tot = sciQ.reduce((sum, p) => sum + (p.amount || 0), 0);
        return {
          ...base,
          stepIdx: 2,
          mood: celebrating ? "celebrating" : "pointing",
          title: "STEP 2/5 · SELL CALIBRATED SCIENCE",
          body: `You have <b>${sciQ.length} calibrated science package</b> worth <b>+${fmtMoney(tot)}</b>! Open <b>RECORDS → SPECTRA</b> to sell it.`,
          cta: "OPEN SPECTRA TO SELL ▸",
          guide: () => { hooks.navigateTo("spectra"); spotlight("#sp-sell, #mc-sp-sell"); },
        };
      }
      const target = snap.objects.find(o => o.alive && !o.sciSold && o.own !== snap.agency.id &&
        (o.kind === "UNID" || o.kind === "AST" || o.kind === "DER") && (o.parent === "Earth" || o.parent === "Moon"));
      return {
        ...base,
        stepIdx: 2,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 2/5 · RUN SPECTRAL ASSAY",
        body: target
          ? `Run a <b>Spectral Assay</b> on reachable <b>${escHtml(target.vis || "Earth/Luna contact")}</b> to generate a calibrated science package for brokering.`
          : `No reachable Earth/Luna assay target is available yet. Keep operating near Earth or Luna; ORBI will guide an assay when a safe target is available.` ,
        cta: "START ASSAY ▸",
        guide: () => {
          hooks.navigateTo("track");
          if (!target) return;
          hooks.focusObject(target.id, "survey");
          spotlight("#insp-start-op, [data-mc-op]");
        },
      };
    }

    if (!m.contract) {
      const ready = (snap.agency.contracts || []).find(c => !c.completed && c.accepted && c.fulfilled);
      if (ready) {
        return {
          ...base,
          stepIdx: 3,
          mood: "celebrating",
          title: "STEP 3/5 · CLAIM CONTRACT PAYOUT",
          body: `Objective verified for <b>${escHtml(ready.title)}</b>! Open <b>AGENCY</b> and claim <b>+${fmtMoney(ready.reward)}</b>.`,
          cta: "CLAIM IN AGENCY ▸",
          guide: () => { hooks.navigateTo("agency"); spotlight("#ctr-list button.on, [data-mc-ctr]"); },
        };
      }
      const accepted = (snap.agency.contracts || []).find(c => !c.completed && c.accepted);
      if (accepted) {
        return {
          ...base,
          stepIdx: 3,
          mood: celebrating ? "celebrating" : "pointing",
          title: "STEP 3/5 · COMPLETE ACTIVE CONTRACT",
          body: `Contract active: <b>${escHtml(accepted.title)}</b> (+${fmtMoney(accepted.reward)}). Focus its target and execute the operation.`,
          cta: "FOCUS CONTRACT TARGET ▸",
          guide: () => { hooks.focusObject(accepted.targetId); spotlight("#insp-start-op, [data-mc-op]"); },
        };
      }
      return {
        ...base,
        stepIdx: 3,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 3/5 · ACCEPT YOUR FIRST CONTRACT",
        body: `Open <b>AGENCY</b> and accept an Earth-orbit contract (service, salvage, or classify) to fund your first launch.`,
        cta: "OPEN CONTRACT BOARD ▸",
        guide: () => { hooks.navigateTo("agency"); spotlight("#ctr-list button, [data-mc-ctr]"); },
      };
    }

    if (!m.launchSat) {
      return {
        ...base,
        stepIdx: 4,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 4/5 · LAUNCH YOUR EARNING SATELLITE",
        body: `Your <b>$1.00M First-Launch Grant credit</b> drops a starter <b>Relay Sat</b> to ~<b>$2.4M</b> and earns <b>+$22k/day</b>. Dry-run it in <b>LAB</b> or launch directly!`,
        cta: "LOAD STARTER RELAY SAT ▸",
        guide: () => { hooks.selectStarterPreset(); hooks.navigateTo("launch"); spotlight("#exec-launch, #mc-exec-launch"); },
      };
    }

    if (!m.profitable) {
      const gap = Math.max(0, -cf.netDaily);
      return {
        ...base,
        stepIdx: 5,
        mood: celebrating ? "celebrating" : "idle",
        title: "STEP 5/5 · GROW PASSIVE INCOME",
        body: `Daily net is <b>${cf.netDaily >= 0 ? "+" : ""}${fmtMoney(cf.netDaily)}/d</b>. In <b>AGENCY</b>, an Ore Refinery costs <b>$1.5M</b> and adds <b>+$65k/d</b>; it needs a <b>$600k Solar Array</b> for power. Resupply consumables for <b>$180k</b> or income pauses below <b>10% supplies</b>${gap > 0 ? `; current gap is ${fmtMoney(gap)}/d` : ""}.`,
        cta: "OPEN STATION UPGRADES ▸",
        guide: () => { hooks.navigateTo("agency"); spotlight("[data-add-ref], #mc-add-ref"); },
      };
    }

    const signedIn = Boolean(hooks.isSignedIn?.());
    const showSignIn = !window.ORBIT_STANDALONE && !signedIn;
    return {
      ...base,
      stepIdx: 5,
      mood: celebrating ? "celebrating" : "idle",
      title: `ADVISOR MODE · ${pr.rank}`,
      body: showSignIn
        ? `All 5 milestones complete! Net passive cashflow <b>${cf.netDaily >= 0 ? "+" : ""}${fmtMoney(cf.netDaily)}/d</b>. Sign in to sync across devices, or test deep-space designs in <b>LAB</b>.`
        : `All 5 milestones complete! Net passive cashflow <b>${cf.netDaily >= 0 ? "+" : ""}${fmtMoney(cf.netDaily)}/d</b>. Send probes beyond Luna to unlock deep-space ops, or tuck me away anytime.`,
      cta: showSignIn ? "SIGN IN TO CLOUD SYNC ▸" : "OPEN ORBIT LAB ▸",
      guide: () => {
        if (showSignIn) hooks.openAccountModal?.();
        else hooks.navigateTo("lab");
      },
    };
  }

  function render() {
    const snap = hooks.getSnapshot();
    const g = computeGuidance(snap);
    const btn = document.getElementById("btn-orbi");
    if (btn) {
      btn.textContent = tucked ? `ORBI ${g ? `${g.done}/${g.total}` : "0/5"}` : "ORBI ✓";
      btn.classList.toggle("on-orbi", !tucked);
      btn.classList.toggle("pulse-orbi", Boolean(tucked && g?.celebrating));
    }

    const el = document.getElementById("orbi-companion");
    if (!el) return;
    if (!g || tucked) {
      el.classList.add("hidden");
      return;
    }
    el.classList.remove("hidden");
    el.classList.toggle("celebrating", Boolean(g.celebrating));

    const dots = ["observe", "research", "contract", "launchSat", "profitable"].map((k, i) =>
      `<span class="orbi-dot ${g.milestones[k] ? "done" : (g.stepIdx === i + 1 ? "cur" : "")}" title="Milestone ${i + 1}"></span>`
    ).join("");

    el.innerHTML = `
      <div class="orbi-row">
        <div class="orbi-avatar" title="ORBI — Dockbot-Series Orbital Division">${orbiSvg(g.mood)}</div>
        <div class="orbi-main">
          <div class="orbi-topline">
            <span class="orbi-name">ORBI</span>
            <span class="orbi-rank">${escHtml(g.rank)} · ${g.done}/${g.total}</span>
            <span class="orbi-dots" aria-hidden="true">${dots}</span>
            <span class="orbi-title">${g.celebrating ? `★ ${escHtml(g.celebrateText)}` : escHtml(g.title)}</span>
          </div>
          <div class="orbi-text">${g.body}</div>
        </div>
        <div class="orbi-actions">
          <span class="orbi-cf ${g.cashflow.netDaily >= 0 ? "ok" : "dim"}">${g.cashflow.netDaily >= 0 ? "+" : ""}${fmtMoney(g.cashflow.netDaily)}/d</span>
          <button class="btn sm signal" id="orbi-guide" type="button">${g.cta}</button>
          <button class="meta-btn" id="orbi-tuck" type="button" title="Minimize ORBI to top bar">TUCK</button>
        </div>
      </div>`;

    el.querySelector("#orbi-tuck").onclick = () => {
      hooks.playClick?.();
      tucked = true;
      writeStore(TUCK_KEY, "1");
      clearSpotlight();
      render();
    };
    el.querySelector("#orbi-guide").onclick = () => {
      hooks.playClick?.();
      g.guide?.();
    };
  }

  const toggleBtn = document.getElementById("btn-orbi");
  if (toggleBtn) {
    toggleBtn.onclick = () => {
      hooks.playClick?.();
      tucked = !tucked;
      writeStore(TUCK_KEY, tucked ? "1" : "0");
      if (tucked) clearSpotlight();
      render();
    };
  }
  globalThis.OrbitTheme?.subscribe?.(() => render());

  return {
    render,
    clearSpotlight,
    resetSeen() {
      lastCountSeen = 0;
      writeStore(SEEN_MILESTONE_KEY, "0");
      celebrateUntilMs = 0;
      celebrateText = "";
    },
  };
}
