---
title: Which credentials does a deploy use?
date: 2026-10-09
area: credentials, identity, setup wizard, ADMIN store
tool: which_credentials.sh (read-only)
---

# Which credentials does a deploy use?

## Symptom
User question: *"I added the GCP details in the setup wizard and it deployed, but I'm not sure which credentials it is using."*

## Root cause (how the platform actually works)
There are **two separate sets of credentials**:

| What | Comes from | Used for |
|------|-----------|----------|
| The cluster itself (GKE / EKS / AKS, networks, disks) | The **cloud CLI login on the computer**: `gcloud` account + project (and Terraform ADC), `aws` CLI login + region, `az` login + subscription | Creating and destroying cloud infrastructure |
| Wizard / ADMIN cloud fields (`GCP_PROJECT`, `AWS_ACCESS_KEY_ID`, `POSTGRES_AZURE_STORAGE_ACCOUNT`, `POSTGRES_GCP_*`, …) | ADMIN store `shared/secrets/runtime/secrets.env` (mode 600, never committed) | Database backups and monitoring |

So the wizard's cloud values do **not** decide where the cluster is built. The cloud CLI login does.
AWS key variables (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `AWS_REGION`, `AWS_DEFAULT_REGION`, `AWS_PROFILE`) are deliberately **not injected** into scripts from the store, so the AWS CLI login is what deploys.

## What the check found on 2026-10-09
- **GCP:** deployed as `<owner Google account>` into project `database-assessment-platform`. The wizard/ADMIN `GCP_PROJECT` was `<old project id>` → **DIFFERENT**. The backup bucket name contains `database-assessment-platform`, so the wizard value is the stale one.
- **AWS:** deploys as the owner IAM user, region `eu-west-2`. The ADMIN key (ends `62E7`) is a different key from the CLI login's key → only matters for backups; fine if both keys belong to the same AWS account.
- **Azure:** login and subscription `Database-Assessment-Observability` consistent; backup storage set.
- **Monitoring:** New Relic and PMM keys set in ADMIN; `SPLUNK_ADMIN_PASSWORD` not set (only needed if Splunk is deployed); no Splunk licence file (60-day trial).

## Fix
1. Correct the wizard/ADMIN value: set `GCP_PROJECT` = `database-assessment-platform`.
2. Permanent guard: see [07-deploy-identity-check.md](07-deploy-identity-check.md) — every deploy now prints **DEPLOYING AS** and stops on a mismatch.

## How to verify
```
cd <repo>
bash which_credentials.sh
```
Look for `-> same project? MATCH` (GCP) and `-> same key as aws login?` (AWS: DIFFERENT is acceptable if same account).

## Rules learned
- When a user asks "which credentials", answer in two parts: **who builds the cluster** (CLI login) and **what the wizard values are used for** (backups, monitoring).
- A "DIFFERENT" wizard value is a data-entry problem, not a security incident.
- Remind the user that a running cluster bills by the hour; destroy from the UI and confirm the "clean" line.
