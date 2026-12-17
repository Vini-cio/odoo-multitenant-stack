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
# Both files are written as *.partial, verified, and only then renamed:
# a file without the .partial suffix is always complete and readable.
#
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

backup_tenant() {
    local name="$1" ts dir base
    validate_tenant "$name"
    tenant_exists "$name" || die "tenant '$name' does not exist"

    ts="$(date +%Y%m%d_%H%M%S)"
    dir="$BACKUP_DIR/$name"
    base="$dir/${name}_${ts}"
    mkdir -p "$dir"
    # Runs in a subshell (see main): leftovers of a failed run are removed.
    # shellcheck disable=SC2064  # expand now: $base is local and gone at exit time
    trap "rm -f '$base'.*.partial" EXIT

    log "[$name] dumping database"
    dc exec -T db pg_dump -U "$POSTGRES_USER" -Fc --no-owner "$name" > "$base.dump.partial"
    # A truncated dump (disk full, killed process) fails here instead of
    # on the day it is needed.
    [[ -s "$base.dump.partial" ]] || die "[$name] database dump is empty"
    dc exec -T db pg_restore --list < "$base.dump.partial" > /dev/null \
        || die "[$name] dump is not readable"

    log "[$name] archiving filestore"
    # if/else rather than `a && b || c`: a tar failing half-way must fail
    # the backup, not silently append an empty archive to the output.
    dc exec -T odoo sh -c "
        set -e
        mkdir -p /var/lib/odoo/filestore
        cd /var/lib/odoo/filestore
        if [ -d '$name' ]; then tar -czf - '$name'; else tar -czf - -T /dev/null; fi
    " > "$base.filestore.tar.gz.partial"
    [[ -s "$base.filestore.tar.gz.partial" ]] || die "[$name] filestore archive is empty"
    tar -tzf "$base.filestore.tar.gz.partial" > /dev/null \
        || die "[$name] filestore archive is not readable"

    mv "$base.dump.partial" "$base.dump"
    mv "$base.filestore.tar.gz.partial" "$base.filestore.tar.gz"
    log "[$name] ok (db $(du -h "$base.dump" | cut -f1), filestore $(du -h "$base.filestore.tar.gz" | cut -f1))"

    apply_retention "$dir" "$ts"
}

# Delete backups older than BACKUP_RETENTION_DAYS, but never the one just
# taken: if backups stopped for weeks, the last good copy must survive.
apply_retention() {
    local dir="$1" keep_ts="$2"
    find "$dir" -type f \( -name '*.dump' -o -name '*.filestore.tar.gz' \) \
        -mtime +"$BACKUP_RETENTION_DAYS" ! -name "*_${keep_ts}.*" -print -delete \
        | sed 's/^/  removed old backup: /'
}

main() {
    local target="${1:-}" failed=() tenants=()
    [[ -n "$target" ]] || die "usage: backup.sh <tenant> | --all"

    if [[ "$target" == "--all" ]]; then
        # (no mapfile: it does not exist in the bash 3.2 shipped with macOS)
        while IFS= read -r t; do
            [[ -n "$t" ]] && tenants+=("$t")
        done < <(list_tenants)
        [[ ${#tenants[@]} -gt 0 ]] || die "no tenants found"
    else
        tenants=("$target")
    fi

    # Each tenant runs in its own subshell, so a failure stops that tenant
    # only. The subshell must not sit in a condition (`( ... ) || ...` or
    # `if ! ( ... )`): bash ignores `set -e` there, even when set again
    # inside, and a backup failing half-way would be reported as fine.
    local rc
    for t in "${tenants[@]}"; do
        set +e
        ( set -e; backup_tenant "$t" )
        rc=$?
        set -e
        [[ $rc -eq 0 ]] || failed+=("$t")
    done

    if [[ ${#failed[@]} -gt 0 ]]; then
        notify "Backup FAILED on $(hostname): ${failed[*]}"
        die "backup failed for: ${failed[*]}"
    fi
    log "all backups completed"
}

main "$@"
