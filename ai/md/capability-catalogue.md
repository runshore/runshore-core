# Capability Catalogue

Per Charter §11: the platform exposes capabilities, not scripts. This
catalogue is the contract the UI, the orchestrator, and eventually the LLM
consume. Every mapping below is to a script this conversation has actually
read — nothing here is inferred or assumed. Where a capability has no real
implementation for a given provider, that's stated explicitly as a gap, not
silently omitted.

Providers: **docker** (local), **kubernetes** (local cluster), **eks**
(AWS, via `tools/orchestrator_deploy_platform.sh`).

---

## `deploy_database(platform, provider)`

| Provider | Entry point | Notes |
|---|---|---|
| docker | `db-platform/<platform>/deploy/docker/deploy.sh` | postgres, mysql, mongodb, sybase all confirmed |
| kubernetes | `db-platform/<platform>/deploy/kubernetes/deploy.sh` | postgres, mysql, mongodb confirmed. **No sybase** — discontinued, not modeled |
| eks | `tools/orchestrator_deploy_platform.sh <platform>` | Real dependency cascade, not a flat call — see Execution Plan doc. `deploy_postgres`/`deploy_mysql`/`deploy_mongodb` all transitively call `ensure_storage()` → `ensure_kubernetes()`, which **will provision a full EKS cluster via `deploy_eks.sh` if one isn't already reachable** |

## `destroy_database(platform, provider)`

| Provider | Entry point | Notes |
|---|---|---|
| docker | `db-platform/<platform>/deploy/docker/destroy.sh` | all four confirmed |
| kubernetes | `db-platform/<platform>/deploy/kubernetes/destroy.sh` | postgres, mysql, mongodb confirmed |
| eks | `tools/orchestrator_destroy_platform.sh <platform>` | postgres, mysql, sybase confirmed. **Gap: no `mongodb)` case exists in this script** — a cloud destroy for MongoDB has no real target today |

## `validate_database(platform, provider)`

| Provider | Entry point | Notes |
|---|---|---|
| docker | `db-platform/<platform>/deploy/docker/validate.sh` (or `assessment/docker/validation.sh` depending on context) | confirmed, and the source of the MySQL password bug fixed this session |
| kubernetes | `db-platform/<platform>/deploy/kubernetes/validate.sh` | postgres, mysql, mongodb confirmed |
| eks | **no per-platform entry point exists** | `tools/orchestrator_validate_platform.sh` only validates everything at once — AWS bootstrap + all 3 databases + all 3 observability tools in a single run. There is no way to validate "just postgres on EKS" without also running the other seven checks |

## `run_assessment(platform)`

| Provider | Entry point | Notes |
|---|---|---|
| docker | `db-platform/<platform>/assessment/docker/run_assessment.sh` | confirmed for mysql (this is the script whose PITR flow we ran this session), same shape for postgres/mongodb |
| kubernetes | **no entry point confirmed** | no `assessment/kubernetes/` directory has been seen in any tree dump this session |
| eks | **no entry point** | not in `orchestrator_deploy_platform.sh`'s action list at all |

## `start_workload(platform)` / `stop_workload(platform)`

| Provider | Entry point | Notes |
|---|---|---|
| all (target-agnostic) | `db-platform/<platform>/workload/{start,stop}.sh` | Single script, not split by provider. `main.go` has real routes (`/api/v1/workload/start/:database`, `/stop/:database`, `/status/:database`, confirmed from the Gin route dump) — **but `proxy.js` never forwards to them.** The UI's Start/Stop Workload dropdown options have been non-functional since before this session began; not something introduced by any change made here |

## `register_observability(tool, database, provider)`

| Provider | Entry point | Notes |
|---|---|---|
| docker | `observability/<tool>/registration/<database>/docker/{register,unregister,validate}.sh` | confirmed — this is the exact path that had the MySQL PMM password bug this session |
| kubernetes/eks | **not the same capability** | `tools/orchestrator_deploy_platform.sh pmm\|newrelic\|splunk` deploys the *observability tool's own stack* into the cluster — it does not register a specific database against it. The charter's single `register_observability()` capability actually maps to two distinct real operations (`deploy_observability_stack` and `register_database_with_observability`) that only exist as one combined thing on Docker today |

## `retrieve_connection_info(platform, provider)`

Added this session, alongside the actual Multi-Cloud deploy work — the
first capability built specifically with the Charter §11/§12 capability
model in mind (a bounded, safe, read-only function an LLM could call,
rather than letting it run arbitrary `kubectl`/`docker` commands itself).

| Provider | Entry point | Notes |
|---|---|---|
| docker | `GET /api/v1/connection-info` | Reads `docker inspect <platform>-assessment` for postgres/mysql/mongodb. **Confirmed limitation:** returns nothing useful for MongoDB — its admin user is created *after* container startup via a JS script, never exposed as a container env var, so `docker inspect` has nothing to show. Postgres and MySQL both expose real credentials this way. |
| kubernetes / eks | `GET /api/v1/connection-info/postgres/kubernetes` | **Postgres only** — confirmed working against the real deployed EKS cluster this session (namespace `postgres`, cluster `platform-postgres`). Reads the CNPG `<cluster>-app` Secret via `kubectl get secret ... -o jsonpath`, decodes it, and also returns the exec/port-forward/psql commands needed to actually use it. MySQL and MongoDB were never deployed under this scope, so there's no confirmed secret-naming convention to build the same thing for them yet — this is a gap, not an oversight. |

## `retrieve_logs(...)`

**Updated this session** — Multi-Cloud now has a real, dedicated entry
point; Docker/Kubernetes remain implicit-only, unchanged from before:

| Provider | Entry point | Notes |
|---|---|---|
| eks / multicloud | `GET /api/v1/logs/latest` + `GET /api/v1/logs/tail` | Polls `runtime/logs/platform/{deploy,destroy}_platform_*.log`, the files `tools/orchestrator_{deploy,destroy}_platform.sh` write via `exec > tee`. Genuinely real, unfiltered, live-updating output — confirmed by tailing an actual EKS provision through it. |
| docker / kubernetes | still implicit only | Every `lifecycle.Execute()`-backed endpoint returns raw stdout/stderr in its `output` field, but only once, at the end of the (often multi-minute) blocking call — no standalone "get logs for X" entry point, and no file to poll. |

## `execute_sql(...)`, `backup()`, `restore()`, `explain_query()`

**Not implemented as standalone capabilities.** `backup.sh`/`restore.sh` exist inside `assessment/docker/` for each platform, but only as steps inside the fixed assessment pipeline (`prepare → schema → seed → backup → pitr_marker → workload → failure → restore → validation`) — not as independently callable operations. `execute_sql` and `explain_query` don't exist anywhere in what's been read this session; these map to the *original* charter's "AI Database Architect" vision (data-to-database workflow), not anything built yet.

---

## Summary: what's real vs. aspirational, by provider

| Capability | docker | kubernetes | eks |
|---|---|---|---|
| deploy | ✅ | ✅ (no sybase) | ✅ (postgres/mysql/mongodb/sybase, real dependency cascade) |
| destroy | ✅ | ✅ (no sybase) | ⚠️ (no mongodb) |
| validate | ✅ | ✅ (no sybase) | ⚠️ whole-platform only, no per-database |
| assessment | ✅ | ❌ | ❌ |
| start/stop workload | ⚠️ backend route exists, proxy doesn't forward | same | same |
| register_observability | ✅ | ❌ (different operation on eks — deploy, not register) | ⚠️ deploy only |
| retrieve_logs | ⚠️ implicit only | ⚠️ implicit only | ✅ dedicated live-tail endpoint (updated this session) |
| retrieve_connection_info | ✅ (no mongodb password) | ❌ | ✅ postgres only (added this session) |
| execute_sql / backup / restore / explain_query | ❌ | ❌ | ❌ |
