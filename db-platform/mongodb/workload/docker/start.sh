#!/usr/bin/env bash
set -Eeuo pipefail
# dbplat-workload-timer: set the deadline (stops by itself after WORKLOAD_MAX_MINUTES)
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" arm mongodb docker || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
# >>> dbplat-workload-creds >>>
# Database logins are never written in this script: Docker uses the login setup
# saved in mongodb.env; Kubernetes reads the cluster's own secret at run time.
MONGODB_ENV="${ROOT_DIR}/db-platform/mongodb/shared/env/mongodb.env"
[[ -f "${MONGODB_ENV}" ]] && source "${MONGODB_ENV}"
_dbplat_urlenc() {
    local s="$1" o="" c i
    for (( i = 0; i < ${#s}; i++ )); do
        c="${s:i:1}"
        case "${c}" in [A-Za-z0-9._~-]) o="${o}${c}" ;; *) o="${o}$(printf '%%%02X' "'${c}")" ;; esac
    done
    printf '%s' "${o}"
}
_dbplat_mask() { sed -E 's#(://[^:/@]+:)[^@]*@#\1****@#g'; }
# <<< dbplat-workload-creds <<<

PID_FILE="/tmp/mongodb_workload.pid"
PORT_FORWARD_PID_FILE="/tmp/mongodb_workload_port_forward.pid"

YCSB_BIN="${ROOT_DIR}/runtime/tools/ycsb-0.17.0/bin/ycsb.sh"
YCSB_WORKLOAD="${SCRIPT_DIR}/README_YCSB/workloada.properties"

LOG_DIR="${ROOT_DIR}/runtime/logs/platform"

MONGODB_CONTAINER="${MONGODB_CONTAINER_NAME:-mongodb-assessment}"
DOCKER_URL="${MONGODB_URL:-mongodb://${MONGODB_USER:-root}:$(_dbplat_urlenc "${MONGODB_PASSWORD:-}")@localhost:27017/ycsb?authSource=admin}"

KUBE_CONTEXT="${MONGODB_KUBE_CONTEXT:-lima-k8s-admin@lima-k8s}"
KUBE_NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
KUBE_SERVICE="${MONGODB_KUBE_SERVICE:-mongodb-psmdb-db-rs0}"
KUBE_PORT="${MONGODB_KUBE_PORT:-27018}"
KUBE_URL=""   # built from the cluster secret in the kubernetes branch

SCOPE="$(
    jq -r '.provider // .scope // empty' \
        "${ROOT_DIR}/runtime/state/scope.json" 2>/dev/null || true
)"

SCOPE="${SCOPE:-docker}"

mkdir -p "${LOG_DIR}"

LOG_FILE="${LOG_DIR}/workload_platform_mongodb_${SCOPE}.log"

echo
echo "=================================================="
echo " MONGODB YCSB WORKLOAD"
echo "=================================================="
echo
echo "Scope      : ${SCOPE}"
echo "Log        : ${LOG_FILE}"
echo

if [[ ! -x "${YCSB_BIN}" ]]; then
    echo "STATUS: ERROR"
    echo "[ERROR] YCSB not found:"
    echo "        ${YCSB_BIN}"
    exit 1
fi

if [[ ! -f "${YCSB_WORKLOAD}" ]]; then
    echo "STATUS: ERROR"
    echo "[ERROR] Workload file not found:"
    echo "        ${YCSB_WORKLOAD}"
    exit 1
fi

if [[ -f "${PID_FILE}" ]]; then
    PID="$(cat "${PID_FILE}")"

    if [[ "${PID}" =~ ^[0-9]+$ ]] &&
       kill -0 "${PID}" 2>/dev/null
    then
        echo "[OK] Workload already running"
        echo "PID        : ${PID}"
        echo "Log        : ${LOG_FILE}"
        echo "STATUS: RUNNING"
        exit 0
    fi

    rm -f "${PID_FILE}"
fi

case "${SCOPE}" in

    docker)
        if ! docker ps --format '{{.Names}}' |
            grep -qx "${MONGODB_CONTAINER}"
        then
            echo "STATUS: ERROR"
            echo "[ERROR] MongoDB container not running:"
            echo "        ${MONGODB_CONTAINER}"
            exit 1
        fi

        YCSB_URL="${DOCKER_URL}"
        ;;

    vm|kubernetes)
        if ! command -v kubectl >/dev/null 2>&1; then
            echo "STATUS: ERROR"
            echo "[ERROR] kubectl is required for scope ${SCOPE}"
            exit 1
        fi

        kubectl --context="${KUBE_CONTEXT}" \
            get svc "${KUBE_SERVICE}" \
            -n "${KUBE_NAMESPACE}" >/dev/null

        if [[ -f "${PORT_FORWARD_PID_FILE}" ]]; then
            PF_PID="$(cat "${PORT_FORWARD_PID_FILE}")"

            if [[ ! "${PF_PID}" =~ ^[0-9]+$ ]] ||
               ! kill -0 "${PF_PID}" 2>/dev/null
            then
                rm -f "${PORT_FORWARD_PID_FILE}"
            fi
        fi

        if [[ ! -f "${PORT_FORWARD_PID_FILE}" ]]; then
            echo "[INFO] Starting MongoDB port-forward"

            kubectl --context="${KUBE_CONTEXT}" \
                port-forward \
                -n "${KUBE_NAMESPACE}" \
                "svc/${KUBE_SERVICE}" \
                "${KUBE_PORT}:27017" \
                >/tmp/mongodb_workload_port_forward.log 2>&1 &

            PF_PID="$!"
            echo "${PF_PID}" > "${PORT_FORWARD_PID_FILE}"

            sleep 2

            if ! kill -0 "${PF_PID}" 2>/dev/null; then
                echo "STATUS: ERROR"
                echo "[ERROR] MongoDB port-forward failed"
                cat /tmp/mongodb_workload_port_forward.log || true
                rm -f "${PORT_FORWARD_PID_FILE}"
                exit 1
            fi
        fi

        KUBE_SECRET="${MONGODB_KUBE_SECRET:-mongodb-psmdb-db-secrets}"
        KUBE_ADMIN_PW="$(kubectl --context="${KUBE_CONTEXT}" get secret "${KUBE_SECRET}" -n "${KUBE_NAMESPACE}" -o jsonpath='{.data.MONGODB_DATABASE_ADMIN_PASSWORD}' 2>/dev/null | base64 -d 2>/dev/null || true)"
        if [[ -z "${KUBE_ADMIN_PW}" ]]; then
            echo "STATUS: ERROR"
            echo "[ERROR] Could not read the databaseAdmin password from secret ${KUBE_SECRET} (namespace ${KUBE_NAMESPACE})"
            exit 1
        fi
        KUBE_URL="mongodb://databaseAdmin:$(_dbplat_urlenc "${KUBE_ADMIN_PW}")@localhost:${KUBE_PORT}/ycsb?authSource=admin"
        unset KUBE_ADMIN_PW
        YCSB_URL="${KUBE_URL}"
        ;;

    *)
        echo "STATUS: ERROR"
        echo "[ERROR] Unsupported scope: ${SCOPE}"
        exit 1
        ;;
esac

if ! command -v java >/dev/null 2>&1; then
    echo "STATUS: ERROR"
    echo "[ERROR] Java is required for the YCSB workload and was not found."
    echo "        Linux: bash scripts/install/install_prereqs_linux.sh --only clients"
    echo "        macOS: install a Java runtime (for example: brew install openjdk)"
    exit 1
fi

: > "${LOG_FILE}"

echo "[INFO] Starting YCSB"
echo "[INFO] Target : $(printf '%s' "${YCSB_URL}" | _dbplat_mask)"

nohup "${YCSB_BIN}" \
    run mongodb \
    -s \
    -P "${YCSB_WORKLOAD}" \
    -p "mongodb.url=${YCSB_URL}" \
    >>"${LOG_FILE}" 2>&1 &

PID="$!"
echo "${PID}" > "${PID_FILE}"

sleep 2

if kill -0 "${PID}" 2>/dev/null; then
    echo "[OK] YCSB running"
    echo "PID        : ${PID}"
    echo "Log        : ${LOG_FILE}"
    echo "STATUS: RUNNING"
else
    echo "STATUS: ERROR"
    echo "[ERROR] YCSB exited during startup"
    rm -f "${PID_FILE}"
    tail -50 "${LOG_FILE}" | _dbplat_mask || true
    exit 1
fi
