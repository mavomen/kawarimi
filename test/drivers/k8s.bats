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
  export MOCK_KUBECTL_CALLS_FILE="${BATS_TEST_TMPDIR}/kubectl-calls"
  : > "${MOCK_KUBECTL_CALLS_FILE}"
  export KAWARIMI_WEB_K8S_NAMESPACE="default"
  export KAWARIMI_WEB_K8S_DEPLOYMENT="web"
  export KAWARIMI_WEB_K8S_DEPLOYMENT_CANARY="web-canary"
  export KAWARIMI_WEB_K8S_SERVICE="web"
  export KAWARIMI_WEB_K8S_CONTAINER="app"
  export KAWARIMI_WEB_K8S_IMAGE_CANARY="web:2.0.0"
  export KAWARIMI_WEB_K8S_IMAGE_STABLE="web:1.0.0"
  export KAWARIMI_WEB_K8S_REPLICAS="3"
  export KAWARIMI_WEB_K8S_DEPLOYMENT_CANARY="web-canary"
}

copy_k8s() {
  cp "${REPO_ROOT}/drivers/k8s.sh" "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
}

@test "driver::load k8s loads all six functions" {
  copy_k8s
  run driver::load k8s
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

@test "drivers/k8s.sh defines all six functions" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  for func in driver::deploy driver::health driver::shift_traffic \
      driver::finalize driver::rollback driver::current_version; do
    declare -f "${func}" >/dev/null
  done
}

@test "driver::deploy returns 0 and records version" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::deploy web
  [ "${status}" -eq 0 ]
  version="$(state::get web new_version)"
  [ "${version}" = "web:2.0.0" ]
}

@test "driver::deploy calls kubectl set image and rollout status" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::deploy web
  [ "${status}" -eq 0 ]
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" "set image deployment/web app=web:2.0.0"
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" "rollout status deployment/web"
}

@test "driver::health returns 0" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::health web
  [ "${status}" -eq 0 ]
}

@test "driver::shift_traffic bluegreen weight=100 patches selector to canary" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::shift_traffic web 100
  [ "${status}" -eq 0 ]
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" 'patch service web'
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" '"version":"canary"'
}

@test "driver::shift_traffic bluegreen weight=0 patches selector to stable" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::shift_traffic web 0
  [ "${status}" -eq 0 ]
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" '"version":"stable"'
}

@test "driver::shift_traffic bluegreen rejects weight other than 0/100" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::shift_traffic web 50
  [ "${status}" -eq 2 ]
  run driver::shift_traffic web abc
  [ "${status}" -eq 2 ]
}

@test "driver::rollback returns 0" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::rollback web
  [ "${status}" -eq 0 ]
}

@test "driver::rollback patches selector back to stable" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::rollback web
  [ "${status}" -eq 0 ]
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" '"version":"stable"'
}

@test "driver::current_version prints recorded version" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::set web new_version 2.0.0
  run driver::current_version web
  [ "${status}" -eq 0 ]
  [ "${output}" = "2.0.0" ]
}

@test "driver::finalize sets promoted phase" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web bluegreen 1.0.0 2.0.0
  run driver::finalize web
  [ "${status}" -eq 0 ]
  phase="$(state::get web phase)"
  [ "${phase}" = "promoted" ]
}

@test "driver::shift_traffic dry-run returns 0 without calling kubectl" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web bluegreen 1.0.0 2.0.0
  export KAWARIMI_DRY_RUN=1
  : > "${MOCK_KUBECTL_CALLS_FILE}"
  run driver::shift_traffic web 100
  [ "${status}" -eq 0 ]
  [ ! -s "${MOCK_KUBECTL_CALLS_FILE}" ]
}

@test "driver::deploy dry-run returns 0 without calling kubectl" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web bluegreen 1.0.0 2.0.0
  export KAWARIMI_DRY_RUN=1
  : > "${MOCK_KUBECTL_CALLS_FILE}"
  run driver::deploy web
  [ "${status}" -eq 0 ]
  [ ! -s "${MOCK_KUBECTL_CALLS_FILE}" ]
}

@test "driver::shift_traffic canary weight 33 scales stable=2 canary=1" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web canary 1.0.0 2.0.0
  run driver::shift_traffic web 33
  [ "${status}" -eq 0 ]
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" "scale deployment web --replicas=2"
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" "scale deployment web-canary --replicas=1"
}

@test "driver::shift_traffic canary weight 67 scales stable=1 canary=2" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web canary 1.0.0 2.0.0
  run driver::shift_traffic web 67
  [ "${status}" -eq 0 ]
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" "scale deployment web --replicas=1"
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" "scale deployment web-canary --replicas=2"
}

@test "driver::shift_traffic canary weight 100 scales canary to total" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web canary 1.0.0 2.0.0
  run driver::shift_traffic web 100
  [ "${status}" -eq 0 ]
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" "scale deployment web --replicas=0"
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" "scale deployment web-canary --replicas=3"
}

@test "driver::rollback canary scales canary to zero and stable to total" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web canary 1.0.0 2.0.0
  run driver::rollback web
  [ "${status}" -eq 0 ]
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" "scale deployment web --replicas=3"
  assert_contains "$(cat "${MOCK_KUBECTL_CALLS_FILE}")" "scale deployment web-canary --replicas=0"
}

@test "driver::shift_traffic canary dry-run returns 0 without calling kubectl" {
  copy_k8s
  source "${KAWARIMI_DRIVERS_DIR}/k8s.sh"
  state::init web canary 1.0.0 2.0.0
  export KAWARIMI_DRY_RUN=1
  : > "${MOCK_KUBECTL_CALLS_FILE}"
  run driver::shift_traffic web 50
  [ "${status}" -eq 0 ]
  [ ! -s "${MOCK_KUBECTL_CALLS_FILE}" ]
}
