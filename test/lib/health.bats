#!/usr/bin/env bats

load '../helpers.bash'
load '../../lib/log.sh'
load '../../lib/config.sh'
load '../../lib/health.sh'

setup() {
  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_STATE_DIR="$(tmp_dir)/state"
  mkdir -p "${KAWARIMI_STATE_DIR}"
  CONFIG_DIR="$(tmp_dir)"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_INTERVAL=1
HEALTH_RETRIES=2
HEALTH_TIMEOUT=2
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  export PATH="${BATS_TEST_DIRNAME}/../mocks:${PATH}"
}

teardown() {
  unset KAWARIMI_CONFIG
  unset MOCK_CURL_CODE MOCK_CURL_BODY MOCK_CURL_FAIL MOCK_CURL_FAIL_COUNT MOCK_CURL_FAIL_COUNT_FILE
}

@test "health::check healthy (HTTP 200)" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="ok"
  export MOCK_CURL_FAIL=0
  run health::check web
  [ "${status}" -eq 0 ]
}

@test "health::check unhealthy (HTTP 500)" {
  export MOCK_CURL_CODE=500
  export MOCK_CURL_BODY="error"
  export MOCK_CURL_FAIL=0
  run health::check web
  [ "${status}" -eq 1 ]
}

@test "health::check connection refused" {
  export MOCK_CURL_FAIL=1
  run health::check web
  [ "${status}" -eq 1 ]
}

@test "health::check body match" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="healthy"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_EXPECTED_BODY=healthy
HEALTH_INTERVAL=1
HEALTH_RETRIES=1
HEALTH_TIMEOUT=2
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::check web
  [ "${status}" -eq 0 ]
}

@test "health::check body mismatch" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="error"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_EXPECTED_BODY=healthy
HEALTH_INTERVAL=1
HEALTH_RETRIES=1
HEALTH_TIMEOUT=2
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::check web
  [ "${status}" -eq 1 ]
}

@test "health::check missing URL returns exit 2" {
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::check web
  [ "${status}" -eq 2 ]
}

@test "health::check custom expected status 201" {
  export MOCK_CURL_CODE=201
  export MOCK_CURL_BODY="created"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_EXPECTED_STATUS=201
HEALTH_INTERVAL=1
HEALTH_RETRIES=1
HEALTH_TIMEOUT=2
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::check web
  [ "${status}" -eq 0 ]
}

@test "health::check retries then succeeds" {
  fail_count_file="$(tmp_dir)/curl_fail_count"
  : > "${fail_count_file}"
  export MOCK_CURL_FAIL_COUNT_FILE="${fail_count_file}"
  export MOCK_CURL_FAIL_COUNT=1
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="ok"
  run health::check web
  [ "${status}" -eq 0 ]
}

@test "health::check all retries exhausted" {
  export MOCK_CURL_FAIL=1
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_INTERVAL=0
HEALTH_RETRIES=2
HEALTH_TIMEOUT=1
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::check web
  [ "${status}" -eq 1 ]
}

@test "health::gate default expected status 200" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="ok"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_INTERVAL=1
HEALTH_RETRIES=1
HEALTH_TIMEOUT=2
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::check web
  [ "${status}" -eq 0 ]
}

@test "health::gate passes with 3 consecutive healthy" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="ok"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_INTERVAL=0
HEALTH_RETRIES=1
HEALTH_TIMEOUT=2
HEALTH_GATE_CONSECUTIVE=3
HEALTH_GATE_DEADLINE=60
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::gate web
  [ "${status}" -eq 0 ]
}

@test "health::gate passes with 2 consecutive healthy" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="ok"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_INTERVAL=0
HEALTH_RETRIES=1
HEALTH_TIMEOUT=2
HEALTH_GATE_CONSECUTIVE=2
HEALTH_GATE_DEADLINE=60
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::gate web
  [ "${status}" -eq 0 ]
}

@test "health::gate fails immediately on unhealthy" {
  export MOCK_CURL_CODE=500
  export MOCK_CURL_BODY="error"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_INTERVAL=0
HEALTH_RETRIES=1
HEALTH_TIMEOUT=2
HEALTH_GATE_CONSECUTIVE=3
HEALTH_GATE_DEADLINE=60
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::gate web
  [ "${status}" -eq 1 ]
}

@test "health::gate deadline exceeded" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="ok"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_INTERVAL=1
HEALTH_RETRIES=1
HEALTH_TIMEOUT=2
HEALTH_GATE_CONSECUTIVE=100
HEALTH_GATE_DEADLINE=1
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::gate web
  [ "${status}" -eq 3 ]
}

@test "health::gate missing URL returns exit 2" {
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::gate web
  [ "${status}" -eq 2 ]
}

@test "health::observe passes all healthy" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="ok"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_INTERVAL=0
HEALTH_RETRIES=1
HEALTH_TIMEOUT=2
HEALTH_OBSERVE_DURATION=1
HEALTH_OBSERVE_INTERVAL=0
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::observe web
  [ "${status}" -eq 0 ]
}

@test "health::observe fails on first unhealthy" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="ok"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_INTERVAL=0
HEALTH_RETRIES=1
HEALTH_TIMEOUT=2
HEALTH_OBSERVE_DURATION=60
HEALTH_OBSERVE_INTERVAL=0
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  fail_count_file="$(tmp_dir)/observe_fail_count"
  echo 0 > "${fail_count_file}"
  export MOCK_CURL_FAIL_COUNT_FILE="${fail_count_file}"
  export MOCK_CURL_FAIL_COUNT=1
  run health::observe web
  [ "${status}" -eq 1 ]
}

@test "health::observe deadline exceeded" {
  export MOCK_CURL_CODE=200
  export MOCK_CURL_BODY="ok"
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://localhost:8080/healthz
HEALTH_INTERVAL=1
HEALTH_RETRIES=1
HEALTH_TIMEOUT=2
HEALTH_OBSERVE_DURATION=1
HEALTH_OBSERVE_INTERVAL=0
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::observe web
  [ "${status}" -eq 0 ]
}

@test "health::observe missing URL returns exit 2" {
  cat > "${CONFIG_DIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
EOF
  export KAWARIMI_CONFIG="${CONFIG_DIR}/kawarimi.conf"
  run health::observe web
  [ "${status}" -eq 2 ]
}
