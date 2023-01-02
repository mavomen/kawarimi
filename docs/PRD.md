# Kawarimi (変わり身) — Product Requirements Document

**Status:** Draft v0.1
**Target baseline:** January 2025 toolchain
**Implementation language:** Bash only

## 1. Summary

Kawarimi is a command-line deployment orchestrator that ships new versions of a service with zero downtime. It automates blue-green and canary releases, verifies health before and during traffic shifts, rolls back automatically on failure, coordinates database migrations, and integrates with feature flags. It targets Kubernetes, Docker Swarm, and plain servers through a common driver interface.

The name refers to the ninja substitution technique: the old version is swapped out for the new one without anyone noticing.

## 2. Problem

Teams without a full delivery platform deploy by hand or with brittle scripts. Releases cause brief outages, rollbacks are manual and slow, migrations are run ad hoc, and there is no consistent comparison between the old and new versions. Existing tools are heavy, tied to one platform, or require a control plane. Kawarimi offers a small, dependency-light alternative that runs wherever Bash does.

## 3. Goals

1. Zero dropped requests during a deployment under normal operation.
2. One CLI and one config format across Kubernetes, Swarm, and plain servers.
3. Automatic, verifiable rollback when health or metric gates fail.
4. Safe coordination of schema migrations with application releases.
5. Run with only standard Unix tools plus the target platform's CLI.

## 4. Non-Goals

- No web UI, daemon, or persistent control plane.
- No building images or artifacts. Kawarimi deploys what already exists.
- No full service mesh features (mTLS, request-level routing rules).
- No statistical significance testing. Gates use fixed thresholds.
- No multi-region or multi-cluster orchestration in v1.

## 5. Users

- **Solo developers and small teams** running services on VMs or a small cluster.
- **Platform engineers** who want a scriptable release step inside an existing CI pipeline.

## 6. Dependencies and Constraints

- Required: `bash` 4.4+ (developed on 5.2), `curl`, `jq` 1.7.1, `awk`, `sed`, `flock`.
- Per target: `kubectl` 1.32, `docker` 27.x, `nginx` 1.26+ or `haproxy` 3.0+, `ssh`.
- Testing: `bats-core` 1.11, `shellcheck` 0.10.
- No other runtimes. All state is local files or the target platform itself.

## 7. CLI Surface

```text
kawarimi deploy   --strategy <bluegreen|canary> --version <ref> [--target <name>] [--dry-run]
kawarimi promote  [--target <name>]            # advance or finish an in-progress canary
kawarimi rollback [--target <name>]            # restore previous version
kawarimi status   [--target <name>] [--json]
kawarimi compare  [--target <name>]            # old vs new metrics
kawarimi config   validate
kawarimi --help | --version
```

Exit codes: `0` success, `1` deployment failed and was rolled back, `2` invalid usage or config, `3` lock held by another deployment, `4` rollback itself failed (manual intervention required).

## 8. Functional Requirements

### 8.1 Traffic Splitting

- **FR-1.** Blue-green: bring up the new version beside the old one, verify it, then switch 100% of traffic atomically.
- **FR-2.** Canary: shift traffic in configurable steps (default `5 25 50 100`), pausing at each step for a hold period and gate evaluation.
- **FR-3.** Each driver implements splitting natively:
  - *plain:* regenerate nginx or HAProxy upstream weights, validate config, reload gracefully.
  - *k8s:* patch service selectors (blue-green) or scale stable and canary Deployments by replica ratio (canary).
  - *swarm:* weighted proxy config or `docker service update` with rolling parameters.
- **FR-4.** The previous version stays running and routable until the new version is promoted and a configurable drain period has passed.

### 8.2 Health Verification

- **FR-5.** Before any traffic reaches the new version, it must pass N consecutive health checks (default 3) within a timeout.
- **FR-6.** Health checks support HTTP status and optional body match, with configurable path, interval, timeout, and retries.
- **FR-7.** Health is re-checked after each traffic step and for a configurable observation window after full promotion.

### 8.3 Automatic Rollback

- **FR-8.** Any failed gate (health, metric threshold, migration, timeout) or interrupt (`SIGINT`, `SIGTERM`) triggers rollback via `trap`.
- **FR-9.** Rollback restores traffic to the previous version first, then removes or scales down the failed version.
- **FR-10.** Rollback is idempotent: running it twice leaves the system in the same state.
- **FR-11.** Every rollback records its reason and timestamp in the deployment state and log.

### 8.4 Database Migration Coordination

- **FR-12.** A configurable migration command runs before traffic shifts, under the deployment lock.
- **FR-13.** Migrations must follow the expand/contract pattern. Kawarimi enforces ordering, not schema correctness:
  - *expand* migrations run before the new version receives traffic;
  - *contract* migrations run only after full promotion and observation, via a separate explicit step.
- **FR-14.** A failed expand migration aborts the deployment before any traffic changes.
- **FR-15.** Optional pre-migration hook (for example a backup) and a documented down-migration hook, which Kawarimi never runs automatically on contract steps.

### 8.5 Feature Flag Integration

- **FR-16.** Flags can be read and set through a pluggable provider: a local flag file, or a REST provider called with `curl` and `jq`.
- **FR-17.** A deployment may declare flags to enable at specific canary steps and flags to force off on rollback.
- **FR-18.** Flag changes are recorded in deployment state so rollback can restore previous values.

### 8.6 Metrics and Comparison

- **FR-19.** Metrics are queried from Prometheus-compatible HTTP APIs. Metrics are optional; deployments without a metrics source rely on health gates only.
- **FR-20.** Gates are threshold-based, evaluated for the new version and optionally relative to the old one:
  - error rate above X%;
  - p95 latency above Y ms;
  - new version worse than old by more than Z%.
- **FR-21.** `kawarimi compare` prints a side-by-side table (and `--json`) of old versus new for the latest or in-progress deployment.

### 8.7 Platform Support

- **FR-22.** All platform logic lives in `drivers/`. Strategies call only the driver contract:

```text
driver::deploy         <version>
driver::health         <version>
driver::shift_traffic  <old_weight> <new_weight>
driver::finalize       <version>
driver::rollback
driver::current_version
```

- **FR-23.** Adding a new platform requires only a new driver file and no changes to strategies.

### 8.8 Locking and State

- **FR-24.** One deployment per target at a time, enforced with `flock`. A second attempt exits with code 3.
- **FR-25.** Deployment state is a JSON file per target, edited with `jq`, written atomically (temp file plus rename).
- **FR-26.** State is sufficient to resume reporting after a crash and to roll back from a half-finished deployment.

Minimum state fields:

```json
{
  "target": "web",
  "strategy": "canary",
  "phase": "canary_step",
  "previous_version": "1.4.2",
  "new_version": "1.5.0",
  "weights": { "old": 75, "new": 25 },
  "started_at": "2025-01-14T10:02:11Z",
  "migrations": { "expand": "done", "contract": "pending" },
  "flags": [{ "name": "new-checkout", "previous": false, "current": true }],
  "result": null,
  "rollback_reason": null
}
```

Phases: `preparing`, `verifying`, `shifting`, `canary_step`, `observing`, `promoted`, `rolling_back`, `rolled_back`, `failed`.

## 9. Configuration

A single shell-sourced or key-value file (`config/kawarimi.conf`) with per-target sections. Environment variables override file values. Secrets are never stored in the config; they are read from the environment.

Key settings:

```text
TARGET_NAME, DRIVER (k8s|swarm|plain)
HEALTH_PATH, HEALTH_INTERVAL, HEALTH_RETRIES, HEALTH_TIMEOUT
CANARY_STEPS="5 25 50 100", CANARY_HOLD_SECONDS
DRAIN_SECONDS, OBSERVE_SECONDS
MIGRATE_CMD, MIGRATE_PRE_HOOK
FLAG_PROVIDER (file|rest), FLAG_ENDPOINT
METRICS_URL, MAX_ERROR_RATE, MAX_P95_MS, MAX_REGRESSION_PCT
```

`kawarimi config validate` must catch missing or inconsistent values before any deployment starts.

## 10. Non-Functional Requirements

- **Reliability:** a failed or interrupted deployment never leaves traffic on an unverified version.
- **Safety:** `--dry-run` prints every action without executing platform commands.
- **Observability:** structured, leveled log lines to stderr, plus a per-deployment log file. Machine-readable output via `--json` on `status` and `compare`.
- **Portability:** runs on Linux and macOS (with Bash 4.4+ installed).
- **Performance:** orchestration overhead under 1 second per step, excluding waits.
- **Quality:** zero `shellcheck` warnings; every library function and strategy covered by `bats` tests using mocked platform CLIs.

## 11. Architecture

```text
bin/kawarimi ──> strategies/{bluegreen,canary}.sh
                       │
                       ├──> lib/{log,config,state,health,metrics,migrate,flags}.sh
                       └──> drivers/{k8s,swarm,plain}.sh
```

Strategies own the sequence of steps and the rollback decisions. Drivers own platform commands. Libraries own cross-cutting concerns. Nothing in a strategy calls `kubectl`, `docker`, or `nginx` directly.

## 12. Milestones

| # | Milestone | Outcome |
|---|-----------|---------|
| M1 | Foundations | CLI skeleton, logging, config loading, state, locking |
| M2 | Health | Health check library with tests |
| M3 | Plain driver | nginx upstream swap, local demo with two containers |
| M4 | Blue-green | Full strategy with automatic rollback |
| M5 | Canary | Stepped weights with health and metric gates |
| M6 | Migrations and flags | Expand/contract coordination, flag providers |
| M7 | Platform drivers | Kubernetes and Swarm drivers |
| M8 | Hardening | Compare command, docs, full test pass, demo |

## 13. Acceptance Criteria

1. A blue-green deploy against the local demo drops zero requests, verified by a load loop running throughout.
2. Killing the new version mid-canary triggers rollback and traffic returns to 100% old within the configured timeout.
3. A failing expand migration aborts before any traffic shift.
4. A second concurrent deploy to the same target exits with code 3 and changes nothing.
5. `--dry-run` produces a complete action plan and executes no platform commands.
6. The same strategy file runs unchanged on all three drivers.
7. `shellcheck` is clean and the `bats` suite passes.

## 14. Risks and Mitigations

| Risk | Mitigation |
|------|------------|
| Bash state handling is fragile | JSON state via `jq`, atomic writes, `flock`, thorough tests |
| Platform CLI behavior drifts | Mock-based tests plus a driver contract; pin baseline versions in docs |
| Rollback itself fails | Distinct exit code 4, state preserved, clear manual recovery steps in docs |
| Metric gates cause false rollbacks | Hold periods, minimum sample sizes, and configurable thresholds |
| Migration breaks the old version | Enforce expand/contract ordering and document compatibility rules |

## 15. Open Questions

- Should canary support header or cookie-based routing on plain servers, or weights only in v1?
- Which flag providers beyond file and generic REST are worth first-class support?
- Is HAProxy support required in v1, or is nginx enough for the plain driver?

