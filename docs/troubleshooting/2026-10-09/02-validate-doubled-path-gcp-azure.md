---
title: VALIDATE "No such file or directory" — doubled path on GCP/Azure
date: 2026-10-09
area: VALIDATE, orchestrator scripts
commit: 54c6248
script: fix_cloud_validate_path.sh
---

# VALIDATE "No such file" — doubled path on GCP / Azure

## Symptom
Pressing VALIDATE with GCP selected:
```
platform/cloud/gcp/orchestrator/validate.sh: line 5:
  .../platform/cloud/gcp/platform/cloud/gcp/bootstrap/validate.sh: No such file or directory
Status: error   Error: exit status 127
```
Note the path contains `platform/cloud/gcp` **twice**.

## Root cause
`platform/cloud/{gcp,azure}/orchestrator/validate.sh` were moved from `tools/` (where "one folder up" was the repo root)
to `platform/cloud/<cloud>/orchestrator/` but still computed the repo root as `SCRIPT_DIR/..`.
From the new location the root is **four** folders up (orchestrator → cloud name → cloud → platform → root).
AWS was not affected (its validate went through `platform/lib/validate_platform.sh`).

## Fix
Both wrappers now resolve the root as `"${SCRIPT_DIR}/../../../.."`, `cd` there, check the target exists, then
`exec bash platform/cloud/<cloud>/bootstrap/validate.sh`.
The fix script also checked every script the bootstrap validate calls exists, and restored the originals on any failure.

## How to verify
- VALIDATE no longer prints `No such file or directory`.
- With the cluster up, Terraform prints `Success! The configuration is valid.` and the cluster check runs.
- With the cluster destroyed (before fix 03), the expected error was `404 Not found ... clusters/database-assessment-platform-gke` — that was correct behaviour, not a path bug.

## Rules learned
- `exit status 127` = command/file not found. A repeated path segment means a wrong relative root after a script was moved.
- When a script is moved, search for `SCRIPT_DIR/..` style root calculations and recount the levels.
- Apply the same fix to all clouds that share the pattern (consistency rule).
