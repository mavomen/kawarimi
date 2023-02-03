#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/driver.sh'
load '../../lib/state.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_DRIVERS_DIR="${BATS_TEST_TMPDIR}/drivers"
  mkdir -p "${KAWARIMI_DRIVERS_DIR}"
  # Resolve repo root from this test file's location (test/drivers/haproxy.bats).
  REPO_ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/../.." && pwd)"
  export REPO_ROOT
  # Make mock haproxy available and configure a health URL.
  load_helpers
  export KAWARIMI_WEB_HEALTH_URL=http://example.com/healthz
  export MOCK_CURL_CODE=200
  # Point the haproxy config path at a temp file the tests control.
  export KAWARIMI_WEB_HAPROXY_CONFIG_PATH="${KAWARIMI_DRIVERS_DIR}/web.haproxy.cfg"
  : > "${KAWARIMI_WEB_HAPROXY_CONFIG_PATH}"
  # Use a temp state dir so driver::deploy/finalize write to temp state.
  export KAWARIMI_STATE_DIR="${BATS_TEST_TMPDIR}/state"
}

copy_haproxy() {
  cp "${REPO_ROOT}/drivers/haproxy.sh" "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
}

@test "driver::load haproxy loads all six functions" {
  copy_haproxy
  run driver::load haproxy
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

@test "drivers/haproxy.sh defines all six functions" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  for func in driver::deploy driver::health driver::shift_traffic \
      driver::finalize driver::rollback driver::current_version; do
    declare -f "${func}" >/dev/null
  done
}

@test "driver::deploy returns 0" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  run driver::deploy web
  [ "${status}" -eq 0 ]
}

@test "driver::shift_traffic returns 0" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  run driver::shift_traffic web 50
  [ "${status}" -eq 0 ]
}

@test "driver::finalize returns 0" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  run driver::finalize web
  [ "${status}" -eq 0 ]
}

@test "driver::rollback returns 0" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  run driver::rollback web
  [ "${status}" -eq 0 ]
}

@test "driver::current_version prints a version" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  run driver::current_version web
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]
}

@test "driver::health delegates to health::check" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  export MOCK_CURL_CODE=200
  run driver::health web
  [ "${status}" -eq 0 ]
}

@test "haproxy::_render_backend renders weights at 0/5/25/50/100" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  for weight in 0 5 25 50 100; do
    old_weight=$((100 - weight))
    out="$(haproxy::_render_backend kawarimi_backend 127.0.0.1:8081 127.0.0.1:8082 "${old_weight}" "${weight}")"
    if [[ "${old_weight}" -eq 0 ]]; then
      assert_contains "${out}" "server old_server 127.0.0.1:8081 disabled"
    else
      assert_contains "${out}" "server old_server 127.0.0.1:8081 weight=${old_weight}"
    fi
    if [[ "${weight}" -eq 0 ]]; then
      assert_contains "${out}" "server new_server 127.0.0.1:8082 disabled"
    else
      assert_contains "${out}" "server new_server 127.0.0.1:8082 weight=${weight}"
    fi
  done
}

@test "haproxy::_write_backend writes config atomically" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  local path="${KAWARIMI_DRIVERS_DIR}/web.haproxy.cfg"
  haproxy::_write_backend web 100 0
  [ -f "${path}" ]
  assert_contains "$(cat "${path}")" "server new_server 127.0.0.1:8082 disabled"
}

@test "haproxy::_write_backend keeps previous config for rollback" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  local path="${KAWARIMI_DRIVERS_DIR}/web.haproxy.cfg"
  haproxy::_write_backend web 100 0
  printf 'previous config' > "${path}"
  haproxy::_write_backend web 0 100
  [ -f "${path}.prev" ]
  [ "$(cat "${path}.prev")" = "previous config" ]
}

@test "driver::shift_traffic writes config with new weight" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  run driver::shift_traffic web 25
  [ "${status}" -eq 0 ]
  local path="${KAWARIMI_DRIVERS_DIR}/web.haproxy.cfg"
  assert_contains "$(cat "${path}")" "server new_server 127.0.0.1:8082 weight=25"
  assert_contains "$(cat "${path}")" "server old_server 127.0.0.1:8081 weight=75"
}

@test "driver::shift_traffic rejects invalid weight" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  run driver::shift_traffic web 150
  [ "${status}" -eq 2 ]
  run driver::shift_traffic web -1
  [ "${status}" -eq 2 ]
  run driver::shift_traffic web abc
  [ "${status}" -eq 2 ]
}

@test "haproxy::_reload reverts config and does not reload on failed validation" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  export MOCK_HAPROXY_TEST_FAIL=1
  local path="${KAWARIMI_DRIVERS_DIR}/web.haproxy.cfg"
  haproxy::_write_backend web 100 0
  haproxy::_write_backend web 0 100
  run haproxy::_reload web
  [ "${status}" -eq 1 ]
  assert_contains "$(cat "${path}")" "server new_server 127.0.0.1:8082 disabled"
}

@test "driver::shift_traffic reverts and does not reload on failed validation" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  export MOCK_HAPROXY_TEST_FAIL=1
  local path="${KAWARIMI_DRIVERS_DIR}/web.haproxy.cfg"
  haproxy::_write_backend web 100 0
  run driver::shift_traffic web 50
  [ "${status}" -ne 0 ]
  assert_contains "$(cat "${path}")" "server new_server 127.0.0.1:8082 disabled"
}

@test "driver::deploy starts instance and records version" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  export KAWARIMI_WEB_HAPROXY_START_COMMAND='echo started'
  export KAWARIMI_WEB_HAPROXY_VERSION_COMMAND='echo 1.2.3'
  run driver::deploy web
  [ "${status}" -eq 0 ]
  version="$(state::get web new_version)"
  [ "${version}" = "1.2.3" ]
}

@test "driver::current_version prints recorded version" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  export KAWARIMI_WEB_HAPROXY_VERSION_COMMAND='echo 1.2.3'
  state::set web new_version 1.2.3
  run driver::current_version web
  [ "${status}" -eq 0 ]
  [ "${output}" = "1.2.3" ]
}

@test "driver::current_version falls back to version command" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  export KAWARIMI_WEB_HAPROXY_VERSION_COMMAND='echo 2.0.0'
  run driver::current_version web
  [ "${status}" -eq 0 ]
  [ "${output}" = "2.0.0" ]
}

@test "driver::finalize sets promoted phase" {
  copy_haproxy
  source "${KAWARIMI_DRIVERS_DIR}/haproxy.sh"
  run driver::finalize web
  [ "${status}" -eq 0 ]
  phase="$(state::get web phase)"
  [ "${phase}" = "promoted" ]
}
