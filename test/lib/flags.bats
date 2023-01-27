#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/log.sh'
load '../../lib/flags.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export FLAG_PROVIDER="file"
  export FLAG_FILE_PATH="${BATS_TEST_TMPDIR}/flags"
  mkdir -p "${FLAG_FILE_PATH}"
  load_helpers
}

@test "flags::file get/set round-trips a value" {
  export FLAG_PROVIDER="file"
  export FLAG_FILE_PATH="${BATS_TEST_TMPDIR}/flags"

  flags::set "web" "new-checkout" "true"
  result="$(flags::get "web" "new-checkout")"
  [ "${result}" = "true" ]
}

@test "flags::file get returns 1 for missing flag" {
  export FLAG_PROVIDER="file"
  export FLAG_FILE_PATH="${BATS_TEST_TMPDIR}/flags"

  run flags::get "web" "nonexistent"
  [ "${status}" -eq 1 ]
}

@test "flags::set overwrites existing value" {
  export FLAG_PROVIDER="file"
  export FLAG_FILE_PATH="${BATS_TEST_TMPDIR}/flags"

  flags::set "web" "new-checkout" "false"
  flags::set "web" "new-checkout" "true"
  result="$(flags::get "web" "new-checkout")"
  [ "${result}" = "true" ]
}

@test "flags::get unknown provider exits 2" {
  export FLAG_PROVIDER="bogus"
  run flags::get "web" "flag"
  [ "${status}" -eq 2 ]
}

@test "flags::set unknown provider exits 2" {
  export FLAG_PROVIDER="bogus"
  run flags::set "web" "flag" "true"
  [ "${status}" -eq 2 ]
}

@test "flags::rest get/set with mock curl" {
  export FLAG_PROVIDER="rest"
  export FLAG_REST_URL="http://localhost:8080"
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY='{"value":"true"}'

  run flags::set "web" "new-checkout" "true"
  [ "${status}" -eq 0 ]

  result="$(flags::get "web" "new-checkout")"
  [ "${result}" = "true" ]
}

@test "flags::rest get returns 1 on non-200" {
  export FLAG_PROVIDER="rest"
  export FLAG_REST_URL="http://localhost:8080"
  export MOCK_CURL_CODE=404

  run flags::get "web" "flag"
  [ "${status}" -eq 1 ]
}

@test "flags::rest get exits 2 when FLAG_REST_URL not set" {
  export FLAG_PROVIDER="rest"
  unset FLAG_REST_URL
  run flags::get "web" "flag"
  [ "${status}" -eq 2 ]
}
