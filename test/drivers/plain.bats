#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/driver.sh'
load '../../lib/state.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_DRIVERS_DIR="${BATS_TEST_TMPDIR}/drivers"
  mkdir -p "${KAWARIMI_DRIVERS_DIR}"
  # Resolve repo root from this test file's location (test/drivers/plain.bats).
  REPO_ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/../.." && pwd)"
  export REPO_ROOT
  # Make mock curl available and configure a health URL.
  load_helpers
  export KAWARIMI_WEB_HEALTH_URL=http://example.com/healthz
  export MOCK_CURL_CODE=200
  # Point the nginx config path at a temp file the tests control.
  export KAWARIMI_WEB_NGINX_CONFIG_PATH="${KAWARIMI_DRIVERS_DIR}/web.upstream.conf"
  export MOCK_NGINX_RELOAD_CALLS_FILE="${BATS_TEST_TMPDIR}/nginx-reload-calls"
  : > "${MOCK_NGINX_RELOAD_CALLS_FILE}"
  # Use a temp state dir so driver::deploy/finalize write to temp state.
  export KAWARIMI_STATE_DIR="${BATS_TEST_TMPDIR}/state"
}

copy_plain() {
  cp "${REPO_ROOT}/drivers/plain.sh" "${KAWARIMI_DRIVERS_DIR}/plain.sh"
}

@test "driver::load plain loads all six functions" {
  copy_plain
  run driver::load plain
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

@test "drivers/plain.sh defines all six functions" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  for func in driver::deploy driver::health driver::shift_traffic \
      driver::finalize driver::rollback driver::current_version; do
    declare -f "${func}" >/dev/null
  done
}

@test "driver::deploy returns 0" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  run driver::deploy web
  [ "${status}" -eq 0 ]
}

@test "driver::shift_traffic returns 0" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  run driver::shift_traffic web 50
  [ "${status}" -eq 0 ]
}

@test "driver::finalize returns 0" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  run driver::finalize web
  [ "${status}" -eq 0 ]
}

@test "driver::rollback returns 0" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  run driver::rollback web
  [ "${status}" -eq 0 ]
}

@test "driver::current_version prints a version" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  run driver::current_version web
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]
}

@test "driver::health delegates to health::check" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  export MOCK_CURL_CODE=200
  run driver::health web
  [ "${status}" -eq 0 ]
}

@test "plain::render_upstream renders weights at 0/5/25/50/100" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  for weight in 0 5 25 50 100; do
    old_weight=$((100 - weight))
    out="$(plain::render_upstream kawarimi_backend 127.0.0.1:8081 127.0.0.1:8082 "${old_weight}" "${weight}")"
    if [[ "${old_weight}" -eq 0 ]]; then
      assert_contains "${out}" "server 127.0.0.1:8081 down"
    else
      assert_contains "${out}" "server 127.0.0.1:8081 weight=${old_weight}"
    fi
    if [[ "${weight}" -eq 0 ]]; then
      assert_contains "${out}" "server 127.0.0.1:8082 down"
    else
      assert_contains "${out}" "server 127.0.0.1:8082 weight=${weight}"
    fi
  done
}

@test "plain::write_upstream writes config atomically" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  local path="${KAWARIMI_DRIVERS_DIR}/web.upstream.conf"
  plain::write_upstream web 100 0
  [ -f "${path}" ]
  assert_contains "$(cat "${path}")" "server 127.0.0.1:8082 down"
}

@test "plain::write_upstream keeps previous config for rollback" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  local path="${KAWARIMI_DRIVERS_DIR}/web.upstream.conf"
  plain::write_upstream web 100 0
  printf 'previous config' > "${path}"
  plain::write_upstream web 0 100
  [ -f "${path}.prev" ]
  [ "$(cat "${path}.prev")" = "previous config" ]
}

@test "driver::shift_traffic writes config with new weight" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  run driver::shift_traffic web 25
  [ "${status}" -eq 0 ]
  local path="${KAWARIMI_DRIVERS_DIR}/web.upstream.conf"
  assert_contains "$(cat "${path}")" "server 127.0.0.1:8082 weight=25"
  assert_contains "$(cat "${path}")" "server 127.0.0.1:8081 weight=75"
}

@test "driver::shift_traffic rejects invalid weight" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  run driver::shift_traffic web 150
  [ "${status}" -eq 2 ]
  run driver::shift_traffic web -1
  [ "${status}" -eq 2 ]
  run driver::shift_traffic web abc
  [ "${status}" -eq 2 ]
}

@test "plain::reload_nginx reloads on valid config" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  : > "${MOCK_NGINX_RELOAD_CALLS_FILE}"
  run plain::reload_nginx web
  [ "${status}" -eq 0 ]
  [ -s "${MOCK_NGINX_RELOAD_CALLS_FILE}" ]
}

@test "plain::reload_nginx reverts config and does not reload on failed validation" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  export MOCK_NGINX_TEST_FAIL=1
  : > "${MOCK_NGINX_RELOAD_CALLS_FILE}"
  local path="${KAWARIMI_DRIVERS_DIR}/web.upstream.conf"
  plain::write_upstream web 100 0
  plain::write_upstream web 0 100
  run plain::reload_nginx web
  [ "${status}" -eq 1 ]
  assert_contains "$(cat "${path}")" "server 127.0.0.1:8082 down"
  [ ! -s "${MOCK_NGINX_RELOAD_CALLS_FILE}" ]
}

@test "driver::shift_traffic reverts and does not reload on failed validation" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  export MOCK_NGINX_TEST_FAIL=1
  : > "${MOCK_NGINX_RELOAD_CALLS_FILE}"
  local path="${KAWARIMI_DRIVERS_DIR}/web.upstream.conf"
  plain::write_upstream web 100 0
  run driver::shift_traffic web 50
  [ "${status}" -ne 0 ]
  assert_contains "$(cat "${path}")" "server 127.0.0.1:8082 down"
  [ ! -s "${MOCK_NGINX_RELOAD_CALLS_FILE}" ]
}

@test "driver::deploy starts instance and records version" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  export KAWARIMI_WEB_PLAIN_START_COMMAND='echo started'
  export KAWARIMI_WEB_PLAIN_VERSION_COMMAND='echo 1.2.3'
  run driver::deploy web
  [ "${status}" -eq 0 ]
  version="$(state::get web new_version)"
  [ "${version}" = "1.2.3" ]
}

@test "driver::current_version prints recorded version" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  export KAWARIMI_WEB_PLAIN_VERSION_COMMAND='echo 1.2.3'
  state::set web new_version 1.2.3
  run driver::current_version web
  [ "${status}" -eq 0 ]
  [ "${output}" = "1.2.3" ]
}

@test "driver::current_version falls back to version command" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  export KAWARIMI_WEB_PLAIN_VERSION_COMMAND='echo 2.0.0'
  run driver::current_version web
  [ "${status}" -eq 0 ]
  [ "${output}" = "2.0.0" ]
}

@test "driver::finalize sets promoted phase" {
  copy_plain
  source "${KAWARIMI_DRIVERS_DIR}/plain.sh"
  run driver::finalize web
  [ "${status}" -eq 0 ]
  phase="$(state::get web phase)"
  [ "${phase}" = "promoted" ]
}
