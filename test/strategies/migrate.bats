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

@test "cli: migrate requires --target" {
  run bash "${KW}" migrate
  [ "${status}" -eq 2 ]
}

@test "cli: migrate with no state exits 2" {
  run bash "${KW}" migrate --target nonexistent
  [ "${status}" -eq 2 ]
}

@test "cli: migrate refuses non-promoted phase" {
  state::init web canary 1.0.0 2.0.0
  state::phase web canary_step

  run bash "${KW}" migrate --target web
  [ "${status}" -eq 2 ]
}

@test "cli: migrate runs contract on promoted phase" {
  state::init web canary 1.0.0 2.0.0
  state::phase web promoted
  state::set web new_version 2.0.0

  run bash "${KW}" migrate --target web
  [ "${status}" -eq 0 ]
}

@test "cli: migrate runs contract on observing phase" {
  state::init web canary 1.0.0 2.0.0
  state::phase web observing
  state::set web new_version 2.0.0

  run bash "${KW}" migrate --target web
  [ "${status}" -eq 0 ]
}
