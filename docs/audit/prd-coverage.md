# PRD Implementation Audit

Audit of Kawarimi against the functional requirements in `docs/PRD.md` (FR-1 through FR-21).

Each requirement is classified as:

| Classification | Meaning |
|---|---|
| **IMPLEMENTED** | Fully implemented in source code with test coverage. |
| **PARTIAL** | Partially implemented; infrastructure exists but a key behavior is missing or incomplete. |
| **PLANNED** | Designed in docs but not yet implemented. |
| **UNSUPPORTED** | Not implemented; no code or test exists. |

## Requirement Coverage Matrix

| FR | Requirement (summary) | Classification | Evidence (source) | Test coverage |
|---|---|---|---|---|
| FR-1 | Blue-green: bring up new version beside old, verify, then switch 100% traffic atomically | IMPLEMENTED | `strategies/bluegreen.sh:11-60`, phase flow preparing→verifying→shifting→observing→promoted, `driver::shift_traffic "${target}" 100` at line 47 | `test/strategies/bluegreen.bats` |
| FR-2 | Canary: shift traffic in configurable steps (default `5 25 50 100`), pausing at each step for hold period and gate evaluation | IMPLEMENTED | `strategies/canary.sh:11-88`, reads `CANARY_STEPS` (default `5 25 50 100` via `lib/config.sh:67`), loops steps with `sleep "${hold_seconds}"`, runs `health::gate` and `metrics::gate` per step | `test/strategies/canary.bats` |
| FR-3 | Each driver implements splitting natively: plain (nginx/HAProxy weights), k8s (service selectors / replica ratio), swarm (weighted proxy config) | IMPLEMENTED | `drivers/plain.sh` (nginx upstream weights), `drivers/haproxy.sh` (HAProxy backend weights), `drivers/k8s.sh` (service selector patch + replica scaling), `drivers/swarm.sh` (weighted proxy config) | `test/drivers/plain.bats`, `test/drivers/haproxy.bats`, `test/drivers/k8s.bats`, `test/drivers/swarm.bats` |
| FR-4 | Previous version stays running and routable until new version is promoted and drain period has passed | IMPLEMENTED | `strategies/bluegreen.sh:47-50` (100% shift then `DRAIN_SECONDS` drain before promote), `strategies/canary.sh` (old version keeps weight > 0 until final step) | `test/strategies/bluegreen.bats`, `test/strategies/canary.bats` |
| FR-5 | Before any traffic reaches new version, it must pass N consecutive health checks (default 3) within a timeout | IMPLEMENTED | `lib/health.sh:69-118` `health::gate` requires N consecutive passes (default 3) within deadline; called in bluegreen at line 54 and canary at line 55 | `test/lib/health.bats` |
| FR-6 | Health checks support HTTP status and optional body match, with configurable path, interval, timeout, retries | IMPLEMENTED | `lib/health.sh:176-229` `health::check` uses curl with `--connect-timeout`/`--max-time`, expected status code, optional `grep -qF` body match; config keys `HEALTH_URL`, `HEALTH_EXPECTED_STATUS`, `HEALTH_EXPECTED_BODY`, `HEALTH_TIMEOUT`, `HEALTH_RETRIES`, `HEALTH_INTERVAL` | `test/lib/health.bats` |
| FR-7 | Health is re-checked after each traffic step and for a configurable observation window after full promotion | IMPLEMENTED | Canary: `health::gate` after each step (`strategies/canary.sh:55`); `health::observe` for observation window (`strategies/canary.sh:82`, `lib/health.sh:138-174`); Blue-green: `health::gate` after shift (`strategies/bluegreen.sh:54`) | `test/lib/health.bats` |
| FR-8 | Any failed gate or interrupt (`SIGINT`, `SIGTERM`) triggers rollback via `trap` | IMPLEMENTED | `lib/trap.sh` central EXIT/INT/TERM trap; strategies register rollback hooks via `trap::register` (bluegreen line 17, canary line 19); failed gates cause non-zero exit → trap fires rollback | `test/lib/trap.bats`, `test/strategies/canary-kill-rollback.bats` |
| FR-9 | Rollback restores traffic to previous version first, then removes or scales down the failed version | IMPLEMENTED | `drivers/plain.sh:206-218` (shift weight 0), `drivers/haproxy.sh:216-228` (shift weight 0), `drivers/k8s.sh:211-242` (patch service to stable / scale canary to 0), `drivers/swarm.sh:208-220` (shift weight 0) | `test/drivers/plain.bats`, `test/drivers/haproxy.bats`, `test/drivers/k8s.bats`, `test/drivers/swarm.bats` |
| FR-10 | Rollback is idempotent: running it twice leaves system in same state | IMPLEMENTED | `strategies/bluegreen.sh:67-70` returns 0 early if phase is "promoted"; `strategies/canary.sh:95-98` same | `test/strategies/bluegreen.bats`, `test/strategies/canary.bats` |
| FR-11 | Every rollback records its reason and timestamp in deployment state and log | PARTIAL | `strategies/bluegreen.sh:72-78` records `rollback_reason` in state and logs reason; `strategies/canary.sh:94-106` same. **No `rollback_timestamp` field is recorded in state.** | `test/strategies/bluegreen.bats`, `test/strategies/canary.bats` |
| FR-12 | Configurable migration command runs before traffic shifts, under deployment lock | PARTIAL | `migrate::expand` runs before `driver::shift_traffic` in both strategies (bluegreen line 28, canary line 35). **`state::lock` is not invoked anywhere in the deploy flow** — lock infrastructure exists (`lib/state.sh:140-190`) but is not wired into `cli::cmd_deploy` or `strategy::deploy`. | `test/lib/migrate.bats`, `test/lib/lock.bats` |
| FR-13 | Migrations follow expand/contract pattern: expand before traffic shifts, contract only after promotion via explicit step | IMPLEMENTED | `lib/migrate.sh:34-68` expand/contract separation; `cli::cmd_migrate` gates on `promoted|observing` phase (`bin/kawarimi:606-614`); `migrate::expand` called before traffic shift in both strategies | `test/lib/migrate.bats`, `test/strategies/migration-abort.bats` |
| FR-14 | Failed expand migration aborts deployment before any traffic changes | IMPLEMENTED | `migrate::expand` returns non-zero on command failure (`lib/migrate.sh:50`); `set -euo pipefail` causes script exit → trap rollback fires before any traffic shift | `test/strategies/migration-abort.bats` |
| FR-15 | Optional pre-migration hook and down-migration hook; Kawarimi never runs contract automatically | IMPLEMENTED | `migrate::expand` runs `MIGRATE_PRE_HOOK_CMD` before expand (`lib/migrate.sh:39-43`); contract runs only via explicit `kawarimi migrate` command (`bin/kawarimi:570-615`), never automatic | `test/lib/migrate.bats` |
| FR-16 | Flags read/set via pluggable provider: local flag file or REST provider | IMPLEMENTED | `lib/flags.sh` `flags::get`/`flags::set` with `file` and `rest` providers (`flags.sh:149-183`) | `test/lib/flags.bats` |
| FR-17 | Deployment may declare flags to enable at specific canary steps and force off on rollback | IMPLEMENTED | Canary enables flags at configured step (`strategies/canary.sh:60-75`, `FLAG_ENABLE_AT_STEP`); both strategies disable flags on rollback (`FLAG_DISABLE_ON_ROLLBACK`, bluegreen line 83-88, canary line 110-116) | `test/lib/flags.bats`, `test/strategies/canary.bats` |
| FR-18 | Flag changes recorded in deployment state so rollback can restore previous values | IMPLEMENTED | State stores `flags` array with `{name, previous, current}` (bluegreen line 39, canary line 68); rollback restores via `flags::set` | `test/lib/flags.bats`, `test/strategies/canary.bats` |
| FR-19 | Metrics queried from Prometheus-compatible HTTP APIs; optional; deployments without metrics source rely on health gates only | IMPLEMENTED | `lib/metrics.sh` queries Prometheus instant query API via curl + jq; `metrics::gate` skips if `METRICS_URL` not configured (`metrics.sh:133-136`) | `test/lib/metrics.bats`, `test/lib/metrics_gate.bats` |
| FR-20 | Gates are threshold-based, evaluated for new version and optionally relative to old one | IMPLEMENTED | `lib/metrics.sh:125-191` `metrics::gate` checks error rate and p95 against absolute thresholds, and regression against old values stored in state (`metrics.old_error_rate`, `metrics.old_p95`) | `test/lib/metrics_gate.bats` |
| FR-21 | `kawarimi compare` prints side-by-side table and `--json` | IMPLEMENTED | `bin/kawarimi:494-560` `cli::cmd_compare` prints formatted table and `jq -n` JSON output | `test/strategies/compare.bats` |

## Summary

| Classification | Count | FR IDs |
|---|---|---|
| IMPLEMENTED | 19 | FR-1, FR-2, FR-3, FR-4, FR-5, FR-6, FR-7, FR-8, FR-9, FR-10, FR-13, FR-14, FR-15, FR-16, FR-17, FR-18, FR-19, FR-20, FR-21 |
| PARTIAL | 2 | FR-11 (rollback timestamp missing), FR-12 (lock not wired into deploy flow) |
| PLANNED | 0 | — |
| UNSUPPORTED | 0 | — |

## Gaps and Recommended Next Tasks

1. **FR-11 — Rollback timestamp not recorded.**
   - State stores `rollback_reason` but no `rollback_timestamp`.
   - Recommended: add `rollback_timestamp` field to state when rollback occurs in both strategies.

2. **FR-12 — Deployment lock not enforced in deploy flow.**
   - `state::lock`/`state::unlock` exist in `lib/state.sh` but are never called from `cli::cmd_deploy` or `strategy::deploy`. A second concurrent deploy would not exit with code 3.
   - Recommended: wire `state::lock` into `cli::cmd_deploy` (or `strategy::deploy`) before migration/traffic operations, with `state::unlock` registered via trap.

## Methodology

This audit was performed by reading all source files (`bin/kawarimi`, `lib/*.sh`, `drivers/*.sh`, `strategies/*.sh`) and cross-referencing against `docs/PRD.md` sections 8.1–8.8 (FR-1 through FR-21). Each classification includes a file:line evidence reference. No source code was modified; this is a documentation-only audit.

## Related Documents

- `docs/PRD.md` — requirements and phased roadmap
- `docs/architecture.md` — layers, data flow, state, exit codes
- `docs/driver-contract.md` — six-function driver interface
- `docs/migrations.md` — expand/contract migration pattern
- `docs/quickstart.md` — step-by-step first deploy
- `README.md` — CLI reference
