# RunShore Database Assessment Platform — Daily Issues and Remediation Log

**Date:** 27 October 2026  
**Repository:** `~/platforrm-db-ob-release_v1`  
**Purpose:** Record the deployment, registration, cloud-scope, monitoring, PostgreSQL recovery/backup, release, and deployment-evidence issues encountered today; identify the scripts used; preserve what was verified versus what remains open.

> **Evidence rule:** This log is based on the terminal output, diagnostic logs, and script names shared in this session. A script being present in `~/Downloads` does not by itself prove it was run successfully. Where the exact output or diff was not provided, that is stated rather than inferred.

## Executive summary

| Area | Result at end of the evidence reviewed | Status |
|---|---|---|
| REGISTER when a database is absent | Go guard and shell backstops passed tests; v2.5.2 was pushed | Resolved and released |
| Azure/GCP scope propagation | Orchestrators already exported the correct scope; tests passed; no new commit needed | Verified in script checks |
| Azure PostgreSQL deployment path | Azure now calls the same full PostgreSQL deploy entry point as AWS/GCP; v2.5.6 was pushed | Code change released; runtime backup issue remains |
| ADMIN safe-value validation | Tests passed; local v2.5.10 release commit/tag created, but push was blocked by a secret-pattern scan | **Not pushed; review required** |
| PMM result delivery | Sender tests passed and 1,167 results were reported sent; dashboards were installed | Delivery fix tested; per-scope/dashboard completeness still needs verification |
| Azure PostgreSQL failover | The original primary deletion test left CNPG in `Failing over`; logs showed a WAL/system-ID mismatch. A later Azure cleanup removed the cluster and a subsequent deployment brought the cluster back | Original failover episode ended with teardown; do not treat the earlier recovery script message alone as proof |
| Azure PostgreSQL PITR backup | Backup `pitr-demo-platform-postgres-1793116272` remained `walArchivingFailing`; CNPG logged `Expected empty archive` | **Unresolved** |
| Azure backup cleanup on destroy | User clarified this is a throw-away environment and backups do not need to be retained. Manual Blob Data operations failed because the signed-in identity lacks data-plane permissions | **Unresolved lifecycle change** |
| Azure validate authentication | `validate.sh` failed with `AADSTS90002: Tenant ... not found` while retrieving the Terraform state storage account | No confirmed fix documented |
| Deployment evidence screenshots | macOS screenshot destination and Shift–Command–5 were configured; screenshots and logs were served by a local HTTP server | macOS capture setup confirmed; separate clipboard-routing utility not identified |

---

## 1. REGISTER was allowed to proceed when the database was not deployed

### Problem
The registration UI/scripts could proceed even if the requested database was absent. The desired behaviour is an immediate, explicit block for every database, monitoring tool, and scope, rather than an empty or silent script result.

### Script used
`~/Downloads/fix_register_requires_db.sh`

### Changes shown in the execution output
- Added `ui/backend/routes/registration_requires_database.go`.
- Added `ui/backend/routes/registration_requires_database_test.go`.
- Updated `ui/backend/routes/registration.go` to guard both Docker and Kubernetes/cloud registration commands with `guardedRegisterCommand(...)`.
- Added backstops in eight shell scripts:
  - `observability/splunk/mongodb-splunk-integration/deploy/configure.sh`
  - `observability/newrelic/registration/kubernetes/mongodb/register.sh`
  - `observability/pmm/registration/kubernetes/mongodb/register_mongodb_replicaset.sh`
  - `observability/pmm/registration/kubernetes/mysql/unregister.sh`
  - `observability/pmm/registration/kubernetes/mysql/register_pxc_service.sh`
  - `observability/pmm/registration/kubernetes/mysql/register.sh`
  - `platform/lib/cnpg_main_cluster.sh`
  - `platform/lib/cnpg_main_cluster_test.sh`

### Validation and release evidence
- Syntax checks passed for the eight patched shell scripts.
- `bash platform/lib/cnpg_main_cluster_test.sh`: **7 passed, 0 failed**.
- `go vet ./routes`, `go build ./...`, and `go test ./routes -count=1` passed.
- Commit `963925a` was created for the guard; release commit `7f8f551` and tag `v2.5.2` were pushed to GitHub.
- During the live check, `kubectl config current-context` was `database-assessment-platform-aks`, and namespace `mongodb` existed. The separate MongoDB workload stop check reported `STATUS: IDLE`.

**Status:** Resolved and released according to the supplied logs. These test results establish the code/test outcome; they do not by themselves prove every database/tool/scope combination was manually exercised in a live UI.

---

## 2. Azure and GCP deploy/destroy operations needed consistent scope propagation

### Problem
Cloud orchestrators must export their own scope so that nested scripts target the intended cloud context instead of local Kubernetes or whichever context happens to be current.

### Script used
`~/Downloads/fix_cloud_scope.sh`

### Files/checks shown
- `platform/cloud/azure/orchestrator/deploy.sh`
- `platform/cloud/azure/orchestrator/destroy.sh`
- `platform/cloud/gcp/orchestrator/deploy.sh`
- `platform/cloud/gcp/orchestrator/destroy.sh`

The script reported these scope exports were already present for Azure and GCP. Checks confirmed that Azure/GCP destroy stops the workload using its own scope. The Azure workload stop trace resolved `SCOPE=azure` to `PLATFORM_TYPE=aks` and context `database-assessment-platform-aks`.

### Validation and release evidence
- Shell syntax and the Azure/GCP destroy-targeting checks passed.
- Nothing new needed committing; GitHub was reported up to date at v2.5.3.

**Status:** Scope export was already applied and checked; no additional commit resulted from this run.

---

## 3. Azure PostgreSQL deployment did not create/ensure its backup storage consistently

### Problem
The Azure PostgreSQL orchestrator used a different deployment sequence from AWS and GCP. The `fix_azure_postgres_deploy.sh` diagnostic found that the storage account referenced in `shared/secrets/runtime/postgres_secrets.env`—`pgbackup7d96846f32d44ccb`—was not found at that time. This explained why PostgreSQL WAL archiving could not use that destination in that deployment state.

### Script used
`~/Downloads/fix_azure_postgres_deploy.sh`

### Change shown
`platform/cloud/azure/orchestrator/deploy.sh` was changed so the Azure PostgreSQL deployment calls the full common entry point:

`db-platform/postgres/deploy/kubernetes/deploy.sh`

This aligns Azure with AWS/GCP rather than directly calling only:

- `db-platform/postgres/deploy/kubernetes/deploy_cnpg_operator.sh`
- `db-platform/postgres/deploy/kubernetes/deploy_postgresql_platform.sh`

The script reported that the common deploy flow creates the backup storage and fixes the WAL configuration pointing at a deleted account.

### Validation and release evidence
- `bash -n platform/cloud/azure/orchestrator/deploy.sh` passed.
- The script reported AWS, Azure, and GCP all deploying PostgreSQL with `deploy.sh`.
- Commit `04769e9` was created.
- Release commit `0fa34ab`, tag `v2.5.6`, was pushed to GitHub.

**Status:** The deployment-path correction was released. It did **not** eliminate the later non-empty archive preflight failure described in Section 7; those are separate observed states.

---

## 4. ADMIN credential/value saving needed stronger validation

### Problem
ADMIN could store unsafe or malformed values. The intended change was to trim inputs and reject unsafe spaces, quotes, shell characters, and incorrectly formatted Anthropic API keys, returning a reason and saving nothing.

### Script used
`~/Downloads/fix_admin_safe_values.sh`

### Changes and tests shown
- Added/updated `ui/backend/routes/admin_credentials.go`.
- Added/updated `ui/backend/routes/admin_value_formats.go`.
- Added `ui/backend/routes/admin_safe_values_test.go`.
- Formatting, `go vet ./routes`, `go build ./...`, and `go test ./routes -count=1` passed.
- Tests explicitly shown as passing included `TestAnthropicKeyInAdmin`, `TestCheckStorableValue`, `TestAdminSaveRefusesUnsafeAndTrims`, and `TestAdminValueFormats`.
- The script also reported every currently saved value was safe.

### Release block that must not be lost
- Commit `0605e50` was created.
- Local release commit `67a93a2` and tag `v2.5.10` were created/merged locally.
- The push safety check reported: **`[FAIL] 1 changed line(s) look like a secret value (values not shown). Nothing pushed.`**
- The subsequent PMM script's push attempt repeated the same failure.

**Status:** Tests passed, but **the ADMIN change and v2.5.10 tag were not pushed** in the supplied output. Inspect the flagged changed line and make the safety check pass legitimately; do not bypass the secret scan or print the flagged value into logs.

---

## 5. PMM result sender rejected successful cloud sends because of kubectl's container note

### Problem
The PMM result sender had a run of failed sends (the diagnostic reported 29). In cloud pods, `kubectl exec` emitted a default-container informational note alongside a successful HTTP response, and the sender's response handling did not accept the combined output correctly.

### Script used
`~/Downloads/fix_pmm_cloud_results.sh`

### Change and validation shown
- Updated `platform/lib/ship_results.py`.
- Updated/used `platform/lib/ship_results_pmm_test.py`.
- Python syntax check passed.
- All supplied tests passed:
  - Cloud pod: HTTP 200 plus kubectl container note is accepted.
  - Plain HTTP 200 is accepted.
  - Refused response reports code and reason.
  - Failed `kubectl` reports its message and skips the note.
  - `ship_pmm` on a cloud pod counts the result as sent.
- PMM returned HTTP 204 when earlier partial test results were cleared.
- `runtime/state/results/pmm.sent` was moved to `runtime/state/results/pmm.sent.before-resend` before resending.
- `python3 platform/lib/ship_results.py` reported **1,167 results sent to PMM (Kubernetes)**.
- PMM dashboards were installed/reinstalled for MongoDB, MySQL, database assessment overview, PostgreSQL assessment, and Sybase ASE.

### Remaining caveat
- The output section titled “What PMM has now, per scope” printed `(none)`, so per-scope population was not demonstrated by that particular check.
- The workload PostgreSQL dashboard noted `Latency now (ms)` and `Latency (ms)` were not collected by PMM.

**Status:** Sender parsing/tests and a large resend passed. Separately verify the PMM dashboards for each cloud scope and address metrics that are not collected; do not describe all per-scope telemetry as proven solely from the 1,167-send count.

---

## 6. Azure PostgreSQL failover did not promote the target primary after a forced primary failure

### Test and diagnostic scripts
- Test invoked: `SCOPE=azure db-platform/postgres/failover/kubernetes/run_failover.sh`
- Recovery script: `db-platform/postgres/deploy/kubernetes/recover_cluster.sh`
- Read-only diagnostic downloaded/used: `~/Downloads/check_pg_failover.sh`
- Azure cleanup check: `support/check_azure_clean.sh`

### Observed state
The failover test force-deleted `platform-postgres-1`. CNPG then reported:
- Phase `Failing over`.
- Current primary remained `platform-postgres-1` even though its pod was gone.
- Target primary `platform-postgres-2`.
- Ready instances `1/3`.
- `platform-postgres-2` was Running but not Ready and repeatedly restarted; `platform-postgres-3` was Ready but a replica.
- The original `platform-postgres-1` PVC was described as dangling.

The target startup logs showed a **WAL/database-system-identifier mismatch**:
- WAL archive file system identifier: `7701301452407554070`.
- Live `pg_control` system identifier: `7701353026771304469`.

The target also repeatedly could not find archived timeline file `00000002.history` in the configured Barman archive. Both existing data volumes' `pg_controldata` reported the live system identifier `7701353026771304469`, timeline 1, and archive recovery.

### Why the recovery result was not accepted at face value
`recover_cluster.sh` printed `[OK] PostgreSQL recovered` / 3 of 3 ready at one point. Subsequent live checks again showed `Failing over`, `1/3` ready, missing pod 1, pod 2 still `database is starting up`, and pod 3 still a replica. Therefore the script's single success message was not sufficient proof that the failover completed correctly.

The first `support/check_azure_clean.sh` run showed the AKS cluster in `Deleting` and cloud resources still present. A second run reported no AKS clusters, resource groups, VM scale sets, VNETs, NSGs, load balancers, public IPs, managed disks, or managed identities, and concluded `AZURE ENVIRONMENT IS CLEAN`.

**Status:** The original failing environment was subsequently torn down. A later redeployment brought the PostgreSQL cluster back to a healthy 3/3 state, but that does not retroactively prove the forced-failover scenario is fixed. The archive path issue below must be resolved before repeating the failover/PITR demonstrations.

---

## 7. Azure PITR backup remained `walArchivingFailing` after redeployment

### Command/test

```bash
SCOPE=azure db-platform/postgres/pitr/kubernetes/run_pitr_demo.sh
```

### Sequence and result
- The clean-start section reported it stopped the replication-test workload and PostgreSQL Kubernetes workload, while leaving native CNPG replication untouched.
- Baseline rows/orders `5001`, `5002`, and `5003` were seeded.
- It created backup `pitr-demo-platform-postgres-1793116272` at `2026-10-27T15:51:13Z`.
- The script waited 900 seconds; the backup remained `walArchivingFailing` and the PITR demonstration exited with status 1 at approximately 16:07 UTC.
- The backup object identified target `platform-postgres-2`, destination `https://pgbackup7d96846f32d44ccb.blob.core.windows.net/postgres-backups`, and server name `platform-postgres`.
- The live cluster later showed `Cluster in healthy state`, `Ready=3/3`, primary `platform-postgres-1`—so primary availability and backup success were different conditions.
- CNPG's cluster condition was `ContinuousArchiving=False`, reason `ContinuousArchivingFailing`, message `unexpected failure invoking barman-cloud-wal-archive: exit status 1`.
- PostgreSQL logs repeatedly reported: **`WAL archive check failed for server platform-postgres: Expected empty archive`**.

### Interpretation bounded by the logs
This is not the same as a PostgreSQL pod-readiness failure. CNPG is refusing to use the configured archive destination because its preflight expects an empty archive and finds it is not empty. The previous system-identifier mismatch makes stale or conflicting WAL contents a serious concern, but the output shared here does not enumerate every blob or prove exactly how each object arrived there.

The Azure manifest template currently sets a fixed destination:

`db-platform/postgres/manifests/cnpg/cluster.yaml.azure.tpl`

```yaml
backup:
  barmanObjectStore:
    destinationPath: https://__STORAGE_ACCOUNT__.blob.core.windows.net/postgres-backups
```

The Azure deploy renderer substitutes `__STORAGE_ACCOUNT__` in `db-platform/postgres/deploy/kubernetes/deploy_postgresql_platform.sh`. The PITR cloud helper reads the source cluster's live `spec.backup.barmanObjectStore`, derives/uses `serverName`, and carries that configuration into the clone source.

### Correct lifecycle requirement clarified by the user
This is a **throw-away environment**. The user does **not** require PostgreSQL backups to survive a stack destroy. The preferred design is therefore for the Azure DESTROY lifecycle to remove the dedicated PostgreSQL backup storage/account (or at least its dedicated backup container), and for the next DEPLOY to create a fresh empty destination. Preserve Terraform's state account and resource group; do not accidentally delete them.

### Manual Azure blob-cleanup attempt
The following data-plane commands were attempted with `--auth-mode login`:

- `az storage blob list ...`
- `az storage blob delete-batch ...`

Both failed because the signed-in Azure identity lacked required Storage Blob Data roles (the CLI listed Storage Blob Data Reader/Contributor/Owner among the needed roles). No successful manual blob deletion is evidenced here. Since the user's goal is cleanup on destroy, the durable fix belongs in the orchestrated lifecycle and should use the dedicated storage account/resource lifecycle with appropriate control-plane permissions, rather than relying on an interactive user's blob-data role.

**Status:** **Open.** Do not repeat PITR until DESTROY/DEPLOY produces a clean archive and the live `ContinuousArchiving` condition is healthy. Do not disable CNPG's empty-archive check. No evidence in this record shows the existing backup was deleted.

### Proposed patch that was not confirmed executed
A custom `fix_azure_pg_archive_identity.py` was supplied during the conversation to alter the archive identity. The user clarified afterward that backup retention after destroy is not desired. The script's execution is not evidenced; **do not run that proposed identity patch as the solution to the clarified requirement**. Implement cleanup in the Azure destroy lifecycle instead and verify the fresh archive on the next deploy.

---

## 8. Azure validation failed on a tenant lookup

### Command
`platform/cloud/azure/orchestrator/validate.sh`

### Error
Terraform failed while retrieving Storage Account `dbplattfdd7c99f20d82dc` in resource group `dbplat-tfstate-rg`. Azure CLI reported already logged in as `<your Azure account>` and selected subscription `Database-Assessment-Observability`, but the credential path returned:

`AADSTS90002: Tenant ... not found`

This was a tenant/authentication configuration failure, not a PostgreSQL WAL-archive error. Later Azure work did proceed, but the logs shared do not show the exact credential/configuration change that fixed this particular validate invocation.

**Status:** No specific corrective script or verified fix is documented in the evidence available here. If reproduced, compare the active Azure CLI subscription/tenant with Terraform's configured tenant/service-principal environment; avoid printing client secrets.

---

## 9. Deployment evidence, screenshots, and the walkthrough viewer

This is part of the evidence workflow, not a production deployment defect.

### Screenshot destination
The read-only script `~/Downloads/check_screenshot_setup.sh` reported:
- macOS screenshot location was set to `docs/demos/story/kubernetes/09-gcp` at the time of that check.
- The destination existed and was writable.
- Shift–Command–3, Shift–Command–4, and Shift–Command–5 shortcuts were enabled.
- It changed nothing.

An earlier direct query showed the destination set to `docs/demos/story/kubernetes/08-deploy-azure`. These values reflect different points in the workflow; the current value should be checked using:

```bash
defaults read com.apple.screencapture location
```

The screenshot utility sought by the user was described as a recently installed tool that redirects clipboard/screenshot output to a folder by setting a step. It was **not identified** by the checks performed. Process/app searches found no clear match; installed matching apps included OBS and Skitch, while the checks did not establish either as the clipboard-routing utility. Do not claim the utility was identified.

### Ordered walkthrough viewer
The user ran a local server from the walkthrough directory:

```bash
python3 -m http.server 8765 --bind 127.0.0.1
```

Browser requests returned HTTP 200 for the walkthrough's numbered screenshots (`/screenshots/001...` through later images) and a redacted GCP MongoDB deployment log under `/activity-logs/`. This establishes that the local evidence viewer was serving its content successfully. It is a viewer, not the screenshot-capture/router utility.

The directory was:

`docs/demos/deployment-slideshow/Database_Assessment_Platform_Ordered_Walkthrough/`

A backup `index.html.bak` was removed by an explicit `rm` command shown in the terminal excerpt.

**Status:** Screenshot saving to a folder and the HTML viewer are confirmed. Identification/configuration of the separate clipboard-routing application remains open.

---

## 10. Additional dated scripts visible in `~/Downloads`

The following files were present in the 27 October Downloads listing, but their complete diffs/results were not included in the detailed execution output reviewed for this log. They are recorded here to avoid losing the names, not to claim a fix succeeded:

| Script | Evidenced status |
|---|---|
| `check_pmm_import.sh` | Present in the day's Downloads listing; detailed result not available in the supplied log excerpt |
| `fix_silent_count_exit.sh` | Present in the listing; its exact code/result is not shown in the captured execution block |
| `fix_mongodb_spread.sh` | Present in the listing; exact remediation/result not established here |
| `fix_ui_single_run.sh` | Present in the listing; exact remediation/result not established here |
| `fix_assessment_scope_filter.sh` | Present in the listing; exact remediation/result not established here |
| `fix_push_test_value.sh` | Present in the listing; exact remediation/result not established here |
| `check_pg_failover.sh` | Read-only diagnostics ran; see Section 6 |
| `fix_pg_archive_and_failover.sh` | Present in the 16:22 Downloads listing; its execution output/result was not provided in the log excerpt reviewed here |
| `fix_script_permissions.sh` | Present in the 16:36 listing; outcome not established here |
| `fix_confirm_window.sh` | Present in the 16:41 listing; outcome not established here |
| `fix_nr_mongodb_scrape_check.sh` | Present in the 17:05 listing; outcome not established here |
| `check_screenshot_setup.sh` | Read-only check ran; see Section 9 |

Scripts with captured implementation/validation evidence are documented in Sections 1–9. Where the output was missing, confirm the actual script content and execution result before treating it as complete.

---

## 11. Key commands and evidence captured

### Azure PostgreSQL failover status

```bash
kubectl get cluster platform-postgres -n postgres \
  -o jsonpath='Phase: {.status.phase}{"\n"}Current primary: {.status.currentPrimary}{"\n"}Target primary: {.status.targetPrimary}{"\n"}Ready instances: {.status.readyInstances}/{.status.instances}{"\n"}'
```

### Backup status

```bash
kubectl get backup pitr-demo-platform-postgres-1793116272 -n postgres
kubectl describe backup pitr-demo-platform-postgres-1793116272 -n postgres
```

### Archive failure in PostgreSQL logs

```bash
kubectl logs -n postgres platform-postgres-1 -c postgres --since=60m 2>&1 |
  grep -Ei -C 2 'barman-cloud-wal-archive|archive|azure|blob|storage|credential|authentication|authorization|permission|denied|failed|error' |
  tail -80
```

Confirmed output: `WAL archive check failed for server platform-postgres: Expected empty archive`.

### Azure cleanup

`support/check_azure_clean.sh` ran twice: the first run correctly reported resources still in deletion; the second confirmed the environment was clean at that time.

### Screenshot destination

```bash
defaults read com.apple.screencapture location
```

---

## 12. Prioritised outstanding actions

1. **Fix Azure destroy lifecycle for the dedicated PostgreSQL backup storage.** Stop PostgreSQL workloads/cluster in the safe order, then delete its dedicated backup account/container, while preserving `dbplattfdd7c99f20d82dc` and `dbplat-tfstate-rg` used for Terraform state. Confirm the next deploy creates a fresh, empty destination.
2. **Validate PostgreSQL WAL archiving before PITR.** Check `ContinuousArchiving=True` and perform a small backup. Do not start the 900-second PITR demonstration until WAL archiving is healthy.
3. **Re-test failover only after archive health is restored.** Verify CNPG phase, primary role, and SQL query results; do not rely solely on a recovery script's success banner.
4. **Review the v2.5.10 secret-scan failure.** Identify the flagged line without exposing its value, correct it if needed, rerun tests and push checks, then push the commits/tag only when the scan passes.
5. **Verify PMM per scope and missing workload latency metrics.** The sender test and 1,167-send report passed, but the supplied check did not demonstrate the per-scope result set and noted two uncollected latency metrics.
6. **Investigate the Azure tenant error if it recurs.** The precise fix was not captured in the available evidence.
7. **Identify the clipboard-to-folder capture utility** if needed for future evidence capture. The existing macOS screenshot location and local walkthrough server are known, but that particular utility remains unidentified.

## 13. Safety / operational notes

- The custom file `fix_azure_pg_archive_identity.py` was supplied during troubleshooting but is not confirmed executed. Since the user wants disposable backups deleted on destroy, prefer implementing the desired storage cleanup lifecycle instead of changing archive identity as a substitute.
- Do not delete the Terraform state storage account or its resource group as part of PostgreSQL backup cleanup.
- Do not bypass the CNPG `Expected empty archive` check or delete arbitrary Azure storage data outside the dedicated backup account/container.
- Never bypass the Git secret-pattern scan to force-push the v2.5.10 work; inspect the flagged change safely.
- Treat `kubectl config current-context`, target scope, and namespace as mandatory checks when a cloud cluster appears missing or a script reports unexpected resources.
