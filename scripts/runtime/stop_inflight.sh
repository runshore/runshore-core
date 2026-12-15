#!/usr/bin/env bash
###############################################################################
# scripts/runtime/stop_inflight.sh  (dbplat-stop-inflight, dbplat-clean-start)
# Finds what is running and stops it, on the current scope:
#   1. platform operations still running on this machine: assessments, PITR
#      demos, failover / replication tests, RECOVER, workload starts
#   2. MySQL: an unfinished restore is cancelled and the cluster given back its
#      normal size (cancel_restore.sh)        PostgreSQL: the PITR clone cluster
#      MongoDB: an unfinished restore is reported (cannot be cancelled safely --
#      it finishes by itself)
#   3. replication-test replicas (MySQL, MongoDB, PostgreSQL teardown scripts)
#   4. workloads
# Deployed databases and monitoring tools (New Relic, PMM, Splunk) are kept.
#
#   stop_inflight.sh                      every database (Reset Stack)
#   stop_inflight.sh --db mysql --caller PID
#       CLEAN START of one test: only that database; the caller and its parent
#       processes are never stopped. Every PITR / FAILOVER / REPLICATION /
#       assessment script runs this first, so each test starts from the same
#       clean state (idempotent, same on every scope).
#   stop_inflight.sh --db mysql --caller PID --keep-workload
#       the same, but a running workload is kept (dbplat-keep-workload): FAILOVER
#       and REPLICATION run under load, so their effect on the workload is measured
#       (Insights). PITR and the assessment still stop the workload.
# Every command is shown before it runs. Safe to run when nothing is running.
###############################################################################
set -uo pipefail
ROOT="${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
cd "${ROOT}" || exit 1
x() { echo "  \$ $*"; "$@" 2>&1 | sed 's/^/    /'; return "${PIPESTATUS[0]}"; }
ONLY=""; CALLER=""; KEEP_WORKLOAD=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --db) ONLY="$2"; shift 2 ;;
    --caller) CALLER="$2"; shift 2 ;;
    --keep-workload) KEEP_WORKLOAD=1; shift ;;   # dbplat-keep-workload
    *) echo "Usage: $0 [--db mysql|postgres|mongodb|sybase] [--caller PID] [--keep-workload]"; exit 2 ;;
  esac
done
want() { [[ -z "${ONLY}" || "${ONLY}" == "$1" ]]; }
SCOPE="${SCOPE:-$(python3 -c 'import json,sys
try: print(json.load(open(sys.argv[1])).get("provider","unset"))
except Exception: print("unset")' runtime/state/scope.json 2>/dev/null)}"
export SCOPE
# the caller and every parent of it are never stopped
KEEP=" $$ "
p="${CALLER:-$$}"
while [[ -n "${p}" && "${p}" != 0 && "${p}" != 1 ]]; do
  KEEP="${KEEP}${p} "
  p="$(ps -o ppid= -p "${p}" 2>/dev/null | tr -d ' ')"
done
if [[ -n "${ONLY}" ]]; then echo "== Clean start for ${ONLY} (scope: ${SCOPE}) =="; else echo "== Stop everything in flight (scope: ${SCOPE}) =="; fi

echo "[1/4] Platform operations still running on this machine"
DBRE='[a-z]+'; [[ -n "${ONLY}" ]] && DBRE="${ONLY}"
PAT="db-platform/${DBRE}/(pitr|assessment|failover|replication)/|db-platform/${DBRE}/deploy/kubernetes/recover_cluster\.sh"
# a running workload is a workload start.sh (PostgreSQL's reconnect loop): kept with --keep-workload
[[ -z "${KEEP_WORKLOAD}" ]] && PAT="${PAT}|db-platform/${DBRE}/workload/(kubernetes/|docker/)?start\.sh"
[[ -z "${ONLY}" ]] && PAT="${PAT}|run_pitr_demo\.sh|run_assessment\.sh"
PIDS=""
for pid in $(ps -axo pid=,command= | grep -E "${PAT}" | grep -v -E 'grep|stop_inflight|cancel_restore|teardown_replication' | awk '{print $1}'); do
  [[ "${KEEP}" == *" ${pid} "* ]] || PIDS="${PIDS} ${pid}"
done
if [[ -z "${PIDS// /}" ]]; then echo "  none"
else
  for p in ${PIDS}; do echo "  stopping PID ${p}: $(ps -p "${p}" -o command= 2>/dev/null | cut -c1-140)"; done
  for p in ${PIDS}; do pkill -TERM -P "${p}" 2>/dev/null; kill -TERM "${p}" 2>/dev/null; done
  sleep 3
  for p in ${PIDS}; do kill -0 "${p}" 2>/dev/null && { pkill -KILL -P "${p}" 2>/dev/null; kill -KILL "${p}" 2>/dev/null; }; done
  echo "  [OK] stopped"
fi

CLEAN_START_FAILED=0

K8S=0; case "${SCOPE}" in kubernetes|aws|azure|gcp) K8S=1;; esac
if [[ "${K8S}" == 1 ]] && kubectl get --raw=/readyz --request-timeout=10s >/dev/null 2>&1; then
  echo "[2/4] Unfinished restores"
  if want mysql && kubectl get pxc -n mysql >/dev/null 2>&1 && [[ -n "$(kubectl get pxc -n mysql -o name 2>/dev/null)" ]]; then
    # clean start waits until MySQL is fully back; Reset Stack does not wait
    if [[ -n "${ONLY}" ]]; then x bash db-platform/mysql/pitr/kubernetes/cancel_restore.sh --yes
    else x bash db-platform/mysql/pitr/kubernetes/cancel_restore.sh --yes --no-wait; fi
    # dbplat-prune-test-backups: older assessment backups and finished test restores go (newest
    # test backup kept); runs before the job clean-up so it also frees those restores' jobs
    x bash platform/lib/prune_test_backups.sh mysql
    # dbplat-orphan-jobs: no leftover backup / restore / PITR jobs either
    x bash db-platform/mysql/pitr/kubernetes/rm_old_pitr_pods.sh | grep -E 'INFO|\$' | tail -8
  fi
  if want postgres && kubectl get cluster.postgresql.cnpg.io platform-postgres-pitr -n postgres >/dev/null 2>&1; then
    x kubectl delete cluster.postgresql.cnpg.io platform-postgres-pitr -n postgres --wait=false
  fi
  if want mongodb; then
    m="$(kubectl get psmdb-restore -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name} {.status.state}{"\n"}{end}' 2>/dev/null | awk '$2 != "ready" && $2 != "error"')"
    [[ -n "${m}" ]] && echo "  [INFO] MongoDB restore still running (cannot be cancelled safely; it finishes by itself): ${m}"
  fi

  for db in postgres mongodb; do   # dbplat-prune-test-backups
    want "${db}" && x bash platform/lib/prune_test_backups.sh "${db}"
  done

  echo "[3/4] Replication-test replicas"
  for db in mysql mongodb postgres; do
    want "${db}" || continue
    t="db-platform/${db}/replication/kubernetes/teardown_replication.sh"
    if [[ -f "${t}" ]]; then
      TEARDOWN_LOG="$(mktemp)"
      echo "  $ bash ${t}"
      if bash "${t}" >"${TEARDOWN_LOG}" 2>&1; then
        tail -3 "${TEARDOWN_LOG}"
      else
        rc=$?
        tail -20 "${TEARDOWN_LOG}"
        echo "[ERROR] ${db} replication teardown failed (exit ${rc})."
        CLEAN_START_FAILED=1
      fi
      rm -f "${TEARDOWN_LOG}"
    fi
  done
else
  echo "[2/4] Unfinished restores: not a Kubernetes scope (or cluster not reachable) -- skipped"
  echo "[3/4] Replication-test replicas: skipped"
fi

if [[ -n "${KEEP_WORKLOAD}" ]]; then   # dbplat-keep-workload
  echo "[4/4] Workloads: kept running (this test runs under load)"
  # dbplat-under-load: record which workloads are running as this test starts (TIMINGS "under load")
  for db in mysql postgres mongodb sybase; do
    want "${db}" || continue
    running=""
    if [[ "${db}" == postgres && -f /tmp/postgres_workload.pid ]] && kill -0 "$(cat /tmp/postgres_workload.pid 2>/dev/null)" 2>/dev/null; then running=1; fi
    if [[ -z "${running}" && "${K8S}" == 1 ]] && kubectl get pods -A --no-headers --request-timeout=10s 2>/dev/null | grep -E "${db}[^ ]*(sysbench|ycsb|workload|runner)[^ ]* +[0-9]+/[0-9]+ +Running" >/dev/null; then running=1; fi
    if [[ -n "${running}" ]]; then
      mkdir -p runtime/results
      printf '{"database":"%s","scope":"%s","time":%s,"caller":"%s"}\n' "${db}" "${SCOPE}" "$(date +%s)" "${CALLER}" >> runtime/results/under_load.jsonl
      echo "  [INFO] the ${db} workload is running: this test is recorded as under load"
    fi
  done
else
echo "[4/4] Workloads"
for db in mysql postgres; do
  want "${db}" || continue
  s="db-platform/${db}/workload/stop.sh"
  [[ -f "${s}" ]] && x bash "${s}" | tail -2
done
for db in mongodb sybase; do
  want "${db}" || continue
  # runshore-containerd-no-docker: only Kubernetes-family scopes have workloads to stop.
  if [[ "${K8S}" == 1 ]]; then s="db-platform/${db}/workload/kubernetes/stop.sh"; else echo "  ${db}: scope ${SCOPE} has no workload in the containerd edition"; continue; fi
  [[ -f "${s}" ]] && x bash "${s}" | tail -2
done
fi
if [[ "${CLEAN_START_FAILED}" == "1" ]]; then
  echo "[ERROR] Clean start incomplete: one or more replication teardowns failed."
  exit 1
fi

if [[ -n "${ONLY}" ]]; then
  echo "[OK] ${ONLY}: clean start done. The database and monitoring tools were kept."
else
  echo "[OK] Nothing in flight. Databases and monitoring tools were kept."
fi
