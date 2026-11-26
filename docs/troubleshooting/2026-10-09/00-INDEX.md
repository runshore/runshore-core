---
title: Issues solved on 2026-10-09 — index
date: 2026-10-09
platform: Database Assessment Platform (multi-cloud: AWS / Azure / GCP + local Docker / Kubernetes-minikube)
audience: Platform AI assistant (Ask AI) and operators
---

# Issues solved on 2026-10-09

Each document follows the same structure: **Symptom → Root cause → Fix → Files → How to verify → Rules learned**.
The AI assistant should use the *Symptom* section to recognise the problem and the *How to verify* section to check its own answer.

| # | Document | Area | Commit |
|---|----------|------|--------|
| 01 | [Which credentials does a deploy use?](01-which-credentials-deploy-uses.md) | Credentials / identity | (read-only tool) |
| 02 | [VALIDATE "No such file" — doubled path on GCP/Azure](02-validate-doubled-path-gcp-azure.md) | VALIDATE | 54c6248 |
| 03 | [VALIDATE red error when a cloud is not deployed](03-validate-not-deployed-clouds.md) | VALIDATE | committed 09:12 (see `git log`) |
| 04 | [Log header says "Status: running" after the run finished](04-log-header-status-running.md) | Activity log | a581bc2 |
| 05 | [VALIDATE on Kubernetes / Docker when nothing is running](05-validate-not-deployed-kubernetes-docker.md) | VALIDATE | e5500d5 |
| 06 | [Kubernetes VALIDATE silent "exit status 85"](06-validate-exit-85-strict-mode.md) | VALIDATE / bash | e1b184e |
| 07 | ["Deploying as" banner and identity mismatch stop](07-deploy-identity-check.md) | Deploy safety | d752f04 |
| 08 | [Is anything still costing money on GCP?](08-gcp-cost-checks.md) | Cost | (tools) |
| 09 | [Operator lessons: pasting several commands, COMMIT prompts, safety stops](09-operator-lessons.md) | How to run scripts | — |

## The one-paragraph summary

VALIDATE now behaves the same on all five scopes (Docker, Kubernetes, AWS, Azure, GCP): when nothing is deployed it says
`<SCOPE> not deployed -- nothing to validate` and finishes **success**; when something is running it runs the full check exactly as before;
when it cannot tell, it also runs the full check (it never hides a real cluster). Scripts that build a cluster and then call validate
(`scripts/create_minikube_platform.sh`, `scripts/migrate_to_minikube.sh`, `scripts/create_local_kubernetes_platform.sh`) set
`DBPLAT_VALIDATE_STRICT=1` so they always get the real check. Every cloud DEPLOY now starts with a **DEPLOYING AS** banner and stops
before creating anything if the cloud login does not match ADMIN (GCP project, AWS account). The stale `Status: running` line was removed
from the top of every Activity log; the real result is the `Status:` under `EXECUTION COMPLETE`.

## Platform consistency rules these fixes follow

1. A change to one cloud is applied to AWS, Azure and GCP together.
2. A change to one database applies to MySQL, PostgreSQL, MongoDB and Sybase unless there is a stated exemption.
3. Scripts never print secret values — names, IDs, regions, `set / not set`, `MATCH / DIFFERENT` only.
4. Every change script: pre-checks, backup to `~/.dbplat-backups/<name>-<time>`, tests before/after, restore on failure, COMMIT prompt that commits only its own files.
