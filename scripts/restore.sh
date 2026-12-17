#!/usr/bin/env bash
# Restore a tenant from a backup produced by backup.sh.
#
#   restore.sh <tenant> <file.dump> [file.filestore.tar.gz]
#
# The tenant name may differ from the original one (handy for creating
# a staging copy: restore.sh acme-test backups/acme/acme_..dump ...).
# The filestore archive is renamed accordingly.
#
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

name="${1:-}" dump="${2:-}" filestore="${3:-}"
[[ -n "$name" && -n "$dump" ]] || die "usage: restore.sh <tenant> <file.dump> [file.filestore.tar.gz]"
validate_tenant "$name"
[[ -f "$dump" ]] || die "dump not found: $dump"
[[ -z "$filestore" || -f "$filestore" ]] || die "filestore archive not found: $filestore"
tenant_exists "$name" && die "tenant '$name' already exists; drop it first (scripts/tenant.sh drop $name)"

log "[$name] checking dump"
dc exec -T db pg_restore --list < "$dump" > /dev/null || die "dump is not a readable pg_dump archive: $dump"
if [[ -n "$filestore" ]]; then
    tar -tzf "$filestore" > /dev/null || die "filestore archive is not readable: $filestore"
fi

# A restore that fails half-way must not leave a half-restored tenant
# behind (it would be served on its subdomain and block the next attempt).
created=0
cleanup() {
    local code=$?
    if [[ $code -ne 0 && $created -eq 1 ]]; then
        log "[$name] restore failed, removing the partial tenant"
        psql_db "DROP DATABASE IF EXISTS \"$name\" WITH (FORCE)" >/dev/null || true
        dc exec -T odoo rm -rf "/var/lib/odoo/filestore/$name" || true
    fi
    exit $code
}
trap cleanup EXIT

log "[$name] creating database"
psql_db "CREATE DATABASE \"$name\" OWNER \"$POSTGRES_USER\" ENCODING 'UTF8' TEMPLATE template0"
created=1

log "[$name] restoring dump"
dc exec -T db pg_restore -U "$POSTGRES_USER" -d "$name" --no-owner --role="$POSTGRES_USER" < "$dump"

if [[ -n "$filestore" ]]; then
    log "[$name] restoring filestore"
    # The archive contains a single top-level folder named after the
    # original tenant; extract it under the new name.
    dc exec -T odoo sh -c "
        set -e
        mkdir -p /var/lib/odoo/filestore/'$name'
        tar -xzf - -C /var/lib/odoo/filestore/'$name' --strip-components=1
    " < "$filestore"
else
    log "[$name] warning: no filestore given, attachments will be missing"
fi

# Neutralize by default: a restored copy must not send emails or run
# crons against real customers. Set NEUTRALIZE=0 for a real disaster
# recovery of production.
if [[ "${NEUTRALIZE:-1}" == "1" ]]; then
    log "[$name] neutralizing (disable crons + outgoing mail servers). NEUTRALIZE=0 to skip."
    dc run --rm -T odoo odoo neutralize -d "$name" >/dev/null
fi

log "[$name] restored -> http://${name}.${BASE_DOMAIN:-localhost}"
