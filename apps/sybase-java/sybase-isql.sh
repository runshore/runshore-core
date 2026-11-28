#!/usr/bin/env bash

# =============================================================================
# RunShore - Interactive SAP ASE isql Helper
#
# Purpose:
#   Open an interactive SQL session against the existing RunShore Sybase ASE
#   instance running inside Kubernetes.
#
# How it works:
#   1. Check that kubectl is installed and a Kubernetes context is available.
#   2. Locate the running RunShore Sybase pod.
#   3. Check that the ASE container is ready.
#   4. Enter the container as the sybase operating-system user.
#   5. Load the SAP ASE environment and launch isql.
#   6. Allow isql to prompt for the database password securely.
#
# This helper does not install software, modify Kubernetes resources, or
# execute SQL statements automatically.
# =============================================================================

set -Eeuo pipefail

# -----------------------------------------------------------------------------
# 1. Define the connection settings.
#
# These defaults match the existing RunShore Sybase Kubernetes deployment.
# They can be overridden through environment variables when necessary.
# -----------------------------------------------------------------------------

SYBASE_NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
SYBASE_DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"
SYBASE_CONTAINER="${SYBASE_CONTAINER:-sybase}"
SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_USER="${SYBASE_USER:-sa}"

SYBASE_PROFILE="/opt/sap/SYBASE.sh"
ISQL_BIN="/opt/sap/OCS-16_1/bin/isql"

# Use the same Kubernetes label convention as the existing Sybase
# observability validation script.
POD_SELECTOR="app.kubernetes.io/instance=${SYBASE_DEPLOYMENT}"

echo
echo "=================================================="
echo " RUNSHORE - INTERACTIVE SYBASE SQL"
echo "=================================================="

# -----------------------------------------------------------------------------
# 2. Check that kubectl is available.
# -----------------------------------------------------------------------------

if ! command -v kubectl >/dev/null 2>&1; then
    echo "[ERROR] kubectl is not installed or is not on PATH."
    exit 1
fi

# -----------------------------------------------------------------------------
# 3. Identify the currently selected Kubernetes context.
#
# The helper uses the active context rather than silently switching clusters.
# -----------------------------------------------------------------------------

KUBE_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"

if [[ -z "${KUBE_CONTEXT}" ]]; then
    echo "[ERROR] No active Kubernetes context was found."
    exit 1
fi

echo "[INFO] Kubernetes context: ${KUBE_CONTEXT}"
echo "[INFO] Namespace:          ${SYBASE_NAMESPACE}"
echo "[INFO] Deployment:         ${SYBASE_DEPLOYMENT}"

# -----------------------------------------------------------------------------
# 4. Confirm that the expected Sybase Deployment exists.
# -----------------------------------------------------------------------------

if ! kubectl get deployment "${SYBASE_DEPLOYMENT}" \
    --namespace "${SYBASE_NAMESPACE}" >/dev/null 2>&1; then
    echo "[ERROR] Sybase Deployment was not found."
    echo "[INFO] Expected: ${SYBASE_NAMESPACE}/${SYBASE_DEPLOYMENT}"
    exit 1
fi

# -----------------------------------------------------------------------------
# 5. Discover a running Sybase pod using the existing deployment label.
#
# This follows the discovery approach already used by the Splunk validation
# script. No pod names are hard-coded.
# -----------------------------------------------------------------------------

SYBASE_POD="$(
    kubectl get pods \
        --namespace "${SYBASE_NAMESPACE}" \
        --selector="${POD_SELECTOR}" \
        --field-selector=status.phase=Running \
        --output=jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

if [[ -z "${SYBASE_POD}" ]]; then
    echo "[ERROR] No running Sybase pod was found."
    echo "[INFO] Check the Sybase deployment with:"
    echo "       kubectl get pods -n ${SYBASE_NAMESPACE}"
    exit 1
fi

echo "[OK] Running Sybase pod: ${SYBASE_POD}"

# -----------------------------------------------------------------------------
# 6. Confirm that the ASE container is ready before opening a SQL session.
# -----------------------------------------------------------------------------

CONTAINER_READY="$(
    kubectl get pod "${SYBASE_POD}" \
        --namespace "${SYBASE_NAMESPACE}" \
        --output="jsonpath={.status.containerStatuses[?(@.name=='${SYBASE_CONTAINER}')].ready}" \
        2>/dev/null || true
)"

if [[ "${CONTAINER_READY}" != "true" ]]; then
    echo "[ERROR] Sybase container is not ready: ${SYBASE_CONTAINER}"
    exit 1
fi

echo "[OK] Sybase container is ready."

# -----------------------------------------------------------------------------
# 7. Require a real interactive terminal.
#
# isql needs an interactive terminal to display its password prompt and SQL
# prompt. This prevents the helper being accidentally run through a pipe.
# -----------------------------------------------------------------------------

if [[ ! -t 0 || ! -t 1 ]]; then
    echo "[ERROR] This helper requires an interactive terminal."
    echo "[INFO] Run it directly from Terminal."
    exit 1
fi

# -----------------------------------------------------------------------------
# 8. Build the command that will run inside the Sybase container.
#
# printf %q safely quotes the local configuration values before they are
# passed through su. The SAP environment is loaded as the sybase OS user.
#
# IMPORTANT:
#   The isql -P password option is deliberately omitted.
#   SAP ASE isql will prompt for the password interactively.
# -----------------------------------------------------------------------------

printf -v REMOTE_COMMAND \
    'export LANG=C LC_ALL=C; . %q >/dev/null 2>&1 || exit 1; exec %q %q %q' \
    "${SYBASE_PROFILE}" \
    "${ISQL_BIN}" \
    "-U${SYBASE_USER}" \
    "-S${SYBASE_SERVER}"

echo
echo "[INFO] Opening interactive SAP ASE connection..."
echo "[INFO] Database login: ${SYBASE_USER}"
echo "[INFO] Server:         ${SYBASE_SERVER}"
echo
echo "[INFO] Enter your SAP ASE password when prompted."
echo "[INFO] At the isql prompt, enter SQL followed by go."
echo "[INFO] Enter quit to leave the SQL session."
echo

# -----------------------------------------------------------------------------
# 9. Attach to the existing Sybase container and start isql.
#
# kubectl exec -i -t connects the local terminal to the container.
# su - sybase loads the sybase operating-system user's login environment.
# exec replaces the shell with isql.
#
# No Kubernetes resource or database configuration is changed.
# -----------------------------------------------------------------------------

exec kubectl exec \
    --stdin \
    --tty \
    --namespace "${SYBASE_NAMESPACE}" \
    "${SYBASE_POD}" \
    --container "${SYBASE_CONTAINER}" \
    -- \
    su - sybase -c "${REMOTE_COMMAND}"
