# Architecture and design decisions

## Context

Small businesses (a restaurant, a shop, an accountant) need a real ERP but
can't pay for a dedicated server each. The goal: serve many of them from one
modest VPS (4 GB RAM, 2 vCPU) with isolation between clients' data, simple
operations, and recoverable backups.

## 1. One instance, one database per tenant

**Decision:** a single Odoo process tree serves every tenant; each tenant has
its own PostgreSQL database; the database is chosen from the subdomain.

**Why:** Odoo's workers, caches and Python interpreter are the expensive part
(~150-250 MB per worker). Sharing them across tenants is what makes a 4 GB
server viable for several clients. Separate databases keep data isolation
strict and make per-client backup, restore, migration or deletion trivial.

**Trade-offs:**
- All tenants share the same Odoo version and the same addons path. A module
  needed by one client is *available* to all (only installed where needed).
- A heavy report from one tenant consumes workers for everyone. Mitigated by
  `limit_time_*` and `limit_memory_*`.
- A tenant needing a different Odoo version or custom core patches should get
  its own instance (a second compose project with another port).

**Alternatives considered:** one container per tenant (strong isolation, but
RAM grows linearly with clients); Odoo multi-company in one database (cheap,
but no real isolation and one restore affects everyone).

## 2. Routing with `dbfilter = ^%d$`

`%d` is the first label of the hostname, so `acme.example.com` only sees the
database `acme`. `proxy_mode = True` makes Odoo trust `X-Forwarded-Host` and
`X-Forwarded-Proto` from nginx. `list_db = False` hides the database manager
from the internet.

Tenant names are validated (`^[a-z][a-z0-9-]{1,30}$`) because they become both
a database name and a DNS label.

## 3. Workers and gevent in the same config

With `workers > 0` Odoo runs in prefork mode and starts the gevent process on
`gevent_port` by itself. nginx sends `/websocket` to 8072 and everything else
to 8069.

Running a separate "gevent-only" service next to a "workers" service looks
tempting but both try to own port 8072; the one that loses leaves realtime
features silently broken. See TROUBLESHOOTING.md.

## 4. Memory limits instead of nightly restarts

`limit_memory_soft` recycles a worker after its current request once it grows
past the threshold; `limit_memory_hard` kills it. This contains slow leaks
inside Odoo instead of letting the kernel OOM killer pick a victim (often
PostgreSQL). It replaces the "restart Odoo every night via cron" pattern.

## 5. Backups = database + filestore

Attachments, product images and generated PDFs are stored in the filestore,
not in PostgreSQL. `backup.sh` therefore always produces two files per tenant:
a `pg_dump -Fc` (compressed, restorable with `pg_restore`, selective restore
possible) and a tarball of the tenant's filestore.

`restore.sh` can restore under a different name to create staging copies, and
runs `odoo neutralize` by default so a copy never sends emails or executes
scheduled actions against real customers.

A backup is only useful if it restores, so both scripts distrust their input:

- `backup.sh` writes `*.partial` files, checks they are non-empty and readable
  (`pg_restore --list`, `tar -tzf`) and renames them only then. Any failing
  step makes the whole tenant fail and the script exit non-zero, so cron (or
  odoo-sentinel's backup freshness check) notices.
- `restore.sh` validates the archives before creating the database, and drops
  the database and filestore it created if a later step fails. A half-restored
  tenant would otherwise be served by `dbfilter` as if it were fine.

## 6. Edge hardening

- `default_server` returns 444 (close connection) for any host that is not a
  tenant subdomain: bare IP scans never reach Odoo.
- Non-standard HTTP methods (`PROPFIND`, `MKCOL`…) are rejected at nginx.
  These come from WebDAV scanners and, when they reach Odoo, create anonymous
  website traffic for nothing.
- Odoo and PostgreSQL ports are not published to the host.
- `POST /web/login` and `/web/session/authenticate` are limited to 10 requests
  per minute per IP (burst 5). Only `POST` is counted, so opening the login page
  or reloading it is never throttled.
