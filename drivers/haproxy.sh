#!/usr/bin/env bash
set -euo pipefail

# drivers/haproxy.sh — HAProxy driver.
# Implements the six driver::* functions for blue-green and canary strategies.
# Traffic is shifted by rewriting the weighted backend config pointed to by
# HAPROXY_CONFIG_PATH and reloading via HAPROXY_RELOAD_CMD.
# Config keys:
#   HAPROXY_CONFIG_PATH   path to the haproxy config file
#   HAPROXY_BACKEND_NAME  name of the haproxy backend block (default: kawarimi_backend)
#   HAPROXY_OLD_SERVER    old version server address (default: 127.0.0.1:8081)
#   HAPROXY_NEW_SERVER    new version server address (default: 127.0.0.1:8082)
#   HAPROXY_RELOAD_CMD    command to reload haproxy after config change
#   HAPROXY_START_COMMAND command to start a new instance
#   HAPROXY_STOP_COMMAND  command to stop the previous instance
#   HAPROXY_VERSION_COMMAND command to print the active version

readonly HAPROXY_BACKEND_NAME_DEFAULT="kawarimi_backend"
readonly HAPROXY_OLD_SERVER_DEFAULT="127.0.0.1:8081"
readonly HAPROXY_NEW_SERVER_DEFAULT="127.0.0.1:8082"

# haproxy::_config_path <target> — print the haproxy config file path.
haproxy::_config_path() {
  local target="$1" path
  path="$(config::get "${target}" "HAPROXY_CONFIG_PATH")"
  printf '%s' "${path}"
}

# haproxy::_backend_name <target> — print the haproxy backend block name.
haproxy::_backend_name() {
  local target="$1" name
  name="$(config::get "${target}" "HAPROXY_BACKEND_NAME")"
  name="${name:-${HAPROXY_BACKEND_NAME_DEFAULT}}"
  printf '%s' "${name}"
}

# haproxy::_server <target> <key> <default> — print a configured server address.
haproxy::_server() {
  local target="$1" key="$2" default="$3" value
  value="$(config::get "${target}" "${key}")"
  printf '%s' "${value:-${default}}"
}

# haproxy::_render_backend <name> <old_server> <new_server> <old_weight> <new_weight>
#   Print a haproxy backend block weighting old versus new servers.
haproxy::_render_backend() {
  local name="$1" old_server="$2" new_server="$3" old_weight="$4" new_weight="$5"
  local old_mod new_mod
  if [[ "${old_weight}" -eq 0 ]]; then
    old_mod="disabled"
  else
    old_mod="weight=${old_weight} maxconn 100 check"
  fi
  if [[ "${new_weight}" -eq 0 ]]; then
    new_mod="disabled"
  else
    new_mod="weight=${new_weight} maxconn 100 check"
  fi
  cat <<EOF
# Managed by kawarimi — do not edit.
backend ${name}
    server old_server ${old_server} ${old_mod}
    server new_server ${new_server} ${new_mod}
EOF
}

# haproxy::_dry_run <target> <action> — log a planned dry-run action and return 0
#   if KAWARIMI_DRY_RUN is set, otherwise return 1 to continue execution.
haproxy::_dry_run() {
  local target="$1" action="$2"
  if [[ "${KAWARIMI_DRY_RUN:-0}" == "1" ]]; then
    log::info "target '${target}': [dry-run] would ${action}"
    return 0
  fi
  return 1
}

# haproxy::_write_backend <target> <old_weight> <new_weight>
#   Render the backend config and write it atomically, keeping the previous
#   config at <path>.prev for rollback.
haproxy::_write_backend() {
  local target="$1" old_weight="$2" new_weight="$3"
  set +e
  haproxy::_dry_run "${target}" "write backend config (old=${old_weight} new=${new_weight})"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  local path name old_server new_server content tmp
  path="$(haproxy::_config_path "${target}")"
  name="$(haproxy::_backend_name "${target}")"
  old_server="$(haproxy::_server "${target}" "HAPROXY_OLD_SERVER" "${HAPROXY_OLD_SERVER_DEFAULT}")"
  new_server="$(haproxy::_server "${target}" "HAPROXY_NEW_SERVER" "${HAPROXY_NEW_SERVER_DEFAULT}")"
  content="$(haproxy::_render_backend "${name}" "${old_server}" "${new_server}" "${old_weight}" "${new_weight}")"
  mkdir -p "$(dirname "${path}")"
  if [[ -f "${path}" ]]; then
    cp "${path}" "${path}.prev"
  fi
  tmp="$(mktemp "${path}.tmp.XXXXXX")"
  printf '%s' "${content}" > "${tmp}"
  mv "${tmp}" "${path}"
}

# haproxy::_reload <target>
#   Validate the rendered config with `haproxy -c -f` and reload via
#   HAPROXY_RELOAD_CMD. If validation fails, revert to the previous config
#   and return non-zero.
haproxy::_reload() {
  local target="$1" path reload_cmd
  set +e
  haproxy::_dry_run "${target}" "reload haproxy"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  path="$(haproxy::_config_path "${target}")"
  if ! haproxy -c -f "${path}" >/dev/null 2>&1; then
    log::error "target '${target}': haproxy -c validation failed, reverting config"
    if [[ -f "${path}.prev" ]]; then
      mv "${path}.prev" "${path}"
    fi
    return 1
  fi
  reload_cmd="$(config::get "${target}" "HAPROXY_RELOAD_CMD")"
  if [[ -n "${reload_cmd}" ]]; then
    eval "${reload_cmd}"
    log::info "target '${target}': haproxy reloaded"
  else
    log::info "target '${target}': haproxy config written (no reload command configured)"
  fi
  return 0
}

# driver::deploy <target> — deploy new version on target.
driver::deploy() {
  local target="$1" start_cmd version_cmd new_version
  set +e
  haproxy::_dry_run "${target}" "deploy new version"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  start_cmd="$(config::get "${target}" "HAPROXY_START_COMMAND")"
  if [[ -n "${start_cmd}" ]]; then
    log::info "target '${target}': starting new instance"
    eval "${start_cmd}"
  fi
  version_cmd="$(config::get "${target}" "HAPROXY_VERSION_COMMAND")"
  if [[ -n "${version_cmd}" ]]; then
    new_version="$(eval "${version_cmd}")"
  else
    new_version="unknown"
  fi
  state::set "${target}" "new_version" "${new_version}"
  log::info "target '${target}': deployed version ${new_version}"
  return 0
}

# driver::health <target> — run health check (delegates to health::check).
driver::health() {
  local target="$1"
  set +e
  haproxy::_dry_run "${target}" "health check"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  health::check "${target}"
}

# driver::shift_traffic <target> <weight> — shift traffic weight (0-100) to new version.
driver::shift_traffic() {
  local target="$1" weight="$2" old_weight
  if [[ ! "${weight}" =~ ^[0-9]+$ ]] || [[ "${weight}" -lt 0 || "${weight}" -gt 100 ]]; then
    log::error "target '${target}': invalid weight '${weight}' (must be 0-100)"
    return 2
  fi
  old_weight=$((100 - weight))
  set +e
  haproxy::_dry_run "${target}" "shift traffic weight=${weight}"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  log::info "target '${target}': haproxy driver shift_traffic weight=${weight}"
  haproxy::_write_backend "${target}" "${old_weight}" "${weight}"
  haproxy::_reload "${target}"
  local reload_rc="$?"
  if [[ "${reload_rc}" -ne 0 ]]; then
    return 1
  fi
  return 0
}

# driver::finalize <target> — mark deployment complete.
driver::finalize() {
  local target="$1"
  set +e
  haproxy::_dry_run "${target}" "finalize deployment"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  state::phase "${target}" "promoted"
  log::info "target '${target}': deployment finalized"
  return 0
}

# driver::rollback <target> — restore previous version.
driver::rollback() {
  local target="$1"
  set +e
  haproxy::_dry_run "${target}" "rollback traffic to previous version"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  log::info "target '${target}': rolling back traffic to previous version"
  driver::shift_traffic "${target}" 0
  return 0
}

# driver::current_version <target> — print currently active version.
driver::current_version() {
  local target="$1" version version_cmd
  version="$(state::get "${target}" "new_version" 2>/dev/null || printf '')"
  if [[ -z "${version}" ]]; then
    version_cmd="$(config::get "${target}" "HAPROXY_VERSION_COMMAND")"
    if [[ -n "${version_cmd}" ]]; then
      version="$(eval "${version_cmd}")"
    else
      version="unknown"
    fi
  fi
  printf '%s\n' "${version}"
  return 0
}
