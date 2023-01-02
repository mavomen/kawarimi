# kawarimi

Zero-downtime deployment orchestrator for blue-green and canary releases
across Kubernetes, Docker Swarm, and plain servers. Written in pure Bash.

## CLI surface

```
kawarimi deploy   --strategy <bluegreen|canary> --version  [--target <name>] [--dry-run]
kawarimi promote  [--target <name>]
kawarimi rollback [--target <name>]
kawarimi status   [--target <name>] [--json]
kawarimi compare  [--target <name>]
kawarimi config   validate
kawarimi --help | --version
```

Exit codes: `0` success, `1` deployment failed and rolled back, `2` invalid
usage or config, `3` lock held, `4` rollback failed.

## Status

Pre-release. See `docs/PRD.md` for requirements and `TODO.md` for the phased
roadmap (local only).
