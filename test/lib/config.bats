#!/usr/bin/env bats

load '../helpers.bash'

load '../../lib/log.sh'
load '../../lib/config.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  unset KAWARIMI_CONFIG
  CONFIG_DIR="$(tmp_dir)"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_PATH=/healthz
HEALTH_INTERVAL=10
CANARY_STEPS="5 50 100"

[TARGET api]
DRIVER=k8s
HEALTH_RETRIES=5
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
}

teardown() {
  unset KAWARIMI_CONFIG
}

@test "config::list_targets enumerates sections" {
  targets="$(config::list_targets)"
  assert_contains "${targets}" 'web'
  assert_contains "${targets}" 'api'
  [ "$(printf '%s\n' "${targets}" | wc -l)" -eq 2 ]
}

@test "config::get reads file value" {
  result="$(config::get web DRIVER)"
  [ "${result}" = "plain" ]
}

@test "config::get returns default when not in file or env" {
  result="$(config::get web HEALTH_INTERVAL)"
  [ "${result}" = "10" ]
  result="$(config::get web HEALTH_RETRIES)"
  [ "${result}" = "3" ]
}

@test "config::get env override wins over file" {
  KAWARIMI_WEB_DRIVER=k8s
  result="$(config::get web DRIVER)"
  [ "${result}" = "k8s" ]
}

@test "config::get env var name uses uppercase target and key" {
  KAWARIMI_WEB_HEALTH_PATH=/custom
  result="$(config::get web HEALTH_PATH)"
  [ "${result}" = "/custom" ]
}

@test "config::get unknown key returns empty default" {
  result="$(config::get web NONEXISTENT_KEY)"
  [ -z "${result}" ]
}

@test "config::get missing target returns empty" {
  result="$(config::get nonexistent DRIVER)"
  [ -z "${result}" ]
}

@test "config::validate passes on valid config" {
  run config::validate
  [ "${status}" -eq 0 ]
}

@test "config::validate fails on missing required key" {
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
HEALTH_PATH=/healthz
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run config::validate
  [ "${status}" -eq 2 ]
}

@test "config::validate fails on invalid driver" {
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=nomad
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run config::validate
  [ "${status}" -eq 2 ]
}

@test "config::validate fails on empty config" {
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run config::validate
  [ "${status}" -eq 2 ]
}

@test "config::validate accepts all three drivers" {
  for driver in k8s swarm plain; do
    cat > "${CONFIG_DIR}/kawarimi.conf" <<EOF
[TARGET web]
DRIVER=${driver}
EOF
    export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
    run config::validate
    [ "${status}" -eq 0 ] || { echo "driver ${driver} failed"; exit 1; }
  done
}

@test "secrets are not read from config file" {
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
KAWARIMI_WEB_SECRET=should-not-read-from-file
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  result="$(config::get web SECRET)"
  [ -z "${result}" ]
  KAWARIMI_WEB_SECRET=from-env
  result="$(config::get web SECRET)"
  [ "${result}" = "from-env" ]
}
