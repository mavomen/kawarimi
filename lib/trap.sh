#!/usr/bin/env bash
set -euo pipefail

# lib/trap.sh — central signal and cleanup trap framework for kawarimi.
# Installs EXIT/INT/TERM traps that run registered rollback/cleanup hooks
# in registration order (PRD FR-8). Hooks are idempotent and keyed by name.

# Exit code constants (mirror of bin/kawarimi; defined here so trap handlers
# can reference them regardless of source order).
# shellcheck disable=SC2034
readonly TRAP_EXIT_OK=0
# shellcheck disable=SC2034
readonly TRAP_EXIT_FAILED=1
# shellcheck disable=SC2034
readonly TRAP_EXIT_ROLLBACK_FAILED=4

# Global hook state — parallel indexed arrays instead of associative arrays
# to avoid declare -g scoping issues when sourced via bats' load wrapper.
declare -g -a TRAP_HOOK_NAMES=()
declare -g -a TRAP_HOOK_CMDS=()
declare -g TRAP_HOOK_FAILED=0
declare -g TRAP_TRAP_INSTALLED=0
declare -g TRAP_RUNNING=0

# trap::_ensure_state — initialize hook state on first use.
trap::_ensure_state() {
  if [[ -z "${TRAP_HOOK_NAMES+x}" ]]; then
    TRAP_HOOK_NAMES=()
    TRAP_HOOK_CMDS=()
    TRAP_HOOK_FAILED=0
    TRAP_RUNNING=0
  fi
}

# trap::register <hook_name> <command>
#   Register a cleanup/rollback hook by name. Re-registering the same name
#   replaces the previous command (idempotent by name).
trap::register() {
  trap::_ensure_state
  local name="$1" command="$2"
  local i found=0
  for i in "${!TRAP_HOOK_NAMES[@]}"; do
    if [[ "${TRAP_HOOK_NAMES[i]}" == "${name}" ]]; then
      found=1
      break
    fi
  done
  if [[ "${found}" == "0" ]]; then
    TRAP_HOOK_NAMES+=("${name}")
    TRAP_HOOK_CMDS+=("${command}")
  else
    TRAP_HOOK_CMDS[i]="${command}"
  fi
}

# trap::list — print registered hook names, one per line.
trap::list() {
  trap::_ensure_state
  local name
  for name in "${TRAP_HOOK_NAMES[@]}"; do
    printf '%s\n' "${name}"
  done
}

# trap::_run_hook <command> — execute a single hook command, capturing failure.
trap::_run_hook() {
  local command="$1" rc=0
  # Run in a subshell so exit in a hook doesn't kill the main shell.
  (
    # Disable traps during hook execution to prevent recursion.
    trap - EXIT INT TERM 2>/dev/null || true
    eval "${command}"
  )
  rc=$?
  # Re-install the central trap.
  trap '_kawarimi_exit_trap' EXIT
  trap '_kawarimi_signal_trap INT' INT
  trap '_kawarimi_signal_trap TERM' TERM
  if [[ "${rc}" != "0" ]]; then
    TRAP_HOOK_FAILED=1
    log::error "trap hook failed (rc=${rc}): ${command}"
  fi
  return "${rc}"
}

# trap::run — run all registered hooks in registration order.
#   Continues running remaining hooks after a failure. Returns non-zero if
#   any hook failed.
trap::run() {
  trap::_ensure_state
  local name command rc=0 hook_rc i
  TRAP_HOOK_FAILED=0
  TRAP_RUNNING=1
  for i in "${!TRAP_HOOK_NAMES[@]}"; do
    name="${TRAP_HOOK_NAMES[i]}"
    command="${TRAP_HOOK_CMDS[i]}"
    set +e
    trap::_run_hook "${command}"
    hook_rc=$?
    set -e
    if [[ "${hook_rc}" -ne 0 ]]; then
      rc=1
    fi
  done
  TRAP_RUNNING=0
  return "${rc}"
}

# trap::install — install the central trap for EXIT, INT, TERM.
trap::install() {
  if [[ "${TRAP_TRAP_INSTALLED}" == "1" ]]; then
    return 0
  fi

  trap '_kawarimi_exit_trap' EXIT
  trap '_kawarimi_signal_trap INT' INT
  trap '_kawarimi_signal_trap TERM' TERM
  TRAP_TRAP_INSTALLED=1
}

# _kawarimi_exit_trap — EXIT trap handler. Runs hooks, exits with original
# code or TRAP_EXIT_ROLLBACK_FAILED if any hook failed.
_kawarimi_exit_trap() {
  local exit_code=$?
  # Prevent recursion if a hook triggers exit.
  if [[ "${TRAP_RUNNING}" == "1" ]]; then
    return
  fi
  # shellcheck disable=SC2310
  trap::run || true
  if [[ "${TRAP_HOOK_FAILED}" == "1" ]]; then
    exit "${TRAP_EXIT_ROLLBACK_FAILED}"
  fi
  exit "${exit_code}"
}

# _kawarimi_signal_trap <signal> — INT/TERM trap handler. Runs hooks, exits 1.
_kawarimi_signal_trap() {
  # shellcheck disable=SC2034
  local signal="$1"
  # Prevent recursion if a hook triggers exit.
  if [[ "${TRAP_RUNNING}" == "1" ]]; then
    return
  fi
  # shellcheck disable=SC2310
  trap::run || true
  exit "${TRAP_EXIT_FAILED}"
}

# trap::uninstall — remove the central trap (primarily for testing).
trap::uninstall() {
  trap - EXIT 2>/dev/null || true
  trap - INT 2>/dev/null || true
  trap - TERM 2>/dev/null || true
  TRAP_TRAP_INSTALLED=0
  TRAP_HOOK_NAMES=()
  TRAP_HOOK_CMDS=()
  TRAP_HOOK_FAILED=0
  TRAP_RUNNING=0
}
