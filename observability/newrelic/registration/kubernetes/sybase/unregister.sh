#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Sybase -> New Relic unregistration (Kubernetes)
#
# Removes the newrelic-sybase-nridb Deployment and its two Secrets
# (credentials, config) from the newrelic namespace. Idempotent: absence
# of any of these resources is treated as success, not an error -- this
# script may reasonably be run against a cluster that was never
# registered, or one already unregistered.
#
# Does NOT touch cloud Kubernetes paths or the Sybase Deployment itself --
# only removes the collector resources this script's own register.sh
# created in the newrelic namespace.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../../" && pwd)"

###############################################################################
# Usage
###############################################################################

usage() {
    cat <<'HELP'
Usage: unregister.sh [-h|--help]

Removes the Sybase New Relic nri-db collector (Deployment
newrelic-sybase-nridb and its Secrets) from the newrelic namespace.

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

###############################################################################
# Runtime configuration -- must match register.sh exactly
###############################################################################

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"

NRI_DB_DEPLOYMENT="newrelic-sybase-nridb"
NRI_DB_ENV_SECRET="newrelic-sybase-nridb-env"
NRI_DB_CONFIG_SECRET="newrelic-sybase-nridb-config"

STATE_DIR="${ROOT_DIR}/runtime/state/newrelic-registration"
STATE_FILE="${STATE_DIR}/sybase-registration-kubernetes.state"

echo
echo "=================================================="
echo " SYBASE -> NEW RELIC UNREGISTRATION (Kubernetes)"
echo "=================================================="

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl is required." >&2
    exit 1
}

###############################################################################
# Remove Deployment
###############################################################################

echo
echo "==> Removing nri-db Sybase collector Deployment..."

if kubectl get deployment "${NRI_DB_DEPLOYMENT}" \
    -n "${NEWRELIC_NAMESPACE}" >/dev/null 2>&1; then

    kubectl delete deployment "${NRI_DB_DEPLOYMENT}" \
        -n "${NEWRELIC_NAMESPACE}" \
        --ignore-not-found \
        --wait=true \
        --timeout=60s

    echo "[SUCCESS] Deployment removed: ${NRI_DB_DEPLOYMENT}"
else
    echo "[SUCCESS] Deployment already absent: ${NRI_DB_DEPLOYMENT}"
fi

###############################################################################
# Remove Secrets
###############################################################################

echo
echo "==> Removing nri-db credentials Secret..."

if kubectl get secret "${NRI_DB_ENV_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" >/dev/null 2>&1; then

    kubectl delete secret "${NRI_DB_ENV_SECRET}" \
        -n "${NEWRELIC_NAMESPACE}" \
        --ignore-not-found

    echo "[SUCCESS] Secret removed: ${NRI_DB_ENV_SECRET}"
else
    echo "[SUCCESS] Secret already absent: ${NRI_DB_ENV_SECRET}"
fi

echo
echo "==> Removing nri-db configuration Secret..."

if kubectl get secret "${NRI_DB_CONFIG_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" >/dev/null 2>&1; then

    kubectl delete secret "${NRI_DB_CONFIG_SECRET}" \
        -n "${NEWRELIC_NAMESPACE}" \
        --ignore-not-found

    echo "[SUCCESS] Secret removed: ${NRI_DB_CONFIG_SECRET}"
else
    echo "[SUCCESS] Secret already absent: ${NRI_DB_CONFIG_SECRET}"
fi

###############################################################################
# Remove state
#
# Only the Kubernetes-lifecycle state file is removed. The persisted
# monitoring/encryption password files (sybase-monitoring-password,
# nri-db-encryption-password) are deliberately left in place -- they are
# shared with the Docker implementation's own state, and removing them
# here would force an unrelated password rotation on next Docker-side
# registration.
###############################################################################

echo
echo "==> Removing Kubernetes registration state..."

rm -f "${STATE_FILE}"

echo "[SUCCESS] Registration state removed."

echo
echo "=================================================="
echo " SYBASE -> NEW RELIC UNREGISTRATION COMPLETE (Kubernetes)"
echo "================================================"
