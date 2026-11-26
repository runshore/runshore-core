---
title: "Deploying as" banner and identity mismatch stop
date: 2026-10-09
area: Deploy / destroy safety (AWS, Azure, GCP)
commit: d752f04
script: deploy_identity_check.sh
---

# "Deploying as" banner and identity mismatch stop

## Problem it prevents
A deploy silently using a different cloud project/account from what the user entered in the wizard (see [01](01-which-credentials-deploy-uses.md)):
resources land in the wrong project, backups point elsewhere, and money is spent where the user is not looking.

## Behaviour
Every `platform/cloud/{aws,azure,gcp}/orchestrator/deploy.sh` log now starts with:
```
==================================================
 DEPLOYING AS (GCP)
==================================================
  Google account:            <owner Google account>
  Project (gcloud):          database-assessment-platform
  Project in ADMIN:          database-assessment-platform
    -> same project?         MATCH
==================================================
 OK
```

| Cloud | Shown | **Stops the deploy** (nothing created) when | Warning only |
|-------|-------|----------------------------------------------|--------------|
| GCP | gcloud account, gcloud project, `GCP_PROJECT_ID` env if different, ADMIN `GCP_PROJECT` | not logged in; no project; gcloud project ≠ ADMIN `GCP_PROJECT` | — |
| AWS | STS identity ARN, region, **account** of the ADMIN key, ADMIN region | not logged in; CLI account ≠ ADMIN key's account | ADMIN key invalid (backups will fail); region ≠ ADMIN region |
| Azure | az login, subscription, ADMIN backup storage | not logged in | — |

- If ADMIN has no value, there is nothing to compare → deploy goes ahead.
- **DESTROY** shows the same banner as `DESTROYING AS` but is **never blocked** — teardown must always be possible.
- One-run override: `DBPLAT_ALLOW_IDENTITY_MISMATCH=1`.
- Never prints keys: the ADMIN AWS key is used only inside `env -u AWS_PROFILE ... aws sts get-caller-identity` to learn its account number.

## Files
- New `platform/lib/deploy_identity_guard.sh` — `deploy_identity_check <cloud> <block|show>`.
- 3 lines at the top of each of the 6 orchestrator scripts (`deploy.sh` uses `block || exit 1`, `destroy.sh` uses `show`).

## Fixing a stop
The stop message says exactly what to change, e.g.:
```
DEPLOY STOPPED -- nothing was created.
Reason: gcloud project 'database-assessment-platform' is not the ADMIN project '<old project id>'.
  Fix one of them: ADMIN -> GCP_PROJECT = database-assessment-platform
               or: gcloud config set project <old project id>
```

## Live result 2026-10-09
AWS: same account as the ADMIN key → would go ahead. Azure: logged in → would go ahead.
GCP: would stop until ADMIN `GCP_PROJECT` is set to `database-assessment-platform`.

## Rules learned
- Block on **identity** mismatches (project/account), warn on **location** mismatches (region).
- Never block destroy.
- Compare AWS by **account**, not by access key — two different keys in one account are normal.
