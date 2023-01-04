#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/log.sh'
load '../../lib/state.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_STATE_DIR="$(tmp_dir)/state"
  mkdir -p "${KAWARIMI_STATE_DIR}"
}

@test "state::lock acquires and state::unlock releases" {
  state::lock web
  [ -f "${KAWARIMI_STATE_DIR}/web.lock" ]
  state::unlock web
  [ ! -f "${KAWARIMI_STATE_DIR}/web.lock" ]
}

@test "state::lock exit 3 when held by live process" {
  # Hold the lock in a background subshell
  (
    state::lock web
    printf 'ready' > "${KAWARIMI_STATE_DIR}/.web_ready"
    sleep 1
    state::unlock web
  ) &
  # Wait for ready signal
  for i in $(seq 1 50); do
    [ -f "${KAWARIMI_STATE_DIR}/.web_ready" ] && break
    sleep 0.1
  done
  # Try to acquire - should fail with exit 3
  run state::lock web
  [ "${status}" -eq 3 ]
  # Wait for background to finish
  wait
}

@test "state::lock breaks stale lock held by dead pid" {
  state::lock web
  state::unlock web
  # Write a dead pid to the lock file
  printf '999999\n' > "${KAWARIMI_STATE_DIR}/web.lock"
  # The pid 999999 should not be alive
  run state::lock web
  [ "${status}" -eq 0 ]
  state::unlock web
}

@test "state::unlock on missing lock is a no-op" {
  run state::unlock nonexistent
  [ "${status}" -eq 0 ]
}

@test "state::lock writes pid to lock file" {
  state::lock web
  holder="$(cat "${KAWARIMI_STATE_DIR}/web.lock")"
  [ "${holder}" = "$$" ]
  state::unlock web
}

@test "state::lock different targets are independent" {
  state::lock web
  state::lock api
  [ -f "${KAWARIMI_STATE_DIR}/web.lock" ]
  [ -f "${KAWARIMI_STATE_DIR}/api.lock" ]
  state::unlock web
  state::unlock api
  [ ! -f "${KAWARIMI_STATE_DIR}/web.lock" ]
  [ ! -f "${KAWARIMI_STATE_DIR}/api.lock" ]
}

@test "state::lock held across subshell, released on exit" {
  (
    state::lock web
    [ -f "${KAWARIMI_STATE_DIR}/web.lock" ]
  )
  # After subshell exits, trap should have released the lock
  [ ! -f "${KAWARIMI_STATE_DIR}/web.lock" ]
}
