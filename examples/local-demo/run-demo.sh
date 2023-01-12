#!/usr/bin/env bash
# run-demo.sh — run the kawarimi local demo: two containers behind nginx,
# then a request loop that counts failures. Prints a pass/fail summary.
# Usage: run-demo.sh [request_count]
set -euo pipefail

DEMO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="${WORK_DIR:-$(mktemp -d)}"
IMAGE="kawarimi-demo:local"
CONTAINER_OLD="kawarimi-demo-old"
CONTAINER_NEW="kawarimi-demo-new"
REQUEST_COUNT="${1:-100}"

cleanup() {
  nginx -s stop >/dev/null 2>&1 || true
  docker rm -f "${CONTAINER_OLD}" "${CONTAINER_NEW}" >/dev/null 2>&1 || true
  rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

log() { printf '[demo] %s\n' "$1"; }

log "building demo image ${IMAGE}"
docker build -q -t "${IMAGE}" "${DEMO_DIR}" >/dev/null

log "starting old container (VERSION=1.0.0) on port 8081"
docker run -d --name "${CONTAINER_OLD}" -e VERSION=1.0.0 -p 127.0.0.1:8081:8080 "${IMAGE}" >/dev/null

log "starting new container (VERSION=2.0.0) on port 8082"
docker run -d --name "${CONTAINER_NEW}" -e VERSION=2.0.0 -p 127.0.0.1:8082:8080 "${IMAGE}" >/dev/null

# Wait for containers to be reachable.
for port in 8081 8082; do
  for i in $(seq 1 30); do
    if curl -sS --max-time 1 "http://127.0.0.1:${port}/" >/dev/null 2>&1; then
      break
    fi
    sleep 0.5
  done
done

log "starting nginx on port 8080"
nginx -c "${DEMO_DIR}/nginx.conf"

log "running load loop with ${REQUEST_COUNT} requests"
if "${DEMO_DIR}/load-loop.sh" "http://127.0.0.1:8080/" "${REQUEST_COUNT}"; then
  log "RESULT: PASS (all ${REQUEST_COUNT} requests succeeded)"
  exit 0
else
  log "RESULT: FAIL (some requests failed)"
  exit 1
fi
