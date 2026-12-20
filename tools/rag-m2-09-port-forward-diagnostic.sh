#!/usr/bin/env bash
# RunShore RAG M2.5 — read-only diagnosis of Mac <-> Lima TEI port forwarding.
# WHERE TO RUN: Mac Terminal. Repository defaults to ~/runshore-v2-containerd.
# No Kubernetes resources, processes, or network configuration are changed.
set -u -o pipefail
ROOT="${RUNSHORE_REPO:-$HOME/runshore-v2-containerd}"
LIMA="${RUNSHORE_LIMA_INSTANCE:-runshore-linux}"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

printf '%s\n' 'RunShore RAG — M2.5 port-forward diagnostic (read-only)' \
  "Run on: Mac. Repository: $ROOT. Lima instance: $LIMA." \
  'Inspects the measurement script, Mac listener, Lima K3s service and guest listener.' \
  'No Kubernetes apply/scale, no process termination, no configuration changes.' \
  '(Type y and Enter. Do not paste other commands while this waits.)'
printf '$ read -r answer\n'
read -r answer
[ "$answer" = y ] || { echo 'Cancelled; no inspection performed.'; exit 1; }
[ -d "$ROOT/.git" ] || { echo "ERROR: not a Git repository: $ROOT"; exit 1; }
printf '$ cd %s\n' "$ROOT"
cd "$ROOT" || exit 1
printf '$ mkdir -p logs/rag tools\n'
mkdir -p logs/rag tools
printf '$ cp -p %s tools/rag-m2-09-port-forward-diagnostic.sh\n' "$SELF"
cp -p "$SELF" tools/rag-m2-09-port-forward-diagnostic.sh
printf '$ date -u +%%Y%%m%%dT%%H%%M%%SZ\n'
STAMP="$(date -u +%Y%m%dT%H%M%SZ)-$$"
LOG="$ROOT/logs/rag/rag-m2-09-port-forward-diagnostic-$STAMP.log"
printf '$ tee %s (live report capture)\n' "$LOG"
exec > >(tee "$LOG") 2>&1

run() {
  printf '$'
  printf ' %q' "$@"
  printf '\n'
  "$@"
  rc=$?
  if [ "$rc" -ne 0 ]; then printf '[INFO] command returned %s (diagnostic continues)\n' "$rc"; fi
  return 0
}

printf '\n========== REPOSITORY / COMMIT STATE ==========\n'
run git branch --show-current
run git log -1 --format='%h %s'
run git status --short -- tools/rag-m2-06-tei-measure.sh platform/ai/embeddings/kubernetes/tei-embeddings.yaml tools/rag-m2-09-port-forward-diagnostic.sh

printf '\n========== MEASUREMENT SCRIPT PORT-FORWARD IMPLEMENTATION ==========\n'
MEASURE="$ROOT/tools/rag-m2-06-tei-measure.sh"
if [ -f "$MEASURE" ]; then
  printf '$ nl -ba %s | sed -n 1,55p\n' "$MEASURE"
  nl -ba "$MEASURE" | sed -n '1,55p'
  printf '\n$ nl -ba %s | sed -n 235,330p\n' "$MEASURE"
  nl -ba "$MEASURE" | sed -n '235,330p'
else
  echo "[MISSING] $MEASURE"
fi

printf '\n========== MAC PORT 18080 ==========\n'
if command -v lsof >/dev/null 2>&1; then
  run lsof -nP -iTCP:18080 -sTCP:LISTEN
else
  echo '[MISSING] lsof'
fi
if command -v curl >/dev/null 2>&1; then
  printf '$ curl -sS --max-time 3 -o /dev/null -w HTTP_STATUS=%%{http_code} http://127.0.0.1:18080/info\n'
  curl -sS --max-time 3 -o /dev/null -w 'HTTP_STATUS=%{http_code}\n' http://127.0.0.1:18080/info
  rc=$?; [ "$rc" -eq 0 ] || echo "[INFO] Mac localhost probe returned $rc (no active TEI listener may be expected after cleanup)."
fi

printf '\n========== LIMA INSTANCE ==========\n'
if command -v limactl >/dev/null 2>&1; then
  run limactl list
  printf '\n========== LIMA K3S / TEI STATE AND GUEST PORTS ==========\n'
  printf '$ limactl shell %s -- bash -s  # read-only K3s and listener inspection\n' "$LIMA"
  limactl shell "$LIMA" -- bash -s <<'GUEST'
set +e
printf '\n--- guest identity ---\n'
hostname
printf '\n--- kubectl context ---\n'
kubectl config current-context 2>&1
printf '\n--- TEI deployment ---\n'
kubectl --context k3s -n runshore-ai get deployment tei-embeddings -o wide 2>&1
printf '\n--- TEI service ---\n'
kubectl --context k3s -n runshore-ai get service tei-embeddings -o wide 2>&1
printf '\n--- TEI endpoints ---\n'
kubectl --context k3s -n runshore-ai get endpoints tei-embeddings -o wide 2>&1
printf '\n--- TEI pods ---\n'
kubectl --context k3s -n runshore-ai get pods -l app.kubernetes.io/name=tei-embeddings -o wide 2>&1
printf '\n--- guest listeners (18080 / 8080) ---\n'
if command -v ss >/dev/null 2>&1; then
  ss -ltnp 2>&1 | grep -E ':(18080|8080)([[:space:]]|$)' || echo '[INFO] no matching TCP listener'
else
  echo '[MISSING] ss'
fi
GUEST
  rc=$?; [ "$rc" -eq 0 ] || echo "[INFO] Lima inspection returned $rc; see output above."
else
  echo '[MISSING] limactl; Lima inspection skipped.'
fi

printf '\n========== COMPLETION ==========\n'
echo "Report: $LOG"
if command -v pbcopy >/dev/null 2>&1; then
  printf '$ pbcopy < %s\n' "$LOG"
  pbcopy < "$LOG"
  echo '[OK] Report copied to clipboard.'
else
  echo '[INFO] pbcopy unavailable; report remains on disk.'
fi
