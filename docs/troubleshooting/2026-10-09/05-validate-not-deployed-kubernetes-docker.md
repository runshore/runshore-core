---
title: VALIDATE on Kubernetes (minikube) and Docker when nothing is running
date: 2026-10-09
area: VALIDATE (local scopes)
commit: e5500d5
script: validate_not_deployed_local.sh
---

# VALIDATE on Kubernetes / Docker when nothing is running

## Symptom
With minikube not created, VALIDATE (Kubernetes scope) showed:
```
[FAIL] Minikube is not running.
[FAIL] Current status: * Profile "minikube" not found.
Status: error  exit status 1
```
Inconsistent with the clouds, which now say "not deployed".

## Fix
`platform/lib/cluster_deployed_guard.sh` gained two scopes:

| Scope | "Not deployed / not running" when | Otherwise |
|-------|----------------------------------|-----------|
| `minikube` / `kubernetes` | minikube not installed, or profile (`MINIKUBE_PROFILE`, default `minikube`) **not found** → *not deployed*; profile **Stopped** → *not running* | running → full check; unreadable status → full check |
| `docker` | docker not installed → *not deployed*; daemon down (`docker info` fails) → *not running*; no containers (`docker ps -aq` empty) → *not deployed* | containers exist → full check |

`platform/local/minikube/validate.sh` and `platform/local/docker/validate.sh` got 3 lines at the top (after their `set` line):
```bash
# dbplat: not-deployed guard
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/platform/lib/cluster_deployed_guard.sh"
skip_validate_if_not_deployed minikube   # or docker
```

## Important safety design: STRICT mode for build scripts
These scripts build minikube and **then call validate** to prove the build worked:
- `scripts/create_minikube_platform.sh`
- `scripts/migrate_to_minikube.sh`
- `scripts/create_local_kubernetes_platform.sh`

If the guard skipped there, a failed build would be reported as OK. So each got one line:
```bash
export DBPLAT_VALIDATE_STRICT=1   # dbplat: always run the full validate
```
and the guard's first line is `[[ "${DBPLAT_VALIDATE_STRICT:-0}" == "1" ]] && return 0` → never skips.
The first version of the fix script **stopped** when it found these callers (by design), and the second version added strict mode.

## Live result 2026-10-09
- Kubernetes: `KUBERNETES not deployed -- nothing to validate` (exit 0)
- Docker: 4 containers found → full check ran

## Rules learned
- Before making a check "soft", find every caller (`grep -r 'local/minikube/validate.sh' --include=*.sh`). UI callers may skip; build/deploy callers must always get the real result.
- Use an explicit opt-out variable (`DBPLAT_VALIDATE_STRICT=1`) rather than guessing the caller from the process tree.
