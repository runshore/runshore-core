#!/usr/bin/env bash
set -Eeuo pipefail

# WHERE TO RUN: Mac. Read-only inspection runs inside Lima runshore-linux.
# Uses grep/find rather than ripgrep; does not execute resolver or workload commands.
# No source/config edits, staging, commits, or service changes.

INSTANCE="runshore-linux"
GUEST_REPO="/home/linusbaptiste.guest/runshore-v2-containerd"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
TMP_BASE="${TMPDIR:-/tmp}"
[[ -d "$TMP_BASE" && -w "$TMP_BASE" ]] || TMP_BASE="/tmp"
LOCAL_LOG="$(mktemp "${TMP_BASE%/}/runshore-scope-flow.XXXXXX")"
REMOTE_LOG="${GUEST_REPO}/logs/rag/scope-manager-flow-${STAMP}.log"
SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

echo "RunShore — scope manager flow inspection (grep-compatible)"
echo "WHERE TO RUN: Mac; reads ${GUEST_REPO} inside Lima ${INSTANCE}"
echo "Read-only. No scope resolver or workload command will be executed."
echo "(Type y and Enter. Do not paste other commands while this waits.)"
IFS= read -r answer
[[ "$answer" == "y" ]] || { echo "Cancelled."; exit 0; }

{
  limactl shell "$INSTANCE" -- bash -s <<'REMOTE'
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

show_file ui/backend/scope/manager.go
show_file ui/backend/scope/service.go
show_file ui/backend/scope/provider.go
show_file ui/backend/scope/interface.go
show_file ui/backend/scope/command.go
show_file ui/backend/scope/admin_settings_test.go
show_file ui/backend/scope/local_kubernetes_scope_test.go

echo
echo "===== ALL SCOPE PACKAGE LOAD/SAVE CALLS ====="
grep -RIn --include='*.go' -E '(^|[^[:alnum:]_])(load|save)\(' ui/backend/scope || true

echo
echo "===== SCOPE ROUTE REGISTRATION / HANDLERS ====="
grep -RIn --include='*.go' -E \
  'scope\.New|NewScope|Scope.*Handler|scope.*(GET|POST|PUT)|/scope|scopeService|ScopeService' \
  ui/backend || true

echo
echo "===== SCOPE MODEL ====="
grep -RIn --include='*.go' -E -A 8 -B 4 'type Scope struct|type Scope ' ui/backend || true

echo
echo "===== WORKTREE STATUS FOR INSPECTED FILES ====="
git status --short -- ui/backend/scope ui/backend
REMOTE
} 2>&1 | tee "$LOCAL_LOG"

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
