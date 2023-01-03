#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/log.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=info
  unset KAWARIMI_LOG_FILE
  unset KAWARIMI_LOG_JSON
}

@test "log::debug hidden at info level" {
  output="$(log::debug 'debug message' 2>&1 >/dev/null)"
  [ -z "${output}" ]
}

@test "log::info shown at info level" {
  output="$(log::info 'info message' 2>&1)"
  assert_contains "${output}" 'info message'
}

@test "log::warn shown at info level" {
  output="$(log::warn 'warn message' 2>&1)"
  assert_contains "${output}" 'warn message'
}

@test "log::error shown at info level" {
  output="$(log::error 'error message' 2>&1)"
  assert_contains "${output}" 'error message'
}

@test "log::debug shown at debug level" {
  KAWARIMI_LOG_LEVEL=debug
  output="$(log::debug 'debug message' 2>&1)"
  assert_contains "${output}" 'debug message'
}

@test "log::error shown at error level, warn hidden" {
  KAWARIMI_LOG_LEVEL=error
  output="$(log::error 'error message' 2>&1)"
  assert_contains "${output}" 'error message'
  output="$(log::warn 'warn message' 2>&1)"
  [ -z "${output}" ]
}

@test "all levels route to stderr" {
  KAWARIMI_LOG_LEVEL=debug
  err="$(log::info 'stderr test' 2>&1 >/dev/null)"
  out="$(log::info 'stdout test' >/dev/null 2>&1)"
  [ -n "${err}" ]
  [ -z "${out}" ]
}

@test "log file output duplicates lines" {
  KAWARIMI_LOG_LEVEL=info
  KAWARIMI_LOG_FILE="$(tmp_dir)/deploy.log"
  log::info 'file message'
  assert_contains "$(cat "${KAWARIMI_LOG_FILE}")" 'file message'
}

@test "json mode emits valid json object" {
  KAWARIMI_LOG_LEVEL=info
  KAWARIMI_LOG_JSON=1
  output="$(log::info 'json message' 2>&1)"
  assert_contains "${output}" '"level":"info"'
  assert_contains "${output}" '"msg":"json message"'
  printf '%s' "${output}" | jq . >/dev/null
}

@test "unknown log level defaults to info" {
  KAWARIMI_LOG_LEVEL=bogus
  output="$(log::debug 'should be hidden' 2>&1)"
  [ -z "${output}" ]
  output="$(log::info 'should be shown' 2>&1)"
  assert_contains "${output}" 'should be shown'
}
