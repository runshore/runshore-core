#!/usr/bin/env bash
set -Eeuo pipefail

# WHERE TO RUN: Mac. Reads the verified Lima repository only.
# It does not extract archives, edit source files, stage, commit, or touch services.

INSTANCE="runshore-linux"
GUEST_REPO="/home/linusbaptiste.guest/runshore-v2-containerd"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOCAL_LOG="$(mktemp "${TMPDIR:-/tmp}/mysql-workload-diffs.XXXXXX.log")"
REMOTE_LOG="${GUEST_REPO}/logs/rag/mysql-workload-diffs-${STAMP}.log"
SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

echo "RunShore — MySQL workload diff inspection"
echo "WHERE TO RUN: Mac; reads ${GUEST_REPO} inside Lima ${INSTANCE}"
echo "No source files will be changed."
echo "(Type y and Enter. Do not paste other commands while this waits.)"
IFS= read -r answer
[[ "$answer" == "y" ]] || { echo "Cancelled."; exit 0; }

{
  echo "=== REPOSITORY IDENTITY ==="
  limactl shell "$INSTANCE" -- bash -s <<'REMOTE'
set -Eeuo pipefail
cd /home/linusbaptiste.guest/runshore-v2-containerd
printf 'Repository: '; git rev-parse --show-toplevel
printf 'Branch: '; git branch --show-current
printf 'HEAD: '; git rev-parse HEAD
REMOTE

  echo
  echo "=== SCOPE DETECTION IMPLEMENTATION ==="
  limactl shell "$INSTANCE" -- bash -s <<'REMOTE'
set -Eeuo pipefail
cd /home/linusbaptiste.guest/runshore-v2-containerd
grep -n -B 35 -A 65 -E 'detect_scope|scope\.json|SCOPE_PROVIDER' db-platform/mysql/workload/start.sh || true
REMOTE

  echo
  echo "=== START.SH WORKING-TREE DIFF ==="
  limactl shell "$INSTANCE" -- bash -s <<'REMOTE'
set -Eeuo pipefail
cd /home/linusbaptiste.guest/runshore-v2-containerd
git --no-pager diff --no-ext-diff --unified=12 -- db-platform/mysql/workload/start.sh
REMOTE

  echo
  echo "=== KUBERNETES BUILD.SH WORKING-TREE DIFF ==="
  limactl shell "$INSTANCE" -- bash -s <<'REMOTE'
set -Eeuo pipefail
cd /home/linusbaptiste.guest/runshore-v2-containerd
git --no-pager diff --no-ext-diff --unified=12 -- db-platform/mysql/workload/kubernetes/build.sh
REMOTE

  echo
  echo "=== CURRENT FILE CHECKS ==="
  limactl shell "$INSTANCE" -- bash -s <<'REMOTE'
set -Eeuo pipefail
cd /home/linusbaptiste.guest/runshore-v2-containerd
bash -n db-platform/mysql/workload/start.sh
bash -n db-platform/mysql/workload/kubernetes/build.sh
git diff --check -- db-platform/mysql/workload/start.sh db-platform/mysql/workload/kubernetes/build.sh
sha256sum db-platform/mysql/workload/start.sh db-platform/mysql/workload/kubernetes/build.sh
echo "Syntax and whitespace checks passed."
REMOTE
} 2>&1 | tee "$LOCAL_LOG"

echo
echo '$ create ignored inspection log directory inside Lima repository'
limactl shell "$INSTANCE" -- bash -lc 'mkdir -p /home/linusbaptiste.guest/runshore-v2-containerd/logs/rag'
echo '$ copy log into Lima repository logs/rag'
limactl copy "$LOCAL_LOG" "${INSTANCE}:${REMOTE_LOG}"
echo '$ copy this script into Lima repository tools/'
limactl shell "$INSTANCE" -- bash -lc 'mkdir -p /home/linusbaptiste.guest/runshore-v2-containerd/tools'
limactl copy "$SCRIPT_PATH" "${INSTANCE}:${GUEST_REPO}/tools/$(basename "$SCRIPT_PATH")"

if command -v pbcopy >/dev/null 2>&1; then
  echo '$ pbcopy < inspection log'
  pbcopy < "$LOCAL_LOG"
  echo "Inspection output copied to clipboard."
fi

echo
echo "Temporary Mac log: $LOCAL_LOG"
echo "Lima log: $REMOTE_LOG"
echo "Inspection complete. No source files changed."
