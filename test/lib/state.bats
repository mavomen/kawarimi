#!/usr/bin/env bats

load '../helpers.bash'
load '../../lib/log.sh'
load '../../lib/state.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_STATE_DIR="$(tmp_dir)/state"
  mkdir -p "${KAWARIMI_STATE_DIR}"
}

@test "state::init creates state file with all PRD 8.8 fields" {
  state::init "web" "bluegreen" "1.4.2" "1.5.0"
  path="${KAWARIMI_STATE_DIR}/web.json"
  [ -f "${path}" ]
  result="$(state::get web target)"
  [ "${result}" = "web" ]
  result="$(state::get web strategy)"
  [ "${result}" = "bluegreen" ]
  result="$(state::get web phase)"
  [ "${result}" = "preparing" ]
  result="$(state::get web previous_version)"
  [ "${result}" = "1.4.2" ]
  result="$(state::get web new_version)"
  [ "${result}" = "1.5.0" ]
  result="$(state::get web result)"
  [ -z "${result}" ]
  result="$(state::get web rollback_reason)"
  [ -z "${result}" ]
}

@test "state::init sets started_at to ISO 8601 UTC" {
  state::init "web" "bluegreen" "1.4.2" "1.5.0"
  started_at="$(state::get web started_at)"
  assert_contains "${started_at}" 'T'
  assert_contains "${started_at}" '+00:00'
}

@test "state::init sets initial weights old=100 new=0" {
  state::init "web" "bluegreen" "1.4.2" "1.5.0"
  old="$(printf '%s' "$(cat "${KAWARIMI_STATE_DIR}/web.json")" | jq '.weights.old')"
  new="$(printf '%s' "$(cat "${KAWARIMI_STATE_DIR}/web.json")" | jq '.weights.new')"
  [ "${old}" = "100" ]
  [ "${new}" = "0" ]
}

@test "state::init exits 2 if state file already exists" {
  state::init "web" "bluegreen" "1.4.2" "1.5.0"
  run state::init "web" "canary" "1.4.2" "1.5.0"
  [ "${status}" -eq 2 ]
}

@test "state::set and state::get round trip" {
  state::init "web" "bluegreen" "1.4.2" "1.5.0"
  state::set web phase "verifying"
  result="$(state::get web phase)"
  [ "${result}" = "verifying" ]
  state::set web weights '{"old":75,"new":25}'
  result="$(state::get web weights)"
  assert_contains "${result}" '"old":75'
  assert_contains "${result}" '"new":25'
}

@test "state::phase sets and validates phase" {
  state::init "web" "bluegreen" "1.4.2" "1.5.0"
  state::phase web shifting
  result="$(state::get web phase)"
  [ "${result}" = "shifting" ]
}

@test "state::phase rejects invalid phase" {
  state::init "web" "bluegreen" "1.4.2" "1.5.0"
  run state::phase web bogus_phase
  [ "${status}" -eq 2 ]
}

@test "state::get missing state file exits non-zero" {
  run state::get nonexistent phase
  [ "${status}" -ne 0 ]
}

@test "state::get missing key returns empty" {
  state::init "web" "bluegreen" "1.4.2" "1.5.0"
  result="$(state::get web nonexistent_key)"
  [ -z "${result}" ]
}

@test "malformed JSON state file causes state::get to fail" {
  state::init "web" "bluegreen" "1.4.2" "1.5.0"
  printf '{broken json' > "${KAWARIMI_STATE_DIR}/web.json"
  run state::get web phase
  [ "${status}" -ne 0 ]
}

@test "atomic write leaves no truncated file" {
  state::init "web" "bluegreen" "1.4.2" "1.5.0"
  state::set web phase "observing"
  path="${KAWARIMI_STATE_DIR}/web.json"
  [ -f "${path}" ]
  # File must be valid JSON
  printf '%s' "$(cat "${path}")" | jq . >/dev/null
  result="$(state::get web phase)"
  [ "${result}" = "observing" ]
}
