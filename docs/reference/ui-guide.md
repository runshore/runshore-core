# The RunShore console: a guide to the screens

This is an overview of how the web console is organised. The UI is a single page served on port 5173 (through the Node proxy on 9999 and the Go backend on 8080). The UI never runs commands itself: each button is a backend call that runs one logged script at a time. Screens change between releases; if this page and the screen disagree, the screen is right.

## Operating modes

RunShore has three operating contexts that share the backend but not the screens or workflows. Permissions are enforced in the backend, not by hiding buttons. This is the design agreed on 25 November 2026.

| Capability | Platform Operations | Customer Integration | Demonstration |
|---|---|---|---|
| Connect and discover | Yes | Yes, read-only | Yes |
| Generate workload | Yes | No, never on a live customer system | Yes |
| Observe workload | Yes | Yes | Yes |
| Assess | Yes | Yes | Yes |
| Monitor | Yes | Yes, subject to permissions | Yes |
| Test recovery | Yes | Evidence-based only, unless separately authorised | Yes |
| Test failover | Yes | No, never on a live customer system | Yes |
| Deploy and destroy | Yes | No | Yes |

- **Platform Operations** (internal id `build`) manages the Kubernetes clusters, databases and monitoring tools RunShore owns. Menu: Deploy, Workload, Assess, Monitor, Destroy, ADMIN.
- **Customer Integration** (internal id `observe`) works on databases the customer owns, on any machine or managed service. Menu: Connect, Discover, Activity, Assess, Monitor, ADMIN. It never writes to a customer database.
- **Demonstration** is a guided storyline on RunShore-owned databases with synthetic data: environment, database, workload, live activity, assessment, observability, recovery and replication.

The mode is part of the address (`?mode=observe` and `/api/v1/observe/`), so links and refresh keep it. Selections cannot cross modes: a database selected in one mode is cleared when you switch.

## Choosing the environment

Platform Operations works on one scope at a time: local Kubernetes, AWS, Azure or GCP. The same Deploy, Validate and Destroy actions apply to each. Local scopes also show Verify, Shutdown and Restart. Cloud scopes add Cloud Audit (Resource Inventory and Cleanup Validation, both read-only).

## Main areas

- **Platform status and cluster information:** what is deployed, pod health per container, and capacity.
- **Database panel and operations:** deploy, validate and destroy a database; run workloads, replication, failover, recovery and assessments.
- **Observability panel and registration:** deploy PMM, New Relic or Splunk, then register or unregister each database. The screen shows whether registration exists; Validate shows whether it works.
- **Workloads window and Report:** what each workload is doing, with saved samples and a report. See `docs/reference/knowledge/workloads-window.md`.
- **Scoreboard and timings:** how long each action took and its pass rate. See `docs/reference/knowledge/timings-how-counted.md`.
- **Insights:** an Insights report with normal throughput, dips and stops. See `docs/reference/knowledge/insights-how-it-works.md`.
- **Diagnostics:** state saved as evidence with its capture time.
- **Live logs and the operations console:** the output of the running action. A run timer shows how long each deploy or destroy took.
- **Containers and client apps:** container health and the demonstration client applications.
- **ADMIN:** credentials and settings. Secret values are stored in the local secrets store with owner-only permissions and are never sent back to the browser. Cloud credentials appear only in Platform Operations; customer credentials only in Customer Integration.
- **Ask AI tab:** the assistant, with a line showing whether search is keywords only or keywords plus meaning. See `docs/reference/ask-ai-and-learn.md`.
- **LEARN tab:** lessons, quizzes and exercises.

## Customer Integration screens

- **Connect:** add a database (customer, name, engine MySQL, PostgreSQL or MongoDB, this machine or another machine, host, port, monitoring account), test the connection, register or unregister with PMM, New Relic or Splunk.
- **Discover:** an inventory read from the database's own catalogues, shown as a tree.
- **Activity:** top and slowest queries from the customer's own traffic.
- **Assess:** a report with overall status, what to do first, facts, findings (each labelled verified, observed, customer-supplied or not verifiable, with evidence, impact and action), checks that found nothing, and what could not be seen.
- **Monitor:** reads PMM only; it does not touch the customer database.

See `docs/design-decisions/customer-database-integration.md`.

## Tips

- If a button shows "Failed to fetch", the backend is not reachable; restart the application with `bash scripts/runtime/manage-stack.sh` and see `docs/troubleshooting/known-failures.md`.
- Every action's output is saved; use the activity feed or live logs, not memory, to see what ran.
