#!/usr/bin/env bash
#
# CREATE PITR CLONE CLUSTER — SCOPE/PROVIDER DISPATCHER
#
# Resolves the active scope/provider using the same deterministic
# mechanism already proven in run_pitr_demo.sh's own Step 8 (evidence
# writing) -- state.env first, scope.json fallback -- NOT ambient
# kubectl context, per the platform's own scope-resolution convention.
#
# Then execs the matching provider-specific recovery implementation,
# passing the recovery timestamp through unchanged. This file
# deliberately contains no PITR/recovery logic itself -- that lives in
# the provider-specific scripts below.
#
# Provider mapping:
#
#   kubernetes, local, minikube, kind, vm -> create_pitr_clone_cluster_kubernetes.sh (local MinIO)
#   gcp        -> create_pitr_clone_cluster_gcp.sh
#   aws, azure -> create_pitr_clone_cluster_cloud.sh (live cluster's own backup store)
#
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

RECOVERY_TIMESTAMP="${1:?Usage: $0 <recovery-timestamp-UTC e.g. 2026-08-16 07:05:05.520850+00>}"

###############################################################################
# Resolve scope/provider deterministically
#
# Same state.env-first, scope.json-fallback pattern already proven in
# run_pitr_demo.sh's own Step 8. Deliberately does NOT consult ambient
# kubectl context (e.g. `kubectl config current-context`) -- that can
# differ from the platform's own recorded scope and would make
# provider selection non-deterministic.
###############################################################################

STATE_FILE="${ROOT_DIR}/db-platform/postgres/runtime/state.env"
SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"

RESOLVED_SCOPE=""

if [[ -f "${STATE_FILE}" ]]; then
    STATE_PROVIDER="$(grep '^CLOUD_PROVIDER=' "${STATE_FILE}" 2>/dev/null | cut -d= -f2-)"
    [[ -n "${STATE_PROVIDER}" ]] && RESOLVED_SCOPE="${STATE_PROVIDER}"
fi

if [[ -z "${RESOLVED_SCOPE}" ]] && [[ -f "${SCOPE_FILE}" ]]; then
    RESOLVED_SCOPE="$(python3 -c "
import json
try:
    with open('${SCOPE_FILE}') as f:
        print(json.load(f).get('provider', ''))
except Exception:
    print('')
")"
fi

if [[ -z "${RESOLVED_SCOPE}" ]]; then
    echo "[ERROR] Unable to resolve scope/provider from either:" >&2
    echo "        ${STATE_FILE}" >&2
    echo "        ${SCOPE_FILE}" >&2
    exit 1
fi

echo "=================================================="
echo " CREATE PITR CLONE CLUSTER — DISPATCHER"
echo "=================================================="
echo
echo "[INFO] Resolved scope/provider: ${RESOLVED_SCOPE}"
echo

###############################################################################
# Dispatch to the provider-specific implementation
###############################################################################

case "${RESOLVED_SCOPE}" in
    kubernetes|local|minikube|kind|vm)
        TARGET_SCRIPT="${SCRIPT_DIR}/create_pitr_clone_cluster_kubernetes.sh"
        ;;
    gcp)
        TARGET_SCRIPT="${SCRIPT_DIR}/create_pitr_clone_cluster_gcp.sh"
        ;;
    aws|azure)
        # clone from the live cluster's own backup store (S3 / Azure Blob)
        TARGET_SCRIPT="${SCRIPT_DIR}/create_pitr_clone_cluster_cloud.sh"
        ;;
    *)
        echo "[ERROR] Unrecognized scope/provider: ${RESOLVED_SCOPE}" >&2
        exit 1
        ;;
esac

if [[ ! -x "${TARGET_SCRIPT}" ]]; then
    echo "[ERROR] Resolved implementation is missing or not executable:" >&2
    echo "        ${TARGET_SCRIPT}" >&2
    exit 1
fi

echo "[INFO] Dispatching to: $(basename "${TARGET_SCRIPT}")"
echo

exec "${TARGET_SCRIPT}" "${RECOVERY_TIMESTAMP}"
