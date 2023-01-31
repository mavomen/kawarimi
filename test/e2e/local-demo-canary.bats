#!/usr/bin/env bats

# test/e2e/local-demo-canary.bats
# E2E verification of AC 2: Kill new version mid-canary → rollback within timeout.
# Uses real Docker containers and nginx (no mocks). Requires sudo for nginx ops.
# Skips if Docker is not available.

load '../helpers.bash'

KW="${BATS_TEST_DIRNAME}/../../bin/kawarimi"

setup() {
  # Skip if Docker not available
  if ! docker info >/dev/null 2>&1; then
    skip "Docker not available"
  fi

  export KAWARIMI_LOG_LEVEL=error
  export KAWARIMI_STATE_DIR="${BATS_TEST_TMPDIR}/state"
  mkdir -p "${KAWARIMI_STATE_DIR}"
  sudo chmod 777 "${KAWARIMI_STATE_DIR}" 2>/dev/null || true

  REPO_ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/../.." && pwd)"
  export REPO_ROOT

  # Build demo image
  docker build -q -t kawarimi-demo:e2e "${REPO_ROOT}/examples/local-demo/" >/dev/null 2>&1

  # Start old container (VERSION=1.0.0 on port 8081)
  docker run -d --name kawarimi-demo-old-e2e \
    -e VERSION=1.0.0 -p 127.0.0.1:8081:8080 kawarimi-demo:e2e >/dev/null 2>&1

  # Start new container (VERSION=2.0.0 on port 8082)
  docker run -d --name kawarimi-demo-new-e2e \
    -e VERSION=2.0.0 -p 127.0.0.1:8082:8080 kawarimi-demo:e2e >/dev/null 2>&1

  # Wait for containers to be reachable
  for port in 8081 8082; do
    for i in $(seq 1 30); do
      if curl -sS --max-time 1 "http://127.0.0.1:${port}/" >/dev/null 2>&1; then
        break
      fi
      sleep 0.5
    done
  done

  # Write nginx upstream config (initial: 100% old)
  echo 'upstream kawarimi_backend {
    server 127.0.0.1:8081 weight=100 max_fails=3 fail_timeout=30s;
    server 127.0.0.1:8082 down max_fails=3 fail_timeout=30s;
}' | sudo tee /etc/nginx/kawarimi-web-upstream.conf > /dev/null
  sudo chmod 666 /etc/nginx/kawarimi-web-upstream.conf

  # Write main nginx config
  echo 'events { worker_connections 1024; }
http {
    include /etc/nginx/kawarimi-web-upstream.conf;
    server {
        listen 8080;
        location / { proxy_pass http://kawarimi_backend; }
    }
}' | sudo tee /etc/nginx/nginx.conf > /dev/null

  sudo nginx -t >/dev/null 2>&1
  sudo nginx 2>/dev/null || sudo nginx -s reload 2>/dev/null

  # Verify nginx is serving old version
  local body
  body="$(curl -sS --max-time 2 "http://127.0.0.1:8080/" 2>/dev/null || true)"
  [[ "${body}" == "OK 1.0.0" ]] || skip "nginx not serving old version"

  # Create kawarimi config for canary
  cat > "${BATS_TEST_TMPDIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://127.0.0.1:8082/
HEALTH_INTERVAL=1
HEALTH_RETRIES=3
HEALTH_TIMEOUT=3
HEALTH_EXPECTED_STATUS=200
CANARY_STEPS="5 25"
CANARY_HOLD_SECONDS=0
NGINX_CONFIG_PATH=/etc/nginx/kawarimi-web-upstream.conf
NGINX_UPSTREAM_NAME=kawarimi_backend
DRAIN_SECONDS=0
OBSERVE_SECONDS=0
EOF
  export KAWARIMI_CONFIG="${BATS_TEST_TMPDIR}/kawarimi.conf"
  export KAWARIMI_WEB_PLAIN_START_COMMAND='true'
  export KAWARIMI_WEB_PLAIN_VERSION_COMMAND='echo 2.0.0'
}

teardown() {
  docker rm -f kawarimi-demo-old-e2e kawarimi-demo-new-e2e 2>/dev/null || true
  sudo nginx -s stop 2>/dev/null || true
  sudo rm -rf "${KAWARIMI_STATE_DIR}" 2>/dev/null || true
  unset KAWARIMI_CONFIG KAWARIMI_WEB_PLAIN_START_COMMAND KAWARIMI_WEB_PLAIN_VERSION_COMMAND
}

@test "canary: mid-canary kill triggers rollback to old version" {
  # Start canary deploy in background (sudo for nginx reload)
  sudo env \
    KAWARIMI_CONFIG="${KAWARIMI_CONFIG}" \
    KAWARIMI_STATE_DIR="${KAWARIMI_STATE_DIR}" \
    KAWARIMI_LOG_LEVEL=error \
    KAWARIMI_WEB_PLAIN_START_COMMAND='true' \
    KAWARIMI_WEB_PLAIN_VERSION_COMMAND='echo 2.0.0' \
    bash "${KW}" deploy --strategy canary --target web -- deploy --version 2.0.0 >/dev/null 2>&1 &
  local deploy_pid=$!

  # Wait for first canary step to be in progress (traffic shifted to new,
  # health gate running). Each step takes ~2s; wait ~1.5s to catch mid-gate.
  sleep 1.5

  # Kill the new container to simulate mid-canary failure
  docker kill kawarimi-demo-new-e2e >/dev/null 2>&1 || true

  # Wait for deploy to complete (should fail and rollback)
  deploy_rc=0
  wait "${deploy_pid}" || deploy_rc=$?

  # Deploy should have failed (non-zero exit due to rollback)
  [[ "${deploy_rc}" -ne 0 ]]

  # Give nginx a moment to reload with rollback config
  sleep 3

  # Verify traffic is back to old version
  local body
  body="$(curl -sS --max-time 2 "http://127.0.0.1:8080/" 2>/dev/null || true)"
  [[ "${body}" == "OK 1.0.0" ]]

  # Verify rollback phase in state (file owned by root from sudo deploy)
  local phase
  phase="$(sudo jq -r '.phase' "${KAWARIMI_STATE_DIR}/web.json" 2>/dev/null || echo 'unknown')"
  [[ "${phase}" == "rolled_back" ]]
}
