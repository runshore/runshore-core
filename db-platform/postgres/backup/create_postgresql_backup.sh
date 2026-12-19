#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# REPOSITORY DISCOVERY
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"

###############################################################################
# LOGGING
###############################################################################

LOG_DIR="${RESOURCE_LOG_DIR}"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

LOG_FILE="${LOG_DIR}/create_postgresql_backup_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# HEADER
###############################################################################

echo "=================================================="
echo " CREATE POSTGRESQL BACKUP"
echo "=================================================="

echo "[INFO] Repository Root : ${REPO_ROOT}"
echo "[INFO] Log file        : ${LOG_FILE}"

NAMESPACE="postgres"

############################################
# STEP 1 — Discover PostgreSQL cluster
############################################

echo
echo "[STEP 1] Discover PostgreSQL cluster"
echo

kubectl get cluster \
-n "${NAMESPACE}"

echo
echo "[OK] PostgreSQL cluster discovered"

############################################
# STEP 2 — Create backup resource
############################################

echo
echo "[STEP 2] Create backup resource"
echo

BACKUP_NAME="platform-postgres-backup-$(date +%Y%m%d%H%M%S)"

cat <<BACKUP_YAML | kubectl apply -f -
apiVersion: postgresql.cnpg.io/v1
kind: Backup
metadata:
  name: ${BACKUP_NAME}
  namespace: ${NAMESPACE}
spec:
  cluster:
    name: platform-postgres
BACKUP_YAML

echo
echo "[OK] Backup resource created"

############################################
# STEP 3 — Wait for backup completion
############################################

echo
echo "[STEP 3] Wait for backup completion"
echo

for attempt in {1..60}
do
    PHASE=$(
    kubectl get backup \
    "${BACKUP_NAME}" \
    -n "${NAMESPACE}" \
    -o jsonpath='{.status.phase}' \
    2>/dev/null || true
    )

    echo "[INFO] Backup phase: ${PHASE}"

    if [[ "${PHASE}" == "completed" ]]
    then
        echo "[OK] Backup completed"
        break
    fi

    sleep 10
done

############################################
# STEP 4 — Display backup resources
############################################

echo
echo "[STEP 4] Display backup resources"
echo

kubectl get backups \
-n "${NAMESPACE}"

############################################
# STEP 5 — Describe backup
############################################

echo
echo "[STEP 5] Describe backup"
echo

kubectl describe backup \
"${BACKUP_NAME}" \
-n "${NAMESPACE}"

############################################
# STEP 6 — Validate backup YAML
############################################

echo
echo "[STEP 6] Validate backup YAML"
echo

kubectl get backup \
"${BACKUP_NAME}" \
-n "${NAMESPACE}" \
-o yaml

############################################
# COMPLETE
############################################

echo
echo "=================================================="
echo " POSTGRESQL BACKUP COMPLETE"
echo "=================================================="

echo
echo "[INFO] Backup name : ${BACKUP_NAME}"
echo "[INFO] Log file    : ${LOG_FILE}"
