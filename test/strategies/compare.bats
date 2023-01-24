#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/state.sh'

KW=""

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_STATE_DIR="$(tmp_dir)/state"
  mkdir -p "${KAWARIMI_STATE_DIR}"
  KW="${BATS_TEST_DIRNAME}/../../bin/kawarimi"
  CONFIG_DIR="$(tmp_dir)"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost/healthz
HEALTH_INTERVAL=5
HEALTH_RETRIES=3
HEALTH_TIMEOUT=5
CANARY_STEPS="5 25 50 100"
CANARY_HOLD_SECONDS=30
DRAIN_SECONDS=60
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  load_helpers
}

teardown() {
  unset KAWARIMI_STATE_DIR
  unset KAWARIMI_CONFIG
}

@test "cli: compare requires --target" {
  run bash "${KW}" compare
  [ "${status}" -eq 2 ]
}

@test "cli: compare fails on missing state" {
  run bash "${KW}" compare --target nonexistent
  [ "${status}" -eq 2 ]
}

@test "cli: compare prints formatted output" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[{"value":[1234567890,"2.5"]}]}}'

  state::init web canary 1.0.0 2.0.0
  state::phase web canary_step
  state::set web steps "5 25 50 100"
  state::set web current_step_index 0
  state::set web weights '{"old": 75, "new": 25}'

  run bash "${KW}" compare --target web
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "Target: web"
  assert_contains "${output}" "Phase: canary_step"
  assert_contains "${output}" "${previous_version:-1.0.0}"
  assert_contains "${output}" "${new_version:-2.0.0}"
}

@test "cli: compare --json outputs valid JSON" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"data":{"result":[{"value":[1234567890,"2.5"]}]}}'

  state::init web canary 1.0.0 2.0.0
  state::phase web canary_step
  state::set web steps "5 25 50 100"
  state::set web current_step_index 0
  state::set web weights '{"old": 75, "new": 25}'

  run bash "${KW}" compare --target web --json
  [ "${status}" -eq 0 ]
  assert_contains "${output}" '"target": "web"'
  assert_contains "${output}" '"phase": "canary_step"'
  assert_contains "${output}" '"previous_version": "1.0.0"'
  assert_contains "${output}" '"new_version": "2.0.0"'
}
