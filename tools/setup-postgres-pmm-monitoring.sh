#!/usr/bin/env bash

###############################################################################
# RunShore - PostgreSQL PMM Monitoring Setup
#
# PURPOSE
#   Creates or updates a dedicated PostgreSQL monitoring account for PMM 3,
#   stores its credentials in a separate Kubernetes Secret, and configures
#   the standalone PostgreSQL PMM registration utility to use that account.
#
#   The script then refreshes the PostgreSQL registration in PMM and verifies
#   that both PostgreSQL monitoring agents are running.
#
# IMPORTANT
#   - Does not modify the original repository registration script.
#   - Does not change the Django application account.
#   - Reuses the existing PMM password Secret on subsequent runs.
#   - Can be run repeatedly without failing because the utility is already
#     configured to use the dedicated PMM Secret.
###############################################################################

set -Eeuo pipefail

###############################################################################
# 1. Define repository paths and Kubernetes resources
###############################################################################

# Resolve the repository root from this script's location.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Move to the repository root so all script paths are predictable.
cd "${REPO_ROOT}"

# Kubernetes namespaces and resource names.
POSTGRES_NAMESPACE="postgres"
CLUSTER_NAME="platform-postgres"
POSTGRES_POD="platform-postgres-1"

PMM_NAMESPACE="pmm"
PMM_POD="pmm-0"

# Dedicated Kubernetes Secret for the PMM monitoring account.
PMM_SECRET="${CLUSTER_NAME}-pmm"

# Standalone utilities. The original observability registration scripts
# are deliberately left untouched.
REGISTER_SCRIPT="${REPO_ROOT}/tools/register-postgres-pmm.sh"
UNREGISTER_SCRIPT="${REPO_ROOT}/tools/unregister-postgres-pmm.sh"

###############################################################################
# 2. Check prerequisites
###############################################################################

echo
echo "=================================================="
echo " POSTGRESQL PMM MONITORING SETUP"
echo "=================================================="

# Confirm that kubectl is available.
if ! command -v kubectl >/dev/null 2>&1; then
    echo "[ERROR] kubectl is not installed or not in PATH."
    exit 1
fi

# Confirm that the standalone registration utilities exist.
if [[ ! -f "${REGISTER_SCRIPT}" ]]; then
    echo "[ERROR] Missing ${REGISTER_SCRIPT}"
    exit 1
fi

if [[ ! -f "${UNREGISTER_SCRIPT}" ]]; then
    echo "[ERROR] Missing ${UNREGISTER_SCRIPT}"
    exit 1
fi

# Check that the PostgreSQL and PMM pods are available.
kubectl get pod "${POSTGRES_POD}" -n "${POSTGRES_NAMESPACE}" >/dev/null
kubectl get pod "${PMM_POD}" -n "${PMM_NAMESPACE}" >/dev/null

echo "[PASS] Kubernetes resources and utility scripts found."

###############################################################################
# 3. Obtain or generate the dedicated PMM password
###############################################################################

echo
echo "[STEP 1] Prepare PMM monitoring credentials"

# Reuse the existing Secret password when one is already present.
# This prevents a repeat run from unexpectedly rotating the password.
if kubectl get secret "${PMM_SECRET}" -n "${POSTGRES_NAMESPACE}" \
    >/dev/null 2>&1; then

    PMM_PASSWORD="$(
        kubectl get secret "${PMM_SECRET}" \
            -n "${POSTGRES_NAMESPACE}" \
            -o jsonpath='{.data.password}' |
        base64 --decode
    )"

    if [[ -z "${PMM_PASSWORD}" ]]; then
        echo "[ERROR] Existing PMM Secret has an empty password."
        exit 1
    fi

    echo "[OK] Reusing the existing PMM monitoring password."

else
    # Generate a strong random password when creating the account initially.
    PMM_PASSWORD="$(openssl rand -hex 32)"

    echo "[OK] Generated a new PMM monitoring password."
fi

###############################################################################
# 4. Create or update the dedicated PostgreSQL monitoring account
###############################################################################

echo
echo "[STEP 2] Configure PostgreSQL monitoring account"

# Connect to the PostgreSQL primary from inside its pod.
# Create the pmm role if it does not exist, or update it if it already exists.
#
# The generated password contains hexadecimal characters only, avoiding
# SQL quoting problems when it is inserted into this SQL statement.
kubectl exec -i \
    -n "${POSTGRES_NAMESPACE}" \
    "${POSTGRES_POD}" -- \
    psql -v ON_ERROR_STOP=1 -U postgres -d postgres <<SQL
DO \$\$
BEGIN
    IF EXISTS (
        SELECT 1 FROM pg_roles WHERE rolname = 'pmm'
    ) THEN
        ALTER ROLE pmm
            WITH LOGIN SUPERUSER PASSWORD '${PMM_PASSWORD}';
    ELSE
        CREATE ROLE pmm
            WITH LOGIN SUPERUSER PASSWORD '${PMM_PASSWORD}';
    END IF;
END
\$\$;
SQL

echo "[PASS] PostgreSQL PMM monitoring account configured."

###############################################################################
# 5. Store the credentials in a separate Kubernetes Secret
###############################################################################

echo
echo "[STEP 3] Store PMM credentials in Kubernetes"

# Create a temporary protected file so the password is not printed to
# the terminal. The file is removed automatically when the script exits.
SECRET_FILE="$(mktemp)"
chmod 600 "${SECRET_FILE}"

cleanup() {
    rm -f "${SECRET_FILE}"
    unset PMM_PASSWORD || true
}

trap cleanup EXIT

# These keys match the credential fields expected by the registration utility.
cat > "${SECRET_FILE}" <<EOF
username=pmm
password=${PMM_PASSWORD}
dbname=postgres
database=postgres
EOF

# Apply the Secret. This creates it if missing or updates it if present.
kubectl create secret generic "${PMM_SECRET}" \
    -n "${POSTGRES_NAMESPACE}" \
    --from-env-file="${SECRET_FILE}" \
    --dry-run=client -o yaml |
kubectl apply -f -

echo "[PASS] Dedicated PMM Kubernetes Secret configured."

# Remove the temporary file as soon as it has been applied.
rm -f "${SECRET_FILE}"

###############################################################################
# 6. Update the standalone registration utility safely
###############################################################################

echo
echo "[STEP 4] Check standalone registration utility"

# The standalone utility must read credentials from:
#   platform-postgres-pmm
#
# Its previous configuration used:
#   platform-postgres-app
#
# This Python block accepts either state. If already configured correctly,
# it makes no change. If still using the old application Secret, it updates
# only the standalone utility.
#
# A backup is created before making any modification.
python3 - "${REGISTER_SCRIPT}" <<'PY'
from pathlib import Path
import shutil
import sys
from datetime import datetime

script_path = Path(sys.argv[1])
source = script_path.read_text()

# Find the active assignment, excluding commented-out examples.
assignments = [
    line
    for line in source.splitlines()
    if "POSTGRES_APP_SECRET=" in line
    and not line.lstrip().startswith("#")
]

if len(assignments) != 1:
    raise SystemExit(
        "[ERROR] Expected exactly one active POSTGRES_APP_SECRET assignment. "
        "No change made."
    )

assignment = assignments[0]

# Already configured: leave the utility unchanged.
if "${CLUSTER_NAME}-pmm" in assignment:
    print("[PASS] Standalone utility already uses the PMM Secret.")

# Old configuration: replace only the application Secret suffix.
elif "${CLUSTER_NAME}-app" in assignment:
    backup = script_path.with_name(
        script_path.name + ".bak." + datetime.now().strftime("%Y%m%d_%H%M%S")
    )

    shutil.copy2(script_path, backup)

    updated_assignment = assignment.replace(
        "${CLUSTER_NAME}-app",
        "${CLUSTER_NAME}-pmm"
    )

    script_path.write_text(
        source.replace(assignment, updated_assignment, 1)
    )

    print("[PASS] Standalone utility updated to use the PMM Secret.")
    print(f"[INFO] Backup created: {backup}")

else:
    raise SystemExit(
        "[ERROR] Unrecognised POSTGRES_APP_SECRET assignment. "
        "No change made."
    )
PY

###############################################################################
# 7. Remove any existing PostgreSQL PMM registration
###############################################################################

echo
echo "[STEP 5] Refresh PostgreSQL PMM registration"

# The registration utility refuses to create a duplicate service.
# Therefore, remove the existing service first.
#
# The unregister utility may return a non-zero status if the service is
# already absent. We check PMM inventory afterwards instead of treating
# that message alone as a failure.
UNREGISTER_STATUS=0

bash "${UNREGISTER_SCRIPT}" || UNREGISTER_STATUS=$?

if [[ "${UNREGISTER_STATUS}" -ne 0 ]]; then
    echo "[INFO] Unregister returned status ${UNREGISTER_STATUS}."
    echo "[INFO] Checking PMM inventory to confirm the actual state."
fi

# Read PMM inventory directly from the PMM server.
PMM_INVENTORY="$(
    kubectl exec -n "${PMM_NAMESPACE}" "${PMM_POD}" -- \
        pmm-admin list
)"

# Stop if the PostgreSQL service is still registered.
if printf '%s\n' "${PMM_INVENTORY}" |
    grep -Eq 'PostgreSQL[[:space:]]+platform-postgres([[:space:]]|$)'; then

    echo "[ERROR] PostgreSQL service is still registered in PMM."
    echo "[ERROR] Registration has not been attempted."
    exit 1
fi

echo "[OK] Existing PostgreSQL registration is absent."

###############################################################################
# 8. Register PostgreSQL using the dedicated PMM account
###############################################################################

echo
echo "[STEP 6] Register PostgreSQL with PMM"

# The standalone utility now reads the username and password from
# platform-postgres-pmm rather than the Django application Secret.
bash "${REGISTER_SCRIPT}"

###############################################################################
# 9. Verify registration and monitoring agents
###############################################################################

echo
echo "[STEP 7] Verify PostgreSQL monitoring"

# Read the latest PMM inventory after registration.
PMM_INVENTORY="$(
    kubectl exec -n "${PMM_NAMESPACE}" "${PMM_POD}" -- \
        pmm-admin list
)"

# Confirm that the PostgreSQL service appears in PMM inventory.
if ! printf '%s\n' "${PMM_INVENTORY}" |
    grep -Eq 'PostgreSQL[[:space:]]+platform-postgres([[:space:]]|$)'; then

    echo "[ERROR] PostgreSQL service was not found in PMM inventory."
    exit 1
fi

# Confirm that the PostgreSQL metrics exporter is running.
if ! printf '%s\n' "${PMM_INVENTORY}" |
    grep -Eq 'postgres_exporter[[:space:]]+Running'; then

    echo "[ERROR] PostgreSQL exporter is not reporting Running."
    exit 1
fi

# Confirm that the PostgreSQL Query Analytics agent is running.
if ! printf '%s\n' "${PMM_INVENTORY}" |
    grep -Eq 'postgresql_pgstatements_agent[[:space:]]+Running'; then

    echo "[ERROR] PostgreSQL pg_stat_statements agent is not reporting Running."
    exit 1
fi

echo
echo "=================================================="
echo " POSTGRESQL PMM SETUP COMPLETED"
echo "=================================================="
echo "[PASS] Dedicated PostgreSQL PMM account configured."
echo "[PASS] Dedicated Kubernetes Secret configured."
echo "[PASS] Standalone registration utility configured."
echo "[PASS] PostgreSQL service registered in PMM."
echo "[PASS] PostgreSQL exporter Running."
echo "[PASS] PostgreSQL QAN agent Running."
echo "=================================================="

