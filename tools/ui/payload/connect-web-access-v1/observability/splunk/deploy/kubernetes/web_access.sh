#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Splunk Kubernetes local web access (Connect > Splunk > Start access)
#
# Owns the local Kubernetes Splunk Web port-forward, the same way
# observability/pmm/deploy/kubernetes/web_access.sh owns PMM's:
#
#   localhost:18000 -> svc/splunk-s1-standalone-service:8000
#
# The port-forward itself is managed by observability/splunk/lib/web_access.sh
# (also used by deploy.sh), so there is one implementation.
#
# Commands:
#   start    idempotent: nothing changes when healthy, (re)started when not
#   status   RUNNING or STOPPED
#   stop
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
SPLUNK_ENV="${ROOT_DIR}/shared/env/splunk.env"
WEB_ACCESS_LIB="${ROOT_DIR}/observability/splunk/lib/web_access.sh"

# shellcheck disable=SC1090
[[ -f "${PLATFORM_ENV}" ]] && source "${PLATFORM_ENV}"
# shellcheck disable=SC1090
[[ -f "${SPLUNK_ENV}" ]] && source "${SPLUNK_ENV}"

[[ -f "${WEB_ACCESS_LIB}" ]] || {
    echo "[ERROR] Splunk web access library missing: ${WEB_ACCESS_LIB}"
    exit 1
}

# Same defaults as observability/splunk/deploy/kubernetes/deploy.sh
SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"
SPLUNK_WEB_SERVICE="${SPLUNK_WEB_SERVICE:-splunk-s1-standalone-service}"
SPLUNK_WEB_SERVICE_PORT="${SPLUNK_WEB_SERVICE_PORT:-8000}"
SPLUNK_WEB_LOCAL_PORT="${SPLUNK_WEB_LOCAL_PORT:-18000}"
SPLUNK_WEB_PROTOCOL="${SPLUNK_WEB_PROTOCOL:-http}"
SPLUNK_STATE_DIR="${ROOT_DIR}/shared/state/splunk"
SPLUNK_WEB_PID_FILE="${SPLUNK_STATE_DIR}/web-port-forward.pid"
SPLUNK_WEB_LOG_FILE="${SPLUNK_STATE_DIR}/web-port-forward.log"
SPLUNK_WEB_URL="${SPLUNK_WEB_PROTOCOL}://localhost:${SPLUNK_WEB_LOCAL_PORT}/"

# shellcheck disable=SC1090
source "${WEB_ACCESS_LIB}"
splunk_web_forward_init

COMMAND="${1:-start}"

case "${COMMAND}" in
    start)
        splunk_web_forward_ensure
        echo "SPLUNK LOCAL WEB ACCESS READY: ${SPLUNK_WEB_URL}"
        ;;
    status)
        if splunk_web_forward_health >/dev/null 2>&1; then
            echo "RUNNING"
        else
            echo "STOPPED"
        fi
        ;;
    stop)
        splunk_web_forward_stop
        ;;
    *)
        echo "[ERROR] Usage: $0 start|status|stop"
        exit 2
        ;;
esac
