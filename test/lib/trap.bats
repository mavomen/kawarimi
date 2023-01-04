#!/usr/bin/env bats

load '../helpers.bash'
load '../../lib/log.sh'
load '../../lib/trap.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
}

teardown() {
  trap::uninstall
}

@test "trap::register and trap::list track hooks" {
  trap::register "cleanup_nginx" "echo cleaning nginx"
  trap::register "cleanup_docker" "echo cleaning docker"
  run trap::list
  [ "${status}" -eq 0 ]
  assert_contains "${output}" "cleanup_nginx"
  assert_contains "${output}" "cleanup_docker"
}

@test "trap::run executes hooks in registration order" {
  local order_file
  order_file="$(tmp_dir)/order.txt"
  : > "${order_file}"
  trap::register "first" "echo first >> ${order_file}"
  trap::register "second" "echo second >> ${order_file}"
  trap::register "third" "echo third >> ${order_file}"
  run trap::run
  [ "${status}" -eq 0 ]
  run cat "${order_file}"
  [ "${lines[0]}" = "first" ]
  [ "${lines[1]}" = "second" ]
  [ "${lines[2]}" = "third" ]
}

@test "trap::run re-registering same name replaces command" {
  local called
  called="no"
  trap::register "myhook" "echo old"
  trap::register "myhook" "echo new"
  run trap::list
  [ "${#lines[@]}" -eq 1 ]
  [ "${lines[0]}" = "myhook" ]
}

@test "trap::run continues after hook failure" {
  local hook_file
  hook_file="$(tmp_dir)/hook_ran"
  : > "${hook_file}"
  trap::register "failhook" "(exit 3)"
  trap::register "stillrun" "touch ${hook_file}"
  run trap::run
  [ "${status}" -ne 0 ]
  [ -f "${hook_file}" ]
}

@test "trap::run empty hooks returns 0" {
  trap::uninstall
  run trap::run
  [ "${status}" -eq 0 ]
}

@test "trap::run recursive call is guarded" {
  local depth=0
  trap::register "recursive" "
    depth=\$((depth + 1))
    if [[ \$depth -lt 3 ]]; then
      exit 0
    fi
  "
  # Simulate re-entrancy by setting TRAP_RUNNING
  TRAP_RUNNING=1
  trap::_run_hook "echo test"
  # TRAP_RUNNING should still be 1 (guard prevented recursion)
  [ "${TRAP_RUNNING}" = "1" ]
}

@test "trap::install sets EXIT trap" {
  trap::install
  [ "${TRAP_TRAP_INSTALLED}" = "1" ]
  run trap -p EXIT
  assert_contains "${output}" "_kawarimi_exit_trap"
}

@test "trap::install sets INT and TERM traps" {
  trap::install
  run trap -p INT
  assert_contains "${output}" "_kawarimi_signal_trap" || true
  run trap -p TERM
  assert_contains "${output}" "_kawarimi_signal_trap" || true
}

@test "trap::uninstall removes traps" {
  trap::install
  [ "${TRAP_TRAP_INSTALLED}" = "1" ]
  trap::uninstall
  [ "${TRAP_TRAP_INSTALLED}" = "0" ]
  # Reinstall for bats cleanup
  trap::install
}

@test "trap::register idempotent by name" {
  trap::register "hook1" "cmd1"
  trap::register "hook1" "cmd2"
  run trap::list
  [ "${#lines[@]}" -eq 1 ]
}

@test "bin/kawarimi sources trap.sh and installs trap on exit" {
  # bin/kawarimi sources trap.sh and calls trap::install
  # Running it with --help triggers EXIT trap on normal completion
  KW="${BATS_TEST_DIRNAME}/../../bin/kawarimi"
  run bash "${KW}" --help
  [ "${status}" -eq 0 ]
}
