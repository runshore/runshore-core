#!/usr/bin/env bash
# rag-m2-01-hosts.sh - RunShore RAG M2, step 2.1: READ-ONLY host facts for the embedding pod.
# WHERE TO RUN: Mac (Terminal). It reaches Lima (limactl) and the Windows laptop (ssh runshore-laptop)
#   remotely, so one run covers all three hosts.
# WHAT IT DOES: measures what the embedding pod (ADR-003 M2) has to fit into. It CHANGES NOTHING on any
#   host: no installs, no pulls, no sudo, no service changes. It only reads memory, CPU, disk, K3s state and
#   whether the registries / model hosts are reachable (HEAD requests, nothing downloaded).
#   Writes only: its own log in logs/rag/ (git-ignored) and a copy of this script in tools/.
# Every command is printed with "$ " before it runs. No secret values are read or printed.

set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/m2-01-hosts.log"
SELF_DEST="$REPO/tools/rag-m2-01-hosts.sh"
LAPTOP_SSH="${LAPTOP_SSH:-runshore-laptop}"
LAPTOP_DISTRO="${LAPTOP_DISTRO:-RunShore-Ubuntu-24.04}"
SSHO=(-o BatchMode=yes -o ConnectTimeout=8)

say()  { printf '\n=== %s ===\n' "$*"; }
show() { printf '$ %s\n' "$*"; }
run()  { show "$*"; eval "$@" 2>&1 || echo "(exit $?)"; }

echo "RunShore RAG M2 - step 2.1: host facts for the embedding pod (read-only)"
echo "Run on: Mac. Reads: Mac, Lima, laptop WSL. Changes: nothing."
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
read -r ans
[ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }

mkdir -p "$LOGDIR" "$REPO/tools"
exec > >(tee "$LOG") 2>&1
SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then
  cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"
fi

# The block of read-only Linux commands run inside Lima and inside the laptop's WSL distro.
LINUX_FACTS='
echo "--- memory (MB) and CPUs"; free -m; echo "cpus: $(nproc)"
echo "--- disk"; df -h / | tail -2
echo "--- kubernetes"
if command -v kubectl >/dev/null 2>&1; then
  kubectl version --client 2>&1 | head -1
  kubectl get nodes -o wide 2>&1 | head -5
  echo "--- runtime"; kubectl get nodes -o jsonpath="{.items[0].status.nodeInfo.containerRuntimeVersion}" 2>&1; echo
  echo "--- storage classes"; kubectl get storageclass 2>&1 | head -5
  echo "--- pods (count by namespace)"; kubectl get pods -A --no-headers 2>&1 | awk "{n[\$1]++} END{for(k in n) print n[k], k}" | sort -rn | head -12
  echo "--- memory used by pods now (metrics-server; top 12)"; kubectl top pods -A --sort-by=memory 2>&1 | head -13
  echo "--- node memory now"; kubectl top nodes 2>&1 | head -4
else
  echo "kubectl: not found"
fi
'

say "1. Mac"
run "sw_vers 2>/dev/null | head -3"
run "echo \"RAM: \$(( \$(sysctl -n hw.memsize) / 1024 / 1024 )) MB, CPUs: \$(sysctl -n hw.ncpu)\""
run "vm_stat | head -8"
run "df -h / | tail -2"

say "2. Lima VM(s)"
if command -v limactl >/dev/null 2>&1; then
  run "limactl list"
  RUNNING="$(limactl list --format '{{.Name}} {{.Status}}' 2>/dev/null | awk '$2=="Running"{print $1}')"
  if [ -z "$RUNNING" ]; then echo "No running Lima instance. Start it and re-run; nothing was changed."; fi
  for NAME in $RUNNING; do
    say "2a. Lima instance: $NAME"
    show "limactl shell $NAME -- bash -s   # read-only fact commands sent on stdin: free, nproc, df, kubectl get/top"
    printf '%s\n' "$LINUX_FACTS" | limactl shell "$NAME" -- bash -s 2>&1 || echo "(could not run commands in $NAME)"
  done
else
  echo "limactl not found on this Mac; Lima skipped."
fi

say "3. Windows laptop (WSL distro $LAPTOP_DISTRO) over ssh"
show "ssh ${SSHO[*]} $LAPTOP_SSH 'wsl.exe -d $LAPTOP_DISTRO -- bash -s'   # read-only fact commands sent on stdin"
if OUT="$(printf '%s\n' "$LINUX_FACTS" | ssh "${SSHO[@]}" "$LAPTOP_SSH" "wsl.exe -d $LAPTOP_DISTRO -- bash -s" 2>&1)"; then
  printf '%s\n' "$OUT" | tr -d '\r'
else
  printf '%s\n' "$OUT" | tr -d '\r' | head -5
  echo "(laptop unreachable or distro not running - wake the laptop / start WSL and re-run; nothing was changed)"
fi

say "4. Can the cluster hosts reach what the pod needs? (HEAD requests only, nothing downloaded)"
echo "Checked from the Mac; Lima and WSL share its internet unless a proxy differs - the log notes if not."
for URL in \
  "https://registry-1.docker.io/v2/|Docker Hub (ollama/ollama image)" \
  "https://ghcr.io/v2/|GitHub registry (text-embeddings-inference image)" \
  "https://huggingface.co/BAAI/bge-small-en-v1.5/resolve/main/config.json|Hugging Face (bge-small model files)" \
  "https://registry.ollama.ai/v2/|Ollama model registry"; do
  U="${URL%%|*}"; D="${URL#*|}"
  CODE="$(curl -s -o /dev/null -m 10 -I -w '%{http_code}' "$U" 2>/dev/null)"
  show "curl -I $U   # $D"
  echo "HTTP ${CODE:-000}  (200/301/302/401 = reachable; 000 = not reachable)"
done

say "Done. Read-only. Log: logs/rag/m2-01-hosts.log"
command -v pbcopy >/dev/null 2>&1 && sleep 1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
exit 0
