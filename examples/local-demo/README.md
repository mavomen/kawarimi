# Local demo

Two containers (old and new versions) behind nginx, with a request loop that
counts successes and failures. Demonstrates a blue-green traffic shift.

## Prerequisites

- `docker`
- `nginx`
- `curl`

## Run

```bash
./examples/local-demo/run-demo.sh [request_count]
```

The script builds the demo image, starts both containers, launches nginx on port
8080, then runs the load loop. It exits 0 if every request succeeds, 1
otherwise. Containers and nginx are cleaned up automatically on exit.

## What it shows

- Old version (`VERSION=1.0.0`) on port 8081
- New version (`VERSION=2.0.0`) on port 8082
- Nginx upstream splitting traffic between them

Replace the nginx upstream weights (or use `kawarimi` against a `plain`
driver target) to shift traffic from old to new.
