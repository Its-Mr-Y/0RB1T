// 0RB1T v6 — ORBI Companion (Dockbot-Series Orbital Division)
// Reads authoritative progress & cashflow directly from the Odin WASM snapshot.

import { escHtml, fmtDur, fmtMoney } from "./format.js";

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
  let lastMilestones = null;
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

  function spotlight(selector, shouldFocus = false) {
    clearSpotlight();
    pendingSpotlightTimer = setTimeout(() => {
      pendingSpotlightTimer = null;
      const el = document.querySelector(selector);
      if (!el) return;
      spotlightEl = el;
      el.classList.add("orbi-spotlight");
      try { el.scrollIntoView({ block: "nearest", behavior: "smooth" }); } catch (_) {}
      if (shouldFocus) { try { el.focus(); } catch (_) {} }
      spotlightTimer = setTimeout(clearSpotlight, 5000);
    }, 80);
  }

  function computeGuidance(snap) {
    if (!snap?.progress) return null;
    const pr = snap.progress;
    const m = pr.milestones || {};
    const done = (m.launchSat ? 1 : 0) + (m.observe ? 1 : 0) + (m.research ? 1 : 0) + (m.contract ? 1 : 0) + (m.profitable ? 1 : 0);
    const cf = snap.cashflow || { netDaily: 0, incomeDaily: 0, burnDaily: 0 };
    const activeOps = (snap.operations || []).filter(o => !o.completed);
    const sciQ = snap.scienceQueue || [];

    if (done > lastCountSeen) {
      const prev = lastCountSeen;
      const prevM = lastMilestones || {};
      lastCountSeen = done;
      writeStore(SEEN_MILESTONE_KEY, done);
      if (prev >= 0 && done > prev) {
        celebrateUntilMs = Date.now() + 5500;
        if (m.profitable && !prevM.profitable) {
          celebrateText = "Profitable Orbital Network achieved! Deep space awaits.";
        } else if (m.contract && !prevM.contract) {
          celebrateText = "Agent mission verified & paid! Time to grow passive income.";
        } else if (m.research && !prevM.research) {
          celebrateText = "Spectral assay science sold! Ready for agency missions.";
        } else if (m.observe && !prevM.observe) {
          celebrateText = "First contact logged! Nice scan, Director.";
        } else if (m.launchSat && !prevM.launchSat) {
          const satLabel = pr.firstSatName || "your satellite";
          celebrateText = cf.relays > 1
            ? `${satLabel} is in orbit earning +$22k/day in passive tolls!`
            : `${satLabel} is in orbit! Your agency fleet is officially live.`;
        } else {
          celebrateText = "Milestone achieved!";
        }
        hooks.playMilestone?.();
      }
    }
    lastMilestones = { ...m };

    const celebrating = Date.now() < celebrateUntilMs;
    const base = { rank: pr.rank, done, total: 5, milestones: m, cashflow: cf, celebrating, celebrateText };

    if (activeOps.length > 0 && done < 4) {
      const op = activeOps[0];
      const remS = Math.max(0, (op.endS || snap.nowS) - snap.nowS);
      return {
        ...base,
        stepIdx: Math.min(5, done + 1),
        mood: celebrating ? "celebrating" : "scanning",
        title: `LIVE OPERATION · ${op.objName}`,
        body: `Running <b>${escHtml(op.title)}</b> in real time — <b id="orbi-op-rem">${fmtDur(remS)}</b> remaining across the persistent universe. Watch the live scan beam, or inspect other tracks while it finishes.`,
        cta: "TRACK LIVE SCAN ▸",
        guide: () => { hooks.navigateTo("track"); if (op.objId) hooks.focusObject(op.objId); },
      };
    }

    if (!m.launchSat) {
      return {
        ...base,
        stepIdx: 1,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 1/5 · BUILD & NAME YOUR FIRST SATELLITE",
        body: `ORBI online! You start with <b>0 ships</b> — let's build and <b>name your first satellite</b> before taking agency missions. Heads up: <b>other players in the universe can see your satellite's name</b>, so pick a clean callsign! Your <b>$1.00M First-Launch Grant</b> drops a starter <b>Relay Sat</b> to ~<b>$3.1M</b> and earns <b>+$22k/day</b>.`,
        cta: "BUILD & NAME SATELLITE ▸",
        guide: () => {
          hooks.selectStarterPreset();
          hooks.navigateTo("launch");
          const hasName = Boolean(hooks.getLaunchName?.().trim());
          spotlight(hasName ? "#exec-launch, #mc-exec-launch" : "#ln-name, #mc-exec-launch", !hasName);
        },
      };
    }

    if (!m.observe) {
      const unid = snap.objects.find(o => o.alive && o.kind === "UNID" && o.parent === "Earth")
        || snap.objects.find(o => o.alive && o.kind === "UNID");
      return {
        ...base,
        stepIdx: 2,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 2/5 · OBSERVE & CLASSIFY",
        body: `Now that <b>${escHtml(pr.firstSatName || "your satellite")}</b> is on orbit, focus <b>${escHtml(unid?.vis || "an unidentified track")}</b> in Earth orbit and click <b>Observe</b> → <b>EXECUTE QUICK TRACKING FIX</b> on the right panel.`,
        cta: "GUIDE ME TO TARGET ▸",
        guide: () => {
          hooks.navigateTo("track");
          if (unid) hooks.focusObject(unid.id, "observe");
          spotlight("#insp-start-op, [data-pick-op='observe'], [data-mc-op]");
        },
      };
    }

    if (!m.research) {
      if (sciQ.length > 0) {
        const tot = sciQ.reduce((sum, p) => sum + (p.amount || 0), 0);
        return {
          ...base,
          stepIdx: 3,
          mood: celebrating ? "celebrating" : "pointing",
          title: "STEP 3/5 · SELL CALIBRATED SCIENCE",
          body: `You have <b>${sciQ.length} calibrated science package</b> worth <b>+${fmtMoney(tot)}</b>! Open <b>RECORDS → SPECTRA</b> to sell it.`,
          cta: "OPEN SPECTRA TO SELL ▸",
          guide: () => { hooks.navigateTo("spectra"); spotlight("#sp-sell, #mc-sp-sell"); },
        };
      }
      const target = snap.objects.find(o => o.alive && !o.sciSold && o.own !== snap.agency.id &&
        (o.kind === "DER" || o.kind === "AST" || o.kind === "UNID" || o.kind === "SAT") && (o.parent === "Earth" || o.parent === "Moon"));
      return {
        ...base,
        stepIdx: 3,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 3/5 · RUN SPECTRAL ASSAY",
        body: target
          ? `Run a <b>Spectral Assay</b> on <b>${escHtml(target.vis || "an Earth/Luna contact")}</b>: click <b>Spectral Assay</b> on the right panel, then <b>EXECUTE SPECTRAL ASSAY</b> to earn a sellable science package.`
          : `No reachable Earth/Luna assay target is available yet. Keep operating near Earth or Luna; ORBI will guide an assay when a safe target is available.`,
        cta: "FOCUS SPECTRAL ASSAY ▸",
        guide: () => {
          hooks.navigateTo("track");
          if (!target) return;
          hooks.focusObject(target.id, "survey");
          spotlight("#insp-start-op, [data-pick-op='survey'], [data-mc-op='survey']");
        },
      };
    }

    if (!m.contract) {
      const ready = (snap.agency.contracts || []).find(c => !c.completed && c.accepted && c.fulfilled);
      if (ready) {
        return {
          ...base,
          stepIdx: 4,
          mood: "celebrating",
          title: "STEP 4/5 · CLAIM MISSION PAYOUT",
          body: `Objective verified for <b>${escHtml(ready.title)}</b>! Open <b>AGENCY</b> and claim <b>+${fmtMoney(ready.reward)}</b>.`,
          cta: "CLAIM IN AGENCY ▸",
          guide: () => { hooks.navigateTo("agency"); spotlight("#ctr-list button.on, [data-mc-ctr]"); },
        };
      }
      const accepted = (snap.agency.contracts || []).find(c => !c.completed && c.accepted);
      if (accepted) {
        return {
          ...base,
          stepIdx: 4,
          mood: celebrating ? "celebrating" : "pointing",
          title: "STEP 4/5 · COMPLETE AGENT MISSION",
          body: `Mission active: <b>${escHtml(accepted.title)}</b> (+${fmtMoney(accepted.reward)}). Focus its target and execute the required operation.`,
          cta: "FOCUS MISSION TARGET ▸",
          guide: () => { hooks.navigateTo("track"); hooks.focusObject(accepted.targetId); spotlight("#insp-start-op, [data-mc-op]"); },
        };
      }
      return {
        ...base,
        stepIdx: 4,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 4/5 · ACCEPT YOUR FIRST AGENT MISSION",
        body: `Your fleet is online! Open <b>AGENCY</b> and accept an Earth/Luna agent contract (service, salvage, or spectral assay) to grow your treasury.`,
        cta: "OPEN CONTRACT BOARD ▸",
        guide: () => { hooks.navigateTo("agency"); spotlight("#ctr-list button, [data-mc-ctr]"); },
      };
    }

    if (!m.profitable) {
      const gap = Math.max(0, -cf.netDaily);
      return {
        ...base,
        stepIdx: 5,
        mood: celebrating ? "celebrating" : "idle",
        title: "STEP 5/5 · GROW PASSIVE INCOME",
        body: `Daily net is <b>${cf.netDaily >= 0 ? "+" : ""}${fmtMoney(cf.netDaily)}/d</b>. In <b>AGENCY</b>, an Ore Refinery costs <b>$1.5M</b> and adds <b>+$65k/d</b>; it needs a <b>$600k Solar Array</b> for power. Resupply consumables in <b>AGENCY</b> for <b>$108k</b> (~$3k/d) or income pauses below <b>10% supplies</b>${gap > 0 ? `; current gap is ${fmtMoney(gap)}/d` : ""}.`,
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

    const dots = ["launchSat", "observe", "research", "contract", "profitable"].map((k, i) =>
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
