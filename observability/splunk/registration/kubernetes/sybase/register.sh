#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Sybase -> Splunk registration (Kubernetes)
#
# Injects a Fluent Bit sidecar container (sybase-splunk-collector) into the
# existing platform-sybase Deployment. The sidecar waits for ASE's
# dataserver process to be up, then tails SYBASE.log/SYBASE_JS.log from the
# shared-logs emptyDir volume (already mounted by the main sybase
# container) and forwards to Splunk HEC.
#
# This spec was reconstructed directly from the container already proven
# running on the live cluster (kubectl get deployment ... -o jsonpath),
# not guessed -- register.sh converges the Deployment to exactly this
# state, idempotently, via a strategic-merge patch (updates the container
# by name in place; does not duplicate or reorder existing containers).
#
# Requires:
#   - platform-sybase Deployment already has the shared-logs emptyDir
#     volume and the sybase-fluentbit-config ConfigMap volume (both
#     already present -- this script does not add volumes).
#   - The main sybase container already writes ASE's logs into
#     /shared-logs (already the case -- this script does not modify the
#     main container).
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

###############################################################################
# Usage
###############################################################################

usage() {
    cat <<'HELP'
Usage: register.sh [-h|--help]

Registers the Sybase ASE deployment (namespace: sybase, deployment:
platform-sybase) into Splunk by converging a Fluent Bit sidecar
container (sybase-splunk-collector) onto the Deployment.

No arguments are required.

Options:
  -h, --help    Show this help and exit.
HELP
}

for arg in "$@"; do
    case "${arg}" in
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "[ERROR] Unknown argument: ${arg}" >&2
            echo "Add -h for usage" >&2
            exit 1
            ;;
    esac
done

###############################################################################
# Environment
###############################################################################

[ -f "${ROOT_DIR}/shared/env/platform.env" ] && \
    source "${ROOT_DIR}/shared/env/platform.env"

[ -f "${ROOT_DIR}/shared/env/splunk.env" ] && \
    source "${ROOT_DIR}/shared/env/splunk.env"

# shellcheck disable=SC1091
source "${ROOT_DIR}/observability/splunk/lib/ensure_splunk_hec_token.sh"

###############################################################################
# Runtime configuration
###############################################################################

SYBASE_NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
SYBASE_DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"

COLLECTOR_CONTAINER="${SYBASE_COLLECTOR_CONTAINER:-sybase-splunk-collector}"
COLLECTOR_IMAGE="${SYBASE_COLLECTOR_IMAGE:-percona/fluentbit:5.0.9-1}"

HEC_SECRET="${SYBASE_HEC_SECRET_NAME:-sybase-splunk-hec}"
HEC_TOKEN_NAME="${SYBASE_HEC_TOKEN_NAME:-sybase_hec_token}"
HEC_INDEX="${SYBASE_HEC_INDEX:-main}"

CONFIGMAP="${SYBASE_FLUENTBIT_CONFIGMAP_NAME:-sybase-fluentbit-config}"
FLUENTBIT_CONFIG_SOURCE="${ROOT_DIR}/observability/splunk/sybase-splunk-integration/deploy/fluent-bit-config.yaml"

STATE_DIR="${ROOT_DIR}/runtime/state/splunk-registration"
STATE_FILE="${STATE_DIR}/sybase-kubernetes.json"

mkdir -p "${STATE_DIR}"

###############################################################################
# Validate Sybase
###############################################################################

echo "==> Validating Sybase deployment..."

kubectl get deployment "${SYBASE_DEPLOYMENT}" \
    -n "${SYBASE_NAMESPACE}" >/dev/null

SYBASE_AVAILABLE="$(
    kubectl get deployment "${SYBASE_DEPLOYMENT}" \
        -n "${SYBASE_NAMESPACE}" \
        -o jsonpath='{.status.availableReplicas}'
)"

[[ "${SYBASE_AVAILABLE:-0}" -ge 1 ]] || {
    echo "[ERROR] Sybase Deployment has no available replicas." >&2
    exit 1
}

echo "[SUCCESS] Sybase Deployment available."

###############################################################################
# Resolve/create the Splunk HEC token
###############################################################################

echo "==> Resolving Splunk HEC token..."

SPLUNK_HEC_TOKEN="$(ensure_splunk_hec_token "${HEC_TOKEN_NAME}" "${HEC_INDEX}")"

[[ -n "${SPLUNK_HEC_TOKEN}" ]] || {
    echo "[ERROR] Splunk HEC token resolution returned empty." >&2
    exit 1
}

echo "[SUCCESS] Splunk HEC token resolved."

###############################################################################
# Converge the HEC token Secret
###############################################################################

echo "==> Converging Splunk HEC Secret..."

kubectl create secret generic "${HEC_SECRET}" \
    -n "${SYBASE_NAMESPACE}" \
    --from-literal="${HEC_TOKEN_NAME}=${SPLUNK_HEC_TOKEN}" \
    --dry-run=client \
    -o yaml |
    kubectl apply -f - >/dev/null

# >>> dbplat-sybase-collector-reload >>>
# The log collector reads its Splunk token only when it starts: restart just that container when
# this Secret changed (Splunk deployed after Sybase, or redeployed). ASE keeps running.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/lib/sybase_collector_reload.sh"
dbplat_sybase_collector_reload "${SYBASE_NAMESPACE}" "${HEC_SECRET}"
# <<< dbplat-sybase-collector-reload <<<

echo "[SUCCESS] Splunk HEC Secret converged."

###############################################################################
# Converge the Fluent Bit ConfigMap
###############################################################################

echo "==> Converging Fluent Bit ConfigMap..."

test -f "${FLUENTBIT_CONFIG_SOURCE}" || {
    echo "[ERROR] Fluent Bit config source not found:" >&2
    echo "        ${FLUENTBIT_CONFIG_SOURCE}" >&2
    exit 1
}

kubectl apply -f "${FLUENTBIT_CONFIG_SOURCE}" >/dev/null

kubectl get configmap "${CONFIGMAP}" \
    -n "${SYBASE_NAMESPACE}" >/dev/null

echo "[SUCCESS] Fluent Bit ConfigMap converged."

###############################################################################
# Converge the Fluent Bit sidecar container
#
# Strategic-merge patch on the named container -- Kubernetes merges by
# container name, so this updates the collector in place if it already
# exists, or adds it if it does not, without touching the main sybase
# container or reordering the container list.
###############################################################################

echo "==> Converging Fluent Bit sidecar container..."

kubectl patch deployment "${SYBASE_DEPLOYMENT}" \
    -n "${SYBASE_NAMESPACE}" \
    --type=strategic \
    -p "$(cat <<EOF_PATCH
{
  "spec": {
    "template": {
      "spec": {
        "containers": [
          {
            "name": "${COLLECTOR_CONTAINER}",
            "image": "${COLLECTOR_IMAGE}",
            "imagePullPolicy": "IfNotPresent",
            "command": ["/bin/sh", "-c", "set -eu\n\nwhile ! pgrep -x dataserver >/dev/null 2>&1; do\n  sleep 2\ndone\n\necho \"[INFO] ASE dataserver detected.\"\necho \"[INFO] PID(s): \$(pgrep -x dataserver)\"\n\nexec /opt/fluent-bit/bin/fluent-bit -c /fluent-bit/etc/fluent-bit.conf\n"],
            "securityContext": {
              "runAsUser": 0
            },
            "envFrom": [
              {
                "secretRef": {
                  "name": "${HEC_SECRET}"
                }
              }
            ],
            "env": [
              {
                "name": "SYBASE_HEC_TOKEN",
                "valueFrom": {
                  "secretKeyRef": {
                    "name": "${HEC_SECRET}",
                    "key": "${HEC_TOKEN_NAME}"
                  }
                }
              }
            ],
            "volumeMounts": [
              {
                "name": "sybase-fluentbit-config",
                "mountPath": "/fluent-bit/etc/",
                "readOnly": true
              },
              {
                "name": "shared-logs",
                "mountPath": "/shared-logs",
                "readOnly": true
              }
            ]
          }
        ]
      }
    }
  }
}
EOF_PATCH
)"

echo "[SUCCESS] Fluent Bit sidecar container converged."

# >>> dbplat-sybase-activity >>>
# Workload activity: a second sidecar (same Sybase image, so isql is available) reads
# ASE's monitoring tables every 30s into /shared-logs/SYBASE_ACTIVITY.log; the Fluent
# Bit sidecar ships it as sourcetype sybase:ase:activity. Its settings (user, password,
# server) are copied from the main sybase container. The annotation changes when the
# collector script or Fluent Bit config changes, so the pod picks them up.
echo "==> Converging Sybase activity collector sidecar..."

ACTIVITY_CONTAINER="${SYBASE_ACTIVITY_CONTAINER:-sybase-activity-collector}"
ACTIVITY_SCRIPT="${ROOT_DIR}/observability/splunk/sybase-splunk-integration/deploy/activity-collector.sh"

test -f "${ACTIVITY_SCRIPT}" || {
    echo "[ERROR] Sybase activity collector script not found: ${ACTIVITY_SCRIPT}" >&2
    exit 1
}

ACTIVITY_DEPLOY_JSON="$(mktemp)"
kubectl get deployment "${SYBASE_DEPLOYMENT}" -n "${SYBASE_NAMESPACE}" -o json > "${ACTIVITY_DEPLOY_JSON}"

ACTIVITY_PATCH="$(
    python3 - "${ACTIVITY_SCRIPT}" "${FLUENTBIT_CONFIG_SOURCE}" "${ACTIVITY_CONTAINER}" \
        "${SYBASE_ACTIVITY_DATABASE:-assessmentdb}" "${SYBASE_ACTIVITY_INTERVAL:-30}" \
        "${ACTIVITY_DEPLOY_JSON}" <<'PY'
import hashlib, json, sys
script, cfg, name, db, interval, depfile = sys.argv[1:7]
dep = json.load(open(depfile))
main = [c for c in dep["spec"]["template"]["spec"]["containers"] if c["name"] == "sybase"]
if not main:
    sys.exit("main 'sybase' container not found in the Deployment")
m = main[0]
env = [e for e in m.get("env", []) if e.get("name") in ("SYBASE_USER", "SYBASE_PASSWORD", "SYBASE_SERVER", "LANG")]
have = {e["name"] for e in env}
for need in ("SYBASE_USER", "SYBASE_PASSWORD", "SYBASE_SERVER"):
    if need not in have:
        sys.exit(need + " is not set on the main sybase container")
env += [{"name": "SYBASE_ACTIVITY_DATABASE", "value": db},
        {"name": "SYBASE_ACTIVITY_INTERVAL", "value": str(interval)}]
container = {
    "name": name,
    "image": m["image"],
    "imagePullPolicy": m.get("imagePullPolicy", "IfNotPresent"),
    "command": ["/bin/bash", "-c", open(script).read()],
    "env": env,
    "volumeMounts": [{"name": "shared-logs", "mountPath": "/shared-logs"}],
    "resources": {"requests": {"cpu": "10m", "memory": "32Mi"},
                  "limits": {"cpu": "200m", "memory": "256Mi"}},
}
digest = hashlib.sha256(open(cfg, "rb").read() + open(script, "rb").read()).hexdigest()[:16]
print(json.dumps({"spec": {"template": {
    "metadata": {"annotations": {"dbplat/sybase-collectors": digest}},
    "spec": {"containers": [container]}}}}))
PY
)" || { rm -f "${ACTIVITY_DEPLOY_JSON}"; echo "[ERROR] Could not build the activity collector sidecar." >&2; exit 1; }
rm -f "${ACTIVITY_DEPLOY_JSON}"

kubectl patch deployment "${SYBASE_DEPLOYMENT}" \
    -n "${SYBASE_NAMESPACE}" \
    --type=strategic \
    -p "${ACTIVITY_PATCH}" >/dev/null

echo "[SUCCESS] Sybase activity collector sidecar converged."
# <<< dbplat-sybase-activity <<<

###############################################################################
# Wait for rollout and validate
###############################################################################

echo "==> Waiting for Sybase Deployment rollout..."

kubectl rollout status deployment/"${SYBASE_DEPLOYMENT}" \
    -n "${SYBASE_NAMESPACE}" \
    --timeout=300s

echo "==> Validating Fluent Bit collector container is present and Ready..."

SYBASE_POD="$(
    kubectl get pods \
        -n "${SYBASE_NAMESPACE}" \
        -l app.kubernetes.io/instance=platform-sybase \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

[[ -n "${SYBASE_POD}" ]] || {
    echo "[ERROR] No running Sybase Pod found after rollout." >&2
    exit 1
}

COLLECTOR_READY="$(
    kubectl get pod "${SYBASE_POD}" \
        -n "${SYBASE_NAMESPACE}" \
        -o jsonpath="{range .status.containerStatuses[?(@.name=='${COLLECTOR_CONTAINER}')]}{.ready}{end}"
)"

[[ "${COLLECTOR_READY}" == "true" ]] || {
    echo "[ERROR] Fluent Bit collector container is not Ready: ${SYBASE_POD}" >&2
    exit 1
}

echo "[SUCCESS] Fluent Bit collector container is Ready. Pod: ${SYBASE_POD}"

###############################################################################
# End-to-end proof
#
# FIX (confirmed live 2026-09-28): this script used to write its own
# topology record to ${STATE_FILE} (no `status` field), clobbering
# validate.sh's real record. Removing that write fixed the collision
# but left REGISTER unable to ever produce "Registration: TRUE": this
# script only proved the pipeline was configured and healthy, and the
# UI has no separate validate action. Per the comments in
# ui/backend/routes/registration_status.go, the MySQL and Postgres
# register workflows complete with a proven REGISTERED marker.
#
# validate.sh is therefore run here. It is the ONLY writer of
# ${STATE_FILE} (status/marker/verified_at) and records REGISTERED
# only after a marker event is proven in /shared-logs/SYBASE.log AND in
# Splunk. If delivery cannot be proven, this script fails rather than
# reporting a registration it has not proven.
#
# Any previous record is cleared first: validate.sh can exit before it
# writes state (e.g. collector not Ready), and a stale REGISTERED must
# never survive a failed re-registration.
###############################################################################

echo
echo "==> Proving end-to-end delivery (validate.sh)..."

rm -f "${STATE_FILE}"

bash "${SCRIPT_DIR}/validate.sh"

# >>> dbplat-sybase-activity-check >>>
# The activity feed uses the same Fluent Bit -> Splunk path proven above; here prove the
# collector itself reads ASE's monitoring tables (a kind=server line in its file).
echo
echo "==> Checking Sybase activity collector..."

ACTIVITY_LINES=""
for _ in $(seq 1 36); do
    ACTIVITY_LINES="$(
        kubectl exec -n "${SYBASE_NAMESPACE}" "${SYBASE_POD}" -c "${ACTIVITY_CONTAINER}" -- \
            sh -c 'grep -E " kind=(server|table|collector_error) " /shared-logs/SYBASE_ACTIVITY.log 2>/dev/null | tail -40' \
            2>/dev/null || true
    )"
    grep -q ' kind=server ' <<< "${ACTIVITY_LINES}" && break
    sleep 5
done

if ! grep -q ' kind=server ' <<< "${ACTIVITY_LINES}"; then
    echo "[ERROR] Sybase activity collector produced no activity within 180s." >&2
    printf '%s\n' "${ACTIVITY_LINES}" | tail -5 >&2
    kubectl logs -n "${SYBASE_NAMESPACE}" "${SYBASE_POD}" -c "${ACTIVITY_CONTAINER}" --tail=20 >&2 || true
    exit 1
fi

if grep -q ' kind=collector_error ' <<< "${ACTIVITY_LINES}"; then
    echo "[WARN] Some monitoring queries failed:"
    grep ' kind=collector_error ' <<< "${ACTIVITY_LINES}" | sort -u -k2 | tail -3
fi

echo "[SUCCESS] Sybase activity collector running:"
grep ' kind=server ' <<< "${ACTIVITY_LINES}" | tail -1 | sed 's/^/          /'
if grep -q ' kind=table ' <<< "${ACTIVITY_LINES}"; then
    grep ' kind=table ' <<< "${ACTIVITY_LINES}" | tail -3 | sed 's/^/          /'
else
    echo "[INFO] Per-table rows appear once the workload touches assessmentdb tables."
fi
echo "[INFO] Splunk search: index=main sourcetype=\"sybase:ase:activity\""
# <<< dbplat-sybase-activity-check <<<

echo
echo "=================================================="
echo " SYBASE -> SPLUNK REGISTRATION COMPLETE (Kubernetes)"
echo "=================================================="
echo
echo "[INFO] End-to-end delivery proven; REGISTERED status recorded."
