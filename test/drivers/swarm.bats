#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/driver.sh'
load '../../lib/state.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_DRIVERS_DIR="${BATS_TEST_TMPDIR}/drivers"
  mkdir -p "${KAWARIMI_DRIVERS_DIR}"
  REPO_ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/../.." && pwd)"
  export REPO_ROOT
  load_helpers
  export KAWARIMI_STATE_DIR="${BATS_TEST_TMPDIR}/state"
  export MOCK_DOCKER_CALLS_FILE="${BATS_TEST_TMPDIR}/docker-calls"
  : > "${MOCK_DOCKER_CALLS_FILE}"
  export KAWARIMI_WEB_SWARM_SERVICE_STABLE="web-stable"
  export KAWARIMI_WEB_SWARM_SERVICE_CANARY="web-canary"
  export KAWARIMI_WEB_SWARM_SERVICE_PROXY="${KAWARIMI_DRIVERS_DIR}/web.proxy.conf"
  export KAWARIMI_WEB_SWARM_IMAGE_CANARY="web:2.0.0"
  export KAWARIMI_WEB_SWARM_IMAGE_STABLE="web:1.0.0"
}

copy_swarm() {
  cp "${REPO_ROOT}/drivers/swarm.sh" "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
}

@test "driver::load swarm loads all six functions" {
  copy_swarm
  run driver::load swarm
  [ "${status}" -eq 0 ]
}

@test "driver::load missing function exits 2" {
  cat > "${KAWARIMI_DRIVERS_DIR}/broken.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
driver::deploy() { return 0; }
driver::health() { return 0; }
driver::shift_traffic() { return 0; }
driver::finalize() { return 0; }
driver::rollback() { return 0; }
EOF
  run driver::load broken
  [ "${status}" -eq 2 ]
}

@test "driver::load missing driver file exits 2" {
  run driver::load does_not_exist
  [ "${status}" -eq 2 ]
}

@test "drivers/swarm.sh defines all six functions" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  for func in driver::deploy driver::health driver::shift_traffic \
      driver::finalize driver::rollback driver::current_version; do
    declare -f "${func}" >/dev/null
  done
}

@test "driver::deploy returns 0 and records version" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::deploy web
  [ "${status}" -eq 0 ]
  version="$(state::get web new_version)"
  [ "${version}" = "web:2.0.0" ]
}

@test "driver::deploy calls docker service update" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::deploy web
  [ "${status}" -eq 0 ]
  assert_contains "$(cat "${MOCK_DOCKER_CALLS_FILE}")" "service update --image web:2.0.0 web-canary"
}

@test "driver::health returns 0" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::health web
  [ "${status}" -eq 0 ]
}

@test "driver::shift_traffic returns 0" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::shift_traffic web 50
  [ "${status}" -eq 0 ]
}

@test "driver::shift_traffic writes proxy config with new weight" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::shift_traffic web 25
  [ "${status}" -eq 0 ]
  local path="${KAWARIMI_DRIVERS_DIR}/web.proxy.conf"
  assert_contains "$(cat "${path}")" "server web-stable weight=75"
  assert_contains "$(cat "${path}")" "server web-canary weight=25"
}

@test "driver::shift_traffic zero weight marks canary down" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::init web bluegreen 1.0.0 2.0.0
  local path="${KAWARIMI_DRIVERS_DIR}/web.proxy.conf"
  driver::shift_traffic web 0
  assert_contains "$(cat "${path}")" "server web-canary down"
}

@test "driver::shift_traffic rejects invalid weight" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::shift_traffic web 150
  [ "${status}" -eq 2 ]
  run driver::shift_traffic web abc
  [ "${status}" -eq 2 ]
}

@test "driver::rollback returns 0" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::rollback web
  [ "${status}" -eq 0 ]
}

@test "driver::current_version prints recorded version" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::set web new_version 2.0.0
  run driver::current_version web
  [ "${status}" -eq 0 ]
  [ "${output}" = "2.0.0" ]
}

@test "driver::finalize sets promoted phase" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::finalize web
  [ "${status}" -eq 0 ]
  phase="$(state::get web phase)"
  [ "${phase}" = "promoted" ]
}

@test "driver::shift_traffic dry-run returns 0 without calling docker" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::init web bluegreen 1.0.0 2.0.0
  export KAWARIMI_DRY_RUN=1
  : > "${MOCK_DOCKER_CALLS_FILE}"
  run driver::shift_traffic web 50
  [ "${status}" -eq 0 ]
  [ ! -s "${MOCK_DOCKER_CALLS_FILE}" ]
}

@test "driver::deploy dry-run returns 0 without calling docker" {
  copy_swarm
  source "${KAWARIMI_DRIVERS_DIR}/swarm.sh"
  state::init web bluegreen 1.0.0 2.0.0
  export KAWARIMI_DRY_RUN=1
  : > "${MOCK_DOCKER_CALLS_FILE}"
  run driver::deploy web
  [ "${status}" -eq 0 ]
  [ ! -s "${MOCK_DOCKER_CALLS_FILE}" ]
}
