#!/usr/bin/env bash

set -Eeuo pipefail

__DESTROY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "${__DESTROY_ROOT}/shared/lib/idempotent_destroy.sh"
stop_workload_if_present "${__DESTROY_ROOT}" mysql kubernetes || exit 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/mysql.env"

MYSQL_NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
PXC_CLUSTER_NAME="${PXC_CLUSTER_NAME:-cluster1}"

echo
echo "======================================"
echo " DESTROY MYSQL"
echo "======================================"
echo
echo "Idempotent -- safe to re-run. Explicitly clears every finalizer"
echo "class found to block namespace deletion this session (PVC"
echo "protection, Percona's backup-job keep-job finalizer), plus a"
echo "generic catch-all for anything else still blocking at the end."
echo "If the active scope is aws, also removes the real S3 backup bucket"
echo "and IAM user provisioned by setup_mysql_backup_creds.sh -- a real"
echo "gap confirmed this session (bucket/user survived every previous"
echo "destroy, including via the UI's own Destroy button)."

echo
echo "[STEP 1] Validate tooling"

command -v kubectl >/dev/null
command -v helm >/dev/null

echo "[OK] kubectl available"
echo "[OK] helm available"

echo
echo "[STEP 2] Validate Kubernetes API"

if ! kubectl get --raw='/readyz' \
    --request-timeout=10s >/dev/null 2>&1
then
    echo "[INFO] Kubernetes API unavailable"
    echo "[OK] Kubernetes platform already absent"
    exit 0
fi

echo "[OK] Kubernetes API reachable"

# strip_finalizers <resource-type> <namespace>
# Generic helper: remove finalizers from every object of a given type in
# a namespace, then delete it outright. Safe on empty/absent resources.
strip_finalizers() {
    local RESOURCE_TYPE="$1"
    local NS="$2"

    kubectl get "${RESOURCE_TYPE}" -n "${NS}" -o name 2>/dev/null | \
        while IFS= read -r OBJ; do
            [[ -n "${OBJ}" ]] || continue
            kubectl patch "${OBJ}" -n "${NS}" \
                --type=json \
                -p='[{"op": "remove", "path": "/metadata/finalizers"}]' \
                2>/dev/null || true
            kubectl delete "${OBJ}" -n "${NS}" \
                --ignore-not-found=true --grace-period=0 --force \
                2>/dev/null || true
        done
}

echo
echo "[STEP 3] Remove PXC clusters"

if kubectl get crd perconaxtradbclusters.pxc.percona.com \
    >/dev/null 2>&1
then
    CLUSTERS="$(
        kubectl get pxc -A \
        -o jsonpath='{range .items[*]}{.metadata.namespace}{"|"}{.metadata.name}{"\n"}{end}' \
        2>/dev/null || true
    )"

    while IFS='|' read -r NS NAME
    do
        [[ -n "${NAME}" ]] || continue

        echo "[INFO] Deleting ${NS}/${NAME}"

        kubectl delete pxc "${NAME}" \
            -n "${NS}" \
            --ignore-not-found=true \
            --wait=false
    done <<< "${CLUSTERS}"
else
    echo "[OK] PXC CRD absent"
fi

echo
echo "[STEP 3a] Remove MinIO backup storage"
# MinIO is deployed via a raw kubectl apply (deploy_minio.sh), not a Helm
# release — [STEP 4]'s Helm-release cleanup below only matches releases
# named percona|pxc, so MinIO's Deployment/PVC/Service have no explicit
# cleanup path unless named directly here. Explicit, by name, same
# principle already applied to Postgres's MinIO teardown.
kubectl delete deployment minio \
    -n "${MYSQL_NAMESPACE}" \
    --ignore-not-found=true \
    --wait=false

kubectl delete pvc minio-data \
    -n "${MYSQL_NAMESPACE}" \
    --ignore-not-found=true \
    --wait=false

kubectl delete service minio \
    -n "${MYSQL_NAMESPACE}" \
    --ignore-not-found=true

echo
echo "[STEP 3b] Remove PXC backup resources"
# NEW this pass: PerconaXtraDBClusterBackup CRs (created by repeated
# assessment runs during this session's testing) were never explicitly
# deleted before -- only their underlying Jobs were found stuck. Clear
# the CRs themselves too, in case they carry their own finalizers.
if kubectl get crd perconaxtradbclusterbackups.pxc.percona.com \
    >/dev/null 2>&1
then
    strip_finalizers perconaxtradbclusterbackup "${MYSQL_NAMESPACE}"
    echo "[OK] Backup resources cleared"
else
    echo "[OK] Backup CRD absent"
fi

echo
echo "[STEP 3c] Discover and remove all namespaced resources before PVC deletion"
# The namespace is the lifecycle boundary. Do not hard-code individual
# workloads such as async replication: discover the actual namespaced
# resources present in this namespace.
#
# PVCs are deliberately excluded from this pass. A Pod using a PVC can keep
# kubernetes.io/pvc-protection attached while the workload is terminating.
# Storage is therefore handled only after all namespace Pods are gone.
#
# Events and metrics are observational/derived resources and are not part of
# application teardown.

RESOURCE_TYPES="$(
    kubectl api-resources \
        --verbs=list \
        --namespaced \
        -o name 2>/dev/null |
    sort -u || true
)"

while IFS= read -r RESOURCE_TYPE
do
    [[ -n "${RESOURCE_TYPE}" ]] || continue

    case "${RESOURCE_TYPE}" in
        events|events.events.k8s.io|pods.metrics.k8s.io)
            continue
            ;;
        persistentvolumeclaims|pvc)
            continue
            ;;
    esac

    OBJECTS="$(
        kubectl get "${RESOURCE_TYPE}" \
            -n "${MYSQL_NAMESPACE}" \
            -o name \
            --ignore-not-found=true \
            2>/dev/null || true
    )"

    while IFS= read -r OBJ
    do
        [[ -n "${OBJ}" ]] || continue

        echo "[INFO] Requesting deletion of ${OBJ}"

        kubectl delete "${OBJ}" \
            -n "${MYSQL_NAMESPACE}" \
            --ignore-not-found=true \
            --wait=false \
            2>/dev/null || true
    done <<< "${OBJECTS}"

done <<< "${RESOURCE_TYPES}"

echo
echo "[STEP 3d] Wait for ALL namespace Pods to actually terminate"
WAIT_ELAPSED=0
WAIT_TIMEOUT=60

while [[ "${WAIT_ELAPSED}" -lt "${WAIT_TIMEOUT}" ]]
do
    REMAINING="$(
        kubectl get pods \
            -n "${MYSQL_NAMESPACE}" \
            --no-headers \
            2>/dev/null |
        awk 'NF {count++} END {print count+0}'
    )"

    if [[ "${REMAINING}" -eq 0 ]]
    then
        break
    fi

    echo "[INFO] ${REMAINING} Pod(s) still present in ${MYSQL_NAMESPACE}"
    sleep 3
    WAIT_ELAPSED=$((WAIT_ELAPSED + 3))
done

if [[ "${WAIT_ELAPSED}" -ge "${WAIT_TIMEOUT}" ]]
then
    REMAINING_PODS="$(
        kubectl get pods \
            -n "${MYSQL_NAMESPACE}" \
            -o name \
            --ignore-not-found=true \
            2>/dev/null || true
    )"

    if [[ -n "${REMAINING_PODS}" ]]
    then
        echo "[WARN] Pods did not fully terminate within ${WAIT_TIMEOUT}s."
        echo "[WARN] Force-removing remaining Pods."

        while IFS= read -r POD
        do
            [[ -n "${POD}" ]] || continue

            kubectl delete "${POD}" \
                -n "${MYSQL_NAMESPACE}" \
                --grace-period=0 \
                --force \
                --ignore-not-found=true \
                2>/dev/null || true
        done <<< "${REMAINING_PODS}"
    fi
else
    echo "[OK] All namespace Pods terminated"
fi

echo
echo "[STEP 3e] Remove PVCs after workload termination"
# PVC deletion is intentionally after the namespace-wide workload teardown
# and Pod wait. This prevents an active async-replica or other workload from
# holding kubernetes.io/pvc-protection while destroy waits on storage.

PVC_OBJECTS="$(
    kubectl get pvc \
        -n "${MYSQL_NAMESPACE}" \
        -o name \
        --ignore-not-found=true \
        2>/dev/null || true
)"

while IFS= read -r PVC
do
    [[ -n "${PVC}" ]] || continue

    echo "[INFO] Requesting deletion of ${PVC}"

    kubectl delete "${PVC}" \
        -n "${MYSQL_NAMESPACE}" \
        --ignore-not-found=true \
        --wait=false \
        2>/dev/null || true
done <<< "${PVC_OBJECTS}"

echo
echo "[STEP 3f] Force-clear any remaining Jobs with stuck finalizers"
# Backup Job objects can carry internal.percona.com/keep-job. Strip the
# finalizer only after workloads have been given a normal deletion path.
strip_finalizers jobs "${MYSQL_NAMESPACE}"

# Second real finalizer issue found this session: backup Job objects
# carry internal.percona.com/keep-job, meant to preserve job history --
# but once the operator (which owns clearing it) is removed in Step 4,
# nothing is left to process it, and the namespace gets stuck exactly
# like the PVC case did. Strip the finalizer directly rather than rely
# on a controller that's already gone by that point.
strip_finalizers jobs "${MYSQL_NAMESPACE}"

echo
echo "[STEP 4] Remove Percona Helm releases"

RELEASES="$(
    helm list -A --no-headers 2>/dev/null |
    awk 'tolower($0) ~ /percona|pxc/ {print $1 "|" $2}' || true
)"

while IFS='|' read -r RELEASE NS
do
    [[ -n "${RELEASE}" ]] || continue

    echo "[INFO] Removing ${RELEASE} from ${NS}"

    helm uninstall "${RELEASE}" \
        -n "${NS}" \
        --no-hooks \
        --timeout 30s || true
done <<< "${RELEASES}"

echo
echo "[STEP 5] Remove Percona webhooks"

kubectl get validatingwebhookconfiguration \
    -o name 2>/dev/null |
grep -Ei 'percona|pxc' |
while IFS= read -r WEBHOOK
do
    [[ -n "${WEBHOOK}" ]] || continue

    kubectl delete "${WEBHOOK}" \
        --ignore-not-found=true \
        --wait=false
done || true

echo
echo "[STEP 6] Remove MySQL namespaces"

kubectl delete namespace "${MYSQL_NAMESPACE}" \
    --ignore-not-found=true \
    --wait=false

kubectl delete namespace database \
    --ignore-not-found=true \
    --wait=false

echo
echo "[STEP 7] Verify namespaces actually terminate (not just requested)"
# FIX: everything before this point requested deletion but never
# confirmed it actually completed -- exactly why this got stuck twice
# this session without the script itself ever reporting a problem.
# Poll for real completion; if still stuck after the timeout, strip
# finalizers from every object of every namespaced resource type still
# present as a final, generic catch-all.
#
# FIX (confirmed live 2026-09-30): this block used to be hard-coded to
# MYSQL_NAMESPACE only. The "database" namespace deleted in STEP 6 above
# got no verification at all -- pure fire-and-forget -- which is why a
# deploy right after a destroy could fail once (racing a namespace still
# Terminating) and then succeed on retry once it had actually finished
# in the background. Generalized into a function so BOTH namespaces get
# the same wait / sweep / forced-finalize escalation. Behaviour for
# MYSQL_NAMESPACE is unchanged: same 60s timeout, same escalation steps.

wait_for_namespace_removed() {
    local ns="$1"
    local timeout="${2:-60}"
    local elapsed=0

    while [[ "${elapsed}" -lt "${timeout}" ]]; do
        if ! kubectl get namespace "${ns}" >/dev/null 2>&1; then
            echo "[OK] Namespace ${ns} fully removed"
            return 0
        fi
        sleep 3
        elapsed=$((elapsed + 3))
    done

    if ! kubectl get namespace "${ns}" >/dev/null 2>&1; then
        echo "[OK] Namespace ${ns} fully removed"
        return 0
    fi

    echo "[WARN] Namespace ${ns} still present after ${timeout}s -- running generic finalizer sweep."
    for RESOURCE_TYPE in $(kubectl api-resources --verbs=list --namespaced -o name 2>/dev/null); do
        strip_finalizers "${RESOURCE_TYPE}" "${ns}" 2>/dev/null || true
    done
    kubectl delete namespace "${ns}" --ignore-not-found=true --wait=false 2>/dev/null || true

    sleep 5
    if kubectl get namespace "${ns}" >/dev/null 2>&1; then
        echo "[WARN] Namespace ${ns} still terminating after generic sweep."
        echo "[WARN] Forcing via direct finalizer patch (last resort)."
        # Real, standard technique for a namespace stuck in Terminating after
        # all its content is genuinely gone: the namespace object itself can
        # carry its own spec.finalizers (independent of any resource inside
        # it), and normal `kubectl delete` can't clear those. Patch them
        # directly via the API's own /finalize subresource.
        local finalize_file="/tmp/${ns}-ns-finalize.json"
        kubectl get namespace "${ns}" -o json 2>/dev/null | \
            python3 -c "import sys,json; d=json.load(sys.stdin); d['spec']['finalizers']=[]; print(json.dumps(d))" > "${finalize_file}" 2>/dev/null

        if [[ -s "${finalize_file}" ]]; then
            kubectl proxy --port=8765 >/dev/null 2>&1 &
            local proxy_pid=$!
            sleep 2
            curl -s -k -X PUT \
                "http://127.0.0.1:8765/api/v1/namespaces/${ns}/finalize" \
                -H "Content-Type: application/json" \
                --data-binary @"${finalize_file}" >/dev/null 2>&1 || true
            kill "${proxy_pid}" 2>/dev/null || true
            rm -f "${finalize_file}"

            sleep 3
            if kubectl get namespace "${ns}" >/dev/null 2>&1; then
                echo "[WARN] Namespace ${ns} still present even after forced finalize."
                echo "[WARN] Check manually: kubectl get namespace ${ns} -o json | jq .status"
            else
                echo "[OK] Namespace ${ns} removed after forced finalize"
            fi
        else
            echo "[WARN] Could not build finalize payload for ${ns} (namespace may have already cleared)."
        fi
    else
        echo "[OK] Namespace ${ns} removed after generic sweep"
    fi
}

wait_for_namespace_removed "${MYSQL_NAMESPACE}" 60
wait_for_namespace_removed "database" 60

echo
echo "[STEP 8] Clean up real AWS backup resources (if provider=aws)"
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
    SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mysql_secrets.env"

    if [[ -f "${SECRETS_ENV}" ]]; then
        BACKUP_BUCKET="$(grep "^MYSQL_BACKUP_BUCKET=" "${SECRETS_ENV}" | cut -d= -f2-)"
        ACTIVE_PXC_BUCKET="${BACKUP_BUCKET}"
        CURRENT_KUBE_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"
        case "$CURRENT_KUBE_CONTEXT" in
            *database-assessment-platform-eks*)
                CONTEXT_ACCOUNT="$(printf '%s' "$CURRENT_KUBE_CONTEXT" | sed -nE 's#^arn:aws:eks:[^:]+:([0-9]{12}):cluster/.*#\1#p')"
                AWS_ACCOUNT="$(aws sts get-caller-identity --query Account --output text 2>/dev/null || true)"
                if [[ -z "$CONTEXT_ACCOUNT" || "$AWS_ACCOUNT" != "$CONTEXT_ACCOUNT" ]]; then
                    echo "[WARN] AWS identity does not match EKS context; preserving backup bucket."
                    ACTIVE_PXC_BUCKET="${BACKUP_BUCKET}"
                elif PXC_QUERY="$(kubectl -n mysql get pxc pxc-db -o jsonpath='{.spec.backup.storages.s3-backup.s3.bucket}' 2>&1)"; then
                    ACTIVE_PXC_BUCKET="$PXC_QUERY"
                    # An empty field is ambiguous: protect the configured bucket.
                    [[ -n "$ACTIVE_PXC_BUCKET" ]] || ACTIVE_PXC_BUCKET="${BACKUP_BUCKET}"
                else
                    case "$PXC_QUERY" in
                        *NotFound*|*"not found"*) ACTIVE_PXC_BUCKET="" ;;
                        *) echo "[WARN] Cannot verify PXC/finalizer state (${PXC_QUERY}); preserving backup bucket."; ACTIVE_PXC_BUCKET="${BACKUP_BUCKET}" ;;
                    esac
                fi
                ;;
            *) echo "[WARN] Not on the expected EKS context; preserving backup bucket." ;;
        esac

        if [[ -n "${BACKUP_BUCKET}" && "${ACTIVE_PXC_BUCKET}" == "${BACKUP_BUCKET}" ]]; then

            echo "[WARN] PXC still references the backup bucket; preserving it until the PXC resource and any finalizers are gone."

        elif [[ -n "${BACKUP_BUCKET}" ]] && aws s3api head-bucket --bucket "${BACKUP_BUCKET}" 2>/dev/null; then
            echo "[INFO] Emptying and deleting bucket: ${BACKUP_BUCKET}"

            aws s3 rm "s3://${BACKUP_BUCKET}" --recursive 2>/dev/null || true

            VERSIONS_JSON="$(aws s3api list-object-versions --bucket "${BACKUP_BUCKET}" --output json --query '{Objects: Versions[].{Key:Key,VersionId:VersionId}}' 2>/dev/null || echo '{}')"
            OBJECT_COUNT="$(echo "${VERSIONS_JSON}" | python3 -c "import sys,json; d=json.load(sys.stdin); print(len(d.get('Objects') or []))" 2>/dev/null || echo 0)"
            if [[ "${OBJECT_COUNT}" -gt 0 ]]; then
                echo "${VERSIONS_JSON}" > /tmp/mysql_destroy_versions.json
                aws s3api delete-objects --bucket "${BACKUP_BUCKET}" --delete "file:///tmp/mysql_destroy_versions.json" >/dev/null 2>&1 || true
                rm -f /tmp/mysql_destroy_versions.json
            fi

            aws s3api delete-bucket --bucket "${BACKUP_BUCKET}" 2>/dev/null && \
                echo "[OK] Bucket deleted: ${BACKUP_BUCKET}" || \
                echo "[WARN] Could not delete bucket ${BACKUP_BUCKET} — leaving in place"
        else
            echo "[OK] No bucket to clean up (already gone, or none recorded)"
        fi
    fi

    IAM_USER="mysql-backup-svc"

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
echo "======================================"
echo " MYSQL TEARDOWN COMPLETE"
echo "======================================"
