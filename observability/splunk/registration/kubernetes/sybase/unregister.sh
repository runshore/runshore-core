#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Sybase -> Splunk unregistration (Kubernetes)
#
# FIX (confirmed live this session): this file previously contained New
# Relic unregistration logic (removing newrelic-sybase-nridb resources)
# despite living under the splunk/ registration path -- confirmed live
# via the Activity feed showing "SYBASE -> NEW RELIC UNREGISTRATION"
# when the Splunk unregister action was invoked from the UI. Rewritten
# to correctly reverse Splunk's own register.sh actions for Sybase.
#
# Removes:
#   - The sybase-splunk-collector Fluent Bit sidecar container from the
#     platform-sybase Deployment (read-modify-write, since Kubernetes
#     strategic-merge patches cannot delete one container from a list
#     by name).
#   - The sybase-splunk-hec Secret.
#   - The sybase-fluentbit-config ConfigMap.
#   - The persisted registration state file.
#
# Idempotent: absence of any of these resources is treated as success,
# not an error -- this script may reasonably be run against a cluster
# that was never registered, or one already unregistered.
#
# Does NOT touch the Sybase Deployment's main "sybase" container or any
# of its storage -- only removes what this integration's own register.sh
# added.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

cd "${ROOT_DIR}"

###############################################################################
# Usage
###############################################################################

usage() {
    cat <<'HELP'
Usage: unregister.sh [-h|--help]

Removes the Sybase Splunk Fluent Bit sidecar container from the
platform-sybase Deployment, plus its HEC Secret, ConfigMap, and
persisted registration state.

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

###############################################################################
# Runtime configuration -- must match register.sh exactly
###############################################################################

SYBASE_NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
SYBASE_DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"

COLLECTOR_CONTAINER="${SYBASE_COLLECTOR_CONTAINER:-sybase-splunk-collector}"
HEC_SECRET="${SYBASE_HEC_SECRET_NAME:-sybase-splunk-hec}"
CONFIGMAP="${SYBASE_FLUENTBIT_CONFIGMAP_NAME:-sybase-fluentbit-config}"

STATE_DIR="${ROOT_DIR}/runtime/state/splunk-registration"
STATE_FILE="${STATE_DIR}/sybase-kubernetes.json"

echo
echo "=================================================="
echo " SYBASE -> SPLUNK UNREGISTRATION (Kubernetes)"
echo "=================================================="

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl is required." >&2
    exit 1
}

###############################################################################
# Remove the Fluent Bit sidecar container from the Deployment
#
# Strategic-merge patches cannot delete one entry from a containers
# list by name -- only add/update by name. Read-modify-write instead:
# fetch the live object, filter the container out in Python, strip the
# server-populated status field, and replace. Using kubectl replace
# (not apply) since we are feeding back a freshly-fetched object with
# a current resourceVersion.
###############################################################################

echo
echo "==> Removing Fluent Bit sidecar container..."

if kubectl get deployment "${SYBASE_DEPLOYMENT}" \
    -n "${SYBASE_NAMESPACE}" >/dev/null 2>&1; then

    HAS_COLLECTOR="$(
        kubectl get deployment "${SYBASE_DEPLOYMENT}" \
            -n "${SYBASE_NAMESPACE}" \
            -o jsonpath="{range .spec.template.spec.containers[*]}{.name}{'\n'}{end}" |
        grep -Fx "${COLLECTOR_CONTAINER}" || true
    )"

    if [[ -n "${HAS_COLLECTOR}" ]]; then
        kubectl get deployment "${SYBASE_DEPLOYMENT}" \
            -n "${SYBASE_NAMESPACE}" \
            -o json |
        python3 -c "
import json
import sys

deployment = json.load(sys.stdin)

deployment.pop('status', None)

containers = deployment['spec']['template']['spec']['containers']

deployment['spec']['template']['spec']['containers'] = [
    c for c in containers if c['name'] != '${COLLECTOR_CONTAINER}'
]

json.dump(deployment, sys.stdout)
" |
        kubectl replace -f - >/dev/null

        kubectl rollout status deployment/"${SYBASE_DEPLOYMENT}" \
            -n "${SYBASE_NAMESPACE}" \
            --timeout=300s

        echo "[SUCCESS] Fluent Bit sidecar container removed."
    else
        echo "[SUCCESS] Fluent Bit sidecar container already absent."
    fi
else
    echo "[SUCCESS] Sybase Deployment already absent -- nothing to converge."
fi

###############################################################################
# Remove the HEC Secret
###############################################################################

echo
echo "==> Removing Splunk HEC Secret..."

if kubectl get secret "${HEC_SECRET}" \
    -n "${SYBASE_NAMESPACE}" >/dev/null 2>&1; then

    kubectl delete secret "${HEC_SECRET}" \
        -n "${SYBASE_NAMESPACE}" \
        --ignore-not-found

    echo "[SUCCESS] Secret removed: ${HEC_SECRET}"
else
    echo "[SUCCESS] Secret already absent: ${HEC_SECRET}"
fi

###############################################################################
# Remove the Fluent Bit ConfigMap
###############################################################################

echo
echo "==> Removing Fluent Bit ConfigMap..."

if kubectl get configmap "${CONFIGMAP}" \
    -n "${SYBASE_NAMESPACE}" >/dev/null 2>&1; then

    kubectl delete configmap "${CONFIGMAP}" \
        -n "${SYBASE_NAMESPACE}" \
        --ignore-not-found

    echo "[SUCCESS] ConfigMap removed: ${CONFIGMAP}"
else
    echo "[SUCCESS] ConfigMap already absent: ${CONFIGMAP}"
fi

###############################################################################
# Remove state
###############################################################################

echo
echo "==> Removing Kubernetes registration state..."

rm -f "${STATE_FILE}"

echo "[SUCCESS] Registration state removed."

echo
echo "=================================================="
echo " SYBASE -> SPLUNK UNREGISTRATION COMPLETE (Kubernetes)"
echo "=================================================="
