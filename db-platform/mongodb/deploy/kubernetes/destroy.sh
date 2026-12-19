#!/usr/bin/env bash

set -Eeuo pipefail

__DESTROY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "${__DESTROY_ROOT}/shared/lib/idempotent_destroy.sh"
stop_workload_if_present "${__DESTROY_ROOT}" mongodb kubernetes || exit 1

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"

NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"

DATABASE_RELEASE="${MONGODB_RELEASE:-mongodb}"
OPERATOR_RELEASE="${MONGODB_OPERATOR_RELEASE:-psmdb-operator}"
CRD_RELEASE="${MONGODB_CRD_RELEASE:-psmdb-operator-crds}"

DELETE_TIMEOUT="${MONGODB_DELETE_TIMEOUT:-60s}"

# These CRDs are cluster-scoped, but psmdb-operator-crds was installed via
# `helm --namespace mongodb`, which stores Helm's own release-tracking
# record INSIDE that namespace — if the namespace is ever deleted before
# `helm uninstall` runs against this release, Helm's bookkeeping for these
# CRDs is destroyed along with it and they become permanently orphaned.
# Also confirmed: Helm's own `helm uninstall psmdb-operator-crds` does NOT
# remove them even on a normal run — the chart sets resource-policy: keep
# on these CRDs by design. Deleting them directly by name is the only way
# they're ever actually removed.
#
# IMPORTANT ordering constraint: this MUST run AFTER the MongoDB custom
# resource / Helm release is actually torn down (Steps 2-6 below), never
# before. CRDs carry a built-in customresourcecleanup.apiextensions.k8s.io
# finalizer that blocks CRD deletion until every live instance of that
# custom resource is gone.
PSMDB_CRDS=(
    perconaservermongodbbackups.psmdb.percona.com
    perconaservermongodbclustersyncs.psmdb.percona.com
    perconaservermongodbrestores.psmdb.percona.com
    perconaservermongodbs.psmdb.percona.com
)

remove_psmdb_crds() {
    echo
    echo "[INFO] Removing PSMDB CRDs directly (cluster-scoped, not namespace-scoped)"
    kubectl delete crd "${PSMDB_CRDS[@]}" --ignore-not-found=true --timeout=30s || true
}

# Deletes every instance of a given namespaced custom resource type,
# force-clearing that OBJECT'S OWN finalizers directly if the plain delete
# doesn't complete in time — not the namespace's finalizers. Confirmed
# real: PerconaServerMongoDBBackup objects carry their own operator-set
# finalizer (internal.percona.com/release-lock) that only the PSMDB
# operator's controller can normally clear. If the operator is already
# uninstalled (or never gets the chance to reconcile) before this runs,
# the object hangs forever unless its finalizer is patched away directly.
# Doing this HERE, before namespace deletion, avoids the alternative of
# force-clearing the namespace's own finalizers while a child object is
# still blocked underneath — confirmed real: that leaves an orphaned
# "ghost" object whose namespace no longer exists, unreachable by normal
# kubectl get/patch calls scoped to that namespace.
force_delete_resource_type() {
    local resource_type="$1"

    local names
    names="$(
        kubectl get "${resource_type}" \
            -n "${NAMESPACE}" \
            -o name \
            2>/dev/null || true
    )"

    [[ -n "${names}" ]] || return 0

    while IFS= read -r resource
    do
        [[ -n "${resource}" ]] || continue
        echo "[INFO] Removing ${resource}"
        kubectl delete "${resource}" \
            -n "${NAMESPACE}" \
            --wait=false \
            2>/dev/null || true
    done <<< "${names}"

    if ! kubectl wait \
        --for=delete "${resource_type}" \
        --all \
        -n "${NAMESPACE}" \
        --timeout="${DELETE_TIMEOUT}" \
        2>/dev/null
    then
        echo "[WARN] ${resource_type} deletion blocked — clearing finalizers directly"

        kubectl get "${resource_type}" \
            -n "${NAMESPACE}" \
            -o name \
            2>/dev/null |
        while IFS= read -r resource
        do
            [[ -n "${resource}" ]] || continue

            kubectl patch "${resource}" \
                -n "${NAMESPACE}" \
                --type=merge \
                -p '{"metadata":{"finalizers":[]}}' \
                || true

            kubectl delete "${resource}" \
                -n "${NAMESPACE}" \
                --wait=false \
                --force \
                --grace-period=0 \
                || true
        done
    fi
}

echo
echo "=================================================="
echo " DESTROY MONGODB PLATFORM"
echo "=================================================="

echo
echo "[STEP 1] Validate tooling"

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

command -v helm >/dev/null 2>&1 || {
    echo "[ERROR] helm unavailable"
    exit 1
}

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null

echo "[OK] Tooling and Kubernetes API available"

if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
then
    echo
    echo "[OK] MongoDB namespace already absent"
    remove_psmdb_crds
    exit 0
fi

echo
echo "[STEP 2] Remove MongoDB Helm release"

if helm status "${DATABASE_RELEASE}" \
    -n "${NAMESPACE}" \
    >/dev/null 2>&1
then
    helm uninstall "${DATABASE_RELEASE}" \
        -n "${NAMESPACE}" \
        --wait \
        --timeout "${DELETE_TIMEOUT}" || true
else
    echo "[INFO] MongoDB database release already absent"
fi

echo
echo "[STEP 3] Remove PSMDB custom resources"

force_delete_resource_type "psmdb"

echo
echo "[STEP 3b] Remove PSMDB backup/restore custom resources"

# Deliberately BEFORE the operator is uninstalled (Step 5) — these
# resources' finalizers are meant to be cleared by the operator's normal
# reconciliation; only fall back to a forced patch if that doesn't happen
# in time. Doing this here, not after the operator's gone, gives the
# normal path its best chance to work before forcing anything.
force_delete_resource_type "psmdb-backup"
force_delete_resource_type "psmdb-restore"

echo
echo "[STEP 4] Remove MongoDB PVCs"

kubectl delete pvc \
    --all \
    -n "${NAMESPACE}" \
    --wait=false \
    2>/dev/null || true

echo
echo "[STEP 5] Remove PSMDB operator"

helm uninstall "${OPERATOR_RELEASE}" \
    -n "${NAMESPACE}" \
    --wait \
    --timeout "${DELETE_TIMEOUT}" \
    2>/dev/null || true

echo
echo "[STEP 6] Remove PSMDB CRD release"

helm uninstall "${CRD_RELEASE}" \
    -n "${NAMESPACE}" \
    --wait \
    --timeout "${DELETE_TIMEOUT}" \
    2>/dev/null || true

remove_psmdb_crds

echo
echo "[STEP 7] Delete MongoDB namespace"

# By this point every psmdb/psmdb-backup/psmdb-restore instance and both
# CRD releases have already been confirmed deleted or force-cleared above
# — nothing should still be blocking namespace deletion, so the finalizer
# fallback below is a true last resort, not a substitute for properly
# clearing child resources first.

kubectl delete namespace "${NAMESPACE}" \
    --wait=false \
    2>/dev/null || true

if ! kubectl wait \
    --for=delete \
    namespace/"${NAMESPACE}" \
    --timeout="${DELETE_TIMEOUT}" \
    2>/dev/null
then
    echo "[WARN] Namespace deletion blocked"
    echo "[INFO] Removing namespace finalizers"

    kubectl get namespace "${NAMESPACE}" -o json > /tmp/mongodb_ns_finalize.json
    python3 -c '
import json
with open("/tmp/mongodb_ns_finalize.json") as f:
    obj = json.load(f)
obj["spec"]["finalizers"] = []
with open("/tmp/mongodb_ns_finalize.json", "w") as f:
    json.dump(obj, f)
'
    kubectl replace \
        --raw "/api/v1/namespaces/${NAMESPACE}/finalize" \
        -f /tmp/mongodb_ns_finalize.json \
        >/dev/null
    rm -f /tmp/mongodb_ns_finalize.json
fi

echo
echo "[STEP 8] Validate destruction"

if kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
then
    echo "[ERROR] MongoDB namespace still exists"
    kubectl get namespace "${NAMESPACE}" -o yaml
    exit 1
fi

echo "[OK] MongoDB namespace absent"

echo
echo "[STEP 9] Clean up real AWS backup resources (if provider=aws)"
# Confirmed real gap this session: the deploy path provisions a real S3
# bucket + IAM user for cloud backups (setup_<db>_backup_creds.sh), but
# nothing in this destroy path ever cleaned them up -- confirmed via
# `aws s3 ls` and `aws iam list-users` still showing them after a full
# UI-triggered destroy. Both are free to leave (no per-resource cost for
# an empty bucket or an IAM user), so this only runs for aws specifically,
# matching the same scope.json-based provider detection used on deploy.

SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"

CLOUD_PROVIDER="local"
if [[ -f "${SCOPE_FILE}" ]]; then
    CLOUD_PROVIDER="$(python3 -c "
import json
try:
    with open('${SCOPE_FILE}') as f:
        print(json.load(f).get('provider', 'local'))
except Exception:
    print('local')
")"
fi

if [[ "${CLOUD_PROVIDER}" == "aws" ]]; then
    SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mongodb_secrets.env"

    if [[ -f "${SECRETS_ENV}" ]]; then
        BACKUP_BUCKET="$(grep "^MONGODB_BACKUP_BUCKET=" "${SECRETS_ENV}" | cut -d= -f2-)"

        if [[ -n "${BACKUP_BUCKET}" ]] && aws s3api head-bucket --bucket "${BACKUP_BUCKET}" 2>/dev/null; then
            echo "[INFO] Emptying and deleting bucket: ${BACKUP_BUCKET}"

            aws s3 rm "s3://${BACKUP_BUCKET}" --recursive 2>/dev/null || true

            VERSIONS_JSON="$(aws s3api list-object-versions --bucket "${BACKUP_BUCKET}" --output json --query '{Objects: Versions[].{Key:Key,VersionId:VersionId}}' 2>/dev/null || echo '{}')"
            OBJECT_COUNT="$(echo "${VERSIONS_JSON}" | python3 -c "import sys,json; d=json.load(sys.stdin); print(len(d.get('Objects') or []))" 2>/dev/null || echo 0)"
            if [[ "${OBJECT_COUNT}" -gt 0 ]]; then
                echo "${VERSIONS_JSON}" > /tmp/mongodb_destroy_versions.json
                aws s3api delete-objects --bucket "${BACKUP_BUCKET}" --delete "file:///tmp/mongodb_destroy_versions.json" >/dev/null 2>&1 || true
                rm -f /tmp/mongodb_destroy_versions.json
            fi

            aws s3api delete-bucket --bucket "${BACKUP_BUCKET}" 2>/dev/null && \
                echo "[OK] Bucket deleted: ${BACKUP_BUCKET}" || \
                echo "[WARN] Could not delete bucket ${BACKUP_BUCKET} — leaving in place"
        else
            echo "[OK] No bucket to clean up (already gone, or none recorded)"
        fi
    fi

    IAM_USER="mongodb-backup-svc"

    if aws iam get-user --user-name "${IAM_USER}" >/dev/null 2>&1; then
        echo "[INFO] Removing IAM user: ${IAM_USER}"

        POLICY_NAMES="$(aws iam list-user-policies --user-name "${IAM_USER}" --query 'PolicyNames[]' --output text 2>/dev/null || true)"
        for POLICY_NAME in ${POLICY_NAMES}; do
            aws iam delete-user-policy --user-name "${IAM_USER}" --policy-name "${POLICY_NAME}" 2>/dev/null || true
        done

        ACCESS_KEYS="$(aws iam list-access-keys --user-name "${IAM_USER}" --query 'AccessKeyMetadata[].AccessKeyId' --output text 2>/dev/null || true)"
        for KEY_ID in ${ACCESS_KEYS}; do
            aws iam delete-access-key --user-name "${IAM_USER}" --access-key-id "${KEY_ID}" 2>/dev/null || true
        done

        aws iam delete-user --user-name "${IAM_USER}" 2>/dev/null && \
            echo "[OK] IAM user deleted: ${IAM_USER}" || \
            echo "[WARN] Could not delete IAM user ${IAM_USER} — leaving in place"
    else
        echo "[OK] No IAM user to clean up (already gone)"
    fi
else
    echo "[INFO] Provider: ${CLOUD_PROVIDER} — no AWS resources to clean up"
fi

echo
echo "=================================================="
echo " MONGODB PLATFORM DESTROYED"
echo "=================================================="
