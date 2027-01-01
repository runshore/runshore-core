#!/usr/bin/env bash
###############################################################################
# db-platform/maxdb/common/maxdb_common.sh -- sourced by deploy, validate, destroy
#
# Keeps every MaxDB kubectl call on the LOCAL Kubernetes context, whatever the
# current kubectl context is. MaxDB is Kubernetes-only for now: the AWS, Azure
# and GCP scopes are a recorded exemption (see the decision record in
# docs/engineering/DECISION_RECORD_MAXDB_SEPARATE_BRANCH.md).
#
# Needs ROOT_DIR. Sets the names below and wraps kubectl.
###############################################################################

# shellcheck disable=SC2034  # used by the scripts that source this file
{
NAMESPACE="${MAXDB_NAMESPACE:-maxdb}"
DATABASE="${MAXDB_DATABASE:-DEMODB}"
IMAGE="${MAXDB_IMAGE:-localhost/runshore-maxdb:latest}"

# The manifest names these; they are not configurable on purpose.
DEPLOYMENT="platform-maxdb"
SERVICE="platform-maxdb"
SECRET="platform-maxdb-credentials"
}

if [[ "${SCOPE:-kubernetes}" != "kubernetes" ]]; then
    echo "[FAIL] MaxDB runs on local Kubernetes only (SCOPE=${SCOPE} is not supported)."
    exit 1
fi

[[ "${NAMESPACE}" =~ ^[a-z0-9]([-a-z0-9]*[a-z0-9])?$ ]] || { echo "[FAIL] MAXDB_NAMESPACE is not a valid namespace name."; exit 1; }
[[ "${DATABASE}" =~ ^[A-Z][A-Z0-9]{0,7}$ ]] || { echo "[FAIL] MAXDB_DATABASE must be 1-8 upper-case letters or digits, starting with a letter."; exit 1; }
[[ "${IMAGE}" =~ ^[A-Za-z0-9._/:@-]+$ ]] || { echo "[FAIL] MAXDB_IMAGE contains unexpected characters."; exit 1; }

command -v kubectl >/dev/null 2>&1 || { echo "[FAIL] kubectl is not installed."; exit 1; }

SCOPE="kubernetes"
# shellcheck disable=SC2034  # read by resolve_scope.sh
RESOLVE_SCOPE_READONLY=1
# shellcheck source=/dev/null
source "${ROOT_DIR}/shared/env/resolve_scope.sh" || { echo "[FAIL] The local Kubernetes context could not be resolved."; exit 1; }
[[ -n "${KUBE_CONTEXT}" ]] || { echo "[FAIL] No local Kubernetes context is configured."; exit 1; }

kubectl() { command kubectl --context "${KUBE_CONTEXT}" "$@"; }

maxdb_pod()
{
    kubectl get pods -n "${NAMESPACE}" \
        -l app.kubernetes.io/instance=platform-maxdb \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true
}

# The passwords stay inside the pod: the shell there reads its own environment.
maxdb_dbm()
{
    kubectl exec -n "${NAMESPACE}" "$1" -c maxdb -- bash -c '
        dbmcli -d "$MAXDB_DATABASE" -u "$MAXDB_DBM_USER,$MAXDB_DBM_PASSWORD" "$@"' _ "${@:2}"
}

# sqlcli's exit code does not say whether the SQL worked, so this looks for its
# error line, which starts with "* -" and a number.
maxdb_sql()
{
    kubectl exec -n "${NAMESPACE}" "$1" -c maxdb -- bash -c '
        output="$(sqlcli -d "$MAXDB_DATABASE" -u "$MAXDB_DBA_USER,$MAXDB_DBA_PASSWORD" -x -A "$1" 2>&1)" || exit 1
        printf "%s\n" "$output"
        ! grep -qE "^\* -[0-9]+:" <<<"$output"' _ "$2"
}
