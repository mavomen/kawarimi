#!/usr/bin/env bash
set -euo pipefail

# strategies/canary.sh — canary deployment strategy.
# Contract: strategy::deploy <target> <new_version>, strategy::rollback <target>.
# Phase flow: preparing → verifying → canary_step → observing → promoted.
# Depends on lib/log.sh, lib/state.sh, lib/driver.sh, lib/health.sh, lib/trap.sh,
#   lib/migrate.sh, lib/metrics.sh, lib/flags.sh (sourced by caller).

# strategy::deploy <target> <new_version> — canary deploy with stepped rollout.
strategy::deploy() {
  local target="$1" new_version="$2" previous_version steps hold_seconds weight step_index
  local flag_enabled flag_enable_steps flag_disable_on_rollback

  previous_version="$(driver::current_version "${target}")"
  state::init "${target}" "canary" "${previous_version}" "${new_version}"

  # Register rollback hook for automatic rollback on failure or interrupt.
  trap::register "rollback_${target}" "strategy::rollback ${target}"

  steps="$(config::get "${target}" "CANARY_STEPS")"
  hold_seconds="$(config::get "${target}" "CANARY_HOLD_SECONDS")"

  # Flag configuration
  flag_enabled="$(config::get "${target}" "FLAG_ENABLED")"
  flag_enable_steps="$(config::get "${target}" "FLAG_ENABLE_AT_STEP")"
  flag_disable_on_rollback="$(config::get "${target}" "FLAG_DISABLE_ON_ROLLBACK")"

  state::phase "${target}" "verifying"
  log::info "target '${target}': verifying new version ${new_version}"
  driver::deploy "${target}"
  driver::health "${target}"

  # Run expand migration before any traffic shifts
  migrate::expand "${target}"

  state::phase "${target}" "canary_step"
  state::set "${target}" "steps" "${steps}"
  state::set "${target}" "current_step_index" "0"

  # Snapshot baseline metrics before the first canary step
  metrics::snapshot "${target}"

  # Initialize flags array in state
  state::set "${target}" "flags" "[]"

  step_index=0
  for weight in ${steps}; do
    log::info "target '${target}': canary step ${step_index}: shifting to weight ${weight}"
    driver::shift_traffic "${target}" "${weight}"
    state::set "${target}" "current_step_index" "${step_index}"
    log::info "target '${target}': canary step ${step_index}: holding for ${hold_seconds}s"
    sleep "${hold_seconds}"
    log::info "target '${target}': canary step ${step_index}: health gate"
    health::gate "${target}"
    log::info "target '${target}': canary step ${step_index}: metrics gate"
    metrics::gate "${target}"

    # Enable flags at this step if configured
    if [[ -n "${flag_enable_steps}" ]]; then
      for flag_enable_at_step in ${flag_enable_steps}; do
        if [[ "${flag_enable_at_step}" -eq "${step_index}" ]]; then
          for flag_name in ${flag_enabled}; do
            local prev_val
            prev_val="$(flags::get "${target}" "${flag_name}" 2>/dev/null || printf 'false')"
            local current_flags new_flags
            current_flags="$(state::get "${target}" "flags" 2>/dev/null || printf '[]')"
            new_flags="$(printf '%s' "${current_flags}" | jq --arg name "${flag_name}" --arg previous "${prev_val}" --arg current "true" '. + [{name: $name, previous: $previous, current: $current}]')"
            state::set "${target}" "flags" "${new_flags}"
            flags::set "${target}" "${flag_name}" "true"
            log::info "target '${target}': enabled flag '${flag_name}' at step ${step_index}"
          done
        fi
      done
    fi

    step_index=$((step_index + 1))
  done

  state::phase "${target}" "observing"
  log::info "target '${target}': observing new version"
  health::observe "${target}"

  state::phase "${target}" "promoted"
  driver::finalize "${target}"
  log::info "target '${target}': canary deploy promoted to version ${new_version}"
  return 0
}

# strategy::rollback <target> — restore previous version.
strategy::rollback() {
  local target="$1" phase reason rollback_ts
  phase="$(state::get "${target}" "phase" 2>/dev/null || printf 'unknown')"
  case "${phase}" in
    promoted)
      log::info "target '${target}': already promoted, rollback not needed"
      return 0
      ;;
    *)
      reason="canary deployment failed during phase '${phase}'"
      ;;
  esac
  log::info "target '${target}': rolling back (reason: ${reason})"
  driver::rollback "${target}"
  state::phase "${target}" "rolled_back"
  state::set "${target}" "rollback_reason" "${reason}"
  rollback_ts="$(date -u +"%Y-%m-%dT%H:%M:%S+00:00")"
  state::set "${target}" "rollback_timestamp" "${rollback_ts}"

  # Restore flags on rollback if configured
  local flag_disable_on_rollback
  flag_disable_on_rollback="$(config::get "${target}" "FLAG_DISABLE_ON_ROLLBACK")"
  if [[ -n "${flag_disable_on_rollback}" ]]; then
    for flag_name in ${flag_disable_on_rollback}; do
      flags::set "${target}" "${flag_name}" "false"
      log::info "target '${target}': disabled flag '${flag_name}' on rollback"
    done
  fi

  log::info "target '${target}': rolled back to previous version"
  return 0
}
