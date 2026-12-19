#!/usr/bin/env bash
###############################################################################
# scripts/maintenance/tei_control.sh
#
# Turns the optional Ask AI "meaning search" service (TEI) on or off.
#
#   bash scripts/maintenance/tei_control.sh status   what is running (changes nothing)
#   bash scripts/maintenance/tei_control.sh on       start TEI and connect Ask AI to it
#   bash scripts/maintenance/tei_control.sh off      disconnect and stop TEI (frees about 1 GB of memory)
#
# WHERE TO RUN: on the computer where kubectl reaches your RunShore cluster and where the
# RunShore UI runs: the Mac (not inside Lima), the Linux host, or the Windows WSL session.
# Ask AI works without TEI: it then searches by keywords. See docs/ask-ai-search.md.
#
# It changes only the tei-embeddings deployment in the runshore-ai namespace and one
# background kubectl port-forward that this script starts and stops. Safe to repeat.
#   KUBE_CONTEXT     kubectl context of the LOCAL cluster (default: k3s, or the one Lima context if there is exactly one).
#                    Cloud-looking contexts (AWS/Azure/Google) are refused. It never uses kubectl's "current" context.
#   TEI_LOCAL_PORT   local port for the connection (default 18080; if you change it, also
#                    set RAG_QUERY_EMBED_URL=http://127.0.0.1:<port> for the RunShore UI)
#   TEI_LIMA_INSTANCE  run kubectl INSIDE this Lima VM (limactl shell) instead of from the Mac, e.g. runshore-linux.
#                    Use this when kubectl on the Mac cannot reach the Lima cluster (stale kubeconfig). Lima forwards the port back to the Mac.
#   TEI_WAIT         seconds to wait for the pod to become ready (default 300)
###############################################################################
set -uo pipefail
NS="runshore-ai"; DEP="tei-embeddings"; SVC="tei-embeddings"
PORT="${TEI_LOCAL_PORT:-18080}"; WAIT="${TEI_WAIT:-300}"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/runshore"; PIDF="$STATE/tei-port-forward.pid"; PFLOG="$STATE/tei-port-forward.log"
URL="http://127.0.0.1:${PORT}"
say() { printf '\n== %s ==\n' "$*"; }
run() { printf '$ %s\n' "$*"; "$@"; }
die() { echo "ERROR: $*" >&2; exit 1; }

CMD="${1:-}"
case "$CMD" in status|on|off) ;; *) echo "Usage: bash scripts/maintenance/tei_control.sh status|on|off"; exit 2;; esac
[ -n "${TEI_LIMA_INSTANCE:-}" ] || command -v kubectl >/dev/null 2>&1 || die "kubectl not found. Run this where kubectl can reach your RunShore cluster (or set TEI_LIMA_INSTANCE)."
command -v curl >/dev/null 2>&1 || die "curl not found."
LIMA="${TEI_LIMA_INSTANCE:-}"
if [ -n "$LIMA" ]; then
  command -v limactl >/dev/null 2>&1 || die "limactl not found (TEI_LIMA_INSTANCE=$LIMA)."
  limactl list 2>/dev/null | awk -v n="$LIMA" '$1==n && $2=="Running"{f=1} END{exit !f}' || die "Lima instance '$LIMA' is not running. Start it first: limactl start $LIMA"
  # kubectl inside the VM: plain kubectl if it works, else k3s's own
  if limactl shell "$LIMA" -- kubectl version --request-timeout=10s >/dev/null 2>&1 || limactl shell "$LIMA" -- kubectl get ns --request-timeout=10s >/dev/null 2>&1; then KB="kubectl"; else KB="sudo k3s kubectl"; fi
  CTX="lima:$LIMA"
  SSHCFG="$HOME/.lima/$LIMA/ssh.config"
  # Lima keeps one shared ssh connection per VM; a forward added through it outlives our command. Remove ours (and only ours).
  lima_unforward() { [ -f "$SSHCFG" ] && ssh -F "$SSHCFG" -O cancel -L "${PORT}:127.0.0.1:$((PORT+10000))" "lima-$LIMA" >/dev/null 2>&1; return 0; }
  K() { limactl shell "$LIMA" -- $KB "$@"; }
  kc() { printf '$ [in Lima %s] %s %s\n' "$LIMA" "$KB" "$*"; K "$@"; }
else
  lima_unforward() { return 0; }
  CTX="${KUBE_CONTEXT:-}"
  if [ -z "$CTX" ]; then
    # Never fall back to kubectl's "current" context: on a machine that also reaches AWS, Azure or Google clusters it could be a cloud one.
    ctxs="$(kubectl config get-contexts -o name 2>/dev/null)"
    if echo "$ctxs" | grep -qx 'k3s'; then CTX="k3s"
    elif [ "$(echo "$ctxs" | grep -ci 'lima')" = 1 ]; then CTX="$(echo "$ctxs" | grep -i 'lima')"
    fi
  fi
  [ -n "$CTX" ] || die "no local (k3s or Lima) kubectl context found. Set KUBE_CONTEXT, or TEI_LIMA_INSTANCE=<lima instance> to run kubectl inside Lima."
  # This script manages the LOCAL RunShore cluster only. Refuse contexts that look like a cloud cluster.
  if [ "${TEI_ALLOW_CLOUD:-0}" != "1" ] && echo "$CTX" | grep -qiE 'arn:aws|eks|aks|gke|azure|amazonaws|googleapis'; then
    die "context '$CTX' looks like a cloud cluster (AWS/Azure/Google). This script is for the local cluster. Nothing changed. (Override only on purpose: TEI_ALLOW_CLOUD=1)"
  fi
  K() { kubectl --context "$CTX" "$@"; }
  kc() { printf '$ kubectl --context %s %s\n' "$CTX" "$*"; K "$@"; }
fi
# A dead or unreachable cluster must not look like "TEI not installed", and no call may wait for ever.
reachable() { K --request-timeout=15s get --raw /readyz >/dev/null 2>&1; }
[ "$CMD" = off ] || reachable || die "the cluster ($CTX) did not answer within 15 s. Nothing changed. Check that Lima is running and the cluster is up (limactl list)."
mkdir -p "$STATE"

pf_pid() { [ -f "$PIDF" ] && p="$(cat "$PIDF" 2>/dev/null)" && [ -n "$p" ] && kill -0 "$p" 2>/dev/null && ps -p "$p" -o command= 2>/dev/null | grep -q 'port-forward' && echo "$p"; }
tei_up() { curl -fsS -m 3 "$URL/info" 2>/dev/null | grep -q 'bge-small-en-v1.5'; }
replicas() { K --request-timeout=15s -n "$NS" get deployment "$DEP" -o jsonpath='{.spec.replicas}' 2>/dev/null; }
ready() { K --request-timeout=15s -n "$NS" get deployment "$DEP" -o jsonpath='{.status.readyReplicas}' 2>/dev/null; }
have_dep() { K --request-timeout=15s -n "$NS" get deployment "$DEP" >/dev/null 2>&1; }

show_status() {
  say "TEI status (context: $CTX)"
  if ! have_dep; then
    echo "TEI is not installed in this cluster (deployment $DEP in $NS not found)."
    echo "Ask AI uses keyword search. To install it: kubectl --context $CTX apply -f platform/ai/embeddings/kubernetes/tei-embeddings.yaml"
    return 1
  fi
  echo "Pod:        wanted=$(replicas) ready=$(ready || true)"
  if p="$(pf_pid)"; then echo "Connection: running (kubectl port-forward, pid $p, $URL)"; else echo "Connection: not running"; fi
  if tei_up; then echo "Service:    answering at $URL"; echo "Ask AI:     meaning + keyword search (hybrid)"
  else echo "Service:    not answering at $URL"; echo "Ask AI:     keyword search only"; fi
  return 0
}

case "$CMD" in
status) show_status; exit $?;;
on)
  have_dep || { show_status; exit 1; }
  say "Start TEI"
  if [ "$(replicas)" != "1" ]; then kc -n "$NS" scale "deployment/$DEP" --replicas=1 || die "could not scale up"; else echo "(already scaled to 1)"; fi
  echo "Waiting up to ${WAIT}s for the pod. The first start also downloads the model (about 130 MB) once."
  kc -n "$NS" rollout status "deployment/$DEP" --timeout="${WAIT}s" || die "the pod did not become ready in ${WAIT}s. Check: kubectl --context $CTX -n $NS get pods"
  say "Connect Ask AI"
  if pf_pid >/dev/null && tei_up; then echo "(connection already running)"
  else
    if p="$(pf_pid)"; then kill "$p" 2>/dev/null; sleep 1; fi
    lima_unforward
    if curl -s -m 2 -o /dev/null "$URL/" 2>/dev/null || (command -v lsof >/dev/null 2>&1 && lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1); then
      owner="$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null | awk 'NR==2{print $1" (pid "$2")"}')"
      die "port $PORT is already used by ${owner:-something else}. Free it, or set TEI_LOCAL_PORT and RAG_QUERY_EMBED_URL to another port."
    fi
    if [ -n "$LIMA" ]; then
      # Do not depend on Lima's automatic port forwarding: open our own ssh tunnel Mac:PORT -> VM:VMPORT, and run the
      # kubectl port-forward inside the VM on VMPORT (a different port, so nothing already listening in the VM can clash).
      [ -f "$SSHCFG" ] || die "Lima ssh config not found ($SSHCFG)."
      VMPORT=$((PORT+10000))
      printf '$ ssh -F %s -tt -L %s:127.0.0.1:%s lima-%s "%s -n %s port-forward --address 127.0.0.1 svc/%s %s:80" (background)\n' "$SSHCFG" "$PORT" "$VMPORT" "$LIMA" "$KB" "$NS" "$SVC" "$VMPORT"
      nohup ssh -F "$SSHCFG" -tt -o ControlMaster=no -o ControlPath=none -o ControlPersist=no -o ExitOnForwardFailure=yes -L "${PORT}:127.0.0.1:${VMPORT}" "lima-$LIMA" "$KB -n $NS port-forward --address 127.0.0.1 svc/$SVC ${VMPORT}:80" </dev/null >"$PFLOG" 2>&1 &
    else
      printf '$ kubectl --context %s -n %s port-forward svc/%s %s:80 (background)\n' "$CTX" "$NS" "$SVC" "$PORT"
      nohup kubectl --context "$CTX" -n "$NS" port-forward "svc/$SVC" "${PORT}:80" >"$PFLOG" 2>&1 &
    fi
    echo $! > "$PIDF"
    for _ in $(seq 1 20); do tei_up && break; sleep 1; done
    tei_up || { echo "The connection did not answer. Log: $PFLOG"; kill "$(cat "$PIDF")" 2>/dev/null; rm -f "$PIDF"; exit 1; }
  fi
  show_status
  echo; echo "Done. Ask AI starts using it within 30 seconds."
  ;;
off)
  say "Stop TEI"
  if p="$(pf_pid)"; then echo "Stopping the connection (pid $p)"; kill "$p" 2>/dev/null; fi
  rm -f "$PIDF"
  lima_unforward
  [ -n "$LIMA" ] && { limactl shell "$LIMA" -- pkill -f "[p]ort-forward.*svc/$SVC" >/dev/null 2>&1 || true; }
  if ! reachable; then echo "WARNING: the cluster ($CTX) did not answer within 15 s, so I could not confirm TEI is stopped. The connection is closed. Try again when the cluster is up."; exit 1; fi
  if have_dep; then
    if [ "$(replicas)" != "0" ]; then kc -n "$NS" scale "deployment/$DEP" --replicas=0 || die "could not scale down"; else echo "(already scaled to 0)"; fi
    K -n "$NS" wait --for=delete pod -l "app.kubernetes.io/name=$DEP" --timeout=60s >/dev/null 2>&1 || true
  else echo "(TEI is not installed in this cluster; nothing to stop)"; fi
  show_status || true
  echo; echo "Done. Ask AI uses keyword search."
  ;;
esac
