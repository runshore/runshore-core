# Changelog

All notable changes to the Database Assessment Platform. Versions follow MAJOR.MINOR.PATCH (semantic versioning).

## Unreleased -- 2026-11-25

- Restarting RunShore names the running jobs and asks first, in the **Restart App** button and in `manage-stack.sh` (`start`, `full`, `stop`, `reset` and the new `restart [--build]`). Without a terminal it refuses (exit 3) unless `--yes` is given; a systemd stop only warns. A job cut off by a restart is reported as interrupted, with its log, instead of `execution not found`. All databases and scopes (2 Jan 2027)
- Cloud ownership guard: any DEPLOY on a cloud with no owner now claims ownership (before, only the targets `infrastructure` and `full` did, but the UI DEPLOY sends `kubernetes`) -- AWS, Azure and GCP (59f7535)
- Backend `GET /api/v1/cloud-owner`: who owns AWS, Azure and GCP (read-only, parallel, 60 s cache, `?refresh=1`) (51e39d2)
- Tested on AWS 25 Nov: Windows owns the cluster it deployed; Linux DEPLOY refused (exit 3). Detail: `docs/design-decisions/cloud-ownership-guard.md` section 6

## v2.6.2 -- 2026-11-25

- Release packages leave out Word, Excel, PowerPoint, PDF, Pages and Numbers files (they stay in git); clients get the Markdown docs. `package_release.sh` now asks only about key files
- `docs/history/2026-W48-linux-windows-install-and-v2.6.1.md`: what was achieved on 24 Nov (also in the Ask AI knowledge list)

Commits:

- (only repo-sync commits; see the notes above)

## v2.6.1 -- 2026-11-24

- Release scan: three test files (`platform/lib/workload_assessment_test.sh`, `ui/backend/ai/knowledge_test.go`, `ui/backend/routes/admin_pair_rotation_test.go`) build their made-up keys at run time, so the package's credential scan passes; the scan is as strict as before; no real credentials were involved (5672162)
- First release package with Linux and Windows support (see v2.6.0)

## v2.6.0 -- 2026-11-24

Environments and repository sync. Detail: `docs/history/2026-W47-environments-and-repo-sync.md`.

- Vite listens on `127.0.0.1` in all three repos (Mac, Linux, Windows); the UI URL is `http://127.0.0.1:5173/` (738d138)
- `tools/repo-sync.sh`: Mac `macos` -> Linux `linux-k3s` and Windows `wsl-k3s` over GitHub; idempotent; conflicts aborted cleanly; no force-push (738d138)
- Windows WSL repo connected to GitHub with a repository-scoped deploy key (738d138)
- Client-app credential files (Django `.env`, IDURAR backend `.env`, WordPress `wp-config.php`) no longer tracked; `.gitignore` block at the end; secrets guard in repo-sync; Linux and Windows keep their local copies (5067d86)
- Validated application autostart on Linux and WSL. The machine-specific automation used during engineering tests is not included in the consumer package.
- Added read-only Windows stack health checks for engineering validation; the host-specific helper is not included in the consumer package.
- `tools/repo-sync.sh`: reads the Lima VM status first, so a stopped VM is skipped instead of hanging at a hidden "start it now?" prompt (23 Nov)
- Docs: `docs/windows-wsl/Windows-WSL2-Runbook.md`, `docs/repo-sync/README.md`, troubleshooting section "Windows (WSL2), the three environments and repo sync"

- Cloud ownership guard (AWS, Azure, GCP): `platform/lib/cloud_owner.sh`, wired into the six cloud deploy/destroy orchestrators. One environment (Mac / Linux / Windows) owns each cloud deployment; others are refused; claimed on infrastructure deploy, released after a verified-clean destroy; explicit takeover. Design: `docs/design-decisions/cloud-ownership-guard.md` (23 Nov)
- ADMIN / setup: AWS key rotation works. Saving a new Access Key ID or Secret that fails against the OLD stored partner holds it as pending (memory only, never written); when the other new half is saved, the pair is checked together with AWS and both are saved. Bad values are still never saved (`ui/backend/routes/admin_credentials.go`, tests `admin_pair_rotation_test.go`) (23 Nov)
- `scripts/runtime/manage-stack.sh`: port clean-up acts only on processes LISTENING on 5173/9999/8080 (never clients such as the browser) and never on Lima's port forwarder. Before this, a Mac `stop` with the Lima VM running killed the forwarder and took the VM down. `start` now refuses while the Lima VM holds the ports (23 Nov)
- Improved engineering repository synchronization and backend rebuild validation across development hosts. Those repository-sync and host-specific rebuild helpers are not part of the consumer package (23 Nov).

- `scripts/runtime/manage-stack.sh status`: shows `LINUX VM (Lima)` instead of a misleading `ACTIVE` when the Lima VM forwards the RunShore ports on the Mac; proxy/backend checks count only RunShore's own listeners (24 Nov)

- UI calls the Node proxy (:9999) and Go backend (:8080) on the host it was opened from (`ui/frontend/src/services/hosts.js`), instead of a hard-coded `localhost`. Opened at `127.0.0.1:5173` it uses IPv4 throughout, which is what Lima and WSL forward. Fixes `HOST: ?`, a frozen feed and scopes not switching after the Mac browser moved between the Mac copy and the Linux copy (34 URLs in 21 files) (24 Nov)
- Go backend: `kubectl config current-context` has a 5 s limit (`routes/connectioninfo.go`), so a busy machine no longer stalls Connection Info or the PMM web link; PMM tests no longer call the real `kubectl` (Windows rebuild test stall, 136 s -> 0.02 s); new `routes/kubectl_timeout_test.go`

- Linux hosts (any Ubuntu 24.04/22.04 or Debian 12 with systemd: VMware / Hyper-V / VirtualBox / cloud VM, Lima, WSL 2): `scripts/install/linux_host.sh deploy | validate | destroy`; `scripts/install/runshore_service_linux.sh install | status | remove` (start at boot); `setup/setup.sh` offers the service at the end on Linux
- Windows: `scripts/install/windows/prepare_windows_host.ps1` (Windows version, BIOS virtualisation check with instructions, WSL features, WSL, Ubuntu 24.04, systemd, `.wslconfig`, logon task; `-CheckOnly`); the logon task now waits for RunShore and opens it in Chrome
- Ansible is no longer installed (nothing live uses it; Linux + macOS installers and the prerequisite check); the Linux uninstaller also purges `ansible-core`
- `docs/CLIENT_SETUP.md`: Linux and Windows are supported -- supported machines, install / check / remove, SSH tunnel for VMs without a desktop
- Tested 24 Nov: clean Ubuntu 24.04 VM install -> reboot -> uninstall PASS (`tools/environments/runshore-linux-host-test.sh`); Windows WSL wiped and reinstalled with the client steps, validate PASS; Windows prepare check PASS; Linux VM validate PASS

Commits:

- Checkpoint: work since v2.5.17 before adding LEARN (4a9dc36)
- Release scripts: version from the latest tag, changelog in docs/CHANGELOG.md (d4cb8aa)
- Learn tab, UI polish and RunShore branding (8807a66)
- manage-stack: set RUNSHORE_KNOWLEDGE_DIR only when knowledge_bundle/ exists (e89ac73)
- Ask AI knowledge sources tracked in git: move them out of patch_scripts/ (37f8f85)
- .gitignore: always ignore tools/secure.sh (private backup tool) (e22c733)
- Legal readiness: explicit Splunk terms acceptance, LICENSE, third-party notices (3933511)
- Public cleanup: SAP jConnect out of git, unused files with passwords removed, personal details removed (dd781cb)
- Cloud Audit: Resource Inventory and Cleanup Validation (d656fbd)
- Cloud Audit: add the provider Resource Inventory scripts (f06b9f1)
- New Relic: add the Kubernetes VALIDATE scripts for MongoDB, MySQL and Sybase (a3f9899)
- gitignore: repo check fixes (b2b1fe6)
- Sybase: sa password from one place, never on the host command line (3bce492)
- Docs: reference guides and weekly change history (fe741ff)
- gitignore: ignore personal root files and dated archive copies (433a857)
- LEARN: Operating systems lessons with Ask AI as tutor (eed2fe6)
- Containers tab: align STATUS, NAMESPACE and POD with the header (ffc9631)
- Activity feed: keep scrolling after a visit to LEARN (d07e226)
- Mac working tree at sync 20261118_062913 (uncommitted on Mac on top of d07e226): 33 changed, 0 deleted, 57 untracked (105028a)
- Linux installer: k3s (containerd) replaces Docker + minikube; Docker+minikube opt-in (--only docker) (540fefe)
- Records: stage 1 sync + VM build (20261118_062913) (2d6cdfb)
- Linux installer: k3s (containerd) with the standard upstream kubectl (no k3s links); Docker+minikube opt-in (73656cf)
- Source of truth: track tools/, knowledge/ and docs/reference/knowledge/ (secure.sh, archives, backups, runtime and logs stay ignored) (2f0707f)
- Fresh install starts on the Kubernetes scope (default scope docker -> kubernetes) (8aba8ce)
- Setup: hide the Docker scope (code kept); Kubernetes is the first tile; Docker prereq shown on macOS only (89e77a7)
- Local Kubernetes on Linux/WSL 2 = k3s (containerd), minikube on macOS: scopes.json kube_context_linux, resolve_scope/preflight/proxy/scope manager follow it; platform/local/k3s actions; DEPLOY etc. pick k3s on Linux (2639c5e)
- PostgreSQL on k3s: platform/lib/local_cluster.sh (images into minikube or k3s containerd) + test; postgres MinIO deploy uses it (dffc33c)
- Idempotent clean start on k3s: teardowns/stops with nothing to do now pass (8a20408)
- UI: show DEPLOYING/REGISTERING/... while the job a panel started is running (433c2fc)
- UI: HOST chip shows which machine/repo answers (MAC, LINUX VM, WINDOWS WSL2) + branch (5878f4a)
- docs/linux-local: Linux (k3s) documentation set for Ask AI + Linux rows in troubleshooting.md (8081855)
- Scope switch can no longer freeze the UI: 20 s limit on cloud CLIs, lock-free scope reads (c96202d)
- .gitignore: stop tracking local New Relic dashboard exports and Claude outputs (c671c37)
- macOS: carry over the Mac edits made after linux-k3s took its copy (c4770bb)
- Stop tracking client-app credential files; repo-sync secrets guard (5067d86)

## v2.5.17 -- 2026-10-27

- GCP backup setup waits for a newly created service account before binding bucket roles (PostgreSQL, MySQL, MongoDB) (ecc7477)

## v2.5.16 -- 2026-10-27

- PostgreSQL on GCP: backup key reused only while GCP still has it; secret always written from the current key (4d270f7)

## v2.5.15 -- 2026-10-27

- New Relic REGISTER (MongoDB): scrape check works on every cluster (k8s_run_once: wait, read log, say why) (d9ef726)

## v2.5.14 -- 2026-10-27

- Confirm window never reopened by a late plan after an action has started; Confirm while running closes it and says why (c83ac54)

## v2.5.13 -- 2026-10-27

- Scripts executable again (run permission lost in v2.5.9 / v2.5.12 -- failover tests failed with Permission denied) (7ccac68)

## v2.5.12 -- 2026-10-27

- PostgreSQL: own WAL archive name per deployment (PITR reads it); rendered manifests out of git; failover tests record evidence and FAIL reason (17068b4)

## v2.5.11 -- 2026-10-27

- Test value no longer shaped like an Anthropic key (push safety check) (522114e)

## v2.5.10 -- 2026-10-27

- ADMIN checks every value before saving: trims, refuses spaces/quotes/shell characters with the reason; Anthropic key format (0605e50)

## v2.5.9 -- 2026-10-27

- Test results reach PMM on every scope: the sender reads PMM's answer apart from kubectl's notes (e3adf55)

## v2.5.8 -- 2026-10-27

- Assessment dashboards: Scope picker (All, Docker, Kubernetes, AWS, Azure, GCP) in Splunk, PMM and New Relic (95e8174)

## v2.5.7 -- 2026-10-27

- The screen stays busy until the action really ends: one action at a time, and a repeated command joins the running one (6259e2c)

## v2.5.6 -- 2026-10-27

- Azure deploys PostgreSQL with the full deploy.sh like AWS and GCP (creates backup storage; fixes WAL archiving to a deleted storage account) (04769e9)

## v2.5.5 -- 2026-10-27

- MongoDB: members must be on separate nodes when the cluster has enough nodes (clouds); single-node minikube unchanged (3898dc6)

## v2.5.4 -- 2026-10-27

- Docs: week log 26 Oct (v2.4.10 -> v2.4.23) for ASK AI, with NRQL/SPL/PromQL query library matching the fields the platform sends (b549c1d)

## v2.5.3 -- 2026-10-27

- Azure and GCP orchestrators export SCOPE like AWS: DESTROY no longer stops the workload for local minikube and aborts (d2512ae)

## v2.5.2 -- 2026-10-27

- REGISTER refuses up front when the database is not deployed (every database, tool, scope); scripts report 'Found: 0' instead of a silent exit (963925a)

## v2.5.1 -- 2026-10-27

- CONNECTION INFO: PMM and Splunk on the clouds show their load balancer address instead of the local 127.0.0.1 port-forward (026e942)

## v2.5.0 -- 2026-10-27

- Test results in Splunk, PMM and New Relic: results ledger with test IDs and versions (all databases, every scope), sent after every action; Assessment dashboards in all three tools (56a609e)

## v2.4.23 -- 2026-10-26

- PostgreSQL PITR removes its clone (STEP 9) once scorecard + evidence are saved, every scope; KEEP_PITR_CLONE=1 keeps it; destroy_pitr_clone.sh no longer fails 'LOG_ROOT: unbound variable' (19d00e3)

## v2.4.22 -- 2026-10-26

- New Relic DEPLOY installs 'Database platform - full overview' (4 pages, 33 panels: PostgreSQL, MySQL, Kubernetes); PostgreSQL panels group by entityName (981367d)

## v2.4.21 -- 2026-10-26

- PostgreSQL registration (PMM, Splunk, New Relic) ignores the PITR clone platform-postgres-pitr instead of failing 'Expected exactly one CNPG cluster; found 2' (290eac4)

## v2.4.20 -- 2026-10-26

- Local Kubernetes actions check Docker + Kubernetes answer first (plain 'click KUBERNETES DEPLOY' message instead of 'namespace not found'); all tools, all databases (82dbe87)

## v2.4.19 -- 2026-10-26

- New Relic (local Kubernetes): kubelet agent privileged like the clouds -- agent 1.80.x crash-loops as non-root (DaemonSet never ready) (e598cfa)

## v2.4.18 -- 2026-10-25

- Clean start removes older assessment backups (keeps the newest per database; MySQL/MongoDB files removed via percona.com/delete-backup) and finished test restore records (572212d)

## v2.4.17 -- 2026-10-25

- PMM DESTROY stops its web link (script path set before use); web-link wrapper stops by itself when its namespace/service is gone (Splunk + PMM) (ca64d14)

## v2.4.16 -- 2026-10-25

- PMM token check reads ADMIN after a new token was made (the environment held the old copy) -- Kubernetes + Docker VALIDATE (7355482)

## v2.4.15 -- 2026-10-25

- DESTROY of a monitoring tool UNREGISTERs every still-registered database first (same check as Registration status), then destroys; all tools, all scopes (01d533f)

## v2.4.14 -- 2026-10-25

- Workload time limit: every workload (all databases, Docker + Kubernetes) stops by itself after WORKLOAD_MAX_MINUTES (ADMIN, default 60); STATUS shows when, FINISHED after (50e6cd3)

## v2.4.13 -- 2026-10-25

- MySQL: release restore/backup jobs whose restore or backup is gone (operator hold lifted); cancel_restore lifts it first; clean start runs the job clean-up (c0fbf10)

## v2.4.12 -- 2026-10-25

- MySQL assessment clean-up: never wait on a job the operator holds (backup jobs keep a finalizer); deletes use --wait=false (db878b5)

## v2.4.11 -- 2026-10-25

- Clean start for every test (all databases, both scopes); MySQL PITR trims change logs older than its own backup and waits while the replay makes progress (was ~4 h for 501 files) (d08ca4d)

## v2.4.10 -- 2026-10-25

- Docs: week log 19-25 Oct (v2.2.22 -> v2.4.9) for ASK AI -- one section per change: symptom, cause, fix, files, version (b2066f2)

## v2.4.9 -- 2026-10-25

- PMM UNREGISTER/VALIDATE (Kubernetes) use PMM's inventory like Registration status: unregister really removes the service (MySQL, MongoDB, PostgreSQL); VALIDATE scripts added (d5dad98)

## v2.4.8 -- 2026-10-25

- MongoDB in PMM Query Analytics: DEPLOY finds kind perconaservermongodb (and exact CNPG kind); profiler on 1 in 100 ops (Kubernetes + Docker) (6821648)

## v2.4.7 -- 2026-10-25

- PMM token made automatically by PMM DEPLOY/VALIDATE (no PMM web page needed); DEPLOY takes over a PMM tunnel opened by tools/pmm_start.sh instead of refusing port 18443 (5bb8868)

## v2.4.6 -- 2026-10-25

- Docker parity: workload RUNNING/DEGRADED/STALLED from the workload logs (all databases); Splunk feed + dashboards on Docker; Sybase rates per batch (both scopes) (6c7c547)
- release.sh: RELEASE_YES=1 when the caller already asked (one question per run) (e93cac9)

## v2.4.5 -- 2026-10-25

- Sybase: master device on its own PVC (sybase-master, seeded once from the image); devices and assessmentdb survive a container restart (6b6394c)

## v2.4.4 -- 2026-10-25

- Workload status for every database: DEGRADED when it barely works or mostly fails (one shared rule); a repeated START reports the real state (64104c4)

## v2.4.3 -- 2026-10-24

- Splunk and PMM web links: restart the tunnel when it hangs (page check every 20 s), not only when it exits (c0ed70b)

## v2.4.2 -- 2026-10-24

- Local Kubernetes: minikube sized from Docker Desktop (all CPUs, memory minus 3 GiB), not a fixed 4 CPUs / 6.5 GB that starved etcd and MySQL (67016e2)
- Dashboards update by themselves: Splunk shared searches and PMM workload dashboards refresh every 30 s (168cdcf)

## v2.4.1 -- 2026-10-24

- App start: UI web server, proxy and backend never read the terminal (Vite exited with read EIO -> 'Failed to fetch') (c455a92)

## v2.4.0 -- 2026-10-24

- New Relic workload dashboards (same layout as Splunk/PMM, all databases, every scope); ADMIN New Relic User API Key; CONNECTION INFO links; dashboard link records in runtime/state (gitignored) (f7d1c2c)

## v2.3.0 -- 2026-10-24

- Cloud kubectl context found by cluster name, not a fixed account-specific value (AWS, Azure, GCP) (3a65a7d)
- Cloud Terraform state + kubectl connection: any machine can DEPLOY/VALIDATE/DESTROY (AWS, Azure, GCP) (aa42bb4)
- Cloud database actions run like Kubernetes scope (RECOVER no longer "Unknown cloud database action") (022f1ce)
- Helm 4: redeploys retry a field-ownership conflict once with --force-conflicts (all charts) (a579616)
- Cloud New Relic: kubelet agent privileged like every other New Relic deploy (fixes CrashLoopBackOff) (a9b965c)
- PostgreSQL PITR: clone recovery for AWS and Azure (was NOT IMPLEMENTED) (7f7fb5d)
- HA failover + replication on AWS, Azure, GCP (were Kubernetes-scope only) (9d1bd84)
- UI: remove the non-functional HA START/STOP row (3a0c868)
- REPLICATION is a test: one TEST button (all databases); MySQL test removes its replica (bf556d0)
- Cloud state: terraform init retries a new state store and shows Terraform's own error (0d1c0b1)
- Cloud state step: clear stale ARM_* / GOOGLE_* logins before Terraform (fixes Azure AADSTS90002) (665ad72)
- Azure DEPLOY: mysql, mongodb, pmm, newrelic, splunk, full targets (like AWS / GCP) (f9788c8)
- MySQL on Azure: add the missing backup storage setup (setup_azure_backup.sh) (5d63506)
- Clouds: 3 worker nodes everywhere (MySQL PXC member Pending on 2 nodes) (8184207)
- Azure DESTROY: delete the resource group with its backup storage accounts (like AWS) (c09df06)
- MySQL FAILOVER prepares its own assessment state (was: "Run prepare_assessment.sh first") (c338d51)
- Clouds: 16 GB worker nodes (2 vCPU) everywhere -- members restarted on 4 GB nodes (d2483e5)
- MongoDB backups on Google Cloud Storage (GCP) and Azure Blob (Azure), not in-cluster MinIO (d2f2eec)
- GCP DESTROY recovers a stuck GKE cluster (INTERNAL: Failed to delete cluster) (6047781)
- Clouds: 4 vCPU / 16 GB nodes everywhere + CPU quota check before DEPLOY builds (cc91666)
- Cloud scope always selectable; DESTROY recovers stuck clusters on AWS/Azure/GCP (f0aef1a)
- DEPLOY logs: drop misleading PostgreSQL storage line and unused MySQL MinIO manifest (bd4a95f)
- MySQL assessment/FAILOVER accepts Azure Blob and AWS S3 backup storage (d8928cc)
- MySQL FAILOVER works after a PITR test: orders before = orders after (b3376cb)
- MySQL FAILOVER idempotent: prepares its own orders, then before = after (d70ea65)
- MySQL replication test replica writable on cloud disks (fsGroup 1001) (e04db32)
- MySQL replication test: clean start every run + replica writable on cloud disks (c171812)
- Env files keep the caller's SCRIPT_DIR (mysql.env, pmm.env) (348499f)
- REPLICATION SCORECARD for MySQL, PostgreSQL, MongoDB (display only) (8490949)
- PMM from the app: Open PMM starts the local tunnel when needed (3c87a2a)
- PMM web access: Start access + how to log in, no tab opened (8a4e8cf)
- Workload images for the clouds from GitHub Container Registry (84d9330)
- Region in setup + ADMIN for every cloud; GCP stops early on no capacity (227f8db)
- Troubleshooting: Docker out of disk space on local DEPLOY (86f7b2b)
- Destroy: delete database objects before their namespaces (no finalizer hang) (222ba7e)
- Sybase on AWS/Azure/GCP: available on request (greyed out, one message everywhere) (7915fde)
- Release bundle: replace your email with your_email in every packaged file (c4186b6)
- Setup installs every missing tool on macOS; client setup guide (Linux in testing) (54b0628)
- macOS installer: vendor downloads + mongosh via npm (no Homebrew source builds on Intel) (ae4e14a)
- Sybase workload START creates assessmentdb when missing (idempotent) (85cba34)
- MongoDB -> New Relic: scrape by label, validate the real scrape, UNREGISTER removes exporter (ca85dfe)
- MongoDB + New Relic (Kubernetes): Registration status in the app (ac0af9e)
- MongoDB exporter: serverStatus + dbstats collectors on every scope; REGISTER requires them (6945e99)
- MySQL workload: runs until STOP, reports every 10 s; RUNNING only when transactions happen (e8ba755)
- New Relic registration: MySQL remote-monitoring entity; MongoDB metrics check reads a file (no SIGPIPE) (c91b41c)
- New Relic licence check: only a real HTTP 403 counts (no timestamp false positives) (6bc8bfd)
- MongoDB exporter: port probes, port-forward check, New Relic keeps only dashboard metrics (ac42f5b)
- Disk-space check in VALIDATE and RECOVER for every database; MySQL START waits for a restarting node (335f329)
- CONNECTION INFO: password for every database and scope, visible errors, New Relic details (c58a467)
- Ignore patch_scripts/ (personal downloads, never committed) (491b249)
- Guardrail: refuse observability DESTROY while databases are still registered (all tools, all scopes); MySQL New Relic UNREGISTER works after New Relic is gone (db98216)
- Docker disk: containers removed with their volumes, Linux machine --remove-all, free_disk_space.sh, DISK SPACE button (f8b19d9)
- Workload status: RUNNING only when PostgreSQL/MongoDB/Sybase workloads really do work (STALLED otherwise); Sybase NRQL hint uses SYBASE (b064262)
- ACTIVITY run timer: live clock and total duration for every action (8e525de)
- MySQL: crVersion always equals the PXC operator version so full-cluster crashes recover automatically; VALIDATE checks it (e7561cd)
- MySQL RECOVER: read both PXC crash-report formats (1.19 and 1.20+); UUID from grastate.dat (4b22e00)
- Registration status: no database, no registration (leftover records never block DESTROY); Splunk UNREGISTER PostgreSQL clears its record (3b1da67)
- Splunk: send every database workload's progress (ops/sec, latency, errors) as sourcetype dbplat:workload (fd52e2b)
- Reset Stack stops everything in flight first (assessments, restores, tests, workloads; all databases); MySQL cancel_restore.sh (64478a3)
- MySQL workload: crash-looping sysbench is STALLED, START refuses when HAProxy has no ready pods (d4e96fb)
- Splunk feed: database internals (InnoDB, pg_stat_database, serverStatus, ASE) and CPU/memory per container, every 30 s, all databases (b3f8a86)
- Splunk dashboard 'Database platform - live overview' (all databases), installed by Splunk DEPLOY (f0e52cd)
- Splunk: one workload dashboard per database (same layout, one source); overview uses base searches (4 searches per refresh, not 20) (75475ee)
- Splunk and PMM web access: restart the kubectl port-forward whenever it drops (survives Kubernetes restarts) (d8ad65d)
- CONNECTION INFO: Dashboard links per deployed database for every monitoring tool; PMM workload dashboards with the Splunk layout (one source) (d9e7ee2)

## v2.2.22 -- 2026-10-19

- platform.env keeps the cloud provider the caller set (cloud DEPLOY: Unknown CLOUD_PROVIDER: local) (8bdfb6f)

## v2.2.21 -- 2026-10-19

- PostgreSQL backup credentials in their own file (like MySQL/MongoDB); login check tests deploy rights (d11aed1)

## v2.2.20 -- 2026-10-17

- Setup finishes without the PMM token (made after PMM DEPLOY); R/A/Q either case; DEPLOY connects the cloud CLI from ADMIN (752ebdc)

## v2.2.19 -- 2026-10-17

- package_release.sh: allow the vendored sysbench source (MySQL Kubernetes workload image) (c7ef3ff)
- Setup and VALIDATE connect the cloud CLI and check it is ready to deploy (AWS, Azure, GCP) (ed09a7a)

## v2.2.18 -- 2026-10-17

- Linux test machine: forward Splunk's real ports 18000/18088 (2754a35)
- Sybase -> Splunk (Docker): follow the ASE errorlog; prove delivery end to end (2b2d675)
- Sybase -> Splunk (Docker): follow the ASE errorlog; prove delivery end to end (86b3008)
- Splunk REGISTER (Docker): one shared end-to-end delivery check for all databases (395c01d)
- New Relic (Docker): build the assessment image when missing; dbplat image name; clear licence message (b3ac723)
- New Relic: one shared licence key lookup for DEPLOY and every REGISTER (506febd)
- PostgreSQL -> Splunk (Kubernetes): pgaudit ddl,role; forwarder resumes; check by time; token not printed (7488c18)
- PostgreSQL PITR (Kubernetes): wait up to 15 min for the base backup, with progress (2ac7d82)
- PostgreSQL PITR (Kubernetes): route provider local/minikube/kind/vm to the local MinIO clone (009e4ac)
- local.env optional everywhere; New Relic DEPLOY (Kubernetes) uses the shared licence lookup (556a749)
- local.env optional everywhere; New Relic DEPLOY (Kubernetes) uses the shared licence lookup (f38aa7a)
- New Relic PostgreSQL (Kubernetes): generate the monitoring secret when no manifest ships (21e7419)
- PMM (Kubernetes): ClusterIP on local clusters, LoadBalancer on clouds (helm --wait no longer times out) (9e693a0)
- Linux test machine: publish PMM web (Mac localhost:18443) (c2131ae)
- PostgreSQL DESTROY (Kubernetes) waits until pods and namespace are gone; 15s clean shutdown (69d13f2)
- New Relic MongoDB (Kubernetes): exporter address leaves monitor user to the pod (unbound variable) (bb32bf2)
- New Relic MongoDB (Kubernetes): run exporter without a shell; check mongodb_up via the API (4dfc5b3)
- New Relic MongoDB (Kubernetes): use the current Ready exporter pod; wait for mongodb_up (b5c3206)
- MongoDB PITR (Kubernetes): wait until archived oplog covers the target instead of a fixed 90s (b85a196)
- Sybase -> Splunk (Kubernetes): workload activity feed (sybase:ase:activity); one errorlog sourcetype on both scopes (ecaec64)
- Ship every shell script executable (Permission denied / exit 126) (d44572c)
- Sybase activity collector: own interfaces entry for the pod (image points at build host); log login errors while waiting (501e523)
- Sybase workload (Kubernetes): load Sybase env, use pod login, prove rows are inserted (5437edc)
- Kubernetes DEPLOY: start clean when minikube is half-created or a leftover volume exists (K8S_APISERVER_MISSING) (432985e)
- scripts/release/run_docker_frontend.sh: bring the Linux test machine and its UI back without re-staging (38c8c0b)
- MySQL DEPLOY (Kubernetes) no longer needs a PMM token; deploys without the PMM sidecar until PMM is added (4955809)
- Built-in envsubst stand-in: DEPLOY no longer needs gettext installed (all scripts that render templates) (7e1a363)
- Release carries the sysbench source the MySQL Kubernetes workload image is built from (35c8124)
- PMM REGISTER/UNREGISTER (Kubernetes) pass the current admin password on every add/remove (ea0ca27)
- Anthropic key is an ADMIN/setup setting: ASK AI reads it without a restart; messages point to ADMIN; key never shipped (689aa5d)
- CONTAINERS feed: REFRESH button, last-updated time (amber when stale), one poll at a time (19ea333)
- New Relic: licence key tested with New Relic before DEPLOY/REGISTER; Kubernetes DEPLOY keeps the cluster key in step with ADMIN (8b767e9)
- Splunk DESTROY (Kubernetes) stops the platform's own web port-forward/relay even without a PID file (926171f)
- PMM DEPLOY creates a Database Assessment Overview dashboard (CPU, transactions/sec, errors/sec) (2814808)
- Sybase DEPLOY (Kubernetes) no longer requires Splunk; REGISTER refreshes only the log collector's token (8d85c0f)
- New Relic REGISTER (Sybase, Kubernetes) uses the shared key lookup like every other New Relic REGISTER (41c41b9)
- REGISTER/UNREGISTER/VALIDATE run in the background like DEPLOY (live output, no 5-minute timeout, ADMIN credentials reach the script) (eea617a)
- Kubernetes VALIDATE for registrations reaches the backend (the UI proxy answered NOT IMPLEMENTED itself) (13ce6ec)
- PMM DEPLOY (Kubernetes) makes the server accept the pmm-secret admin password (pmm-client crash loop) (b8acac9)
- Tidy steps added by fix scripts: remove the blank line inserted after every line (no other change) (ef19d38)
- Scope switch: AWS reads its region from ADMIN and is selectable with nothing configured (like Azure/GCP) (0f4c60e)

## v2.2.17 -- 2026-10-13

- Pin Splunk to tested 10.4.3 (10.6 crashes reading container memory limit) (d5db6fd)
- Linux test machine: --init and pass memory to containers (Splunk crashed reading its memory size) (0cb63e0)

## v2.2.16 -- 2026-10-13

- sybase build: only mention the build container when it exists (c0d431b)
- ui: keep the activity log on long actions; note after 10 min, keep watching up to 2 h (ce7f685)
- docs: troubleshooting knowledge base (used by ASK AI) (a977dc2)
- sybase destroy: also cancel a running image build (docker + kubernetes) (e48c3c8)
- sybase build: SAP installer's non-zero exit no longer stops the build; accept OCS-16_x (631cacb)
- sybase: container and image run with LANG=C (SAP isql does not know C.UTF-8) (7a9c9df)
- ship platform/config/platform.env.example (Splunk password generated) and shared/env/cloudwatch.env (a66fba3)

## v2.2.15 -- 2026-10-12

- java in installer and setup check; mongodb workload: no written-in or printed passwords (aecb03c)
- sybase: client path -- installer folder in setup/ADMIN, docker deploy builds the image, clear guidance (67370a8)

## v2.2.14 -- 2026-10-12

- linux_stage_docker.sh: start Docker Desktop again after stopping your platform (19a11b7)
- release tests: start Docker automatically (scripts/lib/ensure_docker.sh) (598cea3)
- linux stage: stop only on 'stop'; setup.sh finds tools outside PATH (Go) (5cf5054)
- linux stage: stop only on 'stop'; setup.sh finds tools outside PATH (Go) (f620f07)
- pmm docker registration: start PMM client if not running, then validate (mysql, postgres, mongodb) (6db7896)
- pmm docker registration: start PMM client if not running, then validate (mysql, postgres, mongodb); stop printing credentials (3478233)
- minio: public Chainguard images instead of hand-built local ones (47a2ca7)
- minio: platform-owned random password (never in git); ship db-platform/*/backup sources; pull public images (fcf374b)

## v2.2.13 -- 2026-10-12

- Ship the settings files the scripts need (hidden by *.env); passwords as .example (b0e5a4b)

## v2.2.12 -- 2026-10-12

- Charter v2.1: Simple, Consistent, Idempotent as the first engineering principles (424fa75)

## v2.2.11 -- 2026-10-12

- Linux stage: map tool/database ports that are busy on the Mac to 10000+port (d02846e)

## v2.2.10 -- 2026-10-12

- Docker scope on Linux; portable in-place sed; Linux Docker-scope stage (7f69ee0)

## v2.2.9 -- 2026-10-12

- Linux support: prerequisites installer, OS detection in setup, brand-new machine test (5d029ae)

## v2.2.8 -- 2026-10-11

- Setup starts the platform itself and gathers every chosen tool's licence/token (60a0046)

## v2.2.7 -- 2026-10-11

- Sybase image: build from a client's own SAP ASE download (bb73200)

## v2.2.6 -- 2026-10-11

- Sybase image guide for clients; keep SAP media out of git and packages (124f9af)

## v2.2.5 -- 2026-10-11

- Every database is deployed with a monitoring tool; MySQL always with PMM (f5ce107)

## v2.2.4 -- 2026-10-11

- Clean Linux install: declare proxy packages; tarball without macOS attributes; Docker install test (706d9be)

## v2.2.3 -- 2026-10-10

- Release tooling: one folder per release (~/platform-releases/vX.Y.Z/); add test_release.sh (35dce06)
- Fresh install works without help: npm packages on first run, prerequisites check, install test (966c200)

## v2.2.2 -- 2026-10-10

- Remove broken Ansible inventory symlink (target never committed; unused) (4d4159b)

## v2.2.1 -- 2026-10-10

- Release tooling in scripts/release/: release.sh (version, changelog, tag) and package_release.sh (tarball of a release tag) (5efc6c5)
- package_release: template files (*.example) pass the forbidden-path check; their content is still scanned (781888a)
- package_release: Azure key rule only matches labelled keys (npm sha512 checksums are not keys) (2ea20b9)
- Stop tracking ai/doc (personal notes; kept locally, ignored) (d6d9e6c)

## v2.2.0 -- 2026-10-10

- V1.0.0: Database Assessment Platform -- first release (0fb7e3b)
- Tidy repository for publication (a8a4607)
- AI assistant: current time, web search and page reading, platform facts (7989435)
- AI assistant: saved chats and follow-up questions (a45ad3b)
- AI assistant: saved chats and follow-up questions (15d45d9)
- Ask AI: CLEAR and SAVED CHATS next to SEND (d07daec)
- GCP destroy: remove everything that still bills, then prove it (1d60cb2)
- Destroy safety: never release a local cluster; GCP clean-up fixes (2b14c1a)
- Destroy: AWS and Azure remove everything that bills, then prove it (e87e17a)
- Setup screen: correct drift check, clearer selection, full screen, key tests (88fd271)
- Credentials: setup wizard + ADMIN share one store, and scripts now get it (b9eeabe)
- Setup wizard: works with the arrow keys and Enter only (7e8add1)
- Fix GCP/Azure orchestrator validate.sh repo-root path (54c6248)
- VALIDATE: say '<cloud> not deployed' instead of erroring (AWS, Azure, GCP) (b419f5a)
- VALIDATE: '<cloud> not deployed' on AWS/Azure/GCP; drop stale 'Status: running' log header (a581bc2)
- VALIDATE: 'not deployed' for Kubernetes (minikube) and Docker, like the clouds (e5500d5)
- Deploy: show 'Deploying as' and stop on project/account mismatch (AWS, Azure, GCP) (d752f04)
- VALIDATE guard: survive strict mode (minikube exit 85, az/aws lookups) (e1b184e)
- Tidy top level: setup wizard into setup/, remove stray backup, log and shortcut (18dd97c)
- Destroy: GCP state reconcile removes stale node pool; infrastructure plan matches real destroy (efba5d1)
- Deploy identity check: stop AWS deploy when the region setting is not one valid region (ee43736)
- Ask AI: read-only search_runbooks tool over docs/; add 2026-10-09 troubleshooting write-ups (97e5258)
- setup.sh: build the whole setup package from its own folder, verify/test/vet before launch (0204525)
- Deploy identity check: GCP project/region and Azure subscription/location must be single valid values (as AWS region) (ffb31b7)
- ADMIN panel: client-friendly help texts, no save-password prompt, Splunk licence file status (27ba894)
- Kubernetes scope: always reconcile kubectl; allow selecting with no local cluster (cloud rule); remove VM leftovers (ac2000c)
- Release tidy: remove VM/Lima leftovers; ADMIN value checks for all clouds; Docker Splunk licence status (218d6b1)
- Remove dead Lima (VM scope) code from workload scripts (7a406c4)
- RECOVER for every database: PostgreSQL, MongoDB and Sybase join MySQL (27597ef)
- RECOVER: [SKIP] when Kubernetes is down or the database is not deployed (all 4 databases, like VALIDATE) (6d8efc1)
- VALIDATE proves monitoring credentials are accepted (New Relic, PMM, Splunk) (3f0f407)
- New Relic validate: load key check from SCRIPT_DIR; tell wrong key from wrong region; repair prepare_aws.sh REPO_ROOT if needed (6e16574)
- Cloud prepare scripts (AWS, Azure, GCP): repair damaged REPO_ROOT line (48c83dc)
- New Relic deploy: send the log forwarder's metrics to the licence key's region (EU) (1ad5ab6)
- Setup: show the platform's saved scope (runtime/state/scope.json) and wrap long help lines (96c4cb7)
- Setup: undo saved-scope reading and help wrapping (96c4cb7) -- every environment selectable again (cc2168b)
- Setup: remove 'Persisted scope' (it only showed PLATFORM_SCOPE, not the platform's scope) and its mismatch check (3d76286)
