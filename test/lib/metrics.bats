#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/log.sh'
load '../../lib/metrics.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export METRICS_URL="http://localhost:9090"
  export METRICS_TIMEOUT="5"
  load_helpers
}

@test "metrics::query returns value from Prometheus response" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[{"value":[1234567890,"42.5"]}]}}'

  result="$(metrics::query 'up{job="test"}')"
  [ "${result}" = "42.5" ]
}

@test "metrics::query returns 0 when no data" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[]}}'

  result="$(metrics::query 'up{job="test"}')"
  [ "${result}" = "0" ]
}

@test "metrics::query exits 2 when METRICS_URL not set" {
  unset METRICS_URL
  run metrics::query 'up'
  [ "${status}" -eq 2 ]
}

@test "metrics::query exits 2 on non-200 HTTP" {
  export MOCK_CURL_CODE=500
  run metrics::query 'up'
  [ "${status}" -eq 2 ]
}

@test "metrics::error_rate returns value" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[{"value":[1234567890,"3.5"]}]}}'

  result="$(metrics::error_rate "web")"
  [ "${result}" = "3.5" ]
}

@test "metrics::p95_latency returns value" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[{"value":[1234567890,"0.150"]}]}}'

  result="$(metrics::p95_latency "web")"
  [ "${result}" = "0.150" ]
}

@test "metrics::error_rate returns 0 on error" {
  export MOCK_CURL_CODE=500
  result="$(metrics::error_rate "web")"
  [ "${result}" = "0" ]
}

@test "metrics::p95_latency returns 0 on error" {
  export MOCK_CURL_CODE=500
  result="$(metrics::p95_latency "web")"
  [ "${result}" = "0" ]
}
