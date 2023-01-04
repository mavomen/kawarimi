#!/usr/bin/env bats

load '../helpers.bash'
load '../../lib/log.sh'
load '../../lib/config.sh'
load '../../lib/state.sh'

# Resolve the CLI script path relative to the repo root.
KW=""

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_STATE_DIR="$(tmp_dir)/state"
  mkdir -p "${KAWARIMI_STATE_DIR}"
  KW="${BATS_TEST_DIRNAME}/../../bin/kawarimi"
}

teardown() {
  unset KAWARIMI_STATE_DIR
}

@test "cli: --help prints usage and exits 0" {
  run bash "${KW}" --help
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "Usage: kawarimi <command> [options]"
  assert_contains "${output}" "deploy"
  assert_contains "${output}" "promote"
  assert_contains "${output}" "rollback"
  assert_contains "${output}" "status"
  assert_contains "${output}" "compare"
  assert_contains "${output}" "config"
}

@test "cli: --version prints version and exits 0" {
  run bash "${KW}" --version
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "kawarimi v0.1.0"
}

@test "cli: -V short flag prints version" {
  run bash "${KW}" -V
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "kawarimi v0.1.0"
}

@test "cli: no subcommand prints usage and exits 0" {
  run bash "${KW}"
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "Usage: kawarimi"
}

@test "cli: deploy prints help and exits 0" {
  run bash "${KW}" deploy --help
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "--strategy"
  assert_contains "${output}" "--version"
}

@test "cli: promote prints help and exits 0" {
  run bash "${KW}" promote --help
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "--target"
}

@test "cli: rollback prints help and exits 0" {
  run bash "${KW}" rollback --help
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "--target"
}

@test "cli: status prints help and exits 0" {
  run bash "${KW}" status --help
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "--json"
}

@test "cli: compare prints help and exits 0" {
  run bash "${KW}" compare --help
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "compare"
}

@test "cli: config validate prints help and exits 0" {
  run bash "${KW}" config --help
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "validate"
}

@test "cli: unknown subcommand exits 2" {
  run bash "${KW}" frobnicate
  [ "${status}" -eq 2 ]
}

@test "cli: invalid option exits 2" {
  run bash "${KW}" --bogus
  [ "${status}" -eq 2 ]
}

@test "cli: --target requires a value" {
  run bash "${KW}" deploy --target
  [ "${status}" -eq 2 ]
}

@test "cli: --dry-run sets dry-run flag" {
  KAWARIMI_DRY_RUN=0
  run bash "${KW}" --dry-run deploy --help
  [ "${status}" -eq 0 ]
}

@test "cli: config validate exits 0 on valid config" {
  # Use the example config which has a [TARGET web] with DRIVER=plain
  KAWARIMI_CONFIG="config/kawarimi.conf.example" run bash "${KW}" config validate
  [ "${status}" -eq 0 ]
}

@test "cli: config validate exits 2 on empty config" {
  empty_conf="$(tmp_dir)/empty.conf"
  : > "${empty_conf}"
  KAWARIMI_CONFIG="${empty_conf}" run bash "${KW}" config validate
  [ "${status}" -eq 2 ]
}
