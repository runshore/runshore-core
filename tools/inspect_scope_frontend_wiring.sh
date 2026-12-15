#!/usr/bin/env bash
set -Eeuo pipefail

# WHERE TO RUN: Mac. Read-only inspection runs inside Lima runshore-linux.
# Uses sed/grep/find only. Does not execute resolver, kubectl, workload, or services.
# No source/config edits, staging, commits, or service changes.

INSTANCE="runshore-linux"
GUEST_REPO="/home/linusbaptiste.guest/runshore-v2-containerd"
TMP_BASE="${TMPDIR:-/tmp}"
[[ -d "$TMP_BASE" && -w "$TMP_BASE" ]] || TMP_BASE="/tmp"
LOCAL_LOG="$(mktemp "${TMP_BASE%/}/runshore-scope-wiring.XXXXXX")"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
REMOTE_LOG="${GUEST_REPO}/logs/rag/scope-frontend-wiring-${STAMP}.log"
SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

echo "RunShore — scope frontend and route-wiring inspection"
echo "WHERE TO RUN: Mac; reads ${GUEST_REPO} inside Lima ${INSTANCE}"
echo "Read-only. No resolver, kubectl, workload, or service commands will be run."
echo "(Type y and Enter. Do not paste other commands while this waits.)"
IFS= read -r answer
[[ "$answer" == "y" ]] || { echo "Cancelled."; exit 0; }

limactl shell "$INSTANCE" -- bash -s <<'REMOTE' 2>&1 | tee "$LOCAL_LOG"
set -Eeuo pipefail
cd /home/linusbaptiste.guest/runshore-v2-containerd

show_range() {
    local file="$1" start="$2" end="$3"
    echo
    echo "===== ${file}:${start}-${end} ====="
    if [[ -f "$file" ]]; then
        sed -n "${start},${end}p" "$file" | nl -ba -v "$start"
    else
        echo "NOT FOUND"
    fi
}

show_file() {
    local file="$1"
    echo
    echo "===== ${file} ====="
    if [[ -f "$file" ]]; then nl -ba "$file"; else echo "NOT FOUND"; fi
}

show_file ui/frontend/src/hooks/useScopeManagement.js
show_range ui/frontend/src/services/platformApi.js 130 205
show_range ui/frontend/src/server/proxy.js 1260 1345
show_range ui/frontend/src/App.jsx 780 825
show_range ui/frontend/src/App.jsx 900 970

echo
echo "===== REGISTER SCOPE CALL SITES ====="
grep -RIn --include='*.go' -E 'RegisterScope[[:space:]]*\\(' ui/backend || true

echo
echo "===== ROUTER / SERVER INITIALIZATION FILES ====="
find ui/backend -maxdepth 3 -type f -name '*.go' \
  \( -iname '*main*' -o -iname '*router*' -o -iname '*server*' -o -iname '*route*' \) \
  -print | sort

echo
echo "===== FRONTEND SCOPE FUNCTION CALL SITES ====="
grep -RIn \
  --include='*.js' --include='*.jsx' --include='*.ts' --include='*.tsx' \
  -E 'useScopeManagement|setBackendScope|setScope\\(|getScope\\(|getScopeOptions\\(' \
  ui/frontend/src || true

echo
echo "===== INSPECTED FILE STATUS ====="
git status --short -- \
  ui/backend/routes \
  ui/frontend/src/hooks/useScopeManagement.js \
  ui/frontend/src/services/platformApi.js \
  ui/frontend/src/server/proxy.js \
  ui/frontend/src/App.jsx
REMOTE

echo
echo '$ create ignored inspection log directory inside Lima repository'
limactl shell "$INSTANCE" -- bash -lc 'mkdir -p /home/linusbaptiste.guest/runshore-v2-containerd/logs/rag'
echo '$ copy inspection log into Lima repository logs/rag'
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
echo "Inspection complete. No source/config files changed."
