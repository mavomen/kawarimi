#!/usr/bin/env bash
set -euo pipefail

# lib/migrate.sh — expand/contract migration runner for kawarimi.
# Enforces expand/contract ordering: expand runs before traffic shifts,
# contract runs only after full promotion via a separate explicit command.
# Depends on lib/log.sh (diagnostics), lib/state.sh (state::get/set).
# Config keys:
#   MIGRATE_EXPAND_CMD   command to run before traffic shifts
#   MIGRATE_CONTRACT_CMD command to run after promotion
#   MIGRATE_PRE_HOOK_CMD optional command to run before expand

# migrate::_expand_cmd <target> — print the expand migration command.
migrate::_expand_cmd() {
  local target="$1" cmd
  cmd="$(config::get "${target}" "MIGRATE_EXPAND_CMD")"
  printf '%s' "${cmd}"
}

# migrate::_contract_cmd <target> — print the contract migration command.
migrate::_contract_cmd() {
  local target="$1" cmd
  cmd="$(config::get "${target}" "MIGRATE_CONTRACT_CMD")"
  printf '%s' "${cmd}"
}

# migrate::_pre_hook_cmd <target> — print the optional pre-migration hook command.
migrate::_pre_hook_cmd() {
  local target="$1" cmd
  cmd="$(config::get "${target}" "MIGRATE_PRE_HOOK_CMD")"
  printf '%s' "${cmd}"
}

# migrate::expand <target> — run the expand migration before traffic shifts.
#   Runs pre-hook (if configured), then expand command. On failure, aborts
#   before any traffic change and returns non-zero.
migrate::expand() {
  local target="$1" cmd pre_hook
  pre_hook="$(migrate::_pre_hook_cmd "${target}")"
  if [[ -n "${pre_hook}" ]]; then
    log::info "target '${target}': running pre-migration hook"
    eval "${pre_hook}"
  fi
  cmd="$(migrate::_expand_cmd "${target}")"
  if [[ -z "${cmd}" ]]; then
    log::info "target '${target}': no expand migration configured, skipping"
    return 0
  fi
  log::info "target '${target}': running expand migration"
  eval "${cmd}"
  log::info "target '${target}': expand migration complete"
  return 0
}

# migrate::contract <target> — run the contract migration after promotion.
#   Library function; cli::cmd_migrate gates on phase before calling.
migrate::contract() {
  local target="$1" cmd
  cmd="$(migrate::_contract_cmd "${target}")"
  if [[ -z "${cmd}" ]]; then
    log::info "target '${target}': no contract migration configured, skipping"
    return 0
  fi
  log::info "target '${target}': running contract migration"
  eval "${cmd}"
  log::info "target '${target}': contract migration complete"
  return 0
}

# migrate::run <target> <phase> — dispatcher for expand|contract.
migrate::run() {
  local target="$1" phase="$2"
  case "${phase}" in
    expand)
      migrate::expand "${target}"
      ;;
    contract)
      migrate::contract "${target}"
      ;;
    *)
      log::error "migrate: unknown phase '${phase}' (must be expand or contract)"
      return 2
      ;;
  esac
}
