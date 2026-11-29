#!/usr/bin/env bash
# Create .env and config/odoo.conf with random secrets. Safe to re-run:
# existing files are never overwritten.
set -euo pipefail
cd "$(dirname "$0")/.."

rand() { head -c 512 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-"${1:-32}"; }

if [[ -f .env ]]; then
    echo ".env already exists, keeping it"
else
    sed "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$(rand 32)/" .env.example > .env
    chmod 600 .env
    echo "created .env"
fi

if [[ -f config/odoo.conf ]]; then
    echo "config/odoo.conf already exists, keeping it"
else
    admin_passwd="$(rand 32)"
    sed "s/__ADMIN_PASSWD__/${admin_passwd}/" config/odoo.conf.example > config/odoo.conf
    chmod 644 config/odoo.conf
    echo "created config/odoo.conf"
    echo "Odoo master password: ${admin_passwd}  (store it in your password manager)"
fi
