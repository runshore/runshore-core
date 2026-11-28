---
title: Is anything still costing money on GCP?
date: 2026-10-09
area: Cost, cleanliness checks
tools: support/check_gcp_clean.sh, platform/cloud/gcp/validation/check_clean.sh, gcp_cost_check.sh
---

# Is anything still costing money on GCP?

## Symptom
User ran `support/check_gcp_clean.sh` after destroy, got `✔ GCP COST-BEARING ENVIRONMENT IS CLEAN`, and asked "no costs?".

## What each check covers
| Check | Covers | Misses |
|-------|--------|--------|
| `support/check_gcp_clean.sh` (older) | Platform-**named** GKE, VMs, VPCs, subnets, firewall, forwarding rules, disks, static IPs | Buckets, snapshots, custom images, Artifact Registry, Cloud SQL, anything not named with the prefix (e.g. the `dbplat-demo` VM that caused real charges before) |
| `platform/cloud/gcp/validation/check_clean.sh` (UI) | Platform resources after destroy | — |
| `gcp_cost_check.sh` | **Whole project**, regardless of name: GKE, VMs, load balancers, static IPs, disks, snapshots, images, Cloud SQL, Artifact Registry (size), buckets (size); can delete (DELETE ALL + YES, or one by one) | — |

## Answer given on 2026-10-09
- GKE cluster gone → nothing big running.
- Remaining by design: backup bucket `postgres-db-backups-database-assessment-platform-…` (pennies per month for storage) and two service accounts (`mysql-backup-svc`, `postgres-backup-svc` — free).
- For a full answer run `gcp_cost_check.sh`.
- GCP billing reports lag about a day; charges seen today may be from yesterday's use.

## Rules learned
- "Clean" from a name-filtered check is not "nothing billing". Use the whole-project check before telling a user they will not be charged.
- IAM service accounts cost nothing; buckets cost per GB-month.
- A running GKE cluster bills by the hour — always remind the user to DESTROY when done and confirm the "clean" line.
