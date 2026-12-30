# Known failures and fixes

Real failures seen while building and testing RunShore on Kubernetes (K3s with containerd locally, and AWS EKS, Azure AKS and Google GKE), each with its cause and fix. Entries describing retired or developer-only setups were left out. Use `bash scripts/install/linux_host.sh validate` first: it is read-only and shows the host state.

Each entry names the screen or script where the symptom appears. Where an entry says a feature is not implemented for a cloud, that was the state when the entry was written; check `docs/progress-and-status.md` for the current status.

### REGISTER ENABLE: "No such container: pmm-client"
**Why:** in releases before v2.2.14, registering a database did not start the
PMM client first.
**What to do:** update to v2.2.14 or later. Registering now starts the PMM
client when needed and keeps it running for the other databases.

### `mysqld_exporter` / `postgres_exporter` / `mongodb_exporter` shows "Unknown"
**Why:** normal straight after REGISTER ENABLE; PMM has not received the first
report yet.
**What to do:** wait about a minute, then VALIDATE again. If it stays
"Unknown", check that the database container is running.

### DESTROY refused: "still actively registered in PMM"
**Why:** a safety check — destroying a database that PMM still monitors
leaves broken entries in PMM.
**What to do:** press **REGISTER DISABLE** first, then **DESTROY**.

## MongoDB

### MongoDB DEPLOY: "pull access denied for local/minio-community"
**Why:** releases before v2.2.14 used a MinIO image that only existed on the
developer's machine.
**What to do:** update to v2.2.14 or later (it uses public MinIO images that
are downloaded automatically).

### MongoDB WORKLOAD START: "Java executable not found" / "Java is required"
**Why:** the MongoDB workload (YCSB) is a Java program.
**What to do:** inside the Linux environment that runs RunShore (native Linux,
WSL 2 Ubuntu, or the Ubuntu Lima guest on macOS), run:
`bash scripts/install/install_prereqs_linux.sh --only clients`.
Then press WORKLOAD START again. Do not install Java on the macOS host.

---

## Setup

### The setup wizard opens and closes at once ("terminated cleanly")
**Why:** the terminal type (TERM) was not set, so the wizard cannot draw.
**What to do:** fixed in v2.2.15. On older releases, set it first:
`TERM=xterm-256color bash setup/setup.sh`.

---

## ADMIN panel

### Splunk licence shows "Failed to fetch"
**Why:** Splunk is not deployed yet, so there is nothing to ask.
**What to do:** deploy Splunk first; the licence status appears then.

### ADMIN shows "No credentials relevant to this scope"
**Why:** usually the platform backend is not answering (see "Failed to fetch"
below), so the list cannot load.

---

## Observability (Splunk)

### Splunk DEPLOY: "Missing platform configuration: platform/config/platform.env"
**Why:** releases before v2.2.16 did not include this settings file.
**What to do:** update to v2.2.16 or later -- the platform creates it on first
start from `platform/config/platform.env.example` (with a random Splunk admin
password unless you set one in setup / ADMIN).

---

## Platform UI

### "[EXECUTION ERROR] Failed to fetch", Engine and Telemetry show NONE
**Why:** the page loads but the platform backend (API) does not answer —
typically while the platform restarts (setup restarts it when it finishes).
**What to do:** wait a few seconds and reload. If it stays, check with
`bash scripts/runtime/manage-stack.sh status` and start it with
`bash scripts/runtime/manage-stack.sh start`.

---

## Developer test machine (`linux_stage_docker.sh`)

These apply only to the Linux test machine used to test releases.

### PMM web UI address
`https://localhost:8443` on the Mac (PMM listens on 18443 inside the test
machine; the forwarder maps it). Accept the certificate warning.

### New Relic DEPLOY: "Required New Relic image is not available"
**Why:** releases before v2.2.18 expected a pre-built image that only existed on the
developer's machine.
**What to do:** update. DEPLOY now builds the New Relic assessment image itself the
first time (a few minutes; it downloads the New Relic agent). Nothing to do by hand.

### New Relic DEPLOY: "New Relic licence key is not set"
**What to do:** enter your New Relic licence key in ADMIN (or in setup), then press
DEPLOY again. Find the key in New Relic: your user menu -> API keys -> INGEST - LICENSE.

### New Relic REGISTER: "NRIA_LICENSE_KEY not set" (while DEPLOY works)
**Why:** releases before v2.2.18 let DEPLOY and each database's REGISTER look for the
licence key in different settings files.
**What to do:** update. All of them now use one lookup (ADMIN first). If the key is
really missing, the message says: enter it in ADMIN or setup, then try again.

### PostgreSQL REGISTER (Splunk, Kubernetes): "marker did not appear in the PostgreSQL container log"
**Why:** releases before v2.2.18 audited every SQL statement (pgaudit.log = all). Under a
workload that is ~65 log lines per second, so REGISTER's check line scrolled past the
"last 200 lines" it looked at; the log forwarder also fell behind ("mem buf overlimit")
and re-sent all history on every restart.
**What to do:** update and press REGISTER ENABLE (Splunk) again. PostgreSQL now audits
structure and permission changes (pgaudit.log = ddl, role), REGISTER checks by time, and
the forwarder resumes where it stopped. A running cluster picks the new setting up on
REGISTER or the next DEPLOY; no restart is needed.

### PostgreSQL PITR (Kubernetes): "Backup did not complete (last phase: running)"
**Why:** releases before v2.2.18 waited only 2 minutes for the base backup. A first backup
of a busy database (workload running) often takes longer; the backup itself was fine.
**What to do:** update and run the PITR demo again (it now waits up to 15 minutes and
shows progress every 30 seconds). Stopping the workload first makes it faster.

### "platform/config/local.env: No such file or directory"
**Why:** local.env is a developer settings file (cloud keys) and is not shipped; releases
before v2.2.18 had scripts that required it.
**What to do:** update. The file is now optional; New Relic, AWS and other keys come from
ADMIN / setup.

### New Relic REGISTER (PostgreSQL, Kubernetes): "Monitoring secret manifest unavailable"
**Why:** the manifest holds a password and is not shipped; releases before v2.2.18 required it.
**What to do:** update and press REGISTER again. The platform now creates the monitoring
user's Secret itself with a generated password (never shown) and reuses it afterwards.

### PostgreSQL DESTROY (Kubernetes) finished while a pod was still stopping
**Why:** releases before v2.2.18 reported DESTROY done as soon as the cluster object was
deleted; its pods then took up to 3 more minutes to stop (waiting for the monitoring tools'
connections). **Now:** DESTROY waits until the pods and namespace are gone, and PostgreSQL
stops within about 15 seconds. If DESTROY still reports the namespace, it lists what is left.

### New Relic REGISTER MongoDB (Kubernetes): "MONGODB_URI_USER: unbound variable"
**Why:** releases before v2.2.18 had a typo in the MongoDB exporter's connection address, so
registration stopped at step 6 ("no objects passed to apply"). **What to do:** update and
press REGISTER -> ENABLE for MongoDB with New Relic again.

### New Relic REGISTER MongoDB (Kubernetes): exporter CrashLoopBackOff (StartError 128)
**Why:** releases before v2.2.18 started percona/mongodb_exporter through /bin/sh, which that
image does not have. **What to do:** update and press REGISTER -> ENABLE for MongoDB with New
Relic again; the exporter now runs directly and registration checks it is logged in.

### MongoDB PITR (Kubernetes): "there is no oplogs that can cover the date/time"
**Why:** releases before v2.2.18 waited a fixed 90 seconds for the oplog to be archived; PBM
had not always saved the chunk covering the recovery target yet. **Now:** the assessment waits
until PBM's archived oplog covers the target (up to 10 minutes, MONGODB_PITR_OPLOG_TIMEOUT).
If it still fails, it prints the archived ranges: check backup.pitr.enabled and oplogSpanMin.

### "Permission denied" (exit 126) when pressing a button
**Why:** some shell scripts were stored without the execute permission, and the UI runs some
scripts directly. Fixed in v2.2.18: every `*.sh` ships executable. On an older install:
`find ~/database-assessment-platform-v* -name '*.sh' -exec chmod 755 {} +`

### DEPLOY stopped: envsubst: command not found
**Why:** releases before v2.2.18 rendered Kubernetes manifests with envsubst, which comes
from gettext and is missing on a clean Linux or Mac. **Now:** the platform carries its own
stand-in (shared/bin/envsubst.py, python3) and uses it when envsubst is not installed.
Nothing to install.

### MySQL WORKLOAD START (Kubernetes): "/vendor/sysbench-1.0.20.tar.gz": not found
**Why:** releases before v2.2.18 left out the sysbench source the MySQL workload image is
built from (the file was git-ignored). **Now:** the release carries it; WORKLOAD START
builds the image (a few minutes the first time) and reuses it after that.

### PMM REGISTER (Kubernetes): Internal server error.. Please check username and password.
**Why:** the PMM server's own agent kept the admin password from when it was first set up;
after the password changed, REGISTER/UNREGISTER sent the stale one. **Now:** every add and
remove passes the current password itself.

### New Relic refused the licence key (HTTP 403) / no data in New Relic / newrelic-logging restarts
**Why:** the licence key the platform used no longer existed in New Relic (deleted or rotated).
New Relic refused all data; the log shipper crash-looped and nothing reached New Relic, although
DEPLOY and REGISTER reported success. **Now:** New Relic DEPLOY and REGISTER test the key with
New Relic first and stop with "New Relic refused the licence key". **Fix:** New Relic -> API keys
-> Create a key -> INGEST - LICENSE; enter it in ADMIN (New Relic licence key); press New Relic
DEPLOY. A licence key does not expire: enter it once. Kubernetes DEPLOY copies a changed ADMIN key
into the cluster and restarts the agents.

### Cloud DEPLOY STOPPED -- "not logged in to AWS / Azure / gcloud"
**Why:** DEPLOY acts as whoever the cloud CLI (aws, az, gcloud) is logged in as. Entering the
AWS key or GCP project in setup / ADMIN did not log the CLI in, so a fresh machine stopped here.
**Now:** setup (bash setup/setup.sh) and the top-row VALIDATE connect the CLI first, then run the
same check DEPLOY runs and say READY TO DEPLOY or NOT READY TO DEPLOY with the reason
(platform/lib/cloud_login.sh <aws|azure|gcp>). AWS: the ADMIN access key and region go into the
AWS CLI profile when it has no login yet. GCP: gcloud auth login (in setup), then the ADMIN project.
Azure: az login --use-device-code (in setup). An existing working login is never replaced; from the
web UI, VALIDATE says which command to run instead of signing in.

### Setup will not Finish: PMM Server Token not set
**Why:** MySQL is always deployed with PMM, and setup required the PMM token -- but the token
can only be created in PMM after PMM DEPLOY, so on a fresh machine setup could never finish.
**Now:** setup shows the token as "after PMM DEPLOY (create it in PMM)" and finishes without
it; the summary lists it under "Later:". After PMM DEPLOY: PMM -> Administration -> Service
accounts -> add a token, then enter it in ADMIN (PMM Server Token). The setup keys R (reload),
A (all) and Q (quit) now work in either case.

### Cloud DEPLOY STOPPED -- not logged in, although the ADMIN key is valid
**Why:** only setup and VALIDATE connected the cloud CLI from ADMIN; pressing DEPLOY first
still stopped ("Account of ADMIN key" shown, "AWS identity: NOT logged in").
**Now:** DEPLOY and DESTROY (AWS, Azure, GCP) connect the CLI from ADMIN first, then run
their check. Azure and gcloud still need one sign-in (setup, or az login / gcloud auth login).

### Cloud DEPLOY: Kubernetes API unavailable for scope 'aws' (database deployed, validation failed)
**Why:** shared/config/scopes.json held a fixed, account-specific AWS context
(.../cluster/platform-eks-dev) and a GCP placeholder; on any other account or cluster name
the validation step pointed kubectl at a context that does not exist. **Now:** scopes.json
holds the platform cluster name and resolve_scope.sh, the UI proxy and the backend use this
machine's kubectl context for it (EKS ARN, GKE gke_..._<name>, AKS name). Run VALIDATE again.

### Cloud New Relic: nrk8s-kubelet pods CrashLoopBackOff (no hosts, no PostgreSQL metrics; logs arrive)
**Seen:** `kubectl get pods -n newrelic` shows newrelic-bundle-nrk8s-kubelet-* 0/2 or 1/2
CrashLoopBackOff; agent log: `can't create data directory: /var/db/newrelic-infra/data ...
refusing to reuse unsafe path ... read-only file system`. New Relic Hosts lists no cluster nodes.
**Why:** New Relic infra agent 1.80.x bug (github.com/newrelic/infrastructure-agent/issues/2333):
run as non-root, the agent rejects its root-owned data folder and cannot delete it on the
read-only disk. The cloud deploy (deploy_newrelic_stack.sh) forced privileged=false; every
other New Relic deploy uses the chart default (privileged). **Now:** the cloud deploy is
privileged too. Press New Relic DEPLOY again, then REGISTER the database. Check:
`kubectl get pods -n newrelic` (kubelet pods 2/2 Running) and in New Relic
`FROM PostgresqlDatabaseSample SELECT count(*) FACET displayName SINCE 10 minutes ago`.

### Cloud PostgreSQL PITR: [NOT IMPLEMENTED] AWS/Azure PITR clone recovery is not yet implemented
**Why:** the PITR demo's clone step existed only for Kubernetes (MinIO) and GCP; AWS and Azure
were placeholders. Backup and WAL archiving to S3 / Azure Blob already worked. **Now:**
create_pitr_clone_cluster_cloud.sh recovers platform-postgres-pitr from the live cluster's own
backup store (bucket/container, endpoint and credentials Secret read from platform-postgres), so
nothing is configured twice; the source cluster is never touched. Run the PITR action again.
Clean up afterwards: db-platform/postgres/pitr/destroy/destroy_pitr_clone.sh.

### Cloud DEPLOY: "[ERROR] terraform init failed in platform/cloud/<cloud>/.../live/dev"
**Why:** Terraform's own error was hidden, and a Terraform state store created seconds earlier
(new Azure storage account, S3 / GCS bucket) is often not usable straight away. **Now:**
terraform init is tried 3 times, 10s apart, and if it still fails the log shows Terraform's own
last lines (indented under the [ERROR]) -- read those for the real cause (permissions, network,
subscription). Press DEPLOY again.

### Azure DEPLOY: terraform init "AADSTS90002: Tenant '...' not found" (clientCredentialsToken)
**Why:** an old Azure service principal is set in the shell environment (ARM_CLIENT_ID /
ARM_CLIENT_SECRET / ARM_TENANT_ID of a tenant that no longer exists), and the Terraform-state
step ran Terraform before the deploy cleared those variables. **Now:** the state step clears
them first and uses the Azure CLI login (ARM_USE_CLI=true), exactly like the AKS Terraform
step; GCP likewise ignores stale GOOGLE_* credentials. Press DEPLOY again. Optional tidy-up:
remove the old ARM_* lines from your shell profile (grep -n ARM_ ~/.zshrc ~/.bash_profile ~/.profile).

### Azure MySQL DEPLOY: "setup_azure_backup.sh: No such file or directory"
**Why:** MySQL's Azure backup setup was referenced by deploy.sh and deploy_cluster.sh but never
written. **Now:** db-platform/mysql/deploy/kubernetes/setup_azure_backup.sh creates (once) a
storage account named from your subscription and a private container mysql-backups, and saves
MYSQL_AZURE_STORAGE_ACCOUNT / _KEY / _CONTAINER to shared/secrets/runtime/mysql_secrets.env
(mode 600). Press MySQL DEPLOY again.

### Cloud DEPLOY: a database pod stays Pending -- "0/2 nodes are available: 2 Insufficient cpu, 2 Insufficient memory"
**Why:** the clusters had 2 small worker nodes; a 3-member database (MySQL PXC: 3 x 1 GB / 0.5 CPU
plus 2 HAProxy pods) does not fit next to the cloud's own system pods. **Now:** every cloud builds
3 worker nodes (AKS and EKS node_count 3; GKE node_count 1 per zone = 3 nodes, the cluster is
regional). Press the platform DEPLOY (top) to add the node -- Terraform scales the node pool in
place, nothing is rebuilt -- then the Pending pod starts by itself. Check:
`kubectl get nodes` (3) and `kubectl get pods -n mysql`.

### Azure DESTROY: "the Resource Group ... still contains Resources" (Terraform)
**Why:** the PostgreSQL / MySQL backup storage accounts are created by the database deploys inside
the platform resource group, not by Terraform, and the azurerm provider refuses by default to delete
a group that still holds them. **Now:** the provider deletes the group with its contents
(prevent_deletion_if_contains_resources = false) -- backups go with the platform, the same as the
AWS backup bucket. The destroy's final purge + verify step still runs as a safety net.

### MySQL FAILOVER: "Assessment state unavailable ... Run prepare_assessment.sh before run_failover.sh"
**Why:** the MySQL failover test reads a state file only prepare_assessment.sh writes, and nothing
in the platform ran that script. The test also checks that the assessment orders (5001-5003)
survive the failover, so it needs a finished ASSESSMENT. **Now:** FAILOVER prepares the state
itself when it is missing. Order for MySQL: ASSESSMENT START, then HA TEST -> FAILOVER.

### Cloud: a database member restarts again and again -- "failed liveness probe ... timed out after 15s"
**Why:** the worker nodes were 2 vCPU / 4 GB. With a 3-member database, PMM and the PITR collector
on them, node memory sat at 70-90% even without a workload, so health checks timed out and
Kubernetes restarted the member (exit 0, clean shutdown). The operator then reports the cluster
"initializing" and refuses backups ("unsafe.backupIfUnhealthy must be true"). **Now:** every cloud
uses 3 nodes with 2 vCPU / 16 GB (Azure Standard_E2s_v5, AWS r6i.large, GCP e2-highmem-2). Applies
on the next platform DEPLOY; cleanest is DESTROY, then DEPLOY fresh. Check: `kubectl top nodes`.

### GCP DESTROY: "gcloud container clusters delete ... INTERNAL: Failed to delete cluster"
**Why:** a node died, the node pool got stuck in STOPPING and the cluster went to ERROR; GKE then
refuses the cluster delete, and DESTROY used to give up after one try. **Now:** DESTROY retries,
deletes the node pools, the node machines behind them and any node VM stuck in STOPPING
(which stops the billing), then deletes
the cluster again (3 tries, 60s apart). If GKE still refuses, it says what is left; press DESTROY
again later -- a cluster that stays in ERROR with nothing running is a Google-side fault for support.

### Cloud nodes: 4 vCPU / 16 GB, and DEPLOY stops with "Not enough CPU quota to build the cluster"
**Why:** on 2-vCPU nodes a database plus Splunk/PMM reserved 70-85% CPU (limits up to 5x); members
stayed Pending ("Insufficient cpu") and a GKE node stopped answering. **Now:** every cloud builds
3 nodes of 4 vCPU / 16 GB (Azure Standard_D4s_v5, AWS m6i.xlarge, GCP e2-standard-4) = 12 vCPU.
Before building, DEPLOY checks the account's free vCPU quota (platform/lib/cloud_capacity_check.sh;
read-only, skipped if the cluster exists). If it prints [ERROR], raise the limit at the link shown
(AWS Service Quotas L-1216C47A; Azure Usage + quotas: total regional + DSv5 family; GCP CPUs +
CPUs all regions), then DEPLOY again -- nothing was created.

### UI: 'Scope change to "gcp" failed ... Kubernetes context ... is not reachable'
**Why:** switching to a cloud scope checked that its cluster answered; a broken, stopped or
half-destroyed cluster (GKE in ERROR during the europe-west2 outage, Oct 2026) made the scope
unselectable -- so DESTROY could not be pressed. **Now:** AWS, Azure and GCP scopes are always
selectable; the cloud's kubectl context is still activated (no other cluster stays active) and an
unreachable cluster is only logged. Restart the backend after updating (`tools/reset_backend.sh`).

### DESTROY on AWS / Azure: terraform destroy fails on a stuck cluster
**Now (same contract as GCP):** terraform destroy is retried 3 times, 60s apart. Between tries
AWS deletes the EKS node groups directly (stuck DELETE_FAILED / DEGRADED) and Azure deletes the
AKS cluster directly (stuck Failed). Every refused step prints the cloud's own reason. If it still
fails, check the cloud's status page (outage) and press DESTROY again in 15-30 min.

### DEPLOY log: "PostgreSQL backup storage" on a MySQL/cluster deploy, MinIO manifest on Azure
Both were leftovers, not what was used. The "DEPLOYING AS" header showed PostgreSQL's Azure storage
account on every Azure deploy (removed -- each database prints its own storage when it deploys, e.g.
MySQL `mysqlbackup...` / `azure-backup`). MySQL's old "STEP 3 Render Cluster Manifest" printed a MinIO
manifest that was never applied; the cluster step renders the real one (removed).

### MySQL FAILOVER / ASSESSMENT START on Azure: "Expected PITR storage type s3, found: azure"
**Why:** the assessment preparation (`prepare_assessment.sh`) only understood S3 backup storage
with an endpoint URL; Azure clusters back up to Azure Blob (`azure-backup`), and AWS S3 has no
endpoint URL. **Now:** it reads the storage the cluster really uses -- S3 (AWS, MinIO, Google Cloud
Storage) or Azure Blob -- and checks its bucket/container and credentials secret.

### MySQL FAILOVER: "Baseline assessment contract is not intact" (after a PITR test)
**Why:** the failover check required orders 9999 and 10000 to be absent, but the PITR test leaves
order 9999 by design -- so FAILOVER always failed after PITR (and on a fresh cluster it had no
orders at all). **Now (idempotent):** FAILOVER prepares its own assessment orders first -- the same
schema + seed the PITR test uses (orders 5001-5003) -- so it works in any order and any number of
times. Then the orders seen before the failover must be exactly the same on every member after it.

### MySQL REPLICATION TEST: leftover replica stuck in CrashLoopBackOff
**Why:** a replica left by an earlier (failed or interrupted) run was reused; Kubernetes does not
replace a crash-looping StatefulSet pod, so it had to be deleted by hand. **Now:** every
REPLICATION TEST starts by removing any leftover replica (same teardown it runs at the end) and
builds a fresh one -- idempotent, no manual step.

### MySQL REPLICATION TEST: "shared/env/teardown_replication.sh: No such file or directory"
**Why:** `shared/env/mysql.env` and `shared/env/pmm.env` set `SCRIPT_DIR` for themselves, which
overwrote `SCRIPT_DIR` in every script that sources them. The replication test then looked for its
cleanup script in `shared/env/` -- its end-of-test cleanup had been failing silently too, leaving
old replicas behind. **Now:** the env files use private names (`_MYSQL_ENV_DIR`, `_PMM_ENV_DIR`),
like `newrelic.env` / `splunk.env`, and never change the caller's `SCRIPT_DIR`.

### REPLICATION TEST output: the REPLICATION SCORECARD
Every REPLICATION TEST (MySQL, PostgreSQL, MongoDB) ends with a scorecard, like PITR: test row
absent before the insert, present on primary and replica after it, how fast the replica saw it,
and one health line per database (MySQL IO/SQL threads + assessment orders, PostgreSQL replica in
recovery, MongoDB members ready). It is display only (`shared/lib/replication_scorecard.sh`, run in a
subshell with `|| true`) -- the PASS/FAIL of the test itself is decided before it, as before.

### Changing the region of a cloud (AWS_REGION, AZURE_LOCATION, GCP_REGION)
Set it in setup or ADMIN (defaults: eu-west-2, uksouth, europe-west2). Every DEPLOY / DESTROY /
VALIDATE for that cloud logs `Region (<cloud>): ...`. Change it while that cloud is destroyed: a
cluster DEPLOY into a new region is refused while the old cluster still exists ("DESTROY first"),
because it would start a second cluster and leave the first one billing; DESTROY always cleans
up the region the platform is actually deployed in. Backup buckets keep the region they were
created in (AWS backups talk to each bucket in its own region).

### GCP DEPLOY: "Google has no free machines in zone(s) ..." / ZONE_RESOURCE_POOL_EXHAUSTED / GCE_STOCKOUT
Google ran out of machines in a zone of the region (seen in europe-west2, Oct 2026). DEPLOY used to
wait ~35 min for Terraform to give up; now it stops after ~5 min of continuous "no capacity" and
says so. Press DESTROY on GCP, set another GCP_REGION in ADMIN (e.g. europe-west1), DEPLOY again.

### Cloud DESTROY: "... still deleting (1 left, 480s)" on a database namespace
<!-- dbplat-release-db-objects -->
**Why:** a database was still deployed (seen with MongoDB on GCP). Its cluster object carries a lock
(finalizer, e.g. `internal.percona.com/release-lock`) that only its operator removes, and the operator
runs inside the same namespace -- deleting the namespace first removed the operator, so the namespace
could never finish (DESTROY waited 10 minutes, then went on).
**Now:** the pre-destroy release step (`platform/lib/k8s_release_cloud_resources.sh`, Azure and GCP;
AWS deletes the volumes itself) deletes the MySQL, PostgreSQL, MongoDB and Splunk objects first while
their operators can still clean up, waits up to 3 minutes, removes any lock still left, then deletes
the namespaces. A namespace still terminating after 2 minutes gets its leftover locks removed too.
Test without a cluster: `bash platform/lib/k8s_release_cloud_resources_test.sh`.

### New Relic: "no such host" for mongodb-newrelic-exporter every 30 s
<!-- dbplat-mongo-nr-label-scrape -->
After a MongoDB DESTROY the exporter is gone, but older REGISTER versions had pinned its address
in New Relic, so New Relic kept trying it. REGISTER now lets New Relic find the exporter by its
label (nothing is left behind after DESTROY) and proves the scrape: it fetches the exporter from
inside the cluster, waits one scrape cycle and fails on any New Relic scrape error from that run.
UNREGISTER also removes the exporter. Fix an existing cluster: press MongoDB REGISTER again.

### MongoDB + New Relic: Registration stays FALSE after a successful REGISTER (Kubernetes)
<!-- dbplat-mongo-nr-status -->
The app had no status check for this pair. Now, like MySQL, REGISTER writes a REGISTERED marker
(runtime/state/newrelic-registration/mongodb-kubernetes.json) only after its scrape proof passes,
UNREGISTER removes it, and the app shows TRUE only while the marker says REGISTERED and the
MongoDB exporter is running (after a MongoDB DESTROY it shows FALSE). Press REGISTER once after upgrading.

### New Relic: MongoDB "No value" for connections, operations, memory (only mongodb_up works)
<!-- dbplat-mongo-exporter-ss -->
The MongoDB exporter only had its replica-set collectors on, so New Relic received topology but no
activity. It now also runs `--collector.diagnosticdata` (serverStatus: `mongodb_ss_connections`,
`mongodb_ss_opcounters`, `mongodb_ss_mem_resident`, `mongodb_ss_network_bytesIn/Out`, ...) and
`--collector.dbstats`, on every scope, and REGISTER fails if those metrics are missing.
Fix an existing setup: press MongoDB REGISTER again.

### MySQL workload shows RUNNING but New Relic shows 0 inserts/updates/deletes
<!-- dbplat-mysql-workload-live -->
RUNNING used to mean only "the workload pod is up". sysbench ran for a fixed hour, the pod then
restarted and could sit idle for hours. Now sysbench runs until STOP and prints progress every 10 s
(`kubectl logs -n mysql mysql-sysbench-workload`), STATUS says RUNNING only if it reported
transactions in the last 60 s (STARTING while preparing, STALLED otherwise), and START replaces a
stalled pod and waits for the first real transactions before saying RUNNING.

### New Relic DEPLOY: "New Relic rejected the licence key" although step 4 accepted it
<!-- dbplat-nr-403-exact -->
The post-deploy check looked for any "403" in agent logs, so a log timestamp such as
`10:38:46.403` or an inode number counted as a rejection. It now only counts a real HTTP 403
(`HTTP status=403`, `status code: 403`, `403 Forbidden`) or "invalid licence". Nothing was wrong
with the key or the deployment; run New Relic VALIDATE (or DEPLOY again, it is idempotent).

### MongoDB exporter: "connection reset by peer" / REGISTER misses mongodb_ss_* / big New Relic usage
<!-- dbplat-mongo-exporter-scale -->
With the activity collector on, the exporter returns ~2 MB (about 5,000 metric names) per scrape.
The Kubernetes API proxy cut that off, the HTTP health probes timed out fetching it, and New Relic
would ingest thousands of series every 30 s. Now the probes only check the port, REGISTER reads the
metrics through a port-forward, and New Relic keeps only the MongoDB families the dashboards use
(connections, operations, latency, memory, network, cache, documents, replica set, dbstats) with a
25 s scrape timeout. To keep another family, add its prefix to the `except:` list in REGISTER.

### How long did a DEPLOY / DESTROY / action take? (run timer)
<!-- dbplat-run-timer -->
ACTIVITY shows one clock line above the log for every action the app runs and watches -- cluster
DEPLOY/DESTROY, database and observability actions, registration, local environment actions -- on
every scope (local, AWS, Azure, GCP): amber "running 4m 12s" while it runs, green "finished in
14m 32s", red "failed after ...", or "stopped watching after ..." if the screen gave up after 2 h
(the action carries on in the background). The start time is the backend's own, so it is exact.
COPY LOG puts the line at the top of the copied text. The audit log file also ends with "Duration:".

### MySQL does not recover by itself after Kubernetes restarts ("invalid log format")
<!-- dbplat-pxc-crversion -->
Seen live: after the Kubernetes node restarted, all three PXC nodes waited in FULL_PXC_CLUSTER_CRASH and
the operator logged `Failed to check if cluster needs to recover ... invalid log format`. Cause (from
Percona's source): the cluster said `crVersion: 1.20.0` but the operator was 1.19.1. On a mismatch the
nodes run the 1.20.0 helper scripts, whose crash report is `LAST_LINE:<node>:<uuid>:<seqno>:`, while
operator 1.19.1 only reads `LAST_LINE:<node>:<seqno>:`. Fix: crVersion = operator version, never
hardcoded: `shared/env/mysql.env` reads it from the operator image in
`db-platform/mysql/manifests/operator/values.yaml` (the one place to change when upgrading), DEPLOY uses
the running operator's version, and VALIDATE fails on a mismatch (every scope). RECOVER still works as
a manual fallback.

### RECOVER: "could not parse seqno" after changing the PXC operator version
<!-- dbplat-lastline-formats -->
PXC nodes print their crash report as `LAST_LINE:<node>:<seqno>:` (operator 1.19.x helper scripts) or
`LAST_LINE:<node>:<uuid>:<seqno>:` (1.20+). While a cluster moves between versions both can appear at
once. RECOVER now reads both and takes the cluster UUID from each node's grastate.dat.

### DESTROY of a tool blocked by a database that is not even deployed
<!-- dbplat-registered-needs-db -->
Seen live: DESTROY Splunk was refused ("still registered with: PostgreSQL") because of a registration
record from 10 September, long after PostgreSQL was destroyed. Splunk UNREGISTER for PostgreSQL never
deleted its record (the other databases' did) and failed once PostgreSQL was gone. Now: registration
status says "not registered" whenever the database's namespace is absent (every database, every tool,
every Kubernetes scope), and that UNREGISTER deletes its record and tolerates a missing database.

### Splunk shows no sign of the workload
<!-- dbplat-workload-feed -->
Splunk receives the databases' own logs (MySQL: error and backup logs), which do not record ordinary
queries, so a running workload left no trace. `observability/splunk/lib/workload_feed.sh` (started by
Splunk DEPLOY, stopped by DESTROY) sends every workload's progress lines every 10 s for all four
databases: `index=main sourcetype="dbplat:workload" | timechart avg(ops_per_sec) by database`.
Status: `bash observability/splunk/lib/workload_feed.sh status`; log `shared/state/splunk/workload-feed.log`.

### Reset Stack left an assessment / restore running (MySQL stuck on 1 node)
<!-- dbplat-stop-inflight -->
<!-- dbplat-cancel-restore -->
Seen live: a MySQL assessment's point-in-time replay had 340 binary-log files to work through
(~2.5 h) and kept MySQL at 1 node with no HAProxy; Reset Stack only restarted the app. Reset Stack now
runs `scripts/runtime/stop_inflight.sh` first: it stops running platform operations, cancels an
unfinished MySQL restore (`db-platform/mysql/pitr/kubernetes/cancel_restore.sh`, cluster back to its
normal size, nothing deleted), removes the PostgreSQL PITR clone, tears down replication-test replicas
and stops workloads -- every database, current scope. Databases and monitoring tools are kept.

### MySQL START says "already running / STATUS: RUNNING" but sysbench cannot connect
<!-- dbplat-workload-truth -->
Seen live: sysbench crash-looped with `unable to connect ... pxc-db-haproxy` (a restore had the cluster at
1 node with no HAProxy) yet START reported RUNNING: the liveness rule took sysbench's "Cleaning up" line,
printed on every crash-restart, for "starting". Now a crash-looping pod or a FATAL error is STALLED, and
START refuses with a clear reason when HAProxy has no ready pods.

### Splunk web (localhost:18000) or PMM (127.0.0.1:18443) "Unable to connect" after Kubernetes restarted
<!-- dbplat-keep-forwarding -->
Seen live: Splunk was running, but its port-forward log ended with `error: lost connection to pod` at
the moment Kubernetes restarted its containers; `kubectl port-forward` never reconnects, so the page
stayed down. Splunk and PMM web access now run the tunnel through `platform/lib/keep_forwarding.sh`,
which starts it again 3 s after it stops (every Kubernetes scope). Logs:
`shared/state/splunk/web-port-forward.log`, `runtime/state/pmm/web-access.log`.

### "not available (Failed to fetch)" (Show password, other buttons) after the app restarted
<!-- dbplat-no-tty -->
The UI web server (Vite, :5173) had exited: `logs/frontend-ui.log` ends with `Error: read EIO ...
TTY.onStreamRead`. It was started in the background still attached to the terminal; a background
read from a terminal fails and Vite stopped. The backend (:8080) was fine. `scripts/runtime/manage-stack.sh`
now starts proxy, Vite and backend with `< /dev/null`. Recover: `bash scripts/runtime/manage-stack.sh start`,
then reload the page.

### Splunk / PMM dashboard does not update
<!-- dbplat-dashboard-refresh -->
Data was arriving (`shared/state/splunk/workload-feed.log` shows "sent" every 10-30 s) but the
dashboards searched only once, when opened. Their shared searches now rerun every 30 s
(Splunk `<refresh>30s</refresh>`, PMM `"refresh": "30s"`); reload the page once after installing.

### Splunk / PMM page hangs ("error creating error stream ... Timeout occurred")
<!-- dbplat-forward-health -->
The kubectl port-forward was still running but passed nothing through (seen 19:34, after Kubernetes
had been starved). `platform/lib/keep_forwarding.sh` now also checks the page every 20 s and restarts
the tunnel after 2 checks with no answer (`KEEP_FORWARDING_CHECK_URL`, set by the Splunk and PMM web
access). Log: `shared/state/splunk/web-port-forward.log` ("does not answer -- restarting it").

### PMM DEPLOY: "Local port 18443 is already in use. Refusing to terminate an unrelated process."
<!-- dbplat-pmm-same-tunnel -->
**Why:** the PMM page was opened before DEPLOY with `tools/pmm_start.sh` -- the same tunnel
(`kubectl port-forward svc/monitoring-service 18443:443`), but DEPLOY only recognised its own.
**Now:** `observability/pmm/deploy/kubernetes/web_access.sh` recognises that tunnel by its command line
and replaces it with the self-restarting one; STOP / PMM destroy close it too. Any other program on
18443 is never stopped. Test: `bash observability/pmm/deploy/kubernetes/web_access_test.sh .`

### PMM Registration stays TRUE after UNREGISTER (Kubernetes)
<!-- dbplat-pmm-inventory -->
**Why:** REGISTER adds the database through the pmm-client pod. UNREGISTER checked the PMM *server*
pod's own `pmm-admin list`, which never shows those services, said "already absent" and removed
nothing -- while the Registration status reads PMM's full inventory. (MongoDB stopped there; MySQL and
PostgreSQL never checked the result.) The PMM VALIDATE scripts were missing (MySQL: wrong path).
**Now:** `observability/pmm/registration/kubernetes/inventory.sh check|remove <db>` uses exactly the
status rule (PMM inventory, service type, name containing the cluster name; PMM's own pmm-server-*
ignored). UNREGISTER ends with `remove` and fails if anything is left; VALIDATE runs `check`.
Test: `bash observability/pmm/registration/kubernetes/inventory_test.sh .`

### MySQL assessment: "Restore did not complete within 600 seconds" (Point-in-time recovering)
<!-- dbplat-pitr-trim -->
**Why:** a PITR restore reads every stored change-log file (binlog_<epoch>_...), about 30 s each, even
the ones the backup already contains. A cluster that ran two days with the workload had 501 files
(13 GB): ~4 h, with MySQL on 1 node. Seen in the replay job's log: "457 out of 501 remaining".
**Now:** the assessment trims change logs stored more than 2 min before its own fresh backup
(`db-platform/mysql/pitr/kubernetes/trim_pitr_binlogs.sh`; MinIO, S3, GCS, Azure Blob; runs in a pod
with the backup secret) and waits as long as the replay makes progress (gives up after 5 min without
progress, at most 3 h). Restoring to a time before the assessment's backup is no longer possible.
Check a slow restore: `check_mysql_pitr.sh` (read-only) or `kubectl logs -n mysql <pitr-job-...>`.

### MySQL ASSESSMENT passed but stays on "[STEP 13] Clean up completed backup/PITR/restore job pods"
<!-- dbplat-cleanup-nowait -->
**Why:** `rm_old_pitr_pods.sh` deleted jobs with `kubectl delete job` (which waits until the job is
gone). The PXC operator keeps backup jobs (`xb-pitr-demo-...`) with a finalizer as long as their backup
exists, so that delete waited forever. The result was already written (evidence file).
**Now:** jobs with a finalizer are kept ("held by the operator; goes with its backup") and every other
delete uses `--wait=false`.

### MySQL restore jobs stay "being deleted" forever (finalizer internal.percona.com/keep-job)
<!-- dbplat-orphan-jobs -->
**Why:** cancelling a restore deleted the restore object first. Its jobs (`pitr-job-<restore>-pxc-db`,
`restore-job-<restore>-pxc-db`) keep the operator's hold, which only the operator lifts while the restore
exists -- so they never go, and a waiting `kubectl delete job` hangs (assessment STEP 13).
**Now:** the job clean-up (`rm_old_pitr_pods.sh` STEP 0), `cancel_restore.sh` and the MySQL clean start
lift the hold of jobs whose restore / backup no longer exists and delete them. Jobs of an existing
restore / backup are never touched; if restores/backups cannot be listed, nothing is touched.

### DESTROY of New Relic / PMM / Splunk while databases are registered
<!-- dbplat-destroy-unregisters-first -->
DESTROY no longer stops with "[BLOCKED] ... is still registered with". It first runs UNREGISTER for every
database the Registration status shows as registered with that tool (the REGISTRATION panel's own
scripts, every scope), each under a heading "== <TOOL> DESTROY, step N: <DB> is still registered ...",
then the destroy. The steps are chained with &&: a failed UNREGISTER stops it before anything is
destroyed. It is still blocked only when a registered database has no UNREGISTER script.
Code: `ui/backend/routes/observability_destroy_guard.go` (observabilityDestroyCommand).

### PMM DEPLOY: "New PMM token made ... saved in ADMIN" followed by "REJECTED the token from ADMIN (HTTP 401)"
<!-- dbplat-pmm-token-fresh -->
**Why:** the app hands every action a copy of the ADMIN values in the environment when it starts. After a
new PMM install the token step made and saved a new token, but the check right after it read the old
copy from the environment first. **Now:** both VALIDATE scripts drop that copy after the token step, so
the check reads ADMIN. Test: `bash observability/pmm/lib/token_env_test.sh .`

### After PMM / Splunk DESTROY the web link keeps retrying ("namespaces ... not found" every 3 s)
<!-- dbplat-forward-gone -->
PMM DESTROY used its web-access script path before setting it ("web-access lifecycle script not
present"), so the link on 18443 was never stopped. Fixed, and the self-restarting wrapper
`platform/lib/keep_forwarding.sh` (Splunk and PMM) now stops by itself when the namespace / service it
forwards to is gone 3 times in a row. Stop one by hand: `bash observability/pmm/deploy/kubernetes/web_access.sh stop`.

### Old assessment backups pile up in MinIO / S3 (pitr-demo-*)
<!-- dbplat-prune-test-backups -->
Each PITR assessment makes a backup named `pitr-demo-*`. The clean start of every test (and Reset Stack)
runs `platform/lib/prune_test_backups.sh <db>`: it keeps the newest successful test backup per database
and removes the older ones plus finished test restore records. MySQL / MongoDB: the delete marker
`percona.com/delete-backup` is added first, so the operator also removes the files from storage.
PostgreSQL: the record is removed; CloudNativePG removes the files by its retentionPolicy (10 days).
A backup still in progress, and anything not named `pitr-demo-*`, is never touched.

### PMM DEPLOY / REGISTER: "Expected exactly one CNPG cluster; found 2"
<!-- dbplat-cnpg-main-cluster -->
PostgreSQL PITR leaves its clone `platform-postgres-pitr` running for inspection (remove it with
`db-platform/postgres/pitr/destroy/destroy_pitr_clone.sh`; the next PITR run also replaces it). Registration
counted it as a second cluster. Now PMM register/unregister, Splunk metrics register and New Relic register
use `platform/lib/cnpg_main_cluster.sh` (clusters whose name contains "pitr" are not counted -- same rule as
the Splunk collector) and print "Not counted (PITR clone): ...". Two real clusters are still refused.

### New Relic: full dashboard ("Database platform - full overview")
<!-- dbplat-nr-full-overview -->
New Relic DEPLOY (step 9) now also creates/updates "Database platform - full overview": 4 pages, 33 panels --
Overview, PostgreSQL (transactions, rollback %, cache hit %, row activity, connections vs max, disk time,
deadlocks/conflicts, temp files, CPU/memory per pod), MySQL (connections, queries/s incl. slow, statements by
type, InnoDB buffer pool %, row locks, network), Kubernetes (top pods by CPU/memory, pod status, restarts,
node CPU/memory). Built by `observability/newrelic/dashboards/build_full_overview.py`; the link is in
CONNECTION INFO. Panels for a database that is not registered keep their query and fill in once it is.
nri-postgresql has no `database` attribute: filter/group by `entityName` (= 'database:<db>').
Needs the New Relic User API key (NRAK-..., 32 characters) in ADMIN.

### PostgreSQL PITR leaves `platform-postgres-pitr` running
<!-- dbplat-pitr-clone-cleanup -->
Fixed: PostgreSQL PITR now ends with STEP 9, which removes its clone once the scorecard and evidence are saved
(every scope). A removal problem only warns; the next clean start (`scripts/runtime/stop_inflight.sh`) also
removes it. To keep the clone for inspection run with `KEEP_PITR_CLONE=1`, then remove it with
`db-platform/postgres/pitr/destroy/destroy_pitr_clone.sh`. MySQL PITR already cleans up (STEP 13); MongoDB PITR
restores in place and leaves no second cluster.
`destroy_pitr_clone.sh` used to stop with "LOG_ROOT: unbound variable" (postgres.env does not set it); fixed.

### Where are the test results? (Splunk, PMM, New Relic, regression IDs)
<!-- dbplat-results-ship -->
Every PITR / FAILOVER / REPLICATION check becomes one record in `runtime/results/results.jsonl`
(`platform/lib/results_ledger.py`; test IDs like MYSQL-PITR-ORDER-5001, with the platform version and
commit that was running). `platform/lib/ship_results.sh` sends what each deployed tool has not had yet:
Splunk `sourcetype=dbplat:assessment`, New Relic `DbplatTestResult` (insert key + account ID in ADMIN;
events older than a day keep their time in `ended_at`), PMM metrics `dbplat_test_result`,
`dbplat_test_run_result`, `dbplat_test_run_duration_seconds`. It runs after every action from the app
and in each tool's DEPLOY; log `runtime/state/results/ship.log`; what was sent: `runtime/state/results/<tool>.sent`
(delete a file to send everything to that tool again). Dashboards "Assessment - <database>" in all three
tools (builders: `build_assessment_dashboards.py`); CONNECTION INFO "Assessment (<database>)".

### PMM / Splunk on AWS, Azure, GCP: "127.0.0.1 refused to connect"
<!-- dbplat-conninfo-loadbalancer -->
On the clouds PMM's `monitoring-service` is type LoadBalancer (AWS gives a hostname, e.g.
`...elb.amazonaws.com`; Azure/GCP an IP). CONNECTION INFO used to always show the local port-forward
address `https://127.0.0.1:18443` (Splunk `http://localhost:18000/`), which only exists for local Kubernetes.
Now `ui/backend/routes/connectioninfo_loadbalancer.go` (`serviceLoadBalancerAddress`) reads the service:
a LoadBalancer with an address -> `https://<address>/graph/login` (Splunk `http://<address>:8000/`) and no
local web-link buttons; otherwise unchanged. Find it by hand:
`kubectl get service monitoring-service -n pmm -o jsonpath='{.status.loadBalancer.ingress[0].hostname}{.status.loadBalancer.ingress[0].ip}'`.
The PMM certificate is self-signed: the browser warns once.

### Azure PostgreSQL PITR: "Backup still walArchivingFailing", barman "Can't connect to cloud provider"
<!-- dbplat-azure-postgres-deploy -->
Seen 27 Oct: the primary's log showed `barman-cloud-check-wal-archive ... Can't connect to cloud provider:
HTTPSConnectionPool(host='pgbackup....blob.core.windows.net')` -- the storage account no longer existed (removed
with the earlier Azure teardown). The Azure orchestrator deployed PostgreSQL with only deploy_cnpg_operator.sh +
deploy_postgresql_platform.sh, skipping `db-platform/postgres/deploy/kubernetes/deploy.sh`, which runs
`platform/cloud/shared/setup_postgres_backup_creds_azure.sh` (creates the account and container if missing).
Now Azure calls deploy.sh like AWS and GCP. Fix a running cluster: POSTGRESQL DEPLOY (Azure) again.
Check by hand: `az storage account show -n <POSTGRES_AZURE_STORAGE_ACCOUNT from shared/secrets/runtime/postgres_secrets.env>`.

### The screen goes idle while an action is still running
<!-- dbplat-single-run -->
Seen 27 Oct on Azure: POSTGRESQL DEPLOY was started twice, 3 s apart (a double click on CONFIRM before the
screen redrew). The second copy failed at once ("another operation (install/upgrade/rollback) is in
progress"), set the screen to idle, and the real deploy ran 3 more minutes with ACTIVITY empty and the
buttons free. Now (1) the screen allows one action at a time, decided at the click
(`ui/frontend/src/hooks/usePipeline.js`, pipelineInFlight), and (2) the app answers a repeat of a command
that is still running with that run's id ("Already running ... following that run"), so a second tab or a
reload follows the same run instead of starting another (`ui/backend/execution/single_run.go`).

### PostgreSQL backup stuck at "walArchivingFailing" after a redeploy
<!-- dbplat-pg-archive-identity -->
Seen 27 Oct on Azure. CNPG only archives WAL into an empty place; the backup templates had no `serverName`,
so every deployment archived to `<backup location>/platform-postgres/`, and a redeployed cluster found the
previous deployment's WAL there. Now each new cluster gets its own name, `platform-postgres-<UTC time>`
(AWS, Azure, GCP, MinIO templates; `deploy_postgresql_platform.sh`); DEPLOY on a running cluster keeps the
name it has; PITR on every scope restores from the name in the running cluster's spec. A cluster deployed
before this fix keeps the shared name until it is destroyed and deployed again.
<!-- dbplat-rendered-manifests -->
MySQL and PostgreSQL DEPLOY write the rendered manifest to `runtime/rendered/<db>/`; the tracked manifests
are no longer changed by a deploy.

### A FAILOVER test fails: what did the cluster do?
<!-- dbplat-failover-evidence -->
The failed run's own log (runtime/failover/<db>/<scope>/<run>/result.txt and ACTIVITY) ends with
"FAILOVER EVIDENCE": cluster status, pod roles, the operator's failover lines and events
(`platform/lib/failover_evidence.sh`, MySQL / PostgreSQL / MongoDB), then "[FAIL] <reason>" -- so the reason
survives a DESTROY and the results list records FAIL with it at once.

### Confirm Action does nothing; only Abort Task closes the window
<!-- dbplat-single-run-modal -->
Seen 27 Oct: DEPLOY was clicked several times; DEPLOY started on Confirm, then a plan that arrived late
reopened the confirm window, and its Confirm did nothing because an action was already running. Now extra
clicks while a plan loads are ignored, a late plan never reopens the window, and Confirm while something
runs closes the window and says so (`ui/frontend/src/hooks/usePipeline.js`).

### NEW RELIC REGISTER (MongoDB): "Exporter NOT reachable inside the cluster" with no reason
<!-- dbplat-k8s-run-once -->
Seen 27 Oct on AKS while the exporter answered (mongodb_up 1). The check read its pod's output with
"kubectl run -i --rm": on a slower cluster the pod can finish before kubectl attaches (no output) or be
refused by a cluster policy (no reason). `platform/lib/k8s_run_once.sh` now starts the pod, waits until it
has finished and reads its log; when the pod did not run it says why (image not pulled, refused, ...).
The check tries 3 times.

### PostgreSQL on GCP: "invalid_grant: Invalid JWT Signature", ContinuousArchiving=False
<!-- dbplat-gcp-key-check -->
Seen 27 Oct. The backup service account had been recreated, so the key saved on this machine no longer
existed in GCP, but the setup reused the file and every WAL upload was refused. Now
`platform/cloud/shared/setup_postgres_backup_creds_gcp.sh` reuses a saved key only while GCP still lists it
(otherwise the file is set aside as *.stale-<time> and a new key is made), and
`create_gcp_backup_secret.sh` always writes the cluster secret from the current key file.
MySQL and MongoDB on GCP use HMAC keys that were already checked; AWS checks its access keys; Azure reads
its storage key fresh each time.

### GCP DEPLOY: "Service account ...-backup... does not exist" right after it was created
<!-- dbplat-gcp-sa-wait -->
Seen 27 Oct (PostgreSQL, after DESTROY had removed the backup service account). GCP needs a moment before a
new service account is visible to Cloud Storage. `platform/lib/gcp_bucket_bind.sh` retries the bucket
permission for up to 2 minutes on that answer only; used by the PostgreSQL, MySQL and MongoDB GCP setups.


<!-- dbplat-linux-k3s-troubleshooting -->

