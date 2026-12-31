// 0RB1T v6 — Shared Persistent Solar System & Live Real-Sky Feed Client
// Talks to the unified Odin HTTP host (`/api/v1/universe/*` and `/api/v1/realsky`).

const MP_KEY = "0rb1t_multiplayer_cfg_v1";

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
  } catch (_) {}
  return { url: detectDefaultApi(), callsign: defaultCallsign, connected: false };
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
    etag: "",
    timer: null,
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
    if (window.ORBIT_STANDALONE) return false;
    const cfg = hooks.getMpConfig();
    const base = apiBase();
    if (!cfg.connected || !base) return false;

    state.status = state.data ? "live" : "connecting";
    try {
      const qs = cfg.callsign ? `?agency_id=${encodeURIComponent(cfg.callsign)}` : "";
      const res = await fetch(`${base}/api/v1/universe/state${qs}`, { cache: "no-store" });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const payload = await res.json();
      state.data = payload;
      state.status = "live";
      state.error = "";
      state.lastSyncMs = Date.now();
      hooks.onSharedSync?.(payload);
      return true;
    } catch (err) {
      state.status = "error";
      state.error = err?.message || "Unreachable";
      hooks.onSharedSync?.(null);
      return false;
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
          core.getRealSkyCatalog(true);
          hooks.onRealSkyUpdated?.(r.count);
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  function startPolling() {
    stopPolling();
    registerAgency().finally(() => pollOnce());
    state.timer = setInterval(() => {
      if (hooks.getMpConfig().connected) pollOnce();
    }, 15_000);
  }

  function stopPolling() {
    if (state.timer) { clearInterval(state.timer); state.timer = null; }
  }

  return {
    state,
    registerAgency,
    pollOnce,
    claimDiscovery,
    publishRelay,
    refreshLiveRealSky,
    startPolling,
    stopPolling,
  };
}
