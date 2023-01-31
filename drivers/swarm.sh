#!/usr/bin/env bash
set -euo pipefail

# drivers/swarm.sh — Docker Swarm driver.
# Implements the six driver::* functions. Traffic is shifted by rewriting the
# weighted proxy config pointed to by SWARM_SERVICE_PROXY and reloading it.
# Config keys:
#   SWARM_SERVICE_STABLE     stable service name
#   SWARM_SERVICE_CANARY     canary service name
#   SWARM_SERVICE_PROXY      path to the proxy (nginx) upstream config file
#   SWARM_REPLICAS_STABLE    stable service replicas
#   SWARM_REPLICAS_CANARY    canary service replicas
#   SWARM_IMAGE_STABLE       stable image
#   SWARM_IMAGE_CANARY       canary image
#   SWARM_PROXY_RELOAD_CMD   optional command to reload the proxy

readonly SWARM_PROXY_NAME_DEFAULT="kawarimi_swarm_backend"

# swarm::_service_stable <target> — print the stable service name.
swarm::_service_stable() {
  local target="$1" service
  service="$(config::get "${target}" "SWARM_SERVICE_STABLE")"
  printf '%s' "${service}"
}

# swarm::_service_canary <target> — print the canary service name.
swarm::_service_canary() {
  local target="$1" service
  service="$(config::get "${target}" "SWARM_SERVICE_CANARY")"
  printf '%s' "${service}"
}

# swarm::_proxy_path <target> — print the proxy config file path.
swarm::_proxy_path() {
  local target="$1" path
  path="$(config::get "${target}" "SWARM_SERVICE_PROXY")"
  printf '%s' "${path}"
}

# swarm::_reload_cmd <target> — print the optional proxy reload command.
swarm::_reload_cmd() {
  local target="$1" cmd
  cmd="$(config::get "${target}" "SWARM_PROXY_RELOAD_CMD")"
  printf '%s' "${cmd}"
}

# swarm::_image_canary <target> — print the canary image.
swarm::_image_canary() {
  local target="$1" image
  image="$(config::get "${target}" "SWARM_IMAGE_CANARY")"
  printf '%s' "${image}"
}

# swarm::_dry_run <target> <action> — log a planned dry-run action and return 0
#   if KAWARIMI_DRY_RUN is set, otherwise return 1 to continue execution.
swarm::_dry_run() {
  local target="$1" action="$2"
  if [[ "${KAWARIMI_DRY_RUN:-0}" == "1" ]]; then
    log::info "target '${target}': [dry-run] would ${action}"
    return 0
  fi
  return 1
}

# swarm::_render_proxy <name> <stable_service> <canary_service> <stable_weight> <canary_weight>
#   Print an nginx upstream block weighting the stable and canary Swarm services.
swarm::_render_proxy() {
  local name="$1" stable_service="$2" canary_service="$3" stable_weight="$4" canary_weight="$5"
  local stable_mod canary_mod
  if [[ "${stable_weight}" -eq 0 ]]; then
    stable_mod="down"
  else
    stable_mod="weight=${stable_weight} max_fails=3 fail_timeout=30s"
  fi
  if [[ "${canary_weight}" -eq 0 ]]; then
    canary_mod="down"
  else
    canary_mod="weight=${canary_weight} max_fails=3 fail_timeout=30s"
  fi
  cat <<EOF
# Managed by kawarimi — do not edit.
upstream ${name} {
    server ${stable_service} ${stable_mod};
    server ${canary_service} ${canary_mod};
}
EOF
}

# swarm::_write_proxy <target> <old_weight> <new_weight>
#   Render the proxy config and write it atomically, keeping the previous
#   config at <path>.prev for rollback.
swarm::_write_proxy() {
  local target="$1" old_weight="$2" new_weight="$3"
  set +e
  swarm::_dry_run "${target}" "write proxy config (old=${old_weight} new=${new_weight})"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  local path name stable_service canary_service content tmp
  path="$(swarm::_proxy_path "${target}")"
  name="$(printf '%s' "${SWARM_PROXY_NAME_DEFAULT}")"
  stable_service="$(swarm::_service_stable "${target}")"
  canary_service="$(swarm::_service_canary "${target}")"
  content="$(swarm::_render_proxy "${name}" "${stable_service}" "${canary_service}" "${old_weight}" "${new_weight}")"
  mkdir -p "$(dirname "${path}")"
  if [[ -f "${path}" ]]; then
    cp "${path}" "${path}.prev"
  fi
  tmp="$(mktemp "${path}.tmp.XXXXXX")"
  printf '%s' "${content}" > "${tmp}"
  mv "${tmp}" "${path}"
}

# swarm::_reload_proxy <target> — reload the proxy if a reload command is configured.
swarm::_reload_proxy() {
  local target="$1" cmd
  set +e
  swarm::_dry_run "${target}" "reload proxy"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  cmd="$(swarm::_reload_cmd "${target}")"
  if [[ -n "${cmd}" ]]; then
    eval "${cmd}"
    log::info "target '${target}': proxy reloaded"
  else
    log::info "target '${target}': proxy config written (no reload command configured)"
  fi
  return 0
}

# driver::deploy <target> — update the canary service image.
driver::deploy() {
  local target="$1" image service
  set +e
  swarm::_dry_run "${target}" "deploy new version"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  image="$(swarm::_image_canary "${target}")"
  service="$(swarm::_service_canary "${target}")"
  log::info "target '${target}': updating service ${service} to image ${image}"
  docker service update --image "${image}" "${service}"
  state::set "${target}" "new_version" "${image}"
  log::info "target '${target}': deployed version ${image}"
  return 0
}

# driver::health <target> — check the canary service has running tasks.
driver::health() {
  local target="$1" service
  set +e
  swarm::_dry_run "${target}" "health check"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  service="$(swarm::_service_canary "${target}")"
  docker service ps "${service}" --filter desired-state=running >/dev/null
  log::info "target '${target}': service ${service} is healthy"
  return 0
}

# driver::shift_traffic <target> <weight> — shift traffic weight (0-100).
driver::shift_traffic() {
  local target="$1" weight="$2" old_weight
  if [[ ! "${weight}" =~ ^[0-9]+$ ]] || [[ "${weight}" -lt 0 || "${weight}" -gt 100 ]]; then
    log::error "target '${target}': invalid weight '${weight}' (must be 0-100)"
    return 2
  fi
  old_weight=$((100 - weight))
  set +e
  swarm::_dry_run "${target}" "shift traffic weight=${weight}"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  log::info "target '${target}': swarm driver shift_traffic weight=${weight}"
  swarm::_write_proxy "${target}" "${old_weight}" "${weight}"
  swarm::_reload_proxy "${target}"
  return 0
}

# driver::finalize <target> — mark deployment complete.
driver::finalize() {
  local target="$1"
  set +e
  swarm::_dry_run "${target}" "finalize deployment"
  local dry_rc="$?"
  set -e
  if [[ "${dry_rc}" -eq 0 ]]; then
    return 0
  fi
  state::phase "${target}" "promoted"
  log::info "target '${target}': deployment finalized"
  return 0
}

# driver::rollback <target> — restore previous version by selecting stable only.
driver::rollback() {
  local target="$1"
  set +e
  swarm::_dry_run "${target}" "rollback traffic to previous version"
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
  local target="$1" version
  version="$(state::get "${target}" "new_version" 2>/dev/null || printf '')"
  if [[ -z "${version}" ]]; then
    version="$(swarm::_image_canary "${target}")"
  fi
  printf '%s\n' "${version}"
  return 0
}
