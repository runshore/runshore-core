# Platform changes, 27 October to 1 November 2026 (v2.5.0 to v2.5.17, then the work that followed)

What changed in RunShore, why, and where it lives. Each section is self-contained: symptom,
cause, what the platform does now, files and version. Earlier: `docs/history/2026-W44-platform-changes.md`
(v2.4.10 to v2.4.23). Next: `docs/history/2026-W45-platform-changes.md`. The same fixes are in
`docs/troubleshooting.md` under the headings quoted below.

Most faults this week were found on the clouds (Azure AKS and GCP GKE on 27 October) and fixed on
every scope and database, following the consistency rule.

## Releases at a glance (all 27 October)

| Version | Change |
|---|---|
| v2.5.0 | Test results in Splunk, PMM and New Relic: results ledger with test IDs and versions; Assessment dashboards in all three tools |
| v2.5.1 | CONNECTION INFO: PMM and Splunk on the clouds show their load balancer address |
| v2.5.2 | REGISTER refuses up front when the database is not deployed; scripts say "Found: 0" instead of exiting silently |
| v2.5.3 | Azure and GCP orchestrators export SCOPE like AWS |
| v2.5.4 | Week log 26 October for Ask AI, with NRQL / SPL / PromQL query library |
| v2.5.5 | MongoDB members on separate nodes when the cluster has enough nodes |
| v2.5.6 | Azure deploys PostgreSQL with the full deploy.sh (creates backup storage) |
| v2.5.7 | One action at a time; the screen stays busy until the action really ends |
| v2.5.8 | Assessment dashboards: Scope picker in Splunk, PMM and New Relic |
| v2.5.9 | Test results reach PMM on every scope |
| v2.5.10 | ADMIN checks every value before saving |
| v2.5.11 | Test value no longer shaped like an Anthropic key (push safety check) |
| v2.5.12 | PostgreSQL: own WAL archive name per deployment; failover tests record evidence and the FAIL reason |
| v2.5.13 | Scripts executable again (run permission lost in v2.5.9 / v2.5.12) |
| v2.5.14 | A late plan never reopens the Confirm window |
| v2.5.15 | New Relic REGISTER (MongoDB): exporter check works on every cluster |
| v2.5.16 | PostgreSQL on GCP: backup key reused only while GCP still has it |
| v2.5.17 | GCP backup setup waits for a new service account before binding bucket roles |

## Assessment results in the monitoring tools (v2.5.0, v2.5.8, v2.5.9)

### Where are the test results? (v2.5.0)
**Before:** the outcome of a PITR, failover or replication check stayed in its own log folder only.

**Now:**
- Every check becomes one record in `runtime/results/results.jsonl`, written by `platform/lib/results_ledger.py`.
  - Test IDs look like `MYSQL-PITR-ORDER-5001`.
  - Each record holds the platform version and commit that ran it.
- `platform/lib/ship_results.sh` sends each deployed tool what it hasn't had yet:
  - Splunk: `sourcetype=dbplat:assessment`
  - New Relic: `DbplatTestResult`, using the insert key and account ID from ADMIN
  - PMM: metrics `dbplat_test_result`
- Every tool has an Assessment dashboard per database.

### Pass rate for one scope (v2.5.8)
- Every Assessment dashboard (four databases, three tools) has a Scope picker, and every panel follows it.
- Built by `observability/<tool>/dashboards/build_assessment_dashboards.py` and installed by each tool's DEPLOY.

### PMM Assessment dashboards empty for AWS / Azure / GCP (v2.5.9)
**Symptom:** "PMM refused the import".

**Cause:** on the cloud PMM pod, kubectl prints `Defaulted container "pmm" out of: pmm, pmm-init`.
1. The results sender read that note as PMM's answer.
2. It counted the first batch as refused.
3. It stopped, so the cloud runs never arrived.

**Fix:**
- `platform/lib/ship_results.py` (`import_answer`) reads PMM's answer separately from kubectl's notes.
- A real refusal now shows its reason.
- Test: `python3 platform/lib/ship_results_pmm_test.py`.

## Cloud scopes (v2.5.1 to v2.5.6, v2.5.12, v2.5.15 to v2.5.17)

### PMM / Splunk on AWS, Azure, GCP: "127.0.0.1 refused to connect" (v2.5.1)
**Cause:** CONNECTION INFO always showed the local port-forward (`https://127.0.0.1:18443`,
`http://localhost:18000/`), which only exists on local Kubernetes.

**Fix:** `ui/backend/routes/connectioninfo_loadbalancer.go` (`serviceLoadBalancerAddress`) reads the
LoadBalancer service:
- AWS gives a hostname; Azure and GCP give an IP.
- It shows `https://<address>/graph/login` for PMM and `http://<address>:8000/` for Splunk.

### REGISTER when the database is not deployed (v2.5.2)
**Symptom:** on Azure, SPLUNK REGISTER (MongoDB) stopped after "[STEP 1] Validate prerequisites" with no reason.

**Cause:**
- `kubectl get psmdb` failed because the MongoDB operator wasn't installed.
- `set -e` with `pipefail` ended the script before its message.

**Fix:**
- The app refuses REGISTER up front with "[BLOCKED] ... DEPLOY <database> first", for every database, tool and scope.
- The count scripts report "Found: 0" when the resource type doesn't exist.

### Azure/GCP DESTROY: "workload stop failed; aborting destroy" (v2.5.3)
**Cause:**
- The app runs `platform/cloud/<cloud>/orchestrator/destroy.sh <db>` without `SCOPE=`.
- AWS's orchestrator exports `SCOPE="aws"` itself; Azure and GCP did not.
- So the first destroy step stopped the workload for scope `kubernetes`, the local minikube, and failed.

**Fix:** Azure and GCP deploy.sh and destroy.sh export `SCOPE` right after `CLOUD_PROVIDER`.

**By hand:** `SCOPE=azure bash db-platform/<db>/workload/kubernetes/stop.sh`.

### MongoDB DEPLOY/VALIDATE: "MongoDB members span 2/3 nodes" (v2.5.5)
**Cause:** `antiAffinityTopologyKey: "none"` is needed for single-node minikube, but it applied on every scope,
so two members could be scheduled on the same node.

**Fix:** `deploy/kubernetes/deploy_cluster.sh` counts Ready nodes:
- With at least as many nodes as members, it uses `kubernetes.io/hostname`, one member per node.
- With fewer nodes, it keeps "none".
- `MONGODB_ANTI_AFFINITY` overrides the choice.

### Azure PostgreSQL PITR: "Backup still walArchivingFailing" (v2.5.6)
**Symptom:** barman reported "Can't connect to cloud provider".

**Cause:**
- The storage account had been removed by an earlier Azure teardown.
- The Azure orchestrator skipped `db-platform/postgres/deploy/kubernetes/deploy.sh`, so nothing recreated it.

**Fix:** Azure deploys PostgreSQL with the full deploy.sh, like AWS and GCP. It runs
`setup_postgres_backup_creds_azure.sh`, which creates the account and container when they are missing.

### PostgreSQL backup stuck at "walArchivingFailing" after a redeploy (v2.5.12)
**Cause:**
- CloudNativePG only archives WAL into an empty location.
- Every deployment archived to `<backup location>/platform-postgres/`, so a redeployed cluster found the old WAL there.

**Fix:**
- Each new cluster gets its own `serverName`, `platform-postgres-<UTC time>`, in the AWS, Azure, GCP and MinIO templates.
- DEPLOY on a running cluster keeps its existing name.
- PITR restores from the name in the running cluster's spec.

### NEW RELIC REGISTER (MongoDB): "Exporter NOT reachable inside the cluster" (v2.5.15)
**Symptom:** seen on AKS while the exporter was answering.

**Cause:** the check used `kubectl run -i --rm`:
- On a slower cluster the pod can finish before kubectl attaches, so there is no output.
- A cluster policy can refuse the pod, so there is no reason.

**Fix:** `platform/lib/k8s_run_once.sh`:
- Starts the pod, waits for it to finish, then reads its log.
- Says why when the pod did not run.
- The check tries 3 times.

### PostgreSQL on GCP: "invalid_grant: Invalid JWT Signature" (v2.5.16)
**Cause:**
- The backup service account had been recreated, so the saved key no longer existed in GCP.
- The setup reused the saved file anyway.

**Fix:**
- `setup_postgres_backup_creds_gcp.sh` reuses a saved key only while GCP still lists it.
- Otherwise it sets the file aside as `*.stale-<time>` and makes a new key.
- `create_gcp_backup_secret.sh` always writes the secret from the current key.

### GCP DEPLOY: "Service account ...-backup... does not exist" (v2.5.17)
**Cause:** GCP needs a moment before a new service account is visible to Cloud Storage.

**Fix:** `platform/lib/gcp_bucket_bind.sh` retries the bucket permission for up to 2 minutes, on that answer only.
It is used by the PostgreSQL, MySQL and MongoDB GCP setups.

## The UI and ADMIN (v2.5.7, v2.5.10, v2.5.14)

### The screen goes idle while an action is still running (v2.5.7)
**Symptom:** on Azure, POSTGRESQL DEPLOY started twice, 3 s apart, from a double click on CONFIRM.

**What happened:**
1. The second copy failed at once and set the screen to idle.
2. The real deploy ran for 3 more minutes, with ACTIVITY empty and the buttons free.

**Fix:**
- One action at a time, decided at the click (`ui/frontend/src/hooks/usePipeline.js`, `pipelineInFlight`).
- A repeat of a running command joins it instead of starting another copy.

### Confirm Action does nothing; only Abort Task closes the window (v2.5.14)
**Cause:** a plan that arrived late reopened the confirm window after DEPLOY had started, and its Confirm did nothing.

**Fix:**
- Extra clicks are ignored while a plan loads.
- A late plan never reopens the window.
- Confirm while something is running closes the window and says why.

### "secrets.env: line N: ...: command not found" on every action (v2.5.10)
**Cause:** the Anthropic key was saved in ADMIN with a label and spaces, and the settings file is read with `source`.

**Fix:** ADMIN trims spaces and line breaks. It refuses, with the reason and without saving, any value that
contains a space, line break, quote or `$ \ ; & | < > ( )`.
- The Anthropic key must start with `sk-ant-`.
- Code: `ui/backend/routes/admin_value_formats.go` (`checkStorableValue`).

## Tests and evidence (v2.5.11 to v2.5.13)

### A FAILOVER test fails: what did the cluster do? (v2.5.12)
- The failed run's log ends with "FAILOVER EVIDENCE": cluster status, pod roles, the operator's failover lines
  and events (`platform/lib/failover_evidence.sh`, for MySQL, PostgreSQL and MongoDB).
- Then it shows `[FAIL] <reason>`.
- The reason survives a DESTROY, and the results ledger records FAIL with it.

### Failover tests failed with "Permission denied" (v2.5.13)
**Cause:** scripts lost their run permission in the v2.5.9 and v2.5.12 commits.

**Fix:** the run permission was restored.

**Lesson:** check `git diff --summary` for mode changes before a release.

### Push safety check refused a test value (v2.5.11)
**Cause:** a test fixture was shaped like an Anthropic key.

**Fix:** it was renamed so secret scanners don't flag it. No real key was involved.

## Work after v2.5.17 (28 October to 1 November; committed on 7 November in checkpoint 4a9dc36)

None of this work was in a release; it was committed on 7 November in checkpoint 4a9dc36.

- **Kubernetes Monitor** (`platform/monitoring/kubernetes/k8s_watch.sh`, 31 October).
  - Read-only, for minikube, EKS, AKS and GKE, with scopes from `shared/config/scopes.json`.
  - Shows nodes, pods, events, `top`, logs, describe and previous logs.
- **Run Diagnostics in ACTIVITY with built-in search** (`DiagnosticsView.jsx`, 1 November).
  Jumps to each kubectl section from the gateway's `===== <pod> | <LABEL> =====` headers.
- **Insights > Report** (`POST /api/v1/insights/:platform`, `platform/lib/insights.sh`, `workload_insights.py`, 1 November).
  - A read-only report on one database and scope.
  - Saved under `runtime/evidence/insights/`.
- **Platform Overview dashboards** in Splunk, PMM and New Relic (`build_platform_overview.py`, 1 November).
  - The same layout in all three tools.
  - Auto-refresh is off, so screenshots stay steady.
- **Scoreboard TIMINGS** (`ui/backend/routes/scoreboard_timings.go`). How long each test took, from the results ledger.
- **Docker scope hidden** from the scope bar and scoreboard (1 November). Local now means minikube; the code
  and evidence are kept.
- **Slate theme** across all windows (1 November).
- **Read-only `check_*` scripts** under `tools/`, for clouds, databases and replication. They are reference
  material for Ask AI.

### PXC PITR restore: "no bucket in storage" (late October)
**Cause:** the restore spec was missing the required `pitr.backupSource` field. It was not an operator bug.

**Fix:** the MySQL PITR restore includes `pitr.backupSource`.

## Open items (1 November)

- An Ask AI tool for Kubernetes monitor state was designed, but not built yet.
- PMM3, New Relic and Splunk data are not yet in the Kubernetes monitor.
- Stale-data warnings exist only in the Containers tab.
