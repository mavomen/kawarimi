#!/usr/bin/env bash
set -euo pipefail

# lib/metrics.sh — Prometheus metrics client for kawarimi.
# Queries Prometheus instant query API via curl + jq.
# Depends on lib/log.sh (diagnostics).
# Config keys:
#   METRICS_URL     Prometheus base URL (e.g. http://prometheus:9090)
#   METRICS_TIMEOUT curl timeout in seconds (default: 5)
#   MAX_ERROR_RATE  maximum allowed error rate percentage (default: 5)
#   MAX_P95_MS      maximum allowed p95 latency in milliseconds (default: 500)
#   MAX_REGRESSION_PCT maximum allowed regression percentage (default: 10)
# Depends on lib/log.sh, lib/state.sh.

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "${LIB_DIR}/log.sh"
# shellcheck disable=SC1091
source "${LIB_DIR}/state.sh"

# metrics::_base_url — print the Prometheus base URL.
metrics::_base_url() {
  printf '%s' "${METRICS_URL:-}"
}

# metrics::_timeout — print the curl timeout in seconds.
metrics::_timeout() {
  printf '%s' "${METRICS_TIMEOUT:-5}"
}

# metrics::_max_error_rate — print the maximum allowed error rate percentage.
metrics::_max_error_rate() {
  printf '%s' "${MAX_ERROR_RATE:-5}"
}

# metrics::_max_p95_ms — print the maximum allowed p95 latency in milliseconds.
metrics::_max_p95_ms() {
  printf '%s' "${MAX_P95_MS:-500}"
}

# metrics::_max_regression_pct — print the maximum allowed regression percentage.
metrics::_max_regression_pct() {
  printf '%s' "${MAX_REGRESSION_PCT:-10}"
}

# metrics::_gt <a> <b> — return 0 if a > b (floating point comparison), 1 otherwise.
metrics::_gt() {
  awk -v a="$1" -v b="$2" 'BEGIN { exit (a > b) ? 0 : 1 }'
}

# metrics::query <promql> — execute a Prometheus instant query and print the result value.
#   Returns the value field of the first result vector entry, or "0" if no data.
#   Exit 0 on success, 2 on error.
metrics::query() {
  local promql="$1" url timeout code body tmp result
  url="$(metrics::_base_url)"
  if [[ -z "${url}" ]]; then
    log::error "metrics: METRICS_URL not configured"
    return 2
  fi
  timeout="$(metrics::_timeout)"
  tmp="$(mktemp)" || return 2
  code="$(curl -sS -o "${tmp}" --connect-timeout "${timeout}" --max-time "${timeout}" \
    -w '%{http_code}' --get "${url}/api/v1/query" --data-urlencode "query=${promql}" 2>/dev/null)" || return 2
  if [[ "${code}" != "200" ]]; then
    rm -f "${tmp}"
    log::error "metrics: Prometheus query returned HTTP ${code}"
    return 2
  fi
  body="$(cat "${tmp}")"
  rm -f "${tmp}"
  result="$(printf '%s' "${body}" | jq -r '.data.result[0].value[1] // "0"' 2>/dev/null)" || result="0"
  printf '%s' "${result}"
  return 0
}

# metrics::error_rate <target> — query the error rate for a target as a percentage.
#   Queries: 100 - (sum(rate(http_requests_total{code=~"2..",target="<target>"}[1m]))
#             / sum(rate(http_requests_total{target="<target>"}[1m]))) * 100
#   Returns "0" if no data or on error.
metrics::error_rate() {
  local target="$1" promql result
  promql="100 - (sum(rate(http_requests_total{code=~\\\"2..\\\",target=\\\"${target}\\\"}[1m])) / sum(rate(http_requests_total{target=\\\"${target}\\\"}[1m]))) * 100"
  set +e
  result="$(metrics::query "${promql}" 2>/dev/null)"
  local query_rc="$?"
  set -e
  if [[ "${query_rc}" -ne 0 ]]; then
    result="0"
  fi
  printf '%s' "${result}"
  return 0
}

# metrics::p95_latency <target> — query the p95 latency for a target in milliseconds.
#   Queries: histogram_quantile(0.95, sum(rate(http_request_duration_seconds_bucket{target="<target>"}[1m])) by (le))
#   Returns "0" if no data or on error.
metrics::p95_latency() {
  local target="$1" promql result
  promql="histogram_quantile(0.95, sum(rate(http_request_duration_seconds_bucket{target=\\\"${target}\\\"}[1m])) by (le)) * 1000"
  set +e
  result="$(metrics::query "${promql}" 2>/dev/null)"
  local query_rc="$?"
  set -e
  if [[ "${query_rc}" -ne 0 ]]; then
    result="0"
  fi
  printf '%s' "${result}"
  return 0
}

# metrics::snapshot <target> — snapshot current error rate and p95 latency to state.
metrics::snapshot() {
  local target="$1" error_rate p95
  error_rate="$(metrics::error_rate "${target}")"
  p95="$(metrics::p95_latency "${target}")"
  state::set "${target}" "metrics.old_error_rate" "${error_rate}"
  state::set "${target}" "metrics.old_p95" "${p95}"
  log::info "target '${target}': metrics snapshot error_rate=${error_rate} p95=${p95}"
  return 0
}

# metrics::gate <target> — check error rate, p95 latency, and regression against thresholds.
#   Exit 0 if all gates pass, 1 if any gate fails, 2 if METRICS_URL not configured.
metrics::gate() {
  local target="$1" error_rate p95 max_error_rate max_p95 max_regression
  local old_error_rate old_p95 regression_pct

  set +e
  local base_url
  base_url="$(metrics::_base_url)"
  set -e
  if [[ -z "${base_url}" ]]; then
    log::info "target '${target}': metrics gate skipped (METRICS_URL not configured)"
    return 0
  fi

  max_error_rate="$(metrics::_max_error_rate)"
  max_p95="$(metrics::_max_p95_ms)"
  max_regression="$(metrics::_max_regression_pct)"

  error_rate="$(metrics::error_rate "${target}")"
  set +e
  metrics::_gt "${error_rate}" "${max_error_rate}"
  local error_gt="$?"
  set -e
  if [[ "${error_gt}" -eq 0 ]]; then
    log::error "target '${target}': error rate ${error_rate}% exceeds max ${max_error_rate}%"
    return 1
  fi

  p95="$(metrics::p95_latency "${target}")"
  set +e
  metrics::_gt "${p95}" "${max_p95}"
  local p95_gt="$?"
  set -e
  if [[ "${p95_gt}" -eq 0 ]]; then
    log::error "target '${target}': p95 latency ${p95}ms exceeds max ${max_p95}ms"
    return 1
  fi

  old_error_rate="$(state::get "${target}" "metrics.old_error_rate" 2>/dev/null || printf '0')"
  old_p95="$(state::get "${target}" "metrics.old_p95" 2>/dev/null || printf '0')"

  if [[ -n "${old_error_rate}" && "${old_error_rate}" != "0" ]]; then
    regression_pct="$(awk -v a="${error_rate}" -v b="${old_error_rate}" 'BEGIN { printf "%.2f", (a - b) / b * 100 }')"
    set +e
    metrics::_gt "${regression_pct}" "${max_regression}"
    local err_gt="$?"
    set -e
    if [[ "${err_gt}" -eq 0 ]]; then
      log::error "target '${target}': error rate regression ${regression_pct}% exceeds max ${max_regression}%"
      return 1
    fi
  fi

  if [[ -n "${old_p95}" && "${old_p95}" != "0" ]]; then
    regression_pct="$(awk -v a="${p95}" -v b="${old_p95}" 'BEGIN { printf "%.2f", (a - b) / b * 100 }')"
    set +e
    metrics::_gt "${regression_pct}" "${max_regression}"
    local p95_gt2="$?"
    set -e
    if [[ "${p95_gt2}" -eq 0 ]]; then
      log::error "target '${target}': p95 latency regression ${regression_pct}% exceeds max ${max_regression}%"
      return 1
    fi
  fi

  log::info "target '${target}': metrics gate passed (error_rate=${error_rate}% p95=${p95}ms)"
  return 0
}
