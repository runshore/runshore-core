#!/usr/bin/env bash
###############################################################################
# db-platform/mysql/pitr/kubernetes/cancel_restore.sh  (dbplat-cancel-restore)
# Stops an unfinished MySQL (PXC) restore and gives MySQL back its normal shape.
# A point-in-time restore shrinks the cluster to 1 node with no HAProxy until
# the replay ends; a replay can run for hours. This:
#   1. reads the sizes the restore saved (cluster, HAProxy, unsafe flags)
#   2. deletes the restore object and its restore / pitr jobs (the replay stops;
#      an open transaction is rolled back -- the data stays as restored)
#   3. puts the cluster back: not paused, saved node count and HAProxy size
#   4. waits for every node Synced in a Primary cluster and HAProxy answering
# Nothing else is deleted: no volume, no backup, no saved binary log.
#   cancel_restore.sh            show what would happen, ask, then do it
#   cancel_restore.sh --yes      no question (Reset Stack, the app's buttons)
#   cancel_restore.sh --yes --no-wait   ... and do not wait for the cluster
#   cancel_restore.sh --wait-only       only wait until MySQL is fully back
###############################################################################
set -uo pipefail
NS="${MYSQL_NAMESPACE:-mysql}"
CR="${PXC_CLUSTER_NAME:-pxc-db}"
WAIT="${CANCEL_RESTORE_WAIT:-1200}"
x() { echo "  \$ $*"; "$@" 2>&1 | sed 's/^/    /'; return "${PIPESTATUS[0]}"; }

YES=0; NOWAIT=0; WAITONLY=0
for a in "$@"; do case "$a" in --yes) YES=1;; --no-wait) NOWAIT=1;; --wait-only) WAITONLY=1;; esac; done
ROOT_PW="$(kubectl get secret "${CR}-secrets" -n "${NS}" -o jsonpath='{.data.root}' 2>/dev/null | base64 -d 2>/dev/null)"
state() { kubectl exec -n "${NS}" "$1" -c pxc -- env MYSQL_PWD="${ROOT_PW}" mysql -uroot -N -B -e "SHOW STATUS WHERE Variable_name IN ('wsrep_cluster_size','wsrep_local_state_comment','wsrep_cluster_status')" 2>/dev/null | awk '{v[$1]=$2} END{ if (v["wsrep_cluster_size"]!="") print v["wsrep_cluster_size"]"/"v["wsrep_local_state_comment"]"/"v["wsrep_cluster_status"] }'; }
wait_back() {
  local PXC_SIZE="$1" HA_SIZE="$2" t=0 line good i s ha
  echo "  Waiting for ${PXC_SIZE} nodes Synced and HAProxy (up to $((WAIT/60)) min; new nodes copy data from pxc-0)"
  while (( t <= WAIT )); do
    line=""; good=0
    for ((i=0; i<PXC_SIZE; i++)); do
      s="$(state "${CR}-pxc-${i}")"; line="${line}  pxc-${i}:${s:-starting}"
      [[ "${s}" == "${PXC_SIZE}/Synced/Primary" ]] && good=$((good+1))
    done
    ha="$(kubectl get pods -n "${NS}" -l app.kubernetes.io/component=haproxy -o jsonpath='{range .items[*]}{.status.containerStatuses[0].ready}{" "}{end}' 2>/dev/null | grep -o true | wc -l | tr -d ' ')"
    echo "    [$(date +%H:%M:%S)]${line}  haproxy-ready:${ha}/${HA_SIZE}"
    if [[ "${good}" == "${PXC_SIZE}" && "${ha}" -ge "${HA_SIZE}" ]]; then
      echo "[OK] MySQL back: ${PXC_SIZE} nodes Synced/Primary, HAProxy ready"
      kubectl exec -n "${NS}" "${CR}-pxc-0" -c pxc -- env MYSQL_PWD="${ROOT_PW}" mysql -h "${CR}-haproxy" -uroot -N -B -e "SELECT CONCAT('    HAProxy -> ', @@hostname); SELECT CONCAT('    assessmentdb tables: ', COUNT(*)) FROM information_schema.tables WHERE table_schema='assessmentdb';" 2>&1
      return 0
    fi
    sleep 20; t=$((t+20))
  done
  echo "[ERROR] MySQL not fully back after $((WAIT/60)) min -- check: kubectl get pods -n ${NS}"
  return 1
}
if [[ "${WAITONLY}" == 1 ]]; then
  sz="$(kubectl get pxc "${CR}" -n "${NS}" -o jsonpath='{.spec.pxc.size}' 2>/dev/null)"; hz="$(kubectl get pxc "${CR}" -n "${NS}" -o jsonpath='{.spec.haproxy.size}' 2>/dev/null)"
  [[ -n "${sz}" ]] || { echo "[OK] MySQL not deployed"; exit 0; }
  wait_back "${sz}" "${hz:-0}" && { echo "STATUS: OK"; exit 0; } || { echo "STATUS: ERROR"; exit 1; }
fi

echo "== Cancel unfinished MySQL restore =="
UNFINISHED="$(kubectl get pxc-restore -n "${NS}" -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.status.state}{"|"}{.status.clusterSize}{"|"}{.status.haproxySize}{"|"}{.status.unsafeFlags.tls}{"\n"}{end}' 2>/dev/null | awk -F'|' '$2 != "Succeeded"')"
SIZE_NOW="$(kubectl get pxc "${CR}" -n "${NS}" -o jsonpath='{.spec.pxc.size}' 2>/dev/null)"
if [[ -z "${UNFINISHED}" && "${SIZE_NOW:-0}" -ge 3 ]]; then
  echo "[OK] No unfinished restore and the cluster has ${SIZE_NOW} nodes -- nothing to do"
  echo "STATUS: OK"; exit 0
fi
echo "  Unfinished restores (name | state | saved nodes | saved HAProxy):"
printf '%s\n' "${UNFINISHED:-  none}" | awk -F'|' 'NF>1{printf "    %s | %s | %s | %s\n",$1,$2,$3,$4} NF<=1{print}'
PXC_SIZE=3; HA_SIZE=2; TLS=false
first="$(printf '%s\n' "${UNFINISHED}" | head -1)"
if [[ -n "${first}" ]]; then
  IFS='|' read -r _ _ s h t <<< "${first}"
  [[ "${s}" =~ ^[1-9][0-9]*$ ]] && PXC_SIZE="${s}"
  [[ "${h}" =~ ^[0-9]+$ && "${h}" -gt 0 ]] && HA_SIZE="${h}"
  [[ "${t}" == true ]] && TLS=true
fi
echo "  Will restore: ${PXC_SIZE} MySQL nodes, ${HA_SIZE} HAProxy, not paused"

if [[ "${YES}" != 1 ]]; then
  echo "Stop the restore and bring MySQL back now? (Type y and Enter. Do not paste other commands while this waits.)"
  ans=""; read -r ans </dev/tty || true; [[ "${ans}" == y ]] || { echo "  nothing changed"; exit 0; }
fi

while IFS='|' read -r name _; do
  [[ -n "${name}" ]] || continue
  x kubectl patch pxc-restore "${name}" -n "${NS}" --type=merge -p '{"metadata":{"finalizers":null}}'
  x kubectl delete pxc-restore "${name}" -n "${NS}" --wait=false
  for j in "restore-job-${name}-${CR}" "pitr-job-${name}-${CR}"; do
    # dbplat-orphan-jobs: lift the operator's hold first -- once the restore is gone nobody would
    kubectl get job "${j}" -n "${NS}" >/dev/null 2>&1 && x kubectl patch job "${j}" -n "${NS}" --type=merge -p '{"metadata":{"finalizers":null}}'
    x kubectl delete job "${j}" -n "${NS}" --ignore-not-found --cascade=foreground --wait=false
  done
done <<< "${UNFINISHED}"

PATCH="{\"spec\":{\"pause\":false,\"pxc\":{\"size\":${PXC_SIZE}},\"haproxy\":{\"size\":${HA_SIZE}},\"unsafeFlags\":{\"tls\":${TLS},\"pxcSize\":false,\"proxySize\":false}}}"
x kubectl patch pxc "${CR}" -n "${NS}" --type=merge -p "${PATCH}" || { echo "STATUS: ERROR"; exit 1; }

if [[ "${NOWAIT}" == 1 ]]; then echo "[OK] Restore cancelled; MySQL is coming back to ${PXC_SIZE} nodes (not waiting)"; echo "STATUS: OK"; exit 0; fi
wait_back "${PXC_SIZE}" "${HA_SIZE}" && { echo "STATUS: OK"; exit 0; } || { echo "STATUS: ERROR"; exit 1; }
