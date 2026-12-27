# 0RB1T Shared Universe Backend (Cloudflare Workers + D1)

This serverless backend implements the exact same `/api/v1/universe/*` JSON API as the native Odin server (`0rb1t serve 0rb1t.db 8080`), allowing browser terminals at `https://0rb1t.mr-y.dev/terminal/` to share live player probes, deep-space relays, first-discovery rights, and emergent Solar System events.

## Quick Deploy (Cloudflare Free Tier)

```bash
cd server/cloudflare
npx wrangler login
npx wrangler d1 create 0rb1t-universe
# Paste the returned database_id into wrangler.toml
npx wrangler d1 execute 0rb1t-universe --remote --file=schema.sql
npx wrangler deploy
```

Then either:
- Paste your `https://0rb1t-universe.<subdomain>.workers.dev` URL (or custom domain `https://api.0rb1t.mr-y.dev`) into the **NETWORK → Shared Universe Uplink** box inside `0rb1t.mr-y.dev/terminal/`, OR
- Self-host locally with Odin: `0rb1t serve 0rb1t.db 8080` and connect to `http://127.0.0.1:8080`.
