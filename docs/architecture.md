# Architecture

Kawarimi is a zero-downtime deployment orchestrator written in pure Bash. It
splits concerns into three layers: the CLI, drivers, and strategies.

## Layers

**CLI (`bin/kawarimi`)** — parses subcommands and global flags, loads config,
validates, and dispatches to a strategy. It owns exit codes, locking, and the
central trap that rolls back automatically on failure.

**Drivers (`drivers/*.sh`)** — make platform calls only (`kubectl`, `docker`,
`nginx`, `ssh`). Every driver implements the same six-function contract:

- `driver::deploy` — deploy the new version
- `driver::health` — run a health check
- `driver::shift_traffic` — shift traffic weight to the new version
- `driver::finalize` — mark the deployment complete
- `driver::rollback` — restore the previous version
- `driver::current_version` — print the active version

**Strategies (`strategies/*.sh`)** — drive the rollout without calling platform
CLIs directly. `bluegreen` flips all traffic at once; `canary` steps weight up
gradually with health gates between steps.

## Data flow

```
cli::deploy
  └─ config::validate
  └─ driver::load
  └─ strategy::load
  └─ strategy::deploy
       ├─ driver::deploy
       ├─ health::gate (after each step)
       └─ driver::shift_traffic
```

A failed health check triggers the trap, which runs rollback and leaves traffic
on the previous version.

## State

State lives in per-target JSON files under the state directory, manipulated with
`jq`, guarded by `flock`, and written atomically (temp file plus rename).

## Exit codes

| Code | Meaning |
|------|---------|
| 0 | Success |
| 1 | Deployment failed, rolled back |
| 2 | Invalid usage or config |
| 3 | Lock held by another deployment |
| 4 | Rollback failed (manual intervention required) |
