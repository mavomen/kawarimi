#!/usr/bin/env bash
set -euo pipefail

# strategies/bluegreen.sh — blue-green deployment strategy.
# Contract: strategy::deploy <target> <new_version>, strategy::rollback <target>.
# Phase flow: preparing → verifying → shifting → observing → promoted.
# Depends on lib/log.sh, lib/state.sh, lib/driver.sh, lib/health.sh, lib/trap.sh
#   (sourced by caller).

# strategy::deploy <target> <new_version> — blue-green deploy with phase flow.
strategy::deploy() {
  local target="$1" new_version="$2" previous_version drain_seconds
  previous_version="$(driver::current_version "${target}")"
  state::init "${target}" "bluegreen" "${previous_version}" "${new_version}"

  trap::register "rollback_${target}" "strategy::rollback ${target}"

  state::phase "${target}" "verifying"
  log::info "target '${target}': verifying new version ${new_version}"
  driver::deploy "${target}"
  driver::health "${target}"

  # Run expand migration before any traffic shifts
  migrate::expand "${target}"

  state::phase "${target}" "shifting"
  log::info "target '${target}': shifting traffic to new version"
  driver::shift_traffic "${target}" 100
  drain_seconds="$(config::get "${target}" "DRAIN_SECONDS")"
  log::info "target '${target}': draining old version for ${drain_seconds}s"
  sleep "${drain_seconds}"
  state::phase "${target}" "observing"
  log::info "target '${target}': observing new version"
  if [[ "${KAWARIMI_DRY_RUN:-0}" != "1" ]]; then
    health::gate "${target}"
  fi
  state::phase "${target}" "promoted"
  driver::finalize "${target}"
  log::info "target '${target}': blue-green deploy promoted to version ${new_version}"
  return 0
}

# strategy::rollback <target> — restore previous version.
strategy::rollback() {
  local target="$1" phase reason
  phase="$(state::get "${target}" "phase" 2>/dev/null || printf 'unknown')"
  case "${phase}" in
    promoted)
      log::info "target '${target}': already promoted, rollback not needed"
      return 0
      ;;
    *)
      reason="deployment failed during phase '${phase}'"
      ;;
  esac
  log::info "target '${target}': rolling back (reason: ${reason})"
  driver::rollback "${target}"
  state::phase "${target}" "rolled_back"
  state::set "${target}" "rollback_reason" "${reason}"
  log::info "target '${target}': rolled back to previous version"
  return 0
}
