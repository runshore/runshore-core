# Troubleshooting

<!-- dbplat-troubleshooting v1 -->
Every problem we have solved, written as **symptom → why → what to do**.
This file is part of the platform's knowledge: ASK AI uses it, so keep it
accurate. When a fix is added to the platform, its entry is added here in the
same change. Never put passwords, tokens or keys in this file.

---

## PMM (Percona Monitoring and Management)

### "PMM server REJECTED the token from ADMIN (HTTP 401)"
**Why:** a PMM token belongs to one PMM server. PMM DEPLOY removes the old
server and creates a new one, so a token saved earlier no longer works.
**What to do:**
1. Do **not** press PMM DEPLOY again (that makes another new server).
2. Open the PMM web UI and sign in as `admin`.
3. Administration → Users and access → **Service accounts** → add an account
   with the **Admin** role → **Add service account token** → copy the token
   (PMM shows it only once).
4. In the platform: **ADMIN** → **PMM Server Token** → paste → **SAVE**.
5. Press **REGISTER ENABLE** for your database again.

### PMM is down after the machine restarted; `pmm-client` keeps "Restarting"
**Why:** the PMM server container does not start again by itself after a
restart, and the PMM client waits for its server.
**What to do:** start the existing server (keeps its data and your token):
`docker start pmm-server` — the client reconnects on its own.
Do **not** redeploy PMM to fix this (that invalidates the token).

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

### Sybase does not appear in PMM
**Why:** PMM does not support Sybase (SAP ASE). Sybase is monitored with
New Relic.

---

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

## Sybase (SAP ASE)

### "Required Sybase image is unavailable" / "The Sybase image could not be built"
**Why:** Sybase is SAP software. The platform does not include it; it builds
the Sybase image on your machine from **your own** SAP installer, the first
time you deploy Sybase.
**What to do:**
1. Download the SAP ASE installer for **Linux on x86-64**
   (`ASE_Suite.linuxamd64.tgz`) from SAP with your organisation's SAP account
   and licence. If you are unsure which edition your licence covers, ask your
   SAP account team. The platform never downloads SAP software for you and
   never asks for your SAP login.
2. Put the file in any folder on the machine that runs the platform.
3. In **setup** or **ADMIN**, set **"SAP ASE Installer Folder"** to that folder
   (saving checks the file is really there).
4. Press Sybase **DEPLOY**. The first deploy builds the image (several
   minutes); later deploys are quick.
Details: `docs/sybase-image.md`.

### Sybase DEPLOY: "Operation has been running for over 10 minutes ... Giving up polling"
**Why:** the first Sybase deploy builds the image from the SAP installer, which
can take longer than the UI waits. The build carries on in the background —
only the UI stopped watching.
**What to do:** check the build itself: `docker ps` shows
`sybase-ase-image-builder` while it runs, and the newest
`db-platform/sybase/runtime/logs/build_image_*.log` shows the step (1/10 …
10/10). When the log ends with "BUILD COMPLETE", press Sybase DEPLOY again
(quick now that the image exists).
From v2.2.16 the screen keeps the log, adds "Still running after N minutes"
and keeps watching (up to 2 hours); this message only appears in older releases.

### Sybase DESTROY says "success" but `sybase-ase-image-builder` is still running
**Why:** before v2.2.16, DESTROY removed only the Sybase database container, not
an image build still running from the first DEPLOY.
**What to do:** from v2.2.16 DESTROY cancels the build too. On older releases:
`docker rm -f sybase-ase-image-builder`.

### Sybase image build stops at "[6/10] Installing SAP ASE" with "Exit code : 1"
**Why:** before v2.2.16 the build stopped as soon as the SAP installer returned
an error code -- SAP often does this after a usable install ("The installation
is finished, but some errors occurred"), typically about licences or optional
features. The build now carries on and decides by checking the installed
server itself (step 8).
**What to do:** update to v2.2.16 or later and press Sybase DEPLOY again. If
step 8 then fails, the installer really did not produce a working server:
see `db-platform/sybase/runtime/logs/ase_suite_*.log`.

### Sybase: "Locale name "C.UTF-8" doesn't exist in your /opt/sap/locales/locales.dat file"
**Why:** SAP's `isql` does not know the `C.UTF-8` language setting that the
Linux base image uses by default.
**What to do:** from v2.2.16 the Sybase container always runs with `LANG=C`.
On older releases press Sybase DEPLOY again after updating, or run commands in
the container with `LANG=C`.

---

## Setup

### Setup says Go is MISSING although it is installed
**Why:** Go is installed in `/usr/local/go/bin`, which some shells (for
example `docker exec ... bash -c`) do not put on the PATH.
**What to do:** fixed in v2.2.15 (setup finds it itself). On older releases,
start setup with a login shell: `bash -lc 'bash setup/setup.sh'`.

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

### Splunk DEPLOY: Splunk "became unhealthy", web interface never comes up
**Why:** newer Splunk versions (10.6) crash at start in some Docker setups while
reading the container memory limit (crash-*.log mentions
`available_memory_size_in_bytes`). The platform pins a tested Splunk version.
**What to do:** update to a release that pins `SPLUNK_IMAGE` (v2.2.16 or later)
and press DEPLOY again. Do not change `SPLUNK_IMAGE` to `latest`.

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

## Passwords (where they live)

- **Database passwords** (MySQL, PostgreSQL, MongoDB, Sybase): planned to be
  set in setup (a default is shown; you may change it to match your
  applications).
- **Platform passwords** (MinIO backup storage, PMM admin, monitoring users):
  created by the platform with random values, never shown, never in git.
  Example: the MinIO password is in `shared/env/minio.env`, created on first use.
- **Your credentials** (PMM token, New Relic keys, Splunk password, cloud keys,
  SAP ASE installer folder): entered in setup or ADMIN, stored in
  `shared/secrets/runtime/secrets.env` (private file, never in git).

---

## Developer test machine (`linux_stage_docker.sh`)

These apply only to the Linux test machine used to test releases.

### Fixes copied into the test machine disappear
**Why:** every start of `linux_stage_docker.sh` unpacks the release again.
**What to do:** fixes reach the test machine through a new release
(`release_and_stage.sh`).

### The test machine stopped when Enter was pressed
**Why (before v2.2.14):** any Enter in the stage window stopped it.
**Now:** it only stops when you type `stop` and Enter.

### UI unreachable from the Mac after setup or RESTART (HTTP 000 / "Failed to fetch")
**Why:** the port forwarders inside the test machine died with the platform
restart.
**What to do:** from v2.2.15 a watchdog re-creates them within seconds. On
older releases, restart the forwarders (see the release notes for v2.2.15).

### PMM web UI address
`https://localhost:8443` on the Mac (PMM listens on 18443 inside the test
machine; the forwarder maps it). Accept the certificate warning.

### `pbcopy: command not found`
`pbcopy` exists only on macOS. Run Mac clipboard commands in a normal Mac
Terminal, not inside the test machine.

### Developer test machine: Splunk crashes at start (memory size)
**Why:** containers inside the Docker-in-Docker test machine were not given their
memory information, and Splunk aborts when it cannot read it (crash-*.log mentions
`available_memory_size_in_bytes`). Client Linux hosts and Macs are not affected.
**What to do:** start the machine with `scripts/release/linux_stage_docker.sh`
(it now passes memory down before the machine's Docker starts). It cannot be
fixed in a running machine -- restart it with the stage script.

### Developer test machine: Splunk web: "connection was reset" on localhost:18000
**Why:** the stage script forwarded the machine's 8000/8088, but Splunk (Docker
scope) listens on 18000 (web) and 18088 (HEC).
**What to do:** start the machine with the current `scripts/release/linux_stage_docker.sh`
(it forwards 18000/18088). Splunk web is then http://localhost:18000.

### Splunk: Sybase registered, but Sybase logs never reach Splunk
**Why:** SAP ASE writes its log to an errorlog file inside the container
(`/opt/sap/ASE-*/install/<SERVER>.log`), not to the container output, so a
collector reading `docker logs` has nothing to send. Releases before v2.2.18 did that.
**What to do:** update, then Sybase REGISTER ENABLE (Splunk) again. REGISTER now
writes a check line into the errorlog and only passes when Splunk finds it.
Search: `index=main sourcetype="sybase:ase:errorlog"` (time range: All time).

### Splunk: REGISTER (Splunk) passes but no database logs arrive
**Why:** releases before v2.2.18 checked REGISTER with a made-up test event sent
straight to Splunk, which passes even when the database's logs are not forwarded.
**What to do:** update, then press REGISTER ENABLE (Splunk) again. Every database now
writes a check line into its own log and REGISTER passes only when Splunk finds it.
If it fails, the message shows the log collector's last lines (for example an
unreachable Splunk or a rejected token). Searches (time range: All time):
`index=main sourcetype="mysql:docker"`, `"postgres:docker"`, `"mongodb:docker"`,
`"sybase:ase:errorlog"`.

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

### PostgreSQL PITR (Kubernetes): "Unrecognized scope/provider: local"
**Why:** a local Kubernetes cluster (minikube) is recorded as provider "local", which
releases before v2.2.18 did not route to the local MinIO recovery.
**What to do:** update and run the PITR demo again.

### "platform/config/local.env: No such file or directory"
**Why:** local.env is a developer settings file (cloud keys) and is not shipped; releases
before v2.2.18 had scripts that required it.
**What to do:** update. The file is now optional; New Relic, AWS and other keys come from
ADMIN / setup.

### New Relic REGISTER (PostgreSQL, Kubernetes): "Monitoring secret manifest unavailable"
**Why:** the manifest holds a password and is not shipped; releases before v2.2.18 required it.
**What to do:** update and press REGISTER again. The platform now creates the monitoring
user's Secret itself with a generated password (never shown) and reuses it afterwards.

### PMM DEPLOY (Kubernetes): "context deadline exceeded" while PMM is running
**Why:** releases before v2.2.18 always created a LoadBalancer Service; on a local cluster
(minikube) it never gets an address, so the deploy waited until its timeout.
**What to do:** update and press DEPLOY again. Local clusters now use ClusterIP; open PMM
through the platform's PMM web access (port-forward on localhost:18443).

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

### Sybase in Splunk: no workload visible
The Sybase errorlog (sourcetype `sybase:ase`) only records startup, errors and admin events.
From v2.2.18 the Sybase -> Splunk registration (Kubernetes) adds an activity collector:
search `index=main sourcetype="sybase:ase:activity"` for per-table inserted/updated/deleted
counts (cumulative), connections and server counters every 30 seconds. Registering restarts
the Sybase pod once when the collector is first added.

### "Permission denied" (exit 126) when pressing a button
**Why:** some shell scripts were stored without the execute permission, and the UI runs some
scripts directly. Fixed in v2.2.18: every `*.sh` ships executable. On an older install:
`find ~/database-assessment-platform-v* -name '*.sh' -exec chmod 755 {} +`

### Sybase workload (Kubernetes) runs but inserts nothing / no table activity in Splunk
**Why:** before v2.2.18 the Kubernetes workload loop ran isql without loading the Sybase
environment, so every batch failed silently. **Now:** START reports RUNNING only after rows
are inserted; failures appear as `SYBASE_ERROR` lines in /tmp/sybase_workload_runtime.log
inside the sybase container. The workload stops if the Sybase pod restarts (e.g. after
REGISTER adds a collector) -- press START again.

### Kubernetes DEPLOY: K8S_APISERVER_MISSING ("apiserver process never appeared")
**Why:** state from a previous cluster was still on the "minikube" Docker volume, so minikube
took its restart path for a new cluster and never set up Kubernetes. **Now:** DEPLOY detects
a half-created cluster or leftover volume and starts clean (healthy or stopped clusters are
left alone). On an older release: `minikube delete -p minikube`, then DEPLOY again.

### MySQL DEPLOY (Kubernetes) stopped: PMM_SERVER_TOKEN is missing
**Why:** releases before v2.2.18 refused to deploy MySQL on Kubernetes until a PMM token
existed, although the database does not need PMM. **Now:** without a token MySQL deploys
without the PMM sidecar and prints how to add PMM later (OBSERVABILITY: PMM DEPLOY, then
REGISTER ENABLE). PostgreSQL, MongoDB and Sybase already behaved this way.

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

### Splunk DESTROY (Kubernetes): Port 18000 is still in use
**Why:** Splunk Web's port-forward had been started again without a PID file (after a restart),
or the Linux test machine's web relay was running; DESTROY treated them as unrelated and stopped.
**Now:** DESTROY stops the platform's own Splunk web access first; it still refuses to kill any
genuinely unrelated process on that port.

### Sybase DEPLOY (Kubernetes) stops at step 6 "Converging Splunk observability resources"
**Why:** older versions needed Splunk to be deployed first (for the log collector's token).
**Now:** Splunk is optional. Without it Sybase deploys with Splunk logs off. To turn them on later:
Splunk DEPLOY, then Splunk REGISTER for Sybase -- only the log collector restarts, ASE keeps running.

### New Relic REGISTER (Sybase, Kubernetes): NRIA_LICENSE_KEY not set
**Why:** this one REGISTER did not use the shared key lookup the others use.
**Now:** it finds the licence key, account ID and insert key in ADMIN / setup like every other
New Relic REGISTER, and says which one is missing if any.

### PMM DEPLOY (Kubernetes) timed out -- pmm-client CrashLoopBackOff: Invalid username or password
**Why:** the PMM server held a different admin password from the one in Secret pmm-secret,
which the PMM client, REGISTER and the web login use. **Now:** PMM DEPLOY checks the server
accepts the pmm-secret password and sets it when it does not (Docker already did this).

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

### AWS VALIDATE / DEPLOY runs as postgres-backup-svc, "not authorized" (EKS / EC2)
**Why:** PostgreSQL's backup setup wrote the key of its own backup user (postgres-backup-svc)
into the ADMIN store as AWS_ACCESS_KEY_ID, replacing your AWS deploy key. The login check
only compared the account, so it said MATCH. **Now:** PostgreSQL's backup credentials live in
shared/secrets/runtime/postgres_secrets.env, like MySQL and MongoDB; old values are moved out
of ADMIN automatically (migrate_postgres_backup_creds.sh). The login check also tests the
identity may deploy (list EKS / AKS / GKE) and says NOT READY TO DEPLOY otherwise. **Fix:**
ADMIN -> AWS Access Key ID / Secret = your own deploy key, then VALIDATE.

### Cloud DEPLOY: Unknown CLOUD_PROVIDER: local (storage step)
**Why:** shared/env/platform.env set CLOUD_PROVIDER=local and PLATFORM_TYPE=docker
unconditionally, overriding the aws/azure/gcp value the cloud DEPLOY exports, so
deploy_storage.sh refused the provider. **Now:** platform.env keeps a value already set;
local/docker are only the defaults. Press DEPLOY again.

### Cloud DEPLOY: Kubernetes API unavailable for scope 'aws' (database deployed, validation failed)
**Why:** shared/config/scopes.json held a fixed, account-specific AWS context
(.../cluster/platform-eks-dev) and a GCP placeholder; on any other account or cluster name
the validation step pointed kubectl at a context that does not exist. **Now:** scopes.json
holds the platform cluster name and resolve_scope.sh, the UI proxy and the backend use this
machine's kubectl context for it (EKS ARN, GKE gke_..._<name>, AKS name). Run VALIDATE again.

### Cloud DESTROY: No active kubectl context / no terraform.tfstate (cluster keeps billing)
**Why:** Terraform state was a file on the machine that ran DEPLOY, and DESTROY expected kubectl
to be connected already. Any other machine (or a re-created Linux test machine) could not
destroy the cluster. **Now:** the first DEPLOY creates a Terraform state store in your cloud
account (AWS S3 dbplat-tfstate-<account>-<region>, Azure storage dbplattf<hash> in
dbplat-tfstate-rg, GCP GCS dbplat-tfstate-<project>; private, versioned, keep=true, ~no cost)
and DEPLOY / VALIDATE / DESTROY connect kubectl themselves (platform/lib/cloud_platform_access.sh).
If a machine and the cloud both hold a state with resources, it stops instead of guessing.
Cluster with no state anywhere: remove it by name with aws_remove_orphan_platform.sh.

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

### Cloud: HA TEST (FAILOVER) and REPLICATION buttons greyed out / "[NOT IMPLEMENTED] ... Kubernetes scope"
**Why:** the UI, proxy and backend allowed failover and replication only on the Kubernetes
(minikube) scope, although AWS/Azure/GCP clusters are Kubernetes and those scripts are plain
kubectl. **Now:** HA failover + replication run on every Kubernetes scope (kubernetes, aws,
azure, gcp) for MySQL, PostgreSQL and MongoDB, with the real scope passed to the backend. The
MySQL replica teardown wipes the minikube disk folder only when kubectl points at minikube.
Rebuild the UI (bash scripts/runtime/manage-stack.sh full) and reload the browser tab.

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

### Azure DEPLOY: "[ERROR] Unsupported Azure deploy target: mysql" (or mongodb / pmm / newrelic)
**Why:** the Azure deploy orchestrator only had kubernetes, storage, metrics and postgres;
AWS, GCP and Azure's own DESTROY had every target. **Now:** Azure DEPLOY has mysql, mongodb,
pmm, newrelic, splunk and full, calling the same scripts as AWS/GCP (Sybase: not on clouds --
local VM only). Press DEPLOY again.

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

### MongoDB on GCP/Azure: in-cluster MinIO crash-loops ("file access denied, drive may be faulty")
**Why:** MongoDB backups were only built for AWS (S3); GCP and Azure fell back to an in-cluster MinIO
made for minikube (its non-root user cannot write the root-owned cloud disk, and the deploy loaded the
images into the local minikube). **Now:** GCP backs up to Google Cloud Storage (bucket
mongodb-db-backups-<project number>, HMAC key of service account mongodb-backup-svc) and Azure to Azure
Blob (account mongobackup<subscription>, container mongodb-backups); credentials in
shared/secrets/runtime/mongodb_secrets.env. DESTROY MongoDB (leftover MinIO), then DEPLOY again.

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
### MySQL REPLICATION TEST: replica crashes -- "/var/lib/mysql/is_writable (Permission denied)"
**Why:** the test replica (`percona/percona-server`) runs MySQL as uid 1001, and a new cloud disk
(Azure Disk, EBS, Persistent Disk) is owned by root; minikube's disk is world-writable, so it only
failed on clouds. **Now:** the replica pod has `securityContext.fsGroup: 1001`, so Kubernetes makes
the disk writable for MySQL on every scope.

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

### PMM: "Firefox can't connect to the server at 127.0.0.1:18443"
**Why:** on Kubernetes-backed scopes (local Kubernetes, AWS, Azure, GCP) PMM is reached through a
local kubectl port-forward, which stops on sleep, a network blip or a backend restart.
**Now:** CONNECTION INFO -> PMM -> Web Access shows "Tunnel running/stopped" and a **Start access**
button: it starts the tunnel again if needed (`web_access.sh start`, idempotent) and then shows how to
log in (URL, user admin, password via Show, accept the self-signed certificate). No tab is opened.
The tunnel runs in its own session, so restarting the backend no longer stops it.

### Workload START on AWS/Azure/GCP: ImagePullBackOff "mysql-sysbench-workload:local ... repository does not exist"
**Why:** the MySQL (sysbench) and MongoDB (YCSB) workload images were only built inside local
minikube; a cloud cluster has nowhere to pull them from. **Now:** `scripts/release/publish_workload_images.sh`
publishes both to the GitHub Container Registry (`ghcr.io/<owner>/...`, Public, linux/amd64, tag =
content hash, idempotent) and writes the `image-uri` files the cloud workloads read. Local Kubernetes
keeps its `:local` images; PostgreSQL needs no image. Re-run the tool after changing a workload
Dockerfile or its inputs.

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

### Local DEPLOY: "RSRC_DOCKER_STORAGE: Docker is out of disk space! (/var is at 99%)"
<!-- dbplat-docker-disk-full -->
Docker Desktop's VM disk can fill as image-build caches grow (for example, while publishing workload
images). This is separate from the Linux host's Podman image store and from K3s containerd storage.
The historical filename `support/free_docker_space.sh` is retained, but that script now manages the
rootful Podman image store on a Linux host (Lima/WSL): it removes dangling Podman images only and keeps
containers, volumes, tagged images and K3s containerd images. Run it only when the Linux host's Podman
store is the source of disk pressure. It does not reclaim Docker Desktop's VM disk. For Docker Desktop
storage, use Docker Desktop -> Settings -> Resources -> Disk usage limit, then DEPLOY again.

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

### Sybase on AWS / Azure / GCP: "available on request" (greyed out)
<!-- dbplat-sybase-local-only -->
Sybase's image is built from the customer's own licensed SAP installer and is never published
(the licence does not allow redistributing it), so a cloud cluster has nowhere to pull it from.
Included: Docker and local Kubernetes. On AWS, Azure and GCP Sybase is available on request
(the image goes into a private registry on that cloud). On a cloud scope the DATABASE panel shows
"SYBASE (on request)" with its buttons off, the scoreboard shows a greyed ON REQUEST, and every
cloud orchestrator prints the same "[SKIP] Sybase on <cloud> is available on request".
One rule in `ui/frontend/src/hooks/scopeSupport.js`.

### Release bundle: personal email replaced by "your_email"
<!-- dbplat-scrub-email -->
`scripts/release/package_release.sh` (step 4b) replaces your address -- `git config user.email`,
plus any listed in `RELEASE_SCRUB_EMAILS` (space-separated) -- with `your_email` in every packaged
file, including the text inside .docx/.xlsx/.pptx. Your repo is not changed. If the address is in
a binary file or split across formatting inside a document, no tarball is made: fix that file.
GitHub user names in image paths (ghcr.io/<owner>/...) are not emails and are kept.

### Setup on macOS: Lima is missing or the Ubuntu guest will not start
<!-- dbplat-mac-installer -->
Run the common customer entry point from the unpacked release directory:
`bash setup/setup.sh`. It requires Homebrew on the Mac to install Lima, then
creates or starts the isolated Ubuntu 24.04 guest and runs the shared Linux
setup inside it. Go, Node.js, K3s/containerd, kubectl and Helm are installed in
Ubuntu, not on macOS. Docker Desktop and Minikube are not installed.

If Homebrew is missing, install it from <https://brew.sh>, open a new Terminal
and run setup again. Check the VM with `limactl list runshore-linux` and inspect
`~/.lima/runshore-linux/lima.yaml`. The VM must have `mounts: []` and forward
ports 5173, 9999 and 8080. The bootstrap refuses an existing VM whose isolation
or port-forward settings do not match; it does not silently change them.

### Legacy macOS installer errors: Docker Desktop, Minikube or Homebrew source builds
These messages apply only to older native-macOS releases. The current macOS
customer path is Lima + Ubuntu 24.04 + K3s/containerd. Do not run the retired
`tools/macos_installer.sh` or `tools/update-macos-installer.sh` scripts; use
`bash setup/setup.sh` instead.

### Sybase workload START: "no entry found under that name" (assessmentdb)
<!-- dbplat-sybase-ensure-db -->
A fresh Sybase DEPLOY creates the server but not the `assessmentdb` database; ASSESSMENT creates it.
Workload START now checks first and creates `assessmentdb` only when it is missing (an existing
database is never dropped), so START works straight after DEPLOY and can be pressed any number of times.

### ASSESSMENT fails at "publishing result" with "Permission denied"
The test itself passed; only writing the result file failed, because a platform folder refuses writes:
owned by another user (usually after something was once run with sudo), a macOS ACL "deny" entry, or a
lock flag. `ls -ledO <folder>` shows which. Run `fix_sybase_workload_db.sh`: it test-writes every
runtime/evidence folder, shows what is wrong, asks first, repairs, then re-tests. Run ASSESSMENT again.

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

### Databases freeze or crash: Kubernetes node disk full (seen live with MySQL/PXC)
<!-- dbplat-disk-check -->
At 100% disk PXC froze every write (sysbench hung for hours, `ERROR 1114 ... table is full`) and the
cluster later crashed. Locally the node disk is Docker Desktop's disk, so old Docker volumes and
images fill it. VALIDATE now fails and RECOVER stops before restarting anything when a node has
< 2 GB or < 3% free (warning below 10 GB / 10%), on every database and scope. Free space with
`free_docker_volumes.sh` (local) or a bigger node disk (cloud), then RECOVER.

### CONNECTION INFO: "Show" does nothing / no Password row / New Relic "not yet enabled"
<!-- dbplat-conninfo-passwords -->
Each database's password source is now in one table (`ui/backend/routes/connectioninfo_credentials.go`),
for every scope. Kubernetes (local/AWS/Azure/GCP): PostgreSQL `platform-postgres-app/password`,
MySQL `internal-pxc-db/root` (then `pxc-db-secrets/root`), MongoDB `MONGODB_CLUSTER_ADMIN_PASSWORD`
(user `clusterAdmin`), Sybase `platform-sybase-credentials/password`. Docker: the database container's
own environment, then the env files its deploy script uses. Every database shows a username, and a
failure shows "not available (HTTP …)" on screen instead of nothing. New Relic (Kubernetes) now shows
agents ready, licence set + region (never the key), the web UI link and which databases are registered.

### Observability DESTROY refused: "[BLOCKED] … is still registered with: …"
<!-- dbplat-obs-destroy-guard -->
Seen live: New Relic was destroyed while MySQL was still registered; MySQL UNREGISTER then failed with
`namespaces "newrelic" not found` and the app kept showing MySQL as registered. DESTROY of New Relic,
PMM or Splunk is now refused (nothing changed) while any database is still registered with it, on every
scope (Docker, local Kubernetes, AWS, Azure, GCP), using the same check as the registration status.
Fix: REGISTRATION -> the tool -> UNREGISTER each listed database, then DESTROY again.
If the tool is already gone, UNREGISTER still succeeds and clears the leftover registration
(MySQL New Relic now does this too). Code: `ui/backend/routes/observability_destroy_guard.go`.

### Docker Desktop disk full (local minikube databases freeze)
<!-- dbplat-free-disk -->
Local minikube uses Docker Desktop's disk, so anything that fills Docker fills the cluster (seen live:
MySQL/PXC froze, then crashed). Usual causes: volumes left behind by removed containers, the Linux test
machine's Docker volume (often 100+ GB, kept by `linux_stage_docker.sh --remove`; use `--remove-all`),
and unused images. Press **DISK SPACE** in the app (or run
`bash scripts/maintenance/free_disk_space.sh --report`) to see where the space is, then
`bash scripts/maintenance/free_disk_space.sh` -- it asks before each cleanup and keeps images built here
(sybase-*, *:local, dbplat-*, nri-db-*). Platform scripts now remove containers with `docker rm -f -v`,
so they no longer leave volumes behind. VALIDATE and RECOVER warn before the disk is full.

### WORKLOAD STATUS says STALLED (or used to say RUNNING while nothing happened)
<!-- dbplat-workload-live -->
RUNNING used to mean only "the workload process/pod exists". Seen live with MySQL: the node disk
filled, every write froze, and status still said RUNNING for hours. Now, on Kubernetes (local, AWS,
Azure, GCP), every database uses the same rule: RUNNING only when the workload really did work
recently -- MySQL sysbench tps > 0 (60 s), PostgreSQL pgbench tps > 0 (30 s), MongoDB YCSB ops/sec > 0
(60 s), Sybase rows inserted (30 s). STARTING while it loads data; STALLED when it is up but idle --
check the disk (DISK SPACE button) and the database (VALIDATE), then STOP and START the workload.
Rules: `db-platform/<db>/workload/kubernetes/liveness.sh`.
Sybase data in New Relic is event type `SYBASE` (`FROM SYBASE SELECT count(*) SINCE 10 minutes ago`).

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

### Splunk has workload numbers but no database stats or CPU
<!-- dbplat-db-stats -->
The workload feed (`observability/splunk/lib/workload_to_splunk.py`) also sends, every 30 s and for every
deployed database: `sourcetype=dbplat:dbstats` (MySQL InnoDB/threads/Galera, PostgreSQL pg_stat_database,
MongoDB serverStatus, Sybase ASE counters; counters as `*_per_sec`) and `sourcetype=dbplat:resources`
(CPU millicores and memory MiB per container, from the Kubernetes metrics server).
If a database's stats are missing, `shared/state/splunk/workload-feed.log` says why (once).

### Splunk: where are the charts?
<!-- dbplat-splunk-dashboards -->
Dashboard "Database platform - live overview" (Splunk > Dashboards, or
http://localhost:18000/en-US/app/search/dbplat_database_overview): workload, CPU/memory, MySQL InnoDB
and Galera health, PostgreSQL / MongoDB / Sybase activity and MySQL log warnings, with a database picker.
Source: `observability/splunk/dashboards/*.xml`; Splunk DEPLOY installs them
(`observability/splunk/lib/install_dashboards.sh`, safe to re-run after editing).

### Splunk slow when changing the time range or database picker
<!-- dbplat-workload-dashboards -->
Cause: the overview dashboard ran ~20 separate searches on every change; on minikube Splunk
queues them, so it felt like "re-registering". Fix: dashboards use a few base searches
and every panel post-processes them (3-4 searches per refresh).
Per-database dashboards with the same layout: `dbplat_workload_mysql`, `_postgres`,
`_mongodb`, `_sybase` (http://localhost:18000/en-US/app/search/dbplat_workload_mysql).
Change the layout once in `observability/splunk/dashboards/build_workload_dashboards.py`,
run it, then `bash observability/splunk/lib/install_dashboards.sh`.

### Splunk web (localhost:18000) or PMM (127.0.0.1:18443) "Unable to connect" after Kubernetes restarted
<!-- dbplat-keep-forwarding -->
Seen live: Splunk was running, but its port-forward log ended with `error: lost connection to pod` at
the moment Kubernetes restarted its containers; `kubectl port-forward` never reconnects, so the page
stayed down. Splunk and PMM web access now run the tunnel through `platform/lib/keep_forwarding.sh`,
which starts it again 3 s after it stops (every Kubernetes scope). Logs:
`shared/state/splunk/web-port-forward.log`, `runtime/state/pmm/web-access.log`.

### New Relic dashboards
<!-- dbplat-nr-dashboards -->
New Relic DEPLOY creates "Workload - MySQL / PostgreSQL / MongoDB / Sybase ASE" and "Database platform -
overview" (same layout as Splunk and PMM) and CONNECTION INFO links them. It needs the optional ADMIN
field "New Relic User API Key" (one.newrelic.com -> API keys -> type USER, starts NRAK-); without it the
step says so and skips. Re-run any time: `bash observability/newrelic/dashboards/install_dashboards.sh`.
Each widget uses the first query that has data; "Not collected by New Relic" means no integration sends
it (latency usually). A database registered after DEPLOY: run the installer again to pick its best queries.

### "not available (Failed to fetch)" (Show password, other buttons) after the app restarted
<!-- dbplat-no-tty -->
The UI web server (Vite, :5173) had exited: `logs/frontend-ui.log` ends with `Error: read EIO ...
TTY.onStreamRead`. It was started in the background still attached to the terminal; a background
read from a terminal fails and Vite stopped. The backend (:8080) was fine. `scripts/runtime/manage-stack.sh`
now starts proxy, Vite and backend with `< /dev/null`. Recover: `bash scripts/runtime/manage-stack.sh start`,
then reload the page.

### Pods restart in waves, "Node is not ready", MySQL nodes resync, "TLS handshake timeout"
<!-- dbplat-minikube-size -->
Seen live: minikube was created with a fixed 4 CPUs / 6.5 GB; with MySQL (3 nodes), Splunk and a
workload the load was ~21 and memory 90%. etcd and MySQL liveness checks timed out, the node went
"not ready", and Kubernetes restarted containers (storage-provisioner 26x, metrics-server 27x).
Check: `minikube ssh -- uptime` (load far above the CPU count) and `docker stats --no-stream minikube`.
Fix without a restart: `docker update --cpus <Docker CPUs> --memory <MB>m --memory-swap <MB>m minikube`
(Docker Desktop memory minus ~3 GiB). DEPLOY now sizes new clusters from Docker Desktop
(`platform/local/minikube/deploy.sh`; MINIKUBE_CPUS / MINIKUBE_MEMORY override).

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

### Workload says RUNNING but hardly anything happens (any database)
<!-- dbplat-workload-degraded -->
Seen live: MySQL at 0.16 tps with "Lost connection to server" errors showed RUNNING (Sybase the same).
One rule for all databases now (`platform/lib/workload_health.sh`): RUNNING = at least 1 op/s and
errors under 10%; DEGRADED = barely working or mostly failing (the warning shows ops/sec and errors/sec);
STALLED = no work. DEGRADED almost always means the database is struggling (nodes resyncing, starved
Kubernetes) -- restarting the workload will not help; check PLATFORM STATUS and the pods.
Regression test: `bash platform/lib/workload_health_test.sh .`

### Sybase: "FAIL: data_dev missing" (all devices missing) / assessmentdb gone after a restart
<!-- dbplat-sybase-master-pvc -->
ASE's master device (its catalogue of devices and databases) lived inside the container; any
container restart (Kubernetes restart wave, Mac sleep) brought ASE back with a blank master although
the data files were safe on their PVCs. Master now has its own PVC `sybase-master` (shared with
nothing), mounted at /opt/sap/data with the install's other device files and SYBASE.cfg, seeded once
from the image by the `seed-master` init container. Proof: `fix_sybase_master_pvc.sh` restarts the pod
and compares devices, "number of devices" and assessmentdb. Older clusters: run Sybase DEPLOY then
the preparation once.

### Docker scope: workload RUNNING but barely working; no workload data in Splunk
<!-- dbplat-workload-docker -->
Docker workloads now use the same rule as Kubernetes (RUNNING / DEGRADED / STALLED), read from each
workload's log file (`platform/lib/workload_log_health.sh`; MySQL /tmp/mysql_workload.log, the others
runtime/logs/platform/workload_platform_<db>_docker.log). Sybase on both scopes: rates between the last
two batches, a failed batch counts as 100 rows. Splunk DEPLOY on Docker now starts the workload/stats/CPU
feed (`observability/splunk/lib/workload_feed.sh`, SCOPE=docker: HEC on localhost, token from
shared/state/splunk/hec-token) and installs the same dashboards. Tests: `bash platform/lib/workload_health_test.sh .`
and `bash platform/lib/workload_log_health_test.sh .`

### PMM token: do I need the PMM web page to create it?
<!-- dbplat-pmm-token -->
No. PMM DEPLOY and VALIDATE (Kubernetes and Docker) run `observability/pmm/lib/ensure_token.sh`
before checking the token: if ADMIN has no `PMM_SERVER_TOKEN`, or PMM rejects it (new install, a new
Docker container), it creates the Admin service account `dbplat-platform` and a token through PMM's
API with the PMM admin password the platform already holds (Kubernetes Secret `pmm-secret`), and saves
it in ADMIN. A token PMM accepts is kept. Never printed. Test: `bash observability/pmm/lib/ensure_token_test.sh .`
If it says `[WARN] ... save a PMM token in ADMIN by hand`: PMM web UI -> Administration -> Users and
access -> Service accounts -> add an Admin service account -> Add service token.

### PMM DEPLOY: "Local port 18443 is already in use. Refusing to terminate an unrelated process."
<!-- dbplat-pmm-same-tunnel -->
**Why:** the PMM page was opened before DEPLOY with `tools/pmm_start.sh` -- the same tunnel
(`kubectl port-forward svc/monitoring-service 18443:443`), but DEPLOY only recognised its own.
**Now:** `observability/pmm/deploy/kubernetes/web_access.sh` recognises that tunnel by its command line
and replaces it with the self-restarting one; STOP / PMM destroy close it too. Any other program on
18443 is never stopped. Test: `bash observability/pmm/deploy/kubernetes/web_access_test.sh .`

### PMM Query Analytics empty / "No Kubernetes MongoDB resources detected"
<!-- dbplat-mongodb-qan -->
**Why:** PMM DEPLOY looked for Kubernetes kind `mongodb`; the Percona operator's kind is
`perconaservermongodb` (`psmdb`), so MongoDB was never registered. And MongoDB only sends queries to
Query Analytics when its profiler is on (MySQL uses perfschema and PostgreSQL pg_stat_statements, which
were already on).
**Now:** DEPLOY uses the exact kinds (`perconaservermongodb`, `clusters.postgresql.cnpg.io`). The
profiler is on, 1 in 100 operations: Kubernetes `db-platform/mongodb/manifests/values.yaml`
(`operationProfiling: mode all, rateLimit 100`; changing it restarts the MongoDB pods one at a time),
Docker `mongod --profile 1 --slowms 0 --slowOpSampleRate 0.01`.
A PMM alert "Query Analytics API is down" right after PMM starts is normal (qan-api2 waits for
ClickHouse); it clears by itself.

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

### Every test starts from a clean state (clean start)
<!-- dbplat-clean-start -->
Every PITR / FAILOVER / REPLICATION / assessment script (all databases, Kubernetes and Docker) first
runs `scripts/runtime/stop_inflight.sh --db <db> --caller $$`: older runs of that database are stopped,
an unfinished MySQL restore is cancelled (waits until 3 nodes), the PostgreSQL PITR clone and
replication-test replicas are removed, and the workload is stopped. The database and the monitoring
tools are kept. Nested runs skip it (DBPLAT_CLEAN_START). Reset Stack still cleans every database.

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

### Workload stops by itself after 60 minutes ("FINISHED: time limit ... reached")
<!-- dbplat-workload-timer -->
Every workload (MySQL, PostgreSQL, MongoDB, Sybase; Docker and Kubernetes) stops by itself after
ADMIN "Workload time limit (minutes)" (`WORKLOAD_MAX_MINUTES`, default 60, 0 = no limit), so it never
fills the disk (a two-day MySQL workload left 13 GB of change logs and a 4-hour PITR restore).
START sets the deadline (`platform/lib/workload_timer.sh arm`); a small watcher checks the clock every
30 s and runs the workload's own STOP at the deadline; STATUS shows "Time limit: stops by itself at
HH:MM" and stops an overdue workload itself (e.g. after the Mac restarted); STOP cancels the deadline.
Press START again for another period. State: `runtime/state/workload/<db>.timer` / `.finished`.
Test: `bash platform/lib/workload_timer_test.sh .`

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

### New Relic DEPLOY (Kubernetes): "DaemonSet newrelic-bundle-nrk8s-kubelet not ready ... Available: 0/1"
<!-- dbplat-nr-privileged-local -->
**Why:** the New Relic infrastructure agent 1.80.x crash-loops on its data folder when it is not
privileged (github.com/newrelic/infrastructure-agent/issues/2333). The cloud deploy had the fix
(`--set newrelic-infrastructure.privileged=true`, 19 Oct); the local Kubernetes deploy
(`observability/newrelic/deploy/kubernetes/deploy.sh`) did not. **Now** both use it. Docker already runs
the agent with `--privileged`. Check: `kubectl get pods -n newrelic` and
`kubectl logs -n newrelic <nrk8s-kubelet pod> -c agent --previous`.

### "MySQL namespace not found" / "Unable to connect to the server: dial tcp 127.0.0.1:...": Docker or minikube is down
<!-- dbplat-cluster-preflight -->
Seen 2026-10-26: Docker Desktop's Linux VM stopped at 12:23 (its log just ends: no out-of-memory, no sleep,
no disk issue, nothing asked it to stop -- most likely the VM kernel froze; Docker runs it with
`loglevel=1 panic=0`, so nothing is recorded). Docker Desktop still showed "running"; SPLUNK UNREGISTER at
12:45 then failed with "MySQL namespace not found" because `kubectl get namespace` timed out.
Now every local-Kubernetes action starts with `platform/lib/cluster_preflight.sh` (`docker ps -q`, then
`kubectl get --raw=/readyz`, each time-limited) and stops with "Docker is not answering ... Nothing was run
or changed. Fix: click KUBERNETES DEPLOY" -- DEPLOY restarts a hung Docker and resumes the databases.
Not checked: KUBERNETES DEPLOY, RECOVER (own check), the status poll, Docker scope, clouds.
If it happens again: run `docker desktop diagnose` BEFORE restarting -- it is the only thing that keeps the VM state.
Evidence: ~/Library/Containers/com.docker.docker/Data/log/{host,vm}/ (rotated files have no .log suffix).
Code: `ui/backend/execution/cluster_preflight.go` (withClusterPreflight), `platform/lib/cluster_preflight.sh`.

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

### REGISTER when the database is not deployed: "[BLOCKED] ... DEPLOY <database> first"
<!-- dbplat-register-requires-db -->
<!-- dbplat-count-no-crd -->
Seen 27 Oct on Azure: SPLUNK REGISTER (MongoDB) on a newly deployed cluster without MongoDB stopped after
"[STEP 1] Validate prerequisites" with no reason ("kubectl get psmdb" failed because the MongoDB operator
was not installed, and set -e + pipefail ended the script before its message).
Now (1) the app refuses REGISTER up front -- every database, tool and scope -- with
"[BLOCKED] <TOOL> REGISTER (<database>): Database is not deployed (namespace <ns> absent) ... Nothing was
changed. DEPLOY <database> in this scope first" (Docker: container <db>-assessment absent).
Code: `ui/backend/routes/registration_requires_database.go` (guardedRegisterCommand; Kubernetes family uses
databaseAbsent from registration_needs_database.go). Not blocked when the cluster/Docker cannot be asked,
and UNREGISTER is never blocked. (2) As a backstop, the scripts' database counts read
`{ kubectl get psmdb -A --no-headers 2>/dev/null || true; } | wc -l`, so they say "Found: 0".

### Azure/GCP DESTROY: "Stopping <db> workload (kubernetes) ... workload stop failed; aborting destroy"
<!-- dbplat-cloud-scope -->
Seen 27 Oct (Azure MongoDB DESTROY). The app runs `platform/cloud/<cloud>/orchestrator/destroy.sh <db>`
without `SCOPE=`; AWS's orchestrator sets `export SCOPE="aws"` itself, but Azure and GCP did not, so the
database destroy's first step (`shared/lib/idempotent_destroy.sh` stop_workload_if_present) stopped the
workload for scope `kubernetes` (local minikube) and failed. Now Azure and GCP deploy.sh/destroy.sh set
`export SCOPE="azure"` / `"gcp"` right after CLOUD_PROVIDER. By hand: `SCOPE=azure bash db-platform/<db>/workload/kubernetes/stop.sh`.

### MongoDB DEPLOY/VALIDATE: "MongoDB members span 2/3 nodes"
<!-- dbplat-mongodb-spread -->
Seen 27 Oct on Azure (3 nodes): rs0-0 and rs0-2 scheduled on the same node. `manifests/values.yaml` sets
`antiAffinityTopologyKey: "none"` (needed for single-node minikube) and it applied on every scope, so nothing
told the scheduler to spread the members. Now `deploy/kubernetes/deploy_cluster.sh` counts Ready nodes:
at least as many as members -> `--set replsets.rs0.affinity.antiAffinityTopologyKey=kubernetes.io/hostname`
(each member must be on its own node); fewer -> "none". Override with MONGODB_ANTI_AFFINITY.
If a node has no room for a member (300m CPU, 1Gi) that member stays Pending: free the node or add one.
Moving an existing cluster: MONGODB DEPLOY again (the operator restarts members one at a time).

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

### Assessment dashboards: pass rate for one scope
<!-- dbplat-assessment-scope -->
Every Assessment dashboard (MySQL, PostgreSQL, MongoDB, Sybase; Splunk, PMM, New Relic) has a Scope picker:
All, Docker, Kubernetes, AWS, Azure, GCP. Every panel follows it, so the pass rate and run count are for the
scope you pick. Splunk and PMM default to All; New Relic ticks every scope by default. Built by
`observability/<tool>/dashboards/build_assessment_dashboards.py`; installed by each tool's DEPLOY.

### PMM Assessment dashboards empty for AWS / Azure / GCP ("PMM refused the import (HTTP it))")
<!-- dbplat-pmm-import-answer -->
Seen 27 Oct. On the cloud PMM pod kubectl adds 'Defaulted container "pmm" out of: pmm, pmm-init (init)'; the
results sender read that note as PMM's answer, counted the first batch (oldest runs: Docker and Kubernetes) as
refused and stopped, so the cloud runs never reached PMM. `platform/lib/ship_results.py` now reads PMM's
answer apart from kubectl's notes (import_answer) and shows a real refusal's reason.
Test: `python3 platform/lib/ship_results_pmm_test.py`.

### "secrets.env: line N: ...: command not found" on every action
<!-- dbplat-admin-safe-values -->
Seen 27 Oct: the Anthropic key was saved in ADMIN with a label and spaces in it ("... key: sk-ant-..."); the
settings file is read with `source`, so every DEPLOY failed at that line. ADMIN now drops spaces and line
breaks around a value, and refuses (with the reason, nothing saved) a value containing a space, line break,
quote or one of  $ \ ; & | < > ( )  -- every field, the AWS pair included before its live check. The Anthropic
key must start with sk-ant-. Code: `ui/backend/routes/admin_value_formats.go` (checkStorableValue).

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
## Linux (k3s) and the Linux VM

Full detail: `docs/linux-local/Linux-Runbook-VM.md`.

| Symptom | Cause | Fix |
|---|---|---|
| Browser "localhost refused to connect" (Linux VM) | RunShore not running in the VM, or the VM is stopped | `limactl list runshore-linux`; start RunShore detached (`runshore_use_vm_stack.sh`) |
| The VM stopped after running `manage-stack.sh` on the Mac | On the Mac, ports 5173/9999/8080 belong to Lima's port forward. Before 23 Nov, the Mac `stop`/`reset` force-killed every process on those ports, including Lima's forwarder and even browser connections. | Fixed 23 Nov: it kills only listeners, never Lima's forwarder (`[SKIP] Port … is forwarded by the Lima VM`), and `start` refuses while Lima holds the ports. To bring the VM back: `limactl start runshore-linux` |
| Proxy and UI die right after a start from `limactl shell … bash -lc` | They are killed when that shell session ends | Start detached: `setsid nohup bash scripts/runtime/manage-stack.sh reset > logs/stack-start.log 2>&1 < /dev/null &` |
| UI shows Sybase/Docker again; buttons run nothing | A Mac copy of RunShore answers on the same ports | Stop the Mac copy only if the ports are NOT held by `limactl`; start RunShore in the VM |
| k3s step fails during setup | `kubectl` is the k3s symlink (reads `/etc/rancher/k3s/k3s.yaml`) | Installer uses `INSTALL_K3S_SYMLINK=skip` and upstream kubectl; context `k3s` in `~/.kube/config` |
| Preflight asks for Docker on Linux | Old rule checked Docker for every local context | Docker is checked only for `minikube*` contexts |
| Reset Stack: "Clean start incomplete" | Teardowns failed when a namespace did not exist | Fixed in `8a20408` |
| Status reads DEPLOYED/REGISTERED before the job ends | The panel shows the live state polled every 5 s | Fixed in `433c2fc` (DEPLOYING…/REGISTERING… while running) |
| Empty scope row, no pods, tab keeps spinning, VM healthy | Open: Chrome's connections to `localhost:9999` after restarts suspected | Check `http://localhost:9999/api/scope`; flush `chrome://net-internals/#sockets` or quit Chrome |
| `HOST: ?`, "last update NNNNs ago -- cluster slow or unreachable", scope buttons do nothing; yet `curl http://127.0.0.1:9999/api/scope` answers 200 | Before 24 Nov the UI called a hard-coded `localhost:9999` / `localhost:8080`. Chrome tried IPv6 (`::1`, not forwarded by Lima) or reused connections to a copy that had stopped (after switching between the Mac copy and the Linux copy). | Fixed 24 Nov: the UI uses the host it was opened from (`services/hosts.js`); open `http://127.0.0.1:5173/`. On an older copy: `chrome://net-internals/#sockets` → Flush socket pools, then open a new tab. |
| Windows (WSL2) backend rebuild: `go test` stalls on `TestEnsurePMMWebAccessStartsTunnel` (136 s, FAIL); Connection Info or the PMM web link slow to answer | `kubectl config current-context` intermittently took ~28 s on WSL2 under memory pressure (WSL capped at 5 GB, k3s plus a Go build). The PMM tests also called the real `kubectl`. Check with `cat /proc/pressure/memory` and `free -m` (read `available`, not `free`). | Fixed 24 Nov: `currentKubectlContext()` stops after 5 s with "took longer than 5s (machine busy?)"; the PMM tests run with a PATH holding only bash (`routes/kubectl_timeout_test.go`, `routes/pmm_web_access_test.go`). `RUNSHORE_TEST_SKIP` is no longer needed. Lasting cure: give WSL more memory (`.wslconfig`). |
| Not sure which copy of RunShore the browser is using | Mac copy and VM copy use the same ports | The **HOST** chip in the top bar shows MAC, LINUX VM or WINDOWS WSL2 and the git branch (after `runshore_vm_host_indicator.sh`) |


<!-- dbplat-multi-env-troubleshooting -->
## Windows (WSL2), the three environments and repo sync

Full detail:
- `docs/windows-wsl/Windows-WSL2-Runbook.md`
- `docs/repo-sync/README.md`
- `docs/history/2026-W47-environments-and-repo-sync.md`

| Symptom | Cause | Fix |
|---|---|---|
| Windows browser `ERR_CONNECTION_REFUSED` on `127.0.0.1:5173`, while PowerShell got 200 earlier | WSL shut the distro down after the last session (SSH or terminal) closed. The stack, k3s and the databases stopped with it. | Install the autostart: `tools/environments/runshore-stack-autostart.sh` (systemd unit, `.wslconfig` idle timeouts `-1`, logon task). Check with `tools/environments/runshore-win-stack-check.sh`. |
| Health check says "distro up for 00:2x" | The distro had stopped and was just started again from cold by the check itself | Same as above |
| `http://[::1]:5173/` returns `000`; `localhost:5173` sometimes fails | Vite listens on IPv4 loopback only (`server.host: '127.0.0.1'`, by decision, in all three repos) | Use `http://127.0.0.1:5173/` |
| RunShore (and Chrome's own tabs) black with white text and cyan on Windows | Windows **High Contrast** is on | **Left Alt + Left Shift + Print Screen**, or Settings → Ease of Access → High contrast → off |
| `wsl: Failed to start the systemd user session for '<user>'` | WSL warning on cold start; per-user services only | Harmless for RunShore |
| `Binary file (standard input) matches` from a script talking to WSL | `wsl.exe` output contains UTF-16 NUL bytes, so `grep` treats it as binary | Strip NULs first: `tr -d '\000'`, then `grep -a` |
| Pasted `ssh … wsl.exe … bash -lc "…"` one-liner fails with `is not recognized as an internal or external command` | Quotes mangled across terminal, SSH, Windows `cmd` and WSL | Use the tools (they send scripts base64-encoded) rather than long pasted one-liners |
| Linux `runshore-stack.service` fails: `status=217/USER`, "Failed to determine user credentials" | Wrong user in the unit. The Lima VM user is `<mac-user>` (the Mac user); only the home is `/home/<mac-user>.linux`. | Re-run `tools/environments/runshore-stack-autostart.sh`: it checks the user and falls back to the repo owner |
| Mac UI shows the Linux copy (or nothing) | Mac stack and Lima VM both use the Mac's 5173, 9999 and 8080 | Run one at a time: `limactl stop runshore-linux` before using the Mac stack |
| `repo-sync.sh`: `STOPPED by secrets guard` | A credential-type file is tracked, or would be added | Append its path at the **end** of `.gitignore`, `git rm --cached <file>`, commit, re-run. See `docs/repo-sync/README.md` section 6. |
| A new `.gitignore` rule under `tools/` has no effect (`git check-ignore -v` names `!/tools/**`) | The last matching rule wins, and `!/tools/**` (line ~402) comes after it. `/tools/secure.sh` appears twice, so "below `/tools/secure.sh`" is ambiguous. | Put the rule at the very end of `.gitignore` |
| `repo-sync.sh`: `uncommitted local work` (Linux or Windows) | Real local edits that `macos` doesn't have | Commit them on that environment's branch, or move the change to the Mac |
| `repo-sync.sh`: `merge conflict with origin/macos - merge aborted` | An environment-only commit clashes with the Mac | Repo unchanged. In that environment: `git merge origin/macos`, fix, commit, push, then re-run. |
| ADMIN / setup: after rotating the AWS access key, both fields fail. New Key ID gives `SignatureDoesNotMatch`; new Secret gives `InvalidClientTokenId`. | Each field was checked against the OLD stored other half. Fixed 23 Nov. | Save both new halves one after the other, in either order. The first says "not saved … now save the new …"; the second saves both. Also update the CLI: `aws configure`. Each environment (Mac, Linux, Windows) has its own ADMIN store. |
| `aws` CLI: `InvalidClientTokenId` while ADMIN shows the AWS key as configured | The CLI's own `~/.aws/credentials` holds a rotated (dead) key. `cloud_login.sh` never replaces a CLI login that exists, even a broken one. | `aws configure` with the new key, or move `~/.aws/credentials` aside so the next DEPLOY writes ADMIN's key. Check the source with `aws configure list`. |
| Cloud DEPLOY/DESTROY: `[STOP] <cloud> is owned by <environment> (<host>, branch <b>)` | Cloud ownership guard: another environment owns this cloud deployment | Run it in the owning environment. If that environment is gone: `bash platform/lib/cloud_owner.sh <cloud> takeover --yes`. See `docs/design-decisions/cloud-ownership-guard.md`. |
| A cloud DEPLOY ran but another environment still sees the cloud as `no owner` / `free` | Before 25 Nov the guard claimed ownership only for the targets `infrastructure` and `full`; the UI DEPLOY sends `kubernetes` | Fixed 25 Nov: any deploy with no owner claims it. For a cluster deployed before the fix, run in the environment that deployed it: `bash platform/lib/cloud_owner.sh <aws|azure|gcp> takeover --yes`. Check: `GET /api/v1/cloud-owner?refresh=1` |
| Cloud owner shows `UNKNOWN -- cannot read the ownership record` while a deploy is running on a small machine | The guard gives each cloud CLI call 30 s; on an 8 GB laptop under deploy load one read took about 37 s | Read again when the machine is less busy (`?refresh=1`); reads normally take 1-2 s. The DEPLOY/DESTROY guard fails closed, so nothing unsafe happens |
| Cloud DEPLOY/DESTROY: `[STOP] Cannot read the <cloud> ownership record` | The cloud CLI isn't logged in, or has no access to the state bucket. The guard fails closed. | Fix the login (ADMIN / setup). Emergency only: `RUNSHORE_OWNER_GUARD=off` for one run. |
| Fresh clone: `setup-wordpress.sh` stops with "wp-config.php not found" | `wp-config.php` is per-environment and no longer in git | Open item: create it from `wp-config-sample.php`. Existing environments keep theirs. |
| Linux `linux_host.sh destroy`: `✗ Ansible still present`, `failed: 1` | Ubuntu 24.04 puts `/usr/bin/ansible` in the package `ansible-core`; the uninstaller only purged `ansible` | Fixed 24 Nov: the uninstaller purges `ansible` and `ansible-core`, and the installer no longer installs Ansible (nothing live uses it). On an older copy: `sudo apt-get purge ansible-core` |
| Windows `prepare_windows_host.ps1`: `FAIL virtualisation OFF in the BIOS/UEFI` | CPU virtualisation (Intel VT-x / AMD-V, "SVM Mode") is off in the firmware; WSL 2 cannot run | A firmware setting, not something a script can change: follow the steps the script prints (firmware key per PC maker, setting name, save with F10), then run it again. Company laptop: ask IT |
| Windows `prepare_windows_host.ps1` ends with `RESTART WINDOWS NOW` or `Create your Linux user once` (exit code 3) | Expected: a Windows feature was just enabled, or the new Ubuntu has no Linux user yet | Restart Windows (or open `RunShore-Ubuntu-24.04` once and create the user), then run the script again -- it carries on |
| From the Mac: `ssh -t runshore-laptop wsl.exe -d RunShore-Ubuntu-24.04 --cd ~` prints `chdir(/Users/...) failed` and opens in `/` | The Mac shell expanded `~` to the Mac home before ssh sent it | Quote it: `ssh -t runshore-laptop "wsl.exe -d RunShore-Ubuntu-24.04 --cd ~"` (harmless otherwise: `cd ~` inside works) |
| Linux VM without a desktop, browsing through an SSH tunnel: UI opens but `HOST: ?`, nothing loads | Only port 5173 was tunnelled; the UI also calls the proxy (9999) and backend (8080) on the same address | Tunnel all three: `ssh -L 5173:127.0.0.1:5173 -L 9999:127.0.0.1:9999 -L 8080:127.0.0.1:8080 you@vm` |
| `package_release.sh`: `can't open file .../scripts/release/build_knowledge_bundle.py` | It packages the newest release TAG; that tag (e.g. v2.5.17) is older than the packager | Make a new release tag from the tested code first (version + CHANGELOG release entry), then package it |
| `tools/environments/runshore-linux-host-test.sh`: `template ".yaml" not found` | Lima 1.x only knows `template://ubuntu-24.04`; Lima 2.x uses `template:ubuntu-24.04` | None: the test tries both (Lima 1.x syntax first since 24 Nov) |
