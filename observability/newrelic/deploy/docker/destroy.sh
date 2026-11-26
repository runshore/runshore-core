#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../" && pwd)"

POSTGRES_CONTAINER="postgres-assessment"
INT_CONTAINER="newrelic-postgres-integration"
PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
SETTINGS_ENV="${ROOT_DIR}/platform/env/settings.env"
BASE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

ENV_FILE="${ROOT_DIR}/shared/env/newrelic.env"

source ${PLATFORM_ENV}
source ${ENV_FILE}
source "${SCRIPT_DIR}/runtime.env"

docker rm -f -v "${NEWRELIC_CONTAINER}" >/dev/null 2>&1 || true

echo
echo "=================================================="
echo " NEW RELIC DESTROYED"
echo "=================================================="
echo
