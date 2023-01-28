#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/log.sh'
load '../../lib/state.sh'
load '../../lib/driver.sh'
load '../../lib/trap.sh'
load '../../lib/migrate.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_STATE_DIR="${BATS_TEST_TMPDIR}/state"
  mkdir -p "${KAWARIMI_STATE_DIR}"
}

@test "migrate::expand runs configured command and returns 0" {
  export KAWARIMI_WEB_MIGRATE_EXPAND_CMD='echo expand-done'
  run migrate::expand web
  [ "${status}" -eq 0 ]
}

@test "migrate::expand skips when no command configured" {
  run migrate::expand web
  [ "${status}" -eq 0 ]
}

@test "migrate::expand runs pre-hook before expand command" {
  export KAWARIMI_WEB_MIGRATE_PRE_HOOK_CMD='echo pre-hook-done'
  export KAWARIMI_WEB_MIGRATE_EXPAND_CMD='echo expand-done'

  run migrate::expand web
  [ "${status}" -eq 0 ]
}

@test "migrate::expand aborts on command failure" {
  export KAWARIMI_WEB_MIGRATE_EXPAND_CMD='exit 3'
  run migrate::expand web
  [ "${status}" -ne 0 ]
}

@test "migrate::contract runs configured command and returns 0" {
  export KAWARIMI_WEB_MIGRATE_CONTRACT_CMD='echo contract-done'
  run migrate::contract web
  [ "${status}" -eq 0 ]
}

@test "migrate::contract skips when no command configured" {
  run migrate::contract web
  [ "${status}" -eq 0 ]
}

@test "migrate::run dispatches expand and contract" {
  export KAWARIMI_WEB_MIGRATE_EXPAND_CMD='echo expand-done'
  export KAWARIMI_WEB_MIGRATE_CONTRACT_CMD='echo contract-done'

  run migrate::run web expand
  [ "${status}" -eq 0 ]

  run migrate::run web contract
  [ "${status}" -eq 0 ]
}

@test "migrate::run rejects unknown phase" {
  run migrate::run web invalid
  [ "${status}" -eq 2 ]
}
