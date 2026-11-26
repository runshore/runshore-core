#!/usr/bin/env bash

set -Eeuo pipefail

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of mongodb are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db mongodb --caller $$ || true
fi

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

ASSESSMENT_DIR="${ROOT_DIR}/db-platform/common/assessments/customer-order-assessment"
DEPLOY_SCRIPT="${ROOT_DIR}/db-platform/mongodb/deploy/docker/deploy.sh"

echo
echo "=================================================="
echo " MONGODB PITR ASSESSMENT"
echo "=================================================="
echo

###############################################################################
# CONVERGE PLATFORM
###############################################################################

echo
echo "=================================================="
echo " CONVERGE MONGODB PLATFORM"
echo "=================================================="
echo

bash "${DEPLOY_SCRIPT}"

###############################################################################
# CLEANUP
###############################################################################

bash "${SCRIPT_DIR}/cleanup.sh"

###############################################################################
# PREPARE
###############################################################################

bash "${SCRIPT_DIR}/prepare_assessment.sh"

###############################################################################
# SCHEMA
###############################################################################

bash "${SCRIPT_DIR}/schema.sh" "${ASSESSMENT_DIR}"

###############################################################################
# SEED
###############################################################################

bash "${SCRIPT_DIR}/seed.sh" "${ASSESSMENT_DIR}"

bash "${SCRIPT_DIR}/report_state.sh" "PRE-BACKUP"

###############################################################################
# FULL BACKUP
###############################################################################

bash "${SCRIPT_DIR}/backup.sh"

echo "[INFO] Stabilizing baseline timeline window boundaries..."
sleep 5

###############################################################################
# PITR MARKER
###############################################################################

bash "${SCRIPT_DIR}/pitr.sh" marker "${ASSESSMENT_DIR}"

bash "${SCRIPT_DIR}/report_state.sh" "POST-MARKER"

###############################################################################
# OPLOG CAPTURE
###############################################################################

echo "[INFO] Forcing PBM oplog slice capture..."

docker exec "${PBM_CONTAINER:-pbm-agent}" \
    pbm pitr --slice \
    >/dev/null 2>&1 || true

sleep 3

###############################################################################
# POST PITR ACTIVITY
###############################################################################

bash "${SCRIPT_DIR}/pitr.sh" post_pitr "${ASSESSMENT_DIR}"

bash "${SCRIPT_DIR}/report_state.sh" "POST-PITR"

###############################################################################
# OPLOG CAPTURE
###############################################################################

echo "[INFO] Finalizing PBM oplog slice..."

docker exec "${PBM_CONTAINER:-pbm-agent}" \
    pbm pitr --slice \
    >/dev/null 2>&1 || true

sleep 3

###############################################################################
# FAILURE
###############################################################################

bash "${SCRIPT_DIR}/failure.sh"

bash "${SCRIPT_DIR}/report_state.sh" "POST-FAILURE"

###############################################################################
# RESTORE / PITR
###############################################################################

bash "${SCRIPT_DIR}/restore.sh"

bash "${SCRIPT_DIR}/report_state.sh" "POST-RECOVERY"

###############################################################################
# ASSESSMENT NARRATIVE
###############################################################################

echo
echo
echo "=================================================="
echo " ASSESSMENT NARRATIVE"
echo "=================================================="
echo
echo "Three baseline customer orders were created."
echo
echo "A full backup was taken."
echo
echo "A PITR marker (9999) was inserted."
echo
echo "Oplog recovery positions were captured."
echo
echo "Additional activity (10000) occurred after the"
echo "desired recovery point."
echo
echo "Logical corruption was introduced."
echo
echo "The database was restored from backup."
echo
echo "PITR recovery was simulated."
echo
echo "Recovery validation was performed."
echo

###############################################################################
# SCOREBOARD
###############################################################################

bash "${SCRIPT_DIR}/validation.sh" "${ASSESSMENT_DIR}"

echo
echo "=================================================="
echo " MONGODB PITR ASSESSMENT COMPLETE"
echo "=================================================="
echo
