# How databases are registered with observability tools

Status: the scripts and API exist (COMPLETE as code). Registration of a database with PMM, New Relic and Splunk is
NOT RUN on the clean host. Only PostgreSQL deployment is proven there (`docs/progress-and-status.md`).

## Two meanings of "registered"

- **Registered**: the registration exists (an entry in PMM's inventory, an integration config for New Relic, a log
  forwarder for Splunk). The UI shows this using `ui/backend/routes/registration_status.go`.
- **Validated**: it works end to end (data actually reaches the tool). That is what each `validate.sh` proves.

A registration can exist and still fail validation. Always run validate after register.

## Two kinds of database

1. **Databases RunShore deployed** (demo or build side, on Kubernetes). Scripts live under
   `observability/<tool>/registration/kubernetes/<database>/`.
2. **Customer databases** that already exist elsewhere (observe side). Scripts live under
   `observability/<tool>/registration/remote/<engine>/customer_db.sh`. See the last section.

`<tool>` is `pmm`, `newrelic` or `splunk`. `<database>` is `postgres`, `mysql` or `mongodb`. The remote folders use the
engine name `postgresql`.

## The API

`ui/backend/routes/registration.go` exposes

`POST /api/v1/registration/{register|unregister|validate}/:database/:tool/kubernetes`

Each action has an explicit table of nine entries (three tools by three databases). A pair that is not in the table is
refused, so adding a database or tool means adding to the table (`docs/extending/`).

Rules enforced by the backend:

- Register is guarded. The database must exist first, otherwise the call stops with a message saying to deploy the
  database in this scope and register again, and changes nothing.
- The tool must already be running.
- A tool cannot be destroyed while any database is registered with it (`ui/backend/routes/observability_destroy_guard.go`).
  Unregister first.

## Which script does what

| Tool | PostgreSQL | MySQL | MongoDB |
|---|---|---|---|
| PMM | `register_cnpg_service.sh` | `register.sh`, `register_pxc_service.sh` | `register_mongodb_replicaset.sh` |
| New Relic | `register.sh` | `register.sh` | `register.sh` |
| Splunk | `register.sh` | `register.sh` | `register.sh` |

Each database folder also holds `unregister.sh` and `validate.sh`. Per-database detail is in
`docs/registration/postgresql-registration.md`, `mysql-registration.md` and `mongodb-registration.md`.

## Common design rules

- Scripts converge: running them twice gives the same result. They remove an old registration before making a new one.
- A monitoring account is created with the least rights the tool needs. Its credentials are read from or written to
  Kubernetes secrets and are never printed.
- Splunk writes a state marker under `runtime/state/splunk-registration/` only after the whole workflow succeeds, and
  deletes the old marker before starting.
- Helm calls use the retry helper `platform/lib/helm_compat.sh`.

## Customer databases (remote)

Each engine has `observability/<tool>/registration/remote/<engine>/customer_db.sh`. The backend
(`ui/backend/routes/observe_customer_databases_store.go`) accepts the actions `test`, `register`, `unregister`,
`discover`, `activity`, `assess`, `monitor` for PMM, and `test`, `register`, `unregister`, `monitor` for the other tools.

Inputs are passed as `CDB_NAME`, `CDB_CUSTOMER`, `CDB_LOCATION`, `CDB_HOST`, `CDB_PORT`, `CDB_USER`, `CDB_DATABASE`,
`CDB_OWNER` and `CDB_SECRET_FILE`. The password is passed on standard input only. Connections require TLS and the
account is read-only.

Output is a line protocol that the backend parses: `CHECK PASS|WARN|FAIL`, `ADDRESS`, `RESULT=OK|FAIL`, and for the
data actions `DISCOVER_JSON`, `ACTIVITY_JSON`, `MONITOR_JSON`.

`observability/lib/customer_db_where.sh` decides where a check runs: first the tool's own pod, then any other running
pod that has the client, then the host running RunShore. The same helper is used by every engine and tool so they all
check a customer database the same way. Names that match a build-side name (for example `mysql` or `pmm`) are refused
for customer databases so a build action can never be pointed at one.
