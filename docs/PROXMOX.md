# Self-Hosting 0RB1T `v6` on Proxmox (`pve1`)

0RB1T `v6` runs its player accounts, cloud saves, Shared Sky multiplayer universe, and live Real-World Sky feed directly from the native Odin `0rb1t serve` binary backed by SQLite3 WAL — zero external database or third-party cloud dependency required.

## Architecture on `pve1` (CT 101 Edge)

```
Browser / Android APK / OpenGame iframe / `0rb1t desk`
        │
        ▼ HTTPS (https://0rb1t.mr-y.dev)
  CT 101 Caddy
   ├── /api/*  ──▶ reverse_proxy 127.0.0.1:8085  ──▶ 0rb1t-server.service (Odin + SQLite WAL + Real-Sky)
   └── /*      ──▶ file_server /var/www/0rb1t   ──▶ static web/ + 0rb1t-core.wasm + ES modules + OTA manifest
```

- **Database:** `/var/lib/0rb1t/0rb1t.db` (SQLite3 WAL mode, `accounts`, `account_sessions`, `account_saves`, `account_progress` + shared universe tables)
- **Backups:** Daily online SQLite snapshots via `0rb1t-backup.timer` (`04:15 UTC`) to `/var/lib/0rb1t/backups/`, retaining 14 days
- **Security:**
  - PBKDF2-HMAC-SHA256 (`100,000` iterations, 16-byte random salt, constant-time compare)
  - 256-bit rolling 30-day Bearer tokens stored as SHA-256 hashes only
  - One-time `0RB1T-XXXX-XXXX-XXXX-XXXX` recovery key hashed via PBKDF2 (password resets rotate the key and revoke all existing sessions)
  - Per-IP auth rate limiting (`25` req / 5 min on `/api/v1/auth/*`), `4 MiB` request body cap (`3.5 MB` save cap), `5s` socket timeouts, allowlisted CORS (`0rb1t.mr-y.dev`, `app.0rb1t.mr-y.dev`, `opengame.io`, `localhost`)

## 1. Build Linux `0rb1t` Binary

On a Linux machine, WSL, or directly inside a build container with Odin + `libsqlite3-dev`:

```bash
odin build src -o:speed -out:bin/0rb1t-linux-amd64
```

*(Alternatively, copy `src/` into CT 101 or a Debian build LXC and compile right on `pve1`.)*

## 2. Deploy Service & Backup Timer to CT 101

```bash
tools/deploy-server.sh bin/0rb1t-linux-amd64
```

This creates the `orbit` system user, `/var/lib/0rb1t`, installs:
- `tools/0rb1t-server.service` → `/etc/systemd/system/0rb1t-server.service`
- `tools/0rb1t-backup.service` → `/etc/systemd/system/0rb1t-backup.service`
- `tools/0rb1t-backup.timer` → `/etc/systemd/system/0rb1t-backup.timer`

and verifies `http://127.0.0.1:8085/api/v1/universe/health`.

## 3. Add `/api/*` Proxy Block to CT 101 Caddyfile

Inside the `0rb1t.mr-y.dev` site block in `/etc/caddy/Caddyfile` on CT 101:

```caddy
0rb1t.mr-y.dev {
    encode zstd gzip

    handle /api/* {
        reverse_proxy 127.0.0.1:8085
    }

    handle {
        root * /var/www/0rb1t
        file_server
    }
}
```

Then validate and reload Caddy:

```bash
caddy validate --config /etc/caddy/Caddyfile
systemctl reload caddy
curl -fsS https://0rb1t.mr-y.dev/api/v1/universe/health
```

## 4. Publish Static Web + OTA Bundle

```bash
tools/publish-web.sh
```

## Optional: Separate App LXC

To isolate the `0rb1t` binary in its own Proxmox LXC (e.g. CT 115 at `192.168.40.115`), run:
1. `CTID=115 tools/deploy-server.sh bin/0rb1t-linux-amd64`
2. Change `--bind 127.0.0.1` to `--bind 0.0.0.0` (or the LXC's LAN IP) in `0rb1t-server.service` and restrict port `8085` to CT 101 via Proxmox firewall.
3. Point CT 101 Caddy's `reverse_proxy` to `192.168.40.115:8085`.

## Endpoints

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/universe/health` | Health check (`version`, `objects`) |
| `POST` | `/api/v1/auth/register` | Create `@handle` + password, returns `token` + one-time `recovery_key` |
| `POST` | `/api/v1/auth/login` | Sign in, returns `token` + `account` + `progress` |
| `POST` | `/api/v1/auth/recover` | Reset password with `recovery_key`, rotates key, revokes old tokens |
| `POST` | `/api/v1/auth/logout` | Revoke current Bearer token |
| `GET` | `/api/v1/account/me` | Current `@handle`, `save_revision`, `save_updated_at`, `progress` |
| `GET` | `/api/v1/account/save` | Fetch full saved JSON + `revision` |
| `PUT` | `/api/v1/account/save` | Save full JSON + `progress` with optimistic `expected_revision` (`409` on conflict) |
