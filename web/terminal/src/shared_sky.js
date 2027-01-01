// 0RB1T v6 — Shared Persistent Solar System & Live Real-Sky Feed Client
// Talks to the unified Odin HTTP host (`/api/v1/universe/*` and `/api/v1/realsky`).

const MP_KEY = "0rb1t_multiplayer_cfg_v2";
const LEGACY_MP_KEY = "0rb1t_multiplayer_cfg_v1";

function detectDefaultApi() {
  if (window.ORBIT_STANDALONE) return "";
  const h = (location?.hostname || "").toLowerCase();
  if (h === "0rb1t.mr-y.dev" || h === "localhost" || h === "127.0.0.1") return location.origin;
  return "https://0rb1t.mr-y.dev";
}

export function loadMpConfig(defaultCallsign = "POS-ALPHA") {
  try {
    const r = JSON.parse(localStorage.getItem(MP_KEY) || "null");
    if (r && typeof r === "object") {
      return {
        url: window.ORBIT_STANDALONE ? "" : (r.url || detectDefaultApi()),
        callsign: r.callsign || defaultCallsign,
        connected: window.ORBIT_STANDALONE ? false : Boolean(r.connected),
      };
    }
    const leg = JSON.parse(localStorage.getItem(LEGACY_MP_KEY) || "null");
    if (leg && typeof leg === "object") {
      return {
        url: window.ORBIT_STANDALONE ? "" : (leg.url || detectDefaultApi()),
        callsign: leg.callsign || defaultCallsign,
        connected: !window.ORBIT_STANDALONE,
      };
    }
  } catch (_) {}
  return { url: detectDefaultApi(), callsign: defaultCallsign, connected: !window.ORBIT_STANDALONE };
}

export function saveMpConfig(cfg) {
  try {
    localStorage.setItem(MP_KEY, JSON.stringify({
      url: cfg.url || "",
      callsign: cfg.callsign || "POS-ALPHA",
      connected: Boolean(cfg.connected),
    }));
  } catch (_) {}
}

export function createSharedSkyClient(hooks) {
  const state = {
    data: null,
    status: "offline", // offline | connecting | live | error
    lastSyncMs: 0,
    error: "",
    lastError: "",
    etag: "",
    etagBase: "",
    timer: null,
    pollInFlight: false,
    polling: false,
    failures: 0,
    visibilityHandler: null,
  };

  function apiBase() {
    const cfg = hooks.getMpConfig();
    return String(cfg.url || "").replace(/\/+$/, "");
  }

  async function registerAgency(fundsUsd = 4_500_000) {
    const cfg = hooks.getMpConfig();
    const base = apiBase();
    if (!cfg.connected || !base) return null;
    try {
      const res = await fetch(`${base}/api/v1/universe/action`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          action: "register_agency",
          agency_id: cfg.callsign,
          name: cfg.callsign,
          funds_usd: Math.round(fundsUsd),
        }),
      });
      return res.ok ? await res.json() : null;
    } catch (_) {
      return null;
    }
  }

  async function pollOnce() {
    if (window.ORBIT_STANDALONE || document.hidden || state.pollInFlight) return false;
    const cfg = hooks.getMpConfig();
    const base = apiBase();
    if (!cfg.connected || !base) return false;
    state.pollInFlight = true;
    state.status = state.data ? "live" : "connecting";
    try {
      const qs = cfg.callsign ? `?agency_id=${encodeURIComponent(cfg.callsign)}` : "";
      const res = await fetch(`${base}/api/v1/universe/state${qs}`, { cache: "no-store" });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const payload = await res.json();
      state.data = payload;
      state.status = "live";
      state.error = "";
      state.lastError = "";
      state.failures = 0;
      state.lastSyncMs = Date.now();
      if (Number.isFinite(Number(payload?.serverTimeS)) && Number(payload.serverTimeS) > 0) {
        hooks.onServerClock?.(Number(payload.serverTimeS));
      }
      hooks.onSharedSync?.(payload);
      return true;
    } catch (err) {
      state.status = "error";
      state.error = err?.message || "Unreachable";
      state.lastError = state.error;
      state.failures++;
      hooks.onSharedSync?.(null);
      return false;
    } finally {
      state.pollInFlight = false;
    }
  }

  async function claimDiscovery(objId, unidCode, trueName, parentBody = "Sun", spectralClass = "") {
    const cfg = hooks.getMpConfig();
    const base = apiBase();
    if (!cfg.connected || !base) return null;
    try {
      const res = await fetch(`${base}/api/v1/universe/action`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          action: "claim_discovery",
          agency_id: cfg.callsign,
          request_key: `disc-${cfg.callsign}-${objId}`,
          object_key: `OBJ-${objId}`,
          unid_code: unidCode || `UNID-${objId}`,
          true_name: trueName || unidCode || `OBJ-${objId}`,
          parent_body: parentBody,
          spectral_class: spectralClass,
        }),
      });
      const data = await res.json();
      if (res.ok && data?.ok) pollOnce();
      return data;
    } catch (_) {
      return null;
    }
  }

  async function publishCraft(obj) {
    const cfg = hooks.getMpConfig();
    const base = apiBase();
    if (!cfg.connected || !base || !obj) return null;
    try {
      const action = obj.rel ? "deploy_relay" : "sync_craft";
      const res = await fetch(`${base}/api/v1/universe/action`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          action,
          agency_id: cfg.callsign,
          request_key: `craft-${cfg.callsign}-${obj.id}-${obj.des}`,
          designation: obj.des || obj.vis,
          kind: obj.kind || "PRB",
          parent: obj.parent || "Earth",
          a_km: obj.a || 6820,
          e: obj.e || 0.002,
          i_rad: obj.i || 0.5,
          is_relay: obj.rel ? 1 : 0,
          relay_disc: obj.rDisc || 0,
          dv_ms: obj.dv || 0,
        }),
      });
      const data = await res.json();
      if (res.ok && data?.ok) pollOnce();
      return data;
    } catch (_) {
      return null;
    }
  }

  async function publishRelay(name, parent, aKm, discountPct) {
    const cfg = hooks.getMpConfig();
    const base = apiBase();
    if (!cfg.connected || !base) return null;
    try {
      const res = await fetch(`${base}/api/v1/universe/action`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          action: "deploy_relay",
          agency_id: cfg.callsign,
          request_key: `rel-${cfg.callsign}-${name}`,
          designation: name,
          parent,
          a_km: aKm,
          is_relay: 1,
          relay_disc: discountPct,
        }),
      });
      const data = await res.json();
      if (res.ok && data?.ok) pollOnce();
      return data;
    } catch (_) {
      return null;
    }
  }

  async function refreshLiveRealSky(core) {
    if (window.ORBIT_STANDALONE) return false;
    const base = apiBase() || detectDefaultApi();
    if (!base) return false;
    try {
      if (state.etagBase !== base) { state.etag = ""; state.etagBase = base; }
      const headers = {};
      if (state.etag) headers["If-None-Match"] = state.etag;
      const res = await fetch(`${base}/api/v1/realsky`, { headers, cache: "no-store" });
      if (res.status === 304) return true;
      if (!res.ok) return false;
      const etag = res.headers.get("ETag") || "";
      const rawText = await res.text();
      if (rawText.includes('"objects"')) {
        const parsed = JSON.parse(rawText);
        const r = core.dispatch({ cmd: "load_realsky", ...parsed });
        if (r?.ok) {
          state.etag = etag;
          state.etagBase = base;
          core.getRealSkyCatalog(true);
          hooks.onRealSkyUpdated?.(r.count);
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  function schedulePoll(delayMs) {
    if (state.timer) clearTimeout(state.timer);
    state.timer = setTimeout(async () => {
      state.timer = null;
      if (!state.polling || document.hidden) return;
      if (hooks.getMpConfig().connected) await pollOnce();
      if (!state.polling) return;
      const delay = state.failures ? Math.min(15_000 * (2 ** Math.min(state.failures, 5)), 300_000) : 15_000;
      schedulePoll(delay);
    }, delayMs);
  }

  function startPolling() {
    stopPolling();
    state.polling = true;
    state.visibilityHandler = () => {
      if (document.hidden) {
        if (state.timer) { clearTimeout(state.timer); state.timer = null; }
        return;
      }
      if (hooks.getMpConfig().connected) {
        if (state.timer) { clearTimeout(state.timer); state.timer = null; }
        pollOnce().finally(() => { if (state.polling) schedulePoll(state.failures ? Math.min(15_000 * (2 ** Math.min(state.failures, 5)), 300_000) : 15_000); });
      }
    };
    document.addEventListener("visibilitychange", state.visibilityHandler);
    if (!document.hidden) registerAgency().finally(() => {
      if (state.polling) pollOnce().finally(() => { if (state.polling) schedulePoll(state.failures ? Math.min(15_000 * (2 ** Math.min(state.failures, 5)), 300_000) : 15_000); });
    });
    // Hidden tabs remain idle until visibilitychange resumes polling.
  }

  function stopPolling() {
    state.polling = false;
    if (state.timer) { clearTimeout(state.timer); state.timer = null; }
    if (state.visibilityHandler) { document.removeEventListener("visibilitychange", state.visibilityHandler); state.visibilityHandler = null; }
  }

  return {
    state,
    registerAgency,
    pollOnce,
    claimDiscovery,
    publishCraft,
    publishRelay,
    refreshLiveRealSky,
    startPolling,
    stopPolling,
  };
}
