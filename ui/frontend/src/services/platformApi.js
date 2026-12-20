import { PROXY_ORIGIN } from "./hosts"; // dbplat-same-host-api
/**
 * ui/frontend/src/services/platformApi.js
 *
 * Platform execution API service.
 *
 * Encapsulates all interaction with the workstation proxy gateway
 * (ui/frontend/src/server/proxy.js — an Express server listening on
 * port 9999 that fronts the Go backend on :8080). React components
 * and hooks should consume this module instead of calling fetch()
 * directly — matches the pattern already used by logApi.js,
 * scoreboardApi.js, and connectionService.js, all of which hit
 * localhost:9999/api directly.
 */

const API_BASE = `${PROXY_ORIGIN}/api`;

/**
 * Perform a POST request with a JSON body and return parsed JSON.
 *
 * Only throws on a non-OK HTTP status — NOT on `success: false` in
 * the payload. The gateway/backend legitimately return 200 with
 * `success: false` and a human-readable `output` message for
 * "not wired" / "not implemented" cases (e.g. an unsupported
 * database+scope+action combination), and those are meant to be
 * displayed in the Activity log via data.output, not thrown as
 * errors. This mirrors logApi.js's get() helper.
 *
 * @param {string} url
 * @param {Object} body
 * @returns {Promise<Object>}
 */
async function post(url, body) {
    const response = await fetch(url, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
    });

    let payload = {};

    try {
        payload = await response.json();
    } catch (error) {
        throw new Error("Backend returned an invalid JSON response.", { cause: error });
    }

    if (!response.ok) {
        // Prefer `output` over `error`: RunScript's error responses
        // (ui/backend/execution/runner.go) include BOTH the real captured
        // script transcript (`output`) and Go's generic exec error
        // (`error`, almost always just "exit status 1" — the exit code,
        // not a reason). Picking `error` first discarded the actual
        // diagnostic content — confirmed real bug: a failed assessment
        // showed nothing but "[EXECUTION ERROR] exit status 1" with the
        // real failure reason sitting unused in `output` the whole time.
        //
        // The thrown error's `.status` is set explicitly so callers can
        // distinguish a genuinely transient proxy-can't-reach-backend
        // failure (502, worth retrying) from a real application error
        // (400/500 while the backend was reachable, retrying won't help)
        // — confirmed live this session: a transient 502 right after a
        // backend restart permanently stranded the Activity log on that
        // one error with no way to recover short of clicking again.
        const err = new Error(
            payload.output ||
            payload.error ||
            `Request failed (${response.status})`
        );
        err.status = response.status;
        throw err;
    }

    return payload;
}

/**
 * Perform a GET request and return parsed JSON. Mirrors post()'s
 * error-handling contract.
 *
 * @param {string} url
 * @returns {Promise<Object>}
 */
async function get(url) {
    const response = await fetch(url);

    let payload = {};

    try {
        payload = await response.json();
    } catch (error) {
        throw new Error("Backend returned an invalid JSON response.", { cause: error });
    }

    if (!response.ok) {
        const err = new Error(
            payload.output ||
            payload.error ||
            `Request failed (${response.status})`
        );
        err.status = response.status;
        throw err;
    }

    return payload;
}

/**
 * Poll the status of an async Kubernetes assessment (e.g. the mysql
 * PITR run) started via executeAction. That route now returns
 * immediately with an execution_id instead of blocking the HTTP
 * connection for the whole run — real backup, PITR replay, a
 * destructive in-place restore, full Galera resync, then validation,
 * genuinely several minutes end to end.
 *
 * Backend contract:
 *
 * GET /api/kubernetes/assessment/status/:execution_id
 *
 * Returns { status: "running"|"success"|"error", output, error?,
 * started_at, finished_at?, duration? } — output holds the live audit
 * log content while status is still "running", so this is meant to be
 * called on an interval and the result shown as it updates, not
 * awaited once.
 *
 * @param {string} executionId
 * @returns {Promise<Object>}
 */
export async function pollExecutionStatus(executionId) {
    // Generic execution-status route -- serves both the Kubernetes
    // assessment flow (mysql PITR etc) and orchestrator deploy/destroy/
    // validate (aws/azure/gcp) interchangeably, since execution.GetExecution
    // itself only needs an execution_id, never route-specific. Was
    // kubernetes/assessment-specific; the orchestrator handlers only just
    // became async and need this same polling mechanism, so this now
    // points at the shared route instead of duplicating one per route
    // family.
    return get(`${API_BASE}/executions/${encodeURIComponent(executionId)}/status`);
}

/**
 * Fetch the current orchestration scope.
 *
 * Backend contract (ui/backend/routes/scope.go, confirmed): GET
 * /api/v1/scope, proxied here via GET /api/scope (proxy.js already
 * forwards this correctly — no proxy change needed for this one).
 *
 * @returns {Promise<{success:boolean, scope:{provider:string,updated:string}, environment:string}>}
 */
export async function getScope() {
    return get(`${API_BASE}/scope`);
}

/**
 * Fetch the selectable scope hierarchy (environments + their providers).
 *
 * Backend contract: GET /api/v1/scope/options. Requires a matching
 * GET /api/scope/options route in proxy.js — did not exist before this
 * change, added alongside it.
 *
 * @returns {Promise<{success:boolean, options:Array<{environment:string, providers:Array<{id:string,label:string}>}>}>}
 */
export async function getScopeOptions() {
    return get(`${API_BASE}/scope/options`);
}

/**
 * Change the active orchestration scope.
 *
 * provider must be one of: docker, kubernetes, aws, azure, gcp.
 * "multicloud" is not valid — the backend explicitly rejects it
 * (ui/backend/scope/provider.go).
 *
 * Backend contract: PUT /api/v1/scope, proxied via POST /api/scope
 * (proxy.js already translates POST->PUT internally — confirmed
 * existing behavior, not new).
 *
 * @param {string} provider
 * @returns {Promise<{success:boolean, scope:object, environment:string, message?:string}>}
 */
export async function setScope(provider) {
    return post(`${API_BASE}/scope`, { provider });
}

/**
 * Execute a database, observability, or registration action.
 *
 * Backend contract:
 *
 * POST /api/execute
 * body: { type, target, database, action, scope }
 *
 * The gateway (proxy.js) resolves the actual Go backend route
 * server-side from type + scope + action — the frontend does not
 * and should not know those paths. Response is whatever JSON the
 * resolved backend route returns, generally containing at least
 * an `output` field (and, for the LIST_ACTIVE/system polling case
 * not used here, a `containers` array).
 *
 * @param {Object} params
 * @param {string} params.type      "DATABASE" | "OBSERVABILITY" | "REGISTRATION"
 * @param {string} params.target    e.g. "sybase", "postgres", "pmm"
 * @param {string} params.database  selected database id (read by the
 *                                  gateway for REGISTRATION actions)
 * @param {string} params.action    e.g. "DEPLOY", "ASSESSMENT", "REGISTER"
 * @param {string} params.scope     "docker" | "kubernetes" | "aws" | "azure" | "gcp"
 * @returns {Promise<Object>}
 */
export async function executeAction({ type, target, database, action, scope }) {
    return post(`${API_BASE}/execute`, { type, target, database, action, scope });
}

/**
 * Fetch the full live state of a single container/pod — the structural
 * equivalent of `docker inspect` (docker scope: `docker inspect <id>`,
 * full JSON) or `kubectl get pod ... -o yaml` (non-docker
 * scope: full object, not a `kubectl describe` summary).
 *
 * Backend contract:
 *
 * POST /api/execute
 * body: { action: "INSPECT", target, namespace, scope }
 *
 * target is the docker container ID (docker scope) or pod name
 * (non-docker scope). namespace is required for kubernetes/
 * non-docker scope only — proxy.js rejects the request without it.
 *
 * @param {string} target     container ID (docker) or pod name (kubernetes)
 * @param {string} [namespace] required for non-docker scope
 * @param {string} scope      "docker" | "kubernetes" | "aws" | "azure" | "gcp"
 * @returns {Promise<Object>} { success, output } — output is the raw
 *   inspect/yaml text, ready to display as-is.
 */
export async function runDatabaseDiagnostics({ database, scope, pod }) {
    return post(`${API_BASE}/execute`, {
        type: "DATABASE",
        target: database,
        database,
        action: "DIAGNOSTICS",
        scope,
        ...(pod ? { pod } : {}),
    });
}

export async function inspectContainer({ target, namespace, scope }) {
    return post(`${API_BASE}/execute`, {
        action: "INSPECT",
        target,
        namespace,
        scope,
    });
}

/**
 * Fetch a read-only preview (dependency/approval plan) of what a
 * deploy/destroy/validate action would actually do, without running
 * it. Used by the confirmation modal before a real execution.
 *
 * Backend contract:
 *
 * POST /api/plan
 * body: { platform, action, provider }
 *
 * proxy.js forwards this body as-is to the Go backend's PlanHandler
 * (ui/backend/platform/plan.go), which binds it to a struct with
 * exactly these three JSON keys — NOT { target, action, scope }.
 *
 * @param {string} target  mapped to PlanHandler's `platform` field
 * @param {string} action  mapped to PlanHandler's `action` field
 * @param {string} scope   mapped to PlanHandler's `provider` field
 * @returns {Promise<Object>} executionPlan (Action, Platform, Provider,
 *   Steps[], RequiresApproval, and/or Blocked/BlockedReason)
 */
export async function fetchExecutionPlan(target, action, scope) {
    return post(`${API_BASE}/plan`, {
        platform: target,
        action,
        provider: scope,
    });
}


/**
 * dbplat-host-indicator: which machine / repo answers this UI
 * (proxy GET /api/host): { kind: "MAC"|"LINUX"|"WINDOWS", detail, hostname, branch, repo }.
 */
export async function getHostInfo() {
    return get(`${API_BASE}/host`);
}
