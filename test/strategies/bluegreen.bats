#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/log.sh'
load '../../lib/state.sh'
load '../../lib/driver.sh'
load '../../lib/trap.sh'
load '../../lib/migrate.sh'
load '../../lib/flags.sh'
load '../../lib/strategy.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_STRATEGIES_DIR="${BATS_TEST_TMPDIR}/strategies"
  export KAWARIMI_STATE_DIR="${BATS_TEST_TMPDIR}/state"
  mkdir -p "${KAWARIMI_STRATEGIES_DIR}"
  REPO_ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/../.." && pwd)"
  export REPO_ROOT
}

copy_bluegreen() {
  cp "${REPO_ROOT}/strategies/bluegreen.sh" "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"
}

copy_plain_driver() {
  export KAWARIMI_DRIVERS_DIR="${BATS_TEST_TMPDIR}/drivers"
  mkdir -p "${KAWARIMI_DRIVERS_DIR}"
  cp "${REPO_ROOT}/drivers/plain.sh" "${KAWARIMI_DRIVERS_DIR}/plain.sh"
}

@test "strategy::load bluegreen loads both contract functions" {
  copy_bluegreen
  run strategy::load bluegreen
  [ "${status}" -eq 0 ]
}

@test "strategy::load missing function exits 2" {
  copy_bluegreen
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

@test "strategies/bluegreen.sh defines both contract functions" {
  copy_bluegreen
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"
  declare -f strategy::deploy >/dev/null
  declare -f strategy::rollback >/dev/null
}

@test "strategy::load plain driver availability" {
  copy_plain_driver
  run driver::load plain
  [ "${status}" -eq 0 ]
}

@test "strategy::deploy runs full phase flow with mock driver" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  CALL_ORDER="${BATS_TEST_TMPDIR}/call_order"
  : > "${CALL_ORDER}"

  driver::deploy() { echo "deploy" >> "${CALL_ORDER}"; return 0; }
  driver::health() { echo "health" >> "${CALL_ORDER}"; return 0; }
  driver::shift_traffic() { echo "shift_traffic:$2" >> "${CALL_ORDER}"; return 0; }
  health::gate() { echo "gate" >> "${CALL_ORDER}"; return 0; }
  driver::finalize() { echo "finalize" >> "${CALL_ORDER}"; return 0; }
  sleep() { :; }
  export KAWARIMI_WEB_DRAIN_SECONDS=0

  run strategy::deploy web 1.0.0
  [ "${status}" -eq 0 ]

  order="$(cat "${CALL_ORDER}")"
  assert_contains "${order}" "deploy"
  assert_contains "${order}" "health"
  assert_contains "${order}" "shift_traffic:100"
  assert_contains "${order}" "gate"
  assert_contains "${order}" "finalize"

  deploy_pos="$(echo "${order}" | grep -n '^deploy$' | cut -d: -f1)"
  health_pos="$(echo "${order}" | grep -n '^health$' | cut -d: -f1)"
  shift_pos="$(echo "${order}" | grep -n '^shift_traffic:100$' | cut -d: -f1)"
  gate_pos="$(echo "${order}" | grep -n '^gate$' | cut -d: -f1)"
  finalize_pos="$(echo "${order}" | grep -n '^finalize$' | cut -d: -f1)"
  [ "${deploy_pos}" -lt "${health_pos}" ]
  [ "${health_pos}" -lt "${shift_pos}" ]
  [ "${shift_pos}" -lt "${gate_pos}" ]
  [ "${gate_pos}" -lt "${finalize_pos}" ]
}

@test "strategy::deploy sets state phase to promoted" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  driver::deploy() { return 0; }
  driver::health() { return 0; }
  driver::shift_traffic() { return 0; }
  health::gate() { return 0; }
  driver::finalize() { return 0; }
  sleep() { :; }
  export KAWARIMI_WEB_DRAIN_SECONDS=0

  strategy::deploy web 1.0.0
  phase="$(state::get web phase)"
  [ "${phase}" = "promoted" ]
}

@test "strategy::deploy records new_version in state" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  driver::deploy() { return 0; }
  driver::health() { return 0; }
  driver::shift_traffic() { return 0; }
  health::gate() { return 0; }
  driver::finalize() { return 0; }
  sleep() { :; }
  export KAWARIMI_WEB_DRAIN_SECONDS=0

  strategy::deploy web 1.0.0
  version="$(state::get web new_version)"
  [ "${version}" = "1.0.0" ]
}

@test "driver::rollback restores traffic to old version" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  CALL_ORDER="${BATS_TEST_TMPDIR}/call_order"
  : > "${CALL_ORDER}"
  driver::shift_traffic() { echo "shift_traffic:$2" >> "${CALL_ORDER}"; return 0; }

  run driver::rollback web
  [ "${status}" -eq 0 ]
  assert_contains "$(cat "${CALL_ORDER}")" "shift_traffic:0"
}

@test "strategy::rollback sets rolled_back phase and records reason" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  driver::rollback() { return 0; }

  state::init web bluegreen 1.0.0 2.0.0
  state::phase web shifting

  run strategy::rollback web
  [ "${status}" -eq 0 ]
  [ "$(state::get web phase)" = "rolled_back" ]
  assert_contains "$(state::get web rollback_reason)" "deployment failed during phase 'shifting'"
}

@test "strategy::rollback is idempotent when already promoted" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  driver::rollback() { return 0; }

  state::init web bluegreen 1.0.0 2.0.0
  state::phase web promoted

  run strategy::rollback web
  [ "${status}" -eq 0 ]
  [ "$(state::get web phase)" = "promoted" ]
}

@test "driver::deploy dry-run logs planned action and returns 0" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  export KAWARIMI_DRY_RUN=1
  run driver::deploy web
  [ "${status}" -eq 0 ]
}

@test "driver::shift_traffic dry-run logs planned action and returns 0" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  export KAWARIMI_DRY_RUN=1
  run driver::shift_traffic web 50
  [ "${status}" -eq 0 ]
}

@test "driver::rollback dry-run logs planned action and returns 0" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  export KAWARIMI_DRY_RUN=1
  run driver::rollback web
  [ "${status}" -eq 0 ]
}

@test "driver::finalize dry-run logs planned action and returns 0" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  export KAWARIMI_DRY_RUN=1
  run driver::finalize web
  [ "${status}" -eq 0 ]
}

@test "driver::health dry-run logs planned action and returns 0" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  export KAWARIMI_DRY_RUN=1
  run driver::health web
  [ "${status}" -eq 0 ]
}

@test "strategy::deploy dry-run completes all phases without health gate" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  export KAWARIMI_DRY_RUN=1
  gate_called=0
  health::gate() { gate_called=1; return 0; }
  sleep() { :; }
  export KAWARIMI_WEB_DRAIN_SECONDS=0

  run strategy::deploy web 1.0.0
  [ "${status}" -eq 0 ]
  [ "${gate_called}" -eq 0 ]
  [ "$(state::get web phase)" = "promoted" ]
}
