#!/usr/bin/env bats

load 'helpers.bash'

@test "smoke: helpers load and PATH prepends mocks" {
  load_helpers
  [[ "$PATH" == "${TEST_MOCKS_DIR}:"* ]]
}

@test "smoke: true passes" {
  [ 1 -eq 1 ]
}
