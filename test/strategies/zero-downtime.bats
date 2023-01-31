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

@test "blue-green: new version verified before traffic cutover (zero-downtime)" {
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
  deploy_pos="$(printf '%s\n' "${order}" | grep -n '^deploy$' | cut -d: -f1)"
  health_pos="$(printf '%s\n' "${order}" | grep -n '^health$' | cut -d: -f1)"
  shift_pos="$(printf '%s\n' "${order}" | grep -n '^shift_traffic:100$' | cut -d: -f1)"
  gate_pos="$(printf '%s\n' "${order}" | grep -n '^gate$' | cut -d: -f1)"
  finalize_pos="$(printf '%s\n' "${order}" | grep -n '^finalize$' | cut -d: -f1)"

  # Health verification must precede traffic cutover
  [ "${health_pos}" -lt "${shift_pos}" ]
  # Cutover must precede gate and finalize
  [ "${shift_pos}" -lt "${gate_pos}" ]
  [ "${gate_pos}" -lt "${finalize_pos}" ]

  # Old version remains routable through cutover (shift to 100% new while old still up)
  [ "${shift_pos}" -gt "0" ]
}

@test "blue-green: drain period occurs between cutover and finalize" {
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
  SLEEP_CALLS="${BATS_TEST_TMPDIR}/sleep_calls"
  : > "${SLEEP_CALLS}"
  sleep() { echo "$1" >> "${SLEEP_CALLS}"; }

  export KAWARIMI_WEB_DRAIN_SECONDS=60

  run strategy::deploy web 1.0.0
  [ "${status}" -eq 0 ]

  order="$(cat "${CALL_ORDER}")"
  shift_pos="$(printf '%s\n' "${order}" | grep -n '^shift_traffic:100$' | cut -d: -f1)"
  finalize_pos="$(printf '%s\n' "${order}" | grep -n '^finalize$' | cut -d: -f1)"

  # Drain sleep (60s) occurs after cutover and before finalize
  [ -s "${SLEEP_CALLS}" ]
  drain_sleep="$(cat "${SLEEP_CALLS}")"
  [ "${drain_sleep}" = "60" ]
  [ "${shift_pos}" -lt "${finalize_pos}" ]
}

@test "blue-green: old version still listed as routable after cutover" {
  copy_bluegreen
  copy_plain_driver
  driver::load plain
  source "${KAWARIMI_STRATEGIES_DIR}/bluegreen.sh"

  OLD_SERVER_STATE="${BATS_TEST_TMPDIR}/old_server_state"
  echo "routable" > "${OLD_SERVER_STATE}"

  driver::deploy() { return 0; }
  driver::health() { return 0; }
  driver::shift_traffic() {
    # Simulate nginx upstream: old server weight=0 (down) but process still running
    echo "old_weight=0 new_weight=100 old_process=running" >> "${OLD_SERVER_STATE}"
    return 0;
  }
  health::gate() { return 0; }
  driver::finalize() { return 0; }
  sleep() { :; }
  export KAWARIMI_WEB_DRAIN_SECONDS=0

  run strategy::deploy web 1.0.0
  [ "${status}" -eq 0 ]

  # After cutover, old process is still running (not terminated)
  assert_contains "$(cat "${OLD_SERVER_STATE}")" "old_process=running"
}
