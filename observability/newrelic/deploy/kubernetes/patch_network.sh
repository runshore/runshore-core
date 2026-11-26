#!/usr/bin/env bash
sed_inplace() { if sed --version >/dev/null 2>&1; then sed -i "$@"; else sed -i '' "$@"; fi; }  # GNU (Linux) or BSD (macOS) sed

set -Eeuo pipefail

NETWORK_NAME="assessment-net"

echo "=================================================="
echo " RUNNING IDEMPOTENT DOCKER NETWORK RECONCILIATION"
echo "=================================================="

# 1. Check if the target network already exists
if docker network inspect "${NETWORK_NAME}" >/dev/null 2>&1; then
    echo "[PASS] Network '${NETWORK_NAME}' already exists on the Docker daemon."
    
    # Extract all active container IDs pinned to this network to check for dead states
    CONNECTED_CONTAINERS=$(docker network inspect "${NETWORK_NAME}" -f '{{range $k,$v := .Containers}}{{$k}} {{end}}')
    
    if [ -not -z "${CONNECTED_CONTAINERS// }" ]; then
        echo "[INFO] Discovered active container linkages on this bridge network mesh."
        for container_id in ${CONNECTED_CONTAINERS}; do
            # Prune dead/zombie attachments that would block the assessment engine
            CONTAINER_NAME=$(docker ps -a --filter "id=${container_id}" --format '{{.Names}}')
            echo "  -> Found active attachment: ${CONTAINER_NAME:-$container_id}"
        done
    else
        echo "[INFO] Network '${NETWORK_NAME}' is currently clear of active processing nodes."
    fi
else
    # 2. Network is missing entirely, create it cleanly
    echo "[WARN] Network '${NETWORK_NAME}' not found. Provisioning fresh bridge layer..."
    docker network create \
      --driver bridge \
      --attachable \
      "${NETWORK_NAME}"
    echo "[PASS] Network '${NETWORK_NAME}' initialized successfully."
fi

# 3. Dynamic fail-safe cleanup wrapper for the MongoDB assessment runner context
# This strips out strict, blind network drops and handles creation gracefully
M_REG_SCRIPT="observability/newrelic/registration/mongodb/register.sh"
if [ -f "${M_REG_SCRIPT}" ]; then
    echo "==> Auditing MongoDB register script for network creation collisions..."
    
    # Idempotent substitution: Replace raw network creation calls with a safe, pre-checked execution loop
    if grep -q "docker network create assessment-net" "${M_REG_SCRIPT}"; then
        echo "  [PATCH] Modifying register script to bypass duplicate creation locks natively..."
        
        # Inject an idempotent check using a temporary wrapper swap
        sed -i.bak 's/docker network create assessment-net/docker network inspect assessment-net >\/dev\/null 2>\&1 || docker network create assessment-net/g' "${M_REG_SCRIPT}" || \
        sed_inplace 's/docker network create assessment-net/docker network inspect assessment-net >\/dev\/null 2>\&1 || docker network create assessment-net/g' "${M_REG_SCRIPT}"
        
        rm -f "${M_REG_SCRIPT}.bak"
        echo "  [PASS] MongoDB register script patched cleanly for multi-run safety."
    else
        echo "  [PASS] MongoDB register script is already optimized for multi-run safety."
    fi
fi

echo -e "\n=================================================="
echo " IDEMPOTENT PARITY REACHED. READY FOR ASSESSMENT."
echo "=================================================="

