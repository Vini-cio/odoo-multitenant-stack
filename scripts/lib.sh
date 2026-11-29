#!/usr/bin/env bash
# Shared helpers. Sourced by the other scripts, not executed directly.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if [[ -f .env ]]; then
    set -a
    # shellcheck disable=SC1091
    source .env
    set +a
fi

POSTGRES_USER="${POSTGRES_USER:-odoo}"
BACKUP_DIR="${BACKUP_DIR:-$ROOT_DIR/backups}"
BACKUP_RETENTION_DAYS="${BACKUP_RETENTION_DAYS:-30}"

log()  { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }
die()  { log "ERROR: $*" >&2; exit 1; }

dc() { docker compose "$@"; }

# Tenant names become database names and subdomains: keep them boring.
validate_tenant() {
    local name="$1"
    [[ "$name" =~ ^[a-z][a-z0-9-]{1,30}$ ]] \
        || die "invalid tenant '$name' (use a-z, 0-9 and '-', 2-31 chars, starting with a letter)"
    [[ "$name" != "postgres" && "$name" != "template0" && "$name" != "template1" ]] \
        || die "'$name' is a reserved name"
}

psql_db() {
    dc exec -T db psql -U "$POSTGRES_USER" -d postgres -tAc "$1"
}

tenant_exists() {
    [[ "$(psql_db "SELECT 1 FROM pg_database WHERE datname = '$1'")" == "1" ]]
}

list_tenants() {
    psql_db "SELECT datname FROM pg_database
             WHERE datistemplate = false AND datname <> 'postgres'
             ORDER BY datname"
}

# Optional Telegram notification. Silently skipped when not configured.
notify() {
    local text="$1"
    if [[ -n "${TELEGRAM_BOT_TOKEN:-}" && -n "${TELEGRAM_CHAT_ID:-}" ]]; then
        curl -fsS -m 10 -o /dev/null \
            "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
            --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
            --data-urlencode "text=${text}" \
            || log "warning: Telegram notification failed"
    fi
}
