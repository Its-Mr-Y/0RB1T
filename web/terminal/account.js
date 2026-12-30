// 0RB1T v4 (0RB1T.MR-Y.DEV) -- Self-Hosted Proxmox Accounts & Cloud Save Sync Client
// Zero-friction guest-first design: players start immediately offline and can sign in anytime to sync across devices.
(function (global) {
  "use strict";

  const SESSION_KEY = "0rb1t_account_session_v4";
  const API_URL_KEY = "0rb1t_account_api_v4";

  let hooks = {
    getState: () => null,
    applyCloudState: () => {},
    onMessage: () => {},
    onPlayClick: () => {},
    onPlaySignal: () => {},
  };

  let session = loadSession();
  let syncState = session ? "idle" : "guest"; // guest | idle | syncing | synced | offline | conflict
  let conflictInfo = null; // { serverRevision, serverUpdatedAt, pendingAction }
  let pendingRecoveryKey = "";
  let syncDebounceTimer = null;
  let lastAutoSyncMs = 0;
  let activeModalEl = null;

  function loadSession() {
    try {
      const raw = localStorage.getItem(SESSION_KEY);
      if (!raw) return null;
      const s = JSON.parse(raw);
      if (s && typeof s.token === "string" && s.token.length >= 16 && typeof s.handle === "string") {
        return {
          token: s.token,
          handle: s.handle,
          agencyId: s.agencyId || "POS-ALPHA",
          revision: Number(s.revision || 0),
          updatedAt: Number(s.updatedAt || 0),
          syncedAt: Number(s.syncedAt || 0),
        };
      }
    } catch (_) {}
    return null;
  }

  function saveSession(next) {
    session = next;
    try {
      if (next) localStorage.setItem(SESSION_KEY, JSON.stringify(next));
      else localStorage.removeItem(SESSION_KEY);
    } catch (_) {}
    updateAccountPill();
  }

  function getCustomApiUrl() {
    try { return (localStorage.getItem(API_URL_KEY) || "").trim().replace(/\/+$/, ""); }
    catch (_) { return ""; }
  }

  function setCustomApiUrl(url) {
    const clean = String(url || "").trim().replace(/\/+$/, "");
    try {
      if (clean) localStorage.setItem(API_URL_KEY, clean);
      else localStorage.removeItem(API_URL_KEY);
    } catch (_) {}
  }

  function getApiBase() {
    const custom = getCustomApiUrl();
    if (custom) return custom;
    const h = (location && location.hostname || "").toLowerCase();
    if (h === "0rb1t.mr-y.dev" || h === "localhost" || h === "127.0.0.1") {
      return ""; // Same-origin: CT 101 Caddy or local dev proxy routes /api/* -> Odin backend
    }
    return "https://0rb1t.mr-y.dev";
  }

  function escHtml(s) {
    return String(s == null ? "" : s)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function fmtMoney(n) {
    const sign = n < 0 ? "-" : "";
    const a = Math.abs(Number(n) || 0);
    if (a >= 1e6) return `${sign}$${(a / 1e6).toFixed(2)}M`;
    if (a >= 1e3) return `${sign}$${(a / 1e3).toFixed(1)}k`;
    return `${sign}$${Math.round(a)}`;
  }

  function fmtWhen(unixS) {
    if (!unixS) return "Never";
    try {
      return new Date(unixS * 1000).toLocaleString(undefined, { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
    } catch (_) {
      return `${unixS}`;
    }
  }

  async function apiCall(method, path, bodyObj, useAuth) {
    const base = getApiBase();
    const url = `${base}${path}`;
    const headers = { "Content-Type": "application/json" };
    if (useAuth && session && session.token) {
      headers.Authorization = `Bearer ${session.token}`;
    }
    const opts = { method, headers };
    if (bodyObj !== undefined) {
      opts.body = typeof bodyObj === "string" ? bodyObj : JSON.stringify(bodyObj);
    }
    const res = await fetch(url, opts);
    let data = {};
    try { data = await res.json(); } catch (_) {}
    return { ok: res.ok, status: res.status, data };
  }

  function extractProgressSummary(st) {
    const E = global.OrbitEngine;
    const pr = (E && E.evaluateProgress) ? E.evaluateProgress(st) : (st && st.progress) || {};
    const m = pr.milestones || {};
    let mask = 0;
    if (m.observe) mask |= 1;
    if (m.research) mask |= 2;
    if (m.contract) mask |= 4;
    if (m.launchSat) mask |= 8;
    if (m.profitable) mask |= 16;
    const ownedSats = (st && Array.isArray(st.objects))
      ? st.objects.filter(o => o.alive && o.owner === st.agency?.id && (o.kind === "PRB" || o.kind === "STN")).length
      : 0;
    return {
      rank: pr.rank || "CADET",
      milestones_mask: mask,
      funds_usd: Math.round(st?.agency?.funds || 0),
      sats_deployed: ownedSats,
      science_sold: Math.round(st?.agency?.scienceSold || 0),
      contracts_done: (st?.agency?.contracts || []).filter(c => c.completed).length,
      passive_daily: (E && E.computeDailyCashflow) ? Math.round(E.computeDailyCashflow(st).incomeDaily) : 0,
    };
  }

  function localHasMeaningfulProgress(st) {
    if (!st) return false;
    const pr = st.progress || {};
    const s = pr.stats || {};
    return Boolean(
      (s.opsDone || 0) > 0 ||
      (s.scienceSoldCount || 0) > 0 ||
      (s.contractsClaimed || 0) > 0 ||
      (s.satsLaunched || 0) > 0 ||
      (st.agency?.scienceSold || 0) > 0 ||
      (st.agency?.contracts || []).some(c => c.completed)
    );
  }

  function updateAccountPill() {
    const btn = document.getElementById("btn-account");
    if (!btn) return;
    btn.classList.remove("ok-pill", "warn-pill", "sig-pill");
    if (!session) {
      btn.textContent = "GUEST · SIGN IN";
      btn.title = "Create an account or sign in to cloud-sync your 0RB1T progress";
      return;
    }
    const h = `@${session.handle.toUpperCase()}`;
    if (syncState === "conflict") {
      btn.textContent = `${h} · CONFLICT !`;
      btn.classList.add("sig-pill");
      btn.title = "Cloud save conflict — click to choose Local or Cloud save";
    } else if (syncState === "syncing") {
      btn.textContent = `${h} · SYNCING…`;
      btn.title = "Syncing save to 0RB1T Proxmox server";
    } else if (syncState === "synced") {
      btn.textContent = `${h} · SYNCED ✓`;
      btn.classList.add("ok-pill");
      btn.title = `Signed in as @${session.handle} (Rev #${session.revision})`;
    } else if (syncState === "offline") {
      btn.textContent = `${h} · LOCAL`;
      btn.classList.add("warn-pill");
      btn.title = "Server unreachable — saving locally until connection returns";
    } else {
      btn.textContent = `${h} · CLOUD`;
      btn.classList.add("ok-pill");
      btn.title = `Signed in as @${session.handle}`;
    }
  }

  async function uploadSave(forceOverwrite) {
    if (!session) return { ok: false, error: "not_signed_in" };
    const st = hooks.getState();
    if (!st) return { ok: false, error: "no_state" };
    syncState = "syncing";
    updateAccountPill();
    try {
      const E = global.OrbitEngine;
      const pr = (E && E.evaluateProgress) ? E.evaluateProgress(st) : (st.progress || {});
      const cf = (E && E.computeDailyCashflow) ? E.computeDailyCashflow(st) : { netDaily: 0 };
      const m = pr.milestones || {};
      const doneCnt = (m.observe ? 1 : 0) + (m.research ? 1 : 0) + (m.contract ? 1 : 0) + (m.launchSat ? 1 : 0) + (m.profitable ? 1 : 0);
      const payload = {
        app_version: E?.VERSION || "v5",
        sim_now_s: Math.round(st.nowS || 0),
        funds_usd: Math.round(st.agency?.funds || 0),
        expected_revision: session.revision || 0,
        force: Boolean(forceOverwrite),
        rank_level: doneCnt + 1,
        first_sat_name: pr.firstSatName || "",
        daily_net_usd: Math.round(cf.netDaily || 0),
        milestones: m,
        stats: pr.stats || {},
        save: st,
      };
      const res = await apiCall("PUT", "/api/v1/account/save", payload, true);
      if (res.ok && res.data && res.data.ok) {
        conflictInfo = null;
        saveSession(Object.assign({}, session, {
          revision: Number(res.data.revision || (session.revision + 1)),
          updatedAt: Number(res.data.updated_s || res.data.updated_at || Math.floor(Date.now() / 1000)),
          syncedAt: Math.floor(Date.now() / 1000),
        }));
        syncState = "synced";
        lastAutoSyncMs = Date.now();
        updateAccountPill();
        return { ok: true, revision: session.revision };
      }
      if (res.status === 409) {
        const c = res.data?.cloud || {};
        syncState = "conflict";
        conflictInfo = {
          serverRevision: Number(c.revision || res.data?.current_revision || 0),
          serverUpdatedAt: Number(c.updated_s || res.data?.updated_at || 0),
          serverFunds: c.funds_usd != null ? Number(c.funds_usd) : null,
          reason: "Another device saved a newer version of your agency.",
        };
        updateAccountPill();
        hooks.onMessage(`Cloud save conflict (server Rev #${conflictInfo.serverRevision}). Click @${session.handle.toUpperCase()} to resolve.`);
        return { ok: false, conflict: true, serverRevision: conflictInfo.serverRevision };
      }
      if (res.status === 401) {
        saveSession(null);
        syncState = "guest";
        updateAccountPill();
        hooks.onMessage("Session expired — please sign in again to resume cloud sync.");
        return { ok: false, error: "unauthorized" };
      }
      syncState = "offline";
      updateAccountPill();
      return { ok: false, error: res.data?.error || `http_${res.status}` };
    } catch (_) {
      syncState = "offline";
      updateAccountPill();
      return { ok: false, error: "network_error" };
    }
  }

  async function downloadSave() {
    if (!session) return { ok: false, error: "not_signed_in" };
    syncState = "syncing";
    updateAccountPill();
    try {
      const res = await apiCall("GET", "/api/v1/account/save", undefined, true);
      if (res.status === 404 && res.data?.error === "no_cloud_save") {
        syncState = "synced";
        updateAccountPill();
        return { ok: true, empty: true };
      }
      if (res.ok && res.data && res.data.ok) {
        if (!res.data.save || typeof res.data.save !== "object") {
          syncState = "synced";
          updateAccountPill();
          return { ok: true, empty: true };
        }
        conflictInfo = null;
        saveSession(Object.assign({}, session, {
          revision: Number(res.data.revision || 0),
          updatedAt: Number(res.data.updated_s || res.data.updated_at || 0),
          syncedAt: Math.floor(Date.now() / 1000),
        }));
        syncState = "synced";
        updateAccountPill();
        hooks.applyCloudState(res.data.save, session.revision);
        hooks.onPlaySignal();
        hooks.onMessage(`Loaded cloud save for @${session.handle} (Rev #${session.revision}).`);
        return { ok: true, revision: session.revision };
      }
      if (res.status === 401) {
        saveSession(null);
        syncState = "guest";
        updateAccountPill();
        return { ok: false, error: "unauthorized" };
      }
      syncState = "offline";
      updateAccountPill();
      return { ok: false, error: res.data?.error || `http_${res.status}` };
    } catch (_) {
      syncState = "offline";
      updateAccountPill();
      return { ok: false, error: "network_error" };
    }
  }

  async function refreshMeOnBoot() {
    if (!session) return;
    try {
      const res = await apiCall("GET", "/api/v1/account/me", undefined, true);
      if (res.ok && res.data && res.data.ok) {
        const c = res.data.cloud || {};
        const srvRev = Number(c.revision || res.data.save_revision || 0);
        const srvUpd = Number(c.updated_s || res.data.save_updated_at || 0);
        if (res.data.has_save && srvRev > (session.revision || 0)) {
          syncState = "conflict";
          conflictInfo = {
            serverRevision: srvRev,
            serverUpdatedAt: srvUpd,
            serverFunds: c.funds_usd != null ? Number(c.funds_usd) : null,
            reason: "A newer cloud save is available from another shift or device.",
          };
          updateAccountPill();
          hooks.onMessage(`Newer cloud save found (Rev #${srvRev}) for @${session.handle} — click account pill to load.`);
        } else {
          syncState = "synced";
          updateAccountPill();
        }
      } else if (res.status === 401) {
        saveSession(null);
        syncState = "guest";
        updateAccountPill();
      } else {
        syncState = "offline";
        updateAccountPill();
      }
    } catch (_) {
      syncState = "offline";
      updateAccountPill();
    }
  }

  function onLocalSave(immediate) {
    if (!session || syncState === "conflict") return;
    if (syncDebounceTimer) clearTimeout(syncDebounceTimer);
    const delay = immediate ? 350 : Math.max(2500, 8000 - (Date.now() - lastAutoSyncMs));
    syncDebounceTimer = setTimeout(() => {
      syncDebounceTimer = null;
      if (session && syncState !== "conflict") uploadSave(false);
    }, delay);
  }

  function closeModal() {
    if (!activeModalEl) return;
    const el = activeModalEl;
    activeModalEl = null;
    el.classList.add("hidden");
    setTimeout(() => { if (el.parentNode) el.parentNode.removeChild(el); }, 200);
  }

  function errorText(code) {
    const map = {
      invalid_handle: "Handle must be 3–24 characters (letters, numbers, _ or -).",
      weak_password: "Password must be at least 8 characters.",
      handle_taken: "That handle is already registered. Try signing in or pick another handle.",
      invalid_credentials: "Incorrect handle or password.",
      invalid_recovery_key: "Handle or recovery key did not match.",
      rate_limited: "Too many auth attempts. Please wait a few minutes and try again.",
      payload_too_large: "Save file exceeds the 4 MiB server cap.",
      save_too_large: "Save file exceeds the 3.5 MB server save cap.",
      network_error: "Could not reach the 0RB1T account server. Your local save is safe.",
    };
    return map[code] || `Request failed (${code || "error"}).`;
  }

  function openModal(initialTab) {
    closeModal();
    const ov = document.createElement("div");
    ov.className = "modal-backdrop";
    ov.id = "account-modal";
    activeModalEl = ov;
    document.body.appendChild(ov);
    ov.onclick = ev => { if (ev.target === ov) closeModal(); };

    let tab = initialTab || (session ? "account" : "signin");
    let feedback = { kind: "", text: "" };
    let busy = false;

    function render() {
      const st = hooks.getState();
      const E = global.OrbitEngine;
      const pr = (E && E.evaluateProgress && st) ? E.evaluateProgress(st) : (st?.progress || { rank: "CADET", milestones: {} });
      const m = pr.milestones || {};
      const mDone = (m.observe ? 1 : 0) + (m.research ? 1 : 0) + (m.contract ? 1 : 0) + (m.launchSat ? 1 : 0) + (m.profitable ? 1 : 0);
      const days = st ? Math.floor((st.nowS - st.epoch) / 86400) : 0;
      const fundsTxt = fmtMoney(st?.agency?.funds || 0);
      const apiBaseDisplay = getApiBase() || `${location.origin} (same-origin Proxmox)`;

      let bodyHtml = "";

      if (pendingRecoveryKey) {
        bodyHtml = `
          <div class="hk">0RB1T ACCOUNT CREATED // ONE-TIME RECOVERY KEY</div>
          <div class="ht">SAVE YOUR RECOVERY KEY</div>
          <div class="hl">Welcome aboard, <b>@${escHtml(session?.handle || "")}</b>! Copy and store this recovery key somewhere safe. 0RB1T does not collect email addresses — this key is shown <b>only once</b> and lets you reset your password if you forget it.</div>
          <div class="recovery-box">
            <code id="acct-rec-code">${escHtml(pendingRecoveryKey)}</code>
            <button class="btn sm on" id="acct-rec-copy" type="button">COPY KEY</button>
          </div>
          ${feedback.text ? `<div class="acct-msg ${feedback.kind}">${escHtml(feedback.text)}</div>` : ""}
          <div class="modal-actions" style="margin-top:12px;">
            <button class="btn cta" id="acct-rec-done" type="button">I SAVED MY KEY · CONTINUE</button>
          </div>`;
      } else if (session) {
        bodyHtml = `
          <div class="hk">0RB1T SELF-HOSTED ACCOUNT // CLOUD SYNC</div>
          <div class="ht">@${escHtml(session.handle.toUpperCase())}</div>
          ${conflictInfo ? `
            <div class="decision-card" style="margin-bottom:12px;">
              <div class="dt">▲ CLOUD SAVE CONFLICT (SERVER REV #${conflictInfo.serverRevision} vs LOCAL REV #${session.revision})</div>
              <div class="dd">${escHtml(conflictInfo.reason)}<br>
                <b>Local Browser:</b> T+${days}d · ${fundsTxt} · ${mDone}/5 milestones<br>
                <b>Cloud Server:</b> Rev #${conflictInfo.serverRevision}${conflictInfo.serverFunds != null ? ` · ${fmtMoney(conflictInfo.serverFunds)}` : ""} · updated ${escHtml(fmtWhen(conflictInfo.serverUpdatedAt))}
              </div>
              <div class="toolbar" style="margin-bottom:0;">
                <button class="btn sm on" id="acct-use-cloud" type="button" ${busy ? "disabled" : ""}>LOAD CLOUD SAVE</button>
                <button class="btn sm signal" id="acct-push-local" type="button" ${busy ? "disabled" : ""}>OVERWRITE CLOUD WITH LOCAL</button>
              </div>
            </div>` : ""}
          <div class="kv-list">
            <div class="kv-row"><span class="k">Rank &amp; Milestones</span><span class="v ok">${escHtml(pr.rank || "CADET")} (${mDone}/5)</span></div>
            <div class="kv-row"><span class="k">Local Save</span><span class="v">T+${days}d · ${fundsTxt}</span></div>
            <div class="kv-row"><span class="k">Cloud Revision</span><span class="v">Rev #${session.revision || 0} (${escHtml(syncState.toUpperCase())})</span></div>
            <div class="kv-row"><span class="k">Last Sync</span><span class="v">${escHtml(fmtWhen(session.syncedAt || session.updatedAt))}</span></div>
            <div class="kv-row"><span class="k">Server</span><span class="v dim">${escHtml(apiBaseDisplay)}</span></div>
          </div>
          ${feedback.text ? `<div class="acct-msg ${feedback.kind}">${escHtml(feedback.text)}</div>` : ""}
          <div class="toolbar" style="margin-top:8px;">
            <button class="btn on" id="acct-sync-now" type="button" style="flex:1;" ${busy ? "disabled" : ""}>SYNC NOW</button>
            <button class="btn" id="acct-pull-cloud" type="button" style="flex:1;" ${busy ? "disabled" : ""}>PULL CLOUD SAVE</button>
          </div>
          <div class="modal-actions" style="margin-top:8px;">
            <button class="btn danger" id="acct-logout" type="button" ${busy ? "disabled" : ""}>SIGN OUT</button>
            <button class="btn" id="acct-close" type="button">CLOSE</button>
          </div>`;
      } else {
        bodyHtml = `
          <div class="hk">0RB1T CLOUD ACCOUNTS // SELF-HOSTED ON PROXMOX</div>
          <div class="ht">SYNC YOUR AGENCY ACROSS DEVICES</div>
          <div class="hl">Playing as <b>Guest</b> (local save: T+${days}d, ${fundsTxt}, ${mDone}/5 milestones). Create a free handle or sign in to keep your fleet, treasury, and ORBI progress synced.</div>
          <div class="seg-strip three" style="margin-bottom:12px;">
            <button type="button" id="tab-signin" class="${tab === "signin" ? "on" : ""}">SIGN IN</button>
            <button type="button" id="tab-register" class="${tab === "register" ? "on" : ""}">CREATE ACCOUNT</button>
            <button type="button" id="tab-recover" class="${tab === "recover" ? "on" : ""}">RECOVER KEY</button>
          </div>
          <form id="acct-form" autocomplete="on">
            <div class="acct-field">
              <label for="acct-handle">CALLSIGN / HANDLE (3–24 chars: A-Z, 0-9, _ -)</label>
              <input class="search" id="acct-handle" type="text" required minlength="3" maxlength="24" placeholder="e.g. Commander_Y" autocomplete="username">
            </div>
            ${tab === "recover" ? `
              <div class="acct-field">
                <label for="acct-key">RECOVERY KEY (0RB1T-XXXX-XXXX-XXXX-XXXX)</label>
                <input class="search" id="acct-key" type="text" required placeholder="0RB1T-XXXX-XXXX-XXXX-XXXX">
              </div>` : ""}
            <div class="acct-field">
              <label for="acct-pass">${tab === "recover" ? "NEW PASSWORD (8+ chars)" : "PASSWORD (8+ chars)"}</label>
              <input class="search" id="acct-pass" type="password" required minlength="8" maxlength="128" placeholder="At least 8 characters" autocomplete="${tab === "signin" ? "current-password" : "new-password"}">
            </div>
            ${feedback.text ? `<div class="acct-msg ${feedback.kind}">${escHtml(feedback.text)}</div>` : ""}
            <div class="modal-actions" style="margin-top:10px;">
              <button class="btn cta" id="acct-submit" type="submit" ${busy ? "disabled" : ""}>${
                busy ? "WORKING…" : (tab === "register" ? "CREATE ACCOUNT & SYNC SAVE" : (tab === "recover" ? "RESET PASSWORD & SIGN IN" : "SIGN IN"))
              }</button>
              <button class="btn" id="acct-close" type="button">PLAY AS GUEST</button>
            </div>
          </form>
          <details class="tech-drawer" style="margin-top:12px;">
            <summary><span>ADVANCED: SELF-HOSTED SERVER URL</span><span>▸</span></summary>
            <div class="tech-inner">
              <div class="dim" style="font-size:11px;margin-bottom:6px;">Active: <b>${escHtml(apiBaseDisplay)}</b>. Leave blank for automatic same-origin / 0rb1t.mr-y.dev.</div>
              <div class="toolbar" style="margin-bottom:0;">
                <input class="search" id="acct-api-url" value="${escHtml(getCustomApiUrl())}" placeholder="https://0rb1t.mr-y.dev">
                <button class="btn sm" id="acct-api-save" type="button">SAVE URL</button>
              </div>
            </div>
          </details>`;
      }

      ov.innerHTML = `<div class="modal-card">${bodyHtml}</div>`;

      const closeBtn = ov.querySelector("#acct-close");
      if (closeBtn) closeBtn.onclick = closeModal;

      if (pendingRecoveryKey) {
        ov.querySelector("#acct-rec-copy").onclick = async () => {
          try { await navigator.clipboard.writeText(pendingRecoveryKey); feedback = { kind: "ok", text: "Recovery key copied to clipboard." }; }
          catch (_) { feedback = { kind: "warn", text: "Select and copy the key manually above." }; }
          render();
        };
        ov.querySelector("#acct-rec-done").onclick = () => {
          pendingRecoveryKey = "";
          feedback = { kind: "", text: "" };
          render();
        };
        return;
      }

      if (session) {
        const bUseCloud = ov.querySelector("#acct-use-cloud");
        if (bUseCloud) bUseCloud.onclick = async () => {
          busy = true; feedback = { kind: "", text: "Downloading cloud save…" }; render();
          const r = await downloadSave();
          busy = false;
          feedback = r.ok ? { kind: "ok", text: `Loaded cloud save (Rev #${r.revision || 0}).` } : { kind: "crit", text: errorText(r.error) };
          render();
        };
        const bPushLocal = ov.querySelector("#acct-push-local");
        if (bPushLocal) bPushLocal.onclick = async () => {
          busy = true; feedback = { kind: "", text: "Uploading local save to cloud…" }; render();
          const r = await uploadSave(true);
          busy = false;
          feedback = r.ok ? { kind: "ok", text: `Cloud updated to Rev #${r.revision}.` } : { kind: "crit", text: errorText(r.error) };
          render();
        };
        ov.querySelector("#acct-sync-now").onclick = async () => {
          busy = true; feedback = { kind: "", text: "Syncing to server…" }; render();
          const r = await uploadSave(false);
          busy = false;
          if (r.ok) { hooks.onPlaySignal(); feedback = { kind: "ok", text: `Synced to cloud (Rev #${r.revision}).` }; }
          else if (r.conflict) feedback = { kind: "warn", text: `Server has newer Rev #${r.serverRevision}. Choose Cloud or Local above.` };
          else feedback = { kind: "crit", text: errorText(r.error) };
          render();
        };
        ov.querySelector("#acct-pull-cloud").onclick = async () => {
          busy = true; feedback = { kind: "", text: "Fetching latest cloud save…" }; render();
          const r = await downloadSave();
          busy = false;
          if (r.ok) feedback = r.empty ? { kind: "warn", text: "No cloud save stored yet — click SYNC NOW to upload." } : { kind: "ok", text: `Loaded cloud save (Rev #${r.revision}).` };
          else feedback = { kind: "crit", text: errorText(r.error) };
          render();
        };
        ov.querySelector("#acct-logout").onclick = async () => {
          busy = true; render();
          try { await apiCall("POST", "/api/v1/auth/logout", {}, true); } catch (_) {}
          saveSession(null);
          conflictInfo = null;
          syncState = "guest";
          updateAccountPill();
          hooks.onMessage("Signed out. Your local browser save remains intact.");
          busy = false;
          tab = "signin";
          feedback = { kind: "ok", text: "Signed out cleanly." };
          render();
        };
        return;
      }

      ov.querySelector("#tab-signin").onclick = () => { hooks.onPlayClick(); tab = "signin"; feedback = { kind: "", text: "" }; render(); };
      ov.querySelector("#tab-register").onclick = () => { hooks.onPlayClick(); tab = "register"; feedback = { kind: "", text: "" }; render(); };
      ov.querySelector("#tab-recover").onclick = () => { hooks.onPlayClick(); tab = "recover"; feedback = { kind: "", text: "" }; render(); };

      const saveUrlBtn = ov.querySelector("#acct-api-save");
      if (saveUrlBtn) saveUrlBtn.onclick = () => {
        setCustomApiUrl(ov.querySelector("#acct-api-url").value);
        feedback = { kind: "ok", text: `Server URL set to ${getApiBase() || "same-origin"}.` };
        render();
      };

      ov.querySelector("#acct-form").onsubmit = async ev => {
        ev.preventDefault();
        if (busy) return;
        const handle = (ov.querySelector("#acct-handle").value || "").trim();
        const password = ov.querySelector("#acct-pass").value || "";
        const recKey = tab === "recover" ? (ov.querySelector("#acct-key").value || "").trim() : "";
        busy = true;
        feedback = { kind: "", text: "Contacting 0RB1T server…" };
        render();
        try {
          if (tab === "register") {
            const stNow = hooks.getState();
            const res = await apiCall("POST", "/api/v1/auth/register", {
              handle, password, agency_id: stNow?.agency?.id || "POS-ALPHA",
            }, false);
            if (!res.ok || !res.data?.ok) {
              busy = false; feedback = { kind: "crit", text: errorText(res.data?.error || `http_${res.status}`) }; render(); return;
            }
            saveSession({
              token: res.data.token,
              handle: res.data.account?.handle || handle,
              agencyId: res.data.account?.agency_id || "POS-ALPHA",
              revision: 0,
              updatedAt: 0,
              syncedAt: 0,
            });
            pendingRecoveryKey = res.data.recovery_key || "";
            hooks.onPlaySignal();
            const up = await uploadSave(true);
            busy = false;
            feedback = up.ok
              ? { kind: "ok", text: `Local save automatically synced to cloud (Rev #${up.revision}).` }
              : { kind: "warn", text: "Account created, but initial save upload will retry shortly." };
            hooks.onMessage(`Account @${session.handle} created & cloud sync active.`);
            render();
          } else if (tab === "signin") {
            const res = await apiCall("POST", "/api/v1/auth/login", { handle, password }, false);
            if (!res.ok || !res.data?.ok) {
              busy = false; feedback = { kind: "crit", text: errorText(res.data?.error || `http_${res.status}`) }; render(); return;
            }
            const c = res.data.cloud || {};
            const hasCloud = Boolean(res.data.has_save);
            const srvRev = Number(c.revision || res.data.save_revision || 0);
            const srvUpd = Number(c.updated_s || res.data.save_updated_at || 0);
            saveSession({
              token: res.data.token,
              handle: res.data.account?.handle || handle,
              agencyId: res.data.account?.agency_id || "POS-ALPHA",
              revision: srvRev,
              updatedAt: srvUpd,
              syncedAt: 0,
            });
            hooks.onPlaySignal();
            const stNow = hooks.getState();
            if (hasCloud && srvRev > 0) {
              if (!localHasMeaningfulProgress(stNow)) {
                const dl = await downloadSave();
                busy = false;
                feedback = dl.ok
                  ? { kind: "ok", text: `Signed in & loaded cloud save (Rev #${dl.revision}).` }
                  : { kind: "warn", text: "Signed in, but could not download cloud save yet." };
              } else {
                syncState = "conflict";
                conflictInfo = {
                  serverRevision: srvRev,
                  serverUpdatedAt: srvUpd,
                  serverFunds: c.funds_usd != null ? Number(c.funds_usd) : null,
                  reason: "Both this browser and your cloud account have active saves. Pick which one to keep:",
                };
                updateAccountPill();
                busy = false;
                feedback = { kind: "warn", text: "Choose Cloud Save or Local Save above." };
              }
            } else {
              const up = await uploadSave(true);
              busy = false;
              feedback = up.ok
                ? { kind: "ok", text: `Signed in & uploaded local save (Rev #${up.revision}).` }
                : { kind: "warn", text: "Signed in; cloud sync will retry shortly." };
            }
            render();
          } else {
            const res = await apiCall("POST", "/api/v1/auth/recover", {
              handle, recovery_key: recKey, new_password: password,
            }, false);
            if (!res.ok || !res.data?.ok) {
              busy = false; feedback = { kind: "crit", text: errorText(res.data?.error || `http_${res.status}`) }; render(); return;
            }
            saveSession({
              token: res.data.token,
              handle: res.data.account?.handle || handle,
              agencyId: res.data.account?.agency_id || "POS-ALPHA",
              revision: 0,
              updatedAt: 0,
              syncedAt: 0,
            });
            pendingRecoveryKey = res.data.recovery_key || "";
            hooks.onPlaySignal();
            await refreshMeOnBoot();
            busy = false;
            feedback = { kind: "ok", text: "Password reset! Save your new rotated recovery key above." };
            render();
          }
        } catch (_) {
          busy = false;
          feedback = { kind: "crit", text: errorText("network_error") };
          render();
        }
      };
    }

    render();
  }

  function init(userHooks) {
    hooks = Object.assign(hooks, userHooks || {});
    updateAccountPill();
    const btn = document.getElementById("btn-account");
    if (btn) btn.onclick = () => { hooks.onPlayClick(); openModal(); };
    if (session) refreshMeOnBoot();
  }

  global.OrbitAccount = {
    init,
    openModal,
    closeModal,
    uploadSave,
    downloadSave,
    onLocalSave,
    updateAccountPill,
    getSession: () => session,
    getSyncState: () => syncState,
    getApiBase,
  };
})(typeof window !== "undefined" ? window : globalThis);
