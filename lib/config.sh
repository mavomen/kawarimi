#!/usr/bin/env bash
set -euo pipefail

# lib/config.sh — configuration loader for kawarimi.
# Parses config/kawarimi.conf (INI-style, per-target [TARGET <name>] sections),
# applies env overrides (KAWARIMI_<TARGET_UPPER>_<KEY>), defaults, and required-key
# checks. Secrets are read from env only, never from the config file.

# config::_config_file — print the config file path (KAWARIMI_CONFIG or default).
config::_config_file() {
  printf '%s' "${KAWARIMI_CONFIG:-config/kawarimi.conf}"
}

# config::_section_key <target> <key> — print the env var name for a target key.
config::_section_key() {
  local target="$1" key="$2"
  printf 'KAWARIMI_%s_%s' "${target^^}" "${key^^}"
}

# config::_read_file_section <target> — print all KEY=value lines for a target section.
config::_read_file_section() {
  local target="$1" in_section=0 line key value config_file raw
  config_file="$(config::_config_file)"
  while IFS= read -r raw || [[ -n "${raw}" ]]; do
    line="${raw%%#*}"           # strip comments
    [[ -z "${line}" ]] && continue
    if [[ "${line}" =~ ^\[TARGET[[:space:]]+([^]]+)\][[:space:]]*$ ]]; then
      if [[ "${BASH_REMATCH[1]}" == "${target}" ]]; then
        in_section=1
      else
        in_section=0
      fi
      continue
    fi
    if [[ "${in_section}" == "1" ]]; then
      line="${line// /}"           # strip spaces for key=value parsing
      if [[ "${line}" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
        key="${BASH_REMATCH[1]}"
        value="${BASH_REMATCH[2]}"
        value="${value%\"}"
        value="${value#\"}"
        value="${value%\'}"
        value="${value#\'}"
        printf '%s=%s\n' "${key}" "${value}"
      fi
    fi
  done < "${config_file}" 2>/dev/null || true
}

# config::get <target> <key> — print value for target key (env > file > default).
config::get() {
  local target="$1" key="$2" env_var file_value
  env_var="$(config::_section_key "${target}" "${key}")"
  if [[ -n "${!env_var:-}" ]]; then
    printf '%s\n' "${!env_var}"
    return 0
  fi
  file_value="$(config::_read_file_section "${target}" | awk -F= -v k="${key}" '$1==k {print $2; exit}')"
  if [[ -n "${file_value}" ]]; then
    printf '%s\n' "${file_value}"
    return 0
  fi
  case "${key}" in
    HEALTH_INTERVAL)   printf '5' ;;
    HEALTH_RETRIES)    printf '3' ;;
    HEALTH_TIMEOUT)    printf '5' ;;
    CANARY_STEPS)      printf '5 25 50 100' ;;
    CANARY_HOLD_SECONDS) printf '30' ;;
    DRAIN_SECONDS)     printf '60' ;;
    OBSERVE_SECONDS)   printf '120' ;;
    FLAG_PROVIDER)     printf 'file' ;;
    *)                 printf '' ;;
  esac
}

# config::list_targets — print target names from [TARGET <name>] sections.
config::list_targets() {
  local line raw config_file
  config_file="$(config::_config_file)"
  while IFS= read -r raw || [[ -n "${raw}" ]]; do
    line="${raw%%#*}"
    [[ -z "${line}" ]] && continue
    if [[ "${line}" =~ ^\[TARGET[[:space:]]+([^]]+)\][[:space:]]*$ ]]; then
      printf '%s\n' "${BASH_REMATCH[1]}"
    fi
  done < "${config_file}" 2>/dev/null || true
}

# config::_required_keys — print required key names, one per line.
config::_required_keys() {
  printf 'DRIVER\n'
}

# config::validate — exit 0 if config is valid, exit 2 otherwise.
config::validate() {
  local target key missing=0 bad_driver=0 val driver required_keys list_targets
  required_keys="$(config::_required_keys)"
  list_targets="$(config::list_targets)"
  if [[ -z "${list_targets}" ]]; then
    log::error "no targets defined in config"
    return 2
  fi
  while IFS= read -r target || [[ -n "${target}" ]]; do
    [[ -z "${target}" ]] && continue
    while IFS= read -r key || [[ -n "${key}" ]]; do
      [[ -z "${key}" ]] && continue
      val="$(config::get "${target}" "${key}")"
      if [[ -z "${val}" ]]; then
        log::error "target '${target}': required key '${key}' is missing"
        missing=1
      fi
    done <<< "${required_keys}"
    driver="$(config::get "${target}" "DRIVER")"
    case "${driver}" in
      k8s|swarm|plain) ;;
      *)
        if [[ -n "${driver}" ]]; then
          log::error "target '${target}': invalid driver '${driver}' (must be k8s, swarm, or plain)"
          bad_driver=1
        fi
        ;;
    esac
  done <<< "${list_targets}"
  if [[ "${missing}" == "1" || "${bad_driver}" == "1" ]]; then
    return 2
  fi
  return 0
}
