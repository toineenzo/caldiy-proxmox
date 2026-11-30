#!/usr/bin/env bash
# Copyright (c) 2026 toineenzo
# License: MIT | https://github.com/toineenzo/caldiy-proxmox
# Source: https://github.com/calcom/cal.diy
#
# Runs inside the LXC (started by ct/caldiy.sh). Installs PostgreSQL, Redis,
# Node.js and a prebuilt Cal.diy release (web app + API v2) as systemd services.

CALDIY_REPO_RAW="${CALDIY_REPO_RAW:-https://raw.githubusercontent.com/toineenzo/caldiy-proxmox/main}"
# shellcheck source=/dev/null
source <(curl -fsSL "${CALDIY_REPO_RAW}/misc/install.func")
: >"$CALDIY_LOG"
catch_errors
setting_up_container
update_os

WEBAPP_URL="${WEBAPP_URL%/}"
API_V2_URL="${API_V2_URL%/}"
[[ -n "$WEBAPP_URL" && -n "$API_V2_URL" ]] || { msg_error "WEBAPP_URL and API_V2_URL must be set"; exit 1; }

msg_info "Installing dependencies"
$STD apt-get install -y curl ca-certificates gnupg jq zstd openssl sudo locales \
  postgresql postgresql-contrib redis-server
msg_ok "Installed dependencies"

msg_info "Configuring Redis"
sed -i 's/^#\? *maxmemory .*/maxmemory 128mb/; s/^#\? *maxmemory-policy .*/maxmemory-policy allkeys-lru/' /etc/redis/redis.conf
grep -q '^maxmemory ' /etc/redis/redis.conf || echo "maxmemory 128mb" >>/etc/redis/redis.conf
systemctl enable -q --now redis-server
systemctl restart redis-server
msg_ok "Configured Redis"

msg_info "Setting up PostgreSQL"
systemctl enable -q --now postgresql
DB_PASS="$(openssl rand -hex 24)"
$STD runuser -u postgres -- psql -v ON_ERROR_STOP=1 <<EOF
CREATE ROLE caldiy WITH LOGIN PASSWORD '${DB_PASS}';
CREATE DATABASE caldiy OWNER caldiy ENCODING 'UTF8' TEMPLATE template0;
EOF
msg_ok "Set up PostgreSQL $(runuser -u postgres -- psql -tAc 'show server_version' | cut -d' ' -f1)"

msg_info "Creating service user and configuration"
id "$CALDIY_USER" &>/dev/null || useradd --system --home-dir "$CALDIY_DIR" --shell /usr/sbin/nologin "$CALDIY_USER"
mkdir -p "${CALDIY_DIR}"/{bin,backups}
DB_URL="postgresql://caldiy:${DB_PASS}@127.0.0.1:5432/caldiy"
API_BASE="${API_V2_URL%/v2}"
umask 077
cat >"$CALDIY_ENV" <<EOF
# Cal.diy configuration. Change the URLs below and run: systemctl restart caldiy-web caldiy-api
NEXT_PUBLIC_WEBAPP_URL=${WEBAPP_URL}
NEXT_PUBLIC_API_V2_URL=${API_V2_URL}
NEXTAUTH_URL=${WEBAPP_URL}/api/auth
WEB_APP_URL=${WEBAPP_URL}
API_URL=${API_BASE}

DATABASE_URL=${DB_URL}
DATABASE_DIRECT_URL=${DB_URL}
DATABASE_READ_URL=${DB_URL}
DATABASE_WRITE_URL=${DB_URL}
DATABASE_HOST=127.0.0.1:5432
REDIS_URL=redis://127.0.0.1:6379

NEXTAUTH_SECRET=$(openssl rand -base64 32)
CALENDSO_ENCRYPTION_KEY=$(openssl rand -base64 24)
JWT_SECRET=$(openssl rand -hex 32)

CALCOM_TELEMETRY_DISABLED=1
NODE_ENV=production
API_PORT=${CALDIY_API_PORT}
API_KEY_PREFIX=cal_
REWRITE_API_V2_PREFIX=true
ENABLE_SLOTS_WORKERS=false
IS_TEAM_BILLING_ENABLED=false
STRIPE_API_KEY=not-used
STRIPE_WEBHOOK_SECRET=not-used
LOG_LEVEL=warn
DATABASE_READ_POOL_MAX=5
DATABASE_WRITE_POOL_MAX=5
DATABASE_READ_WORKER_POOL_MAX=2
DATABASE_WRITE_WORKER_POOL_MAX=2

# E-mail (booking confirmations). Fill in and restart the services.
#EMAIL_FROM=cal@example.com
#EMAIL_SERVER_HOST=smtp.example.com
#EMAIL_SERVER_PORT=587
#EMAIL_SERVER_USER=
#EMAIL_SERVER_PASSWORD=
EOF
umask 022
chown -R "${CALDIY_USER}:${CALDIY_USER}" "$CALDIY_DIR"
chmod 600 "$CALDIY_ENV"
msg_ok "Created service user and configuration (${CALDIY_ENV})"

# ---------------------------------------------------------------- helper commands
caldiy_install_helpers

# ---------------------------------------------------------------- application
RELEASE="$(caldiy_latest_tag)"
[[ -n "$RELEASE" && "$RELEASE" != "null" ]] || { msg_error "No Cal.diy release found in ${CALDIY_REPO}"; exit 1; }
caldiy_fetch_release "$RELEASE" "$CALDIY_APP"
caldiy_setup_node "$(caldiy_build_node_major "$CALDIY_APP")"

msg_info "Applying URLs to the web build"
runuser -u "$CALDIY_USER" -- "${CALDIY_DIR}/bin/caldiy-apply-urls"
msg_ok "Applied URLs (${WEBAPP_URL}, ${API_V2_URL})"

caldiy_migrate

msg_info "Creating services"
cat >/etc/systemd/system/caldiy-web.service <<EOF
[Unit]
Description=Cal.diy web app
After=network-online.target postgresql.service redis-server.service
Wants=network-online.target postgresql.service redis-server.service

[Service]
Type=simple
User=${CALDIY_USER}
Group=${CALDIY_USER}
WorkingDirectory=${CALDIY_APP}/apps/web
EnvironmentFile=${CALDIY_ENV}
Environment=PORT=${CALDIY_WEB_PORT}
Environment=HOSTNAME=0.0.0.0
ExecStartPre=${CALDIY_DIR}/bin/caldiy-apply-urls
ExecStart=/usr/bin/npx --no-install next start -p ${CALDIY_WEB_PORT}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
cat >/etc/systemd/system/caldiy-api.service <<EOF
[Unit]
Description=Cal.diy API v2
After=network-online.target postgresql.service redis-server.service
Wants=network-online.target postgresql.service redis-server.service

[Service]
Type=simple
User=${CALDIY_USER}
Group=${CALDIY_USER}
WorkingDirectory=${CALDIY_APP}/apps/api/v2
EnvironmentFile=${CALDIY_ENV}
ExecStart=/usr/bin/node dist/apps/api/v2/src/main.js
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable -q --now caldiy-api caldiy-web
msg_ok "Created services"

msg_info "Waiting for Cal.diy to start"
if caldiy_wait_healthy; then
  msg_ok "Cal.diy is running"
else
  msg_warn "Cal.diy did not respond yet; check: journalctl -u caldiy-web -n 100"
fi
echo "$RELEASE" >"${CALDIY_DIR}/version"

motd_ssh
customize
cleanup_lxc
