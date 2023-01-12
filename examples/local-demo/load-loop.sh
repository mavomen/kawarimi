#!/usr/bin/env bash
# load-loop.sh — hit the nginx frontend N times, count successes/failures.
# Usage: load-loop.sh <url> <count>
set -euo pipefail

URL="${1:-http://127.0.0.1:8080/}"
COUNT="${2:-100}"
SUCC=0
FAIL=0

for i in $(seq 1 "${COUNT}"); do
  if code="$(curl -sS -o /dev/null --max-time 2 -w '%{http_code}' "${URL}" 2>/dev/null)"; then
    if [[ "${code}" == "200" ]]; then
      SUCC=$((SUCC + 1))
    else
      FAIL=$((FAIL + 1))
    fi
  else
    FAIL=$((FAIL + 1))
  fi
done

printf 'requests=%d success=%d failure=%d\n' "${COUNT}" "${SUCC}" "${FAIL}"
if [[ "${FAIL}" -gt 0 ]]; then
  exit 1
fi
exit 0
