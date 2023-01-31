#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/log.sh'
load '../../lib/state.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_CONFIG=/dev/null
  export KAWARIMI_STATE_DIR="${BATS_TEST_TMPDIR}/state"
  mkdir -p "${KAWARIMI_STATE_DIR}"
}

@test "deploy: second concurrent lock acquisition exits 3 and preserves state" {
  # Hold the lock in a background subshell (separate process)
  (
    state::lock web
    printf 'ready' > "${KAWARIMI_STATE_DIR}/.web_ready"
    sleep 1
    state::unlock web
  ) &
  local bg_pid=$!

  # Wait for ready signal
  for i in $(seq 1 50); do
    [ -f "${KAWARIMI_STATE_DIR}/.web_ready" ] && break
    sleep 0.1
  done

  # Record state as it would be mid-deploy
  state::set web phase "shifting"
  state::set web new_version "2.0.0"

  # Second lock acquisition must fail with exit 3
  run state::lock web
  [ "${status}" -eq 3 ]

  # State must be unchanged by the blocked acquisition
  [ "$(state::get web phase)" = "shifting" ]
  [ "$(state::get web new_version)" = "2.0.0" ]

  wait "${bg_pid}"
}

@test "deploy: lock held across subshell, released on exit" {
  (
    state::lock web
    state::set web phase "verifying"
  )
  # After subshell exits, lock should be released
  [ ! -f "${KAWARIMI_STATE_DIR}/web.lock" ]
  # State changes from subshell persist
  [ "$(state::get web phase)" = "verifying" ]
}
