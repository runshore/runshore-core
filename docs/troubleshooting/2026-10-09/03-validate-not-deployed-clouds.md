---
title: VALIDATE shows a red error when a cloud is not deployed
date: 2026-10-09
area: VALIDATE (AWS, Azure, GCP)
script: validate_not_deployed.sh
verify: check_validate_all_clouds.sh
---

# VALIDATE red error when a cloud is not deployed (AWS / Azure / GCP)

## Symptom
After a destroy, pressing VALIDATE showed a red error, e.g. GCP:
```
ERROR: (gcloud.container.clusters.describe) ResponseError: code=404, message=Not found:
projects/database-assessment-platform/locations/europe-west2/clusters/database-assessment-platform-gke
Status: error  exit status 1
```
Nothing was actually wrong — there was simply nothing to validate.

## Root cause
VALIDATE always ran the full cluster check, which fails by design when the cluster does not exist.

## Fix (same for all three clouds)
- New shared check **`platform/lib/cluster_deployed_guard.sh`**, function `skip_validate_if_not_deployed <cloud>`:
  - GCP: `gcloud container clusters list` in the gcloud project (and `GCP_PROJECT_ID` if set).
  - Azure: `az aks list`.
  - AWS: `aws eks list-clusters` in the region (`AWS_REGION` / `AWS_DEFAULT_REGION` / `aws configure get region`).
  - If the CLI answers and lists **no cluster** → prints `<CLOUD> not deployed -- nothing to validate`, exits **0** (green).
  - If the CLI is missing, not logged in or errors → prints `[INFO] ... running full validation` and the real check runs. **It never hides a deployed cluster.**
- `platform/cloud/{aws,azure,gcp}/orchestrator/validate.sh` call the check first, then run the real validation unchanged.
- AWS validate now goes through `platform/cloud/aws/orchestrator/validate.sh` like the other two
  (one-line change in `ui/backend/platform/cloud_provider.go`: `platform/lib/validate_platform.sh` → `platform/cloud/aws/orchestrator/validate.sh`; the wrapper still runs `validate_platform.sh`).

## Expected output (not deployed)
```
==================================================
 GCP not deployed -- nothing to validate
==================================================
 No GKE cluster found in project database-assessment-platform.
 Deploy GCP first, then press VALIDATE.
Status: success
```

## How to verify
`check_validate_all_clouds.sh` presses VALIDATE for AWS, Azure and GCP through the API (`POST /api/v1/orchestrator/validate?provider=<cloud>`,
then polls `GET /api/v1/environment/status/<execution_id>`) and prints a PASS/FAIL table. On 2026-10-09 the result was:
```
aws    success   yes   clean   PASS
azure  success   yes   clean   PASS
gcp    success   yes   clean   PASS
 ALL THREE CLOUDS CONSISTENT
```

## Rules learned
- "Not deployed" is a normal state, not an error. Report it in green with a next step ("Deploy X first").
- Only say "not deployed" when sure; when unsure, run the full check.
- The Go backend change needs a platform restart (`nohup bash scripts/runtime/manage-stack.sh full`); script-only changes do not.
- Extended to Docker and Kubernetes in [05](05-validate-not-deployed-kubernetes-docker.md); strict-mode bug fixed in [06](06-validate-exit-85-strict-mode.md).
