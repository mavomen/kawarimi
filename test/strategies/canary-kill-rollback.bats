#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/log.sh'
load '../../lib/state.sh'
load '../../lib/driver.sh'
load '../../lib/trap.sh'
load '../../lib/migrate.sh'
load '../../lib/flags.sh'
load '../../lib/strategy.sh'
load '../../lib/metrics.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_CONFIG=/dev/null
  export KAWARIMI_STRATEGIES_DIR="${BATS_TEST_TMPDIR}/strategies"
  export KAWARIMI_STATE_DIR="${BATS_TEST_TMPDIR}/state"
  export KAWARIMI_DRIVERS_DIR="${BATS_TEST_TMPDIR}/drivers"
  mkdir -p "${KAWARIMI_STRATEGIES_DIR}" "${KAWARIMI_DRIVERS_DIR}"
  REPO_ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/../.." && pwd)"
  export REPO_ROOT
}

copy_canary() {
  cp "${REPO_ROOT}/strategies/canary.sh" "${KAWARIMI_STRATEGIES_DIR}/canary.sh"
}

copy_plain_driver() {
  cp "${REPO_ROOT}/drivers/plain.sh" "${KAWARIMI_DRIVERS_DIR}/plain.sh"
}

@test "canary: strategy::rollback shifts traffic back to old version" {
  copy_canary
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/canary.sh"

  CALL_ORDER="${BATS_TEST_TMPDIR}/call_order"
  : > "${CALL_ORDER}"

  driver::shift_traffic() { echo "shift_traffic:$2" >> "${CALL_ORDER}"; return 0; }

  state::init web canary 1.0.0 2.0.0
  state::phase web canary_step

  run strategy::rollback web
  [ "${status}" -eq 0 ]
  [ "$(state::get web phase)" = "rolled_back" ]
  assert_contains "$(cat "${CALL_ORDER}")" "shift_traffic:0"
}

@test "canary: rollback reason records failed phase" {
  copy_canary
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/canary.sh"

  driver::rollback() { return 0; }

  state::init web canary 1.0.0 2.0.0
  state::phase web canary_step

  run strategy::rollback web
  [ "${status}" -eq 0 ]
  [ "$(state::get web phase)" = "rolled_back" ]
  assert_contains "$(state::get web rollback_reason)" "canary deployment failed during phase 'canary_step'"
}
