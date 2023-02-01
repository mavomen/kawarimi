# Quickstart

Get a blue-green deploy running in minutes.

## 1. Copy the config

```bash
cp config/kawarimi.conf.example config/kawarimi.conf
```

Edit `config/kawarimi.conf` and set at least one `[TARGET <name>]` section with
`DRIVER` set to `k8s`, `swarm`, or `plain`.

## 2. Validate the config

```bash
kawarimi config validate
```

## 3. Deploy a new version

```bash
kawarimi deploy --strategy bluegreen --version v1.2.3 --target web
```

## 4. Check status

```bash
kawarimi status --target web --json
```

## 5. Roll back if anything looks wrong

```bash
kawarimi rollback --strategy bluegreen --target web
```

## Tips

- Add `--dry-run` to any command to print the planned actions without executing.
- Use `--strategy canary` with `promote` to advance a canary through its steps.
- Global flags (`--target`, `--strategy`, `--dry-run`, `--json`) work on every
  subcommand that accepts them.
