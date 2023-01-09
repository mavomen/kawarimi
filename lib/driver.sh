#!/usr/bin/env bash
set -euo pipefail

# lib/driver.sh — driver loader for kawarimi.
# Sources drivers/<name>.sh and verifies the six driver::* functions exist.
# Depends on lib/log.sh (diagnostics), lib/config.sh (config::get), and
# lib/health.sh (driver::health delegates to health::check).

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "${LIB_DIR}/log.sh"
# shellcheck disable=SC1091
source "${LIB_DIR}/config.sh"
# shellcheck disable=SC1091
source "${LIB_DIR}/health.sh"

# driver::_drivers_dir — print the drivers directory (env overridable for tests).
driver::_drivers_dir() {
  printf '%s' "${KAWARIMI_DRIVERS_DIR:-${LIB_DIR}/../drivers}"
}

# driver::load <name> — source drivers/<name>.sh, verify all six functions exist.
#   Exit 0 if loaded, exit 2 if the file is missing or any function is absent.
driver::load() {
  local name="$1" driver_file func missing=0
  driver_file="$(driver::_drivers_dir)/${name}.sh"
  if [[ ! -f "${driver_file}" ]]; then
    log::error "driver '${name}': driver file not found at ${driver_file}"
    return 2
  fi
  # shellcheck disable=SC1090
  source "${driver_file}"
  for func in \
    driver::deploy \
    driver::health \
    driver::shift_traffic \
    driver::finalize \
    driver::rollback \
    driver::current_version; do
    if ! declare -f "${func}" >/dev/null 2>&1; then
      log::error "driver '${name}': missing function '${func}'"
      missing=1
    fi
  done
  if [[ "${missing}" == "1" ]]; then
    return 2
  fi
  return 0
}
