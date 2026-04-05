# Kubernetes Helm Deployment Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deploy the Epguides API and Redis cache to a local k3s cluster via a Helm chart pushed to `registry.bartram.org`.

**Architecture:** Custom Helm chart with two deployments (FastAPI app + Redis), a LoadBalancer service with MetalLB for external access, and a ClusterIP service for internal Redis. Environment config split between ConfigMap (non-sensitive) and Secret (API keys). Follows the myfeeder chart conventions exactly.

**Tech Stack:** Helm 3, Kubernetes (k3s), Docker, MetalLB, Redis 7.4

**Spec:** `docs/superpowers/specs/2026-04-05-k8s-helm-deployment-design.md`

---

## File Map

| Action | File | Purpose |
|--------|------|---------|
| Create | `helm/epguides/.helmignore` | Exclude secrets and git files from chart packaging |
| Create | `helm/epguides/Chart.yaml` | Chart metadata |
| Create | `helm/epguides/values.yaml` | Default configuration values |
| Create | `helm/epguides/templates/_helpers.tpl` | Name/label template helpers |
| Create | `helm/epguides/templates/redis-deployment.yaml` | Redis pod with LRU cache config |
| Create | `helm/epguides/templates/redis-service.yaml` | ClusterIP service for Redis |
| Create | `helm/epguides/templates/app-configmap.yaml` | Non-sensitive environment variables |
| Create | `helm/epguides/templates/app-secret.yaml` | Sensitive environment variables |
| Create | `helm/epguides/templates/app-deployment.yaml` | API pod with init container, probes, security |
| Create | `helm/epguides/templates/app-service.yaml` | LoadBalancer service with MetalLB |
| Modify | `Makefile` | Add docker-build, docker-push, k8s-deploy, k8s-teardown targets |

---

### Task 1: Chart Scaffolding

**Files:**
- Create: `helm/epguides/.helmignore`
- Create: `helm/epguides/Chart.yaml`
- Create: `helm/epguides/values.yaml`

- [ ] **Step 1: Create `.helmignore`**

```bash
mkdir -p helm/epguides/templates
```

Write `helm/epguides/.helmignore`:

```
values-secrets.yaml
.git
.gitignore
```

- [ ] **Step 2: Create `Chart.yaml`**

Write `helm/epguides/Chart.yaml`:

```yaml
apiVersion: v2
name: epguides
description: A Helm chart for Epguides API — TV show metadata REST API
type: application
version: 0.1.0
appVersion: "1.2.0"
```

- [ ] **Step 3: Create `values.yaml`**

Write `helm/epguides/values.yaml`:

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

- [ ] **Step 4: Validate chart structure**

Run: `helm lint helm/epguides`
Expected: passes (warnings about missing templates are OK at this stage)

- [ ] **Step 5: Commit**

```bash
git add helm/epguides/.helmignore helm/epguides/Chart.yaml helm/epguides/values.yaml
git commit -m "feat: add Helm chart scaffolding for k8s deployment"
```

---

### Task 2: Template Helpers

**Files:**
- Create: `helm/epguides/templates/_helpers.tpl`

- [ ] **Step 1: Create `_helpers.tpl`**

Write `helm/epguides/templates/_helpers.tpl`:

```tpl
{{/*
Expand the name of the chart.
*/}}
{{- define "epguides.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "epguides.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "epguides.labels" -}}
helm.sh/chart: {{ include "epguides.name" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
App selector labels
*/}}
{{- define "epguides.appSelectorLabels" -}}
app.kubernetes.io/name: {{ include "epguides.fullname" . }}
app.kubernetes.io/component: app
{{- end }}

{{/*
Redis selector labels
*/}}
{{- define "epguides.redisSelectorLabels" -}}
app.kubernetes.io/name: {{ include "epguides.fullname" . }}
app.kubernetes.io/component: redis
{{- end }}
```

- [ ] **Step 2: Commit**

```bash
git add helm/epguides/templates/_helpers.tpl
git commit -m "feat: add Helm template helpers"
```

---

### Task 3: Redis Deployment and Service

**Files:**
- Create: `helm/epguides/templates/redis-deployment.yaml`
- Create: `helm/epguides/templates/redis-service.yaml`

- [ ] **Step 1: Create `redis-deployment.yaml`**

Write `helm/epguides/templates/redis-deployment.yaml`:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "epguides.fullname" . }}-redis
  labels:
    {{- include "epguides.labels" . | nindent 4 }}
    {{- include "epguides.redisSelectorLabels" . | nindent 4 }}
spec:
  replicas: 1
  selector:
    matchLabels:
      {{- include "epguides.redisSelectorLabels" . | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "epguides.labels" . | nindent 8 }}
        {{- include "epguides.redisSelectorLabels" . | nindent 8 }}
    spec:
      containers:
        - name: redis
          image: "{{ .Values.redis.image.repository }}:{{ .Values.redis.image.tag }}"
          imagePullPolicy: {{ .Values.redis.image.pullPolicy }}
          command:
            - redis-server
            - --maxmemory
            - {{ .Values.redis.maxmemory }}
            - --maxmemory-policy
            - allkeys-lru
            - --save
            - ""
            - --appendonly
            - "no"
          ports:
            - containerPort: 6379
          readinessProbe:
            exec:
              command:
                - redis-cli
                - ping
            periodSeconds: 5
          livenessProbe:
            exec:
              command:
                - redis-cli
                - ping
            periodSeconds: 30
            failureThreshold: 5
          resources:
            requests:
              cpu: {{ .Values.redis.resources.requests.cpu }}
              memory: {{ .Values.redis.resources.requests.memory }}
            limits:
              cpu: {{ .Values.redis.resources.limits.cpu }}
              memory: {{ .Values.redis.resources.limits.memory }}
          securityContext:
            readOnlyRootFilesystem: true
            allowPrivilegeEscalation: false
            capabilities:
              drop:
                - ALL
              add:
                - SETUID
                - SETGID
          volumeMounts:
            - name: redis-data
              mountPath: /data
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: redis-data
          emptyDir: {}
        - name: tmp
          emptyDir: {}
```

- [ ] **Step 2: Create `redis-service.yaml`**

Write `helm/epguides/templates/redis-service.yaml`:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: {{ include "epguides.fullname" . }}-redis
  labels:
    {{- include "epguides.labels" . | nindent 4 }}
    {{- include "epguides.redisSelectorLabels" . | nindent 4 }}
spec:
  type: ClusterIP
  ports:
    - port: 6379
      targetPort: 6379
      protocol: TCP
  selector:
    {{- include "epguides.redisSelectorLabels" . | nindent 4 }}
```

- [ ] **Step 3: Validate templates render**

Run: `helm template test-release helm/epguides | grep -A 5 "kind: Deployment" | head -20`
Expected: Shows the Redis deployment metadata with name `test-release-epguides-redis`

- [ ] **Step 4: Commit**

```bash
git add helm/epguides/templates/redis-deployment.yaml helm/epguides/templates/redis-service.yaml
git commit -m "feat: add Redis deployment and service templates"
```

---

### Task 4: App ConfigMap and Secret

**Files:**
- Create: `helm/epguides/templates/app-configmap.yaml`
- Create: `helm/epguides/templates/app-secret.yaml`

- [ ] **Step 1: Create `app-configmap.yaml`**

Write `helm/epguides/templates/app-configmap.yaml`:

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ include "epguides.fullname" . }}-config
  labels:
    {{- include "epguides.labels" . | nindent 4 }}
data:
  REDIS_HOST: "{{ include "epguides.fullname" . }}-redis"
  REDIS_PORT: "6379"
  LOG_LEVEL: {{ .Values.app.env.logLevel | quote }}
  API_BASE_URL: {{ .Values.app.env.apiBaseUrl | quote }}
  LOG_REQUESTS: {{ .Values.app.env.logRequests | quote }}
  LLM_ENABLED: {{ .Values.app.env.llmEnabled | quote }}
  LLM_API_URL: {{ .Values.app.env.llmApiUrl | quote }}
  LOG_FORMAT: {{ .Values.app.env.logFormat | quote }}
  CACHE_TTL_SECONDS: {{ .Values.app.env.cacheTtlSeconds | quote }}
  GIT_SHA: {{ .Values.app.env.gitSha | quote }}
  SENTRY_ENVIRONMENT: {{ .Values.app.env.sentryEnvironment | quote }}
  SENTRY_TRACES_SAMPLE_RATE: {{ .Values.app.env.sentryTracesSampleRate | quote }}
```

- [ ] **Step 2: Create `app-secret.yaml`**

Write `helm/epguides/templates/app-secret.yaml`:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: {{ include "epguides.fullname" . }}-secret
  labels:
    {{- include "epguides.labels" . | nindent 4 }}
type: Opaque
stringData:
  llm-api-key: {{ .Values.secrets.llmApiKey | quote }}
  sentry-dsn: {{ .Values.secrets.sentryDsn | quote }}
```

- [ ] **Step 3: Validate template rendering**

Run: `helm template test-release helm/epguides | grep -A 15 "kind: ConfigMap"`
Expected: Shows ConfigMap with `REDIS_HOST: "test-release-epguides-redis"` and all env vars

- [ ] **Step 4: Commit**

```bash
git add helm/epguides/templates/app-configmap.yaml helm/epguides/templates/app-secret.yaml
git commit -m "feat: add app ConfigMap and Secret templates"
```

---

### Task 5: App Deployment

**Files:**
- Create: `helm/epguides/templates/app-deployment.yaml`

- [ ] **Step 1: Create `app-deployment.yaml`**

Write `helm/epguides/templates/app-deployment.yaml`:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "epguides.fullname" . }}
  labels:
    {{- include "epguides.labels" . | nindent 4 }}
    {{- include "epguides.appSelectorLabels" . | nindent 4 }}
spec:
  replicas: {{ .Values.app.replicaCount }}
  selector:
    matchLabels:
      {{- include "epguides.appSelectorLabels" . | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "epguides.labels" . | nindent 8 }}
        {{- include "epguides.appSelectorLabels" . | nindent 8 }}
    spec:
      initContainers:
        - name: wait-for-redis
          image: "{{ .Values.redis.image.repository }}:{{ .Values.redis.image.tag }}"
          command:
            - sh
            - -c
            - |
              until redis-cli -h {{ include "epguides.fullname" . }}-redis ping 2>/dev/null | grep -q PONG; do
                echo "Waiting for redis..."
                sleep 2
              done
      containers:
        - name: epguides-api
          image: "{{ .Values.app.image.repository }}:{{ .Values.app.image.tag }}"
          imagePullPolicy: {{ .Values.app.image.pullPolicy }}
          command:
            - uvicorn
            - app.main:app
            - --host
            - "0.0.0.0"
            - --port
            - "3000"
            - --workers
            - {{ .Values.app.workers | quote }}
            - --loop
            - uvloop
            - --http
            - httptools
            - --timeout-keep-alive
            - "30"
            - --timeout-graceful-shutdown
            - "30"
            - --limit-concurrency
            - "500"
            - --backlog
            - "1024"
            - --log-level
            - warning
          ports:
            - containerPort: 3000
          envFrom:
            - configMapRef:
                name: {{ include "epguides.fullname" . }}-config
          env:
            - name: LLM_API_KEY
              valueFrom:
                secretKeyRef:
                  name: {{ include "epguides.fullname" . }}-secret
                  key: llm-api-key
            - name: SENTRY_DSN
              valueFrom:
                secretKeyRef:
                  name: {{ include "epguides.fullname" . }}-secret
                  key: sentry-dsn
          startupProbe:
            httpGet:
              path: /health
              port: 3000
            initialDelaySeconds: 10
            periodSeconds: 5
            failureThreshold: 30
          readinessProbe:
            httpGet:
              path: /health
              port: 3000
            periodSeconds: 10
          livenessProbe:
            httpGet:
              path: /health
              port: 3000
            periodSeconds: 30
            failureThreshold: 5
          resources:
            requests:
              cpu: {{ .Values.app.resources.requests.cpu }}
              memory: {{ .Values.app.resources.requests.memory }}
            limits:
              cpu: {{ .Values.app.resources.limits.cpu }}
              memory: {{ .Values.app.resources.limits.memory }}
          securityContext:
            runAsNonRoot: true
            readOnlyRootFilesystem: true
            allowPrivilegeEscalation: false
            capabilities:
              drop:
                - ALL
          volumeMounts:
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: tmp
          emptyDir: {}
```

- [ ] **Step 2: Validate full chart renders**

Run: `helm template test-release helm/epguides`
Expected: All 6 resources render without errors — 2 Deployments, 2 Services, 1 ConfigMap, 1 Secret

- [ ] **Step 3: Lint the chart**

Run: `helm lint helm/epguides`
Expected: `1 chart(s) linted, 0 chart(s) failed`

- [ ] **Step 4: Commit**

```bash
git add helm/epguides/templates/app-deployment.yaml
git commit -m "feat: add app deployment template with init container and security context"
```

---

### Task 6: App Service (LoadBalancer with MetalLB)

**Files:**
- Create: `helm/epguides/templates/app-service.yaml`

- [ ] **Step 1: Create `app-service.yaml`**

Write `helm/epguides/templates/app-service.yaml`:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: {{ include "epguides.fullname" . }}
  labels:
    {{- include "epguides.labels" . | nindent 4 }}
    {{- include "epguides.appSelectorLabels" . | nindent 4 }}
  {{- with .Values.app.service.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  type: {{ .Values.app.service.type }}
  ports:
    - port: {{ .Values.app.service.port }}
      targetPort: 3000
      protocol: TCP
  selector:
    {{- include "epguides.appSelectorLabels" . | nindent 4 }}
```

- [ ] **Step 2: Verify MetalLB annotation renders**

Run: `helm template test-release helm/epguides --set app.service.annotations."metallb\.universe\.tf/loadBalancerIPs"="192.168.44.210" | grep -A 10 "kind: Service" | head -15`
Expected: Shows annotation `metallb.universe.tf/loadBalancerIPs: "192.168.44.210"` in the app Service

- [ ] **Step 3: Full chart lint**

Run: `helm lint helm/epguides`
Expected: `1 chart(s) linted, 0 chart(s) failed`

- [ ] **Step 4: Commit**

```bash
git add helm/epguides/templates/app-service.yaml
git commit -m "feat: add app service template with MetalLB LoadBalancer"
```

---

### Task 7: Makefile Targets

**Files:**
- Modify: `Makefile`

- [ ] **Step 1: Add k8s/docker targets to `.PHONY` declaration**

At the top of `Makefile`, update the second `.PHONY` line:

Current:
```makefile
.PHONY: docs docs-build cache-clear deploy-prod doctor urls open clean
```

Change to:
```makefile
.PHONY: docs docs-build cache-clear deploy-prod doctor urls open clean
.PHONY: docker-build docker-push k8s-deploy k8s-teardown
```

- [ ] **Step 2: Add Kubernetes section to Makefile**

Append before the `# CLEANUP` section (before `clean:` target):

```makefile
# =============================================================================
# KUBERNETES
# =============================================================================

REGISTRY := registry.bartram.org
IMAGE := $(REGISTRY)/epguides-api
TAG ?= latest

docker-build:
	docker build -t $(IMAGE):$(TAG) .
	@echo "Built $(IMAGE):$(TAG)"

docker-push: docker-build
	docker push $(IMAGE):$(TAG)
	@echo "Pushed $(IMAGE):$(TAG)"

k8s-deploy:
	helm upgrade --install epguides ./helm/epguides -n epguides --create-namespace
	@echo ""
	@echo "Deployed. Check status:"
	@echo "  kubectl get pods -n epguides"
	@echo "  kubectl get svc -n epguides"

k8s-teardown:
	helm uninstall epguides -n epguides
	@echo "Removed epguides from cluster"
```

- [ ] **Step 3: Update help target**

Add Kubernetes section to the `help` target output, after the "Production:" block:

```makefile
	@echo "Kubernetes:"
	@echo "  make docker-build   Build container image"
	@echo "  make docker-push    Build and push to registry"
	@echo "  make k8s-deploy     Deploy to k3s cluster"
	@echo "  make k8s-teardown   Remove from k3s cluster"
	@echo ""
```

- [ ] **Step 4: Verify make help shows new targets**

Run: `make help`
Expected: Output includes the "Kubernetes:" section with all four targets listed

- [ ] **Step 5: Commit**

```bash
git add Makefile
git commit -m "feat: add Makefile targets for Docker build/push and k8s deploy/teardown"
```

---

### Task 8: Build, Push, and Deploy

**Files:** None (operational steps only)

- [ ] **Step 1: Build the Docker image**

Run: `make docker-build`
Expected: Docker builds successfully, outputs "Built registry.bartram.org/epguides-api:latest"

- [ ] **Step 2: Push to registry**

Run: `make docker-push`
Expected: Image pushed to `registry.bartram.org/epguides-api:latest`

- [ ] **Step 3: Deploy to k3s**

Run: `make k8s-deploy`
Expected: Helm installs the release, creates `epguides` namespace

- [ ] **Step 4: Verify pods are running**

Run: `kubectl get pods -n epguides -w`
Expected: Two pods eventually reach `Running` status (Redis first, then API after init container completes). Use `Ctrl+C` to stop watching once both are `Running 1/1`.

- [ ] **Step 5: Verify services**

Run: `kubectl get svc -n epguides`
Expected: Two services — the app service with type `LoadBalancer` and an external IP from MetalLB, and the Redis service with type `ClusterIP`

- [ ] **Step 6: Test the API**

Run: `curl http://<EXTERNAL-IP>/health` (replace `<EXTERNAL-IP>` with the MetalLB IP from step 5)
Expected: Returns health check JSON response

Run: `curl http://<EXTERNAL-IP>/shows | head -c 200`
Expected: Returns JSON array of shows

- [ ] **Step 7: Check pod logs for errors**

Run: `kubectl logs -n epguides -l app.kubernetes.io/component=app --tail=20`
Expected: Uvicorn startup logs, no errors

Run: `kubectl logs -n epguides -l app.kubernetes.io/component=redis --tail=10`
Expected: Redis startup logs showing `maxmemory` set to 512mb

- [ ] **Step 8: Commit any adjustments**

If any values needed tweaking during deployment (e.g., MetalLB IP was set), commit those changes:

```bash
git add -A
git commit -m "chore: finalize k8s deployment configuration"
```
