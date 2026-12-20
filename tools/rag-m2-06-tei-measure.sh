#!/usr/bin/env bash
# rag-m2-06-tei-measure.sh - RunShore RAG M2, step 2.5 (the M2 gate): run the real embedding model
#   on both K3s hosts and measure its memory.
# WHERE TO RUN: Mac (Terminal). It reaches Lima (limactl shell) and the Windows laptop
#   (ssh runshore-laptop -> wsl.exe) remotely, so one run covers both cluster hosts.
# WHAT IT CHANGES (namespace runshore-ai only; nothing else in either cluster):
#   - Lima, then laptop: kubectl apply platform/ai/embeddings/kubernetes/tei-embeddings.yaml,
#     scale to 1, measure, then ALWAYS scale back to 0 (also on failure or Ctrl-C).
#     The namespace, the Deployment (at 0) and the 1Gi model-cache volume stay for next time.
#   - Mac: rebuilds rag/index/knowledge-index.json with the real model (git-ignored, not committed).
#   - Repo: writes docs/ai/retrieval/m2-memory-results.md and commits it with this script.
# HOW IT MEASURES: the pod's own cgroup on the host (memory.current every 0.5 s and memory.peak),
#   while every chunk of the knowledge bundle (387 texts) is embedded, sequentially and 4 at a time.
# GATE: on each host the pod becomes Ready, every request returns 200, no restart or OOM kill, and
#   peak memory <= 90% of the configured manifest memory limit; the real index builds and a rebuild embeds 0.
# Every command is printed with "$ " before it runs. No secrets are read or printed.
set -u -o pipefail
REPO="${REPO:-$HOME/runshore-v2-containerd}"
LOGDIR="$REPO/logs/rag"; LOG="$LOGDIR/m2-06-tei-measure.log"
SELF_DEST="$REPO/tools/rag-m2-06-tei-measure.sh"
MANIFEST="$REPO/platform/ai/embeddings/kubernetes/tei-embeddings.yaml"
INDEX="$REPO/rag/index/knowledge-index.json"
TOOL="$REPO/tools/rag-index-build.sh"
RESULTS_REL="docs/ai/retrieval/m2-memory-results.md"
LAPTOP_SSH="${LAPTOP_SSH:-runshore-laptop}"
LAPTOP_DISTRO="${LAPTOP_DISTRO:-RunShore-Ubuntu-24.04}"
SSHO=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=8)
# Read request/limit from the same manifest deployed by this measurement step.
yaml_mem_mib() {
  awk -v section="$1" '
    /^[[:space:]]*resources:[[:space:]]*$/ { in_resources=1; next }
    in_resources && $0 ~ "^[[:space:]]*" section ":[[:space:]]*$" { in_section=1; next }
    in_resources && in_section && /^[[:space:]]*memory:[[:space:]]*[0-9]+Mi[[:space:]]*$/ {
      value=$0
      sub(/^[[:space:]]*memory:[[:space:]]*/, "", value)
      sub(/Mi[[:space:]]*$/, "", value)
      print value
      exit
    }
    in_resources && in_section && /^[[:space:]]*[[:alnum:]_-]+:[[:space:]]*$/ { in_section=0 }
  ' "$MANIFEST"
}
REQUEST_MIB="$(yaml_mem_mib requests)"
LIMIT_MIB="$(yaml_mem_mib limits)"
if ! [[ "$REQUEST_MIB" =~ ^[0-9]+$ && "$LIMIT_MIB" =~ ^[0-9]+$ ]]; then
  echo "ERROR: cannot read memory request and limit from $MANIFEST"
  exit 1
fi
GATE_MIB=$((LIMIT_MIB * 90 / 100))
AUTHOR_NAME="RunShore"; AUTHOR_EMAIL="linick@runshore.co.uk"
say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }
g()   { git -C "$REPO" "$@"; }
rv()  { grep -o 'RESULT .*' "$1" 2>/dev/null | tr ' ' '\n' | sed -n "s/^$2=//p" | tail -1; }
field() { printf '%s\n' "$2" | sed -n "s/.* $1=\([^ ]*\).*/\1/p"; }

echo "RunShore RAG M2 - step 2.5 (M2 gate): real embedding model on Lima and the laptop, memory measured"
echo "Run on: Mac. Reaches: Lima (limactl) and the laptop WSL (ssh $LAPTOP_SSH)."
echo "CHANGES the clusters, namespace runshore-ai only: deploys tei-embeddings, runs it, scales it back to 0."
echo "Expect 5-15 minutes: the first start pulls the image (~230 MB) and the model (~130 MB) on each host."
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
[ "$(g rev-parse --abbrev-ref HEAD)" = "work/containerd-runtime" ] || { echo "ERROR: wrong branch. Nothing done."; exit 1; }
[ -f "$MANIFEST" ] && [ -f "$REPO/ui/backend/ai/embed_tei.go" ] && grep -q RAG_EMBED_URL "$TOOL" 2>/dev/null \
  || { echo "ERROR: step 2.4 files not found (manifest, embed_tei.go, rag-index-build.sh). Nothing done."; exit 1; }
for c in limactl python3 curl tar base64 lsof go; do
  command -v "$c" >/dev/null 2>&1 || { echo "ERROR: '$c' not found on this Mac. Nothing done."; exit 1; }
done
printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
read -r ans
[ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }
mkdir -p "$LOGDIR" "$REPO/tools" "$REPO/docs/ai/retrieval"
exec > >(tee "$LOG") 2>&1
SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"; fi
STAGE="$(mktemp -d)"
STARTED="$(date '+%Y-%m-%d %H:%M %Z')"

# ---- hosts that may have a running pod; cleanup() scales them to 0 whatever happens ----
UP=""
host_send() { # host mode [PF_PORT]
  local host="$1" mode="$2" port="${3:-18080}"
  {
    printf 'set -u; W="$(mktemp -d /tmp/runshore-tei.XXXXXX)"\n'
    printf "base64 -d > \"\$W/b.tgz\" <<'B64EOF'\n"; cat "$STAGE/bundle.b64"; printf '\nB64EOF\n'
    printf 'tar -xzf "$W/b.tgz" -C "$W" && PF_PORT=%s bash "$W/host.sh" %s "$W" </dev/null; rc=$?; rm -rf "$W"; exit $rc\n' "$port" "$mode"
  } > "$STAGE/send-$host-$mode.sh"
  if [ "$host" = lima ]; then
    limactl shell "$LIMA" -- bash -s < "$STAGE/send-$host-$mode.sh" 2>&1
  else
    ssh "${SSHO[@]}" "$LAPTOP_SSH" "wsl.exe -d $LAPTOP_DISTRO -- bash -s" < "$STAGE/send-$host-$mode.sh" 2>&1 | tr -d '\r'
  fi
}
host_down() {
  local host="$1"
  case " $UP " in *" $host "*) ;; *) return 0;; esac
  say "Stop: scale tei-embeddings to 0 on $host"
  if [ "$host" = lima ]; then printf '$ limactl shell %s -- bash -s   # host.sh down\n' "$LIMA"
  else printf '$ ssh %s "wsl.exe -d %s -- bash -s"   # host.sh down\n' "$LAPTOP_SSH" "$LAPTOP_DISTRO"; fi
  host_send "$host" down | tee "$STAGE/$host.down.txt"
  UP="$(printf '%s\n' $UP | grep -vx "$host" | tr '\n' ' ')"
}
CLEANED=0
cleanup() {
  [ "$CLEANED" = 1 ] && return; CLEANED=1
  for h in $UP; do host_down "$h"; done
  rm -rf "$STAGE"
}
trap cleanup EXIT
trap 'echo "Interrupted - stopping pods."; exit 130' INT TERM
LIMA_SSH_TUNNEL_PID=""
stop_lima_ssh_tunnel() {
  if [ -n "${LIMA_SSH_TUNNEL_PID:-}" ]; then
    printf '$ kill %s  # this measurement run SSH tunnel only\n' "$LIMA_SSH_TUNNEL_PID"
    kill "$LIMA_SSH_TUNNEL_PID" 2>/dev/null || true
    wait "$LIMA_SSH_TUNNEL_PID" 2>/dev/null || true
    LIMA_SSH_TUNNEL_PID=""
  fi
}

finish_clip() {
  stop_lima_ssh_tunnel command -v pbcopy >/dev/null 2>&1 && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard - paste it into the chat.)"; }; }

say "1. Prepare the bundle sent to each host (host script, manifest, the 387 chunk texts)"
if [ ! -f "$INDEX" ]; then
  echo "No index yet: building it with the offline fake embedder to get the chunk texts."
  run "env -u RAG_EMBED_URL bash '$TOOL' --yes > '$STAGE/fake.txt' 2>&1" || { cat "$STAGE/fake.txt"; echo "ERROR: index build failed."; finish_clip; exit 1; }
fi
mkdir -p "$STAGE/bundle/batches"
cat > "$STAGE/bundle/host.sh" <<'HOSTEOF'
#!/usr/bin/env bash
# host.sh - runs ON a cluster host (Lima guest or laptop WSL). Sent and started by
# tools/rag-m2-06-tei-measure.sh on the Mac; not meant to be run by hand.
# Usage: host.sh MODE WORKDIR    MODE = measure | pf-start | pf-stop | down
# Touches only the runshore-ai namespace. Prints every command with "$ " and
# results as "RESULT key=value" lines for the Mac script to read.
set -u
MODE="${1:-}"; W="${2:-}"
NS=runshore-ai; APP=tei-embeddings
PF_PORT="${PF_PORT:-18080}"
PF_PID=/tmp/runshore-tei-pf.pid; PF_LOG=/tmp/runshore-tei-pf.log
CGROOT="${CGROOT:-/sys/fs/cgroup}"
show() { printf '$ %s\n' "$*"; }
run()  { show "$*"; eval "$@"; }
res()  { echo "RESULT $*"; }
say()  { printf -- '--- %s\n' "$*"; }
CTX=""
if kubectl config get-contexts -o name 2>/dev/null | grep -qx k3s; then CTX="--context k3s"; fi
K="kubectl $CTX --request-timeout=30s"
memavail() { awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo; }
pod() { $K -n $NS get pod -l app.kubernetes.io/name=$APP -o jsonpath='{.items[0].metadata.name}' 2>/dev/null; }
mib() { [ -n "${1:-}" ] && echo $(( $1 / 1048576 )) || echo ""; }

# Memory of the pod: the pod's cgroup on this host (no exec needed), else read
# inside the container. Sets MEMSRC=host|exec|none and CG.
find_cgroup() {
  local uid d
  uid="$($K -n $NS get pod "$1" -o jsonpath='{.metadata.uid}' 2>/dev/null)"
  MEMSRC=none; CG=""
  [ -n "$uid" ] || return
  for d in $(find "$CGROOT" -maxdepth 7 -type d \( -name "*pod${uid}*" -o -name "*pod${uid//-/_}*" \) 2>/dev/null); do
    if [ -r "$d/memory.current" ] || [ -r "$d/memory.usage_in_bytes" ]; then CG="$d"; MEMSRC=host; return; fi
  done
  if $K -n $NS exec "$1" -c tei -- cat /sys/fs/cgroup/memory.current >/dev/null 2>&1; then MEMSRC=exec; fi
}
mem_cur() {
  case "$MEMSRC" in
    host) cat "$CG/memory.current" 2>/dev/null || cat "$CG/memory.usage_in_bytes" 2>/dev/null ;;
    exec) $K -n $NS exec "$POD" -c tei -- cat /sys/fs/cgroup/memory.current 2>/dev/null ;;
  esac
}
mem_peak() {
  case "$MEMSRC" in
    host) cat "$CG/memory.peak" 2>/dev/null || cat "$CG/memory.max_usage_in_bytes" 2>/dev/null ;;
    exec) $K -n $NS exec "$POD" -c tei -- cat /sys/fs/cgroup/memory.peak 2>/dev/null ;;
  esac
}

pf_stop() {
  if [ -f "$PF_PID" ]; then run "kill \$(cat $PF_PID) 2>/dev/null; rm -f $PF_PID"; fi
}

echo "host: $(hostname)  kernel: $(uname -r)  kubectl context: ${CTX:-(current: $(kubectl config current-context 2>/dev/null))}"
case "$MODE" in
measure)
  say "facts before"
  run "free -m | head -2"; run "df -h / | tail -1"; echo "cpus: $(nproc)"
  AV="$(memavail)"; DISK="$(df -Pk / | awk 'NR==2{print int($4/1024/1024)}')"
  res cpus="$(nproc)" mem_total_mb="$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)" mem_avail_before_mb="$AV" disk_free_gb="$DISK"
  if [ "$AV" -lt 1024 ]; then echo "ERROR: only $AV MB available (need 1024); not deploying."; res status=skipped_low_memory; exit 3; fi
  if [ "$DISK" -lt 3 ]; then echo "ERROR: only $DISK GB disk free (need 3 for image + model); not deploying."; res status=skipped_low_disk; exit 3; fi
  command -v curl >/dev/null 2>&1 || { echo "ERROR: curl not found on this host."; res status=no_curl; exit 3; }

  say "deploy (namespace $NS only) and start one pod"
  run "$K apply -f '$W/tei-embeddings.yaml'" || { res status=apply_failed; exit 4; }
  T0=$(date +%s)
  run "$K -n $NS scale deployment/$APP --replicas=1" || { res status=scale_failed; exit 4; }
  if ! run "$K -n $NS rollout status deployment/$APP --timeout=8m"; then
    run "$K -n $NS get pods -o wide"
    run "$K -n $NS describe pod -l app.kubernetes.io/name=$APP | tail -25"
    run "$K -n $NS logs deployment/$APP --tail=25"
    res status=not_ready; exit 4
  fi
  READY_S=$(( $(date +%s) - T0 ))
  POD="$(pod)"
  run "$K -n $NS get pod $POD -o wide"
  show "$K -n $NS get events --field-selector involvedObject.name=$POD | grep -E 'Pulled|Started'"
  $K -n $NS get events --field-selector "involvedObject.name=$POD" 2>/dev/null | grep -E 'Pulled|Started' | tail -3
  res status=ready ready_s="$READY_S" pod="$POD"

  find_cgroup "$POD"
  echo "memory source: $MEMSRC ${CG:+($CG)}"
  sleep 10
  IDLE="$(mib "$(mem_cur)")"; PEAK_START="$(mib "$(mem_peak)")"
  res idle_mb="$IDLE" peak_after_start_mb="$PEAK_START" mem_source="$MEMSRC"

  say "reach the service"
  SVC_IP="$($K -n $NS get svc $APP -o jsonpath='{.spec.clusterIP}')"
  URL="http://$SVC_IP"; LOCAL_PF=""
  show "curl -s -m 10 $URL/info"
  if ! INFO="$(curl -s -m 10 "$URL/info")" || [ -z "$INFO" ]; then
    echo "ClusterIP not reachable from this host; using a local port-forward."
    show "$K -n $NS port-forward svc/$APP 18081:80 &"
    $K -n $NS port-forward "svc/$APP" 18081:80 >/dev/null 2>&1 </dev/null & LOCAL_PF=$!
    sleep 3; URL="http://127.0.0.1:18081"; INFO="$(curl -s -m 10 "$URL/info")"
  fi
  echo "$INFO" | tr ',' '\n' | grep -E '"(model_id|model_sha|max_client_batch_size|max_input_length)"'
  echo "$INFO" | grep -Eq '"model_id"[[:space:]]*:[[:space:]]*"BAAI/bge-small-en-v1.5"' || { echo "ERROR: service did not answer /info with the expected model."; [ -n "$LOCAL_PF" ] && kill "$LOCAL_PF"; res status=no_info; exit 5; }

  say "load: every chunk of the knowledge bundle (sequential), then 4 batches at a time"
  NB=$(ls "$W"/batches/*.json | wc -l | tr -d ' ')
  NT=$(cat "$W/texts.count")
  ( while :; do mem_cur; sleep 0.5; done ) > "$W/samples.txt" 2>/dev/null &
  SAMPLER=$!
  show "for each of $NB batch files: curl -s -o /dev/null -w '%{http_code} %{time_total}' -H 'Content-Type: application/json' --data-binary @batch $URL/embed"
  T1=$(date +%s.%N); ERR=0; SLOWEST=0
  for f in "$W"/batches/*.json; do
    set -- $(curl -s -o /dev/null -m 120 -w '%{http_code} %{time_total}' -H 'Content-Type: application/json' --data-binary @"$f" "$URL/embed")
    [ "${1:-000}" = 200 ] || ERR=$((ERR+1))
    SLOWEST=$(awk -v a="$SLOWEST" -v b="${2:-0}" 'BEGIN{print (b>a)?b:a}')
  done
  SEQ_S=$(awk -v a="$T1" -v b="$(date +%s.%N)" 'BEGIN{printf "%.1f", b-a}')
  echo "sequential: $NT texts in $NB requests, ${SEQ_S}s, slowest request ${SLOWEST}s, errors $ERR"
  show "ls batches/*.json | xargs -P 4 -I{} curl -s -o /dev/null -w '%{http_code}' ... --data-binary @{} $URL/embed"
  T2=$(date +%s.%N)
  PERR=$(ls "$W"/batches/*.json | xargs -P 4 -I{} curl -s -o /dev/null -m 180 -w '%{http_code}\n' -H 'Content-Type: application/json' --data-binary @{} "$URL/embed" | grep -vc '^200$')
  PAR_S=$(awk -v a="$T2" -v b="$(date +%s.%N)" 'BEGIN{printf "%.1f", b-a}')
  echo "parallel x4: ${PAR_S}s, errors $PERR"
  sleep 1; kill "$SAMPLER" 2>/dev/null; wait "$SAMPLER" 2>/dev/null
  [ -n "$LOCAL_PF" ] && kill "$LOCAL_PF" 2>/dev/null
  LOAD_MAX="$(mib "$(sort -n "$W/samples.txt" | tail -1)")"; PEAK="$(mib "$(mem_peak)")"; AFTER="$(mib "$(mem_cur)")"
  TPS=$(awk -v n="$NT" -v s="$SEQ_S" 'BEGIN{ if (s>0) printf "%.1f", n/s; else print "" }')
  read -r RESTARTS REASON <<<"$($K -n $NS get pod "$POD" -o jsonpath='{.status.containerStatuses[0].restartCount} {.status.containerStatuses[0].lastState.terminated.reason}' 2>/dev/null)"
  run "$K -n $NS top pod $POD 2>/dev/null || true"
  res texts="$NT" requests="$NB" seq_s="$SEQ_S" texts_per_s="$TPS" slowest_s="$SLOWEST" par_s="$PAR_S" \
      http_errors="$((ERR + PERR))" load_max_mb="$LOAD_MAX" peak_mb="$PEAK" after_load_mb="$AFTER" \
      restarts="${RESTARTS:-?}" last_terminated="${REASON:-none}" mem_avail_during_mb="$(memavail)"
  ;;
pf-start)
  pf_stop
  [ -n "$(pod)" ] || { echo "ERROR: no running pod."; exit 4; }
  show "nohup setsid $K -n $NS port-forward --address 127.0.0.1 svc/$APP $PF_PORT:80 > $PF_LOG 2>&1 &"
  nohup setsid $K -n $NS port-forward --address 127.0.0.1 "svc/$APP" "$PF_PORT:80" > "$PF_LOG" 2>&1 < /dev/null &
  echo $! > "$PF_PID"
  sleep 3
  run "curl -s -m 5 -o /dev/null -w 'guest health: HTTP %{http_code}\n' http://127.0.0.1:$PF_PORT/health"
  ;;
pf-stop)
  pf_stop
  ;;
down)
  pf_stop
  POD="$(pod)"
  if $K get namespace $NS >/dev/null 2>&1; then
    run "$K -n $NS scale deployment/$APP --replicas=0"
    [ -n "$POD" ] && run "$K -n $NS wait --for=delete pod/$POD --timeout=120s"
    run "$K -n $NS get deployment,pvc"
  else
    echo "namespace $NS not present: nothing to stop."
  fi
  run "free -m | head -2"
  res mem_avail_after_mb="$(memavail)"
  ;;
*)
  echo "usage: host.sh measure|pf-start|pf-stop|down WORKDIR"; exit 2 ;;
esac
exit 0
HOSTEOF
cp "$MANIFEST" "$STAGE/bundle/tei-embeddings.yaml"
cat > "$STAGE/mkbatches.py" <<'PYEOF'
import json, sys
idx = json.load(open(sys.argv[1]))
texts = [(c["heading"] + "\n\n" + c["text"]) if c.get("heading") else c["text"] for c in idx["chunks"]]
for i in range(0, len(texts), 32):
    with open("%s/b%03d.json" % (sys.argv[2], i // 32), "w") as f:
        json.dump({"inputs": texts[i:i + 32], "normalize": True, "truncate": True}, f)
open(sys.argv[3], "w").write(str(len(texts)))
print("%d texts in %d batch files" % (len(texts), (len(texts) + 31) // 32))
PYEOF
run "python3 -I '$STAGE/mkbatches.py' '$INDEX' '$STAGE/bundle/batches' '$STAGE/bundle/texts.count'" || { echo "ERROR: could not prepare batches."; finish_clip; exit 1; }
run "tar -czf '$STAGE/bundle.tgz' -C '$STAGE/bundle' . && base64 < '$STAGE/bundle.tgz' | tr -d '\n' > '$STAGE/bundle.b64'"
echo "bundle: $(wc -c < "$STAGE/bundle.tgz" | tr -d ' ') bytes"

say "2. Lima: find the instance running K3s"
run "limactl list"
LIMA="${LIMA_INSTANCE:-}"
if [ -z "$LIMA" ]; then
  for n in $(limactl list --format '{{.Name}} {{.Status}}' 2>/dev/null | awk '$2=="Running"{print $1}'); do
    if limactl shell "$n" -- kubectl get nodes >/dev/null 2>&1 </dev/null; then LIMA="$n"; break; fi
  done
fi
if [ -z "$LIMA" ]; then echo "No running Lima instance with a working kubectl. Lima skipped."; else echo "Lima instance: $LIMA"; fi

LIMA_OK=0
if [ -n "$LIMA" ]; then
  say "3. Lima ($LIMA): deploy, start, measure"
  printf '$ limactl shell %s -- bash -s   # sends the bundle; host.sh measure\n' "$LIMA"
  UP="$UP lima"
  host_send lima measure | tee "$STAGE/lima.txt"
  [ "$(rv "$STAGE/lima.txt" status)" = ready ] && [ -n "$(rv "$STAGE/lima.txt" seq_s)" ] && LIMA_OK=1
fi

say "4. Real index: build it on the Mac through Lima's pod (port-forward), then rebuild"
IDX_R1=""; IDX_R2=""; IDX_NOTE=""
if [ "$LIMA_OK" = 1 ]; then
  PORT=""
  for p in 18080 18081 18082 18083 18084 18085 18086 18087 18088 18089; do
    if [ -z "$(lsof -nP -iTCP:$p -sTCP:LISTEN 2>/dev/null)" ]; then PORT=$p; break; fi
  done
  if [ -z "$PORT" ]; then IDX_NOTE="no free Mac port in 18080-18089"; else
    printf '$ limactl shell %s -- bash -s   # host.sh pf-start: kubectl port-forward svc/tei-embeddings %s:80 (guest 127.0.0.1)\n' "$LIMA" "$PORT"
    host_send lima pf-start "$PORT"
    # Lima's generated SSH config enables ControlMaster by default. The explicit
    # no-multiplexing options below were tested successfully on this Lima instance.
    LIMA_SSH_CONFIG="$(limactl list --format '{{.SSHConfigFile}}' "$LIMA" 2>/dev/null || true)"
    LIMA_SSH_HOST="lima-$LIMA"
    LIMA_SSH_TUNNEL_LOG="$STAGE/lima-ssh-tunnel.log"
    if [ -z "$LIMA_SSH_CONFIG" ] || [ ! -f "$LIMA_SSH_CONFIG" ]; then
      echo "ERROR: Lima-generated SSH config not found: ${LIMA_SSH_CONFIG:-<empty>}"
      OKF=0
    else
      printf '$ ssh -F %s -o ControlMaster=no -o ControlPath=none -N -L 127.0.0.1:%s:127.0.0.1:%s %s\n' "$LIMA_SSH_CONFIG" "$PORT" "$PORT" "$LIMA_SSH_HOST"
      ssh -F "$LIMA_SSH_CONFIG" -o BatchMode=yes -o ExitOnForwardFailure=yes -o ConnectTimeout=8 \
        -o ControlMaster=no -o ControlPath=none -N \
        -L "127.0.0.1:$PORT:127.0.0.1:$PORT" "$LIMA_SSH_HOST" \
        >"$LIMA_SSH_TUNNEL_LOG" 2>&1 </dev/null &
      LIMA_SSH_TUNNEL_PID=$!
      echo "SSH tunnel PID: $LIMA_SSH_TUNNEL_PID"
      echo "Waiting for the explicit SSH tunnel to reach TEI from the Mac (up to 45 s)..."
      printf '$ curl -s -m 3 http://127.0.0.1:%s/info   # repeated through SSH\n' "$PORT"
      OKF=0
      for i in $(seq 1 15); do
        if ! kill -0 "$LIMA_SSH_TUNNEL_PID" 2>/dev/null; then break; fi
        curl -s -m 3 "http://127.0.0.1:$PORT/info" 2>/dev/null | grep -q bge-small && { OKF=1; break; }
        sleep 3
      done
      if [ "$OKF" != 1 ] && [ -s "$LIMA_SSH_TUNNEL_LOG" ]; then
        echo "SSH tunnel diagnostic (last 30 lines):"
        tail -30 "$LIMA_SSH_TUNNEL_LOG"
      fi
    fi
    if [ "$OKF" = 1 ]; then
      echo "Reachable from the Mac."
      IDXBK="$LOGDIR/backups/$(date +%Y%m%d-%H%M%S)"
      if [ -f "$INDEX" ]; then run "mkdir -p '$IDXBK' && mv '$INDEX' '$IDXBK/knowledge-index.json'"; echo "(start from clean: the old index is kept in ${IDXBK#$REPO/}/)"; fi
      for n in 1 2; do
        run "RAG_EMBED_URL=http://127.0.0.1:$PORT bash '$TOOL' --yes > '$STAGE/idx$n.txt' 2>&1"
        grep -E '^(Embedder|FAILED|.*embedding service)' "$STAGE/idx$n.txt" | head -3
        R="$(grep -o 'RAG_INDEX_RESULT.*' "$STAGE/idx$n.txt" | tail -1)"; echo "${R:-$(tail -5 "$STAGE/idx$n.txt")}" | cut -c1-230
        [ "$n" = 1 ] && IDX_R1="$R" || IDX_R2="$R"
      done
      if [ ! -f "$INDEX" ] && [ -f "$IDXBK/knowledge-index.json" ]; then run "cp -p '$IDXBK/knowledge-index.json' '$INDEX'"; echo "Real build failed: previous index restored."; fi
    else
      IDX_NOTE="Lima did not forward port $PORT to the Mac"
    fi
    printf '$ limactl shell %s -- bash -s   # host.sh pf-stop\n' "$LIMA"
    stop_lima_ssh_tunnel
    host_send lima pf-stop
  fi
else
  IDX_NOTE="Lima pod not measured"
fi
[ -n "$IDX_NOTE" ] && echo "Real index not built: $IDX_NOTE."
[ -n "$LIMA" ] && host_down lima

LAP_OK=0
say "5. Laptop ($LAPTOP_SSH, WSL $LAPTOP_DISTRO): deploy, start, measure"
printf '$ ssh %s %s "wsl.exe -d %s -- bash -s"   # sends the bundle; host.sh measure\n' "${SSHO[*]}" "$LAPTOP_SSH" "$LAPTOP_DISTRO"
if ssh "${SSHO[@]}" "$LAPTOP_SSH" "wsl.exe -d $LAPTOP_DISTRO -- true" </dev/null >/dev/null 2>&1; then
  UP="$UP laptop"
  host_send laptop measure | tee "$STAGE/laptop.txt"
  [ "$(rv "$STAGE/laptop.txt" status)" = ready ] && [ -n "$(rv "$STAGE/laptop.txt" seq_s)" ] && LAP_OK=1
  host_down laptop
else
  echo "Laptop not reachable (asleep, WSL stopped, or ssh refused). Laptop skipped - wake it and re-run this script."
  : > "$STAGE/laptop.txt"
fi

say "6. Gate"
verdict() { # file -> PASS / FAIL(reason) / NOT RUN
  local f="$1" st pk lm mx
  [ -s "$f" ] || { echo "NOT RUN"; return; }
  st="$(rv "$f" status)"
  [ "$st" = ready ] || { echo "FAIL (status ${st:-unknown})"; return; }
  [ "$(rv "$f" http_errors)" = 0 ] || { echo "FAIL ($(rv "$f" http_errors) HTTP errors)"; return; }
  [ "$(rv "$f" restarts)" = 0 ] && [ "$(rv "$f" last_terminated)" = none ] || { echo "FAIL (restarts $(rv "$f" restarts), last $(rv "$f" last_terminated))"; return; }
  pk="$(rv "$f" peak_mb)"; lm="$(rv "$f" load_max_mb)"
  mx="$(printf '%s\n%s\n' "$pk" "$lm" | grep -E '^[0-9]+$' | sort -n | tail -1)"
  [ -n "$mx" ] || { echo "FAIL (memory not measurable, source $(rv "$f" mem_source))"; return; }
  [ "$mx" -le "$GATE_MIB" ] && echo "PASS (peak $mx MiB <= $GATE_MIB)" || echo "FAIL (peak $mx MiB > $GATE_MIB)"
}
V_LIMA="$(verdict "${STAGE}/lima.txt")"; V_LAP="$(verdict "${STAGE}/laptop.txt")"
if [ -n "$IDX_R1" ] && [ "$(field embedded "$IDX_R1")" = "$(field chunks "$IDX_R1")" ] && [ "$(field written "$IDX_R1")" = true ] \
   && [ "$(field embedded "$IDX_R2")" = 0 ] && [ "$(field written "$IDX_R2")" = false ] && field model "$IDX_R1" | grep -q '^BAAI/bge-small-en-v1.5@'; then
  V_IDX="PASS ($(field chunks "$IDX_R1") chunks embedded in $(field build_ms "$IDX_R1") ms; rebuild embedded 0)"
else
  V_IDX="FAIL (${IDX_NOTE:-see section 4})"
fi
case "$V_LIMA|$V_LAP|$V_IDX" in
  PASS*\|PASS*\|PASS*) V_M2="PASS";;
  *"NOT RUN"*) V_M2="INCOMPLETE";;
  *) V_M2="FAIL";;
esac
echo "Lima:        $V_LIMA"
echo "Laptop:      $V_LAP"
echo "Real index:  $V_IDX"
echo "M2 GATE:     $V_M2"
MAXPEAK="$(for f in "$STAGE/lima.txt" "$STAGE/laptop.txt"; do rv "$f" peak_mb; rv "$f" load_max_mb; done | grep -E '^[0-9]+$' | sort -n | tail -1)"
MAXIDLE="$(for f in "$STAGE/lima.txt" "$STAGE/laptop.txt"; do rv "$f" idle_mb; done | grep -E '^[0-9]+$' | sort -n | tail -1)"
SUGGEST=""
if [ -n "$MAXPEAK" ] && [ -n "$MAXIDLE" ]; then
  REQ=$(( (MAXIDLE * 12 / 10 + 63) / 64 * 64 )); LIM=$(( (MAXPEAK * 13 / 10 + 63) / 64 * 64 ))
  SUGGEST="request ${REQ}Mi (idle ${MAXIDLE} MiB + 20%), limit ${LIM}Mi (peak ${MAXPEAK} MiB + 30%), rounded up to 64Mi; manifest today: ${REQUEST_MIB}Mi / ${LIMIT_MIB}Mi"
  echo "Sizing from the measurements: $SUGGEST (not applied)."
fi

say "7. Results note"
row() { # name file
  local f="$2"
  if [ ! -s "$f" ]; then echo "| $1 | not run | | | | | | | | | |"; return; fi
  echo "| $1 | $(rv "$f" cpus) / $(rv "$f" mem_total_mb) | $(rv "$f" mem_avail_before_mb) | $(rv "$f" ready_s) | $(rv "$f" idle_mb) | $(rv "$f" peak_mb) | $(rv "$f" load_max_mb) | $(rv "$f" texts_per_s) | $(rv "$f" par_s) | $(rv "$f" http_errors) / $(rv "$f" restarts) | $(rv "$f" mem_source) |"
}
{
  echo "# RAG M2 gate: embedding service memory (step 2.5)"
  echo
  echo "Measured $STARTED by \`tools/rag-m2-06-tei-measure.sh\` (Mac, reaching Lima and the laptop WSL)."
  echo "Service: \`platform/ai/embeddings/kubernetes/tei-embeddings.yaml\` - TEI cpu-1.9.4, BAAI/bge-small-en-v1.5 @ 5c38ec7,"
  echo "memory request ${REQUEST_MIB}Mi / limit ${LIMIT_MIB}Mi. Load: all $(cat "$STAGE/bundle/texts.count" 2>/dev/null) chunks of the knowledge bundle in batches of 32,"
  echo "once sequentially and once 4 requests at a time. Memory is the pod's cgroup (sampled every 0.5 s, and the kernel's peak)."
  echo
  echo "## Verdict: $V_M2"
  echo "- Lima: $V_LIMA"
  echo "- Laptop: $V_LAP"
  echo "- Real index on the Mac: $V_IDX"
  echo "- Gate rule: Ready, all requests HTTP 200, no restart or OOM kill, peak <= $GATE_MIB MiB (90% of the limit)."
  echo
  echo "## Measurements"
  echo "| Host | CPUs / RAM MiB | Free before MiB | Ready s | Idle MiB | Peak MiB (kernel) | Peak MiB (sampled) | Texts/s (seq) | Parallel x4 s | Errors / restarts | Memory source |"
  echo "|---|---|---|---|---|---|---|---|---|---|---|"
  row "Lima (${LIMA:-none})" "$STAGE/lima.txt"
  row "Laptop WSL" "$STAGE/laptop.txt"
  echo
  echo "Ready s includes the first image pull and model download on a host that did not have them yet."
  [ -n "$SUGGEST" ] && { echo; echo "## Sizing suggested by these numbers (not applied)"; echo "$SUGGEST."; }
  echo
  echo "## Next"
  if [ "$V_M2" = PASS ]; then echo "M2 is complete. M3: hybrid search behind a flag (lexical / hybrid / vector) with timeout, circuit breaker, lexical fallback and citations."
  else echo "Fix what failed above and re-run \`tools/rag-m2-06-tei-measure.sh\`; M3 waits for a PASS."; fi
} > "$REPO/$RESULTS_REL"
run "cat '$REPO/$RESULTS_REL'"

say "8. Commit the results note and this script (no second prompt)"
if grep -n -i -E 'AKIA[0-9A-Z]{12,}|BEGIN [A-Z ]*PRIVATE KEY|hf_[A-Za-z0-9]{20,}|(password|passwd|secret|api[_-]?key)[[:space:]]*[:=]' "$REPO/$RESULTS_REL"; then
  echo "Secret-like text in the results note; not committing."; finish_clip; exit 1
fi
TO=(); for p in "$RESULTS_REL" tools/rag-m2-06-tei-measure.sh; do [ -n "$(g status --porcelain -- "$p")" ] && TO+=("$p"); done
if [ "${#TO[@]}" -eq 0 ]; then echo "Nothing to commit."; else
  printf 'RAG M2 step 2.5: embedding service measured on Lima and the laptop (gate: %s)\n' "$V_M2" > "$STAGE/msg.txt"
  run "git -C '$REPO' add -- ${TO[*]}"
  run "git -C '$REPO' -c user.name='$AUTHOR_NAME' -c user.email='$AUTHOR_EMAIL' commit -F '$STAGE/msg.txt' -- ${TO[*]}" \
    || { g reset -q -- "${TO[@]}"; echo "Commit failed; results note left in place."; finish_clip; exit 1; }
  if [ "$(g show --name-only --format= HEAD | sed '/^$/d' | sort)" = "$(printf '%s\n' "${TO[@]}" | sort)" ]; then echo "OK: exactly ${#TO[@]} file(s)."
  else echo "MISMATCH: undoing the commit."; g reset --soft HEAD~1; finish_clip; exit 1; fi
fi
run "git -C '$REPO' log -1 --format='%h %an <%ae> | %s'"
echo "Not pushed. Pods: scaled to 0 on every host that was started."

say "Done. M2 gate: $V_M2. Log: logs/rag/m2-06-tei-measure.log"
cleanup
finish_clip
exit 0
