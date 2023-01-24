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
HEALTH_INTERVAL=0
HEALTH_RETRIES=1
HEALTH_TIMEOUT=1
HEALTH_GATE_CONSECUTIVE=1
HEALTH_GATE_DEADLINE=1
HEALTH_OBSERVE_DURATION=0
CANARY_STEPS="5 25 50 100"
CANARY_HOLD_SECONDS=0
DRAIN_SECONDS=60
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  load_helpers
}

teardown() {
  unset KAWARIMI_STATE_DIR
  unset KAWARIMI_CONFIG
}

@test "cli: promote requires --target" {
  run bash "${KW}" promote --strategy canary
  [ "${status}" -eq 2 ]
}

@test "cli: promote requires --strategy" {
  run bash "${KW}" promote --target web
  [ "${status}" -eq 2 ]
}

@test "cli: promote with no state exits 2" {
  run bash "${KW}" promote --target web --strategy canary
  [ "${status}" -eq 2 ]
}

@test "cli: promote from canary_step advances to next step" {
  state::init web canary 1.0.0 2.0.0
  state::phase web canary_step
  state::set web steps "5 25 50 100"
  state::set web current_step_index -1
  state::set web weights '{"old": 100, "new": 0}'

  run bash "${KW}" promote --target web --strategy canary
  [ "${status}" -eq 0 ]
  [ "$(state::get web phase)" = "promoted" ]
  [ "$(state::get web current_step_index)" = "3" ]
}

@test "cli: promote advances through all steps to promoted" {
  state::init web canary 1.0.0 2.0.0
  state::phase web canary_step
  state::set web steps "5 25 50 100"
  state::set web current_step_index -1
  state::set web weights '{"old": 100, "new": 0}'

  # Single promote call processes all remaining steps
  run bash "${KW}" promote --target web --strategy canary
  [ "${status}" -eq 0 ]

  [ "$(state::get web phase)" = "promoted" ]
  [ "$(state::get web current_step_index)" = "3" ]
}

@test "cli: promote is idempotent when already promoted" {
  state::init web canary 1.0.0 2.0.0
  state::phase web promoted
  state::set web new_version 2.0.0

  run bash "${KW}" promote --target web --strategy canary
  [ "${status}" -eq 0 ]
  [ "$(state::get web phase)" = "promoted" ]
}

@test "cli: promote fails on rolled_back phase" {
  state::init web canary 1.0.0 2.0.0
  state::phase web rolled_back

  run bash "${KW}" promote --target web --strategy canary
  [ "${status}" -eq 2 ]
}
