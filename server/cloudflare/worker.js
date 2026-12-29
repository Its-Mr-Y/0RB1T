// 0RB1T (0RB1T.MR-Y.DEV) -- Shared Persistent Universe Cloudflare Worker + D1 Backend
// Mirrors the Odin `0rb1t serve` /api/v1/universe/* HTTP contract 1:1.

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type",
};

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json", ...CORS_HEADERS },
  });
}

function cleanStr(v, maxLen = 96) {
  return String(v == null ? "" : v).trim().slice(0, maxLen);
}

function cleanNum(v, fallback = 0) {
  const n = Number(v);
  return Number.isFinite(n) ? n : fallback;
}

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);
    const nowS = Math.floor(Date.now() / 1000);
    const db = env.UNIVERSE_DB;

    if (request.method === "GET" && (url.pathname === "/health" || url.pathname === "/api/v1/universe/health")) {
      return json({ ok: true, service: "0rb1t-universe", runtime: "cloudflare-d1", serverTimeS: nowS });
    }

    if (request.method === "GET" && url.pathname === "/api/v1/universe/state") {
      const [agencies, objects, discoveries, events] = await Promise.all([
        db.prepare("SELECT agency_id, name, last_seen_s, funds_usd FROM shared_agencies ORDER BY last_seen_s DESC LIMIT 100").all(),
        db.prepare("SELECT sync_key, owner_agency, designation, kind, parent, a_km, e, i_rad, lan_rad, argp_rad, m0_rad, orbit_epoch_s, is_relay, relay_disc, dv_ms, updated_s FROM shared_objects ORDER BY updated_s DESC LIMIT 400").all(),
        db.prepare("SELECT object_key, unid_code, true_name, discovered_by, discovered_at FROM shared_discoveries ORDER BY discovered_at DESC LIMIT 300").all(),
        db.prepare("SELECT seq, occurred_s, kind, agency_id, headline, detail FROM shared_events ORDER BY seq DESC LIMIT 80").all(),
      ]);
      return json({
        ok: true,
        serverTimeS: nowS,
        agencies: agencies.results || [],
        objects: (objects.results || []).map(o => ({ ...o, is_relay: Boolean(o.is_relay) })),
        discoveries: discoveries.results || [],
        events: events.results || [],
      });
    }

    if (request.method === "POST" && url.pathname === "/api/v1/universe/action") {
      let body;
      try {
        body = await request.json();
      } catch (_) {
        return json({ error: "invalid_json" }, 400);
      }

      const action = cleanStr(body.action, 32);
      const agencyId = cleanStr(body.agency_id, 40);
      const requestKey = cleanStr(body.request_key, 96);
      if (!action || !agencyId) {
        return json({ error: "action and agency_id required" }, 400);
      }

      if (requestKey) {
        const cached = await db.prepare("SELECT status_code, response_json FROM shared_requests WHERE request_key = ?")
          .bind(requestKey).first();
        if (cached) {
          return new Response(cached.response_json, {
            status: cached.status_code,
            headers: { "Content-Type": "application/json", ...CORS_HEADERS },
          });
        }
      }

      const agencyName = cleanStr(body.name, 64) || agencyId;
      const fundsUsd = Math.round(cleanNum(body.funds_usd, 18000000));
      await db.prepare(
        "INSERT INTO shared_agencies (agency_id, name, last_seen_s, funds_usd) VALUES (?, ?, ?, ?) ON CONFLICT(agency_id) DO UPDATE SET name=excluded.name, last_seen_s=excluded.last_seen_s, funds_usd=excluded.funds_usd"
      ).bind(agencyId, agencyName, nowS, fundsUsd).run();

      let payload;
      let status = 200;

      if (action === "register_agency") {
        payload = { ok: true, action, agency_id: agencyId, serverTimeS: nowS };
      } else if (action === "sync_craft" || action === "deploy_relay") {
        const designation = cleanStr(body.designation, 48);
        if (!designation) return json({ error: "designation required" }, 400);
        const syncKey = cleanStr(body.sync_key, 96) || `${agencyId}:${designation}`;
        const kind = cleanStr(body.kind, 12) || "PRB";
        const parent = cleanStr(body.parent, 24) || "Earth";
        const aKm = Math.max(100, cleanNum(body.a_km, 7000));
        const e = Math.max(0, Math.min(2.5, cleanNum(body.e, 0.01)));
        const iRad = cleanNum(body.i_rad, 0.2);
        const lanRad = cleanNum(body.lan_rad, 0);
        const argpRad = cleanNum(body.argp_rad, 0);
        const m0Rad = cleanNum(body.m0_rad, 0);
        const orbitEpoch = Math.round(cleanNum(body.orbit_epoch_s, nowS));
        const isRelay = action === "deploy_relay" || Boolean(body.is_relay);
        const relayDisc = Math.max(0, Math.min(45, cleanNum(body.relay_disc, isRelay ? 28 : 0)));
        const dvMs = Math.max(0, cleanNum(body.dv_ms, 0));

        const existing = await db.prepare("SELECT 1 FROM shared_objects WHERE sync_key = ?").bind(syncKey).first();
        await db.prepare(
          `INSERT OR REPLACE INTO shared_objects
           (sync_key, owner_agency, designation, kind, parent, a_km, e, i_rad, lan_rad, argp_rad, m0_rad, orbit_epoch_s, is_relay, relay_disc, dv_ms, updated_s)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
        ).bind(syncKey, agencyId, designation, kind, parent, aKm, e, iRad, lanRad, argpRad, m0Rad, orbitEpoch, isRelay ? 1 : 0, relayDisc, dvMs, nowS).run();

        if (action === "deploy_relay" || (!existing && isRelay)) {
          await db.prepare("INSERT INTO shared_events (occurred_s, kind, agency_id, headline, detail) VALUES (?, ?, ?, ?, ?)")
            .bind(nowS, "RELAY", agencyId, `${agencyId} brought relay ${designation} online (${parent}, ${Math.round(relayDisc)}% DSN ops savings)`, "Shared deep-space relay transponder synchronized across the 0RB1T network.").run();
        } else if (!existing) {
          await db.prepare("INSERT INTO shared_events (occurred_s, kind, agency_id, headline, detail) VALUES (?, ?, ?, ?, ?)")
            .bind(nowS, "RIVAL", agencyId, `${agencyId} launched ${designation} into ${parent} orbit`, `Live telemetry beacon synced (a=${Math.round(aKm)} km, e=${e.toFixed(3)}).`).run();
        }
        payload = { ok: true, action, sync_key: syncKey, is_relay: isRelay };
      } else if (action === "claim_discovery") {
        const objectKey = cleanStr(body.object_key, 48);
        if (!objectKey) return json({ error: "object_key required" }, 400);
        const unidCode = cleanStr(body.unid_code, 48) || objectKey;
        const trueName = cleanStr(body.true_name, 64) || unidCode;
        const existing = await db.prepare("SELECT discovered_by FROM shared_discoveries WHERE object_key = ?").bind(objectKey).first();
        if (existing) {
          payload = { ok: true, action, object_key: objectKey, claimed: false, owner: existing.discovered_by };
        } else {
          await db.prepare("INSERT OR IGNORE INTO shared_discoveries (object_key, unid_code, true_name, discovered_by, discovered_at) VALUES (?, ?, ?, ?, ?)")
            .bind(objectKey, unidCode, trueName, agencyId, nowS).run();
          const verify = await db.prepare("SELECT discovered_by FROM shared_discoveries WHERE object_key = ?").bind(objectKey).first();
          const owner = verify ? verify.discovered_by : agencyId;
          const claimed = owner === agencyId;
          if (claimed) {
            await db.prepare("INSERT INTO shared_events (occurred_s, kind, agency_id, headline, detail) VALUES (?, ?, ?, ?, ?)")
              .bind(nowS, "DISCOVERY", agencyId, `${agencyId} claimed first discovery on ${unidCode} (${trueName})`, "Shared catalog discovery priority locked across all participating stations.").run();
          }
          payload = { ok: true, action, object_key: objectKey, claimed, owner };
        }
      } else if (action === "broadcast_event") {
        const headline = cleanStr(body.headline, 160);
        if (!headline) return json({ error: "headline required" }, 400);
        const detail = cleanStr(body.detail, 260);
        const kind = cleanStr(body.kind, 24) || "RIVAL";
        await db.prepare("INSERT INTO shared_events (occurred_s, kind, agency_id, headline, detail) VALUES (?, ?, ?, ?, ?)")
          .bind(nowS, kind, agencyId, headline, detail).run();
        payload = { ok: true, action, agency_id: agencyId };
      } else {
        return json({ error: "unknown_action" }, 400);
      }

      const raw = JSON.stringify(payload);
      if (requestKey) {
        await db.prepare("INSERT OR REPLACE INTO shared_requests (request_key, status_code, response_json, created_at) VALUES (?, ?, ?, ?)")
          .bind(requestKey, status, raw, nowS).run();
      }
      return new Response(raw, { status, headers: { "Content-Type": "application/json", ...CORS_HEADERS } });
    }

    return json({ error: "not_found" }, 404);
  },
};
