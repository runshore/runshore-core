# RunShore: BUILD and OBSERVE scopes

Status: **proposed, awaiting approval** (25 Nov 2026)
Related: [customer-database-integration.md](customer-database-integration.md), [cloud-ownership-guard.md](cloud-ownership-guard.md)

**Names on screen (25 Nov 2026):** the two scopes are shown as **RunShore operating mode: Platform Operations** (BUILD) and **Customer Integration** (OBSERVE). The internal ids stay `build` / `observe` (URL `?mode=observe`, API `/api/v1/observe/`), so links and the backend boundary do not change. This note uses BUILD / OBSERVE for the internal names.

Design principle: **one RunShore application, two operational scopes, one architecture, and a strict separation between managing RunShore's own infrastructure and observing customer-owned databases.**

---

## 1. The two scopes

| | BUILD | OBSERVE |
|---|---|---|
| Target | Kubernetes clusters RunShore manages (local k3s/minikube, AWS, Azure, GCP) | Databases the customer owns, on this machine, another machine, a VM or a managed service |
| Owner | RunShore | Customer |
| Data | Known test data | Unknown, so discovered |
| Load | RunShore generates it | Customer's real traffic only |
| Menu | Deploy · Workload · Assess · Monitor · Destroy · ADMIN | Connect · Discover · Activity · Assess · Monitor · ADMIN |
| Writes to databases | Yes | **Never** |

BUILD keeps every existing operation unchanged. Nothing is renamed or removed.

## 2. User interface

- A **BUILD / OBSERVE selector** in the existing header. Switching changes the navigation, dashboard and allowed actions without a page reload.
- The scope is part of the **URL** (`/build/...`, `/observe/...`), so refresh, bookmarks and direct links keep the scope with no extra state handling.
- One ADMIN, whose contents depend on the scope:
  - BUILD ADMIN: cloud accounts, Kubernetes, deployment settings, infrastructure credentials, observability settings.
  - OBSERVE ADMIN: customer database connections, connection tests, registration status, monitoring settings.
  - Cloud credentials appear only under BUILD. Customer credentials appear only under OBSERVE.
- Stale selections cannot cross scopes: a database selected in BUILD is cleared when switching to OBSERVE, and the reverse.
- Clickable preview of OBSERVE ADMIN: https://claude.ai/artifact/8Pw47oxVJ3anCi4ZkGKTGD

### OBSERVE menu
- **Connect:** add a database (customer, name, engine, This machine / Another machine, host, port, monitoring account and its password), Find databases on this host, Test connection, Register / Unregister with PMM.
- **Discover:** inventory from the system catalogues, shown as a tree.
- **Activity:** top and slowest queries from the customer's own traffic.
- **Assess:** the report (section 6).
- **Monitor:** PMM dashboards filtered to that customer.

There is no Deploy, Workload or Destroy in OBSERVE.

## 3. The boundary, and how it is enforced

The boundary is enforced in four layers, so hiding a button is never the only protection.

1. **The database itself (strongest).** The monitoring account must be read-only. Test connection reads its grants and **refuses** registration if it finds INSERT, UPDATE, DELETE, DDL or administrative rights. Read-only is mandatory, not a default.
2. **Backend API.** Every customer database record carries `scope=observe`. OBSERVE endpoints live under `/api/v1/observe/...`. Deploy, workload and destroy endpoints refuse any request naming a customer database, with a clear error.
3. **Orchestration scripts.** The bash deploy, workload and destroy paths refuse a customer target, the same way the cloud ownership guard refuses with exit 3.
4. **Tests.** Each refusal has a test (API and script level), run with the normal test suite.

Exception, not in the first version: a workload against a **copy** the customer provides for testing, with written agreement, behind a separate per-database switch that is off by default.

## 4. "This machine" needs care

The connection test and PMM run **inside k3s**. From inside a pod, `127.0.0.1` is the pod, not the host. RunShore must work out the host's address for the pod on each platform (plain Linux, Lima VM, WSL in NAT mode) and use it. The user picks "This machine" and never types `127.0.0.1`. Stage A worked because it used the VM's own address; this must become automatic.

## 5. How customer data reaches RunShore: three intake modes

Customers never write SQL or send schema files. The tool finds what it needs.

| Mode | When | What the customer does | What RunShore gets |
|---|---|---|---|
| **Connected** (default) | Customer allows a read-only connection | Creates the read-only account, switches on statistics | Discovery, activity (continuous through PMM, or a one-off snapshot) |
| **Offline collector** | No inbound connection allowed (banks, regulated firms) | Runs a RunShore collector script on their side, reviews the output, sends the file | The same catalogue data, statistics and query shapes, **no table data** |
| **Questionnaire** (always) | Every assessment | Answers a short form | Business context no database can give |

Questionnaire: critical applications and transactions, peak hours, service levels, growth expectations, known problems, and the reason for the assessment (performance, migration, cost, health check). An optional list of critical transactions lets the report rank those first.

### Where the workload comes from

RunShore reads the statistics each engine already keeps:

| Engine | Source | Customer must switch on | Grant |
|---|---|---|---|
| MySQL | `performance_schema.events_statements_summary_by_digest` | `performance_schema=ON` (default on 8.0) | SELECT on `performance_schema`, PROCESS |
| PostgreSQL | `pg_stat_statements` | `shared_preload_libraries`, restart, `CREATE EXTENSION` | `pg_read_all_stats` |
| MongoDB | `system.profile`, `$currentOp` | profiler level 1 with a slow-ms threshold | `clusterMonitor` |
| Sybase ASE | MDA tables `monSysStatement`, `monSysSQLText` | `enable monitoring` and statement pipes | `mon_role` |

- Queries arrive normalised (values replaced by `?`) with run counts, total and average time, rows read against rows returned, and index use.
- **Lead time:** statistics start when monitoring is switched on, so the customer switches it on a few days before the assessment. The report states how many days of data it covers.
- **Privacy:** summaries hold query shapes, not values. PMM query examples can hold real values, so sensitive customers are registered with `--disable-queryexamples`. Reading users and grants needs extra rights; that check is optional and the report says when it was skipped.
- **Credentials:** stored per customer under `shared/secrets/runtime/`, mode 600, never returned by the API, never mixed with cloud credentials.

## 6. The assessment report

Built from Discover, Activity and the questionnaire. Structure, as companies expect it:

1. **Summary page** for managers: overall status (red, amber or green), top 5 risks, quick wins.
2. **Findings**, each with severity, evidence (numbers, query shapes), business impact and a recommendation. Each finding is marked as one of: confirmed, warning, missing information, unsupported, recommendation.
3. **Workload profile:** top queries by total time, busiest hours, read/write mix, growth.
4. **What we could not see:** statistics off, too few days of data, missing grants, unsupported features.
5. **Appendix:** inventory, and the exact read-only queries RunShore ran (their DBA will want to check them).

Delivered as PDF or Word, plus the raw collected data for the customer to keep.

## 7. Monitoring separation

Free PMM separates customers only by labels and filters (`environment=customer`, `customer=<name>`); it has no per-customer access control. The UI shows each customer's views filtered, and the documentation says so honestly. Full isolation would need one PMM instance per customer; that is out of scope for now.

## 8. Engines

All four follow the same contract. MySQL is delivered end to end first, then PostgreSQL, MongoDB and Sybase.

| Engine | Discover | Activity | Assess | Monitor |
|---|---|---|---|---|
| MySQL | Yes | Yes | Yes | PMM |
| PostgreSQL | Yes | Yes | Yes | PMM |
| MongoDB | Yes | Yes | Yes | PMM |
| Sybase ASE | Yes | Yes (MDA) | Yes | **Exempt:** PMM does not support ASE; the UI says so |

## 9. Build order

1. **Test target:** Windows customer site, WordPress + MySQL in WSL outside k3s, port 3307, reachable at `192.0.2.10:3307` (portproxy and firewall rule).
2. **Inspect and report** (frontend shell, navigation, routing, state, reusable components, backend patterns). Wait for approval.
3. **Backend boundary:** `scope=observe` records, `/api/v1/observe/...`, refusals in API and scripts, with tests.
4. **Scope selector and OBSERVE navigation.** BUILD unchanged.
5. **MySQL end to end:** Connect, Discover, Activity, Assess, Monitor, plus "This machine" address handling.
6. **Offline collector** for MySQL, then the questionnaire.
7. **PostgreSQL, MongoDB, Sybase** on the same contract.
8. **End-to-end tests** for This machine and Another machine on Mac, Linux VM and Windows WSL.

Each step follows the standard method: Mac first, back up changed files, one change at a time, test, then sync.

## 10. Acceptance

- Existing BUILD operations work unchanged.
- Scope switching works without a reload; refresh and direct links keep the scope.
- OBSERVE cannot reach Deploy, Workload or Destroy; the backend and scripts refuse them, proven by tests.
- An account with write rights is refused at Test connection.
- Customer data is never modified.
- Customer PMM registrations are distinguishable from BUILD ones and shown filtered per customer.
- "This machine" works on Linux, Lima and WSL without the user typing an address.
- MySQL works end to end in Connected and Offline modes; the other engines follow the same contract, with the Sybase Monitor exemption shown in the UI.

## 11. Two directions, one registration flow in the app

A customer database can be reached in either direction. In both, **registration and unregistration start in the RunShore app** (OBSERVE, Connect).

| | RunShore out to customer (pull) | Customer into RunShore (push) |
|---|---|---|
| Who starts the connection | RunShore | The customer's host |
| Customer firewall | Allows inbound to the database port | Allows only outbound HTTPS to RunShore |
| Runs at the customer | Nothing | PMM client (`pmm-agent`), or the offline collector |
| Registration command | `pmm-admin add <engine> --host --port` run from RunShore's PMM server | `pmm-admin add <engine>` run on the customer host against `127.0.0.1` |
| Needs | Customer database reachable from RunShore | RunShore's PMM reachable from the customer over HTTPS with TLS |

Flow in the app:
- **Pull:** fill in the form, Test connection, Register. RunShore registers it and the row shows Registered.
- **Push:** fill in the same form and choose "Customer sends to RunShore". Register creates the record and a per-customer PMM service token (never the admin password), and shows one command (the customer agent pack) to run on the customer's database host. The row shows "Waiting for agent" until the agent checks in, then Registered.
- **Unregister:** from the same row. RunShore removes the service from PMM; for push it also revokes that customer's token.
- Both directions use the same read-only account rule, write-rights refusal and `environment=customer`, `customer=<name>` labels.

Test plan on the lab machines:
- Pull, same machine: Windows RunShore to WSL MySQL (`172.24.0.89:3307`); MySQL must bind to `0.0.0.0`.
- Pull, another machine: Linux VM RunShore to `192.0.2.10:3307`; needs a Windows portproxy and firewall rule for 3307.
- Push, another machine: Windows WSL agent to the Linux VM's PMM; needs the parked permanent 18443 forward, reachable from the LAN, with TLS.

Phases: 1 menu shell, 2 pull, 2b push.

## 12. Result: first customer database registered from the app (25 Nov 2026)

Phases 1, 2 and the operating-mode labels are in (Mac first, then `tools/repo-sync.sh`).

| Piece | Where |
|---|---|
| Operating mode selector, Customer Integration menu, Connect screen | `ui/frontend/src/App.jsx`, `ui/frontend/src/components/observe/` |
| API `/api/v1/observe/customer-databases` (list, add, remove, test, register, unregister; any other action 403) | `ui/backend/routes/observe_customer_databases.go`, `_store.go`, tests |
| Engine script, MySQL (`test` / `register` / `unregister`, read-only, `CHECK` / `RESULT` protocol) | `observability/pmm/registration/remote/mysql/customer_db.sh` |
| Make a WSL-hosted database or application reachable on the LAN (generic: `--engine mysql|postgresql|mongodb|none --port N`) | `tools/environments/runshore-customer-site-expose.sh setup|status|remove` |
| Storage (git-ignored) | `shared/runtime/observe/customer-databases.json`; password in `shared/secrets/runtime/customer-<name>.env` (base64, mode 600, never returned) |

Test (pull, another machine):
- Customer site: WordPress + MySQL 8.0.46 in WSL on the Windows laptop, port 3307, monitoring account `runshore_monitor` (SELECT, PROCESS, REPLICATION CLIENT, RELOAD).
- Made reachable with `runshore-customer-site-expose.sh setup`: MySQL `bind-address = 0.0.0.0`, Windows portproxy 3307 -> WSL, firewall rule (local network only). Mac, Linux VM and the PMM pod reach `192.0.2.10:3307`.
- In the Linux VM's RunShore, Customer Integration > Connect: added `acme-mysql`, Test and Register all PASS (PMM pod, network, login, read-only, performance_schema, registered with `environment=customer`, `customer=acme`).
- PMM Query Analytics, filtered to environment `customer`, service `acme-mysql`, schema `wordpress`: WordPress's own queries (`wp_options`, `wp_term_taxonomy`, 23 query shapes) with counts and timings. RunShore wrote nothing; it reads `performance_schema`.
- Refusal tests (in the Go tests and on a real MySQL): an account with INSERT/UPDATE is refused at Test and never registered; wrong password and closed port fail with a plain reason.

Lessons recorded:
- Check every new Go name against the whole package before delivery (a `lastLines` clash failed the first install).
- Verify the md5 of every file after copying it to the Mac (a stale copy was delivered twice).
- WSL gets a new address after a Windows restart: `runshore-customer-site-expose.sh status` shows it; run `setup` again.

Next: Discover (read-only inventory), then Activity, Assess, Monitor in the app; PostgreSQL and MongoDB scripts on the same contract; push direction.

## 13. Agreed operating model: three operating contexts (25 Nov 2026)

RunShore has three operating contexts. They share backend services (engine adapters, discovery, assessment rules and evidence, workload framework, telemetry, PMM integration, reporting) but not their screens or workflows. Permissions are enforced per context in the backend, not by hiding buttons.

| Capability | Platform Operations | Customer Integration | Demonstration |
|---|---|---|---|
| Connect / discover | Yes | Yes (read-only) | Yes |
| Generate workload | Yes | **No** on live customer systems | Yes |
| Observe workload | Yes | Yes | Yes |
| Assess | Yes | Yes | Yes |
| Monitor (PMM) | Yes | Yes, subject to permissions | Yes |
| Test recovery | Yes | Evidence-based only, unless separately authorised | Yes |
| Test failover | Yes | **No** on live customer systems | Yes |
| Deploy / destroy | Yes | **No** | Yes |

- **Platform Operations** (internal id `build`): the existing dashboard, unchanged.
- **Customer Integration** (internal id `observe`): Connect, Discover, Activity, Assess, Monitor, each against the selected customer database. The customer list shows connection status, last discovery, latest assessment and monitoring status.
- **Demonstration**: a guided storyline (environment, database, workload, live activity, assessment, observability, recovery and replication) on RunShore-owned databases with synthetic data. Built on Platform Operations' backend (same deploy, workload and recovery paths), with its own screen: no second set of controls. Workload profiles must be repeatable.

Rules carried into the build:
- Workload generation and workload observation are separate capabilities. A load test for a customer is a separately authorised exercise on an agreed test environment, never part of an assessment.
- Assessment findings carry evidence, severity, impact and action, and are labelled **verified**, **observed**, **customer-supplied** or **not verifiable**. A backup configuration is not proof that recovery works.
- Activity limits are stated, not hidden: a remote registration sees the database's own metrics (queries, connections, locks and waits, growth, replication lag); host CPU and memory need a PMM client on the customer host (push direction) or the cloud provider's metrics.
- Monitoring shows connection status, availability and last successful collection time. A database can be assessed without monitoring; the report states the resulting gaps.
- Connect also records the environment name, connection method and the customer's approved access permissions.

Build order: Customer Integration first (Connect and Discover done; next Activity, then Assess, then Monitor), then Demonstration designed on its own, then integration tests of the permission boundaries.

## 14. Result: Assess and Monitor (25–26 Nov 2026)

Tested end to end on `acme-mysql` (WordPress on MySQL 8.0.46, the laptop at 192.0.2.10:3307), registered from the Linux VM's RunShore.

**Assess** runs a fresh Discover and Activity reading (read-only), then applies the rules in `ui/backend/routes/observe_customer_assess.go` and saves the report to `shared/runtime/observe/assess/<name>.json` (git-ignored). The screen and the Markdown download show, in order:
- overall status (red: any high finding; amber: any medium; otherwise green) and a one-line summary;
- **What to do first**: up to three actions from the high and medium findings, then the gaps to close;
- facts (version, uptime, schemas, tables, size, buffer pool, statistics window);
- **Findings**: severity, label (verified / observed / customer-supplied / not verifiable), evidence, impact, action, and a **Reference** when the finding also rests on an outside source (for example Oracle's support dates);
- **Checked and fine**: every check that found nothing, with its evidence, so the report shows coverage;
- **What could not be seen**: host resources, backups and recovery, high availability, business context, a short statistics window, a redo reading taken while idle;
- the read-only queries RunShore ran.

MySQL checks: version support; performance_schema; binary log and its retention; slow query log (information only); character set; buffer pool against data size; TLS (require_secure_transport, and whether RunShore's own connection was encrypted); storage engines; primary keys; accounts (anonymous, no password, root from other hosts, administrator rights on non-system accounts; mysql.user yes/no flags only, never password hashes); connection peak; row lock waits; replica lag; temporary tables on disk; redo log size against the measured write rate; statements without an index (Low on large tables or many rows per run, information only on small tables); rows read per row returned; slow single-row writes with the redo, doublewrite and binlog waits and the durability settings behind them.

First real result (26 Nov 2026): Red. MySQL 8.0 past end of support (high); slow single-row writes, 105–182 ms, caused by commit waits on the laptop's WSL storage with innodb_flush_log_at_trx_commit = 1 and sync_binlog = 1 (medium); unencrypted connections allowed (low); slow log off and two small-table scans (information); 12 checks fine; 5 gaps.

**Monitor** asks PMM only; the customer database is not touched. It shows registration (service ID), the collector agents and their status, mysql_up, and the time PMM really collected the last sample (`timestamp(mysql_up)`), with the age worked out on PMM's clock and the time of the check. Links open the PMM MySQL dashboard and Query Analytics filtered to the service and customer.

**Lesson: never `pmm-admin config --force` on the PMM server pod.** `--force` removes the node `pmm-0` with all its services and agents. The first Monitor build ran it before every check and deleted `acme-mysql` from PMM (25 Nov). Fixed in 5.1 with the rule `kubernetes/mysql/register.sh` already documents: run `pmm-admin config` without `--force` and treat "already exists" as success. Monitor itself no longer runs `pmm-admin config`. Verified: the same service ID survived overnight and repeated checks.

Next: PostgreSQL, then MongoDB, on the same `customer_db.sh` contract and the same screens; the questionnaire (business context, backups, high availability); the push direction.
