# RunShore handover prompt (4 Nov 2026)

You are continuing work on **RunShore** ("AI Assisted Database Assessment Platform") with me. Read this whole prompt before doing anything. It describes what was built on 3 Nov 2026, why each decision was made, what is outstanding, and how WordPress was installed and configured. Follow the working method at the end exactly.

---

## 1. The platform (context)

- **Repo:** `~/platforrm-db-ob-release_v1` on my Mac (macOS, bash 3.2: no `declare -A`, use `stat -f`, `date -j`).
- **Gateway:** Node/Express `ui/frontend/src/server/proxy.js`, port 9999. Restart it after changes. Its HTML pages in `ui/frontend/public/` are served fresh, so no restart is needed for those.
- **Backend:** Go/Gin, prebuilt binary `ui/backend/database-assessment-platform`, port 8080. Rebuild with `scripts/dev/rebuild.sh backend` (gofmt, vet, all tests, build, asks before replacing the binary), then restart the backend.
- **UI:** Vite, port 5173. `scripts/runtime/manage-stack.sh` starts everything.
- **Databases:** PostgreSQL (CNPG), MySQL (Percona XtraDB Cluster, service `pxc-db-haproxy`, namespace `mysql`), MongoDB (Percona replica set `rs0`, namespace `mongodb`, secret `mongodb-psmdb-db-secrets`), Sybase ASE.
- **Scopes:** Kubernetes (Minikube, context `minikube`), AWS, Azure, GCP. Docker scope hidden.
- **Ask AI:** read-only AI assistant in the backend. Tools: live state (connection, observability, assessment, workload, replication, resources), `list_evidence`, `read_evidence`, `search_runbooks`. No shell, SQL or kubectl for the AI.
- **Evidence registry:** `shared/config/evidence_sources.json`. `runtime/evidence` is registered. Original timestamps are the only chronology.

---

## 2. What was built on 3 Nov 2026, and why

### 2.1 Workload Insights and Assessment Report

This follows the brief: inspect, then design, implement, validate. It works for all four databases. Raw evidence, calculated figures and AI interpretation are kept in separate files. No metric may be invented. The PDF is made from the browser.

**Decisions (the assistant's recommendations, which I accepted):**
- Every database workload has a default run time. Already in place: `WORKLOAD_MAX_MINUTES`, default 60.
- A RunShore-owned sampler collects the figures, instead of depending on Splunk or PMM.
- The PDF comes from print styling and the browser's "Save as PDF".

| Change | What | Files | Tests |
|---|---|---|---|
| 2, 2b, 2c | Workload-line parser fields. MySQL: threads, qps, reads/writes/other/s, reconnects/s. PostgreSQL: latency_stddev_ms. MongoDB YCSB: `<op>_avg_ms`, with `latency_ms` = READ average. Sybase: elapsed_s, operations. | `observability/splunk/lib/workload_to_splunk.py` | fixture |
| 3 | Sampler: starts when the workload timer arms; stops on disarm or fire; restarted by check if it dies. Writes `runtime/evidence/workload/<scope>/<db>/<run>/run.json` and `samples.jsonl`, kinds workload / dbstats / resources. Reuses the Splunk feed's collectors. | `platform/lib/workload_sampler.py`, hooks in `platform/lib/workload_timer.sh` | `workload_sampler_test.sh` (19) |
| 4 | Report data: `runtime/evidence/reports/<scope>/<db>/<run>/report.json` and `report.md`. Per-database metric maps (MySQL 31, PostgreSQL 17, MongoDB 16, Sybase 10 metrics), each with a `not_collected` list. `available=false` means no data, never zero. Built after INSIGHTS. | `platform/lib/workload_report.py`, `shared/config/report_metrics/*.json`, `insights.sh` | `workload_report_test.sh` (22) |
| 5 | AI assessment: `ai.json` and `ai.md` beside report.json. The model gets the figures only, with no tools. Labels: measured, calculated, trend, possible_explanation, recommendation. Every finding is checked against report.json (cited evidence must exist; quoted numbers within 1%). Failing findings are kept apart as "rejected". | `platform/lib/workload_assessment.py` | `workload_assessment_test.sh` |
| 5b | **Bug fix:** the real API call failed with `CERTIFICATE_VERIFY_FAILED`, because python.org Python on macOS has no certificate list. It now falls back to SSL_CERT_FILE, certifi, or `/etc/ssl/cert.pem`. The page now shows the reason when the AI assessment failed. **Installed 15:31**, live HTTPS check OK. | same + `workload-report.html` | 19 |
| 6 | REPORT window: 12 sections with print CSS. Gateway routes `/workload-report`, `/api/reports/list`, `/data`, `/historical-image`, `POST /build`, `POST /assess`. REPORT button in `DatabaseOperationsPanel.jsx`. Local screenshots are never shown on a cloud scope. | `ui/frontend/public/workload-report.html`, `proxy.js` | `workload_report_page_test.sh` (19) |
| 7 | Ask AI and the current state. **Installed 14:14**: backend rebuilt and restarted; gateway restarted. Details in 2.2. | `proxy.js`, `ai/evidence.go`, `ai/interpretation.go`, docs | `diagnostics_evidence_test.sh` (6), `report_evidence_test.go` |

### 2.2 Why change 7 was needed

Ask AI could not explain MongoDB failing because it never saw the pod logs. DIAGNOSTICS showed them in a window, but they were not saved anywhere Ask AI could read. Change 7 does four things:

- DIAGNOSTICS saves its output, with secrets masked, to `runtime/evidence/diagnostics/<scope>/diagnostics-<db>-<time>.txt`, for every database and scope. Confirmed working: files saved at 14:17, 15:08 and 15:10.
- Ask AI lists evidence 4 folder levels deep (was 3), so it sees workload runs and report files.
- Ask AI rule 7: for state questions, use the live tools and the newest diagnostics file. Give the capture time and its age. If the file is older than 15 minutes or missing, ask the user to press DIAGNOSTICS. For restarts, read the previous container logs.
- Ask AI rule 8: performance answers come from report.json and ai.json, with units and periods.

The first run stopped at its safety check: a Go test needs the full repo, so it failed on the copy. v2 runs a baseline test on the real repo, then the tests on the real files, restoring them on failure. v2 also failed once at 14:11 for timing reasons and passed at 14:14.

**Open:** confirm that Ask AI, in a *new* chat with fresh diagnostics, quotes the real error and the capture time.

### 2.3 Step 7 validation: what the first real run showed

- Script: `~/Downloads/runshore_step7_report_check.sh <db>`. It checks the database is deployed, checks the run finished, counts samples, builds and shows every figure, asks before the AI assessment, and checks the page serves the run.
- The MongoDB run `20261103_141922` worked as a pipeline test: 2,589 samples over 54 minutes, no gap over 5 s, report served, AI assessment partial (23 findings kept, 6 rejected by RunShore's checks).
- **But every operation in it failed** (YCSB `READ-FAILED` / `UPDATE-FAILED` only), because MongoDB was broken (2.4). The report showed **111 ops/s "throughput" made of failed operations**, and "Errors n/a". That breaks the "no invented metrics" rule, so change 8 is needed. Do not use this run as a result.

### 2.4 Incidents and findings

**MongoDB "createUser requires authentication" crash loop:**
- The 11:07 deploy reached state **error** within 90 s, but the deploy script still printed "Status: success".
- MySQL had been destroyed at 11:04, so Minikube was likely busy. The likely cause is that the operator's first admin-user creation was interrupted, and every retry then needed a login. Not proven: the 11:07 operator logs were gone.
- Nothing in the code or versions had changed: operator chart 1.23.2, image 8.0.19-7, deploy script unchanged since 28 Oct. The uncommitted MongoDB edits are AWS-only.
- Fixed by restarting Docker Desktop and redeploying. Failover then PASSED at 15:29 (rs0-2 to rs0-0 in 32 s, data intact).

**Other findings:**
- A failover run 17 s after DEPLOY fails ("initializing", 1 of 3 members). Wait 2–3 minutes; change 8 should make tests wait for "ready".
- Docker Desktop did not crash: its logs show only routine start-up messages. The 11:05 "No such container" on port 3307 was the WordPress port-forward losing MySQL after the destroy.
- Kubernetes system-pod restart counts (8–42) built up over the node's 12 days. They are normal, so I chose not to reset Kubernetes.

### 2.5 Client apps: `~/Downloads/runshore_apps.sh`

```
bash ~/Downloads/runshore_apps.sh start|stop|status [wordpress|idurar|django|all]
bash ~/Downloads/runshore_apps.sh setup idurar
```

- Everything starts detached (its own session), so closing the Terminal can't stop it. State and logs go in `~/.runshore-apps/`.
- `stop` stops only the app's own processes, and never httpd (80, 8000).
- No password is printed. Output goes to the clipboard.
- **WordPress:** see section 3.
- **IDURAR** (in `~/runshore-demos/idurar-extracted/idurar-erp-crm-master`). Design:
  - MongoDB database `idurar` with its own user `idurar` (readWrite on idurar only). The user is created through `kubectl exec -i ... mongosh`, with the admin login read from the secret, JSON-quoted and passed on stdin, never on the command line.
  - A random 32-character password, kept only in `backend/.env` (mode 600; the old `.env` backed up first): `DATABASE="mongodb://idurar:****@127.0.0.1:27018/idurar?authSource=idurar&directConnection=true"`.
  - A keeper port-forwards 127.0.0.1:27018 to the **current primary**, checks every 20 s, and moves after a failover. (I fixed a bug where the old port-forward kept the port.)
  - `npm install` runs in backend and frontend, retrying with `--ignore-scripts` if needed (PDF export may then not work). `npm run setup` runs only if no admin exists.
  - Then backend `node src/server.js` (8888) and frontend `npm run dev` (Vite, 3000). The backend exits if it can't reach MongoDB, so the database link starts first.
  - Login: IDURAR's built-in demo account (admin@admin.com, password in `backend/src/setup/setup.js`). Change it after the first login.
  - Tested: real `npm install` of both parts, backend boot and frontend page, plus the full flow, a re-run, failover and stop with stand-ins. **Not yet run on the Mac.**
- **Django:** no project exists on the Mac (no `manage.py`).

---

## 3. How WordPress was installed and configured

This was done by me, by hand, before 3 Nov. It is documented in `~/Downloads/WORDPRESS-TEST.docx` and `RunShore_WordPress_MySQL_Guide.zip`, and it is the model for every client-app demo.

**1. Database (MySQL Workbench 8.0.47, connected through the port-forward):**

```sql
CREATE DATABASE wordpress_demo CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER 'wordpress_demo'@'%' IDENTIFIED BY '<password>';
GRANT ALL PRIVILEGES ON wordpress_demo.* TO 'wordpress_demo'@'%';
ALTER USER 'wordpress_demo'@'%' IDENTIFIED BY '<password>';   -- replaced the first password
```

- A dedicated database and user, with privileges only on that database.
- utf8mb4 / utf8mb4_unicode_ci is what WordPress needs for full Unicode.
- **Security:** `WORDPRESS-TEST.docx` contains the password in plain text. Redact it there, or change the password.

**2. Connection from the Mac to MySQL in Minikube:**

```bash
kubectl --context minikube port-forward -n mysql svc/pxc-db-haproxy 3307:3306 --address 127.0.0.1
```

Port 3307 is used so it never clashes with a local MySQL on 3306. HAProxy sends writes to the cluster's current writer node.

**3. WordPress 7.1.4** (`~/Downloads/wordpress-7.1.4.zip`, unzipped to a folder) runs on PHP 8.4.8's built-in server, which has `mysqli` and `pdo_mysql`:

```bash
php -S 127.0.0.1:8088 -t <wordpress folder>
```

- Port 8088 avoids my httpd on 80 and 8000.
- The installer wizard at http://127.0.0.1:8088 wrote `wp-config.php` with DB_NAME `wordpress_demo`, DB_USER `wordpress_demo` and **DB_HOST `127.0.0.1:3307`**. It then created the admin user and the dashboard.

**4. Application test:** I published a page called "RunShore MySQL Connectivity Test" in wp-admin. Then I checked `wordpress_demo.wp_posts` in Workbench and found the row. That is a real application write, confirmed independently at the database layer. A New Relic dashboard screenshot was captured, without metric interpretation.

**5. Limits of that evidence:** no performance figures, no failover behaviour, no repeatability (the SQL is not safe to re-run).

**6. Now:**
- `runshore_apps.sh start wordpress` reopens the port-forward under the platform's `keep_forwarding.sh`, so it comes back when MySQL's pods restart (what broke at 11:05). It also starts PHP on 8088.
- It finds the WordPress folder from the running PHP server, or from `WP_DIR=...`.
- It stops with a message if MySQL is not deployed.
- **MySQL is currently not deployed**, so WordPress cannot run until MySQL is deployed again.
- `wp-config.php` has not been located on disk yet: the discovery script (depth 5) did not find it.

---

## 4. Outstanding requirements (in order)

1. **Change 8, for all four databases.** Proposed by the assistant; not built yet. I still need to give the go-ahead.
   - a) Throughput counts only successful operations, and failures become their own figure. Sources: YCSB `*-FAILED` tags, sysbench `err/s`, pgbench `failed`, Sybase errors. A run where every operation failed gets a clear limitation, and the AI is told about it.
   - b) DEPLOY waits for state **ready**, and reports **FAILED** on **error**, instead of "success".
   - c) Failover, replication and the other tests wait for **ready** before starting.
2. **A real validation run:** START a MongoDB workload (60 min) on the healthy cluster, then run `runshore_step7_report_check.sh mongodb`, then open REPORT and Save as PDF. Repeat for MySQL, which needs deploying first.
3. **IDURAR:** run `bash ~/Downloads/runshore_apps.sh setup idurar`, check http://localhost:3000, change the demo password, then publish a test record and confirm it in MongoDB (the same proof as WordPress).
4. **WordPress:** after a MySQL DEPLOY, `runshore_apps.sh start wordpress`. Find and record the WordPress folder. Redact the password in `WORDPRESS-TEST.docx`.
5. **Django:** no project yet. Choose a database (PostgreSQL or MySQL), and use port 8001, not 8000.
6. **Ask AI check:** a new chat after fresh DIAGNOSTICS. It must cite the error and the capture time.
7. **Ask AI evaluation:** offered, not built. An automated harness over `ui/backend/ai/eval/cases.json` (40 cases, never scored): scenario fixtures, a runner against a test backend with `RUNSHORE_EVIDENCE_DIR`, and automatic must_cover / must_avoid checks. This is the proven method for teaching and measuring an agent like Ask AI: fixed test cases, an automatic score, change one thing at a time.
8. **Commit:** none of 3 Nov's work is committed. There are also earlier uncommitted edits in `db-platform/*`, `.gitignore`, and deleted `CHANGELOG.md` / `VERSION`. Review them before committing; never reset.
9. **Still open from 2 Nov:** PITR tests record their own start time; Workloads-window colours; MySQL under-load tests; a warning when deploying more than one database at a time on Minikube.

---

## 5. Working method (mandatory)

- Deliver each change as **one script**, saved straight into `~/Downloads`, with one fenced run command per message (e.g. `bash ~/Downloads/<name>.sh`). Never two commands in one block.
- Scripts show every command they run and copy their output to the clipboard (pbcopy). Prompts say "(Type y and Enter. Do not paste other commands while this waits.)"
- Change scripts check the file fingerprints first, test on a copy, show the full diff, ask, back up to `~/Downloads/runshore_backups/<name>_<time>`, write, test the real files, and restore on failure. They are idempotent: a second run says "already applied".
- Complete replacement files, one change at a time. Never rename or delete files, reset Git or discard changes. Never touch `secure.sh`, never print secrets (names only), never stop my own services (httpd on 80 and 8000).
- Consistency rule: a change applies to all databases and all scopes unless explicitly exempted. Keep local (Minikube) material separate from cloud material.
- Test every script before sending, and say exactly what was and was not tested. Long background jobs should be detached with `python3 subprocess.Popen(start_new_session=True)`; `nohup ... &` inside `| tee` hangs.
- Plain, short answers, with progress updates while working.
