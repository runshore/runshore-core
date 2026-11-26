#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

PLATFORMS=(
    "platform/cloud/aws:bootstrap/validate.sh"
    "db-platform/mongodb:deploy/kubernetes/validate.sh"
    "db-platform/mysql:deploy/kubernetes/validate.sh"
    "db-platform/postgres:deploy/kubernetes/validate.sh"
    "db-platform/sybase:deploy/kubernetes/validate.sh"
    "observability/newrelic:deploy/kubernetes/validate.sh"
    "observability/pmm:deploy/kubernetes/validate.sh"
    "observability/splunk:deploy/kubernetes/validate.sh"
)

echo "=== PLATFORM VALIDATION ==="

for entry in "${PLATFORMS[@]}"; do
    platform="${entry%%:*}"
    relative_script="${entry#*:}"
    script="${ROOT_DIR}/${platform}/${relative_script}"

    echo
    echo "--- ${platform} ---"

    if [[ ! -f "${script}" ]]; then
        echo "[FAIL] Missing validation script: ${script}" >&2
        exit 1
    fi

    if [[ ! -x "${script}" ]]; then
        echo "[FAIL] Validation script is not executable: ${script}" >&2
        exit 1
    fi

    bash -n "${script}"
    "${script}"
done

echo
echo "=== PLATFORM VALIDATION: PASS ==="
