// 0RB1T v6 — Self-Hosted Proxmox Accounts & Cloud Save Sync Client (ES Module)
// Zero-friction guest-first design; syncs compact Odin save JSON across devices.

import { escHtml, fmtMoney } from "./format.js";

const SESSION_KEY = "0rb1t_account_session_v4";
const API_URL_KEY = "0rb1t_account_api_v4";

function loadSession() {
  try {
    const s = JSON.parse(localStorage.getItem(SESSION_KEY) || "null");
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
  const h = (location?.hostname || "").toLowerCase();
  if (h === "0rb1t.mr-y.dev" || h === "localhost" || h === "127.0.0.1") return "";
  return "https://0rb1t.mr-y.dev";
}

function fmtWhen(unixS) {
  if (!unixS) return "Never";
  try {
    return new Date(unixS * 1000).toLocaleString(undefined, { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
  } catch (_) {
    return String(unixS);
  }
}

function errorText(code) {
  const map = {
    invalid_handle: "Handle must be 3–24 characters (letters, numbers, _ or -).",
    invalid_password: "Password must be 8–128 characters.",
    weak_password: "Password must be at least 8 characters.",
    handle_taken: "That handle is already registered. Try signing in or pick another handle.",
    invalid_credentials: "Incorrect handle or password.",
    invalid_recovery: "Handle or recovery key did not match.",
    invalid_recovery_key: "Handle or recovery key did not match.",
    rate_limited: "Too many auth attempts. Please wait a few minutes and try again.",
    payload_too_large: "Save file exceeds the 4 MiB server cap.",
    save_too_large: "Save file exceeds the 3.5 MB server save cap.",
    network_error: "Could not reach the 0RB1T account server. Your local save is safe.",
  };
  return map[code] || `Request failed (${code || "error"}).`;
}

export function createAccountClient(hooks) {
  if (window.ORBIT_STANDALONE) {
    const btn = document.getElementById("btn-account");
    if (btn) btn.hidden = true;
    return {
      getSession: () => null,
      onLocalSave: () => {},
      openModal: () => {},
      refreshOnBoot: async () => {},
    };
  }

  let session = loadSession();
  let syncState = session ? "idle" : "guest";
  let conflictInfo = null;
  let pendingRecoveryKey = "";
  let syncDebounceTimer = null;
  let uploadInFlight = null;
  let pendingUpload = false;
  let pendingForceUpload = false;
  let pendingCloudDecision = false;
  let lastAutoSyncMs = 0;
  let activeModalEl = null;

  function updatePill() {
    const btn = document.getElementById("btn-account");
    if (!btn) return;
    btn.classList.remove("ok-pill", "warn-pill", "sig-pill");
    if (!session) {
      btn.textContent = "GUEST · SIGN IN";
      btn.title = "Create an account or sign in to cloud-sync your 0RB1T progress";
      return;
    }
    const h = `@${session.handle.toUpperCase()}`;
    if (syncState === "conflict") { btn.textContent = `${h} · CONFLICT !`; btn.classList.add("sig-pill"); }
    else if (syncState === "syncing") { btn.textContent = `${h} · SYNCING…`; }
    else if (syncState === "synced") { btn.textContent = `${h} · SYNCED ✓`; btn.classList.add("ok-pill"); }
    else if (syncState === "offline") { btn.textContent = `${h} · LOCAL`; btn.classList.add("warn-pill"); }
    else { btn.textContent = `${h} · CLOUD`; btn.classList.add("ok-pill"); }
  }

  function saveSession(next) {
    session = next;
    try {
      if (next) localStorage.setItem(SESSION_KEY, JSON.stringify(next));
      else localStorage.removeItem(SESSION_KEY);
    } catch (_) {}
    updatePill();
  }

  async function apiCall(method, path, bodyObj, useAuth) {
    const headers = { "Content-Type": "application/json" };
    if (useAuth && session?.token) headers.Authorization = `Bearer ${session.token}`;
    const opts = { method, headers };
    if (bodyObj !== undefined) opts.body = typeof bodyObj === "string" ? bodyObj : JSON.stringify(bodyObj);
    const res = await fetch(`${getApiBase()}${path}`, opts);
    let data = {};
    try { data = await res.json(); } catch (_) {}
    return { ok: res.ok, status: res.status, data };
  }

  async function performUploadSave(forceOverwrite = false) {
    if (!session) return { ok: false, error: "not_signed_in" };
    const snap = hooks.getSnapshot();
    const saveObj = hooks.exportSave();
    if (!snap || !saveObj) return { ok: false, error: "no_state" };
    syncState = "syncing";
    updatePill();
    try {
      const m = snap.progress?.milestones || {};
      const doneCnt = (m.observe ? 1 : 0) + (m.research ? 1 : 0) + (m.contract ? 1 : 0) + (m.launchSat ? 1 : 0) + (m.profitable ? 1 : 0);
      const payload = {
        app_version: snap.version || "v6",
        sim_now_s: Math.round(snap.nowS || 0),
        funds_usd: Math.round(snap.agency?.funds || 0),
        expected_revision: session.revision || 0,
        force: Boolean(forceOverwrite),
        rank_level: doneCnt + 1,
        first_sat_name: snap.progress?.firstSatName || "",
        daily_net_usd: Math.round(snap.cashflow?.netDaily || 0),
        milestones: m,
        stats: snap.progress?.stats || {},
        save: saveObj,
      };
      const res = await apiCall("PUT", "/api/v1/account/save", payload, true);
      if (res.ok && res.data?.ok) {
        conflictInfo = null;
        saveSession({
          ...session,
          revision: Number(res.data.revision || (session.revision + 1)),
          updatedAt: Number(res.data.updated_s || res.data.updated_at || Math.floor(Date.now() / 1000)),
          syncedAt: Math.floor(Date.now() / 1000),
        });
        syncState = "synced";
        lastAutoSyncMs = Date.now();
        updatePill();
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
        updatePill();
        hooks.onMessage(`Cloud save conflict (server Rev #${conflictInfo.serverRevision}). Click @${session.handle.toUpperCase()} to resolve.`);
        return { ok: false, conflict: true };
      }
      if (res.status === 401) {
        saveSession(null);
        syncState = "guest";
        updatePill();
        return { ok: false, error: "unauthorized" };
      }
      syncState = "offline";
      updatePill();
      return { ok: false, error: res.data?.error || `http_${res.status}`, message: apiFailure(res) };
    } catch (_) {
      syncState = "offline";
      updatePill();
      return { ok: false, error: "network_error" };
    }
  }

  async function uploadSave(forceOverwrite = false) {
    if (uploadInFlight) {
      pendingUpload = true;
      pendingForceUpload = pendingForceUpload || forceOverwrite;
      return uploadInFlight;
    }
    uploadInFlight = (async () => {
      let result;
      let force = forceOverwrite;
      do {
        pendingUpload = false;
        pendingForceUpload = false;
        result = await performUploadSave(force);
        force = pendingForceUpload;
      } while (pendingUpload && session);
      return result;
    })();
    try { return await uploadInFlight; }
    finally { uploadInFlight = null; }
  }

  function apiFailure(res) {
    return (typeof res.data?.message === "string" && res.data.message.trim()) || errorText(res.data?.error) || `Request failed (HTTP ${res.status}).`;
  }

  function hasGuestProgress() {
    const stats = hooks.getSnapshot()?.progress?.stats || {};
    return Number(stats.opsDone || 0) > 0 || Number(stats.satsLaunched || 0) > 0 || Number(stats.contractsClaimed || 0) > 0;
  }

  async function downloadSave() {
    if (!session) return { ok: false, error: "not_signed_in" };
    syncState = "syncing";
    updatePill();
    try {
      const res = await apiCall("GET", "/api/v1/account/save", undefined, true);
      if (res.status === 404 && res.data?.error === "no_cloud_save") {
        syncState = "synced"; updatePill(); return { ok: true, empty: true };
      }
      if (res.ok && res.data?.ok) {
        if (!res.data.save || typeof res.data.save !== "object") {
          syncState = "synced"; updatePill(); return { ok: true, empty: true };
        }
        conflictInfo = null;
        saveSession({
          ...session,
          revision: Number(res.data.revision || 0),
          updatedAt: Number(res.data.updated_s || res.data.updated_at || 0),
          syncedAt: Math.floor(Date.now() / 1000),
        });
        syncState = "synced";
        updatePill();
        hooks.applyCloudSave(res.data.save, session.revision);
        hooks.playSignal?.();
        hooks.onMessage(`Loaded cloud save for @${session.handle} (Rev #${session.revision}).`);
        return { ok: true };
      }
      if (res.status === 401) { saveSession(null); syncState = "guest"; updatePill(); return { ok: false, error: "unauthorized" }; }
      syncState = "offline"; updatePill();
      return { ok: false, error: res.data?.error || `http_${res.status}`, message: apiFailure(res) };
    } catch (_) {
      syncState = "offline"; updatePill();
      return { ok: false, error: "network_error" };
    }
  }

  async function refreshOnBoot() {
    if (!session) return;
    try {
      const res = await apiCall("GET", "/api/v1/account/me", undefined, true);
      if (res.ok && res.data?.ok) {
        const c = res.data.cloud || {};
        const srvRev = Number(c.revision || res.data.save_revision || 0);
        if (res.data.has_save && srvRev > (session.revision || 0)) {
          syncState = "conflict";
          conflictInfo = {
            serverRevision: srvRev,
            serverUpdatedAt: Number(c.updated_s || res.data.save_updated_at || 0),
            serverFunds: c.funds_usd != null ? Number(c.funds_usd) : null,
            reason: "A newer cloud save is available from another shift or device.",
          };
          hooks.onMessage(`Newer cloud save found (Rev #${srvRev}) for @${session.handle} — click account pill to load.`);
        } else {
          syncState = "synced";
        }
      } else if (res.status === 401) {
        saveSession(null);
        syncState = "guest";
      } else {
        syncState = "offline";
      }
    } catch (_) {
      syncState = "offline";
    }
    updatePill();
  }

  function onLocalSave(immediate = false) {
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
    setTimeout(() => { el.remove(); }, 180);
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
      const snap = hooks.getSnapshot();
      const pr = snap?.progress || { rank: "CADET", milestones: {} };
      const m = pr.milestones || {};
      const mDone = (m.observe ? 1 : 0) + (m.research ? 1 : 0) + (m.contract ? 1 : 0) + (m.launchSat ? 1 : 0) + (m.profitable ? 1 : 0);
      const days = snap ? Math.floor((snap.nowS - snap.epoch) / 86400) : 0;
      const fundsTxt = fmtMoney(snap?.agency?.funds || 0);
      const apiBaseDisplay = getApiBase() || `${location.origin} (same-origin Proxmox)`;

      let bodyHtml = "";
      if (pendingRecoveryKey) {
        bodyHtml = `
          <div class="hk">0RB1T ACCOUNT CREATED // ONE-TIME RECOVERY KEY</div>
          <div class="ht">SAVE YOUR RECOVERY KEY</div>
          <div class="hl">Welcome aboard, <b>@${escHtml(session?.handle || "")}</b>! Copy and store this recovery key safely — it is shown <b>only once</b>.</div>
          <div class="recovery-box">
            <code>${escHtml(pendingRecoveryKey)}</code>
            <button class="btn sm on" id="acct-rec-copy" type="button">COPY KEY</button>
          </div>
          ${feedback.text ? `<div class="acct-msg ${feedback.kind}">${escHtml(feedback.text)}</div>` : ""}
          <div class="modal-actions"><button class="btn cta" id="acct-rec-done" type="button">I SAVED MY KEY · CONTINUE</button></div>`;
      } else if (session) {
        bodyHtml = `
          <div class="hk">0RB1T SELF-HOSTED ACCOUNT // CLOUD SYNC</div>
          <div class="ht">@${escHtml(session.handle.toUpperCase())}</div>
          ${pendingCloudDecision ? `
            <div class="decision-card" style="margin-bottom:12px;">
              <div class="dt">CLOUD SAVE AVAILABLE · LOCAL GUEST PROGRESS DETECTED</div>
              <div class="dd">Choose which agency state to keep. Your local progress will not be replaced unless you choose the cloud save.</div>
              <div class="toolbar" style="margin-bottom:0;">
                <button class="btn sm on" id="acct-onboard-cloud" type="button" ${busy ? "disabled" : ""}>LOAD CLOUD SAVE</button>
                <button class="btn sm signal" id="acct-onboard-local" type="button" ${busy ? "disabled" : ""}>KEEP LOCAL &amp; UPLOAD</button>
              </div>
            </div>` : ""}
          ${conflictInfo ? `
            <div class="decision-card" style="margin-bottom:12px;">
              <div class="dt">▲ CLOUD SAVE CONFLICT (SERVER REV #${conflictInfo.serverRevision} vs LOCAL REV #${session.revision})</div>
              <div class="dd">${escHtml(conflictInfo.reason)}<br>
                <b>Local:</b> T+${days}d · ${fundsTxt} · ${mDone}/5 milestones<br>
                <b>Cloud:</b> Rev #${conflictInfo.serverRevision}${conflictInfo.serverFunds != null ? ` · ${fmtMoney(conflictInfo.serverFunds)}` : ""} · ${escHtml(fmtWhen(conflictInfo.serverUpdatedAt))}
              </div>
              <div class="toolbar" style="margin-bottom:0;">
                <button class="btn sm on" id="acct-use-cloud" type="button" ${busy ? "disabled" : ""}>LOAD CLOUD SAVE</button>
                <button class="btn sm signal" id="acct-push-local" type="button" ${busy ? "disabled" : ""}>OVERWRITE CLOUD WITH LOCAL</button>
              </div>
            </div>` : ""}
          <div class="kv-list">
            <div class="kv-row"><span class="k">Rank &amp; Milestones</span><span class="v ok">${escHtml(pr.rank)} (${mDone}/5)</span></div>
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
          <div class="hl">Playing as <b>Guest</b> (T+${days}d, ${fundsTxt}, ${mDone}/5 milestones). Sign in anytime to sync across desktop, web, and mobile.</div>
          <div class="seg-strip three" style="margin-bottom:12px;">
            <button type="button" id="tab-signin" class="${tab === "signin" ? "on" : ""}">SIGN IN</button>
            <button type="button" id="tab-register" class="${tab === "register" ? "on" : ""}">CREATE ACCOUNT</button>
            <button type="button" id="tab-recover" class="${tab === "recover" ? "on" : ""}">RECOVER KEY</button>
          </div>
          <form id="acct-form" autocomplete="on">
            <div class="acct-field">
              <label for="acct-handle">CALLSIGN / HANDLE (3–24 chars)</label>
              <input class="search" id="acct-handle" type="text" required minlength="3" maxlength="24" placeholder="e.g. Commander_Y" autocomplete="username">
            </div>
            ${tab === "recover" ? `
              <div class="acct-field">
                <label for="acct-key">RECOVERY KEY</label>
                <input class="search" id="acct-key" type="text" required placeholder="0RB1T-XXXX-XXXX-XXXX-XXXX">
              </div>` : ""}
            <div class="acct-field">
              <label for="acct-pass">${tab === "recover" ? "NEW PASSWORD (8+ chars)" : "PASSWORD (8+ chars)"}</label>
              <input class="search" id="acct-pass" type="password" required minlength="8" maxlength="128" autocomplete="${tab === "signin" ? "current-password" : "new-password"}">
            </div>
            ${feedback.text ? `<div class="acct-msg ${feedback.kind}">${escHtml(feedback.text)}</div>` : ""}
            <div class="modal-actions" style="margin-top:10px;">
              <button class="btn cta" type="submit" ${busy ? "disabled" : ""}>${
                busy ? "WORKING…" : (tab === "register" ? "CREATE ACCOUNT & SYNC SAVE" : (tab === "recover" ? "RESET PASSWORD & SIGN IN" : "SIGN IN"))
              }</button>
              <button class="btn" id="acct-close" type="button">PLAY AS GUEST</button>
            </div>
          </form>
          <details class="tech-drawer" style="margin-top:12px;">
            <summary><span>ADVANCED: SELF-HOSTED SERVER URL</span><span>▸</span></summary>
            <div class="tech-inner">
              <div class="dim" style="font-size:11px;margin-bottom:6px;">Active: <b>${escHtml(apiBaseDisplay)}</b>.</div>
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
          try { await navigator.clipboard.writeText(pendingRecoveryKey); feedback = { kind: "ok", text: "Recovery key copied." }; }
          catch (_) { feedback = { kind: "warn", text: "Copy the key manually above." }; }
          render();
        };
        ov.querySelector("#acct-rec-done").onclick = () => { pendingRecoveryKey = ""; feedback = { kind: "", text: "" }; render(); };
        return;
      }

      if (session) {
        const onboardingCloud = ov.querySelector("#acct-onboard-cloud");
        if (onboardingCloud) onboardingCloud.onclick = async () => {
          busy = true; render();
          const r = await downloadSave();
          if (r.ok) pendingCloudDecision = false;
          busy = false;
          feedback = r.ok ? { kind: "ok", text: "Loaded cloud save." } : { kind: "crit", text: r.message || errorText(r.error) };
          render();
        };
        const onboardingLocal = ov.querySelector("#acct-onboard-local");
        if (onboardingLocal) onboardingLocal.onclick = async () => {
          busy = true; render();
          const r = await uploadSave(true);
          if (r.ok) pendingCloudDecision = false;
          busy = false;
          feedback = r.ok ? { kind: "ok", text: `Local save uploaded (Rev #${r.revision}).` } : { kind: "crit", text: r.message || errorText(r.error) };
          render();
        };
        ov.querySelector("#acct-sync-now").onclick = async () => {
          busy = true; render();
          const r = await uploadSave(false);
          busy = false;
          feedback = r.ok ? { kind: "ok", text: `Synced to cloud (Rev #${r.revision}).` } : { kind: "warn", text: r.conflict ? "Conflict detected above." : (r.message || errorText(r.error)) };
          render();
        };
        ov.querySelector("#acct-pull-cloud").onclick = async () => {
          busy = true; render();
          const r = await downloadSave();
          busy = false;
          feedback = r.ok ? { kind: "ok", text: r.empty ? "No cloud save yet." : "Loaded cloud save." } : { kind: "crit", text: r.message || errorText(r.error) };
          render();
        };
        const useCloud = ov.querySelector("#acct-use-cloud");
        if (useCloud) useCloud.onclick = async () => { busy = true; render(); await downloadSave(); busy = false; render(); };
        const pushLocal = ov.querySelector("#acct-push-local");
        if (pushLocal) pushLocal.onclick = async () => { busy = true; render(); await uploadSave(true); busy = false; render(); };
        ov.querySelector("#acct-logout").onclick = async () => {
          busy = true; render();
          try { await apiCall("POST", "/api/v1/auth/logout", {}, true); } catch (_) {}
          saveSession(null);
          conflictInfo = null;
          syncState = "guest";
          busy = false;
          hooks.onMessage("Signed out. Local guest save remains active.");
          closeModal();
        };
        return;
      }

      ov.querySelector("#tab-signin").onclick = () => { tab = "signin"; feedback = { kind: "", text: "" }; render(); };
      ov.querySelector("#tab-register").onclick = () => { tab = "register"; feedback = { kind: "", text: "" }; render(); };
      ov.querySelector("#tab-recover").onclick = () => { tab = "recover"; feedback = { kind: "", text: "" }; render(); };
      ov.querySelector("#acct-api-save").onclick = () => {
        setCustomApiUrl(ov.querySelector("#acct-api-url").value);
        feedback = { kind: "ok", text: "Saved custom API URL." };
        render();
      };

      ov.querySelector("#acct-form").onsubmit = async ev => {
        ev.preventDefault();
        const handle = ov.querySelector("#acct-handle").value.trim();
        const password = ov.querySelector("#acct-pass").value;
        const recovery_key = tab === "recover" ? ov.querySelector("#acct-key").value.trim() : "";
        busy = true; feedback = { kind: "", text: "" }; render();

        const path = tab === "register" ? "/api/v1/auth/register" : (tab === "recover" ? "/api/v1/auth/recover" : "/api/v1/auth/login");
        const body = tab === "recover" ? { handle, recovery_key, new_password: password } : { handle, password };
        let res;
        try { res = await apiCall("POST", path, body, false); }
        catch (_) { res = { ok: false, data: { error: "network_error" } }; }

        busy = false;
        if (!res.ok || !res.data?.ok) {
          feedback = { kind: "crit", text: apiFailure(res) };
          render();
          return;
        }
        const acct = res.data.account || {};
        const cloud = res.data.cloud || {};
        saveSession({
          token: res.data.token,
          handle: acct.handle || res.data.handle || handle,
          agencyId: acct.agency_id || res.data.agency_id || handle.toUpperCase(),
          revision: Number(cloud.revision ?? res.data.revision ?? res.data.save_revision ?? 0),
          updatedAt: Number(cloud.updated_s ?? res.data.save_updated_at ?? 0),
          syncedAt: 0,
        });
        hooks.playSignal?.();
        if (tab === "register" || tab === "recover") {
          pendingRecoveryKey = res.data.recovery_key || "";
          if (tab === "register") await uploadSave(true);
          else if (res.data.has_save || Number(cloud.revision || 0) > 0) {
            if (hasGuestProgress()) pendingCloudDecision = true;
            else await downloadSave();
          }
        } else if (res.data.has_save || Number(cloud.revision || 0) > 0) {
          if (hasGuestProgress()) pendingCloudDecision = true;
          else await downloadSave();
        } else {
          await uploadSave(true);
        }
        render();
      };
    }

    render();
  }

  const acctBtn = document.getElementById("btn-account");
  if (acctBtn) {
    acctBtn.onclick = () => { hooks.playClick?.(); openModal(); };
  }
  updatePill();

  return {
    getSession: () => session,
    onLocalSave,
    openModal,
    closeModal,
    hasActiveModal: () => Boolean(activeModalEl),
    refreshOnBoot,
  };
}
