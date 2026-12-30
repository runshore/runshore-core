# How to add a database

Audience: a customer or engineer who wants RunShore to support another database engine. This lists every place the
current engines (PostgreSQL, MySQL, MongoDB) appear, so nothing is missed. Follow the consistency rule: a new database
must work under all four scopes (`kubernetes`, `aws`, `azure`, `gcp`) and with all three observability tools, or the
gap must be written down as an exemption.

Status: this is a map built from reading the code, not a tested procedure. No new engine has been added by following it.
SQL Server and Sybase were removed from `main` and live on branches (`docs/progress-and-status.md`); they show how large
a real addition is.

## 1. The deploy contract (scripts)

Create `db-platform/<name>/deploy/kubernetes/` with three scripts:

- `deploy.sh`, `validate.sh`, `destroy.sh`.

The backend discovers them by folder name (`ui/backend/routes/platform_kubernetes.go`). There is one script per
database, not one per cloud. The scope arrives as the `SCOPE` variable. Source `shared/env/resolve_scope.sh` at the top
so the script stops if the scope is missing or unknown. Look at `db-platform/postgres/deploy/kubernetes/` as the model.

Rules the existing scripts follow, and yours should too:

- Idempotent: running twice gives the same result.
- `validate.sh` is read-only.
- Never print secret values. Print names only.
- Wrappers forward their arguments.
- Do not assume pod numbers such as `-0`; discover the primary.
- Under `set -Eeuo pipefail`, guard any `curl` or `kubectl exec` inside `$(...)` or the script can stop silently.

Also provide `shared/env/<name>.env.example` for names and defaults, and manifest templates under
`db-platform/<name>/manifests/`.

## 2. Backup storage per cloud

Provision storage for each provider. See how PostgreSQL does it in `deploy.sh` step 6 and MySQL in step 2.

## 3. Recovery assessment, workload, replication

Optional but expected for a full engine: `db-platform/<name>/pitr/kubernetes/run_pitr_demo.sh`,
`db-platform/<name>/workload/`, replication and failover scripts. The backend maps these explicitly
(`supportedKubernetesAssessmentPlatforms` and the replication and failover tables in `platform_kubernetes.go`).

## 4. Backend lists

Add the name where the engines are listed:

- `ui/backend/catalog/validation.go` (valid platforms, deploy and destroy actions).
- `ui/backend/platform/` plan files (`deploy_plan.go`, `destroy_plan.go`, `plan.go`, `platform.go`, `live_database.go`).
  `NormalizeDB` in `ui/backend/platform/database_name.go` maps `postgresql` to `postgres`.
- `ui/backend/routes/` files that mention each engine, for example `registration.go`, `registration_status.go`,
  `connectioninfo.go`, `ha.go`, `replication_status.go`, `observe_customer_databases_store.go`.
- `ui/backend/state/demo_databases.go`.

Search for an existing engine name such as `"mongodb"` in `ui/backend` to find every list.

## 5. Frontend lists

`ui/frontend/src/components/shared/obsTools.js` (which tool supports which engine), `ObsRegistration.jsx`,
`ConnectionInfoPanel.jsx`, `observe/CustomerDatabasesPanel.jsx` and `ui/frontend/src/server/proxy.js`.

## 6. Observability registration

For each tool add `register.sh`, `unregister.sh` and `validate.sh` under
`observability/<tool>/registration/kubernetes/<name>/`, and add the entries to the registration tables in
`ui/backend/routes/registration.go`. See `docs/extending/adding-an-observability-tool.md` for the rules and
`docs/registration/README.md` for the contract. For customer-hosted databases add
`observability/<tool>/registration/remote/<engine>/customer_db.sh` and the engine to `customerDBEngines`.

## 7. Tests and corpus

Add or extend tests under `tools/tests` and the Go tests in `ui/backend`. Then document the engine here: a deployment
guide in `docs/deployment-guides/`, a registration document in `docs/registration/`, and add both to
`knowledge/manifest.txt` so Ask AI can answer questions about it. Keep the documents free of secret values, personal
paths and private network addresses (`scripts/release/check_corpus_boundary.py` checks this). Rebuilding the meaning
index for the new files is a separate, approved step.

## Known gap

NEEDS VERIFICATION: `platform/capabilities/databases/*.yaml` and `db-platform/*/metadata.yaml` describe the engines but
still name old paths that do not exist. Nothing on the deploy path reads them. Do not use them as the contract. They
should be regenerated or removed in a separate approved change.
