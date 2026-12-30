// 0RB1T v4 (0RB1T.MR-Y.DEV) -- ORBI Companion (Dockbot-Series Orbital Division)
// Guides regular players from hop-in -> observe -> research -> contract -> launch earning satellite -> profitable network.
(function (global) {
  "use strict";

  const TUCK_KEY = "0rb1t_orbi_tucked_v4";
  const SEEN_MILESTONE_KEY = "0rb1t_orbi_seen_ms_v4";

  let ctx = {
    getState: () => null,
    getApp: () => "track",
    navigateTo: () => {},
    focusObj: () => {},
    selectStarterPreset: () => {},
    onMessage: () => {},
    onPlayClick: () => {},
    onPlaySignal: () => {},
    openAccountModal: () => {},
  };

  let tucked = loadTucked();
  let lastCountSeen = loadSeenCount();
  let celebrateUntilMs = 0;
  let celebrateText = "";
  let spotlightTimer = null;
  let spotlightEl = null;
  let rootEl = null;

  function loadTucked() {
    try { return localStorage.getItem(TUCK_KEY) === "1"; } catch (_) { return false; }
  }
  function saveTucked(v) {
    tucked = Boolean(v);
    try { localStorage.setItem(TUCK_KEY, tucked ? "1" : "0"); } catch (_) {}
  }
  function loadSeenCount() {
    try { return Number(localStorage.getItem(SEEN_MILESTONE_KEY) || 0); } catch (_) { return 0; }
  }
  function saveSeenCount(n) {
    lastCountSeen = n;
    try { localStorage.setItem(SEEN_MILESTONE_KEY, String(n)); } catch (_) {}
  }

  function fmtMoney(n) {
    const sign = n < 0 ? "-" : "";
    const a = Math.abs(Number(n) || 0);
    if (a >= 1e6) return `${sign}$${(a / 1e6).toFixed(2)}M`;
    if (a >= 1e3) return `${sign}$${(a / 1e3).toFixed(1)}k`;
    return `${sign}$${Math.round(a)}`;
  }

  // Cute retro-archival animated SVG portrait for ORBI (adapts live to Dark/Light/Paper + custom Accent color!)
  function orbiSvg(mood) {
    const pal = (global.OrbitTheme && global.OrbitTheme.getPalette) ? global.OrbitTheme.getPalette() : null;
    const isLight = Boolean(pal && pal.isLightUi);
    const sig = pal ? pal.signal : "#e27d4c";
    const ok = pal ? (isLight ? "#2d7a53" : "#88b594") : "#88b594";
    const line = isLight ? "#141618" : "#e8e6e0";
    const bodyFill = isLight ? "#fbfaf7" : "#1e2225";
    const wingFill = isLight ? "#ece9e1" : "#16191b";
    const gridLine = isLight ? "#b9b4a8" : "#4b5054";
    const visorFill = isLight ? "#141618" : "#0a0c0d";
    const eyeIdle = "#e8e6e0";
    const eyeColor = mood === "celebrating" ? ok
      : (mood === "alert" || mood === "pointing" ? sig : eyeIdle);
    const eyes = mood === "celebrating"
      ? `<path d="M23 30 Q26 26 29 30" stroke="${eyeColor}" stroke-width="2.2" fill="none" stroke-linecap="round"/>
         <path d="M35 30 Q38 26 41 30" stroke="${eyeColor}" stroke-width="2.2" fill="none" stroke-linecap="round"/>`
      : mood === "alert"
      ? `<rect x="23" y="27" width="5" height="6" fill="${eyeColor}"/><rect x="36" y="27" width="5" height="6" fill="${eyeColor}"/>
         <circle cx="32" cy="36" r="1.5" fill="${sig}"/>`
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
        <!-- Top parabolic dish -->
        <line x1="32" y1="13" x2="32" y2="18" stroke="${line}" stroke-width="1.8"/>
        <path d="M26 12 Q32 16 38 12" stroke="${line}" stroke-width="1.8" fill="none"/>
        <circle cx="32" cy="10.5" r="2" fill="${mood === "celebrating" ? ok : sig}" class="orbi-beacon"/>
        <!-- Left & right hinged solar-wing "ears" -->
        <g class="orbi-wing-l">
          <line x1="16" y1="30" x2="18" y2="30" stroke="${line}" stroke-width="1.8"/>
          <rect x="3" y="22" width="13" height="16" fill="${wingFill}" stroke="${line}" stroke-width="1.5"/>
          <line x1="7.5" y1="22" x2="7.5" y2="38" stroke="${gridLine}" stroke-width="1"/>
          <line x1="11.5" y1="22" x2="11.5" y2="38" stroke="${gridLine}" stroke-width="1"/>
          <line x1="3" y1="30" x2="16" y2="30" stroke="${gridLine}" stroke-width="1"/>
        </g>
        <g class="orbi-wing-r">
          <line x1="46" y1="30" x2="48" y2="30" stroke="${line}" stroke-width="1.8"/>
          <rect x="48" y="22" width="13" height="16" fill="${wingFill}" stroke="${line}" stroke-width="1.5"/>
          <line x1="52.5" y1="22" x2="52.5" y2="38" stroke="${gridLine}" stroke-width="1"/>
          <line x1="56.5" y1="22" x2="56.5" y2="38" stroke="${gridLine}" stroke-width="1"/>
          <line x1="48" y1="30" x2="61" y2="30" stroke="${gridLine}" stroke-width="1"/>
        </g>
        <!-- Main retro cube-sat chassis -->
        <rect x="18" y="18" width="28" height="25" fill="${bodyFill}" stroke="${line}" stroke-width="1.8"/>
        <rect x="21" y="22" width="22" height="16" fill="${visorFill}" stroke="${gridLine}" stroke-width="1.2"/>
        ${eyes}
        <!-- Tiny status LEDs on chin -->
        <rect x="21" y="40" width="5" height="1.6" fill="${ok}"/>
        <rect x="28" y="40" width="8" height="1.6" fill="${gridLine}"/>
        <rect x="38" y="40" width="5" height="1.6" fill="${sig}"/>
        <!-- Ion thruster puff -->
        <polygon class="orbi-puff" points="28,45 36,45 32,54" fill="${mood === "celebrating" ? ok : sig}" opacity="0.72"/>
      </svg>`;
  }

  function clearSpotlight() {
    if (spotlightTimer) { clearTimeout(spotlightTimer); spotlightTimer = null; }
    if (spotlightEl) {
      spotlightEl.classList.remove("orbi-spotlight");
      spotlightEl = null;
    }
  }

  function spotlightSelector(sel) {
    clearSpotlight();
    setTimeout(() => {
      const el = document.querySelector(sel);
      if (!el) return;
      spotlightEl = el;
      el.classList.add("orbi-spotlight");
      try { el.scrollIntoView({ block: "nearest", behavior: "smooth" }); } catch (_) {}
      spotlightTimer = setTimeout(clearSpotlight, 5000);
    }, 80);
  }

  function computeGuidance(st) {
    const E = global.OrbitEngine;
    if (!st || !E) return null;
    const pr = E.evaluateProgress(st);
    const m = pr.milestones;
    const done = (m.observe ? 1 : 0) + (m.research ? 1 : 0) + (m.contract ? 1 : 0) + (m.launchSat ? 1 : 0) + (m.profitable ? 1 : 0);
    const cf = E.computeDailyCashflow(st);
    const activeOps = (st.operations || []).filter(o => !o.completed);
    const sciQ = st.scienceQueue || [];

    // Trigger short celebration when a new milestone lands
    if (done > lastCountSeen) {
      const prev = lastCountSeen;
      saveSeenCount(done);
      if (prev >= 0 && done > prev) {
        celebrateUntilMs = Date.now() + 5500;
        const cheers = [
          "",
          "First contact logged! Nice scan, Director.",
          "Science sold! Treasury topped up for your fleet.",
          "Contract verified & paid! Time to launch your own satellite.",
          `Your satellite ${pr.firstSatName || "0RB1T"} is in orbit earning +$22k/day in passive tolls!`,
          "Profitable Orbital Network achieved! Cousin Dockbot would be proud.",
        ];
        celebrateText = cheers[done] || "Milestone achieved!";
      }
    }

    const celebrating = Date.now() < celebrateUntilMs;
    const base = { rank: pr.rank, done, total: 5, milestones: m, cashflow: cf, celebrating, celebrateText };

    // If an op is currently running, help the player finish or watch it
    if (activeOps.length > 0 && done < 4) {
      const op = activeOps[0];
      return Object.assign(base, {
        stepIdx: Math.min(5, done + 1),
        mood: celebrating ? "celebrating" : "scanning",
        title: `OPERATION IN PROGRESS · ${op.objName}`,
        body: `Running <b>${op.title}</b>! Watch the orange scan beam live, or click <b>NEXT OP ▸</b> on the bottom deck to jump right to completion.`,
        cta: "FOCUS NEXT OP ▸",
        guide: () => spotlightSelector("#btn-next-op"),
      });
    }

    // Step 1: Observe & classify an unidentified object
    if (!m.observe) {
      const unid = st.objects.find(o => o.alive && o.kind === "UNID" && o.orbit.parent === "Earth")
        || st.objects.find(o => o.alive && o.kind === "UNID");
      const name = unid ? E.visibleName(st, unid) : "an unidentified track";
      return Object.assign(base, {
        stepIdx: 1,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 1/5 · OBSERVE & CLASSIFY",
        body: `ORBI online! Dockbot-Series Orbital Division — cousin Dockbot patches hulls down in QUB3 while I help you launch up here. Let's focus <b>${name}</b> and run your first scan.`,
        cta: "GUIDE ME TO TARGET ▸",
        guide: () => {
          if (unid) ctx.focusObj(unid.id);
          spotlightSelector("#insp-start-op, [data-mc-op]");
        },
      });
    }

    // Step 2: Run Spectral Assay & sell Science Package
    if (!m.research) {
      if (sciQ.length > 0) {
        const tot = sciQ.reduce((s, p) => s + (p.amount || 0), 0);
        return Object.assign(base, {
          stepIdx: 2,
          mood: celebrating ? "celebrating" : "pointing",
          title: "STEP 2/5 · SELL CALIBRATED SCIENCE",
          body: `You have <b>${sciQ.length} calibrated science package</b> worth <b>+${fmtMoney(tot)}</b>! Open <b>RECORDS → SPECTRA</b> and sell it to fund your first satellite.`,
          cta: "OPEN SPECTRA TO SELL ▸",
          guide: () => {
            ctx.navigateTo("spectra");
            spotlightSelector("#sp-sell, #mc-sp-sell");
          },
        });
      }
      const target = st.objects.find(o => o.alive && (o.kind === "UNID" || o.kind === "AST" || o.kind === "DER") && o.orbit.parent === "Earth" && !st.scienceClaimed?.[o.id])
        || st.objects.find(o => o.alive && !st.scienceClaimed?.[o.id] && o.owner !== st.agency.id && o.kind !== "MOON");
      return Object.assign(base, {
        stepIdx: 2,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 2/5 · RUN SPECTRAL ASSAY",
        body: `Great scan! Next, run a <b>Spectral Assay</b> on <b>${target ? E.visibleName(st, target) : "a nearby contact"}</b> to generate a calibrated science package you can sell for cash.`,
        cta: "START ASSAY ▸",
        guide: () => {
          if (target) ctx.focusObj(target.id, "survey");
          spotlightSelector("#insp-start-op, [data-mc-op]");
        },
      });
    }

    // Step 3: Accept & claim first Agency Contract
    if (!m.contract) {
      const ready = (st.agency.contracts || []).find(c => !c.completed && c.accepted && E.contractFulfilled(st, c));
      if (ready) {
        return Object.assign(base, {
          stepIdx: 3,
          mood: celebrating ? "celebrating" : "celebrating",
          title: "STEP 3/5 · CLAIM CONTRACT PAYOUT",
          body: `Objective verified for <b>${ready.title}</b>! Head to <b>AGENCY</b> and claim <b>+${fmtMoney(ready.reward)}</b>.`,
          cta: "CLAIM IN AGENCY ▸",
          guide: () => {
            ctx.navigateTo("agency");
            spotlightSelector("#ctr-list button.on, [data-mc-ctr]");
          },
        });
      }
      const accepted = (st.agency.contracts || []).find(c => !c.completed && c.accepted);
      if (accepted) {
        return Object.assign(base, {
          stepIdx: 3,
          mood: celebrating ? "celebrating" : "pointing",
          title: "STEP 3/5 · COMPLETE ACTIVE CONTRACT",
          body: `Contract active: <b>${accepted.title}</b> (+${fmtMoney(accepted.reward)}). Focus its target in 3D and run the required orbital op.`,
          cta: "FOCUS CONTRACT TARGET ▸",
          guide: () => {
            ctx.focusObj(accepted.targetId);
            spotlightSelector("#insp-start-op, [data-mc-op]");
          },
        });
      }
      return Object.assign(base, {
        stepIdx: 3,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 3/5 · ACCEPT YOUR FIRST CONTRACT",
        body: `Open <b>AGENCY</b> and accept a quick Earth-orbit contract (service, salvage, or classify) to build cash for your own satellite launch.`,
        cta: "OPEN CONTRACT BOARD ▸",
        guide: () => {
          ctx.navigateTo("agency");
          spotlightSelector("#ctr-list button, [data-mc-ctr]");
        },
      });
    }

    // Step 4: Launch first earning Relay Satellite with -$1.00M First-Launch Grant
    if (!m.launchSat) {
      return Object.assign(base, {
        stepIdx: 4,
        mood: celebrating ? "celebrating" : "pointing",
        title: "STEP 4/5 · LAUNCH YOUR EARNING SATELLITE",
        body: `You're cleared for launch! Open <b>OPS → LAUNCH BAY</b> — your <b>-$1.00M First-Launch Grant</b> drops a starter <b>Relay Sat</b> to ~<b>$2.4M</b> and earns <b>+$22k/day</b> in passive relay tolls!`,
        cta: "LOAD STARTER RELAY SAT ▸",
        guide: () => {
          ctx.selectStarterPreset();
          ctx.navigateTo("launch");
          spotlightSelector("#exec-launch, #mc-exec-launch");
        },
      });
    }

    // Step 5: Profitable Orbital Network (positive daily cashflow)
    if (!m.profitable) {
      const gap = Math.max(0, -cf.netDaily);
      return Object.assign(base, {
        stepIdx: 5,
        mood: celebrating ? "celebrating" : "idle",
        title: "STEP 5/5 · GROW PASSIVE INCOME",
        body: `Your satellite is earning tolls! Daily net is <b>${cf.netDaily >= 0 ? "+" : ""}${fmtMoney(cf.netDaily)}/d</b> (income +${fmtMoney(cf.incomeDaily)}/d vs burn -${fmtMoney(cf.burnDaily)}/d). Install an <b>Ore Refinery (+$65k/d)</b> on STN-ORBITAL-1 in <b>AGENCY</b>${gap > 0 ? ` to close the ${fmtMoney(gap)}/d gap` : ""}.`,
        cta: "OPEN STATION UPGRADES ▸",
        guide: () => {
          ctx.navigateTo("agency");
          spotlightSelector("#ag-exp-stn, #mc-add-ref");
        },
      });
    }

    // All 5 complete -> Quiet Advisor mode
    const hasAccountUi = Boolean(global.OrbitAccount && global.OrbitAccount.openModal);
    const signedIn = Boolean(hasAccountUi && global.OrbitAccount.getSession && global.OrbitAccount.getSession());
    const showSignInCta = hasAccountUi && !signedIn;
    return Object.assign(base, {
      stepIdx: 5,
      mood: celebrating ? "celebrating" : "idle",
      title: `ADVISOR MODE · ${pr.rank}`,
      body: showSignInCta
        ? `All 5 milestones complete! Net passive cashflow <b>${cf.netDaily >= 0 ? "+" : ""}${fmtMoney(cf.netDaily)}/d</b>. Sign in to cloud-sync your agency across devices!`
        : `All 5 milestones complete! Net passive cashflow <b>${cf.netDaily >= 0 ? "+" : ""}${fmtMoney(cf.netDaily)}/d</b>. Explore Jupiter transfers, ISRU mining shuttles, or tuck me away anytime.`,
      cta: showSignInCta ? "SIGN IN TO CLOUD SYNC ▸" : "TUCK ORBI AWAY",
      guide: () => {
        if (showSignInCta) ctx.openAccountModal();
        else { saveTucked(true); render(); }
      },
    });
  }

  function updateTopToggle(g) {
    const btn = document.getElementById("btn-orbi");
    if (!btn) return;
    const countTxt = g ? `${g.done}/${g.total}` : "0/5";
    btn.textContent = tucked ? `ORBI ${countTxt}` : `ORBI ✓`;
    btn.classList.toggle("on-orbi", !tucked);
    btn.classList.toggle("pulse-orbi", Boolean(tucked && g && g.celebrating));
    btn.title = tucked ? "Summon ORBI flight-director companion" : "Tuck ORBI away into top bar";
  }

  function ensureRoot() {
    const existing = document.getElementById("orbi-companion");
    if (existing) { rootEl = existing; return rootEl; }
    if (rootEl && rootEl.parentNode) return rootEl;
    rootEl = document.createElement("aside");
    rootEl.id = "orbi-companion";
    rootEl.className = "orbi-strip";
    rootEl.setAttribute("aria-label", "ORBI Orbital Companion");
    const ws = document.getElementById("workspace");
    if (ws && ws.parentNode) ws.parentNode.insertBefore(rootEl, ws);
    else document.body.appendChild(rootEl);
    return rootEl;
  }

  function render() {
    const st = ctx.getState();
    const g = computeGuidance(st);
    updateTopToggle(g);
    const el = ensureRoot();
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
            <span class="orbi-rank">${g.rank} · ${g.done}/${g.total}</span>
            <span class="orbi-dots" aria-hidden="true">${dots}</span>
            <span class="orbi-title">${g.celebrating ? `★ ${g.celebrateText}` : g.title}</span>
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
      ctx.onPlayClick();
      saveTucked(true);
      clearSpotlight();
      render();
    };
    el.querySelector("#orbi-guide").onclick = () => {
      ctx.onPlayClick();
      if (g.guide) g.guide();
    };
  }

  function init(userCtx) {
    ctx = Object.assign(ctx, userCtx || {});
    const btn = document.getElementById("btn-orbi");
    if (btn) {
      btn.onclick = () => {
        ctx.onPlayClick();
        saveTucked(!tucked);
        if (tucked) clearSpotlight();
        render();
      };
    }
    if (global.OrbitTheme && global.OrbitTheme.subscribe) {
      global.OrbitTheme.subscribe(() => render());
    }
    render();
  }

  function resetSeen() {
    saveSeenCount(0);
    celebrateUntilMs = 0;
    celebrateText = "";
  }

  global.OrbitCompanion = {
    init,
    render,
    resetSeen,
    setTucked: v => { saveTucked(v); render(); },
    isTucked: () => tucked,
    clearSpotlight,
  };
})(typeof window !== "undefined" ? window : globalThis);
