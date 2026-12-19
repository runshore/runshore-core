# Setup Guide — Platform Orchestration Next

For someone cloning this repo for the first time. Organized by what's
actually confirmed working, what's confirmed broken/missing, and what's
never been tested — not a idealized happy path.

## Prerequisites

- Go (backend)
- Node.js + npm (proxy + Vite frontend)
- Docker Desktop (Docker Host Mesh scope; also the most common way to get
  a local `kubectl` context for Kubernetes Cluster Mesh)
- `kubectl`
- AWS CLI, configured with credentials that can create EKS clusters, IAM
  users/policies, and S3 buckets (Multi-Cloud Provider scope only)
- Terraform >= 1.5.0 (Multi-Cloud Provider scope only)

## 1. Start the stack

```bash
./manage-stack.sh start
./manage-stack.sh status   # confirm all three: Proxy, Vite, Go — ACTIVE
```

This starts three independent processes: the Express proxy (`:9999`), the
Vite dev server (`:5173`), and the Go backend (`:8080`). Open `localhost:5173`.

**If you change any of the three components' source later:**

| Changed | Required action |
|---|---|
| `ui/backend/**/*.go` | Rebuild the binary — `cd ui/backend && go build -o database-assessment-platform .` — then restart (`./manage-stack.sh stop && ./manage-stack.sh start`). Vite/browser hot-reload does **not** rebuild Go. |
| `ui/frontend/src/server/proxy.js` | Restart the stack. Express does not hot-reload — replacing the file on disk does nothing until the process is killed and relaunched. This was the single most time-consuming class of bug encountered building this out — always verify the change actually landed (`grep` for a known string in the running file's path) before assuming a restart fixed something. |
| `ui/frontend/src/App.jsx` | Vite hot-reloads automatically. Hard-refresh the browser tab if anything looks stale. |

## 2. Docker Host Mesh — works out of the box

Select this scope, pick a database, Deploy. No credentials or external
setup required — containers run locally, named `<platform>-assessment`.
This is the reference implementation; everything else is layered on top
of the same lifecycle contract (deploy/validate/assessment/destroy).

## 3. Kubernetes Cluster Mesh (local) — wired, never fully verified end-to-end

The routes exist and call the real
`db-platform/<platform>/deploy/kubernetes/*.sh` scripts (postgres, mysql,
mongodb — **not** sybase, discontinued and excluded). Requires a reachable
local Kubernetes cluster — Docker Desktop's built-in toggle is the
straightforward option; check with:

```bash
kubectl config current-context
kubectl get nodes
```

**Honesty note:** this scope was wired and routed correctly this session,
but a full deploy was never actually watched through to a running
database — don't assume it's proven the way Docker and Multi-Cloud now are.

## 4. Multi-Cloud Provider (AWS/EKS) — the long path, now largely proven

This is the one that's actually been run end-to-end, with real fixes
along the way. In order, what has to be true:

1. **`shared/env/platform.env`** — `CLOUD_PROVIDER=aws`, `PLATFORM_TYPE=eks`,
   `AWS_REGION` set. This file is the actual source of truth for which
   cluster type gets used, not anything in the UI.
2. **First deploy click provisions real infrastructure.** Deploying any
   database under this scope, if no cluster is reachable yet, triggers a
   real `terraform apply` (`cloud/aws/eks/bootstrap/deploy_eks.sh`) — a
   real EKS cluster, real AWS cost, ~10-15 minutes. The Execution Plan
   modal shows this warning live before you confirm — read it.
3. **kubectl needs pointing at the new cluster** —
   `aws eks update-kubeconfig --name <cluster> --region <region>`. This is
   now baked into `deploy_eks.sh` itself (added this session — it was
   silently missing before), so a fresh deploy handles it automatically.
4. **`shared/secrets/runtime/secrets.env`** must exist with real
   `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` for the Postgres S3 backup
   step. Gitignored, never committed. `setup_postgres_backup_creds.sh`
   automates creating the bucket, IAM user, scoped policy, and this file
   in one run — see `cloud/aws/iam/postgres-backup-policy.json` for what
   the credential is actually scoped to (one bucket, not broad S3 access).

**Known-fixed issues baked into the current state of the repo** (all found
and resolved this session — don't be surprised if older documentation or
your own memory of "how this used to fail" doesn't match anymore):

- EBS CSI controller credential failures (`no EC2 IMDS role found`) — was
  a missing IMDS hop-limit configuration on the node group's launch
  template (AL2023's default of 1 blocks pod-to-IMDS access). Fixed via a
  custom `aws_launch_template` in `cloud/terraform/modules/aws-eks/main.tf`.
  See `eks-ebs-csi-troubleshooting.docx` for the full writeup.
- `deploy_metrics_server.sh` had two separate shell syntax corruptions
  (a missing newline gluing `pipefail` into the next line's variable
  assignment, and a stray backtick breaking a later banner line).

## 5. Permanent gaps — not bugs to chase, just not built

Confirmed by reading the actual scripts, not assumed:

- **No cloud (EKS) assessment capability at all.** Assessment only exists
  under Docker.
- **No per-database cloud validate.** `orchestrator_validate_platform.sh`
  only validates everything at once (AWS bootstrap + all 3 databases +
  all 3 observability tools in one run).
- **No cloud destroy for MongoDB.** `orchestrator_destroy_platform.sh` has
  no `mongodb)` case.
- **Start/Stop Workload buttons don't work in the UI**, on any scope. Real
  backend routes exist (`/api/v1/workload/start|stop|status/:database`)
  but the proxy never forwards to them — pre-existing, not something any
  change here touched.
- **Observability registration is Docker-only.** Kubernetes/Multi-Cloud
  only support deploying/destroying the tool's own stack, not registering
  a specific database against it — these are two different real
  operations that only happen to be one combined thing on Docker today.
- **CloudWatch**, listed as a monitoring tool option in the UI, has no
  real script backing it on any scope.
- **Sybase** is discontinued — migration-source only, no assessment
  workloads, excluded from Kubernetes and cloud entirely. Don't use it as
  a template for anything new.
- **Azure, GCP, Oracle** — zero real implementation. `platform.env`'s
  comments anticipate them (`azure | gcp` as future `CLOUD_PROVIDER`
  values) but nothing beyond that exists. Per the original charter,
  Azure/GCP are Phase 3/4, deliberately not started yet.

## 6. If something looks broken

Before assuming it's a new bug, check the boring things first — most
debugging time this session went to these, not to actual logic errors:

1. Did you rebuild the Go backend after the last `main.go` change?
2. Did you restart the proxy after the last `proxy.js` change (not just
   save the file)?
3. Is the browser actually serving the current `App.jsx`, or a stale
   cached bundle — hard refresh, and if that doesn't clear it, restart Vite.
4. For Multi-Cloud specifically: `runtime/logs/platform/deploy_platform_*.log`
   (or the UI's own "📜 View Live Logs" button, Multi-Cloud scope only)
   has the real, unfiltered output — more reliable than reasoning about
   what a frozen "[DAEMON] Attaching stream..." placeholder in the
   Activity feed might mean, since that only updates once the whole
   (often multi-minute) blocking call finishes.
