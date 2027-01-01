// 0RB1T v4 (0RB1T.MR-Y.DEV) -- Shared Style 04 Theme (Dark / Light Hybrid / Daylight Paper) & Custom Accent Engine
// Loaded by both / (homepage) and /terminal/ (workstation) so theme + highlight color persist seamlessly.
(function (global) {
  "use strict";

  const THEME_KEY = "0rb1t_theme_v4";
  const ACCENT_KEY = "0rb1t_accent_v4";
  const DEFAULT_THEME = "dark";
  const DEFAULT_ACCENT = "#e27d4c";

  const THEMES = [
    { id: "dark",  short: "☾ DARK",  label: "Dark Signature (04A)" },
    { id: "light", short: "☀ LIGHT", label: "Archival Light Hybrid (04B)" },
    { id: "paper", short: "▤ PAPER", label: "Daylight Blueprint Paper (04C)" },
  ];

  const ACCENT_PRESETS = [
    { name: "Signal Orange",    hex: "#e27d4c" },
    { name: "Apollo Vermilion", hex: "#e05532" },
    { name: "Solar Amber",      hex: "#e5a43b" },
    { name: "Phosphor Mint",    hex: "#4ecb90" },
    { name: "Orbital Cyan",     hex: "#3cb4d8" },
    { name: "Telemetry Cobalt", hex: "#5c8cf5" },
    { name: "Ion Violet",       hex: "#a67df2" },
    { name: "Pulsar Rose",      hex: "#e66d98" },
  ];

  function sanitizeHex(val) {
    const m = String(val || "").trim().match(/^#?([0-9a-fA-F]{6})$/);
    return m ? `#${m[1].toLowerCase()}` : DEFAULT_ACCENT;
  }

  function hexToRgb(hex) {
    const h = sanitizeHex(hex).slice(1);
    return [
      parseInt(h.slice(0, 2), 16),
      parseInt(h.slice(2, 4), 16),
      parseInt(h.slice(4, 6), 16),
    ];
  }

  function relativeLuminance(hex) {
    const channels = hexToRgb(hex).map(v => {
      const c = v / 255;
      return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
    });
    return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
  }

  function contrastRatio(a, b) {
    const [hi, lo] = [relativeLuminance(a), relativeLuminance(b)].sort((x, y) => y - x);
    return (hi + 0.05) / (lo + 0.05);
  }

  function contrastSafeSignal(hex, theme) {
    if (theme === "dark") return hex;
    // Darken only the text/border variant; retain the selected color for fills and swatches.
    const surfaces = ["#fbfaf7", theme === "paper" ? "#f6f4ee" : "#f4f2ec"];
    const rgb = hexToRgb(hex);
    let lo = 0, hi = 1;
    for (let i = 0; i < 24; i++) {
      const scale = (lo + hi) / 2;
      const candidate = `#${rgb.map(v => Math.round(v * scale).toString(16).padStart(2, "0")).join("")}`;
      if (surfaces.every(surface => contrastRatio(candidate, surface) >= 4.5)) lo = scale;
      else hi = scale;
    }
    return `#${rgb.map(v => Math.round(v * lo).toString(16).padStart(2, "0")).join("")}`;
  }

  function contrastInk(hex) {
    const [r, g, b] = hexToRgb(hex);
    // Relative perceived luminance (sRGB approximation)
    const lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255;
    return lum > 0.52 ? "#111315" : "#faf9f5";
  }

  function loadTheme() {
    try {
      const v = localStorage.getItem(THEME_KEY);
      if (v === "dark" || v === "light" || v === "paper") return v;
    } catch (_) {}
    return DEFAULT_THEME;
  }

  function loadAccent() {
    try {
      const v = localStorage.getItem(ACCENT_KEY);
      if (v) return sanitizeHex(v);
    } catch (_) {}
    return DEFAULT_ACCENT;
  }

  let curTheme = loadTheme();
  let curAccent = loadAccent();
  let cachedPalette = null;
  const listeners = new Set();
  let activePopEl = null;

  function buildPalette() {
    const [sr, sg, sb] = hexToRgb(curAccent);
    const sigRgb = `${sr},${sg},${sb}`;
    const signalText = contrastSafeSignal(curAccent, curTheme);
    const isPaper = curTheme === "paper";
    const isLightUi = curTheme === "light" || curTheme === "paper";
    const okHex = isPaper ? "#246e48" : (isLightUi ? "#2b7a52" : "#88b594");
    const okRgb = isPaper ? "36,110,72" : (isLightUi ? "43,122,82" : "136,181,148");

    if (isPaper) {
      return {
        theme: curTheme,
        isPaper: true,
        isLightUi: true,
        signal: signalText,
        signalText,
        signalFill: curAccent,
        signalRgb: sigRgb,
        signalInk: contrastInk(curAccent),
        ok: okHex,
        okRgb,
        alert: "#c94035",
        bg: "#f6f4ee",
        starLo: "rgba(24,28,32,0.12)",
        starHi: "rgba(24,28,32,0.28)",
        grid: "rgba(24,28,32,0.16)",
        ecliptic: "rgba(24,28,32,0.14)",
        ruler: "rgba(24,28,32,0.34)",
        orbit: "rgba(24,28,32,0.26)",
        ink: "#141618",
        inkMid: "#43494f",
        inkDim: "#687077",
        badgeBg: "rgba(246,244,238,0.94)",
        badgeRule: "#c9c4b8",
        umbraFill: "rgba(20,24,28,0.10)",
        umbraStroke: "rgba(20,24,28,0.22)",
        satFill: "rgba(20,22,24,0.85)",
        debFill: "rgba(105,112,118,0.52)",
        astFill: "rgba(65,70,76,0.72)",
        derStroke: "#5e656c",
        prbMine: "#141618",
        prbOther: "#50575e",
        linkDirect: "rgba(20,22,24,0.36)",
        bodyFill: "#ebe8df",
        bodyStroke: "#1a1d20",
        bodyGrid: "rgba(20,22,24,0.18)",
        bodyShade: "rgba(20,22,24,0.16)",
        sunFill: "#1a1d20",
        plotBg: "#f6f4ee",
        plotBarDim: "#b8b3a6",
        plotBarHi: "#2b3035",
      };
    }

    return {
      theme: curTheme,
      isPaper: false,
      isLightUi,
      signal: signalText,
      signalText,
      signalFill: curAccent,
      signalRgb: sigRgb,
      signalInk: contrastInk(curAccent),
      ok: "#88b594",
      okRgb: "136,181,148",
      alert: "#d85a4a",
      bg: "#0a0c0d",
      starLo: "rgba(229,227,221,0.26)",
      starHi: "rgba(229,227,221,0.58)",
      grid: "rgba(130,138,144,0.22)",
      ecliptic: "rgba(116,124,130,0.16)",
      ruler: "rgba(150,156,160,0.42)",
      orbit: "rgba(140,146,150,0.22)",
      ink: "#e8e6e0",
      inkMid: "#b6b8b5",
      inkDim: "#7c8185",
      badgeBg: "rgba(10,12,13,0.92)",
      badgeRule: "#3a3f43",
      umbraFill: "rgba(6,8,10,0.44)",
      umbraStroke: "rgba(120,126,132,0.22)",
      satFill: "rgba(229,227,221,0.85)",
      debFill: "rgba(130,136,142,0.52)",
      astFill: "rgba(182,184,181,0.68)",
      derStroke: "#9da2a6",
      prbMine: "#e8e6e0",
      prbOther: "#b6b8b5",
      linkDirect: "rgba(232,230,224,0.34)",
      bodyFill: "#202428",
      bodyStroke: "rgba(232,230,224,0.32)",
      bodyGrid: "rgba(232,230,224,0.12)",
      bodyShade: "rgba(8,10,11,0.72)",
      sunFill: "#f2f0ea",
      plotBg: "#0a0c0d",
      plotBarDim: "#565b5f",
      plotBarHi: "#cfd1cd",
    };
  }

  function applyDom() {
    cachedPalette = buildPalette();
    const root = document.documentElement;
    root.dataset.theme = curTheme;
    root.style.setProperty("--signal", cachedPalette.signal);
    root.style.setProperty("--signal-text", cachedPalette.signalText);
    root.style.setProperty("--signal-fill", curAccent);
    root.style.setProperty("--signal-rgb", cachedPalette.signalRgb);
    root.style.setProperty("--signal-ink", cachedPalette.signalInk);

    const metaTheme = document.querySelector('meta[name="theme-color"]');
    if (metaTheme) metaTheme.setAttribute("content", curTheme === "dark" ? "#0c0e10" : "#f4f2ec");

    updateControls();
  }

  function updateControls() {
    const tInfo = THEMES.find(t => t.id === curTheme) || THEMES[0];
    document.querySelectorAll("[data-theme-toggle]").forEach(btn => {
      btn.textContent = tInfo.short;
      btn.title = `Theme: ${tInfo.label} (click to cycle Dark / Light / Paper)`;
    });
    document.querySelectorAll("[data-accent-swatch]").forEach(dot => {
      dot.style.background = curAccent;
    });
    document.querySelectorAll("[data-accent-btn]").forEach(btn => {
      btn.title = `Highlight Color (${curAccent.toUpperCase()}) — click to customize`;
    });
  }

  function notify() {
    listeners.forEach(fn => {
      try { fn(cachedPalette); } catch (_) {}
    });
  }

  function setTheme(next) {
    if (next !== "dark" && next !== "light" && next !== "paper") return;
    curTheme = next;
    try { localStorage.setItem(THEME_KEY, curTheme); } catch (_) {}
    applyDom();
    notify();
  }

  function cycleTheme() {
    const idx = THEMES.findIndex(t => t.id === curTheme);
    setTheme(THEMES[(idx + 1) % THEMES.length].id);
    return curTheme;
  }

  function setAccent(hex) {
    curAccent = sanitizeHex(hex);
    try { localStorage.setItem(ACCENT_KEY, curAccent); } catch (_) {}
    applyDom();
    notify();
  }

  function closeAccentPopover() {
    if (activePopEl && activePopEl.parentNode) activePopEl.parentNode.removeChild(activePopEl);
    activePopEl = null;
  }

  function toggleAccentPopover(anchorEl) {
    if (activePopEl) {
      const same = activePopEl._anchor === anchorEl;
      closeAccentPopover();
      if (same) return;
    }
    const pop = document.createElement("div");
    pop.className = "accent-popover";
    pop._anchor = anchorEl;
    pop.innerHTML = `
      <div class="ap-head">
        <span>HIGHLIGHT COLOR</span>
        <code id="ap-hex">${curAccent.toUpperCase()}</code>
      </div>
      <div class="ap-swatches">
        ${ACCENT_PRESETS.map(p => `<button type="button" class="ap-dot ${p.hex === curAccent ? "on" : ""}" data-pick-hex="${p.hex}" title="${p.name}" style="background:${p.hex};"></button>`).join("")}
      </div>
      <div class="ap-custom">
        <label for="ap-color-inp">CUSTOM</label>
        <input type="color" id="ap-color-inp" value="${curAccent}">
        <button type="button" class="meta-btn" id="ap-reset">RESET</button>
      </div>
      <div class="ap-themes">
        ${THEMES.map(t => `<button type="button" class="meta-btn ${t.id === curTheme ? "on-theme" : ""}" data-pick-theme="${t.id}">${t.short}</button>`).join("")}
      </div>`;
    document.body.appendChild(pop);
    activePopEl = pop;

    const rc = anchorEl.getBoundingClientRect();
    const pw = 236;
    const left = Math.max(10, Math.min(window.innerWidth - pw - 10, rc.right - pw));
    const top = Math.min(window.innerHeight - 190, rc.bottom + 6);
    pop.style.left = `${left}px`;
    pop.style.top = `${top}px`;

    const refreshPop = () => {
      const hexEl = pop.querySelector("#ap-hex");
      if (hexEl) hexEl.textContent = curAccent.toUpperCase();
      const inp = pop.querySelector("#ap-color-inp");
      if (inp) inp.value = curAccent;
      pop.querySelectorAll("[data-pick-hex]").forEach(b => {
        b.classList.toggle("on", b.getAttribute("data-pick-hex") === curAccent);
      });
      pop.querySelectorAll("[data-pick-theme]").forEach(b => {
        b.classList.toggle("on-theme", b.getAttribute("data-pick-theme") === curTheme);
      });
    };

    pop.querySelectorAll("[data-pick-hex]").forEach(b => {
      b.onclick = () => { setAccent(b.getAttribute("data-pick-hex")); refreshPop(); };
    });
    pop.querySelectorAll("[data-pick-theme]").forEach(b => {
      b.onclick = () => { setTheme(b.getAttribute("data-pick-theme")); refreshPop(); };
    });
    pop.querySelector("#ap-color-inp").oninput = ev => { setAccent(ev.target.value); refreshPop(); };
    pop.querySelector("#ap-reset").onclick = () => { setAccent(DEFAULT_ACCENT); refreshPop(); };
  }

  function bindControls() {
    updateControls();
    document.querySelectorAll("[data-theme-toggle]").forEach(btn => {
      if (btn._orbitThemeBound) return;
      btn._orbitThemeBound = true;
      btn.addEventListener("click", () => cycleTheme());
    });
    document.querySelectorAll("[data-accent-btn]").forEach(btn => {
      if (btn._orbitAccentBound) return;
      btn._orbitAccentBound = true;
      btn.addEventListener("click", ev => {
        ev.stopPropagation();
        toggleAccentPopover(btn);
      });
    });
    if (!global._orbitThemeDocClick) {
      global._orbitThemeDocClick = true;
      document.addEventListener("click", ev => {
        if (activePopEl && !activePopEl.contains(ev.target)) closeAccentPopover();
      });
      document.addEventListener("keydown", ev => {
        if (ev.key === "Escape" && activePopEl) closeAccentPopover();
      });
    }
  }

  applyDom();
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", bindControls);
  } else {
    bindControls();
  }

  global.OrbitTheme = {
    THEMES,
    ACCENT_PRESETS,
    DEFAULT_THEME,
    DEFAULT_ACCENT,
    getTheme: () => curTheme,
    getAccent: () => curAccent,
    getPalette: () => cachedPalette || buildPalette(),
    setTheme,
    cycleTheme,
    setAccent,
    bindControls,
    toggleAccentPopover,
    closeAccentPopover,
    subscribe: fn => { listeners.add(fn); return () => listeners.delete(fn); },
  };
})(typeof window !== "undefined" ? window : globalThis);
