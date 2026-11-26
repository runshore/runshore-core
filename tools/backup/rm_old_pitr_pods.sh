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

echo "[STEP 1] Remove completed Jobs matching PITR/backup/restore naming"
echo

JOBS_DELETED=0

while IFS= read -r JOB_NAME; do
    [[ -z "${JOB_NAME}" ]] && continue

    if matches_prefix "${JOB_NAME}"; then
        echo "[INFO] Deleting Job: ${JOB_NAME}"
        kubectl delete job "${JOB_NAME}" -n "${NAMESPACE}" --ignore-not-found=true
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
        kubectl delete pod "${POD_NAME}" -n "${NAMESPACE}" --ignore-not-found=true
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
