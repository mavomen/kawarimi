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

copy_bluegreen() {
  cp "${REPO_ROOT}/strategies/bluegreen.sh" "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"
}

copy_plain_driver() {
  cp "${REPO_ROOT}/drivers/plain.sh" "${KAWARIMI_DRIVERS_DIR}/plain.sh"
}

@test "bluegreen: failing expand migration aborts before traffic shift" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  CALL_ORDER="${BATS_TEST_TMPDIR}/call_order"
  : > "${CALL_ORDER}"

  driver::deploy() { echo "deploy" >> "${CALL_ORDER}"; return 0; }
  driver::health() { echo "health" >> "${CALL_ORDER}"; return 0; }
  driver::shift_traffic() { echo "shift_traffic:$2" >> "${CALL_ORDER}"; return 0; }
  driver::rollback() { echo "rollback" >> "${CALL_ORDER}"; driver::shift_traffic "${1}" 0; return 0; }
  health::gate() { echo "gate" >> "${CALL_ORDER}"; return 0; }
  driver::finalize() { echo "finalize" >> "${CALL_ORDER}"; return 0; }
  sleep() { :; }

  export KAWARIMI_WEB_MIGRATE_EXPAND_CMD='exit 3'

  # Register rollback hook as strategy::deploy would
  trap::register "rollback_web" "strategy::rollback web"

  run strategy::deploy web 1.0.0
  [ "${status}" -ne 0 ]

  order="$(cat "${CALL_ORDER}")"
  # Deploy and health ran before migration
  assert_contains "${order}" "deploy"
  assert_contains "${order}" "health"
  # No traffic shift after failed migration
  [ -z "$(printf '%s\n' "${order}" | grep 'shift_traffic' || true)" ]

  # Simulate trap firing on failure
  trap::run

  order="$(cat "${CALL_ORDER}")"
  assert_contains "${order}" "rollback"
  assert_contains "${order}" "shift_traffic:0"

  phase="$(state::get web phase)"
  [ "${phase}" = "rolled_back" ]
}
