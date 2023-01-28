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
  export KAWARIMI_STRATEGIES_DIR="${BATS_TEST_TMPDIR}/strategies"
  export KAWARIMI_STATE_DIR="${BATS_TEST_TMPDIR}/state"
  mkdir -p "${KAWARIMI_STRATEGIES_DIR}"
  REPO_ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/../.." && pwd)"
  export REPO_ROOT
}

copy_canary() {
  cp "${REPO_ROOT}/strategies/canary.sh" "${KAWARIMI_STRATEGIES_DIR}/canary.sh"
}

copy_plain_driver() {
  export KAWARIMI_DRIVERS_DIR="${BATS_TEST_TMPDIR}/drivers"
  mkdir -p "${KAWARIMI_DRIVERS_DIR}"
  cp "${REPO_ROOT}/drivers/plain.sh" "${KAWARIMI_DRIVERS_DIR}/plain.sh"
}

@test "strategy::load canary loads both contract functions" {
  copy_canary
  run strategy::load canary
  [ "${status}" -eq 0 ]
}

@test "strategy::load missing function exits 2" {
  copy_canary
  cat > "${KAWARIMI_STRATEGIES_DIR}/broken.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
strategy::deploy() { return 0; }
EOF
  run strategy::load broken
  [ "${status}" -eq 2 ]
}

@test "strategy::load missing strategy file exits 2" {
  run strategy::load does_not_exist
  [ "${status}" -eq 2 ]
}

@test "strategies/canary.sh defines both contract functions" {
  copy_canary
  source "${KAWARIMI_STRATEGIES_DIR}/canary.sh"
  declare -f strategy::deploy >/dev/null
  declare -f strategy::rollback >/dev/null
}

@test "strategy::load plain driver availability" {
  copy_plain_driver
  run driver::load plain
  [ "${status}" -eq 0 ]
}

@test "strategy::deploy runs full step flow with mock driver" {
  copy_canary
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/canary.sh"

  CALL_ORDER="${BATS_TEST_TMPDIR}/call_order"
  : > "${CALL_ORDER}"

  driver::deploy() { echo "deploy" >> "${CALL_ORDER}"; return 0; }
  driver::health() { echo "health" >> "${CALL_ORDER}"; return 0; }
  driver::shift_traffic() { echo "shift_traffic:$2" >> "${CALL_ORDER}"; return 0; }
  health::gate() { echo "gate" >> "${CALL_ORDER}"; return 0; }
  health::observe() { echo "observe" >> "${CALL_ORDER}"; return 0; }
  driver::finalize() { echo "finalize" >> "${CALL_ORDER}"; return 0; }
  sleep() { :; }

  export KAWARIMI_WEB_CANARY_STEPS="5 25 50 100"
  export KAWARIMI_WEB_CANARY_HOLD_SECONDS=0

  run strategy::deploy web 1.0.0
  [ "${status}" -eq 0 ]

  order="$(cat "${CALL_ORDER}")"
  assert_contains "${order}" "deploy"
  assert_contains "${order}" "health"
  assert_contains "${order}" "shift_traffic:5"
  assert_contains "${order}" "shift_traffic:25"
  assert_contains "${order}" "shift_traffic:50"
  assert_contains "${order}" "shift_traffic:100"
  assert_contains "${order}" "gate"
  assert_contains "${order}" "observe"
  assert_contains "${order}" "finalize"

  # Verify order: deploy -> health -> shift 5 -> gate -> shift 25 -> gate -> shift 50 -> gate -> shift 100 -> gate -> observe -> finalize
  deploy_pos="$(echo "${order}" | grep -n '^deploy$' | cut -d: -f1)"
  health_pos="$(echo "${order}" | grep -n '^health$' | cut -d: -f1)"
  shift5_pos="$(echo "${order}" | grep -n '^shift_traffic:5$' | cut -d: -f1)"
  shift100_pos="$(echo "${order}" | grep -n '^shift_traffic:100$' | cut -d: -f1)"
  observe_pos="$(echo "${order}" | grep -n '^observe$' | cut -d: -f1)"
  finalize_pos="$(echo "${order}" | grep -n '^finalize$' | cut -d: -f1)"
  [ "${deploy_pos}" -lt "${health_pos}" ]
  [ "${health_pos}" -lt "${shift5_pos}" ]
  [ "${shift5_pos}" -lt "${shift100_pos}" ]
  [ "${shift100_pos}" -lt "${observe_pos}" ]
  [ "${observe_pos}" -lt "${finalize_pos}" ]

  # Count gates (should be 4, one per step)
  gate_count="$(echo "${order}" | grep -c '^gate$')"
  [ "${gate_count}" -eq 4 ]
}

@test "strategy::deploy records steps and step_index in state" {
  copy_canary
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/canary.sh"

  driver::deploy() { return 0; }
  driver::health() { return 0; }
  driver::shift_traffic() { return 0; }
  health::gate() { return 0; }
  health::observe() { return 0; }
  driver::finalize() { return 0; }
  sleep() { :; }

  export KAWARIMI_WEB_CANARY_STEPS="5 25 50 100"
  export KAWARIMI_WEB_CANARY_HOLD_SECONDS=0

  strategy::deploy web 1.0.0
  steps="$(state::get web steps)"
  [ "${steps}" = "5 25 50 100" ]
  step_index="$(state::get web current_step_index)"
  [ "${step_index}" = "3" ]
}

@test "strategy::deploy sets state phase to promoted" {
  copy_canary
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/canary.sh"

  driver::deploy() { return 0; }
  driver::health() { return 0; }
  driver::shift_traffic() { return 0; }
  health::gate() { return 0; }
  health::observe() { return 0; }
  driver::finalize() { return 0; }
  sleep() { :; }

  export KAWARIMI_WEB_CANARY_STEPS="5 25 50 100"
  export KAWARIMI_WEB_CANARY_HOLD_SECONDS=0

  strategy::deploy web 1.0.0
  phase="$(state::get web phase)"
  [ "${phase}" = "promoted" ]
}

@test "driver::rollback restores traffic to old version" {
  copy_canary
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/canary.sh"

  CALL_ORDER="${BATS_TEST_TMPDIR}/call_order"
  : > "${CALL_ORDER}"
  driver::shift_traffic() { echo "shift_traffic:$2" >> "${CALL_ORDER}"; return 0; }

  run driver::rollback web
  [ "${status}" -eq 0 ]
  assert_contains "$(cat "${CALL_ORDER}")" "shift_traffic:0"
}

@test "strategy::rollback sets rolled_back phase and records reason" {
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

@test "strategy::rollback is idempotent when already promoted" {
  copy_canary
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/canary.sh"

  driver::rollback() { return 0; }

  state::init web canary 1.0.0 2.0.0
  state::phase web promoted

  run strategy::rollback web
  [ "${status}" -eq 0 ]
  [ "$(state::get web phase)" = "promoted" ]
}
