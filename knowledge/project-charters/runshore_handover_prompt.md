# RunShore — Handover Prompt (updated 2 November 2026)

## 1. Project context

I am developing RunShore, a Database Assessment and Observability Platform.

Repository: `~/platforrm-db-ob-release_v1`

Architecture:

- Frontend: React/Vite — `ui/frontend` (http://localhost:5173)
- Node gateway: `ui/frontend/src/server/proxy.js` — port 9999 (changes need a gateway restart)
- Backend: Go/Gin — `ui/backend` — port 8080. **It runs a prebuilt binary** (`ui/backend/database-assessment-platform`): every Go change needs `go build -o` to that binary, then a backend restart (`rebuild_backend.sh` does the build).
- Ask AI: `ui/backend/ai` (read-only)
- Scopes: Kubernetes (Minikube), AWS EKS, Azure AKS, GCP GKE. **Docker is hidden everywhere** (scope bar, scoreboard, TIMINGS); its code paths and evidence are kept.
- Databases: PostgreSQL (CloudNativePG), MySQL (Percona XtraDB Cluster), MongoDB (Percona replica set), Sybase ASE (single instance; no failover/replication tests).
- Observability: PMM, New Relic, Splunk.
- Results ledger: `runtime/results/results.jsonl` (`platform/lib/results_ledger.py`), one OVERALL record per test run.

RunShore is an assessment, learning and decision-support platform, also a portfolio piece: the UI should impress technical recruiters while staying honest (never hide failures; label everything).

## 2. Overall objective (unchanged)

A coherent, discoverable body of operational evidence that Ask AI can use to explain what happened across database and infrastructure boundaries: Kubernetes events, database health, replication and failover, backup and recovery, performance, observability telemetry, assessment results. Current state vs history kept apart; evidence-based answers only.

## 3. Evidence Source Registry and timestamp rule (unchanged)

- Many-to-many registry of authorised evidence trees (`shared/config/evidence_sources.json`); no flat copies, original paths kept; incremental discovery; Ask AI follows references, never registers directories itself.
- **The original source timestamp is the only chronology.** Never substitute discovery/poll/read times; never alter source timestamps.

## 4. Database evidence coverage (unchanged)

PostgreSQL, MySQL, MongoDB as before; Sybase subject to feasibility and must not delay the others.

## 5. Completed work

### Before 2 November (from the previous prompt)

- Kubernetes event watcher repo-root fix (`platform/monitoring/kubernetes/k8s_watch.sh`, `patch_scripts/k8s_watch.sh`); live stream verified on Minikube, including a PostgreSQL failover.
- Kubernetes monitor (`/api/kubernetes/monitor/data`, page `ui/frontend/public/kubernetes-monitor.html`, opened from OPERATIONS CONSOLE).
- Ask AI empty-response fix and read-only evidence tools `list_evidence` / `read_evidence` (`ui/backend/ai/evidence.go`).
- Scoreboard TIMINGS (first version), PITR timing fix in the ledger, Insights (DATABASE → Insights → Report, `platform/lib/workload_insights.py`, saved under `runtime/evidence/insights/<scope>/`), slate theme, console font, Run Diagnostics with built-in search.

### 2 November 2026 (all installed and tested on the Mac unless noted)

- **Resilience under load works.** Workloads reconnect after a failover (PostgreSQL: a reconnect loop through `platform-postgres-rw`; MySQL: sysbench through `pxc-db-haproxy` with `--mysql-ignore-errors=all`; MongoDB: replica-set URI).
- **Failover and Replication keep a running workload.** `scripts/runtime/stop_inflight.sh --keep-workload`, passed by the 6 failover/replication scripts (PostgreSQL, MySQL, MongoDB). PITR, assessment and Reset Stack still stop the workload. The clean start now records tests that start under load in `runtime/results/under_load.jsonl`.
- Real result (PostgreSQL, Kubernetes): failover PASS 1m 18s — pgbench stopped 32 s and reconnected by itself, below normal 1m 27s; replication PASS 13s — dip to 73% for 25 s. Splunk agreed with the workload (0.94–0.97x). New Relic's rate goes negative at a failover (its counter restarts on the new primary) — Insights now says so.
- **Insights:** window keeps a whole run across test outages; stops count as 0 ops/s; "normal" leaves out warm-up, earlier tests and stops (or uses the steady minutes around a test, and says so); charts in ACTIVITY (throughput with tests/stops marked, latency, tools bar chart).
- **TIMINGS v2 with charts** (`ScoreboardTimings.jsx`, `scoreboard_timings.go`): every run counts (Sybase PITR 22/34, not 10/10); refused-in-5-s runs are "did not start"; under-load runs labelled and compared only with each other; default Last 30 days, All time toggle; pass-rate / typical-time / trend charts with click-to-drill-down into the table; one colour per database (PostgreSQL #3987E5, MySQL #D95926, MongoDB #199E70, Sybase #C98500 — validated colour-blind safe on slate).
- **Workloads window** (`ui/frontend/public/workload-monitor.html`, gateway routes `/workload-monitor`, `/api/workloads/monitor/data`, `/api/workloads/monitor/procs`): per database — status, live throughput/latency/errors, 10-minute chart, members and roles, primary, PostgreSQL replication lag and connections, recent tests, Insights findings, workload pods, **processes inside the cluster** (`kubectl exec <pod> -- ps`, `/proc` fallback; pgbench, sessions, WAL sender/receiver), processes on the Mac, last 60 log lines. Steady view: redraws only on change, keeps last good reading per pod ("as of"), pods read every 10 s, max 4 at a time. Opened from **DATABASE → WORKLOADS** or Monitoring → "Workloads →".
- **Top bar:** status strip (chips left; Connection info, Admin, Disk space, Reset stack right), then SCOPE tabs left and PLATFORM actions right; every control 30 px.
- **Docker hidden everywhere** (scoreboard list in `scoreboard.go`, fallback list, Sybase note).
- Other tools delivered: `workload_window.sh` (terminal view), read-only checkers (`check_timings.sh`, `find_docker_everywhere.sh`, etc.).

## 6. Outstanding

1. **Evidence Source Registry** — `~/Downloads/install_runshore_evidence_source_registry_fixed.sh` is still NOT confirmed installed. Inspect it and the current `ui/backend/ai/evidence.go`, `evidence_test.go`, `tools.go` first; check the timestamp rule; do not weaken safety checks.
2. **PITR start time at the source** — each PITR test should write its own start line, so PostgreSQL PITR durations (5m 01s, 10m 17s look wrong) and untimed Sybase runs become real. Needs the four `run_pitr_demo.sh` scripts (not yet seen).
3. **Workloads window colours** — the theme copy could not find the monitor page's background, text colour or font, and took `#D1D7DE` as "muted". Fix from screenshots of both windows.
4. **MySQL and MongoDB under load** — run Workload Start → wait 3 min → Failover → wait 2 min → Insights for each; not yet tested.
5. Optional: platform buttons show lowercase (deploy, validate…) — one-line change to uppercase; MySQL/MongoDB replication lag and current primary in the Workloads window (needs database logins).
6. Then the previous plan: Stage B persistent Kubernetes events, Stage C database evidence integration, Stage D monitoring tools for Ask AI, Stage E operation history.

## 7. Ask AI safety (unchanged)

Read-only; evidence files only; no shell/SQL/kubectl for the AI; no secrets; missing evidence = UNKNOWN / NOT AVAILABLE.

## 8. Working method — mandatory

- macOS (Terminal or iTerm), repo `~/platforrm-db-ob-release_v1`. The assistant's session is **not linked to the Mac**: it writes scripts, the user saves them to `~/Downloads` and runs them.
- One self-contained script per task, run as a fenced command:
  `bash "$(ls -t ~/Downloads/<name>*.sh | head -1)"`
  If a re-sent script may collide with an older download, give it a new name.
- Read-only diagnostic scripts first when the code is not known; never guess code.
- Every change script: shows each command as it runs (`+ …`); copies its output to the clipboard (pbcopy); checks the files are the expected version (fingerprints or exact unique anchors) and stops if not; tries every change on a copy first and shows the **full diff** before asking; asks with `(Type y and Enter. Do not paste other commands while this waits.)`; backs up to `~/Downloads/runshore_backups/<name>_<timestamp>`; makes read-only files writable only for the change and restores their mode; runs gofmt / go vet / go test / JSX syntax check / bash -n; restores the backup on failure; is idempotent (a second run changes nothing).
- Go tests run on a copy of `ui/backend` with the rest of the repo linked beside it (some tests read repo files). The backend binary is rebuilt and replaced only after a second confirmation.
- Test every script before sending (stand-in repo, real browser screenshots for UI), and say exactly what was and was not tested.
- Consistency rule: every change applies to all databases and all scopes unless there is a stated exemption. Principles: consistency, idempotency, simplicity, "less is more".
- Never print secret values (names only). Never touch `secure.sh`. Never stop the user's own services.
- Plain, short answers; progress updates; show the code being changed.
