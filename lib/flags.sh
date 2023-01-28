#!/usr/bin/env bash
set -euo pipefail

# lib/flags.sh — pluggable feature flag provider for kawarimi.
# Supports file and REST providers for reading/writing feature flags.
# Depends on lib/log.sh (diagnostics).
# Config keys:
#   FLAG_PROVIDER     file or rest (default: file)
#   FLAG_FILE_PATH    path to JSON flag file (for file provider)
#   FLAG_REST_URL     REST API base URL (for rest provider)
#   FLAG_REST_TOKEN   optional bearer token (for rest provider)

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "${LIB_DIR}/log.sh"

# flags::_provider — print the configured flag provider name.
flags::_provider() {
  printf '%s' "${FLAG_PROVIDER:-file}"
}

# flags::_file_path — print the flag file path.
flags::_file_path() {
  printf '%s' "${FLAG_FILE_PATH:-}"
}

# flags::_rest_url — print the REST API base URL.
flags::_rest_url() {
  printf '%s' "${FLAG_REST_URL:-}"
}

# flags::_rest_token — print the optional bearer token.
flags::_rest_token() {
  printf '%s' "${FLAG_REST_TOKEN:-}"
}

# flags::_target_dir <target> — print the flag directory for a target.
flags::_target_dir() {
  local target="$1" dir
  dir="${FLAG_FILE_PATH:-}"
  if [[ -z "${dir}" ]]; then
    dir="${TMPDIR:-/tmp}/kawarimi-flags"
  fi
  printf '%s/%s' "${dir}" "${target}"
}

# flags::_flag_file <target> <name> — print the flag file path for a target/name.
flags::_flag_file() {
  local target="$1" name="$2" dir file
  dir="$(flags::_target_dir "${target}")"
  file="${dir}/${name}.json"
  printf '%s' "${file}"
}

# flags::_json_get <json> <key> — extract a value from JSON by key.
flags::_json_get() {
  local json="$1" key="$2" value
  set +e
  value="$(printf '%s' "${json}" | jq -r --arg key "${key}" '.[$key] // empty' 2>/dev/null)"
  set -e
  printf '%s' "${value}"
}

# flags::_file_get <target> <name> — read a flag from the JSON flag file.
#   Exit 0 if found, 1 if not found.
flags::_file_get() {
  local target="$1" name="$2" file content value
  file="$(flags::_flag_file "${target}" "${name}")"
  if [[ ! -f "${file}" ]]; then
    return 1
  fi
  set +e
  content="$(cat "${file}")"
  value="$(flags::_json_get "${content}" "${name}")"
  set -e
  if [[ -z "${value}" ]]; then
    return 1
  fi
  printf '%s' "${value}"
  return 0
}

# flags::_file_set <target> <name> <value> — write a flag to the JSON flag file.
flags::_file_set() {
  local target="$1" name="$2" value="$3" file dir json
  file="$(flags::_flag_file "${target}" "${name}")"
  dir="$(dirname "${file}")"
  mkdir -p "${dir}"
  if [[ -f "${file}" ]]; then
    json="$(cat "${file}")"
  else
    json="{}"
  fi
  json="$(printf '%s' "${json}" | jq --arg key "${name}" --arg val "${value}" '. + {($key): $val}')"
  printf '%s' "${json}" > "${file}"
}

# flags::_rest_get <target> <name> — read a flag via REST API.
#   Exit 0 if found, 1 if not found, 2 on error.
flags::_rest_get() {
  local target="$1" name="$2" url token code body tmp value
  url="$(flags::_rest_url)"
  if [[ -z "${url}" ]]; then
    log::error "flags: FLAG_REST_URL not configured"
    return 2
  fi
  token="$(flags::_rest_token)"
  tmp="$(mktemp)" || return 2
  code="$(curl -sS -o "${tmp}" --connect-timeout 5 --max-time 5 \
    -w '%{http_code}' -H "Authorization: Bearer ${token}" \
    "${url}/flags/${target}/${name}" 2>/dev/null)" || return 2
  if [[ "${code}" != "200" ]]; then
    rm -f "${tmp}"
    return 1
  fi
  body="$(cat "${tmp}")"
  rm -f "${tmp}"
  value="$(printf '%s' "${body}" | jq -r '.value // empty' 2>/dev/null)" || return 1
  if [[ -z "${value}" ]]; then
    return 1
  fi
  printf '%s' "${value}"
  return 0
}

# flags::_rest_set <target> <name> <value> — write a flag via REST API.
#   Exit 0 on success, 2 on error.
flags::_rest_set() {
  local target="$1" name="$2" value="$3" url token code
  url="$(flags::_rest_url)"
  if [[ -z "${url}" ]]; then
    log::error "flags: FLAG_REST_URL not configured"
    return 2
  fi
  token="$(flags::_rest_token)"
  code="$(curl -sS -o /dev/null --connect-timeout 5 --max-time 5 \
    -w '%{http_code}' -X POST -H "Authorization: Bearer ${token}" \
    -H "Content-Type: application/json" \
    -d "{\"value\":\"${value}\"}" \
    "${url}/flags/${target}/${name}" 2>/dev/null)" || return 2
  if [[ "${code}" != "200" && "${code}" != "201" ]]; then
    return 2
  fi
  return 0
}

# flags::get <target> <name> — read a flag value via the configured provider.
#   Exit 0 if found, 1 if not found, 2 on error.
flags::get() {
  local target="$1" name="$2" provider
  provider="$(flags::_provider)"
  case "${provider}" in
    file)
      flags::_file_get "${target}" "${name}"
      ;;
    rest)
      flags::_rest_get "${target}" "${name}"
      ;;
    *)
      log::error "flags: unknown provider '${provider}'"
      return 2
      ;;
  esac
}

# flags::set <target> <name> <value> — write a flag value via the configured provider.
#   Exit 0 on success, 1 if not found, 2 on error.
flags::set() {
  local target="$1" name="$2" value="$3" provider
  provider="$(flags::_provider)"
  case "${provider}" in
    file)
      flags::_file_set "${target}" "${name}" "${value}"
      ;;
    rest)
      flags::_rest_set "${target}" "${name}" "${value}"
      ;;
    *)
      log::error "flags: unknown provider '${provider}'"
      return 2
      ;;
  esac
}
