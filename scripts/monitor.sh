#!/usr/bin/env bash
# Health check meant to run from cron every 5 minutes:
#
#   */5 * * * * /opt/odoo-mt/scripts/monitor.sh >> /var/log/odoo-mt-monitor.log 2>&1
#
# Checks containers, Odoo HTTP health, the gevent/websocket port,
# disk and memory. Sends a Telegram message when a check fails, and
# does not repeat the same alert for ALERT_COOLDOWN_MIN minutes.
#
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

DISK_MAX_PCT="${DISK_MAX_PCT:-90}"
MEM_MAX_PCT="${MEM_MAX_PCT:-90}"
ALERT_COOLDOWN_MIN="${ALERT_COOLDOWN_MIN:-10}"
STATE_DIR="${STATE_DIR:-$ROOT_DIR/.monitor}"
mkdir -p "$STATE_DIR"

problems=()

check_containers() {
    local svc state
    for svc in db odoo nginx; do
        state="$(dc ps -a --format '{{.State}}' "$svc" 2>/dev/null || true)"
        [[ "$state" == "running" ]] || problems+=("container $svc is ${state:-missing}")
    done
}

check_odoo_http() {
    dc exec -T odoo python3 -c \
        "import urllib.request; urllib.request.urlopen('http://localhost:8069/web/health', timeout=5)" \
        >/dev/null 2>&1 || problems+=("Odoo /web/health not responding")
}

check_gevent() {
    # Realtime features (POS, kitchen screens, chat) depend on it.
    dc exec -T odoo python3 -c \
        "import socket; socket.create_connection(('localhost', 8072), timeout=5)" \
        >/dev/null 2>&1 || problems+=("gevent port 8072 not listening (websocket/bus down)")
}

check_disk() {
    local pct
    pct="$(df -P "$ROOT_DIR" | awk 'NR==2 {gsub("%", "", $5); print $5}')"
    (( pct < DISK_MAX_PCT )) || problems+=("disk at ${pct}%")
}

check_memory() {
    local pct
    # Linux only (the production host); skipped when trying the stack on macOS.
    [[ -r /proc/meminfo ]] || return 0
    pct="$(awk '/MemTotal/ {t=$2} /MemAvailable/ {a=$2} END {printf "%d", (t-a)*100/t}' /proc/meminfo)"
    (( pct < MEM_MAX_PCT )) || problems+=("memory at ${pct}%")
}

# Alert once per problem per cooldown window.
alert() {
    local msg="$1" key stamp
    key="$(printf '%s' "$msg" | cksum | cut -d' ' -f1)"
    stamp="$STATE_DIR/$key"
    if [[ -f "$stamp" && -n "$(find "$stamp" -mmin -"$ALERT_COOLDOWN_MIN")" ]]; then
        return
    fi
    touch "$stamp"
    notify "[$(hostname)] $msg"
}

check_containers
check_odoo_http
check_gevent
check_disk
check_memory

if [[ ${#problems[@]} -eq 0 ]]; then
    log "OK"
    # Clear stamps so the next incident alerts immediately.
    find "$STATE_DIR" -type f -delete
    exit 0
fi

for p in "${problems[@]}"; do
    log "FAIL: $p"
    alert "$p"
done
exit 1
