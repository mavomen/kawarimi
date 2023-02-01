# kawarimi

Zero-downtime deployment orchestrator for blue-green and canary releases
across Kubernetes, Docker Swarm, and plain servers. Written in pure Bash.

Drivers handle the platform calls (`kubectl`, `docker`, `nginx`, `ssh`);
strategies drive the rollout, and health gates trigger automatic rollback
on failure so traffic never lands on a broken version.

## Quick start

```bash
kawarimi deploy   --strategy bluegreen --version v1.2.3 --target webapp
kawarimi promote  --strategy canary    --target webapp
kawarimi status   --target webapp --json
kawarimi rollback --strategy bluegreen --target webapp
```

## Commands

| Command                                                                               | Purpose                            |
| ------------------------------------------------------------------------------------- | ---------------------------------- |
| `deploy --strategy <bluegreen\|canary> --version <ver> [--target <name>] [--dry-run]` | Deploy a new version               |
| `promote --strategy <bluegreen\|canary> --target <name> [--dry-run]`                  | Advance/finish a canary            |
| `rollback --strategy <bluegreen\|canary> --target <name> [--dry-run]`                 | Restore the previous version       |
| `status --target <name> [--json]`                                                     | Show deployment status             |
| `compare --target <name> [--json]`                                                    | Compare old vs new version metrics |
| `config validate`                                                                     | Validate the deployment config     |
| `migrate --target <name>`                                                             | Run the contract migration phase   |

Global flags: `--help|-h`, `--version|-V`, `--dry-run`, `--target <name>`,
`--strategy <bluegreen\|canary>`, `--json`.

Exit codes: `0` success, `1` deployment failed and rolled back, `2` invalid
usage or config, `3` lock held by another deployment, `4` rollback failed.

## Examples

A runnable local demo (two containers behind nginx with a load loop) lives in
`examples/local-demo/`. See its README to run it.

## Documentation

- `docs/PRD.md` — requirements and phased roadmap
- `docs/driver-contract.md` — the six-function driver interface
- `docs/quickstart.md` — step-by-step first deploy
- `docs/architecture.md` — how drivers, strategies, and health gates fit together

## Status

Pre-release. See `docs/PRD.md` for requirements and the phased roadmap.
