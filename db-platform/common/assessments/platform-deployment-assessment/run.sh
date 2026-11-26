#!/usr/bin/env bash

set -Eeuo pipefail

PLATFORM="${1:?platform required}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/platform/lib/platform_runtime.sh"

echo
echo "=================================================="
echo " PLATFORM DEPLOYMENT ASSESSMENT"
echo "=================================================="
echo

START_TIME="$(date +%s)"

ensure_platform_running "${PLATFORM}"

END_TIME="$(date +%s)"

DEPLOY_TIME="$((END_TIME - START_TIME))"

case "${PLATFORM}" in

    postgres)
        CONTAINER="postgres-assessment"
        ;;

    mysql)
        CONTAINER="mysql-assessment"
        ;;

    mongodb)
        CONTAINER="mongodb-assessment"
        ;;

    *)
        echo "Unsupported platform"
        exit 1
        ;;

esac

MEMORY_USAGE="$(
docker stats \
--no-stream \
--format '{{.MemUsage}}' \
"${CONTAINER}" | cut -d'/' -f1 | xargs
)"

CPU_USAGE="$(
docker stats \
--no-stream \
--format '{{.CPUPerc}}' \
"${CONTAINER}"
)"

CONTAINER_COUNT="$(
docker ps \
--filter "name=${CONTAINER}" \
--format '{{.Names}}' | wc -l | xargs
)"

echo
echo "=================================================="
echo " DEPLOYMENT SCOREBOARD"
echo "=================================================="
echo
echo "Platform       : ${PLATFORM}"
echo
echo "Deploy Time    : ${DEPLOY_TIME} sec"
echo "Memory Usage   : ${MEMORY_USAGE}"
echo "CPU Usage      : ${CPU_USAGE}"
echo "Containers     : ${CONTAINER_COUNT}"
echo
echo "Status         : PASS"
echo
TIMESTAMP="$(date '+%Y-%m-%d %H:%M:%S')"

EVIDENCE_DIR="${ROOT_DIR}/runtime/evidence/platform-deployment-assessment"

mkdir -p "${EVIDENCE_DIR}"

EVIDENCE_FILE="${EVIDENCE_DIR}/${PLATFORM}.txt"

cat > "${EVIDENCE_FILE}" <<EOF
==================================================
 PLATFORM DEPLOYMENT ASSESSMENT
==================================================

Timestamp      : ${TIMESTAMP}

Platform       : ${PLATFORM}

Deploy Time    : ${DEPLOY_TIME} sec

Memory Usage   : ${MEMORY_USAGE}

CPU Usage      : ${CPU_USAGE}

Containers     : ${CONTAINER_COUNT}

Status         : PASS

EOF

cat "${EVIDENCE_FILE}"
