#!/usr/bin/env bash
# Back up one tenant or all of them: database dump AND filestore.
#
#   backup.sh <tenant>
#   backup.sh --all
#
# A database dump alone is not a backup of Odoo: attachments, images
# and generated reports live in the filestore. Restoring only the dump
# gives you a working instance full of broken images.
#
# Output: $BACKUP_DIR/<tenant>/<tenant>_<timestamp>.dump
#         $BACKUP_DIR/<tenant>/<tenant>_<timestamp>.filestore.tar.gz
#
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

backup_tenant() {
    local name="$1" ts dir
    validate_tenant "$name"
    tenant_exists "$name" || die "tenant '$name' does not exist"

    ts="$(date +%Y%m%d_%H%M%S)"
    dir="$BACKUP_DIR/$name"
    mkdir -p "$dir"

    log "[$name] dumping database"
    dc exec -T db pg_dump -U "$POSTGRES_USER" -Fc --no-owner "$name" \
        > "$dir/${name}_${ts}.dump.partial"
    mv "$dir/${name}_${ts}.dump.partial" "$dir/${name}_${ts}.dump"

    log "[$name] archiving filestore"
    dc exec -T odoo sh -c \
        "cd /var/lib/odoo/filestore 2>/dev/null && [ -d '$name' ] && tar -czf - '$name' || tar -czf - -T /dev/null" \
        > "$dir/${name}_${ts}.filestore.tar.gz"

    log "[$name] ok ($(du -sh "$dir/${name}_${ts}.dump" | cut -f1) db)"

    find "$dir" -type f -mtime +"$BACKUP_RETENTION_DAYS" -delete
}

main() {
    local target="${1:-}" failed=()
    [[ -n "$target" ]] || die "usage: backup.sh <tenant> | --all"

    if [[ "$target" == "--all" ]]; then
        mapfile -t tenants < <(list_tenants)
        [[ ${#tenants[@]} -gt 0 ]] || die "no tenants found"
        for t in "${tenants[@]}"; do
            # One failing tenant must not stop the others.
            ( backup_tenant "$t" ) || failed+=("$t")
        done
    else
        ( backup_tenant "$target" ) || failed+=("$target")
    fi

    if [[ ${#failed[@]} -gt 0 ]]; then
        notify "Backup FAILED on $(hostname): ${failed[*]}"
        die "backup failed for: ${failed[*]}"
    fi
    log "all backups completed"
}

main "$@"
