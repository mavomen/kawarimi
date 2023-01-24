#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/log.sh'
load '../../lib/state.sh'
load '../../lib/metrics.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export METRICS_URL="http://localhost:9090"
  export METRICS_TIMEOUT="5"
  export MAX_ERROR_RATE="5"
  export MAX_P95_MS="500"
  export MAX_REGRESSION_PCT="10"
  export KAWARIMI_STATE_DIR="${BATS_TEST_TMPDIR}/state"
  mkdir -p "${KAWARIMI_STATE_DIR}"
  load_helpers
}

@test "metrics::gate skips when METRICS_URL not set" {
  unset METRICS_URL
  run metrics::gate "web"
  [ "${status}" -eq 0 ]
}

@test "metrics::gate passes when error_rate and p95 are below thresholds" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[{"value":[1234567890,"2.5"]}]}}'
  state::init web canary 1.0.0 2.0.0
  state::set web metrics.old_error_rate "2.5"
  state::set web metrics.old_p95 "200"

  run metrics::gate "web"
  [ "${status}" -eq 0 ]
}

@test "metrics::gate fails when error_rate exceeds max" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[{"value":[1234567890,"8.0"]}]}}'

  run metrics::gate "web"
  [ "${status}" -eq 1 ]
}

@test "metrics::gate fails when p95 exceeds max" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[{"value":[1234567890,"800.0"]}]}}'

  run metrics::gate "web"
  [ "${status}" -eq 1 ]
}

@test "metrics::gate fails when error rate regression exceeds max" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[{"value":[1234567890,"4.0"]}]}}'
  state::init web canary 1.0.0 2.0.0
  state::set web metrics.old_error_rate "1.0"

  run metrics::gate "web"
  [ "${status}" -eq 1 ]
}

@test "metrics::gate fails when p95 regression exceeds max" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[{"value":[1234567890,"700.0"]}]}}'
  state::init web canary 1.0.0 2.0.0
  state::set web metrics.old_p95 "100"

  run metrics::gate "web"
  [ "${status}" -eq 1 ]
}

@test "metrics::snapshot stores old error_rate and p95 in state" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[{"value":[1234567890,"2.5"]}]}}'
  state::init web canary 1.0.0 2.0.0

  run metrics::snapshot "web"
  [ "${status}" -eq 0 ]
  [ "$(state::get web metrics.old_error_rate)" = "2.5" ]
  [ "$(state::get web metrics.old_p95)" = "2.5" ]
}
