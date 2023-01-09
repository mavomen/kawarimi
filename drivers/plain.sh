#!/usr/bin/env bash
set -euo pipefail

# drivers/plain.sh — plain-server driver (P3-T1 stub).
# Implements the six driver::* functions for the plain driver.
# Config keys:
#   PLAIN_START_COMMAND  command to start a new instance
#   PLAIN_STOP_COMMAND   command to stop the previous instance
#   PLAIN_VERSION_COMMAND command to print the active version
#   NGINX_CONFIG_PATH    path to the nginx upstream config (default: temp dir)
#   NGINX_UPSTREAM_NAME  name of the nginx upstream block (default: kawarimi_backend)

# driver::deploy <target> — deploy new version on target.
driver::deploy() {
  local target="$1"
  log::info "target '${target}': plain driver deploy"
  return 0
}

# driver::health <target> — run health check (delegates to health::check).
driver::health() {
  local target="$1"
  health::check "${target}"
}

# driver::shift_traffic <target> <weight> — shift traffic weight (0-100) to new version.
driver::shift_traffic() {
  local target="$1" weight="$2"
  log::info "target '${target}': plain driver shift_traffic weight=${weight}"
  return 0
}

# driver::finalize <target> — mark deployment complete.
driver::finalize() {
  local target="$1"
  log::info "target '${target}': plain driver finalize"
  return 0
}

# driver::rollback <target> — restore previous version.
driver::rollback() {
  local target="$1"
  log::info "target '${target}': plain driver rollback"
  return 0
}

# driver::current_version <target> — print currently active version.
driver::current_version() {
  local target="$1"
  local version
  version="$(config::get "${target}" "PLAIN_VERSION_COMMAND")"
  if [[ -z "${version}" ]]; then
    version="unknown"
  fi
  printf '%s\n' "${version}"
  return 0
}
