#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# DATABASE -> SPLUNK ORCHESTRATOR
#
# Purpose:
#   Provide one idempotent entry point for database-to-Splunk integrations.
#
# Splunk credential policy:
#   The Splunk Operator's namespace-scoped Secret is the source of truth for
#   HEC authentication. For namespace "splunk" the expected Secret is:
#
#       splunk-splunk-secret
#
#   We deliberately do NOT default to an arbitrary "splunk-secret" because it
#   can contain a different token and produce a misleading "configured" state.
#
# Responsibilities:
#   - Discover and validate the authoritative Splunk HEC Secret.
#   - Pass that Secret name to each database integration.
#   - Keep database-specific collector logic inside each integration.
#
# Telemetry separation:
#   Database logs    -> database-specific log collector -> Splunk
#   Database metrics -> future metrics collector       -> Splunk
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"

MYSQL_INTEGRATION="${ROOT_DIR}/observability/splunk/mysql-splunk-integration/deploy/configure.sh"
POSTGRES_INTEGRATION="${ROOT_DIR}/observability/splunk/postgres-splunk-integration/deploy/configure.sh"
MONGODB_INTEGRATION="${ROOT_DIR}/observability/splunk/mongodb-splunk-integration/deploy/configure.sh"

###############################################################################
# HELP
###############################################################################

usage() {
    cat <<'USAGE'

============================================================
 DATABASE -> SPLUNK ORCHESTRATOR
============================================================

Usage:
  deploy.sh <database>

Databases:
  mysql
  postgres
  mongodb
  all

Examples:
  deploy.sh mysql
  deploy.sh postgres
  deploy.sh mongodb
  deploy.sh all

The Splunk HEC credential is discovered automatically from the
Splunk Operator namespace-scoped Secret. Use SPLUNK_RUNTIME_SECRET
only when an explicit override is intentionally required.

USAGE
}

###############################################################################
# SPLUNK AUTHORITATIVE SECRET DISCOVERY
#
# Splunk Operator creates the namespace-scoped global Secret using the pattern:
#
#     splunk-<namespace>-secret
#
# For the normal "splunk" namespace this is "splunk-splunk-secret".
#
# We validate the Secret and the hec_token key before any database integration
# is allowed to run. The token is never printed.
###############################################################################

discover_splunk_runtime_secret() {
    local candidate

    if [[ -n "${SPLUNK_RUNTIME_SECRET:-}" ]]; then
        candidate="${SPLUNK_RUNTIME_SECRET}"
        echo "[INFO] Using explicitly supplied Splunk runtime Secret: ${candidate}"
    else
        candidate="splunk-${SPLUNK_NAMESPACE}-secret"
        echo "[INFO] Discovering Splunk Operator runtime Secret: ${candidate}"
    fi

    kubectl get secret "${candidate}" \
        -n "${SPLUNK_NAMESPACE}" >/dev/null || {
        echo "[ERROR] Splunk runtime Secret not found:"
        echo "        ${SPLUNK_NAMESPACE}/${candidate}"
        echo "[ERROR] Refusing to fall back to an arbitrary Secret name."
        return 1
    }

    kubectl get secret "${candidate}" \
        -n "${SPLUNK_NAMESPACE}" \
        -o jsonpath='{.data.hec_token}' |
        base64 -d |
        grep -q . || {
        echo "[ERROR] Splunk runtime Secret does not contain a non-empty hec_token:"
        echo "        ${SPLUNK_NAMESPACE}/${candidate}"
        return 1
    }

    SPLUNK_RUNTIME_SECRET="${candidate}"
    export SPLUNK_RUNTIME_SECRET

    echo "[OK] Authoritative Splunk HEC Secret: ${SPLUNK_NAMESPACE}/${SPLUNK_RUNTIME_SECRET}"
}

###############################################################################
# COMMON PREREQUISITES
###############################################################################

validate_common_prerequisites() {
    echo
    echo "[INFO] Validating shared Splunk prerequisites..."

    command -v kubectl >/dev/null 2>&1 || {
        echo "[ERROR] kubectl is required"
        return 1
    }

    kubectl get namespace "${SPLUNK_NAMESPACE}" >/dev/null || {
        echo "[ERROR] Splunk namespace not found: ${SPLUNK_NAMESPACE}"
        return 1
    }

    discover_splunk_runtime_secret

    echo "[OK] Splunk namespace: ${SPLUNK_NAMESPACE}"
}

###############################################################################
# DATABASE INTEGRATION DISPATCH
#
# Each database retains ownership of its collector implementation. The
# orchestrator only drives the common lifecycle and supplies the authoritative
# Splunk Secret name.
###############################################################################

run_integration() {
    local database="$1"
    local integration_script="$2"

    [[ -f "${integration_script}" ]] || {
        echo "[ERROR] ${database} integration script not found:"
        echo "        ${integration_script}"
        return 1
    }

    echo
    echo "============================================================"
    echo " ${database} -> SPLUNK"
    echo "============================================================"

    SPLUNK_RUNTIME_SECRET="${SPLUNK_RUNTIME_SECRET}" \
        bash "${integration_script}" prerequisites

    SPLUNK_RUNTIME_SECRET="${SPLUNK_RUNTIME_SECRET}" \
        bash "${integration_script}" discover

    SPLUNK_RUNTIME_SECRET="${SPLUNK_RUNTIME_SECRET}" \
        bash "${integration_script}" secret

    SPLUNK_RUNTIME_SECRET="${SPLUNK_RUNTIME_SECRET}" \
        bash "${integration_script}" configure

    SPLUNK_RUNTIME_SECRET="${SPLUNK_RUNTIME_SECRET}" \
        bash "${integration_script}" reconcile

    SPLUNK_RUNTIME_SECRET="${SPLUNK_RUNTIME_SECRET}" \
        bash "${integration_script}" validate
}

run_mysql() {
    run_integration "MYSQL / PXC" "${MYSQL_INTEGRATION}"
}

run_postgres() {
    run_integration "POSTGRESQL" "${POSTGRES_INTEGRATION}"
}

run_mongodb() {
    run_integration "MONGODB" "${MONGODB_INTEGRATION}"
}

run_all() {
    validate_common_prerequisites
    run_mysql
    run_postgres
    run_mongodb
}

main() {
    case "${1:-}" in
        mysql)
            validate_common_prerequisites
            run_mysql
            ;;
        postgres)
            validate_common_prerequisites
            run_postgres
            ;;
        mongodb)
            validate_common_prerequisites
            run_mongodb
            ;;
        all)
            run_all
            ;;
        -h|--help|"")
            usage
            ;;
        *)
            echo "[ERROR] Unknown database: $1"
            usage
            return 1
            ;;
    esac
}

main "$@"
