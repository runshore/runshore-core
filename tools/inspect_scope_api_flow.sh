#!/usr/bin/env bash
set -Eeuo pipefail

# WHERE TO RUN: Mac. Read-only inspection runs inside Lima runshore-linux.
# Uses grep/find only; does not execute the scope resolver or workload scripts.
# No source/config edits, staging, commits, or service changes.

INSTANCE="runshore-linux"
GUEST_REPO="/home/linusbaptiste.guest/runshore-v2-containerd"
TMP_BASE="${TMPDIR:-/tmp}"
[[ -d "$TMP_BASE" && -w "$TMP_BASE" ]] || TMP_BASE="/tmp"
LOCAL_LOG="$(mktemp "${TMP_BASE%/}/runshore-scope-api.XXXXXX")"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
REMOTE_LOG="${GUEST_REPO}/logs/rag/scope-api-flow-${STAMP}.log"
SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

echo "RunShore — scope API and UI call-flow inspection"
echo "WHERE TO RUN: Mac; reads ${GUEST_REPO} inside Lima ${INSTANCE}"
echo "Read-only. No resolver, kubectl, workload, or service commands will be run."
echo "(Type y and Enter. Do not paste other commands while this waits.)"
IFS= read -r answer
[[ "$answer" == "y" ]] || { echo "Cancelled."; exit 0; }

limactl shell "$INSTANCE" -- bash -s <<'REMOTE' 2>&1 | tee "$LOCAL_LOG"
set -Eeuo pipefail
cd /home/linusbaptiste.guest/runshore-v2-containerd

show_file() {
    local f="$1"
    echo
    echo "===== ${f} ====="
    if [[ -f "$f" ]]; then
        nl -ba "$f"
    else
        echo "NOT FOUND"
    fi
}

show_file ui/backend/routes/scope.go

echo
echo "===== BACKEND ROUTE REGISTRATION REFERENCES ====="
grep -RIn --include='*.go' -E 'RegisterScopeRoutes|ScopeRoutes|routes\.Scope|scope\.Register|/api/v1/scope' ui/backend || true

echo
echo "===== FRONTEND SCOPE API / SELECTION REFERENCES ====="
grep -RIn \
  --include='*.js' --include='*.jsx' --include='*.ts' --include='*.tsx' \
  -E '/api/v1/scope|scope/options|scope\.provider|setScope|changeScope|selectedScope|activeScope' \
  ui/frontend/src || true

echo
echo "===== FRONTEND SCOPE-RELATED FILES ====="
find ui/frontend/src -type f \
  \( -iname '*scope*' -o -iname '*environment*' -o -iname '*provider*' \) \
  -print | sort

echo
echo "===== SCOPE API AND UI FILE STATUS ====="
git status --short -- ui/backend/routes/scope.go ui/frontend/src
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
