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
HEALTH_PATH=/healthz
HEALTH_INTERVAL=5
HEALTH_RETRIES=3
HEALTH_TIMEOUT=5
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
}

teardown() {
  unset KAWARIMI_STATE_DIR
  unset KAWARIMI_CONFIG
}

@test "cli: rollback requires --target" {
  run bash "${KW}" rollback --strategy bluegreen
  [ "${status}" -eq 2 ]
}

@test "cli: rollback requires --strategy" {
  run bash "${KW}" rollback --target web
  [ "${status}" -eq 2 ]
}

@test "cli: status requires --target" {
  run bash "${KW}" status
  [ "${status}" -eq 2 ]
}

@test "cli: status fails on missing state" {
  run bash "${KW}" status --target nonexistent
  [ "${status}" -eq 2 ]
}

@test "cli: status prints formatted output" {
  state::init web bluegreen 1.0.0 2.0.0
  state::phase web promoted
  state::set web weights '{"old": 0, "new": 100}'

  run bash "${KW}" status --target web
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "target: web"
  assert_contains "${output}" "phase: promoted"
  assert_contains "${output}" "previous_version: 1.0.0"
  assert_contains "${output}" "new_version: 2.0.0"
  assert_contains "${output}" "weights: old=0 new=100"
}

@test "cli: status --json outputs valid JSON" {
  state::init web bluegreen 1.0.0 2.0.0
  state::phase web promoted
  state::set web weights '{"old": 0, "new": 100}'

  run bash "${KW}" status --target web --json
  [ "${status}" -eq 0 ]
  assert_contains "${output}" '"target": "web"'
  assert_contains "${output}" '"phase": "promoted"'
  assert_contains "${output}" '"previous_version": "1.0.0"'
  assert_contains "${output}" '"new_version": "2.0.0"'
}

@test "cli: rollback with valid target and strategy" {
  state::init web bluegreen 1.0.0 2.0.0
  state::phase web shifting
  state::set web weights '{"old": 0, "new": 100}'

  run bash "${KW}" rollback --target web --strategy bluegreen
  [ "${status}" -eq 0 ]
  [ "$(state::get web phase)" = "rolled_back" ]
}

@test "cli: rollback is idempotent when already promoted" {
  state::init web bluegreen 1.0.0 2.0.0
  state::phase web promoted

  run bash "${KW}" rollback --target web --strategy bluegreen
  [ "${status}" -eq 0 ]
  [ "$(state::get web phase)" = "promoted" ]
}
