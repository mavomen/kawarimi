#!/usr/bin/env bats

load '../helpers.bash'

# test/strategies/zero-downtime.bats — zero-drop verification for blue-green deploys.
# Verifies that a load loop against the demo sees zero failed requests
# (PRD acceptance criteria 1).

setup() {
  load_helpers
}

@test "load loop sees zero failures when all requests succeed" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="OK 1.0.0"

  run bash "${BATS_TEST_DIRNAME}/../../examples/local-demo/load-loop.sh" "http://127.0.0.1:8080/" 50
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "requests=50"
  assert_contains "${output}" "success=50"
  assert_contains "${output}" "failure=0"
}

@test "load loop detects failures when curl returns non-200" {
  export MOCK_CURL_CODE=500

  run bash "${BATS_TEST_DIRNAME}/../../examples/local-demo/load-loop.sh" "http://127.0.0.1:8080/" 10
  [ "${status}" -ne 0 ]
  assert_contains "${output}" "failure=10"
}

@test "load loop detects failures when curl connection errors" {
  export MOCK_CURL_FAIL=1

  run bash "${BATS_TEST_DIRNAME}/../../examples/local-demo/load-loop.sh" "http://127.0.0.1:8080/" 5
  [ "${status}" -ne 0 ]
  assert_contains "${output}" "failure=5"
}
