#!/usr/bin/env bash
set -euo pipefail

# test/helpers.bash — shared helpers for the kawarimi bats suite.
#
# Prepends test/mocks to PATH so tests exercise the orchestrator against
# fake kubectl/docker/curl/nginx instead of real platform CLIs.

TEST_MOCKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/mocks" && pwd)"
readonly TEST_MOCKS_DIR

# load_helpers: make mock platform CLIs available first on PATH.
load_helpers() {
  PATH="${TEST_MOCKS_DIR}:${PATH}"
  export PATH
}

# tmp_dir: create and print a fresh temporary directory path.
tmp_dir() {
  local dir
  dir="$(mktemp -d "${TMPDIR:-/tmp}/kawarimi-test.XXXXXX")"
  printf '%s\n' "${dir}"
}

# assert_eq <expected> <actual> [msg]
assert_eq() {
  local expected="$1" actual="$2" msg="${3:-}"
  if [[ "${expected}" != "${actual}" ]]; then
    printf 'assert failed: %s\nexpected: %s\nactual:   %s\n' "${msg}" "${expected}" "${actual}" >&2
    return 1
  fi
}

# assert_contains <haystack> <needle> [msg]
assert_contains() {
  local haystack="$1" needle="$2" msg="${3:-}"
  if [[ "${haystack}" != *"${needle}"* ]]; then
    printf 'assert failed: %s\nneedle not found: %s\nin: %s\n' "${msg}" "${needle}" "${haystack}" >&2
    return 1
  fi
}
