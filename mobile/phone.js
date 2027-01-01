// The Android app's additions to the 0RB1T browser terminal. Loaded after app.js, and only inside the app.
// Phone is the native Android bridge exposed by MainActivity.java.
(function () {
  "use strict";
  if (typeof window.Phone === "undefined") return;

  const site = Phone.site() || "https://0rb1t.mr-y.dev";
  const publicHome = site.startsWith("https://") ? site + "/" : "https://0rb1t.mr-y.dev/";

  // Already standalone edge-to-edge inside the app shell.
  try { Object.defineProperty(navigator, "standalone", { value: true }); } catch (_) {}

  // External links open in the phone's browser; the embedded WebView has no second window.
  window.open = function (to) {
    try {
      Phone.openExternal(new URL(String(to || ""), publicHome).href);
    } catch (_) {}
    return window;
  };

  // Display cutout (notch / punch-hole) and soft keyboard insets forwarded from Android.
  const insetStyle = document.createElement("style");
  document.head.appendChild(insetStyle);
  let lastIme = 0;

  window.orbitInsets = function (l, t, r, b, ime) {
    const dpr = Math.max(1, window.devicePixelRatio || 1);
    const pl = Math.ceil((l || 0) / dpr);
    const pt = Math.ceil((t || 0) / dpr);
    const pr = Math.ceil((r || 0) / dpr);
    const pb = Math.ceil(Math.max(b || 0, ime || 0) / dpr);
    insetStyle.textContent =
      `.frame { padding-left: ${pl}px; padding-top: ${pt}px; padding-right: ${pr}px; padding-bottom: ${pb}px; }`;
    if ((ime || 0) > 0 && lastIme === 0) {
      const el = document.activeElement;
      if (el && (el.tagName === "INPUT" || el.tagName === "TEXTAREA")) {
        setTimeout(() => { try { el.scrollIntoView({ block: "center", behavior: "smooth" }); } catch (_) {} }, 80);
      }
    }
    lastIme = ime || 0;
  };

  try {
    const cur = String(Phone.insets() || "").split(",").map(Number);
    if (cur.length === 5 && cur.every(Number.isFinite)) {
      window.orbitInsets(cur[0], cur[1], cur[2], cur[3], cur[4]);
    }
  } catch (_) {}

  // Rewire relative "../" links (meant for /terminal/ on the website) so the app stays inside the terminal.
  const brand = document.querySelector("a.brand");
  if (brand) {
    brand.removeAttribute("href");
    brand.style.cursor = "pointer";
    brand.title = "Return to TRACK view";
    brand.addEventListener("click", ev => {
      ev.preventDefault();
      const firstTab = document.querySelector("#app-dock button");
      if (firstTab) firstTab.click();
    });
  }

  // Keep the top archival micro-strip tidy inside the app (no clipped "INTERNAL DISTRIBUTION" overflow)
  // and place a thumb-friendly UPDATE action cleanly in the console header bar.
  const appChromeStyle = document.createElement("style");
  appChromeStyle.textContent = `
    .meta-strip .hide-xs { display: none !important; }
    .meta-strip > div:last-child { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
    .phone-bar-actions { display: flex; align-items: center; gap: 6px; flex-shrink: 0; margin-left: auto; }
    .phone-bar-actions button {
      background: transparent; color: var(--signal); border: 1px solid var(--signal);
      padding: 3px 8px; font-family: var(--mono); font-size: 10px; font-weight: 700;
      letter-spacing: 0.1em; text-transform: uppercase; cursor: pointer; touch-action: manipulation;
    }
    .phone-bar-actions button:active { background: var(--signal); color: var(--ivory-ink); }
    @media (min-width: 961px) { .phone-bar-actions { margin-left: 0; } }
  `;
  document.head.appendChild(appChromeStyle);

  const metaRight = document.querySelector(".meta-strip > div:last-child");
  if (metaRight) {
    const siteLink = metaRight.querySelector('a[href="../"]');
    if (siteLink) {
      siteLink.href = publicHome;
      siteLink.addEventListener("click", ev => {
        ev.preventDefault();
        Phone.openExternal(publicHome);
      });
    }
  }

  const consoleBar = document.querySelector(".console-bar");
  const appDock = document.getElementById("app-dock");
  if (consoleBar && appDock && typeof Phone.otaEnabled === "function" && Phone.otaEnabled()) {
    const box = document.createElement("div");
    box.className = "phone-bar-actions";
    const upd = document.createElement("button");
    upd.type = "button";
    upd.id = "phone-upd-btn";
    upd.textContent = "UPDATE";
    upd.title = `0RB1T ${Phone.version()} (${(Phone.commit() || "").slice(0, 7)}) — Check for terminal updates`;
    upd.addEventListener("click", ev => {
      ev.preventDefault();
      Phone.update();
    });
    box.appendChild(upd);
    consoleBar.insertBefore(box, appDock);

    // Triggered if a background onResume check downloads and verifies a newer web bundle.
    window.orbitUpdateReady = function (commit) {
      upd.textContent = "RELOAD UPDATE";
      upd.style.background = "var(--signal)";
      upd.style.color = "var(--ivory-ink)";
      upd.title = `Update ${String(commit || "").slice(0, 7)} downloaded and verified — tap to reload`;
      const prompt = document.getElementById("sys-prompt");
      if (prompt) prompt.textContent = `Terminal update ${String(commit || "").slice(0, 7)} ready — tap RELOAD UPDATE.`;
    };

    window.orbitAppUpdateRequired = function () {
      upd.textContent = "GET NEW APK";
      upd.style.background = "var(--signal)";
      upd.style.color = "var(--ivory-ink)";
      upd.title = "A newer 0RB1T Android app is required — tap to download";
    };
  }

  // Intercept ARCHIVE -> EXPORT SAVE (.JSON) blob downloads and hand them to Android's native file saver.
  const blobMap = new Map();
  const origCreate = URL.createObjectURL.bind(URL);
  const origRevoke = URL.revokeObjectURL.bind(URL);
  URL.createObjectURL = function (obj) {
    const u = origCreate(obj);
    if (obj instanceof Blob) blobMap.set(u, obj);
    return u;
  };
  URL.revokeObjectURL = function (u) {
    blobMap.delete(u);
    return origRevoke(u);
  };
  const origAnchorClick = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function () {
    if (this.download && typeof this.href === "string" && this.href.startsWith("blob:") && typeof Phone.exportSave === "function") {
      const blob = blobMap.get(this.href);
      if (blob) {
        const name = this.download;
        blob.text().then(txt => Phone.exportSave(name, txt)).catch(() => {});
        return;
      }
    }
    return origAnchorClick.apply(this, arguments);
  };
  window.orbitExportDone = function (_ok, msg) {
    const el = document.getElementById("sys-prompt");
    if (el && msg) el.textContent = msg;
  };

  // Native Back button: dismiss boot handover or exit 3D follow lock before minimizing the app.
  window.orbitBack = function () {
    const ov = document.querySelector("#handover-modal.modal-backdrop:not(.hidden), .modal-backdrop:not(.hidden)");
    if (ov) { ov.click(); return true; }
    const exitFocus = document.querySelector("#vp-exit-focus");
    if (exitFocus && window.getComputedStyle(exitFocus).display !== "none") {
      exitFocus.click();
      return true;
    }
    return false;
  };

  // Flush localStorage save immediately when Android backgrounds the activity.
  window.orbitAppPause = function () {
    try { window.dispatchEvent(new Event("pagehide")); } catch (_) {}
  };

  // Optional refresh-rate pacing hook (mirrors OSQUB3's Phone.frames).
  let askedRate = -1;
  window.orbitPace = function (most) {
    const rate = most || 0;
    if (rate !== askedRate) Phone.frames(askedRate = rate);
  };
})();
