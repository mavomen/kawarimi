#!/usr/bin/env bash
set -euo pipefail

# lib/strategy.sh — strategy loader for kawarimi.
# Sources strategies/<name>.sh and verifies the strategy contract functions exist.
# Depends on lib/log.sh (diagnostics).

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "${LIB_DIR}/log.sh"

# strategy::_strategies_dir — print the strategies directory (env overridable for tests).
strategy::_strategies_dir() {
  printf '%s' "${KAWARIMI_STRATEGIES_DIR:-${LIB_DIR}/../strategies}"
}

# strategy::load <name> — source strategies/<name>.sh, verify contract functions exist.
#   Exit 0 if loaded, exit 2 if the file is missing or any function is absent.
strategy::load() {
  local name="$1" strategy_file func missing=0
  strategy_file="$(strategy::_strategies_dir)/${name}.sh"
  if [[ ! -f "${strategy_file}" ]]; then
    log::error "strategy '${name}': strategy file not found at ${strategy_file}"
    return 2
  fi
  # shellcheck disable=SC1090
  source "${strategy_file}"
  for func in strategy::deploy strategy::rollback; do
    if ! declare -f "${func}" >/dev/null 2>&1; then
      log::error "strategy '${name}': missing function '${func}'"
      missing=1
    fi
  done
  if [[ "${missing}" == "1" ]]; then
    return 2
  fi
  return 0
}
