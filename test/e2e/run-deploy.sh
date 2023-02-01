#!/usr/bin/env bash
# Helper to run kawarimi deploy with sudo for nginx ops.
# Usage: run-deploy.sh <config_path> <state_dir> <strategy> <target> <version>
set -euo pipefail

CONFIG_PATH="$1"
STATE_DIR="$2"
STRATEGY="$3"
TARGET="$4"
VERSION="$5"

sudo env \
  KAWARIMI_CONFIG="${CONFIG_PATH}" \
  KAWARIMI_STATE_DIR="${STATE_DIR}" \
  KAWARIMI_LOG_LEVEL=error \
  KAWARIMI_WEB_PLAIN_START_COMMAND='true' \
  KAWARIMI_WEB_PLAIN_VERSION_COMMAND='echo 2.0.0' \
  bash /mnt/hdd/projects/0-shelfs/CodeStorage/kawarimi/bin/kawarimi \
  deploy \
  --strategy "${STRATEGY}" \
  --target "${TARGET}" \
  -- deploy --version "${VERSION}"
