#!/usr/bin/env bash
set -Eeuo pipefail

# WHERE TO RUN: Mac. Read-only inspection runs inside Lima runshore-linux.
# No source/config edits, extraction, staging, commits, or service changes.

INSTANCE="runshore-linux"
GUEST_REPO="/home/linusbaptiste.guest/runshore-v2-containerd"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOCAL_LOG="$(mktemp "${TMPDIR:-/tmp}/runshore-scope-inspect.XXXXXX.log")"
REMOTE_LOG="${GUEST_REPO}/logs/rag/scope-config-inspection-${STAMP}.log"
SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

echo "RunShore — scope configuration inspection"
echo "WHERE TO RUN: Mac; reads ${GUEST_REPO} inside Lima ${INSTANCE}"
echo "No source or runtime configuration files will be changed."
echo "(Type y and Enter. Do not paste other commands while this waits.)"
IFS= read -r answer
[[ "$answer" == "y" ]] || { echo "Cancelled."; exit 0; }

{
  limactl shell "$INSTANCE" -- bash -s <<'REMOTE'
set -Eeuo pipefail
REPO="/home/linusbaptiste.guest/runshore-v2-containerd"
cd "$REPO"

echo "=== REPOSITORY ==="
printf 'Path: '; pwd -P
printf 'Branch: '; git branch --show-current
printf 'HEAD: '; git rev-parse HEAD

echo
echo "=== RUNTIME SCOPE FILE ==="
SCOPE_FILE="runtime/state/scope.json"
if [[ -e "$SCOPE_FILE" ]]; then
    stat -c 'Path: %n%nType: %F%nSize: %s bytes%nMode: %a%nModified: %y' "$SCOPE_FILE"
    python3 - "$SCOPE_FILE" <<'PY'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
try:
    data = json.loads(p.read_text(encoding="utf-8"))
except Exception as exc:
    print(f"JSON status: INVALID ({type(exc).__name__}: {exc})")
else:
    print("JSON status: VALID")
    if isinstance(data, dict):
        print("Top-level keys:", ", ".join(sorted(data.keys())) or "<none>")
        print("provider:", repr(data.get("provider", "<MISSING>")))
    else:
        print("Top-level JSON type:", type(data).__name__)
PY
else
    echo "Scope file does not exist: ${SCOPE_FILE}"
fi

echo
echo "=== SCOPE FILE REFERENCES / PRODUCERS ==="
if command -v rg >/dev/null 2>&1; then
    rg -n -C 5 --hidden \
      --glob '!/.git/**' --glob '!logs/**' --glob '!node_modules/**' \
      --glob '!vendor/**' \
      'scope\.json' . || true
else
    grep -RIn --exclude-dir=.git --exclude-dir=logs --exclude-dir=node_modules \
      --exclude-dir=vendor 'scope\.json' . || true
fi

echo
echo "=== SCOPE RESOLUTION LIBRARY ==="
RESOLVER="shared/env/resolve_scope.sh"
if [[ -f "$RESOLVER" ]]; then
    nl -ba "$RESOLVER"
else
    echo "Not found: ${RESOLVER}"
fi

echo
echo "=== WORKLOAD SCOPE DETECTION ==="
nl -ba db-platform/mysql/workload/start.sh | sed -n '45,100p'
echo
echo "=== RELEVANT GIT STATUS ==="
git status --short -- runtime/state/scope.json shared/env/resolve_scope.sh \
  db-platform/mysql/workload/start.sh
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
