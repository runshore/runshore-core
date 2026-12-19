#!/usr/bin/env bash
#
# Removes completed backup/PITR/restore Job pods left behind by repeated
# MySQL PITR assessment runs (xb-*, pitr-job-*, restore-job-*). These are
# one-shot Kubernetes Jobs -- confirmed live this session that Kubernetes
# does not garbage-collect their pods once finished, and they accumulate
# indefinitely across repeated runs.
#
# Deletes the owning Job where one exists (removes its pod as a side
# effect, and doesn't leave an orphaned Job object behind), then sweeps
# for any remaining bare pods with a matching name as a belt-and-braces
# pass. Only ever touches Jobs that have actually succeeded / pods that
# have actually completed -- anything still running is left alone.
#
# Safe to re-run at any time.

set -Eeuo pipefail

# Ensure the cloud PITR service is healthy before ordinary stale-job cleanup.
_RECOVER_PITR_SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/recover_pitr_service.sh"
if [[ -f "${_RECOVER_PITR_SCRIPT}" ]]; then
    bash "${_RECOVER_PITR_SCRIPT}" || { echo "[ERROR] MySQL PITR service recovery failed." >&2; exit 1; }
fi


NAMESPACE="${MYSQL_NAMESPACE:-mysql}"

echo
echo "=================================================="
echo " CLEAN UP OLD PITR / BACKUP / RESTORE JOB PODS"
echo "=================================================="
echo
echo "[INFO] Namespace: ${NAMESPACE}"
echo

# Confirmed live this session -- the real naming prefixes Percona's
# operator uses for one-shot backup/restore/PITR job pods.
PITR_NAME_PREFIXES=(
    "xb-"
    "pitr-job-"
    "restore-job-"
)

matches_prefix() {
    local NAME="$1"
    local PREFIX

    for PREFIX in "${PITR_NAME_PREFIXES[@]}"; do
        if [[ "${NAME}" == "${PREFIX}"* ]]; then
            return 0
        fi
    done

    return 1
}

# dbplat-orphan-jobs: a job whose restore / backup no longer exists keeps the operator's
# hold (finalizer internal.percona.com/keep-job) forever -- seen after a restore was
# cancelled. Lift the hold and delete it. Jobs of an existing restore / backup are kept.
CLUSTER="${MYSQL_CLUSTER_NAME:-pxc-db}"
echo "[STEP 0] Release jobs whose restore or backup no longer exists"
echo
ORPHANS=0
if kubectl get pxc-restore -n "${NAMESPACE}" >/dev/null 2>&1 && kubectl get pxc-backup -n "${NAMESPACE}" >/dev/null 2>&1; then
    while IFS=$'\t' read -r JOB_NAME FIN; do
        [[ -z "${JOB_NAME}" || -z "${FIN}" || "${FIN}" == "[]" ]] && continue
        case "${JOB_NAME}" in
            restore-job-*) OWNER="${JOB_NAME#restore-job-}"; OWNER="${OWNER%-"${CLUSTER}"}"; KIND=pxc-restore ;;
            pitr-job-*)    OWNER="${JOB_NAME#pitr-job-}";    OWNER="${OWNER%-"${CLUSTER}"}"; KIND=pxc-restore ;;
            xb-*)          OWNER="${JOB_NAME#xb-}"; KIND=pxc-backup ;;
            *) continue ;;
        esac
        OWNER_CHECK_OUTPUT=""
        if OWNER_CHECK_OUTPUT="$(kubectl get "${KIND}" "${OWNER}" -n "${NAMESPACE}" -o name 2>&1)"; then
            echo "[INFO] ${JOB_NAME}: owner still exists; retaining Job and finalizers."
            continue
        fi

        # A transient API, permission or connectivity error is NOT proof of an orphan.
        case "${OWNER_CHECK_OUTPUT}" in
            *NotFound*|*"not found"*)
                ;;
            *)
                echo "[WARN] Cannot confirm that ${KIND} ${OWNER} is absent; retaining ${JOB_NAME} and all finalizers." >&2
                echo "       kubectl: ${OWNER_CHECK_OUTPUT}" >&2
                continue
                ;;
        esac

        JOB_JSON=""
        if ! JOB_JSON="$(kubectl get job "${JOB_NAME}" -n "${NAMESPACE}" -o json 2>&1)"; then
            echo "[WARN] Cannot read ${JOB_NAME}; retaining its finalizers. ${JOB_JSON}" >&2
            continue
        fi

        FINALIZER_STATE="$(
            printf '%s' "${JOB_JSON}" | python3 -c '
import json, sys
job = json.load(sys.stdin)
finalizers = job.get("metadata", {}).get("finalizers") or []
target = "internal.percona.com/keep-job"
if target not in finalizers:
    print("NO_TARGET")
else:
    print("TARGET")
    print(json.dumps({"metadata": {"finalizers": [
        value for value in finalizers if value != target
    ]}}, separators=(",", ":")))
'
        )" || {
            echo "[WARN] Cannot inspect finalizers for ${JOB_NAME}; leaving it untouched." >&2
            continue
        }

        case "${FINALIZER_STATE}" in
            NO_TARGET)
                echo "[WARN] ${JOB_NAME} has no Percona keep-job finalizer; preserving all remaining finalizers."
                continue
                ;;
            TARGET$'\n'*)
                FINALIZER_PATCH="${FINALIZER_STATE#*$'\n'}"
                ;;
            *)
                echo "[WARN] Unexpected finalizer inspection result for ${JOB_NAME}; leaving it untouched." >&2
                continue
                ;;
        esac

        echo "[INFO] ${JOB_NAME}: owner confirmed absent; removing only internal.percona.com/keep-job."
        if ! kubectl patch job "${JOB_NAME}" -n "${NAMESPACE}" \
                --type=merge -p "${FINALIZER_PATCH}"; then
            echo "[WARN] Finalizer patch failed for ${JOB_NAME}; not requesting deletion." >&2
            continue
        fi

        echo "  \$ kubectl delete job ${JOB_NAME} -n ${NAMESPACE} --ignore-not-found=true --wait=false"
        if kubectl delete job "${JOB_NAME}" -n "${NAMESPACE}" \
                --ignore-not-found=true --wait=false; then
            ORPHANS=$((ORPHANS + 1))
        else
            echo "[WARN] Delete request failed for ${JOB_NAME}; inspect its remaining finalizers." >&2
        fi
    done < <(kubectl get jobs -n "${NAMESPACE}" -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.metadata.finalizers}{"\n"}{end}' 2>/dev/null || true)
    [[ "${ORPHANS}" -eq 0 ]] && echo "[INFO] none"
else
    echo "[INFO] restores/backups cannot be listed right now -- skipped (nothing is released on a guess)"
fi
echo

echo "[STEP 1] Remove completed Jobs matching PITR/backup/restore naming"
echo

JOBS_DELETED=0

while IFS= read -r JOB_NAME; do
    [[ -z "${JOB_NAME}" ]] && continue

    if matches_prefix "${JOB_NAME}"; then
        # dbplat-cleanup-nowait: a job with a finalizer (the operator keeps backup jobs
        # xb-* while their backup exists) is left alone -- deleting it would wait forever
        FIN="$(kubectl get job "${JOB_NAME}" -n "${NAMESPACE}" -o jsonpath='{.metadata.finalizers}' 2>/dev/null || true)"
        if [[ -n "${FIN}" && "${FIN}" != "[]" ]]; then
            echo "[INFO] Kept Job ${JOB_NAME} (held by the operator: ${FIN}; goes with its backup)"
            continue
        fi
        echo "[INFO] Deleting Job: ${JOB_NAME}"
        kubectl delete job "${JOB_NAME}" -n "${NAMESPACE}" --ignore-not-found=true --wait=false
        JOBS_DELETED=$((JOBS_DELETED + 1))
    fi
done < <(
    kubectl get jobs \
        -n "${NAMESPACE}" \
        --field-selector=status.successful=1 \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
        2>/dev/null || true
)

if [[ "${JOBS_DELETED}" -eq 0 ]]; then
    echo "[INFO] No completed PITR/backup/restore Jobs found."
fi

echo
echo "[STEP 2] Remove any remaining completed pods matching the same naming"
echo

PODS_DELETED=0

while IFS= read -r POD_NAME; do
    [[ -z "${POD_NAME}" ]] && continue

    if matches_prefix "${POD_NAME}"; then
        echo "[INFO] Deleting pod: ${POD_NAME}"
        kubectl delete pod "${POD_NAME}" -n "${NAMESPACE}" --ignore-not-found=true --wait=false
        PODS_DELETED=$((PODS_DELETED + 1))
    fi
done < <(
    kubectl get pods \
        -n "${NAMESPACE}" \
        --field-selector=status.phase=Succeeded \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
        2>/dev/null || true
)

if [[ "${PODS_DELETED}" -eq 0 ]]; then
    echo "[INFO] No remaining completed PITR/backup/restore pods found."
fi

echo
echo "=================================================="
echo " CLEANUP COMPLETE"
echo "=================================================="
echo "[INFO] Jobs deleted : ${JOBS_DELETED}"
echo "[INFO] Pods deleted : ${PODS_DELETED}"
echo
