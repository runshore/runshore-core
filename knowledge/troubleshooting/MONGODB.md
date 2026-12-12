---
title: Mongodb
category: troubleshooting
status: Draft
version: 1.0
---

# Mongodb

## Purpose
This document records operational knowledge for **Mongodb**.

## When to Use
Describe when this procedure, deployment plan or decision applies.

## Prerequisites
- Platform available
- Required credentials
- Provider selected

## Procedure
1. Validate prerequisites.
2. Generate execution plan.
3. Execute approved capability.
4. Validate outcome.
5. Record evidence.

## Validation
Document expected success criteria.

## Rollback
Document recovery and rollback steps.

## Known issue: mongod aborts with "missing featureCompatibilityVersion document" (fassert 40652)
<!-- runshore-fcv-safe-profiling -->
**Symptom.** Every rs0 member in CrashLoopBackOff, exit code 14. WiredTiger and journal recovery succeed, then
`featureCompatibilityVersion: unset`, "Unable to start up mongod due to missing featureCompatibilityVersion
document", fassert 40652.

**Cause (confirmed on Lima/K3s, 12 Dec 2026).** The FCV document (`admin.system.version`,
`{_id: "featureCompatibilityVersion", version: "8.0"}`) is written only by replSetInitiate on the first
member, or copied by initial sync on the others. The CR set `operationProfiling.mode: all` in the mongod
configuration, so the profiler was on from the first start and wrote `admin.system.profile` before the
replica set was initiated. A member restarted in that window (the VM was slow) then found a non-local
database without FCV and refused to start. Evidence: both data directories held only
`admin.system.profile` and `local.*`; no `local.system.replset`, no `local.oplog.rs`, no
`admin.system.version`. Same mechanism as MongoDB SERVER-31843 (data-bearing, Won't Fix) and
SERVER-107474 (arbiters, Works as Designed). Not disk corruption, not OOM, not a version bug.

**How to recognise it.** On the PV, `strings _mdb_catalog.wt` shows `admin.system.profile` but no
`local.system.replset`. Tool: `tools/runshore-mongodb-fcv-evidence.sh` (read-only).

**Fix in RunShore.** `manifests/values.yaml` has no profiler. `deploy_cluster.sh` STEP 11 checks FCV on every
member, then adds `manifests/values-profiling.yaml` (the operator restarts members one at a time) and
verifies the profiler is on and FCV is still present.

**Recovery.** If the replica set was never initiated there is no data: archive the PV folders, destroy,
redeploy. If it held data, copy the PV first and test `mongod --repair` on the copy.

## Related
See Platform Architecture, Platform Orchestrator and Project Charter.
