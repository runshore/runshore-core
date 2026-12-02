#!/usr/bin/env bash
# inhouse/server/lib/srv.sh (runshore-inhouse-v3a): shared by every engine's server.sh. A customer's database
# server in namespace inhouse: StatefulSet + Service + PVC + Secret, named inh-<customer>-<engine>-<version>,
# labelled owner=inhouse, kind=server, server=<id>. Reuses the import library's proven parts (kubectl on the
# server's own cluster, Secret, StatefulSet, rollout with the real reason on failure, scale).
# Inputs (from the backend): R SRV_ID SRV_CUSTOMER SRV_ENGINE SRV_VERSION SRV_RES SRV_VOLUME_GIB SRV_KUBE_CONTEXT
# SRV_SCOPE SRV_MEM_REQUEST SRV_MEM_LIMIT. Stages: create | stop | start | drop. Output: CHECK lines, RESULT=OK|FAIL.
. "$R/inhouse/import/lib/imp.sh"

srv_inputs() {
  local v
  for v in R SRV_ID SRV_CUSTOMER SRV_ENGINE SRV_VERSION SRV_RES SRV_VOLUME_GIB; do [ -n "${!v:-}" ] || { fail "missing input $v"; finish; }; done
  IMP_KUBE_CONTEXT="${SRV_KUBE_CONTEXT:-}"; IMP_SCOPE="${SRV_SCOPE:-kubernetes}"
  IMP_MEM_REQUEST="${SRV_MEM_REQUEST:-}"; IMP_MEM_LIMIT="${SRV_MEM_LIMIT:-}"
  IMP_NAME="$SRV_ID"; IMP_TARGET="$SRV_VERSION"; IMP_CUSTOMER="$SRV_CUSTOMER"
  RES="$SRV_RES"; SEC="${RES}-creds"; POD="${RES}-0"; HOST="${RES}.${NS}.svc.cluster.local"
  LABELS="runshore.io/owner: inhouse, runshore.io/kind: server, runshore.io/server: ${SRV_ID}, runshore.io/customer: ${SRV_CUSTOMER}, runshore.io/database: ${SRV_ID}"
  STORAGE="${SRV_VOLUME_GIB}Gi"
}

srv_drop() {
  show "kubectl delete statefulset,service,pvc -n $NS -l runshore.io/server=$SRV_ID,runshore.io/owner=inhouse; secret $SEC"
  K delete statefulset,service -n "$NS" -l "runshore.io/server=$SRV_ID,runshore.io/owner=inhouse" --ignore-not-found --wait=true >/dev/null 2>&1 \
    && K delete secret "$SEC" -n "$NS" --ignore-not-found >/dev/null 2>&1 \
    && K delete pvc -n "$NS" -l "runshore.io/server=$SRV_ID,runshore.io/owner=inhouse" --ignore-not-found >/dev/null 2>&1 \
    && pass "server $RES, its storage and Secret removed" || fail "could not remove $RES"
}

# srv_lifecycle: stop / start / drop are the same for every engine.
srv_lifecycle() {
  case "$STAGE" in
    drop)  srv_drop; finish;;
    stop)  imp_scale 0; finish;;
    start) imp_scale 1; finish;;
  esac
}

# srv_ready <port>: the closing line of create.
srv_ready() { pass "server $RES ready: $HOST:$1 (a ${SRV_VOLUME_GIB} GiB volume, memory up to ${IMP_MEM_LIMIT:-2Gi}) on ${IMP_KUBE_CONTEXT:-the current context}"; }
