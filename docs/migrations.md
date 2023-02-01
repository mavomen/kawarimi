# Migrations

Kawarimi supports database schema migrations coordinated with application
releases using the expand/contract pattern. Migrations are run as external
commands configured per target; kawarimi orchestrates *when* they run relative
to traffic shifts and promotion.

## Pattern

| Phase | When it runs | Purpose |
|-------|--------------|---------|
| **expand** | Before any traffic shifts (during deploy) | Add backward-compatible columns/tables so old and new code coexist |
| **contract** | After full promotion (via `kawarimi migrate`) | Remove old columns/tables once the new version is the only one serving traffic |

Expand runs automatically as part of `deploy` (both blue-green and canary
strategies call `migrate::expand` before shifting traffic). Contract is *not*
automatic — you run it explicitly once you are confident the new version is
stable:

```bash
kawarimi migrate --target web
```

If expand fails, the deploy aborts before traffic moves, and the automatic
rollback hook restores the previous version. Contract runs only on a promoted
target; attempting it earlier exits with an error.

## Config keys

| Key | Meaning |
|-----|---------|
| `MIGRATE_EXPAND_CMD` | Command to run before traffic shifts |
| `MIGRATE_CONTRACT_CMD` | Command to run after promotion (via `migrate`) |
| `MIGRATE_PRE_HOOK_CMD` | Optional command to run before expand |

Example (`config/kawarimi.conf`):

```ini
[TARGET web]
DRIVER=plain
MIGRATE_EXPAND_CMD=psql -f migrations/001_expand.sql
MIGRATE_CONTRACT_CMD=psql -f migrations/001_contract.sql
MIGRATE_PRE_HOOK_CMD=psql -c "BEGIN;"
```

Environment variables override file values (`KAWARIMI_WEB_MIGRATE_EXPAND_CMD`,
etc.), consistent with all other config keys.

## CLI usage

```bash
kawarimi migrate --target web
```

`migrate` requires the target to be in `promoted` or `observing` phase
(after a successful deploy). It runs `migrate::contract` and exits non-zero
if the contract command fails.

## Rollback interaction

If a deploy fails before or during traffic shift, expand has already run but
contract never does — the old schema remains compatible because expand only
adds. No automatic contract-on-rollback is performed, since contract is
destructive and should remain an explicit, reviewed step.
