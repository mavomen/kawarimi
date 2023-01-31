#!/usr/bin/env bash
# Helper to run kawarimi deploy with sudo for nginx ops.
# Usage: run-deploy.sh <config_path> <strategy> <target> <version>
set -euo pipefail

CONFIG_PATH="$1"
STRATEGY="$2"
TARGET="$3"
VERSION="$4"

sudo env \
  KAWARIMI_CONFIG="${CONFIG_PATH}" \
  KAWARIMI_LOG_LEVEL=error \
  KAWARIMI_WEB_PLAIN_START_COMMAND='true' \
  KAWARIMI_WEB_PLAIN_VERSION_COMMAND='echo 2.0.0' \
  bash /mnt/hdd/projects/0-shelfs/CodeStorage/kawarimi/bin/kawarimi \
  deploy \
  --strategy "${STRATEGY}" \
  --target "${TARGET}" \
  -- deploy --version "${VERSION}"
