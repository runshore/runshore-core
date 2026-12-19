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

**Leading hypothesis (unconfirmed).** The Percona custom resource
included `operationProfiling.mode: all`. The original data-directory catalogue
inspection found `admin.system.profile` and several `local.*` collections, but
did not find `local.system.replset`, `local.oplog.rs`, or the FCV document in
`admin.system.version`.

These observations establish the configured profiling mode and the metadata
state found during the investigation. They do not establish the order in which
the collections were created. One possible explanation is that startup
profiling created `admin.system.profile` before replica-set initiation and FCV
establishment, followed by a member restart while FCV was still unset. The
available evidence does not prove this event sequence or establish profiling
as the cause of the missing FCV document.

Slow VM startup or resource pressure may have contributed, but this is also
unproven. SERVER-31843 and SERVER-107474 are related MongoDB issue references;
they do not prove that the same mechanism caused this incident. The
investigation found no direct evidence establishing WiredTiger corruption,
OOM, or a MongoDB version defect as the cause, but these possibilities have
not been conclusively excluded.

**How to recognise it.** On the PV, `strings _mdb_catalog.wt` shows `admin.system.profile` but no
`local.system.replset`. Tool: `tools/runshore-mongodb-fcv-evidence.sh` (read-only).

**Fix in RunShore.** `manifests/values.yaml` has no profiler. `deploy_cluster.sh` STEP 11 checks FCV on every
member, then adds `manifests/values-profiling.yaml` (the operator restarts members one at a time) and
verifies the profiler is on and FCV is still present.

**Recovery.** If the replica set was never initiated there is no data: archive the PV folders, destroy,
redeploy. If it held data, copy the PV first and test `mongod --repair` on the copy.

## Related
See Platform Architecture, Platform Orchestrator and Project Charter.
