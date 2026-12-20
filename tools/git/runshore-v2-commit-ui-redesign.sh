#!/usr/bin/env bash
###############################################################################
# tools/git/runshore-v2-commit-ui-redesign.sh
# WHERE TO RUN: the Mac (Terminal). Repo: ~/runshore-v2. Commits only -- nothing is pushed.
#
#   1. show      branch and every file that will be committed (logs/ and runtime/ are ignored)
#   2. check     no secret-looking files; frontend build (npm run build); backend tests (go test)
#                -- stops here, committing nothing, if either fails
#   3. commit    asks once, then: new branch ui-workspace-redesign from main, git add -A, commit
# Never touched: secure.sh, any remote (no push), your running services.
# Output is saved to logs/git/ and copied to the clipboard.
###############################################################################
set -uo pipefail
REPO="$HOME/runshore-v2"
BRANCH="ui-workspace-redesign"
LOG_DIR="$REPO/logs/git"; mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/commit-ui-redesign-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG") 2>&1
finish() { local rc=$?; echo; echo "Log: ${LOG#$REPO/}"; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to the clipboard)"; exit "$rc"; }
trap finish EXIT
run() { echo "+ $*"; "$@"; }

echo "== RunShore 2: commit the UI redesign == $(date '+%Y-%m-%d %H:%M:%S %Z')"
echo "   Where: Mac. Repo: $REPO"
cd "$REPO" || { echo "[FAIL] $REPO not found -- run this on the Mac"; exit 1; }

echo; echo "== 1/3 What will be committed =="
run git branch --show-current
run git status --short
N=$(git status --short | wc -l | tr -d ' ')
[[ "$N" -gt 0 ]] || { echo "[STOP] nothing to commit"; exit 0; }
echo "[INFO] $N changed or new files"

echo; echo "== 2/3 Checks =="
echo "+ git status --short | names that look like secrets (.env, *.pem, *.key, secure.sh, id_rsa)"
BAD=$(git status --short | awk '{print $NF}' | grep -E '(^|/)\.env$|\.pem$|\.key$|(^|/)secure\.sh$|id_rsa' || true)
if [[ -n "$BAD" ]]; then echo "[FAIL] secret-looking files would be committed:"; echo "$BAD"; exit 1; fi
echo "[OK] no secret-looking files"
echo "+ (cd ui/frontend && npm run build)"
( cd ui/frontend && npm run build ) > "$LOG_DIR/npm-build.out" 2>&1 \
  && echo "[OK] frontend builds" \
  || { echo "[FAIL] frontend build failed -- last lines:"; tail -25 "$LOG_DIR/npm-build.out"; exit 1; }
echo "+ (cd ui/backend && go vet ./... && go test ./...)"
( cd ui/backend && go vet ./... && go test ./... ) > "$LOG_DIR/go-test.out" 2>&1 \
  && { echo "[OK] backend vet and tests pass"; grep -E "^(ok|FAIL)" "$LOG_DIR/go-test.out" | sed 's/^/    /'; } \
  || { echo "[FAIL] backend vet/tests failed -- last lines:"; tail -30 "$LOG_DIR/go-test.out"; exit 1; }

echo; echo "== 3/3 Commit =="
echo "   Creates branch $BRANCH from $(git branch --show-current) and commits all $N files there (main itself is not changed)."
read -r -p "Commit now? (Type y and Enter. Do not paste other commands while this waits.) " ans
[[ "$ans" == "y" ]] || { echo "[STOP] nothing committed"; exit 0; }
if git show-ref --verify --quiet "refs/heads/$BRANCH"; then run git switch "$BRANCH"; else run git switch -c "$BRANCH"; fi || exit 1
run git add -A || exit 1
MSG=$(mktemp)
cat > "$MSG" <<'MSGEOF'
RunShore 2: workspace UI redesign, customer-site Sybase/Spring and DEMO app fixes

UI (all workspaces):
- one column template: every column ends level with the workspace menu (workspaceDepth.js)
- shared collapsible panels: 42px one-line headers, chevron at the right edge,
  accordion groups (one open at a time), optional centred title
- sentence case on screen (displayText.js); product names keep their spelling
- RunShore brand panel on top; Host first in the status row; narrower button rows
  (per-column widths) and side columns; font sizes one step smaller (tools/ui/font-step.py)
- DEMO: Database / Observability / Platform status on the left, Apps panel on the right
  (one app open at a time, run log inside its card, fits the window), Operations Console /
  Workloads / Run Diagnostics in the RunShore databases header, tabs and feed as separate panels
- observability cell redesigned (P / N / S squares + registered tools)
- fixes: missing CollapseButton import that blanked DEMO; removed unused styles/uiStyles.js

Customer site (Windows laptop, WSL):
- SAP ASE + Spring Customer Orders, IDURAR + MongoDB setup scripts (tools/environments)
- customer_db.sh adapters for MongoDB and Sybase ASE; Sybase accepted (PMM does not support it)
- connection result only set by test/register; customer-site runbook

DEMO:
- tools/environments/runshore-demo-sybasejava-recover.sh: V1 teardown + deploy when the
  app login exists but its Secret is missing

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01FHkUdssFZdP1iLpevF1Ey1
MSGEOF
run git commit -F "$MSG" || { rm -f "$MSG"; echo "[FAIL] commit failed (see above); nothing pushed"; exit 1; }
rm -f "$MSG"
echo
run git log --oneline -1
run git status --short
echo "[DONE] committed on branch $BRANCH (not pushed). To bring it into main later: git switch main && git merge --ff-only $BRANCH"
