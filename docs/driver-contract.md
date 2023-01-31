# Driver contract

Every driver lives in `drivers/<name>.sh` and implements exactly six functions,
all namespaced with `driver::` and taking `<target>` first:

| Function | Purpose |
|---|---|
| `driver::deploy <target>` | Deploy new version on target |
| `driver::health <target>` | Run health check (delegates to `health::check`) |
| `driver::shift_traffic <target> <weight>` | Shift traffic weight (0-100) to new version |
| `driver::finalize <target>` | Mark deployment complete |
| `driver::rollback <target>` | Restore previous version |
| `driver::current_version <target>` | Print currently active version |

## Loader

`driver::load <name>` sources `drivers/<name>.sh`, verifies all six functions are
defined via `declare -f`, and exits 2 if the file is missing or any function is
absent. `bin/kawarimi` sources `lib/driver.sh` so subcommands can call
`driver::load` before dispatching.

## Plain driver config keys

| Key | Default | Meaning |
|---|---|---|
| `PLAIN_START_COMMAND` | — | Command to start a new instance |
| `PLAIN_STOP_COMMAND` | — | Command to stop the previous instance |
| `PLAIN_VERSION_COMMAND` | — | Command to print the active version |
| `NGINX_CONFIG_PATH` | `<tmp>/kawarimi-<target>.upstream.conf` | Path to nginx upstream config |
| `NGINX_UPSTREAM_NAME` | `kawarimi_backend` | Name of the nginx upstream block |
| `PLAIN_OLD_SERVER` | `127.0.0.1:8081` | Old version server address |
| `PLAIN_NEW_SERVER` | `127.0.0.1:8082` | New version server address |

## Kubernetes driver config keys

| Key | Default | Meaning |
|---|---|---|
| `K8S_NAMESPACE` | `default` | Kubernetes namespace |
| `K8S_DEPLOYMENT` | — | stable Deployment name |
| `K8S_DEPLOYMENT_CANARY` | — | canary Deployment name |
| `K8S_SERVICE` | — | Service name |
| `K8S_CONTAINER` | — | container name |
| `K8S_IMAGE_STABLE` | — | stable image |
| `K8S_IMAGE_CANARY` | — | canary image |
| `K8S_REPLICAS` | `3` | total replica count for canary scaling |

The Kubernetes driver supports both blue-green and canary strategies. For
blue-green, traffic is shifted by patching the Service selector between
`version:stable` and `version:canary`. For canary, traffic is shifted by
scaling the stable and canary Deployments by replica ratio.

## Docker Swarm driver config keys

| Key | Default | Meaning |
|---|---|---|
| `SWARM_SERVICE_STABLE` | — | stable service name |
| `SWARM_SERVICE_CANARY` | — | canary service name |
| `SWARM_SERVICE_PROXY` | — | path to proxy (nginx) upstream config |
| `SWARM_REPLICAS_STABLE` | `3` | stable service replicas |
| `SWARM_REPLICAS_CANARY` | `3` | canary service replicas |
| `SWARM_IMAGE_STABLE` | — | stable image |
| `SWARM_IMAGE_CANARY` | — | canary image |
| `SWARM_PROXY_RELOAD_CMD` | — | optional command to reload the proxy |

The Swarm driver shifts traffic by rewriting weighted upstream config for the
proxy and reloading it via `SWARM_PROXY_RELOAD_CMD`.

## HAProxy (P3-T5 — explicitly deferred)

HAProxy support is **deferred** and not implemented in v1 of the plain driver.
The plain driver targets nginx only (`nginx -t` validation, graceful `nginx -s
reload`, weighted upstream blocks). HAProxy can be added later as a second
upstream renderer behind the same `driver::shift_traffic` contract without
changing strategies. The open question in PRD.md §15 ("Is HAProxy support
required in v1, or is nginx enough for the plain driver?") is answered: nginx
is enough for v1.
