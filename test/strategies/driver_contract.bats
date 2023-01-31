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
}

copy_driver() {
  cp "${REPO_ROOT}/drivers/${1}.sh" "${KAWARIMI_DRIVERS_DIR}/${1}.sh"
}

# contract::configure <driver> — export the per-driver config env vars needed
#   to exercise all six driver::* functions against the mocked platform CLI.
contract::configure() {
  local driver="$1"
  case "${driver}" in
    plain)
      export KAWARIMI_WEB_PLAIN_VERSION_COMMAND='echo 1.2.3'
      export KAWARIMI_WEB_NGINX_CONFIG_PATH="${BATS_TEST_TMPDIR}/plain.upstream.conf"
      export MOCK_CURL_CODE=200
      export KAWARIMI_WEB_HEALTH_URL=http://example.com/healthz
      export MOCK_NGINX_RELOAD_CALLS_FILE="${BATS_TEST_TMPDIR}/plain-reload"
      : > "${MOCK_NGINX_RELOAD_CALLS_FILE}"
      ;;
    k8s)
      export KAWARIMI_WEB_K8S_NAMESPACE="default"
      export KAWARIMI_WEB_K8S_DEPLOYMENT="web"
      export KAWARIMI_WEB_K8S_SERVICE="web"
      export KAWARIMI_WEB_K8S_CONTAINER="app"
      export KAWARIMI_WEB_K8S_IMAGE_CANARY="web:2.0.0"
      export KAWARIMI_WEB_K8S_REPLICAS="3"
      ;;
    swarm)
      export KAWARIMI_WEB_SWARM_SERVICE_STABLE="web-stable"
      export KAWARIMI_WEB_SWARM_SERVICE_CANARY="web-canary"
      export KAWARIMI_WEB_SWARM_SERVICE_PROXY="${BATS_TEST_TMPDIR}/swarm.proxy.conf"
      export KAWARIMI_WEB_SWARM_IMAGE_CANARY="web:2.0.0"
      ;;
  esac
}

contract::strategy() {
  local driver="$1"
  case "${driver}" in
    k8s) printf 'canary' ;;
    *)   printf 'bluegreen' ;;
  esac
}

# contract::run <driver> — exercise the full driver contract for one driver.
contract::run() {
  local driver="$1" strategy phase
  strategy="$(contract::strategy "${driver}")"
  contract::configure "${driver}"
  copy_driver "${driver}"
  driver::load "${driver}"
  state::init web "${strategy}" 1.0.0 2.0.0

  run driver::deploy web
  [ "${status}" -eq 0 ]

  run driver::health web
  [ "${status}" -eq 0 ]

  run driver::shift_traffic web 50
  [ "${status}" -eq 0 ]

  run driver::finalize web
  [ "${status}" -eq 0 ]
  phase="$(state::get web phase)"
  [ "${phase}" = "promoted" ]

  run driver::rollback web
  [ "${status}" -eq 0 ]

  run driver::current_version web
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]

  # Dry-run: every function returns 0 without calling the platform CLI.
  export KAWARIMI_DRY_RUN=1
  run driver::deploy web
  [ "${status}" -eq 0 ]
  run driver::health web
  [ "${status}" -eq 0 ]
  run driver::shift_traffic web 50
  [ "${status}" -eq 0 ]
  run driver::finalize web
  [ "${status}" -eq 0 ]
  run driver::rollback web
  [ "${status}" -eq 0 ]
  run driver::current_version web
  [ "${status}" -eq 0 ]
  unset KAWARIMI_DRY_RUN

  # Invalid weight is rejected.
  run driver::shift_traffic web 150
  [ "${status}" -eq 2 ]
  run driver::shift_traffic web abc
  [ "${status}" -eq 2 ]
}

@test "driver contract holds for plain" {
  contract::run plain
}

@test "driver contract holds for k8s" {
  contract::run k8s
}

@test "driver contract holds for swarm" {
  contract::run swarm
}

@test "driver::load rejects a driver with a missing function" {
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

@test "driver::load rejects a missing driver file" {
  run driver::load does_not_exist
  [ "${status}" -eq 2 ]
}
