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

# health::_gate_consecutive <target> — print required consecutive passes.
health::_gate_consecutive() {
  local target="$1" consecutive
  consecutive="$(config::get "${target}" "HEALTH_GATE_CONSECUTIVE")"
  printf '%s' "${consecutive:-3}"
}

# health::_gate_deadline <target> — print gate deadline in seconds.
health::_gate_deadline() {
  local target="$1" deadline
  deadline="$(config::get "${target}" "HEALTH_GATE_DEADLINE")"
  printf '%s' "${deadline:-60}"
}

# health::gate <target> — require N consecutive healthy checks within deadline.
#   Resets counter on each failure. Exit codes:
#   0 = consecutive threshold met, 1 = unhealthy during gate,
#   2 = error/misconfigured, 3 = deadline exceeded.
health::gate() {
  local target="$1" consecutive deadline start now consecutive_count interval
  local check_rc

  consecutive="$(health::_gate_consecutive "${target}")"
  deadline="$(health::_gate_deadline "${target}")"
  start="$(date +%s)"
  consecutive_count=0

  while true; do
    now="$(date +%s)"
    if [[ $((now - start)) -ge "${deadline}" ]]; then
      log::warn "target '${target}': gate deadline exceeded after ${deadline}s"
      return 3
    fi

    health::check "${target}"
    check_rc=$?
    case "${check_rc}" in
      0)
        consecutive_count=$((consecutive_count + 1))
        log::debug "target '${target}': gate consecutive=${consecutive_count}/${consecutive}"
        if [[ "${consecutive_count}" -ge "${consecutive}" ]]; then
          log::info "target '${target}': gate passed (${consecutive} consecutive healthy)"
          return 0
        fi
        ;;
      1)
        consecutive_count=0
        log::warn "target '${target}': gate consecutive counter reset (unhealthy)"
        return 1
        ;;
      2|3)
        log::error "target '${target}': gate error (rc=${check_rc})"
        return "${check_rc}"
        ;;
      *)
        log::error "target '${target}': gate unexpected rc=${check_rc}"
        return 2
        ;;
    esac

    interval="$(health::_interval "${target}")"
    sleep "${interval}"
  done
}

# health::_observe_duration <target> — print observation duration in seconds.
health::_observe_duration() {
  local target="$1" duration
  duration="$(config::get "${target}" "HEALTH_OBSERVE_DURATION")"
  printf '%s' "${duration:-120}"
}

# health::_observe_interval <target> — print observation interval in seconds.
health::_observe_interval() {
  local target="$1" interval
  interval="$(config::get "${target}" "HEALTH_OBSERVE_INTERVAL")"
  interval="${interval:-$(health::_interval "${target}")}"
  printf '%s' "${interval}"
}

# health::observe <target> — continuous health checks for an observation period.
#   Early exit on first failure. Exit codes:
#   0 = all healthy, 1 = any unhealthy, 2 = error/misconfigured, 3 = deadline exceeded.
health::observe() {
  local target="$1" duration interval start now check_rc

  duration="$(health::_observe_duration "${target}")"
  interval="$(health::_observe_interval "${target}")"
  start="$(date +%s)"

  while true; do
    now="$(date +%s)"
    if [[ $((now - start)) -ge "${duration}" ]]; then
      log::info "target '${target}': observation period complete (${duration}s)"
      return 0
    fi

    health::check "${target}"
    check_rc=$?
    case "${check_rc}" in
      0)
        log::debug "target '${target}': observation check healthy"
        ;;
      1)
        log::warn "target '${target}': observation unhealthy"
        return 1
        ;;
      2|3)
        log::error "target '${target}': observation error (rc=${check_rc})"
        return "${check_rc}"
        ;;
      *)
        log::error "target '${target}': observation unexpected rc=${check_rc}"
        return 2
        ;;
    esac

    sleep "${interval}"
  done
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
