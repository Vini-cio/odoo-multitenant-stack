#!/usr/bin/env bash
# Manage tenants (one Odoo database per client).
#
#   tenant.sh create <name> [modules] [lang]   e.g. create acme sale,account es_ES
#   tenant.sh list
#   tenant.sh drop <name>                      asks for confirmation
#
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

usage() { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

cmd_create() {
    local name="${1:-}" modules="${2:-base}" lang="${3:-en_US}"
    [[ -n "$name" ]] || usage
    validate_tenant "$name"
    # Odoo codes look like en_US, es_419, sr@latin. A locale such as C.UTF-8
    # would be installed as a broken, active language.
    [[ "$lang" =~ ^[a-z]{2,3}(_[A-Z0-9]{2,3})?(@[a-z]+)?$ ]] \
        || die "invalid language code '$lang' (expected something like en_US or es_ES)"
    tenant_exists "$name" && die "tenant '$name' already exists"

    log "creating tenant '$name' (modules: $modules, lang: $lang)"
    dc run --rm -T odoo odoo \
        -d "$name" -i "$modules" --load-language "$lang" \
        --without-demo=all --stop-after-init --no-http
    log "done -> http://${name}.${BASE_DOMAIN:-localhost}  (user: admin / password: admin, change it!)"
}

cmd_list() {
    list_tenants
}

cmd_drop() {
    local name="${1:-}"
    [[ -n "$name" ]] || usage
    validate_tenant "$name"
    tenant_exists "$name" || die "tenant '$name' does not exist"

    if [[ "${FORCE:-0}" != "1" ]]; then
        read -r -p "Type the tenant name to confirm deletion of '$name': " answer
        [[ "$answer" == "$name" ]] || die "aborted"
    fi
    log "dropping tenant '$name'"
    psql_db "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$name'" >/dev/null
    psql_db "DROP DATABASE \"$name\""
    dc exec -T odoo rm -rf "/var/lib/odoo/filestore/$name"
    log "done"
}

case "${1:-}" in
    create) shift; cmd_create "$@" ;;
    list)   shift; cmd_list ;;
    drop)   shift; cmd_drop "$@" ;;
    *)      usage ;;
esac
