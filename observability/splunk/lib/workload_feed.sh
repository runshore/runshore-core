#!/usr/bin/env bash
###############################################################################
# observability/splunk/lib/workload_feed.sh  (dbplat-workload-feed)
#   workload_feed.sh ensure | stop | status
# Keeps one background process (workload_to_splunk.py) sending every
# database workload's progress lines to Splunk (sourcetype dbplat:workload).
# Started by Splunk DEPLOY, stopped by Splunk DESTROY -- Kubernetes scopes and
# (dbplat-splunk-docker) Docker: SCOPE=docker, or Docker Splunk is the only one running.
###############################################################################
set -uo pipefail
ROOT_DIR="${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
STATE_DIR="${ROOT_DIR}/shared/state/splunk"
PID_FILE="${STATE_DIR}/workload-feed.pid"
LOG_FILE="${STATE_DIR}/workload-feed.log"
PY="${ROOT_DIR}/observability/splunk/lib/workload_to_splunk.py"
MODE_FILE="${STATE_DIR}/workload-feed.scope"
k8s_splunk() { kubectl --request-timeout=15s get svc splunk-s1-standalone-service -n splunk >/dev/null 2>&1; }
docker_splunk() { [ "$(docker inspect -f '{{.State.Running}}' "${SPLUNK_CONTAINER:-splunk-assessment}" 2>/dev/null)" = true ]; }
want_scope() {
    case "${SCOPE:-}" in
        docker) docker_splunk && echo docker ;;
        "") if k8s_splunk; then echo kubernetes; elif docker_splunk; then echo docker; fi ;;
        *) k8s_splunk && echo kubernetes ;;
    esac
}

feed_pid() { local p; p="$(cat "${PID_FILE}" 2>/dev/null || true)"; [[ "${p}" =~ ^[0-9]+$ ]] && kill -0 "${p}" 2>/dev/null && ps -p "${p}" -o command= 2>/dev/null | grep -q workload_to_splunk.py && echo "${p}"; }

case "${1:-status}" in
  ensure)
    mode="$(want_scope)"
    if [ -z "${mode}" ]; then
      echo "[INFO] Splunk not deployed on this scope -- workload feed not needed"; exit 0
    fi
    if p="$(feed_pid)"; then
      if [ "$(cat "${MODE_FILE}" 2>/dev/null || echo kubernetes)" = "${mode}" ]; then
        echo "[OK] Workload feed to Splunk running (PID ${p}, ${mode})"; exit 0
      fi
      echo "[INFO] Workload feed runs for another scope -- restarting it for ${mode}"; kill "${p}" 2>/dev/null; sleep 1
    fi
    mkdir -p "${STATE_DIR}"
    [[ -f "${LOG_FILE}" && $(wc -c < "${LOG_FILE}") -gt 1048576 ]] && : > "${LOG_FILE}"
    FEED_SCOPE="${mode}" ROOT_DIR="${ROOT_DIR}" nohup python3 -u "${PY}" >> "${LOG_FILE}" 2>&1 < /dev/null &
    echo $! > "${PID_FILE}"; echo "${mode}" > "${MODE_FILE}"; sleep 1
    if p="$(feed_pid)"; then echo "[OK] Workload feed to Splunk started (PID ${p}); log: ${LOG_FILE}"
    else echo "[WARN] Workload feed did not start -- see ${LOG_FILE}"; exit 1; fi
    ;;
  stop)
    if p="$(feed_pid)"; then kill "${p}" 2>/dev/null; echo "[OK] Workload feed to Splunk stopped"
    else echo "[OK] Workload feed to Splunk not running"; fi
    rm -f "${PID_FILE}"
    ;;
  status)
    if p="$(feed_pid)"; then echo "RUNNING (PID ${p})"; tail -3 "${LOG_FILE}" 2>/dev/null; else echo "STOPPED"; fi
    ;;
  *) echo "usage: $0 ensure|stop|status"; exit 2 ;;
esac
