# Epguides API — Kubernetes Helm Deployment Design

## Overview

Deploy the Epguides API and its Redis cache to a local k3s cluster using a custom Helm chart, with images pushed to `registry.bartram.org`.

## Decisions

| Decision | Choice | Rationale |
|----------|--------|-----------|
| K8s distribution | k3s (existing cluster) | Already running locally |
| Packaging | Helm chart | Matches myfeeder and gitops-deploy conventions |
| Image registry | `registry.bartram.org` | Existing private registry |
| External access | MetalLB LoadBalancer | Consistent with all other services in the cluster |
| Secrets management | Inline env vars in manifests | Local cluster, keep it simple |
| Redis persistence | None (`emptyDir`) | Pure LRU cache, no data durability needed |
| Namespace | `epguides` | Dedicated namespace |

## Helm Chart Structure

```
helm/epguides/
├── .helmignore
├── Chart.yaml
├── values.yaml
├── templates/
│   ├── _helpers.tpl
│   ├── app-deployment.yaml
│   ├── app-service.yaml
│   ├── app-configmap.yaml
│   ├── app-secret.yaml
│   ├── redis-deployment.yaml
│   └── redis-service.yaml
```

Follows the same structure as `../myfeeder/helm/myfeeder/`. Namespace creation is handled by `helm upgrade --install --create-namespace` rather than a template, avoiding "namespace already exists" errors on re-install.

## Components

### App Deployment (`app-deployment.yaml`)

- **Image:** `registry.bartram.org/epguides-api:<tag>`
- **Replicas:** 1 (configurable via `values.yaml`)
- **Port:** 3000
- **Command:** Full uvicorn command matching production flags:
  ```
  uvicorn app.main:app --host 0.0.0.0 --port 3000
    --workers <configurable, default 2 for local>
    --loop uvloop --http httptools
    --timeout-keep-alive 30 --timeout-graceful-shutdown 30
    --limit-concurrency 500 --backlog 1024
    --log-level warning
  ```
- **Resources:**
  - Requests: 250m CPU, 256Mi memory
  - Limits: 1 CPU, 512Mi memory
- **Environment (ConfigMap):** `REDIS_HOST`, `REDIS_PORT`, `LOG_LEVEL`, `API_BASE_URL`, `LOG_REQUESTS`, `LLM_ENABLED`, `LOG_FORMAT`, `LLM_API_URL`, `CACHE_TTL_SECONDS`, `GIT_SHA`, `SENTRY_ENVIRONMENT`, `SENTRY_TRACES_SAMPLE_RATE`
- **Environment (Secret):** `LLM_API_KEY`, `SENTRY_DSN` (mapped from secret keys `llm-api-key` -> env `LLM_API_KEY`, `sentry-dsn` -> env `SENTRY_DSN` via `valueFrom.secretKeyRef` in the deployment)
- **Init container:** Waits for Redis to be ready before starting the app (same pattern as myfeeder's wait-for-postgres)
- **Probes:**
  - Startup: HTTP GET `/health`, initialDelaySeconds 10, periodSeconds 5, failureThreshold 30
  - Readiness: HTTP GET `/health`, periodSeconds 10
  - Liveness: HTTP GET `/health`, periodSeconds 30, failureThreshold 5
- **Security context:**
  - `runAsNonRoot: true` (Dockerfile creates `appuser` UID 1000)
  - `readOnlyRootFilesystem: true`
  - `allowPrivilegeEscalation: false`
  - `/tmp` mounted as `emptyDir`

### Redis Deployment (`redis-deployment.yaml`)

- **Image:** `redis:7.4` (pinned to patch series to avoid stale floating tags; `pullPolicy: IfNotPresent`)
- **Replicas:** 1
- **Command:** `redis-server --maxmemory 512mb --maxmemory-policy allkeys-lru --save "" --appendonly no` (deliberately scaled down from production's 3GB to suit local k3s resource constraints; production also sets `--io-threads`, `--tcp-backlog`, `--tcp-keepalive` which are omitted here as unnecessary for a single-pod local deployment)
- **Storage:** `emptyDir` (cache-only, no persistence)
- **Resources:**
  - Requests: 64Mi memory, 100m CPU
  - Limits: 512Mi memory, 500m CPU
- **Health check:** `redis-cli ping`
- **Security context:**
  - `runAsNonRoot` is intentionally NOT set — the stock `redis:7` image runs as root and requires `SETUID`/`SETGID` capabilities for user switching
  - `readOnlyRootFilesystem: true`
  - `allowPrivilegeEscalation: false`
  - `capabilities: drop ALL, add SETUID, add SETGID` (matches docker-compose.prod.yml)
  - `/tmp` and `/data` mounted as `emptyDir`

### App Service (`app-service.yaml`)

- **Type:** `LoadBalancer`
- **Port:** 80 (external) -> 3000 (target)
- **Annotation:** `metallb.universe.tf/loadBalancerIPs` set via `values.yaml`

### Redis Service (`redis-service.yaml`)

- **Type:** `ClusterIP` (internal only)
- **Port:** 6379

### ConfigMap (`app-configmap.yaml`)

Non-sensitive environment variables:

```yaml
REDIS_HOST: "<release>-redis"
REDIS_PORT: "6379"
LOG_LEVEL: "INFO"
API_BASE_URL: "http://epguides.local"
LOG_REQUESTS: "true"
LLM_ENABLED: "false"
LLM_API_URL: ""
LOG_FORMAT: "json"
CACHE_TTL_SECONDS: "604800"
GIT_SHA: ""
SENTRY_ENVIRONMENT: "k3s"
SENTRY_TRACES_SAMPLE_RATE: "0.1"
```

The following env vars from `.env.example` are intentionally omitted, relying on app defaults: `REDIS_DB` (0), `REDIS_PASSWORD` (none — local cluster, no auth), `HTTP_TIMEOUT_SECONDS` (5.0).

### Secret (`app-secret.yaml`)

Sensitive values only. Keys use kebab-case; the deployment maps them to UPPER_SNAKE_CASE env vars via `valueFrom.secretKeyRef`.

```yaml
stringData:
  llm-api-key: <from values>
  sentry-dsn: <from values>
```

## values.yaml Defaults

```yaml
nameOverride: ""
fullnameOverride: ""

app:
  image:
    repository: registry.bartram.org/epguides-api
    tag: latest
    pullPolicy: Always
  replicaCount: 1
  workers: 2
  service:
    type: LoadBalancer
    port: 80
    annotations:
      metallb.universe.tf/loadBalancerIPs: ""  # Set to an IP from your MetalLB pool
  resources:
    requests:
      cpu: 250m
      memory: 256Mi
    limits:
      cpu: "1"
      memory: 512Mi
  env:
    logLevel: INFO
    apiBaseUrl: "http://epguides.local"
    logRequests: "true"
    llmEnabled: "false"
    llmApiUrl: ""
    logFormat: "json"
    cacheTtlSeconds: "604800"
    gitSha: ""
    sentryEnvironment: "k3s"
    sentryTracesSampleRate: "0.1"

redis:
  image:
    repository: redis
    tag: "7.4"
    pullPolicy: IfNotPresent
  maxmemory: 512mb
  resources:
    requests:
      cpu: 100m
      memory: 64Mi
    limits:
      cpu: 500m
      memory: 512Mi

secrets:
  llmApiKey: ""
  sentryDsn: ""
```

## Build & Deploy Workflow

### Makefile Targets

| Target | Command | Description |
|--------|---------|-------------|
| `make docker-build` | `docker build -t registry.bartram.org/epguides-api:$(tag) .` | Build container image |
| `make docker-push` | `docker push registry.bartram.org/epguides-api:$(tag)` | Push to registry |
| `make k8s-deploy` | `helm upgrade --install epguides ./helm/epguides -n epguides --create-namespace` | Deploy to k3s |
| `make k8s-teardown` | `helm uninstall epguides -n epguides` | Remove from k3s |

### Deployment Sequence

1. `make docker-build` — builds image from existing Dockerfile
2. `make docker-push` — pushes to `registry.bartram.org`
3. `make k8s-deploy` — installs or upgrades the Helm release in the `epguides` namespace
4. Verify: `kubectl get pods -n epguides`, `kubectl get svc -n epguides`

## Data Flow

```
User -> MetalLB LB (port 80) -> App Service -> App Pod (port 3000)
                                                    |
                                                    v
                                              Redis Service (ClusterIP)
                                                    |
                                                    v
                                              Redis Pod (port 6379)
```

The app pod reaches Redis via the Helm-generated service name (`<release>-redis`), injected through the ConfigMap as `REDIS_HOST`.

## What Changes in Existing Code

**None.** The existing Dockerfile, application code, and configuration are all suitable as-is. The Helm chart is purely additive:

- New directory: `helm/epguides/` (chart files)
- Modified: `Makefile` (new targets for docker-build, docker-push, k8s-deploy, k8s-teardown)

## Testing the Deployment

1. `kubectl get pods -n epguides` — both pods Running
2. `kubectl logs -n epguides <app-pod>` — no errors
3. `curl http://<metallb-ip>/shows` — returns show list
4. `curl http://<metallb-ip>/shows/lostinspace` — returns show detail (verifies Redis caching)
