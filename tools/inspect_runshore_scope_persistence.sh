#!/usr/bin/env bash
set -Eeuo pipefail

# WHERE TO RUN: Mac. Read-only inspection runs inside Lima runshore-linux.
# Does not invoke the resolver (which writes state.env), edit files, stage, commit,
# or change services/runtime state.

INSTANCE="runshore-linux"
GUEST_REPO="/home/linusbaptiste.guest/runshore-v2-containerd"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOCAL_LOG="$(mktemp "${TMPDIR:-/tmp}/runshore-scope-producer.XXXXXX.log")"
REMOTE_LOG="${GUEST_REPO}/logs/rag/scope-producer-inspection-${STAMP}.log"
SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

echo "RunShore — scope persistence producer inspection"
echo "WHERE TO RUN: Mac; reads ${GUEST_REPO} inside Lima ${INSTANCE}"
echo "Read-only. The scope resolver will NOT be executed."
echo "(Type y and Enter. Do not paste other commands while this waits.)"
IFS= read -r answer
[[ "$answer" == "y" ]] || { echo "Cancelled."; exit 0; }

{
  limactl shell "$INSTANCE" -- bash -s <<'REMOTE'
set -Eeuo pipefail
cd /home/linusbaptiste.guest/runshore-v2-containerd

echo "=== GO SCOPE PERSISTENCE IMPLEMENTATION ==="
nl -ba ui/backend/scope/persistence.go

echo
echo "=== SCOPE PACKAGE FILES ==="
find ui/backend/scope -maxdepth 2 -type f -print | sort

echo
echo "=== PERSISTENCE CALL SITES ==="
if command -v rg >/dev/null 2>&1; then
  rg -n -C 4 --glob '*.go' \
    'SaveScope|LoadScope|scope\.Persistence|Persist.*Scope|scope\.json|stateFile' \
    ui/backend
else
  grep -RIn --include='*.go' -E \
    'SaveScope|LoadScope|scope\.Persistence|Persist.*Scope|scope\.json|stateFile' \
    ui/backend || true
fi

echo
echo "=== CANONICAL SCOPE DEFINITIONS ==="
nl -ba shared/config/scopes.json

echo
echo "=== FRONTEND / API SCOPE SELECTION REFERENCES ==="
if command -v rg >/dev/null 2>&1; then
  rg -n -C 3 --glob '!node_modules/**' --glob '!dist/**' \
    'scope.*(provider|persist|save)|provider.*scope|/api/.+scope' \
    ui/backend ui/frontend/src | head -n 260 || true
fi

echo
echo "=== FILE STATUS (NO CONTENT CHANGES) ==="
git status --short -- ui/backend/scope ui/backend shared/config/scopes.json \
  runtime/state/scope.json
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
echo "Inspection complete. No source/runtime configuration files changed."
