#!/usr/bin/env bash
set -euo pipefail

# lib/health.sh — health checking for kawarimi deployments.
# Uses curl with timeout, expected status, optional body match, and retries.
# Exit codes: 0 = healthy, 1 = unhealthy, 2 = error/misconfigured.

# health::_health_url <target> — print the health check URL for a target.
#   Requires HEALTH_URL to be set in config or env. Returns non-zero if absent.
health::_health_url() {
  local target="$1" url
  url="$(config::get "${target}" "HEALTH_URL")"
  if [[ -n "${url}" ]]; then
    printf '%s' "${url}"
    return 0
  fi
  return 1
}

# health::_expected_status <target> — print the expected HTTP status code.
health::_expected_status() {
  local target="$1" status
  status="$(config::get "${target}" "HEALTH_EXPECTED_STATUS")"
  printf '%s' "${status:-200}"
}

# health::_expected_body <target> — print the expected body substring (may be empty).
health::_expected_body() {
  local target="$1" body
  body="$(config::get "${target}" "HEALTH_EXPECTED_BODY" || true)"
  printf '%s' "${body}"
}

# health::_timeout <target> — print the curl timeout in seconds.
health::_timeout() {
  local target="$1" timeout
  timeout="$(config::get "${target}" "HEALTH_TIMEOUT")"
  printf '%s' "${timeout:-5}"
}

# health::_retries <target> — print the number of retry attempts.
health::_retries() {
  local target="$1" retries
  retries="$(config::get "${target}" "HEALTH_RETRIES")"
  printf '%s' "${retries:-3}"
}

# health::_interval <target> — print the interval between retries in seconds.
health::_interval() {
  local target="$1" interval
  interval="$(config::get "${target}" "HEALTH_INTERVAL")"
  printf '%s' "${interval:-5}"
}

# health::check <target> — perform one health check with retries.
#   Exit codes: 0 = healthy, 1 = unhealthy, 2 = error/misconfigured.
health::check() {
  local target="$1" url expected_status expected_body timeout retries
  local body_file attempt http_code interval rc=1

  url="$(health::_health_url "${target}")"
  if [[ -z "${url}" ]]; then
    log::error "target '${target}': no health URL configured"
    return 2
  fi

  expected_status="$(health::_expected_status "${target}")"
  expected_body="$(health::_expected_body "${target}")"
  timeout="$(health::_timeout "${target}")"
  retries="$(health::_retries "${target}")"

  body_file="$(mktemp)" || return 2

  for attempt in $(seq 1 "${retries}"); do
    if http_code="$(curl -sS -o "${body_file}" --connect-timeout "${timeout}" \
        --max-time "${timeout}" -w '%{http_code}' "${url}" 2>/dev/null)"; then
      if [[ "${http_code}" == "${expected_status}" ]]; then
        if [[ -n "${expected_body}" ]]; then
          if grep -qF "${expected_body}" "${body_file}"; then
            log::debug "target '${target}': healthy (HTTP ${http_code}, body match)"
            rc=0
            break
          fi
          log::debug "target '${target}': HTTP ${http_code} but body mismatch"
        else
          log::debug "target '${target}': healthy (HTTP ${http_code})"
          rc=0
          break
        fi
      else
        log::debug "target '${target}': HTTP ${http_code}, expected ${expected_status}"
      fi
    else
      log::debug "target '${target}': curl attempt ${attempt}/${retries} failed"
    fi
    if [[ "${attempt}" -lt "${retries}" ]]; then
      interval="$(health::_interval "${target}")"
      sleep "${interval}"
    fi
  done

  rm -f "${body_file}"
  if [[ "${rc}" -eq 0 ]]; then
    return 0
  fi
  log::warn "target '${target}': unhealthy after ${retries} attempt(s)"
  return 1
}
