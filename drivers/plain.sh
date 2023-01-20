#!/usr/bin/env bash
set -euo pipefail

# drivers/plain.sh — plain-server driver.
# Config keys:
#   PLAIN_START_COMMAND    command to start a new instance
#   PLAIN_STOP_COMMAND     command to stop the previous instance
#   PLAIN_VERSION_COMMAND  command to print the active version
#   NGINX_CONFIG_PATH      path to the nginx upstream config
#                          (default: <tmp>/kawarimi-<target>.upstream.conf)
#   NGINX_UPSTREAM_NAME    name of the nginx upstream block (default: kawarimi_backend)
#   PLAIN_OLD_SERVER       old version server address (default: 127.0.0.1:8081)
#   PLAIN_NEW_SERVER       new version server address (default: 127.0.0.1:8082)

readonly PLAIN_OLD_SERVER_DEFAULT="127.0.0.1:8081"
readonly PLAIN_NEW_SERVER_DEFAULT="127.0.0.1:8082"
readonly PLAIN_UPSTREAM_NAME_DEFAULT="kawarimi_backend"

# plain::render_upstream <name> <old_server> <new_server> <old_weight> <new_weight>
#   Print an nginx upstream block weighting old versus new.
plain::render_upstream() {
  local name="$1" old_server="$2" new_server="$3" old_weight="$4" new_weight="$5"
  local old_mod new_mod
  if [[ "${old_weight}" -eq 0 ]]; then
    old_mod="down"
  else
    old_mod="weight=${old_weight} max_fails=3 fail_timeout=30s"
  fi
  if [[ "${new_weight}" -eq 0 ]]; then
    new_mod="down"
  else
    new_mod="weight=${new_weight} max_fails=3 fail_timeout=30s"
  fi
  cat <<EOF
# Managed by kawarimi — do not edit.
upstream ${name} {
    server ${old_server} ${old_mod};
    server ${new_server} ${new_mod};
}
EOF
}

plain::_config_path() {
  local target="$1" path
  path="$(config::get "${target}" "NGINX_CONFIG_PATH")"
  path="${path:-${TMPDIR:-/tmp}/kawarimi-${target}.upstream.conf}"
  printf '%s' "${path}"
}

plain::_upstream_name() {
  local target="$1" name
  name="$(config::get "${target}" "NGINX_UPSTREAM_NAME")"
  name="${name:-${PLAIN_UPSTREAM_NAME_DEFAULT}}"
  printf '%s' "${name}"
}

plain::_server() {
  local target="$1" key="$2" default="$3" value
  value="$(config::get "${target}" "${key}")"
  printf '%s' "${value:-${default}}"
}

# plain::_dry_run <target> <action> — log a planned dry-run action and return 0
#   if KAWARIMI_DRY_RUN is set, otherwise return 1 to continue execution.
plain::_dry_run() {
  local target="$1" action="$2"
  if [[ "${KAWARIMI_DRY_RUN:-0}" == "1" ]]; then
    log::info "target '${target}': [dry-run] would ${action}"
    return 0
  fi
  return 1
}

# plain::write_upstream <target> <old_weight> <new_weight>
#   Render the upstream config and write it atomically, keeping the previous
#   config at <path>.prev for rollback.
plain::write_upstream() {
  local target="$1" old_weight="$2" new_weight="$3"
  set +e
  plain::_dry_run "${target}" "write upstream config (old=${old_weight} new=${new_weight})"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  local path name old_server new_server content tmp
  path="$(plain::_config_path "${target}")"
  name="$(plain::_upstream_name "${target}")"
  old_server="$(plain::_server "${target}" "PLAIN_OLD_SERVER" "${PLAIN_OLD_SERVER_DEFAULT}")"
  new_server="$(plain::_server "${target}" "PLAIN_NEW_SERVER" "${PLAIN_NEW_SERVER_DEFAULT}")"
  content="$(plain::render_upstream "${name}" "${old_server}" "${new_server}" "${old_weight}" "${new_weight}")"
  mkdir -p "$(dirname "${path}")"
  if [[ -f "${path}" ]]; then
    cp "${path}" "${path}.prev"
  fi
  tmp="$(mktemp "${path}.tmp.XXXXXX")"
  printf '%s' "${content}" > "${tmp}"
  mv "${tmp}" "${path}"
}

# plain::reload_nginx <target>
#   Validate the rendered config with `nginx -t` and gracefully reload.
#   If validation fails, revert to the previous config and return non-zero.
plain::reload_nginx() {
  local target="$1" path
  set +e
  plain::_dry_run "${target}" "reload nginx"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  path="$(plain::_config_path "${target}")"
  if ! nginx -t >/dev/null 2>&1; then
    log::error "target '${target}': nginx -t validation failed, reverting config"
    if [[ -f "${path}.prev" ]]; then
      mv "${path}.prev" "${path}"
    fi
    return 1
  fi
  nginx -s reload >/dev/null 2>&1
  log::info "target '${target}': nginx reloaded"
  return 0
}

# driver::deploy <target> — deploy new version on target.
driver::deploy() {
  local target="$1" start_cmd version_cmd new_version
  set +e
  plain::_dry_run "${target}" "deploy new version"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  start_cmd="$(config::get "${target}" "PLAIN_START_COMMAND")"
  if [[ -n "${start_cmd}" ]]; then
    log::info "target '${target}': starting new instance"
    eval "${start_cmd}"
  fi
  version_cmd="$(config::get "${target}" "PLAIN_VERSION_COMMAND")"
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
  plain::_dry_run "${target}" "health check"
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
  plain::_dry_run "${target}" "shift traffic weight=${weight}"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  log::info "target '${target}': plain driver shift_traffic weight=${weight}"
  plain::write_upstream "${target}" "${old_weight}" "${weight}"
  plain::reload_nginx "${target}"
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
  plain::_dry_run "${target}" "finalize deployment"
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
  plain::_dry_run "${target}" "rollback traffic to previous version"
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
    version_cmd="$(config::get "${target}" "PLAIN_VERSION_COMMAND")"
    if [[ -n "${version_cmd}" ]]; then
      version="$(eval "${version_cmd}")"
    else
      version="unknown"
    fi
  fi
  printf '%s\n' "${version}"
  return 0
}
