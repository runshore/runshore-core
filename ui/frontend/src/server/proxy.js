import express from 'express';
import cors from 'cors';
import fs from 'fs';
import path from 'path';
import os from 'os'; // dbplat-host-indicator
import { fileURLToPath } from 'url';
import { execFile, execFileSync as dbplatExecFileSync } from 'child_process';
import { createHash as wrCreateHash } from 'crypto'; // dbplat-workload-report-page

const app = express();

app.use(cors());
// Chat requests can contain a 100,000-character diagnostic log plus JSON and
// conversation history. Keep a bounded request size with room for UTF-8 data.
app.use(express.json({ limit: "4mb" }));

const BACKEND = "http://localhost:8080";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, "../../../..");
const SCOPES_FILE = path.join(
    REPO_ROOT,
    "shared",
    "config",
    "scopes.json"
);

function loadScopeContextMap() {
    let raw;

    try {
        raw = fs.readFileSync(SCOPES_FILE, "utf8");
    } catch (err) {
        throw new Error(
            `Unable to read canonical scope configuration ${SCOPES_FILE}: ${err.message}`
        );
    }

    let table;

    try {
        table = JSON.parse(raw);
    } catch (err) {
        throw new Error(
            `Invalid JSON in canonical scope configuration ${SCOPES_FILE}: ${err.message}`
        );
    }

    const map = {};

    for (const [scope, entry] of Object.entries(table)) {
        if (scope === "_comment") {
            continue;
        }

        if (!entry || typeof entry !== "object") {
            continue;
        }

        map[scope] = {
            platformType:
                typeof entry.platform_type === "string"
                    ? entry.platform_type
                    : "",
            // Local Kubernetes: the macOS application runs in an Ubuntu Lima guest; Linux, WSL 2 and Lima all use k3s (kube_context_linux).
            kubeContext:
                process.platform === "linux" && typeof entry.kube_context_linux === "string"
                    ? entry.kube_context_linux
                    : typeof entry.kube_context === "string"
                        ? entry.kube_context
                        : "",
        };
    }

    return map;
}

const SCOPE_CONFIG = loadScopeContextMap();

// Cloud contexts carry the account / project in their name: use this machine's
// context for the cluster (exact name, EKS ARN ".../<name>", GKE "gke_..._<name>").
function matchKubeContext(name) {
    if (!name) return name;
    let contexts = [];
    try {
        contexts = dbplatExecFileSync("kubectl", ["config", "get-contexts", "-o", "name"], { encoding: "utf8", timeout: 5000 })
            .split("\n").map((s) => s.trim()).filter(Boolean);
    } catch (err) {
        return name;
    }
    if (contexts.includes(name)) return name;
    return contexts.find((c) => c.endsWith("/" + name) || c.endsWith("_" + name)) || name;
}

function resolveKubectlContextFlag(domainScope) {
    const config = SCOPE_CONFIG[domainScope];

    if (!config) {
        throw new Error(
            `Unknown execution scope "${domainScope}" in ${SCOPES_FILE}`
        );
    }

    const context = matchKubeContext(config.kubeContext);

    console.log(
        `[INVENTORY] Scope: ${domainScope} | ` +
        `Context: ${context || "(none)"} | ` +
        `Platform: ${config.platformType || "(unknown)"} | ` +
        `Discovery: ${domainScope === "docker" ? "docker" : "kubernetes"}`
    );

    return context ? `--context=${context}` : "";
}

app.get('/api/assessment/scoreboard', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/assessment/scoreboard`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message,
            output: 'Unable to reach the Go backend assessment scoreboard endpoint.'
        });
    }
});

app.get('/api/verify-teardown', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/orchestrator/verify-teardown`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message
        });
    }
});

app.post('/api/admin/reset-stack', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/admin/reset-stack`,
            {
                method: 'POST',
            }
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(200).json({
            success: true,
            output:
                `[INFO] Reset request sent, but the connection dropped before a response came back -- this is expected if the backend was already restarting. Reload the page in a few seconds. (${err.message})`,
        });
    }
});

app.post('/api/admin/stop-docker-except-minikube', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/admin/stop-docker-except-minikube`,
            {
                method: 'POST',
            }
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            success: false,
            error: err.message
        });
    }
});

app.post('/api/admin/start-docker-except-minikube', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/admin/start-docker-except-minikube`,
            {
                method: 'POST',
            }
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            success: false,
            error: err.message
        });
    }
});

app.get('/api/connection-info/:platform/kubernetes', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/connection-info/${encodeURIComponent(req.params.platform)}/kubernetes`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message
        });
    }
});

app.get('/api/connection-info', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/connection-info`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message,
            output:
                'Unable to reach the Go backend connection-info endpoint.'
        });
    }
});

app.get('/api/kubernetes/assessment/status/:execution_id', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/platforms/kubernetes/assessment/status/${encodeURIComponent(req.params.execution_id)}`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message
        });
    }
});

app.get('/api/executions/:execution_id/status', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/platforms/kubernetes/assessment/status/${encodeURIComponent(req.params.execution_id)}`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message
        });
    }
});

app.post('/api/plan', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/orchestrator/plan`,
            {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json'
                },
                body: JSON.stringify(req.body)
            }
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message,
            output:
                'Unable to reach the Go backend plan endpoint.'
        });
    }
});

app.post('/api/execute', async (req, res) => {

    const { target, action, type, scope } = req.body;

    const domainScope = typeof scope === "string"
        ? scope.trim().toLowerCase()
        : "";

    if (!domainScope || !Object.prototype.hasOwnProperty.call(SCOPE_CONFIG, domainScope)) {
        return res.status(400).json({
            success: false,
            error: `Unsupported or missing execution scope: ${scope ?? "(missing)"}`
        });
    }

    if (action === "DIAGNOSTICS") {
        const database = String(req.body.database || target || "").trim().toUpperCase();
        const namespaceByDatabase = {
            POSTGRESQL: "postgres",
            POSTGRES: "postgres",
            MYSQL: "mysql",
            MONGODB: "mongodb",
            SYBASE: "sybase",
        };
        const namespace = namespaceByDatabase[database];

        if (!namespace) {
            return res.status(400).json({
                success: false,
                error: `DIAGNOSTICS does not support database: ${database || "(missing)"}`,
            });
        }

        if (!["kubernetes", "aws", "azure", "gcp"].includes(domainScope)) {
            return res.status(400).json({
                success: false,
                error: "DIAGNOSTICS requires Kubernetes, AWS, Azure, or GCP scope.",
            });
        }

        let contextFlag;
        try {
            contextFlag = resolveKubectlContextFlag(domainScope);
        } catch (err) {
            return res.status(400).json({ success: false, error: err.message });
        }

        const context = contextFlag.startsWith("--context=")
            ? contextFlag.slice("--context=".length)
            : "";
        const base = [contextFlag];
        const requestedPod = String(req.body.pod || "").trim();
        const validName = /^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$/;
        if (requestedPod && !validName.test(requestedPod)) {
            return res.status(400).json({ success: false, error: "Invalid pod name." });
        }

        try {
            let pods = [];
            if (requestedPod) {
                pods = [requestedPod];
            } else {
                const raw = await kubectlRead([...base, "get", "pods", "-n", namespace, "-o", "json"], 12000);
                const inventory = JSON.parse(raw || "{}");
                pods = (inventory.items || [])
                    .map((item) => item?.metadata?.name)
                    .filter((name) => typeof name === "string" && validName.test(name))
                    .slice(0, 10);
            }

            // dbplat-diagnostics-nopods: the namespace views, also when there are no pods
            const namespaceViews = async () => {
                const namespaceCommands = [
                    { label: "PODS", command: `kubectl get pods -n ${namespace} -o wide`, args: [...base, "get", "pods", "-n", namespace, "-o", "wide"] },
                    { label: "TOP PODS", command: `kubectl top pods -n ${namespace} --containers`, args: [...base, "top", "pods", "-n", namespace, "--containers"] },
                    { label: "EVENTS", command: `kubectl get events -n ${namespace} --sort-by=.lastTimestamp`, args: [...base, "get", "events", "-n", namespace, "--sort-by=.lastTimestamp"] },
                    { label: "SERVICES AND STORAGE", command: `kubectl get svc,endpoints,pvc -n ${namespace}`, args: [...base, "get", "svc,endpoints,pvc", "-n", namespace] },
                    { label: "TOP NODES", command: "kubectl top nodes", args: [...base, "top", "nodes"] },
                ];
                return Promise.all(namespaceCommands.map(async (item) => {
                    try {
                        const output = await kubectlRead(item.args, 15000);
                        return { pod: `namespace ${namespace}`, label: item.label, command: item.command, success: true, output: output.trimEnd() };
                    } catch (err) {
                        return { pod: `namespace ${namespace}`, label: item.label, command: item.command, success: false, output: (err.stderr || err.message || "Command failed").trim() };
                    }
                }));
            };
            if (!pods.length) {
                const nsResults = await namespaceViews(); // dbplat-diagnostics-nopods
                const nsOutput = nsResults.map((item) => `\n===== ${item.pod} | ${item.label} =====\n$ ${item.command}\n${item.success ? item.output || "(no output)" : `[COMMAND FAILED] ${item.output}`}`).join("\n");
                const nsText = `[INFO] No pods found in namespace ${namespace}.\n${nsOutput}`.trim();
                const nsSaved = dgSave(domainScope, database, namespace, context, [], nsText); // dbplat-diagnostics-evidence
                return res.json({
                    success: true, database, namespace, scope: domainScope, context,
                    checkedAt: new Date().toISOString(), pods: [], results: nsResults, evidence: nsSaved,
                    output: nsText + (nsSaved ? `\n\n[OK] Saved as evidence for Ask AI: ${nsSaved}` : ""),
                });
            }

            const commandsForPod = (pod) => [
                { label: "POD DESCRIPTION", command: `kubectl describe pod ${pod} -n ${namespace}`, args: [...base, "describe", "pod", pod, "-n", namespace] },
                { label: "CURRENT LOGS", command: `kubectl logs ${pod} -n ${namespace} --all-containers=true --tail=250 --timestamps=true`, args: [...base, "logs", pod, "-n", namespace, "--all-containers=true", "--tail=250", "--timestamps=true"] },
                { label: "PREVIOUS CONTAINER LOGS", command: `kubectl logs ${pod} -n ${namespace} --all-containers=true --previous --tail=250 --timestamps=true`, args: [...base, "logs", pod, "-n", namespace, "--all-containers=true", "--previous", "--tail=250", "--timestamps=true"] },
                { label: "POD YAML", command: `kubectl get pod ${pod} -n ${namespace} -o yaml`, args: [...base, "get", "pod", pod, "-n", namespace, "-o", "yaml"] },
            ];

            const results = [];
            results.push(...await namespaceViews()); // dbplat-diagnostics-find
            for (const pod of pods) {
                const commands = commandsForPod(pod);
                const podResults = await Promise.all(commands.map(async (item) => {
                    try {
                        const output = await kubectlRead(item.args, 15000);
                        return { pod, label: item.label, command: item.command, success: true, output: output.trimEnd() };
                    } catch (err) {
                        return { pod, label: item.label, command: item.command, success: false, output: (err.stderr || err.message || "Command failed").trim() };
                    }
                }));
                results.push(...podResults);
            }

            const output = results.map((item) =>
                `\n===== ${item.pod} | ${item.label} =====\n$ ${item.command}\n${item.success ? item.output || "(no output)" : `[COMMAND FAILED] ${item.output}`}`
            ).join("\n");

            const saved = dgSave(domainScope, database, namespace, context, pods, output.trim()); // dbplat-diagnostics-evidence
            return res.json({
                success: true, database, namespace, scope: domainScope, context,
                checkedAt: new Date().toISOString(), pods, results, evidence: saved,
                output: output.trim() + (saved ? `\n\n[OK] Saved as evidence for Ask AI: ${saved}` : ""),
            });
        } catch (err) {
            return res.status(502).json({
                success: false, database, namespace, scope: domainScope, context,
                error: err.message, stderr: err.stderr || "",
            });
        }
    }

    if (action === "INSPECT") {

        const { exec } = await import('child_process');
        const { target: inspectTarget, namespace } = req.body;

        if (!inspectTarget) {
            return res.status(400).json({
                success: false,
                error:
                    'INSPECT requires a target (container ID for docker, pod name for kubernetes).'
            });
        }

        if (
            [
                "kubernetes",
                "aws",
                "azure",
                "gcp"
            ].includes(domainScope)
        ) {

            if (!namespace) {
                return res.status(400).json({
                    success: false,
                    error:
                        'INSPECT under kubernetes/vm/aws/azure/gcp scope requires a namespace.'
                });
            }

            let contextFlag;

            try {
                contextFlag = resolveKubectlContextFlag(domainScope);
            } catch (err) {
                return res.status(400).json({
                    success: false,
                    error: err.message
                });
            }

            exec(
                `kubectl ${contextFlag} get pod "${inspectTarget}" -n "${namespace}" -o yaml`,
                { timeout: 8000 },
                (err, stdout, stderr) => {

                    if (err) {
                        return res.json({
                            success: true,
                            output:
                                `[ERROR] kubectl get pod failed: ${stderr || err.message}`
                        });
                    }

                    res.json({
                        success: true,
                        output: stdout
                    });
                }
            );

            return;
        }

        exec(
            `docker inspect "${inspectTarget}"`,
            (err, stdout, stderr) => {

                if (err) {
                    return res.json({
                        success: true,
                        output:
                            `[ERROR] docker inspect failed: ${stderr || err.message}`
                    });
                }

                try {
                    const parsed = JSON.parse(stdout);

                    res.json({
                        success: true,
                        output:
                            JSON.stringify(parsed, null, 2)
                    });
                } catch (_) {
                    res.json({
                        success: true,
                        output: stdout
                    });
                }
            }
        );

        return;
    }

    if (
        action === "LIST_ACTIVE" ||
        target === "system"
    ) {

        const { exec } = await import('child_process');

        if (
            [
                "kubernetes",
                "aws",
                "azure",
                "gcp"
            ].includes(domainScope)
        ) {

            let contextFlag;

            try {
                contextFlag = resolveKubectlContextFlag(domainScope);
            } catch (err) {
                return res.status(400).json({
                    success: false,
                    containers: [],
                    error: err.message
                });
            }

            exec(
                `kubectl ${contextFlag} get pods -A -o jsonpath='{range .items[*]}{.metadata.namespace}||{.status.phase}||{.metadata.name}||{.status.containerStatuses[*].ready}||{.status.containerStatuses[*].restartCount}||{.status.containerStatuses[*].state.waiting.reason}||{.status.containerStatuses[*].lastState.terminated.reason}{"\\n"}{end}'`,
                { timeout: 8000 },
                (err, stdout) => {

                    if (err) {
                        console.warn(
                            `[INVENTORY] kubectl failed for scope=${domainScope}:`,
                            err.message
                        );

                        return res.json({
                            success: true,
                            containers: []
                        });
                    }

                    const containers = stdout
                        .trim()
                        .split('\n')
                        .filter(Boolean)
                        .map((row) => {

                            const [
                                namespace,
                                status,
                                name,
                                readyFlags,
                                restartCounts,
                                waitingReasons,
                                lastReasons
                            ] = row.split("||");

                            let key = "OTHER";
                            const ns =
                                (namespace || "").toLowerCase();

                            if (ns === "mysql") key = "MYSQL";
                            else if (ns === "postgres") key = "POSTGRESQL";
                            else if (ns === "mongodb") key = "MONGODB";
                            else if (ns === "sybase") key = "SYBASE";
                            else if (name.includes("pmm")) key = "PMM";

                            // Phase alone hides crash loops (a CrashLoopBackOff pod is still
                            // "Running"), so derive health from container states too.
                            const words = (value) =>
                                String(value || "").split(" ").filter(Boolean);
                            const readyList = words(readyFlags);
                            const readyCount =
                                readyList.filter((v) => v === "true").length;
                            const restarts = words(restartCounts)
                                .reduce((sum, v) => sum + (Number(v) || 0), 0);
                            const reason = words(waitingReasons)[0] || "";
                            const lastReason = words(lastReasons)[0] || "";
                            const ERROR_REASONS = [
                                "CrashLoopBackOff", "Error", "OOMKilled",
                                "ImagePullBackOff", "ErrImagePull",
                                "CreateContainerConfigError", "CreateContainerError"
                            ];

                            let health = "ok";
                            if (status === "Failed" || ERROR_REASONS.includes(reason)) {
                                health = "error";
                            } else if (
                                status === "Pending" ||
                                (status === "Running" &&
                                    readyList.length > 0 &&
                                    readyCount < readyList.length)
                            ) {
                                health = "warn";
                            }

                            return {
                                id: namespace,
                                status,
                                name,
                                key,
                                ready: readyList.length
                                    ? `${readyCount}/${readyList.length}`
                                    : "",
                                restarts,
                                reason: reason || (health !== "ok" ? lastReason : ""),
                                health
                            };
                        });

                    res.json({
                        success: true,
                        containers
                    });
                }
            );

            return;
        }

        exec(
            'docker ps --format "{{.ID}}||{{.Status}}||{{.Names}}"',
            (err, stdout) => {

                if (err) {
                    return res.json({
                        success: true,
                        containers: []
                    });
                }

                const containers = stdout
                    .trim()
                    .split('\n')
                    .filter(Boolean)
                    .map((row) => {

                        const [
                            id,
                            status,
                            name
                        ] = row.split("||");

                        let key = "OTHER";

                        if (name.includes("mysql")) key = "MYSQL";
                        else if (name.includes("postgres")) key = "POSTGRESQL";
                        else if (name.includes("mongo")) key = "MONGODB";
                        else if (name.includes("sybase")) key = "SYBASE";
                        else if (name.includes("pmm")) key = "PMM";

                        return {
                            id,
                            status,
                            name,
                            key
                        };
                    });

                res.json({
                    success: true,
                    containers
                });
            }
        );

        return;
    }

    let url = "";

    const platform =
        target === "postgresql"
            ? "postgres"
            : target.toLowerCase();

    if (type === "DATABASE" && action === "INSIGHTS") { // dbplat-insights: every scope
        url = `${BACKEND}/api/v1/insights/${platform}?scope=${encodeURIComponent(domainScope)}`;
    } else if (type === "DATABASE") {

        if (domainScope === "docker") {

            switch (action) {

                case "DEPLOY":
                    url =
                        `${BACKEND}/api/v1/platforms/docker/deploy/${platform}`;
                    break;

                case "VALIDATE":
                    url =
                        `${BACKEND}/api/v1/platforms/docker/validate/${platform}`;
                    break;

                case "DESTROY":
                    url =
                        `${BACKEND}/api/v1/platforms/docker/destroy/${platform}`;
                    break;

                case "ASSESSMENT":
                    url =
                        `${BACKEND}/api/v1/platforms/docker/assessment/${platform}`;
                    break;

                case "START WORKLOAD":
                    url =
                        `${BACKEND}/api/v1/workload/start/${platform}`;
                    break;

                case "STOP WORKLOAD":
                    url =
                        `${BACKEND}/api/v1/workload/stop/${platform}`;
                    break;

                case "WORKLOAD STATUS":
                    url =
                        `${BACKEND}/api/v1/workload/status/${platform}`;
                    break;

                case "DEPLOY REPLICA":
                case "DESTROY REPLICA":
                case "REPLICATION STATUS":
                    return res.status(200).json({
                        success: false,
                        output:
                            `[NOT IMPLEMENTED] MySQL asynchronous replica actions are not wired for Docker scope: ${action}`
                    });

                default:
                    return res.status(400).json({
                        success: false,
                        error:
                            `Unknown Docker database action: ${action}`
                    });
            }

        } else if (
            domainScope === "kubernetes" ||
            // cloud clusters are Kubernetes: every database action except DEPLOY/DESTROY
            // (which build the cloud platform) runs exactly like Kubernetes scope
            (["aws", "azure", "gcp"].includes(domainScope) &&
                !["DEPLOY", "DESTROY"].includes(action))
        ) {

            switch (action) {

                case "DEPLOY":
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/deploy/${platform}`;
                    break;

                case "VALIDATE":
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/validate/${platform}`;
                    break;

                case "DESTROY":
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/destroy/${platform}`;
                    break;

                case "ASSESSMENT":
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/assessment/${platform}`;
                    break;

                case "START WORKLOAD":
                    url =
                        `${BACKEND}/api/v1/workload/start/${platform}?scope=${encodeURIComponent(domainScope)}`;
                    break;

                case "STOP WORKLOAD":
                    url =
                        `${BACKEND}/api/v1/workload/stop/${platform}?scope=${encodeURIComponent(domainScope)}`;
                    break;

                case "WORKLOAD STATUS":
                    url =
                        `${BACKEND}/api/v1/workload/status/${platform}?scope=${encodeURIComponent(domainScope)}`;
                    break;

                case "FAILOVER":
                    if (
                        (platform !== "mysql" && platform !== "postgres" && platform !== "mongodb")
                    ) {
                        return res.status(200).json({
                            success: false,
                            output:
                                `[NOT IMPLEMENTED] HA failover is wired for MySQL, PostgreSQL and MongoDB, not ${platform}.`
                        });
                    }
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/failover/${platform}?scope=${encodeURIComponent(domainScope)}`;
                    break;

                case "RECOVER":
                    if (!["mysql", "postgres", "postgresql", "mongodb", "mongo", "sybase"].includes(String(platform).toLowerCase()) || !["kubernetes", "aws", "azure", "gcp"].includes(domainScope)) {
                        return res.status(200).json({
                            success: false,
                            output:
                                `[NOT IMPLEMENTED] Cluster recovery runs on the Kubernetes scopes (kubernetes, aws, azure, gcp). ${domainScope} scope / ${platform} is not implemented.`
                        });
                    }
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/recover/${platform}?scope=${encodeURIComponent(domainScope)}`;
                    break;

                case "DEPLOY REPLICA":
                    if (platform === "mysql") {
                        url =
                            `${BACKEND}/api/v1/platforms/kubernetes/replication/deploy/mysql?scope=${encodeURIComponent(domainScope)}`;
                        break;
                    }

                    if (platform === "mongodb") {
                        url =
                            `${BACKEND}/api/v1/platforms/kubernetes/replication/deploy/mongodb?scope=${encodeURIComponent(domainScope)}`;
                        break;
                    }

                    if (platform === "postgres") {
                        url =
                            `${BACKEND}/api/v1/platforms/kubernetes/replication/deploy/postgres?scope=${encodeURIComponent(domainScope)}`;
                        break;
                    }

                    return res.status(200).json({
                        success: false,
                        output:
                            `[NOT IMPLEMENTED] Asynchronous replication is currently wired for MySQL and PostgreSQL, not ${platform}.`
                    });

                case "DESTROY REPLICA":
                    if (platform === "mysql") {
                        url =
                            `${BACKEND}/api/v1/platforms/kubernetes/replication/destroy/mysql?scope=${encodeURIComponent(domainScope)}`;
                        break;
                    }

                    return res.status(200).json({
                        success: false,
                        output:
                            `[NOT IMPLEMENTED] Replica destruction is not implemented for ${platform}.`
                    });

                case "REPLICATION STATUS":
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/replication/status/${platform}`;
                    break;

                default:
                    return res.status(400).json({
                        success: false,
                        error:
                            `Unknown Kubernetes database action: ${action}`
                    });
            }

        } else if (
            ["aws", "azure", "gcp"].includes(domainScope)
        ) {

            switch (action) {

                case "DEPLOY":
                    url =
                        `${BACKEND}/api/v1/orchestrator/deploy/${platform}?provider=${encodeURIComponent(domainScope)}`;
                    break;

                case "DESTROY":
                    url =
                        `${BACKEND}/api/v1/orchestrator/destroy/${platform}?provider=${encodeURIComponent(domainScope)}`;
                    break;

                case "VALIDATE":
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/validate/${platform}`;
                    break;

                case "ASSESSMENT":
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/assessment/${platform}`;
                    break;

                case "START WORKLOAD":
                    url =
                        `${BACKEND}/api/v1/workload/start/${platform}?scope=${domainScope}`;
                    break;

                case "STOP WORKLOAD":
                    url =
                        `${BACKEND}/api/v1/workload/stop/${platform}?scope=${domainScope}`;
                    break;

                case "WORKLOAD STATUS":
                    url =
                        `${BACKEND}/api/v1/workload/status/${platform}?scope=${domainScope}`;
                    break;

                case "DEPLOY REPLICA":
                case "DESTROY REPLICA":
                    return res.status(200).json({
                        success: false,
                        output:
                            `[NOT IMPLEMENTED] MySQL asynchronous replica actions are not wired for ${domainScope} scope: ${action}`
                    });

                default:
                    return res.status(400).json({
                        success: false,
                        error:
                            `Unknown cloud database action: ${action}`
                    });
            }

        } else {

            return res.status(400).json({
                success: false,
                error:
                    `Unsupported database scope: ${domainScope}`
            });
        }

    } else if (type === "OBSERVABILITY") {

        if (domainScope === "docker") {

            switch (action) {

                case "DEPLOY":
                    url =
                        `${BACKEND}/api/v1/platforms/docker/deploy/${platform}`;
                    break;

                case "VALIDATE":
                    url =
                        `${BACKEND}/api/v1/platforms/docker/validate/${platform}`;
                    break;

                case "DESTROY":
                    url =
                        `${BACKEND}/api/v1/platforms/docker/destroy/${platform}`;
                    break;

                default:
                    return res.status(400).json({
                        success: false,
                        error:
                            `Unknown Docker observability action: ${action}`
                    });
            }

        } else if (
            domainScope === "kubernetes"
        ) {

            switch (action) {

                case "DEPLOY":
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/deploy/${platform}?scope=${encodeURIComponent(domainScope)}`;
                    break;

                case "VALIDATE":
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/validate/${platform}?scope=${encodeURIComponent(domainScope)}`;
                    break;

                case "DESTROY":
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/destroy/${platform}?scope=${encodeURIComponent(domainScope)}`;
                    break;

                default:
                    return res.status(400).json({
                        success: false,
                        error:
                            `Unknown Kubernetes observability action: ${action}`
                    });
            }

        } else if (
            ["aws", "azure", "gcp"].includes(domainScope)
        ) {

            switch (action) {

                case "DEPLOY":
                    url =
                        `${BACKEND}/api/v1/orchestrator/deploy/${platform}?provider=${encodeURIComponent(domainScope)}`;
                    break;

                case "DESTROY":
                    url =
                        `${BACKEND}/api/v1/orchestrator/destroy/${platform}?provider=${encodeURIComponent(domainScope)}`;
                    break;

                case "VALIDATE":
                    url =
                        `${BACKEND}/api/v1/platforms/kubernetes/validate/${platform}`;
                    break;

                default:
                    return res.status(400).json({
                        success: false,
                        error:
                            `Unknown cloud observability action: ${action}`
                    });
            }

        } else {

            return res.status(400).json({
                success: false,
                error:
                    `Unsupported observability scope: ${domainScope}`
            });
        }

    } else if (type === "REGISTRATION") {

        const db = req.body.database
            ? req.body.database.toLowerCase()
            : "postgres";

        if (domainScope === "docker") {

            if (action === "REGISTER") {
                url =
                    `${BACKEND}/api/v1/registration/register/${db}/${platform}`;
            } else if (action === "UNREGISTER") {
                url =
                    `${BACKEND}/api/v1/registration/unregister/${db}/${platform}`;
            } else if (action === "VALIDATE") {
                url =
                    `${BACKEND}/api/v1/registration/validate/${db}/${platform}`;
            } else {
                return res.status(400).json({
                    success: false,
                    error:
                        `Unknown Docker registration action: ${action}`
                });
            }

        } else if (
            [
                "kubernetes",
                "aws",
                "azure",
                "gcp"
            ].includes(domainScope)
        ) {

            if (action === "REGISTER") {
                url =
                    `${BACKEND}/api/v1/registration/register/${db}/${platform}/kubernetes?scope=${encodeURIComponent(domainScope)}`;
            } else if (action === "UNREGISTER") {
                url =
                    `${BACKEND}/api/v1/registration/unregister/${db}/${platform}/kubernetes?scope=${encodeURIComponent(domainScope)}`;
            } else if (action === "VALIDATE") {   // dbplat-k8s-validate: the backend has this route for every database and tool
                url =
                    `${BACKEND}/api/v1/registration/validate/${db}/${platform}/kubernetes?scope=${encodeURIComponent(domainScope)}`;
            } else {
                return res.status(200).json({
                    success: false,
                    output:
                        `[NOT IMPLEMENTED] Unknown Kubernetes registration action: ${action} (REGISTER, UNREGISTER and VALIDATE are supported).`
                });
            }

        } else {

            return res.status(400).json({
                success: false,
                error:
                    `Unsupported registration scope: ${domainScope}`
            });
        }

    } else {

        return res.status(400).json({
            success: false,
            error:
                `Unknown execution type: ${type}`
        });
    }

    if (!url) {
        return res.status(400).json({
            success: false,
            error:
                "No backend route resolved for execution request"
        });
    }

    try {

        const isWorkloadStatus =
            action === "WORKLOAD STATUS" ||
            action === "REPLICATION STATUS";

        const response = await fetch(
            url,
            isWorkloadStatus
                ? {
                    method: "GET",
                    signal:
                        AbortSignal.timeout(20 * 60 * 1000),
                }
                : {
                    method: "POST",
                    headers: {
                        "Content-Type": "application/json",
                    },
                    body: JSON.stringify(req.body),
                    signal:
                        AbortSignal.timeout(20 * 60 * 1000),
                }
        );

        const contentType =
            response.headers.get("content-type") || "";

        if (contentType.includes("application/json")) {
            const body = await response.json();

            return res
                .status(response.status)
                .json(body);
        }

        const output = await response.text();

        return res
            .status(response.status)
            .json({
                success: response.ok,
                output,
            });

    } catch (err) {

        return res.status(502).json({
            success: false,
            error: err.message,
            output:
                `Unable to reach Go backend route: ${url}`,
        });
    }
});

app.get('/api/state', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/state`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message,
            output:
                'Unable to reach the Go backend state endpoint.'
        });
    }
});

app.post('/api/state', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/state`,
            {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json'
                },
                body: JSON.stringify(req.body)
            }
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message,
            output:
                'Unable to reach the Go backend state endpoint.'
        });
    }
});

app.get('/api/platforms', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/platforms`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message
        });
    }
});

app.get('/api/observability', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/observability`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message
        });
    }
});

app.get('/api/inventory', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/inventory`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message
        });
    }
});

app.get('/api/scope', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/scope`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message
        });
    }
});

app.get('/api/scope/options', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/scope/options`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message
        });
    }
});

app.post('/api/scope', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/api/v1/scope`,
            {
                method: 'PUT',
                headers: {
                    'Content-Type': 'application/json'
                },
                body: JSON.stringify(req.body)
            }
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            error: err.message
        });
    }
});

app.get('/health', async (req, res) => {
    try {
        const response = await fetch(
            `${BACKEND}/health`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            status: "error",
            error: err.message
        });
    }
});

app.get('/api/stats/live', async (req, res) => {
    try {
        const scope = req.query.scope || 'kubernetes';

        const response = await fetch(
            `${BACKEND}/api/v1/stats/live?scope=${encodeURIComponent(scope)}`
        );

        const body = await response.json();

        res.status(response.status).json(body);
    } catch (err) {
        res.status(502).json({
            success: false,
            error: err.message,
            stats: []
        });
    }
});


// -----------------------------------------------------------------------------
// RunShore Kubernetes Monitor — read-only inventory and telemetry endpoints.
// All kubectl calls use the canonical scope map above and an explicit context.
// -----------------------------------------------------------------------------
const MONITOR_SCOPES = new Set(["kubernetes", "aws", "azure", "gcp"]);

function monitorScope(req) {
    const scope = String(req.query.scope || "kubernetes").toLowerCase();
    if (!MONITOR_SCOPES.has(scope)) {
        throw new Error(`Unsupported Kubernetes monitor scope: ${scope}`);
    }
    const contextFlag = resolveKubectlContextFlag(scope);
    const context = contextFlag.startsWith("--context=")
        ? contextFlag.slice("--context=".length)
        : "";
    if (!context) throw new Error(`No Kubernetes context is configured for scope ${scope}`);
    return { scope, context, args: [contextFlag] };
}

function kubectlRead(args, timeout = 12000) {
    return new Promise((resolve, reject) => {
        execFile("kubectl", args, { encoding: "utf8", timeout, maxBuffer: 12 * 1024 * 1024 }, (error, stdout, stderr) => {
            if (error) {
                error.stderr = stderr;
                reject(error);
                return;
            }
            resolve(stdout);
        });
    });
}

async function monitorJson(args, timeout) {
    const output = await kubectlRead(args, timeout);
    return JSON.parse(output || "{}");
}

// dbplat-local-capacity: how full the local cluster is, for the DEPLOY warning
// ("one database and one monitoring tool at a time on local; override if you have the room").
// Read-only: kubectl get nodes/pods. Settings: shared/config/local_capacity.json.
const LOCAL_CAPACITY_DEFAULTS = {
    warn_reserved_pct: 85,
    tested_baseline: "one database and one monitoring tool at a time",
};
const LOCAL_KNOWN_NAMESPACES = {
    postgres: "PostgreSQL", mysql: "MySQL", mongodb: "MongoDB", sybase: "Sybase",
    pmm: "PMM", newrelic: "New Relic", splunk: "Splunk",
};
function localCpuMilli(value) {
    const text = String(value || "0");
    if (text.endsWith("m")) return parseFloat(text) || 0;
    return (parseFloat(text) || 0) * 1000;
}
function localMemBytes(value) {
    const match = String(value || "0").match(/^([0-9.]+)([a-zA-Z]*)$/);
    if (!match) return 0;
    const units = { "": 1, k: 1e3, K: 1e3, M: 1e6, G: 1e9, T: 1e12, Ki: 1024, Mi: 1048576, Gi: 1073741824, Ti: 1099511627776 };
    return units[match[2]] === undefined ? 0 : parseFloat(match[1]) * units[match[2]];
}
function localCapacitySummary(nodes, pods, settings) {
    let cpuAllocatable = 0, memAllocatable = 0, cpuRequested = 0, memRequested = 0;
    for (const node of nodes.items || []) {
        cpuAllocatable += localCpuMilli(node.status?.allocatable?.cpu);
        memAllocatable += localMemBytes(node.status?.allocatable?.memory);
    }
    const deployed = new Map();
    for (const pod of pods.items || []) {
        const phase = pod.status?.phase;
        if (phase !== "Running" && phase !== "Pending") continue;
        for (const container of pod.spec?.containers || []) {
            cpuRequested += localCpuMilli(container.resources?.requests?.cpu);
            memRequested += localMemBytes(container.resources?.requests?.memory);
        }
        const namespace = String(pod.metadata?.namespace || "");
        if (LOCAL_KNOWN_NAMESPACES[namespace]) deployed.set(namespace, LOCAL_KNOWN_NAMESPACES[namespace]);
    }
    const pct = (part, whole) => (whole > 0 ? Math.round((part / whole) * 100) : 0);
    return {
        success: true,
        cpu_allocatable_m: Math.round(cpuAllocatable),
        cpu_requested_m: Math.round(cpuRequested),
        mem_allocatable_b: Math.round(memAllocatable),
        mem_requested_b: Math.round(memRequested),
        cpu_pct: pct(cpuRequested, cpuAllocatable),
        mem_pct: pct(memRequested, memAllocatable),
        deployed: [...deployed].map(([id, name]) => ({ id, name })),
        warn_reserved_pct: Number(settings.warn_reserved_pct) || LOCAL_CAPACITY_DEFAULTS.warn_reserved_pct,
        tested_baseline: String(settings.tested_baseline || LOCAL_CAPACITY_DEFAULTS.tested_baseline),
    };
}
async function readLocalCapacitySettings() {
    try {
        const fsModule = await import("fs");
        const file = path.join(__dirname, "..", "..", "..", "..", "shared", "config", "local_capacity.json");
        return { ...LOCAL_CAPACITY_DEFAULTS, ...JSON.parse(await fsModule.promises.readFile(file, "utf8")) };
    } catch {
        return { ...LOCAL_CAPACITY_DEFAULTS };
    }
}
app.get("/api/kubernetes/capacity", async (req, res) => {
    try {
        if (String(req.query.scope || "kubernetes").toLowerCase() !== "kubernetes") {
            return res.status(400).json({ success: false, error: "capacity is reported for the local kubernetes scope only" });
        }
        const { args } = monitorScope({ query: { scope: "kubernetes" } });
        const [nodes, pods, settings] = await Promise.all([
            monitorJson([...args, "get", "nodes", "-o", "json"], 10000),
            monitorJson([...args, "get", "pods", "-A", "-o", "json"], 10000),
            readLocalCapacitySettings(),
        ]);
        res.json(localCapacitySummary(nodes, pods, settings));
    } catch (err) {
        res.status(502).json({ success: false, error: String(err.message || err).slice(0, 300) });
    }
});
// Records each "Deploy anyway" so Ask AI can explain later resource failures.
app.post("/api/kubernetes/capacity/override", async (req, res) => {
    try {
        const body = req.body || {};
        const clip = (value) => String(value ?? "").replace(/[^\w .,%/()-]/g, "").slice(0, 80);
        const entry = {
            time: new Date().toISOString(),
            event: "local_deploy_override",
            target: clip(body.target),
            action: clip(body.action),
            scope: "kubernetes",
            already_deployed: Array.isArray(body.already_deployed) ? body.already_deployed.slice(0, 10).map(clip) : [],
            cpu_reserved_pct: Number(body.cpu_pct) || 0,
            mem_reserved_pct: Number(body.mem_pct) || 0,
        };
        const fsModule = await import("fs");
        const dir = path.join(__dirname, "..", "..", "..", "..", "runtime", "logs", "platform");
        await fsModule.promises.mkdir(dir, { recursive: true });
        await fsModule.promises.appendFile(path.join(dir, "local_capacity_overrides.jsonl"), JSON.stringify(entry) + "\n");
        res.json({ success: true });
    } catch (err) {
        res.status(500).json({ success: false, error: String(err.message || err).slice(0, 300) });
    }
});
// end dbplat-local-capacity

app.get("/kubernetes-monitor", (req, res) => {
    res.sendFile(path.join(__dirname, "..", "..", "public", "kubernetes-monitor.html"));
});

app.get("/api/kubernetes/monitor/status", async (req, res) => {
    try {
        const target = monitorScope(req);
        const raw = await kubectlRead([...target.args, "cluster-info"], 10000);
        res.json({ ok: true, scope: target.scope, context: target.context, message: raw.trim(), checkedAt: new Date().toISOString() });
    } catch (err) {
        res.status(502).json({ ok: false, error: err.message, stderr: err.stderr || "" });
    }
});

app.get("/api/kubernetes/monitor/data", async (req, res) => {
    try {
        const target = monitorScope(req);
        const base = target.args;
        const calls = await Promise.allSettled([
            monitorJson([...base, "get", "nodes", "-o", "json"]),
            monitorJson([...base, "get", "pods", "-A", "-o", "json"]),
            monitorJson([...base, "get", "events", "-A", "--sort-by=.lastTimestamp", "-o", "json"]),
            kubectlRead([...base, "top", "nodes"], 10000),
            kubectlRead([...base, "top", "pods", "-A", "--sort-by=memory"], 10000),
        ]);
        const value = (i, fallback) => calls[i].status === "fulfilled" ? calls[i].value : fallback;
        const errors = calls.flatMap((c, i) => c.status === "rejected" ? [{ section: ["nodes", "pods", "events", "nodeMetrics", "podMetrics"][i], error: c.reason.message }] : []);
        res.json({
            ok: true, scope: target.scope, context: target.context, checkedAt: new Date().toISOString(),
            nodes: value(0, { items: [] }).items || [],
            pods: value(1, { items: [] }).items || [],
            events: value(2, { items: [] }).items || [],
            nodeMetrics: value(3, "Metrics unavailable"),
            podMetrics: value(4, "Metrics unavailable"),
            errors,
        });
    } catch (err) {
        res.status(502).json({ ok: false, error: err.message, stderr: err.stderr || "" });
    }
});

app.get("/api/kubernetes/monitor/logs", async (req, res) => {
    try {
        const target = monitorScope(req);
        const namespace = String(req.query.namespace || "default");
        const pod = String(req.query.pod || "");
        const container = String(req.query.container || "");
        if (!pod || !/^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$/.test(namespace) || !/^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$/.test(pod)) {
            return res.status(400).json({ error: "A valid namespace and pod are required" });
        }
        const args = [...target.args, "logs", "-n", namespace, pod, "--tail=250", "--timestamps=true"];
        if (container) args.push("-c", container);
        const logs = await kubectlRead(args, 12000);
        res.json({ ok: true, scope: target.scope, context: target.context, namespace, pod, container, logs, checkedAt: new Date().toISOString() });
    } catch (err) {
        res.status(502).json({ ok: false, error: err.message, stderr: err.stderr || "" });
    }
});

// ---------------------------------------------------------------------------------------------
// dbplat-workload-monitor: the WORKLOADS window (same pattern as the Kubernetes monitor).
//   GET /workload-monitor                  the page (public/workload-monitor.html)
//   GET /api/workloads/monitor/data?scope= everything about the running workloads, read only:
//     processes on this machine, workload pods and their CPU / memory, each database's members,
//     roles, primary and replication lag, the workload's own figures for the last 10 minutes,
//     the last 60 log lines, recent FAILOVER / REPLICATION / PITR runs, tests running now and the
//     latest Insights findings. Passwords on command lines and in logs are replaced by <hidden>.
// ---------------------------------------------------------------------------------------------
const WM_DBS = {
    postgres: { name: "PostgreSQL", ns: "postgres", tool: "pgbench", target: "platform-postgres-rw (always the current primary)" },
    mysql: { name: "MySQL", ns: "mysql", tool: "sysbench", target: "pxc-db-haproxy (routes to a healthy PXC node)" },
    mongodb: { name: "MongoDB", ns: "mongodb", tool: "YCSB", target: "the replica set (the driver follows the primary)" },
    sybase: { name: "Sybase ASE", ns: "sybase", tool: "runner", target: "the single ASE instance" },
};
const WM_PROC = /pgbench|sysbench|ycsb|pyscmd|workload/i;
const WM_POD = /sysbench|ycsb|workload|runner/i;

function wmMask(s) {
    return String(s || "")
        .replace(/((?:password|passwd|pgpassword|token|secret|_key)[A-Za-z_]*"?\s*[=:]\s*"?)[^\s",$]+/gi, "$1<hidden>")
        .replace(/(:\/\/[^:/@\s]+:)[^@\s]+@/g, "$1<hidden>@");
}

function wmRun(cmd, args, timeout = 8000) {
    return new Promise((resolve, reject) => {
        execFile(cmd, args, { timeout, maxBuffer: 8 * 1024 * 1024 }, (err, stdout, stderr) =>
            err ? reject(Object.assign(err, { stderr })) : resolve(stdout));
    });
}

function wmTail(file, n) {
    try {
        const st = fs.statSync(file);
        const fd = fs.openSync(file, "r");
        const len = Math.min(st.size, 256 * 1024);
        const buf = Buffer.alloc(len);
        fs.readSync(fd, buf, 0, len, st.size - len);
        fs.closeSync(fd);
        return { lines: buf.toString("utf8").split("\n").filter(Boolean).slice(-n), written: st.mtimeMs / 1000 };
    } catch {
        return { lines: [], written: null };
    }
}

// one sample per progress line: [epoch seconds, ops/s, latency ms, errors]
function wmSample(db, line, stamp) {
    const n = (re) => { const m = line.match(re); return m ? Number(m[1]) : null; };
    if (db === "postgres") {
        const t = n(/^progress:\s*([0-9]{9,}(?:\.[0-9]+)?)\s*s/);
        const ops = n(/,\s*([0-9.]+)\s*tps/);
        return t && ops != null ? [t, ops, n(/lat\s*([0-9.]+)\s*ms/), n(/([0-9]+)\s*failed/)] : null;
    }
    if (!stamp) return null;
    if (db === "mysql" && line.includes("tps:")) return [stamp, n(/tps:\s*([0-9.]+)/), n(/lat \(ms,95%\):\s*([0-9.]+)/), n(/err\/s:\s*([0-9.]+)/)];
    if (db === "mongodb" && /current ops\/sec/.test(line)) {
        const us = n(/Average=([0-9.]+)/);
        return [stamp, n(/([0-9.]+)\s*current ops\/sec/), us == null ? null : us / 1000, null];
    }
    const ops = n(/([0-9.]+)\s*(?:ops\/s|ops\/sec|tps)\b/i);
    return ops == null ? null : [stamp, ops, n(/lat(?:ency)?[^0-9]{0,12}([0-9.]+)\s*ms/i), null];
}

function wmLedger(scope) {
    const out = {};
    const { lines } = wmTail(path.join(REPO_ROOT, "runtime/results/results.jsonl"), 4000);
    for (const l of lines) {
        let r; try { r = JSON.parse(l); } catch { continue; }
        if (r.check !== "OVERALL" || r.scope !== scope || !WM_DBS[r.database]) continue;
        if (!/FAILOVER|REPLICATION|PITR/i.test(r.test || "")) continue;
        (out[r.database] = out[r.database] || []).push({ test: r.test, outcome: r.outcome, start: r.start || r.end, end: r.end, duration_s: r.duration_s, run_id: r.run_id });
    }
    for (const k of Object.keys(out)) out[k] = out[k].sort((a, b) => (b.end || 0) - (a.end || 0)).slice(0, 8);
    return out;
}

function wmInsights(scope, db) {
    try {
        const dir = path.join(REPO_ROOT, "runtime/evidence/insights", scope);
        const f = fs.readdirSync(dir).filter((x) => x.startsWith(`workload-insights-${db}-`) && x.endsWith(".json")).sort().pop();
        if (!f) return null;
        const j = JSON.parse(fs.readFileSync(path.join(dir, f), "utf8"));
        return { file: `runtime/evidence/insights/${scope}/${f.replace(/\.json$/, ".md")}`, generated: j.generated, findings: j.findings || [] };
    } catch {
        return null;
    }
}

function wmTop(text) {
    const m = {};
    String(text || "").split("\n").slice(1).forEach((l) => {
        const [ns, pod, cpu, mem] = l.trim().split(/\s+/);
        if (pod) m[`${ns}/${pod}`] = { cpu, mem };
    });
    return m;
}

async function wmProcesses() {
    const raw = await wmRun("ps", ["-axo", "pid=,ppid=,etime=,pcpu=,rss=,lstart=,command="], 6000);
    return raw.split("\n").filter((l) => WM_PROC.test(l) && !/workload-monitor|ps -axo/.test(l)).map((l) => {
        const p = l.trim().split(/\s+/);
        const full = p.slice(10).join(" ");
        const command = wmMask(full.length > 400 ? full.slice(0, 400) + " …" : full);
        const db = Object.keys(WM_DBS).find((d) => command.includes(`/${d}/`) || (d === "postgres" && /pgbench/.test(command)) || (d === "mysql" && /sysbench/.test(command)) || (d === "mongodb" && /ycsb/i.test(command)) || (d === "sybase" && /pyscmd/.test(command))) || null;
        return { pid: Number(p[0]), ppid: Number(p[1]), elapsed: p[2], cpu: Number(p[3]), mem_mb: Math.round(Number(p[4]) / 1024), started: p.slice(5, 10).join(" "), command, db };
    });
}

let wmCache = { at: 0, key: "", promise: null };

async function wmCollect(req) {
    const target = monitorScope(req);
    const base = target.args;
    const scope = target.scope;
    const errors = [];
    const safe = async (section, fn, fallback) => { try { return await fn(); } catch (e) { errors.push({ section, error: String(e.message || e).split("\n")[0] }); return fallback; } };
    const missing = new Set();   // an operator that is not installed = that database is not deployed (not an error)
    const crd = (db, args) => monitorJson(args).catch((e) => {
        if (/resource type|NotFound|not found|no matches for kind/i.test(String(e.message || "") + String(e.stderr || ""))) { missing.add(db); return { items: [] }; }
        throw e;
    });
    const [procs, pods, top, cnpg, pxc, psmdb] = await Promise.all([
        safe("processes", wmProcesses, []),
        safe("pods", () => monitorJson([...base, "get", "pods", "-A", "-o", "json"]), { items: [] }),
        safe("podMetrics", () => kubectlRead([...base, "top", "pods", "-A"], 10000), ""),
        safe("postgres cluster", () => crd("postgres", [...base, "get", "clusters.postgresql.cnpg.io", "-n", "postgres", "-o", "json"]), { items: [] }),
        safe("mysql cluster", () => crd("mysql", [...base, "get", "pxc", "-n", "mysql", "-o", "json"]), { items: [] }),
        safe("mongodb cluster", () => crd("mongodb", [...base, "get", "psmdb", "-n", "mongodb", "-o", "json"]), { items: [] }),
    ]);
    const metrics = wmTop(top);
    const now = Date.now() / 1000;
    const ledger = wmLedger(scope);
    const podRow = (p) => {
        const cs = p.status?.containerStatuses || [];
        const key = `${p.metadata.namespace}/${p.metadata.name}`;
        const L = p.metadata.labels || {};
        return {
            namespace: p.metadata.namespace, name: p.metadata.name, phase: p.status?.phase,
            ready: `${cs.filter((c) => c.ready).length}/${cs.length}`,
            restarts: cs.reduce((a, c) => a + (c.restartCount || 0), 0),
            lastRestart: cs.map((c) => c.lastState?.terminated?.finishedAt).filter(Boolean).sort().pop() || null,
            node: p.spec?.nodeName, started: p.status?.startTime,
            role: L["cnpg.io/instanceRole"] || L.role || L["app.kubernetes.io/component"] || null,
            cpu: metrics[key]?.cpu || null, mem: metrics[key]?.mem || null,
        };
    };
    const allPods = (pods.items || []).filter((p) => p.status?.phase !== "Succeeded").map(podRow);
    const out = {};
    for (const [db, d] of Object.entries(WM_DBS)) {
        const wpods = allPods.filter((p) => WM_POD.test(p.name) && (p.namespace === d.ns || p.name.includes(db)));
        const members = allPods.filter((p) => p.namespace === d.ns && !WM_POD.test(p.name) && !/backup|restore|pitr|job/i.test(p.name));
        let lines = [], written = null, samples = [];
        if (db === "postgres" || db === "sybase") {
            ({ lines, written } = wmTail(path.join(REPO_ROOT, `runtime/logs/platform/workload_platform_${db}_kubernetes.log`), 400));
            samples = lines.map((l) => wmSample(db, l, null)).filter(Boolean);
        } else if (wpods.length) {
            const p = wpods[0];
            const raw = await safe(`${db} workload log`, () => kubectlRead([...base, "logs", "-n", p.namespace, p.name, "--timestamps=true", "--since=15m", "--tail=400"], 10000), "");
            lines = raw.split("\n").filter(Boolean).map((l) => {
                const i = l.indexOf(" ");
                const t = Date.parse(l.slice(0, i)) / 1000;
                const s = wmSample(db, l.slice(i + 1), Number.isFinite(t) ? t : null);
                if (s) samples.push(s);
                return l;
            });
            written = samples.length ? samples[samples.length - 1][0] : null;
        }
        samples = samples.filter((s) => s[0] >= now - 600);
        const reconnects = lines.filter((l) => /pgbench stopped|reconnect/i.test(l)).slice(-10).map(wmMask);
        const cluster = db === "postgres" ? (() => { const s = (cnpg.items || [])[0]?.status || {}; return { kind: "CloudNativePG", phase: s.phase, primary: s.currentPrimary, primarySince: s.currentPrimaryTimestamp, instances: s.instances, ready: s.readyInstances }; })()
            : db === "mysql" ? (() => { const s = (pxc.items || [])[0]?.status || {}; return { kind: "Percona XtraDB Cluster", phase: s.state, pxc: s.pxc ? `${s.pxc.ready}/${s.pxc.size} ready` : null, haproxy: s.haproxy ? `${s.haproxy.ready}/${s.haproxy.size} ready` : null }; })()
            : db === "mongodb" ? (() => { const s = (psmdb.items || [])[0]?.status || {}; return { kind: "Percona Server for MongoDB", phase: s.state, replsets: Object.entries(s.replsets || {}).map(([k, v]) => `${k}: ${v.ready}/${v.size} ready`).join(", ") || null }; })()
            : { kind: "single instance", phase: members.length ? members[0].phase : null };
        if (missing.has(db)) cluster.notDeployed = true;
        out[db] = {
            name: d.name, tool: d.tool, target: d.target, namespace: d.ns,
            running: samples.length ? now - samples[samples.length - 1][0] < 45 : wpods.some((p) => p.phase === "Running") || procs.some((p) => p.db === db && /start\.sh|pgbench|pyscmd/.test(p.command)),
            lastSample: samples.length ? samples[samples.length - 1] : null, logWritten: written,
            samples, reconnects, log: lines.slice(-60).map(wmMask),
            processes: procs.filter((p) => p.db === db), pods: wpods, members, cluster,
            testsNow: procs.filter((p) => new RegExp(`db-platform/${db}/(failover|replication|pitr|assessment)/`).test(p.command)).map((p) => p.command.match(/(failover|replication|pitr|assessment)/)[1].toUpperCase()),
            tests: ledger[db] || [], insights: wmInsights(scope, db),
        };
    }
    if (out.postgres.cluster.primary) {   // PostgreSQL replication and connections, read on the primary (local login, no password)
        const sql = "select 'R', application_name, coalesce(client_addr::text,''), state, sync_state, coalesce(extract(epoch from replay_lag)::numeric(10,3)::text,''), coalesce(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)::bigint::text,'') from pg_stat_replication "
            + "union all select 'C', coalesce(nullif(application_name,''),'(none)'), datname, state, '', count(*)::text, '' from pg_stat_activity where datname is not null group by 2,3,4 order by 1,2";
        const raw = await safe("postgres replication", () => kubectlRead([...base, "exec", "-n", "postgres", out.postgres.cluster.primary, "-c", "postgres", "--", "psql", "-U", "postgres", "-At", "-F", "|", "-c", sql], 10000), "");
        const rows = raw.split("\n").filter(Boolean).map((l) => l.split("|"));
        out.postgres.replication = rows.filter((r) => r[0] === "R").map((r) => ({ replica: r[1], address: r[2], state: r[3], sync: r[4], replay_lag_s: r[5] === "" ? null : Number(r[5]), behind_bytes: r[6] === "" ? null : Number(r[6]) }));
        out.postgres.connections = rows.filter((r) => r[0] === "C").map((r) => ({ application: r[1], database: r[2], state: r[3], count: Number(r[5]) }));
    }
    return { ok: true, scope, context: target.context, checkedAt: new Date().toISOString(), databases: out, errors };
}

app.get("/workload-monitor", (req, res) => {
    res.sendFile(path.join(__dirname, "..", "..", "public", "workload-monitor.html"));
});

app.get("/api/workloads/monitor/data", async (req, res) => {
    try {
        const key = String(req.query.scope || "");
        if (!wmCache.promise || wmCache.key !== key || Date.now() - wmCache.at > 3000) {
            wmCache = { at: Date.now(), key, promise: wmCollect(req) };
        }
        res.json(await wmCache.promise);
    } catch (err) {
        wmCache.promise = null;
        res.status(502).json({ ok: false, error: err.message, stderr: err.stderr || "" });
    }
});
// Processes INSIDE the cluster (dbplat-workload-procs): the workloads run in pods, not on this
// machine. For one database: every running pod in its namespace (instances, proxies, workload
// pods), read with `ps` inside the pod, or /proc when the image has no ps. Read only.
const WM_PS = 'if ps -eo pid=,ppid=,etime=,pcpu=,rss=,args= 2>/dev/null; then :; else for d in /proc/[0-9]*; do p=${d#/proc/}; c=$(tr "\\000" " " < "$d/cmdline" 2>/dev/null); [ -n "$c" ] || continue; set -- $(cat "$d/stat" 2>/dev/null); echo "$p $4 - - - $c"; done; fi';
const WM_WORK = /pgbench|sysbench|ycsb|java .*site\.ycsb|runner|appuser|walsender|walreceiver|replication|wsrep|garbd|mongod .*--replSet/i;
let wmProcCache = {};

async function wmCollectProcs(req, db) {
    const target = monitorScope(req);
    const base = target.args;
    const d = WM_DBS[db];
    const pods = await monitorJson([...base, "get", "pods", "-n", d.ns, "-o", "json"]).catch(() => ({ items: [] }));
    const running = (pods.items || []).filter((p) => p.status?.phase === "Running" && !/backup|restore|pitr|job/i.test(p.metadata.name)).slice(0, 10);
    const readPod = async (p) => {
        const name = p.metadata.name;
        const container = p.spec?.containers?.[0]?.name || "";
        const L = p.metadata.labels || {};
        const role = L["cnpg.io/instanceRole"] || L.role || L["app.kubernetes.io/component"] || (WM_POD.test(name) ? "workload" : "");
        try {
            const raw = await kubectlRead([...base, "exec", "-n", d.ns, name, ...(container ? ["-c", container] : []), "--", "sh", "-c", WM_PS], 9000);
            const procs = raw.split("\n").map((l) => l.trim()).filter(Boolean).map((l) => {
                const f = l.split(/\s+/);
                const args = f.slice(5).join(" ");
                return { pid: Number(f[0]), ppid: Number(f[1]), elapsed: f[2] === "-" ? "" : f[2], cpu: f[3] === "-" ? null : Number(f[3]),
                         mem_mb: f[4] === "-" ? null : Math.round(Number(f[4]) / 1024), command: wmMask(args.length > 300 ? args.slice(0, 300) + " …" : args) };
            }).filter((x) => x.pid && x.command && !/^(ps -eo|sh -c if ps -eo|\/pause)/.test(x.command) && !x.command.includes("pid=,ppid=,etime="));
            procs.forEach((x) => { x.workload = WM_WORK.test(x.command); });
            return { pod: name, container, role, procs, how: raw.includes(" - - - ") ? "/proc (no ps in this image)" : "ps" };
        } catch (e) {
            return { pod: name, container, role, procs: [], error: String(e.stderr || e.message || e).split("\n")[0].slice(0, 200) };
        }
    };
    const out = [];   // dbplat-workload-procs-steady: at most 4 kubectl exec at a time
    for (let i = 0; i < running.length; i += 4) out.push(...await Promise.all(running.slice(i, i + 4).map(readPod)));
    return { ok: true, scope: target.scope, db, namespace: d.ns, checkedAt: new Date().toISOString(), pods: out,
             notRunning: (pods.items || []).filter((p) => p.status?.phase !== "Running" && p.status?.phase !== "Succeeded").map((p) => ({ pod: p.metadata.name, phase: p.status?.phase })) };
}

app.get("/api/workloads/monitor/procs", async (req, res) => {
    const db = String(req.query.db || "");
    if (!WM_DBS[db]) return res.status(400).json({ ok: false, error: "db must be postgres, mysql, mongodb or sybase" });
    try {
        const key = `${req.query.scope || ""}|${db}`;
        const c = wmProcCache[key];
        if (!c || Date.now() - c.at > 8000) wmProcCache[key] = { at: Date.now(), promise: wmCollectProcs(req, db) };
        res.json(await wmProcCache[key].promise);
    } catch (err) {
        delete wmProcCache[`${req.query.scope || ""}|${db}`];
        res.status(502).json({ ok: false, error: err.message });
    }
});
// --------------------------------------------------------------------- end dbplat-workload-monitor

// --------------------------------------------------------------------- dbplat-workload-report-page
// The Workload Report window (public/workload-report.html). Reads the report data
// (runtime/evidence/reports/<scope>/<db>/<run>/report.json + ai.json) and the saved workload runs
// (runtime/evidence/workload/...). Builds the data / asks for the AI assessment by running the
// platform's own read-only scripts. Every input is checked against a fixed list or pattern.
const WR_SCOPES = ["kubernetes", "aws", "azure", "gcp", "docker"];
const WR_DBS = ["mysql", "postgres", "mongodb", "sybase"];
const WR_RUN = /^\d{8}_\d{6}$/;
const WR_IMG = /\.(png|jpe?g)$/i;

function wrArgs(req) {
    const scope = String(req.query.scope || "").toLowerCase();
    const db = String(req.query.db || "").toLowerCase();
    const run = String(req.query.run || "");
    if (!WR_SCOPES.includes(scope)) throw new Error("scope must be one of " + WR_SCOPES.join(", "));
    if (req.query.db !== undefined && !WR_DBS.includes(db)) throw new Error("db must be one of " + WR_DBS.join(", "));
    if (req.query.run !== undefined && !WR_RUN.test(run)) throw new Error("run must look like YYYYmmdd_HHMMSS");
    return { scope, db, run };
}

function wrDirs(base) {
    try { return fs.readdirSync(base).filter((x) => WR_RUN.test(x)); } catch { return []; }
}

function wrHistoricalDir(scope, db) {
    if (scope !== "kubernetes") return null;          // local material stays with the local scope
    const root = path.join(REPO_ROOT, "docs/demos/story/kubernetes");
    try {
        const d = fs.readdirSync(root).filter((x) => new RegExp(`^\\d+-deploy[-_]${db}$`).test(x)).sort()[0];
        return d ? path.join(root, d) : null;
    } catch { return null; }
}

function wrHistorical(scope, db) {
    const dir = wrHistoricalDir(scope, db);
    if (!dir) return [];
    try {
        return fs.readdirSync(dir).filter((x) => WR_IMG.test(x)).map((name) => {
            const st = fs.statSync(path.join(dir, name));
            return { name, t: st.mtimeMs, captured: new Date(st.mtimeMs).toISOString().slice(0, 16).replace("T", " ") };
        }).sort((a, b) => a.t - b.t);                    // capture order
    } catch { return []; }
}

function wrRunScript(script, args, timeoutMs) {
    return new Promise((resolve) => {
        execFile("python3", ["-I", path.join(REPO_ROOT, "platform/lib", script), ...args],
            { cwd: REPO_ROOT, timeout: timeoutMs, maxBuffer: 8 * 1024 * 1024, env: { ...process.env, ROOT_DIR: REPO_ROOT } },
            (err, stdout, stderr) => resolve({ ok: !err, code: err ? (err.code ?? 1) : 0, output: String(stdout || "") + String(stderr || "") }));
    });
}

app.get("/workload-report", (req, res) => {
    res.sendFile(path.join(__dirname, "..", "..", "public", "workload-report.html"));
});

app.get("/api/reports/list", (req, res) => {
    try {
        const { scope } = wrArgs({ query: { scope: req.query.scope } });
        const runs = [];
        for (const db of WR_DBS) {
            const wl = path.join(REPO_ROOT, "runtime/evidence/workload", scope, db);
            const rp = path.join(REPO_ROOT, "runtime/evidence/reports", scope, db);
            const ids = new Set([...wrDirs(wl), ...wrDirs(rp)]);
            for (const run of ids) runs.push({
                db, run,
                evidence: fs.existsSync(path.join(wl, run, "run.json")),
                report: fs.existsSync(path.join(rp, run, "report.json")),
                ai: fs.existsSync(path.join(rp, run, "ai.json")),
            });
        }
        runs.sort((a, b) => (b.run.localeCompare(a.run)) || a.db.localeCompare(b.db));
        res.json({ ok: true, scope, runs });
    } catch (err) {
        res.status(400).json({ ok: false, error: err.message });
    }
});

app.get("/api/reports/data", (req, res) => {
    try {
        const { scope, db, run } = wrArgs(req);
        const dir = path.join(REPO_ROOT, "runtime/evidence/reports", scope, db, run);
        const raw = fs.readFileSync(path.join(dir, "report.json"));
        const report = JSON.parse(raw.toString("utf8"));
        report._sha256 = wrCreateHash("sha256").update(raw).digest("hex");
        let ai = null;
        try { ai = JSON.parse(fs.readFileSync(path.join(dir, "ai.json"), "utf8")); } catch { ai = null; }
        res.json({ ok: true, report, ai, historical: wrHistorical(scope, db).map(({ name, captured }) => ({ name, captured })) });
    } catch (err) {
        res.status(/ENOENT/.test(String(err.message)) ? 404 : 400).json({ ok: false, error: /ENOENT/.test(String(err.message)) ? "no report data for this run yet" : err.message });
    }
});

app.get("/api/reports/historical-image", (req, res) => {
    try {
        const { scope, db } = wrArgs(req);
        const name = String(req.query.name || "");
        const dir = wrHistoricalDir(scope, db);
        if (!dir || !WR_IMG.test(name) || name.includes("/") || name.includes("\\") || !fs.readdirSync(dir).includes(name)) {
            return res.status(404).json({ ok: false, error: "not found" });
        }
        res.sendFile(path.join(dir, name));
    } catch (err) {
        res.status(400).json({ ok: false, error: err.message });
    }
});

const wrBusy = new Set();
for (const [action, script, timeoutMs, extra] of [["build", "workload_report.py", 300000, []], ["assess", "workload_assessment.py", 180000, []]]) {
    app.post(`/api/reports/${action}`, async (req, res) => {
        let a;
        try { a = wrArgs(req); } catch (err) { return res.status(400).json({ ok: false, error: err.message }); }
        if (!a.db || !a.run) return res.status(400).json({ ok: false, error: "db and run are required" });
        const key = `${action}|${a.scope}|${a.db}|${a.run}`;
        if (wrBusy.has(key)) return res.status(409).json({ ok: false, error: "already in progress for this run" });
        wrBusy.add(key);
        try {
            const r = await wrRunScript(script, [a.db, a.scope, "--run", a.run, ...extra], timeoutMs);
            res.status(r.ok ? 200 : 500).json({ ok: r.ok, output: r.output.slice(-6000), error: r.ok ? undefined : (r.output.trim().split("\n").pop() || "failed") });
        } finally {
            wrBusy.delete(key);
        }
    });
}
// --------------------------------------------------------------------- end dbplat-workload-report-page

// --------------------------------------------------------------------- dbplat-diagnostics-evidence
// DIAGNOSTICS also saves what it collected as evidence, so Ask AI can read the live state it showed
// (pods, events, container restarts, current and previous container logs). Values that look like
// passwords, tokens or credentials in connection strings are masked before saving.
function dgMask(text) {
    return String(text || "")
        .replace(/((pass(word|wd)?|secret|token|api[_-]?key|authorization|bearer|x-api-key)[A-Za-z0-9_-]*["']?\s*[:=]\s*["']?)[^\s,"'}]+/gi, "$1****")
        .replace(/((mongodb(\+srv)?|postgres(ql)?|mysql|redis|amqp):\/\/)[^@\s/]+@/gi, "$1****@")
        .replace(/(sk-ant-)[A-Za-z0-9_-]+/g, "$1****")
        .replace(/NRAK-[A-Za-z0-9]+/g, "NRAK-****");
}

function dgSave(scope, database, namespace, context, pods, text) {
    try {
        const db = { POSTGRESQL: "postgres", POSTGRES: "postgres", MYSQL: "mysql", MONGODB: "mongodb", SYBASE: "sybase" }[String(database).toUpperCase()];
        if (!db || !/^[a-z]+$/.test(String(scope))) return null;
        const d = new Date(), p = (n) => String(n).padStart(2, "0");
        const stamp = `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}_${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}`;
        const rel = `runtime/evidence/diagnostics/${scope}/diagnostics-${db}-${stamp}.txt`;
        const header = [
            `# RunShore DIAGNOSTICS -- ${db} on ${scope}`,
            `# captured: ${d.toISOString()} (local ${d.toString()})`,
            `# context: ${context || "-"}   namespace: ${namespace}   pods: ${pods.length ? pods.join(", ") : "none"}`,
            "# read-only kubectl output, as shown in the DIAGNOSTICS window; secret-looking values masked",
            "",
        ].join("\n");
        fs.mkdirSync(path.join(REPO_ROOT, path.dirname(rel)), { recursive: true });
        fs.writeFileSync(path.join(REPO_ROOT, rel), header + dgMask(text) + "\n", { mode: 0o644 });
        return rel;
    } catch (err) {
        console.log(`[DIAGNOSTICS] could not save evidence: ${err.message}`);
        return null;
    }
}
// --------------------------------------------------------------------- end dbplat-diagnostics-evidence

// dbplat-host-indicator: which machine / repo answers this UI.
// MAC (macOS), LINUX (VM when the hostname is a Lima VM), WINDOWS WSL2 (Linux kernel built by Microsoft).
function dbplatHostInfo() {
    let kind = process.platform === "darwin" ? "MAC" : process.platform === "linux" ? "LINUX" : process.platform.toUpperCase();
    let detail = "";
    const hostname = os.hostname();
    if (process.platform === "linux") {
        let version = "";
        try { version = fs.readFileSync("/proc/version", "utf8").toLowerCase(); } catch { /* not readable */ }
        if (version.includes("microsoft") || process.env.WSL_DISTRO_NAME) {
            kind = "WINDOWS";
            detail = "WSL2";
        } else if (hostname.startsWith("lima-")) {
            detail = "VM";
        }
    }
    let branch = "";
    try {
        branch = dbplatExecFileSync("git", ["-C", REPO_ROOT, "rev-parse", "--abbrev-ref", "HEAD"], { encoding: "utf8", timeout: 3000, stdio: ["ignore", "pipe", "ignore"] }).trim();
    } catch { /* not a git clone */ }
    return { kind, detail, hostname, branch, repo: REPO_ROOT };
}

app.get('/api/host', (req, res) => {
    res.json({ success: true, ...dbplatHostInfo() });
});

const PORT = 9999;

app.listen(PORT, () => {
    console.log(
        `Platform workstation proxy listening on :${PORT}`
    );
});
