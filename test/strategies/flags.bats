#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/log.sh'
load '../../lib/state.sh'
load '../../lib/driver.sh'
load '../../lib/trap.sh'
load '../../lib/migrate.sh'
load '../../lib/metrics.sh'
load '../../lib/flags.sh'
load '../../lib/strategy.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_STRATEGIES_DIR="${BATS_TEST_TMPDIR}/strategies"
  export KAWARIMI_STATE_DIR="${BATS_TEST_TMPDIR}/state"
  export FLAG_PROVIDER="file"
  export FLAG_FILE_PATH="${BATS_TEST_TMPDIR}/flags"
  mkdir -p "${KAWARIMI_STRATEGIES_DIR}" "${KAWARIMI_STATE_DIR}" "${FLAG_FILE_PATH}"
  export KAWARIMI_CONFIG="${BATS_TEST_TMPDIR}/config/kawarimi.conf"
  mkdir -p "$(dirname "${KAWARIMI_CONFIG}")"
  cat > "${KAWARIMI_CONFIG}" <<'EOF'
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
  REPO_ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/../.." && pwd)"
  export REPO_ROOT
}

copy_canary() {
  cp "${REPO_ROOT}/strategies/canary.sh" "${KAWARIMI_STRATEGIES_DIR}/canary.sh"
}

copy_bluegreen() {
  cp "${REPO_ROOT}/strategies/bluegreen.sh" "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"
}

copy_plain_driver() {
  export KAWARIMI_DRIVERS_DIR="${BATS_TEST_TMPDIR}/drivers"
  mkdir -p "${KAWARIMI_DRIVERS_DIR}"
  cp "${REPO_ROOT}/drivers/plain.sh" "${KAWARIMI_DRIVERS_DIR}/plain.sh"
}

@test "strategy::load canary with flags" {
  copy_canary
  run strategy::load canary
  [ "${status}" -eq 0 ]
}

@test "canary deploy enables flags at configured step" {
  copy_canary
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/canary.sh"

  export FLAG_PROVIDER="file"
  export FLAG_FILE_PATH="${BATS_TEST_TMPDIR}/flags"
  export KAWARIMI_WEB_FLAG_ENABLED="new-checkout"
  export KAWARIMI_WEB_FLAG_ENABLE_AT_STEP="2"

  driver::deploy() { return 0; }
  driver::health() { return 0; }
  driver::shift_traffic() { return 0; }
  health::gate() { return 0; }
  health::observe() { return 0; }
  driver::finalize() { return 0; }
  sleep() { :; }

  export KAWARIMI_WEB_CANARY_STEPS="5 25 50 100"
  export KAWARIMI_WEB_CANARY_HOLD_SECONDS=0

  run strategy::deploy web 1.0.0
  [ "${status}" -eq 0 ]

  # Flag should be enabled at step 2
  flag_val="$(flags::get "web" "new-checkout")"
  [ "${flag_val}" = "true" ]

  # State should record flag change
  flags_state="$(state::get web flags)"
  assert_contains "${flags_state}" "new-checkout"
  assert_contains "${flags_state}" "true"
}

@test "canary rollback disables flags" {
  copy_canary
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/canary.sh"

  export FLAG_PROVIDER="file"
  export FLAG_FILE_PATH="${BATS_TEST_TMPDIR}/flags"
  export KAWARIMI_WEB_FLAG_ENABLED="new-checkout"
  export KAWARIMI_WEB_FLAG_ENABLE_AT_STEP="0"
  export KAWARIMI_WEB_FLAG_DISABLE_ON_ROLLBACK="new-checkout"

  driver::deploy() { return 0; }
  driver::health() { return 0; }
  driver::shift_traffic() { return 0; }
  health::gate() { return 0; }
  health::observe() { return 0; }
  driver::finalize() { return 0; }
  sleep() { :; }

  export KAWARIMI_WEB_CANARY_STEPS="5 25 50 100"
  export KAWARIMI_WEB_CANARY_HOLD_SECONDS=0

  run strategy::deploy web 1.0.0
  [ "${status}" -eq 0 ]

  # Flag should be enabled
  flag_val="$(flags::get "web" "new-checkout")"
  [ "${flag_val}" = "true" ]

  # Set phase to non-promoted so rollback actually runs flag disable
  state::phase web canary_step

  # Rollback should disable it
  driver::rollback() { return 0; }
  strategy::rollback web
  [ "${status}" -eq 0 ]

  flag_val="$(flags::get "web" "new-checkout")"
  [ "${flag_val}" = "false" ]
}

@test "bluegreen deploy enables all configured flags" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  export FLAG_PROVIDER="file"
  export FLAG_FILE_PATH="${BATS_TEST_TMPDIR}/flags"
  export KAWARIMI_WEB_FLAG_ENABLED="new-checkout new-feature"

  driver::deploy() { return 0; }
  driver::health() { return 0; }
  driver::shift_traffic() { return 0; }
  health::gate() { return 0; }
  driver::finalize() { return 0; }
  sleep() { :; }

  run strategy::deploy web 1.0.0
  [ "${status}" -eq 0 ]

  # Both flags should be enabled
  flag_val1="$(flags::get "web" "new-checkout")"
  [ "${flag_val1}" = "true" ]
  flag_val2="$(flags::get "web" "new-feature")"
  [ "${flag_val2}" = "true" ]
}

@test "bluegreen rollback disables configured flags" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  export FLAG_PROVIDER="file"
  export FLAG_FILE_PATH="${BATS_TEST_TMPDIR}/flags"
  export KAWARIMI_WEB_FLAG_ENABLED="new-checkout new-feature"
  export KAWARIMI_WEB_FLAG_DISABLE_ON_ROLLBACK="new-checkout"

  driver::deploy() { return 0; }
  driver::health() { return 0; }
  driver::shift_traffic() { return 0; }
  health::gate() { return 0; }
  driver::finalize() { return 0; }
  sleep() { :; }

  run strategy::deploy web 1.0.0
  [ "${status}" -eq 0 ]

  # Both flags enabled
  [ "$(flags::get "web" "new-checkout")" = "true" ]
  [ "$(flags::get "web" "new-feature")" = "true" ]

  # Set phase to non-promoted so rollback actually runs flag disable
  state::phase web shifting

  # Rollback should disable new-checkout
  driver::rollback() { return 0; }
  strategy::rollback web
  [ "${status}" -eq 0 ]

  [ "$(flags::get "web" "new-checkout")" = "false" ]
  # new-feature should still be true (not in disable list)
  [ "$(flags::get "web" "new-feature")" = "true" ]
}
