# Platform changes, week of 19-25 October 2026 (v2.2.22 to v2.4.9)

What changed in the Database Assessment Platform this week, why, and where it lives.
Each section is self-contained: the symptom you would see, the cause, what the platform
does now, the files involved and the version that brought it. Detailed fix steps for many
of these are also in `docs/troubleshooting.md` (search for the same heading words).
Versions: v2.2.22 (19 Oct), v2.3.0 (24 Oct, everything from 19-24 Oct), v2.4.0-v2.4.9 (24-25 Oct).
Still to come: v2.5.0 (assessment results to Splunk, New Relic and PMM) -- `add_assessment_results.sh`
was written and tested but had not been run on 25 Oct.

## How changes are released (VERSION, CHANGELOG, tag, push)

Every change is written up as a version: `VERSION` file, a `CHANGELOG.md` section and a git tag
`vX.Y.Z`, then pushed to GitHub (`the RunShore 1 repository`, branch master).
`scripts/release/release.sh patch|minor` makes the release; `RELEASE_YES=1` skips its own question
when the caller already asked (v2.4.6). Helper scripts in ~/Downloads: `cut_release.sh` (one
"YOUR TURN" box, one y/N question for version + push; keys typed before the box are ignored) and
`push_to_github.sh` (`PUSH_YES=1`; refuses to push secret files or secret-looking values; a fake
key in a test once blocked a push). Releases are made in a clean `git worktree`, then fast-forward
merged, so uncommitted local work is never included.

## Clouds (AWS, Azure, GCP) -- v2.3.0

### Cloud DEPLOY/VALIDATE/DESTROY from any machine
Terraform state and the kubectl connection are stored so any machine can manage a cloud cluster.
The kubectl context is found by cluster name, not a fixed account-specific value. Cloud database
actions run like Kubernetes scope (RECOVER no longer says "Unknown cloud database action").
`platform.env` keeps the cloud provider the caller set (fixed "Unknown CLOUD_PROVIDER: local").

### Azure AADSTS90002 / stale cloud logins
Before Terraform runs, stale `ARM_*` / `GOOGLE_*` login variables are cleared. `terraform init`
retries a new state store and shows Terraform's own error. Azure DEPLOY has the same targets as
AWS/GCP (mysql, mongodb, pmm, newrelic, splunk, full). Azure DESTROY deletes the resource group with
its backup storage accounts.

### Cloud node size, Pending pods, CPU quota
All clouds use 3 worker nodes of 4 vCPU / 16 GB (a MySQL PXC member stayed Pending on 2 nodes;
members restarted on 4 GB nodes). DEPLOY checks the CPU quota before building. GCP stops early when
the zone has no capacity. Region is chosen in setup and ADMIN for every cloud.

### Stuck cluster on DESTROY ("INTERNAL: Failed to delete cluster")
DESTROY recovers stuck clusters on AWS, Azure and GCP (GKE "Failed to delete cluster" included).
Database objects are deleted before their namespaces, so finalizers no longer hang. The cloud scope
is always selectable.

### Backups on the clouds
MongoDB backups go to Google Cloud Storage (GCP) and Azure Blob (Azure), not in-cluster MinIO.
MySQL on Azure got its missing backup storage setup (`setup_azure_backup.sh`); MySQL assessment and
FAILOVER accept Azure Blob and AWS S3. PostgreSQL PITR clone recovery works on AWS and Azure.
Workload images for the clouds come from GitHub Container Registry.

### Sybase on the clouds
Sybase on AWS/Azure/GCP is "available on request": greyed out in the UI with one message everywhere.

## Tests: FAILOVER, REPLICATION, PITR -- v2.3.0

### HA failover and replication on every scope
HA failover and the replication test run on AWS, Azure and GCP (were Kubernetes only).
REPLICATION is a test with one TEST button for every database; the MySQL test removes its replica
afterwards, starts clean every run, and its replica is writable on cloud disks (fsGroup 1001).
REPLICATION SCORECARD shows results for MySQL, PostgreSQL and MongoDB. The non-working HA
START/STOP row was removed from the UI.

### MySQL FAILOVER "Run prepare_assessment.sh first" / orders before != after
MySQL FAILOVER prepares its own assessment state and orders, so it is idempotent and works right
after a PITR test (orders before = orders after).

## MySQL (PXC) -- v2.3.0

### Full-cluster crash does not recover
`crVersion` always equals the PXC operator version, so the operator recovers a full-cluster crash
automatically; VALIDATE checks it. RECOVER reads both PXC crash-report formats (1.19 and 1.20+) and
takes the UUID from grastate.dat.

### MySQL workload says RUNNING but sysbench cannot connect
The MySQL workload runs until STOP and reports every 10 s; RUNNING only when transactions happen.
A crash-looping sysbench is STALLED, and START refuses when HAProxy has no ready pods. START waits for
a restarting node. `cancel_restore.sh` stops a MySQL restore.

## Workload status: RUNNING / DEGRADED / STALLED -- v2.3.0, v2.4.4, v2.4.6

### Workload says RUNNING but hardly anything happens (any database)
One shared rule for every database (`platform/lib/workload_health.sh`): RUNNING only when the
workload really works; DEGRADED when it does less than 1 operation per second or 10% or more of
operations fail; STALLED when nothing new happens. A repeated START reports the real state instead
of "already running". Kubernetes reads the workload pods; Docker reads each workload's log file
(`platform/lib/workload_log_health.sh`, stale after 60 s). Sybase rates are measured between the last
two batches and a failed batch counts as 100 rows. Tests: `bash platform/lib/workload_health_test.sh .`
and `bash platform/lib/workload_log_health_test.sh .`

### Sybase workload START when assessmentdb is missing
Sybase workload START creates `assessmentdb` when it is missing (safe to repeat).

## Sybase -- v2.4.5

### Sybase "FAIL: data_dev missing" / assessmentdb gone after a restart
Cause: the Sybase master device lived in the container, so a container restart lost all devices.
Now the master device and install files (/opt/sap/data) are on their own PVC `sybase-master` (2Gi),
filled once from the image by the `seed-master` init container; RUN_SYBASE `-c` points at
`/opt/sap/data/SYBASE.cfg`. Verified: 17 devices, "number of devices" 20 and assessmentdb survived a
pod restart. Manifest: `db-platform/sybase/manifests/kubernetes/sybase.yaml`; `build_storage.sh`
requires the PVC.

## Local Kubernetes (minikube) and the Mac -- v2.4.1, v2.4.2

### Pods restart in waves, "Node is not ready", "TLS handshake timeout"
minikube was a fixed 4 CPUs / 6.5 GB, which starved etcd and MySQL. DEPLOY now sizes minikube from
Docker Desktop: all CPUs, memory minus 3 GiB (`platform/local/minikube/deploy.sh`). A running minikube
can be resized with `docker update --cpus --memory --memory-swap`. A Mac that sleeps also pauses
everything (sleep settings were left unchanged at the user's request).

### "not available (Failed to fetch)" for Show password and other buttons
The app's web server (Vite) exited with "read EIO" when its terminal went away. The proxy, Vite and the
backend are now started with no terminal input (`scripts/runtime/manage-stack.sh`, `< /dev/null`).
Restart the app: `bash scripts/runtime/manage-stack.sh stop` then `full`.

### Docker out of disk space
Containers are removed with their volumes, the Linux machine supports `--remove-all`,
`free_disk_space.sh` and a DISK SPACE button free space; VALIDATE and RECOVER check disk space for
every database.

## Setup, install and release bundle -- v2.3.0

Setup installs every missing tool on macOS (vendor downloads, mongosh via npm, no Homebrew source
builds on Intel). A client setup guide exists (`docs/CLIENT_SETUP.md`; Linux in testing). The release
bundle replaces the author's email with `your_email` in every packaged file. `patch_scripts/` holds
personal downloads and is never committed.

## Monitoring tools: Splunk, PMM, New Relic

### Splunk: where are the charts? (dashboards) -- v2.3.0
Splunk DEPLOY installs "Database platform - live overview" (all databases) and one
"Workload - <database>" dashboard per database with the same layout, generated from one source
(`observability/splunk/dashboards/build_workload_dashboards.py`). Installed through Splunk's REST API on
port 8089 (`observability/splunk/lib/install_dashboards.sh`).

### Splunk slow when changing the time range -- v2.3.0
Dashboards use base searches with post-processing: 4 searches per refresh instead of 20.

### Splunk shows no workload or database stats -- v2.3.0, v2.4.6
A feed sends every database workload's progress (ops/sec, latency, errors) as sourcetype
`dbplat:workload`, plus database internals (InnoDB, pg_stat_database, serverStatus, ASE) and CPU/memory
per container every 30 s (`observability/splunk/lib/workload_to_splunk.py`, `workload_feed.sh`).
Kubernetes posts to HEC through kubectl exec; Docker posts to localhost:18088 (v2.4.6).

### Dashboard does not update by itself -- v2.4.2
Splunk and PMM workload dashboards refresh every 30 s.

### Dashboard links in CONNECTION INFO -- v2.3.0, v2.4.0
CONNECTION INFO shows a "Dashboard (<database>)" link for each deployed database and each monitoring
tool. Link records live in `runtime/state/<tool>/dashboards.json` (gitignored); the backend reads them
(`ui/backend/routes/observability_dashboards.go`). CONNECTION INFO also shows the password for every
database and scope.

### Splunk or PMM page "Unable to connect" or hangs -- v2.3.0, v2.4.3
The local web links are kubectl port-forwards: Splunk localhost:18000, PMM https://127.0.0.1:18443.
`platform/lib/keep_forwarding.sh` restarts the tunnel when it exits ("lost connection to pod") and
when it hangs (the page is checked every 20 s; two misses restart it).

### New Relic dashboards -- v2.4.0
Same five dashboards as Splunk/PMM (Database Assessment Overview, Workload - MySQL/PostgreSQL/
MongoDB/Sybase), installed through NerdGraph by
`observability/newrelic/dashboards/install_dashboards.sh` (run by New Relic DEPLOY). They need a
**New Relic User API key** (starts with `NRAK-`) saved in ADMIN as NEW_RELIC_USER_API_KEY; the licence
key can only send data. Without it DEPLOY prints "New Relic dashboards skipped". EU accounts use
one.eu.newrelic.com / api.eu.newrelic.com. Create the key: New Relic -> your name -> API keys ->
Create a key -> type User.

### Create the New Relic dashboards from the command line
Without saving the key in ADMIN, from the repo folder:
`read -rsp "New Relic User API key: " NEW_RELIC_USER_API_KEY; echo; export NEW_RELIC_USER_API_KEY`
then `bash observability/newrelic/dashboards/install_dashboards.sh` then `unset NEW_RELIC_USER_API_KEY`.
The installer picks queries that really return data, updates existing dashboards and writes the
CONNECTION INFO links. By hand: convert a file such as `dbplat-workload-mysql.json` to a NerdGraph
DashboardInput with jq (first query of each panel) and call `dashboardCreate` on
https://api.eu.newrelic.com/graphql with an `API-Key` header (that only creates, never updates).
New Relic's own CLI also needs the User key.

### New Relic licence check false alarms, MongoDB and MySQL registration -- v2.3.0
Only a real HTTP 403 counts as a rejected licence (no timestamp false positives). MySQL is registered as
a remote-monitoring entity. MongoDB exporter uses serverStatus + dbstats collectors on every scope,
is scraped by label, REGISTER checks the real scrape, UNREGISTER removes the exporter, and the app shows
MongoDB + New Relic registration status. Cloud New Relic kubelet agent is privileged (fixed
CrashLoopBackOff).

### Cannot DESTROY a monitoring tool while databases are registered -- v2.3.0
Guardrail: DESTROY of Splunk, PMM or New Relic is refused while databases are still registered with it
(all scopes). Registration status: no database means no registration, so a leftover record never
shows TRUE or blocks DESTROY.

### PMM token without opening the PMM web page -- v2.4.7
PMM DEPLOY and VALIDATE run `observability/pmm/lib/ensure_token.sh` before checking the token: if ADMIN
has no PMM_SERVER_TOKEN, or PMM rejects it (new install, new Docker container), it creates the Admin
service account `dbplat-platform` and a token through PMM's API with the admin password the platform
already holds (Secret `pmm-secret`), and saves it in ADMIN. A working token is kept. `tools/pmm_start.sh`
is no longer needed to get a token. Test: `bash observability/pmm/lib/ensure_token_test.sh .`

### PMM DEPLOY: "Local port 18443 is already in use" -- v2.4.7
Cause: the PMM page was opened before DEPLOY with `tools/pmm_start.sh` (same tunnel, but not DEPLOY's
own). `observability/pmm/deploy/kubernetes/web_access.sh` now recognises a kubectl port-forward to
`svc/monitoring-service 18443:443` and replaces it with the self-restarting one; any other program on
the port is never stopped. Test: `bash observability/pmm/deploy/kubernetes/web_access_test.sh .`

### PMM alert "Query Analytics API is down on pmm-server"
Normal right after PMM starts: qan-api2 waits for ClickHouse inside PMM and the alert clears by itself.
If the Query Analytics page loads ("No queries available"), qan-api2 is up.

### PMM Query Analytics empty / "No Kubernetes MongoDB resources detected" -- v2.4.8
Two causes. PMM DEPLOY looked for Kubernetes kind `mongodb`, but the Percona operator's kind is
`perconaservermongodb` (`psmdb`), so MongoDB was never registered (PostgreSQL now uses the exact kind
`clusters.postgresql.cnpg.io`). And MongoDB only sends queries when its profiler is on (MySQL uses
perfschema, PostgreSQL pg_stat_statements, already on). The profiler is on, 1 in 100 operations:
Kubernetes `db-platform/mongodb/manifests/values.yaml` (`operationProfiling: mode all,
slowOpThresholdMs 200, rateLimit 100`; changing it restarts the 3 MongoDB pods one at a time),
Docker `mongod --profile 1 --slowms 0 --slowOpSampleRate 0.01`. Confirmed on 25 Oct:
mongodb_profiler_agent Running. In PMM: Query Analytics, last 15 minutes, Service type = mongodb.

### PMM Registration stays TRUE after UNREGISTER (Kubernetes) -- v2.4.9
Cause: REGISTER adds the database through the pmm-client pod; UNREGISTER checked the PMM server pod's
own `pmm-admin list`, which never shows those services, said "already absent" and removed nothing,
while Registration status reads PMM's full inventory. Now
`observability/pmm/registration/kubernetes/inventory.sh check|remove <mysql|mongodb|postgres>` uses the
same rule as the status (PMM inventory, service type, name containing the cluster name; PMM's own
pmm-server-* ignored). UNREGISTER ends with `remove` and fails if anything is left; VALIDATE runs
`check` (the PMM VALIDATE scripts were missing; MySQL pointed at a wrong path).

### Docker scope parity -- v2.4.6
Docker has the same workload status rule and the same Splunk feed and dashboards as Kubernetes.
Splunk Docker DEPLOY starts the feed and installs the dashboards; DESTROY stops the feed.

## Other app changes -- v2.3.0

ACTIVITY shows a live run timer and total duration for every action. Reset Stack stops everything in
flight first (assessments, restores, tests, workloads; all databases). Helm 4: a redeploy that hits a
field-ownership conflict is retried once with `--force-conflicts` (`platform/lib/helm_compat.sh`).
Env files keep the caller's SCRIPT_DIR (mysql.env, pmm.env). DEPLOY logs dropped a misleading
PostgreSQL storage line.

## Open items at the end of the week

- v2.5.0 not yet run: `add_assessment_results.sh` builds `runtime/results/results.jsonl` from PITR,
  FAILOVER and REPLICATION evidence (test IDs such as MYSQL-PITR-ORDER-5001, with the platform version
  at the time), sends results to Splunk (`dbplat:assessment`), New Relic (`DbplatTestResult`) and PMM
  (`dbplat_test_*` metrics) and adds "Assessment - <database>" dashboards and links.
- New Relic dashboards wait for the New Relic User API key (NRAK-) in ADMIN.
- The ASSESSMENT STOP button is still a placeholder.
- A full Docker-scope test (one database + Splunk on Docker) is still to do.
