# odoo-multitenant-stack

[![CI](https://github.com/Vini-cio/odoo-multitenant-stack/actions/workflows/ci.yml/badge.svg)](https://github.com/Vini-cio/odoo-multitenant-stack/actions/workflows/ci.yml)
![Odoo 18](https://img.shields.io/badge/Odoo-18.0-714B67)
![License: MIT](https://img.shields.io/badge/license-MIT-blue)

Production-minded **Odoo 18 multi-tenant** stack: one Odoo instance, one
database per client, each client on its own subdomain.

```
acme.example.com     ->  database "acme"
bakery.example.com   ->  database "bakery"
```

![Two tenants served by the same Odoo: acme with CRM in English, bakery with Point of Sale in Spanish](docs/tenants.png)

<sub>Same container, same `odoo.conf`: each subdomain gets its own database,
language, modules and data. Captured from this stack running locally.</sub>

It packages the setup I have been running in production for several small
businesses (POS, restaurants, accounting) on a single 4 GB VPS, including the
things that only show up after go-live: websockets for realtime POS screens,
memory limits, backups that actually restore, and alerting.

## Features

- **Subdomain → database routing** with `dbfilter = ^%d$` behind nginx
- **Workers + gevent in one process tree**: HTTP on 8069, websocket/bus on 8072,
  with the nginx headers realtime features need (POS, kitchen displays, live chat)
- **Tenant lifecycle scripts**: create, list, drop (with confirmation)
- **Complete, verified backups**: `pg_dump` **and** filestore, per tenant, with
  retention. Each file is written as `.partial`, checked (`pg_restore --list`,
  `tar -tzf`) and only then renamed, so a backup that says "ok" can be restored
- **Restore under any name**, neutralized by default (no emails or crons leaking
  from a staging copy to real customers). Archives are validated before anything
  is created, and a restore that fails half-way drops what it created
- **Health monitor** for cron: containers, `/web/health`, gevent port, disk,
  memory; Telegram alerts with de-duplication
- **Hardening defaults**: database manager hidden, unknown hosts dropped,
  WebDAV scanners (`PROPFIND`…) rejected at nginx, login attempts rate-limited
  per IP (`429` after a burst)
- **Sized for a small VPS**: PostgreSQL memory settings and container log
  rotation configured in `docker-compose.yml`, tunable from `.env`
- **CI** that boots the whole stack and runs the full lifecycle on every push

## Architecture

```mermaid
flowchart LR
    U[Browser / POS] -->|acme.example.com| N[nginx]
    N -->|/websocket| G[Odoo gevent :8072]
    N -->|everything else| W[Odoo workers :8069]
    W --> P[(PostgreSQL<br/>acme, bakery, ...)]
    G --> P
    W --> F[(filestore<br/>per database)]
```

Design decisions and their trade-offs are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
Real incidents and how they were fixed are in [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## Quick start

Requirements: Docker with Compose v2, `make`.

```bash
git clone https://github.com/Vini-cio/odoo-multitenant-stack.git
cd odoo-multitenant-stack

make init                      # generates .env and config/odoo.conf with random secrets
make up                        # starts postgres, odoo and nginx
make tenant NAME=acme          # creates database "acme" with base installed
```

Open <http://acme.localhost> (browsers resolve `*.localhost` to your machine).
Login `admin` / `admin` — change it right away.

Create a tenant with modules and language:

```bash
make tenant NAME=bakery MODULES=point_of_sale,account LANG=es_ES
```

## Operations

| Task | Command |
|------|---------|
| List tenants | `make tenants` |
| Back up one tenant | `make backup NAME=acme` |
| Back up all tenants | `make backup-all` |
| Restore as a staging copy | `make restore NAME=acme-test DUMP=backups/acme/acme_<ts>.dump FILESTORE=backups/acme/acme_<ts>.filestore.tar.gz` |
| Delete a tenant | `make drop NAME=acme` |
| Health check | `make monitor` |
| Follow logs | `make logs` |

![make tenants, backup, restore as a staging copy and monitor, real output](docs/operations.png)

The failure paths are covered too, because that is where backups usually lie:

![A truncated dump is rejected, a backup with Odoo down fails with exit code 1 and leaves nothing behind, login brute force gets 429](docs/failure-handling.png)

All of it runs in CI on every push.

Suggested crontab on the host:

```cron
0 5 * * *   /opt/odoo-mt/scripts/backup.sh --all  >> /var/log/odoo-mt-backup.log 2>&1
*/5 * * * * /opt/odoo-mt/scripts/monitor.sh       >> /var/log/odoo-mt-monitor.log 2>&1
```

Set `TELEGRAM_BOT_TOKEN` and `TELEGRAM_CHAT_ID` in `.env` to receive alerts.

For production monitoring, use the companion project
[**odoo-sentinel**](https://github.com/Vini-cio/odoo-sentinel) instead of
`monitor.sh`: recovery messages, reminders instead of repeated alerts,
per-tenant backup freshness, PostgreSQL long queries and lock waits, and a
`/status` command in Telegram. Its `[checks.tenants]` and
`[[checks.backup]]` sections are made for this stack's subdomains and
`backups/<tenant>/` layout.

## Going to production

- Point a wildcard DNS record `*.example.com` to the server and set `BASE_DOMAIN=example.com`.
- Terminate TLS in front of nginx (Cloudflare proxy, or certbot with a DNS
  challenge for the wildcard certificate). `proxy_mode` is already on, so Odoo
  generates correct `https://` URLs from `X-Forwarded-Proto`.
- Copy backups off the server (rclone, restic, S3…). A backup on the same disk
  is not a backup.
- Tune `workers` and `limit_memory_*` in `config/odoo.conf` to your RAM.
  Rule of thumb: `workers = CPU * 2 + 1`, capped by RAM / `limit_memory_soft`.
- Tune PostgreSQL with the `PG_*` variables in `.env` (defaults fit a 4 GB
  server). Keep `PG_MAX_CONNECTIONS` above `(workers + 2) * db_maxconn`.
- Container logs rotate at 20 MB × 5 files per service, so a chatty Odoo
  cannot fill the disk.

## Project layout

```
config/odoo.conf.example     Odoo config (dbfilter, workers, gevent, limits)
nginx/templates/             nginx vhost, rendered with BASE_DOMAIN
scripts/                     tenant, backup, restore, monitor
addons/                      your custom modules (mounted read-only)
.github/workflows/ci.yml     lint + full lifecycle smoke test
```

## License

MIT — see [LICENSE](LICENSE).

Author: **Antony Pineda** — Odoo technical consultant & developer.
