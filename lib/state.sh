#!/usr/bin/env bash
set -euo pipefail

# lib/state.sh — atomic JSON state store for kawarimi deployments.
# State lives in state/<target>.json, edited with jq, written atomically
# (temp file + rename). Sufficient to resume reporting after a crash and
# to roll back from a half-finished deployment (PRD FR-25/FR-26).

# state::path <target> — print the state file path for a target.
#   Uses KAWARIMI_STATE_DIR env var if set (default: state/).
state::path() {
  local target="$1"
  printf '%s/%s.json' "${KAWARIMI_STATE_DIR:-state}" "${target}"
}

# state::_valid_phase <phase> — return 0 if phase is a PRD 8.8 phase value.
state::_valid_phase() {
  local phase="$1"
  case "${phase}" in
    preparing|verifying|shifting|canary_step|observing|promoted|rolling_back|rolled_back|failed)
      return 0 ;;
    *) return 1 ;;
  esac
}

# state::_read <target> — print raw JSON content of state file, or empty if missing.
state::_read() {
  local target="$1" path
  path="$(state::path "${target}")"
  if [[ ! -f "${path}" ]]; then
    return 0
  fi
  cat "${path}"
}

# state::_write <target> <json> — atomically write JSON to state file.
state::_write() {
  local target="$1" json="$2" path tmp
  path="$(state::path "${target}")"
  mkdir -p "$(dirname "${path}")"
  tmp="$(mktemp "${path}.tmp.XXXXXX")"
  printf '%s\n' "${json}" > "${tmp}"
  mv "${tmp}" "${path}"
}

# state::init <target> <strategy> <previous_version> <new_version>
#   — create initial state file (phase=preparing). Exit 2 if state already exists.
state::init() {
  local target="$1" strategy="$2" previous_version="$3" new_version="$4"
  local path json started_at
  path="$(state::path "${target}")"

  if [[ -f "${path}" ]]; then
    log::error "target '${target}': state file already exists at ${path}"
    return 2
  fi

  started_at="$(date -u +"%Y-%m-%dT%H:%M:%S+00:00")"
  json="$(jq -n \
    --arg target "${target}" \
    --arg strategy "${strategy}" \
    --arg previous_version "${previous_version}" \
    --arg new_version "${new_version}" \
    --arg started_at "${started_at}" \
    '{
      target: $target,
      strategy: $strategy,
      phase: "preparing",
      previous_version: $previous_version,
      new_version: $new_version,
      weights: { "old": 100, "new": 0 },
      started_at: $started_at,
      migrations: { "expand": "pending", "contract": "pending" },
      flags: [],
      result: null,
      rollback_reason: null
    }')"
  state::_write "${target}" "${json}"
}

# state::get <target> <key> — print value of top-level key via jq.
state::get() {
  local target="$1" key="$2" path content
  path="$(state::path "${target}")"
  if [[ ! -f "${path}" ]]; then
    log::error "target '${target}': state file missing at ${path}"
    return 1
  fi
  content="$(cat "${path}")" || return 1
  printf '%s' "${content}" | jq -r --arg key "${key}" '.[$key] // empty' 2>/dev/null || return 1
}

# state::set <target> <key> <value> — set top-level key via jq, atomic write.
state::set() {
  local target="$1" key="$2" value="$3" path content json
  path="$(state::path "${target}")"
  content="$(cat "${path}" 2>/dev/null || printf '{}')"
  json="$(printf '%s' "${content}" | jq --arg key "${key}" --arg value "${value}" '.[$key] = $value')"
  state::_write "${target}" "${json}"
}

# state::phase <target> <phase> — set the phase field (validated).
state::phase() {
  local target="$1" phase="$2"
  local phase_valid
  phase_valid="$(state::_valid_phase "${phase}"; printf '%d' "$?")"
  if [[ "${phase_valid}" != "0" ]]; then
    log::error "target '${target}': invalid phase '${phase}'"
    return 2
  fi
  state::set "${target}" "phase" "${phase}"
}

# state::lock_path <target> — print the lock file path for a target.
#   Co-located with the state file at state/<target>.lock.
state::lock_path() {
  local target="$1"
  printf '%s/%s.lock' "${KAWARIMI_STATE_DIR:-state}" "${target}"
}

# state::_pid_alive <pid> — return 0 if the process with pid is alive.
state::_pid_alive() {
  local pid="$1"
  [[ -n "${pid}" ]] && kill -0 "${pid}" 2>/dev/null
}

# state::_break_stale_lock <target> <pid> — remove a lock file held by a dead process.
state::_break_stale_lock() {
  local target="$1" pid="$2" path
  path="$(state::lock_path "${target}")"
  if [[ -f "${path}" ]]; then
    rm -f "${path}"
    log::warn "target '${target}': broke stale lock held by dead pid ${pid}"
  fi
}

# state::lock <target> — acquire an exclusive flock (non-blocking, fd 9).
#   Exit 3 if lock is held by a live process. Break stale locks held by dead pids.
#   Writes current pid to the lock file for stale detection.
state::lock() {
  local target="$1" path holder_pid pid_alive
  path="$(state::lock_path "${target}")"
  mkdir -p "$(dirname "${path}")"

  # Read holder pid before opening fd for write (opening truncates the file).
  holder_pid="$(cat "${path}" 2>/dev/null || printf '')"

  # Open fd 9 on the lock file (only if not already open).
  if ! { true >&9; } 2>/dev/null; then
    exec 9>"${path}" || return 1
  fi

  # Try non-blocking acquire.
  if ! flock -n 9 2>/dev/null; then
    pid_alive="$(state::_pid_alive "${holder_pid}"; printf '%d' "$?")"
    if [[ "${pid_alive}" == "0" ]]; then
      log::error "target '${target}': deployment lock held by pid ${holder_pid}"
      exec 9>&- 2>/dev/null || true
      return 3
    fi
    # Stale lock — break it and retry once.
    state::_break_stale_lock "${target}" "${holder_pid}"
    exec 9>&- 2>/dev/null || true
    exec 9>"${path}" || return 1
    if ! flock -n 9 2>/dev/null; then
      holder_pid="$(cat "${path}" 2>/dev/null || printf '')"
      pid_alive="$(state::_pid_alive "${holder_pid}"; printf '%d' "$?")"
      if [[ "${pid_alive}" == "0" ]]; then
        log::error "target '${target}': deployment lock held by pid ${holder_pid}"
        exec 9>&- 2>/dev/null || true
        return 3
      fi
      state::_break_stale_lock "${target}" "${holder_pid}"
      exec 9>&- 2>/dev/null || true
      return 3
    fi
  fi

  # Record holder pid for stale detection.
  printf '%s\n' "$$" > "${path}"

  # Register unlock on EXIT if trap::register exists (P1-T6), otherwise direct trap.
  if declare -f trap::register >/dev/null 2>&1; then
    trap::register "state_unlock_${target}" "state::unlock '${target}'"
  else
    trap 'state::unlock '"${target}" EXIT
  fi

  return 0
}

# state::unlock <target> — release the deployment lock.
state::unlock() {
  local target="$1" path
  path="$(state::lock_path "${target}")"
  exec 9>&- 2>/dev/null || true
  rm -f "${path}"
}
