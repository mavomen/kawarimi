#!/usr/bin/env bats

# test/e2e/local-demo-bluegreen.bats
# E2E verification of AC 1: Blue-green deploy drops zero requests under load.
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

  # Create kawarimi config
  cat > "${BATS_TEST_TMPDIR}/kawarimi.conf" <<'EOF'
[TARGET web]
DRIVER=plain
HEALTH_URL=http://127.0.0.1:8082/
HEALTH_INTERVAL=1
HEALTH_RETRIES=3
HEALTH_TIMEOUT=3
HEALTH_EXPECTED_STATUS=200
NGINX_CONFIG_PATH=/etc/nginx/kawarimi-web-upstream.conf
NGINX_UPSTREAM_NAME=kawarimi_backend
DRAIN_SECONDS=1
OBSERVE_SECONDS=1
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

@test "blue-green: zero request failures during cutover under load" {
  # Run load loop in background during deploy
  local load_file="${BATS_TEST_TMPDIR}/load-results.txt"
  : > "${load_file}"

  (for i in $(seq 1 100); do
     local code
     code="$(curl -sS -o /dev/null --max-time 2 -w '%{http_code}' "http://127.0.0.1:8080/" 2>/dev/null || echo '000')"
     echo "${code}" >> "${load_file}"
     sleep 0.05
   done; echo "LOAD_DONE" >> "${load_file}") &
  local load_pid=$!

  # Run blue-green deploy (sudo env for nginx -s reload)
  run bash "${BATS_TEST_DIRNAME}/run-deploy.sh" "${KAWARIMI_CONFIG}" "${KAWARIMI_STATE_DIR}" bluegreen web 2.0.0
  [ "${status}" -eq 0 ]

  # Wait for load loop to finish
  wait "${load_pid}"

  # Check load results: no failures (all 200)
  local failures
  failures="$(grep -v '^200$' "${load_file}" | grep -v '^LOAD_DONE$' | wc -l || true)"
  [[ "${failures}" -eq 0 ]]

  # Verify traffic moved to new version
  local body
  body="$(curl -sS --max-time 2 "http://127.0.0.1:8080/" 2>/dev/null || true)"
  [[ "${body}" == "OK 2.0.0" ]]
}
