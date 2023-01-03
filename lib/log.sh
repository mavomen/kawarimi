#!/usr/bin/env bash
set -euo pipefail

# lib/log.sh — structured, leveled logging for kawarimi.
# All diagnostic output goes to stderr. Optional per-deployment log file
# and JSON mode via environment variables.

# log::level_value <name> — print numeric value for a log level name.
#   debug=0, info=1, warn=2, error=3
log::level_value() {
  local name="$1"
  case "${name}" in
    debug) printf '0' ;;
    info)  printf '1' ;;
    warn)  printf '2' ;;
    error) printf '3' ;;
    *)     printf '1' ;;
  esac
}

# log::current_level — numeric value of the configured log level.
log::current_level() {
  local level
  level="${KAWARIMI_LOG_LEVEL:-info}"
  log::level_value "${level}"
}

# log::timestamp — ISO 8601 timestamp in UTC.
log::timestamp() {
  date -u +"%Y-%m-%dT%H:%M:%S+00:00"
}

# log::format <level_name> <message> — plain text log line.
log::format() {
  local level="$1" msg="$2"
  local ts
  ts="$(log::timestamp)"
  printf '%s [%s] %s\n' "${ts}" "${level}" "${msg}"
}

# log::format_json <level_name> <message> — single-line JSON log object.
log::format_json() {
  local level="$1" msg="$2"
  local ts json_msg
  ts="$(log::timestamp)"
  json_msg="$(printf '%s' "${msg}" | jq -Rs .)"
  printf '{"level":"%s","ts":"%s","msg":%s}\n' "${level}" "${ts}" "${json_msg}"
}

# log::write <level_name> <message> — emit a log line if level permits.
log::write() {
  local level="$1" msg="$2"
  local lvl cur
  lvl="$(log::level_value "${level}")"
  cur="$(log::current_level)"
  if [[ "${lvl}" -lt "${cur}" ]]; then
    return 0
  fi
  local line
  if [[ "${KAWARIMI_LOG_JSON:-0}" == "1" ]]; then
    line="$(log::format_json "${level}" "${msg}")"
  else
    line="$(log::format "${level}" "${msg}")"
  fi
  printf '%s\n' "${line}" >&2
  if [[ -n "${KAWARIMI_LOG_FILE:-}" ]]; then
    printf '%s\n' "${line}" >> "${KAWARIMI_LOG_FILE}"
  fi
}

# log::debug <message>
log::debug() { log::write "debug" "$1"; }

# log::info <message>
log::info() { log::write "info" "$1"; }

# log::warn <message>
log::warn() { log::write "warn" "$1"; }

# log::error <message>
log::error() { log::write "error" "$1"; }

# log::raw <message> — write a raw line to stderr, bypassing level filtering.
log::raw() { printf '%s\n' "$1" >&2; }
