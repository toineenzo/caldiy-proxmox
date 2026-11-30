#!/usr/bin/env bash
source <(curl -fsSL "${CALDIY_REPO_RAW:-https://raw.githubusercontent.com/toineenzo/caldiy-proxmox/main}/misc/build.func")
# Copyright (c) 2026 toineenzo
# License: MIT | https://github.com/toineenzo/caldiy-proxmox
# Source: https://github.com/calcom/cal.diy

APP="Cal.diy"
var_tags="${var_tags:-calendar;scheduling}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-3072}"
var_disk="${var_disk:-16}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_unprivileged="${var_unprivileged:-1}"

variables
header_info "$APP"
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources
  if [[ ! -d "${CALDIY_APP}" || ! -f "${CALDIY_ENV}" ]]; then
    msg_error "No ${APP} Installation Found!"
    exit 1
  fi
  CALDIY_LOG="/var/log/caldiy-update.log"
  : >"$CALDIY_LOG"

  local current latest
  current="$(cat "${CALDIY_DIR}/version" 2>/dev/null || echo none)"
  latest="$(caldiy_latest_tag)"
  if [[ -z "$latest" || "$latest" == "null" ]]; then
    msg_error "Could not determine the latest release"
    exit 1
  fi
  if [[ "$current" == "$latest" && "${FORCE:-no}" != "yes" ]]; then
    msg_ok "${APP} is already up to date (${current})"
    exit 0
  fi
  msg_ok "Updating ${APP}: ${current} → ${latest}"

  caldiy_fetch_release "$latest" "${CALDIY_DIR}/app.new"
  caldiy_setup_node "$(caldiy_build_node_major "${CALDIY_DIR}/app.new")"

  msg_info "Stopping services"
  systemctl stop caldiy-web caldiy-api
  msg_ok "Stopped services"

  caldiy_backup_db "pre-${latest}"

  msg_info "Swapping application files"
  rm -rf "${CALDIY_DIR}/app.old"
  mv "${CALDIY_APP}" "${CALDIY_DIR}/app.old"
  mv "${CALDIY_DIR}/app.new" "${CALDIY_APP}"
  msg_ok "Swapped application files (previous version kept in ${CALDIY_DIR}/app.old)"

  caldiy_install_helpers
  caldiy_apply_urls
  caldiy_migrate

  msg_info "Starting services"
  systemctl start caldiy-api caldiy-web
  if caldiy_wait_healthy; then
    echo "$latest" >"${CALDIY_DIR}/version"
    msg_ok "Started services"
    msg_ok "Updated ${APP} to ${latest}"
  else
    msg_error "Web app did not become healthy; check: journalctl -u caldiy-web -n 100"
    echo -e "${INFO}${YW}Roll back with: systemctl stop caldiy-web caldiy-api && rm -rf ${CALDIY_APP} && mv ${CALDIY_DIR}/app.old ${CALDIY_APP} && caldiy-restore <backup> ${CL}"
    exit 1
  fi
  exit 0
}

start
build_container
description

msg_ok "Completed Successfully!\n"
echo -e "${INFO}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${TAB}${BL}${WEBAPP_URL:-http://${IP}:${CALDIY_WEB_PORT}}${CL}"
echo -e "${INFO}${YW}API v2:${CL} ${BL}${API_V2_URL:-http://${IP}:${CALDIY_API_PORT}/v2}${CL}"
echo -e "${INFO}${YW}Open the web app and create the first (admin) account in the setup wizard.${CL}"
