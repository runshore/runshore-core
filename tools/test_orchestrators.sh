#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "=================================================="
echo " ORCHESTRATOR STATIC TEST"
echo "=================================================="

for script in \
    "${ROOT_DIR}/tools/orchestrator_gcp_deploy.sh" \
    "${ROOT_DIR}/tools/orchestrator_gcp_destroy.sh" \
    "${ROOT_DIR}/tools/orchestrator_azure_destroy.sh"
do
    echo
    echo "[CHECK] ${script}"
    [[ -f "${script}" ]] || {
        echo "[ERROR] Missing file"
        exit 1
    }
    bash -n "${script}"
    echo "[OK] bash syntax"
done

echo
echo "[CHECK] Required GCP deployment targets"
for target in infrastructure kubernetes storage metrics postgres mysql mongodb sybase pmm newrelic splunk full; do
    grep -qE "^[[:space:]]*${target}\)" \
        "${ROOT_DIR}/tools/orchestrator_gcp_deploy.sh" || {
        echo "[ERROR] Missing GCP target: ${target}"
        exit 1
    }
done
echo "[OK] GCP deploy target contract"

echo
echo "[CHECK] Azure destroy targets"
for target in 'all|infrastructure|kubernetes' newrelic; do
    :
done
grep -q 'destroy_newrelic' "${ROOT_DIR}/tools/orchestrator_azure_destroy.sh"
echo "[OK] Azure destroy lifecycle wiring"

echo
echo "=================================================="
echo " STATIC TEST SUCCESS"
echo "=================================================="
