#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/state.sh'

KW=""

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_STATE_DIR="$(tmp_dir)/state"
  mkdir -p "${KAWARIMI_STATE_DIR}"
  KW="${BATS_TEST_DIRNAME}/../../bin/kawarimi"
  load_helpers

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

  export KAWARIMI_WEB_PLAIN_VERSION_COMMAND='echo 1.0.0'
  export KAWARIMI_WEB_DRAIN_SECONDS=0
  export MOCK_KUBECTL_CALLS_FILE="${BATS_TEST_TMPDIR}/kubectl-calls"
  export MOCK_DOCKER_CALLS_FILE="${BATS_TEST_TMPDIR}/docker-calls"
  : > "${MOCK_KUBECTL_CALLS_FILE}"
  : > "${MOCK_DOCKER_CALLS_FILE}"
}

teardown() {
  unset KAWARIMI_STATE_DIR
  unset KAWARIMI_CONFIG
  unset KAWARIMI_DRY_RUN
  unset KAWARIMI_WEB_PLAIN_VERSION_COMMAND
  unset KAWARIMI_WEB_DRAIN_SECONDS
  unset MOCK_KUBECTL_CALLS_FILE
  unset MOCK_DOCKER_CALLS_FILE
}

@test "cli: deploy --dry-run exits 0 and executes no platform commands" {
  export KAWARIMI_DRY_RUN=1

  run bash "${KW}" deploy --strategy bluegreen --target web --dry-run -- --version 2.0.0
  [ "${status}" -eq 0 ]

  # No platform CLI calls were made
  [ ! -s "${MOCK_KUBECTL_CALLS_FILE}" ]
  [ ! -s "${MOCK_DOCKER_CALLS_FILE}" ]

  # Deployment state was created
  [ -f "${KAWARIMI_STATE_DIR}/web.json" ]
  phase="$(state::get web phase)"
  [ "${phase}" = "promoted" ]
}
