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
  local selector remaining secret attempt
  selector="runshore.io/server=$SRV_ID,runshore.io/owner=inhouse"
  show "delete server resources asynchronously, then verify Kubernetes has released them (120s limit)"
  K delete statefulset,service -n "$NS" -l "$selector" --ignore-not-found --wait=false --request-timeout=10s >/dev/null 2>&1 \
    || { fail "could not request deletion of the server StatefulSet/Service"; return; }
  K delete secret "$SEC" -n "$NS" --ignore-not-found --wait=false --request-timeout=10s >/dev/null 2>&1 \
    || { fail "could not request deletion of server credentials $SEC"; return; }
  K delete pvc -n "$NS" -l "$selector" --ignore-not-found --wait=false --request-timeout=10s >/dev/null 2>&1 \
    || { fail "could not request deletion of server PVCs"; return; }

  for ((attempt=1; attempt<=60; attempt++)); do
    remaining="$(K get statefulset,service,pvc -n "$NS" -l "$selector" -o name --request-timeout=5s 2>/dev/null)" \
      || { fail "Kubernetes did not answer while verifying server deletion; retry Drop when the cluster responds"; return; }
    secret="$(K get secret -n "$NS" -l "runshore.io/owner=inhouse,runshore.io/database=$SRV_ID" -o name --request-timeout=5s 2>/dev/null)" \
      || { fail "Kubernetes did not answer while verifying server credentials deletion; retry Drop when the cluster responds"; return; }
    if [ -z "$remaining" ] && [ -z "$secret" ]; then
      pass "server $RES, its storage and Secret are absent from Kubernetes"
      return 0
    fi
    sleep 2
  done
  fail "server deletion is still in progress (often a pod or PVC finalizer); retry Drop after Kubernetes releases the storage"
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
