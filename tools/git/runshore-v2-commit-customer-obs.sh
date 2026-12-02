#!/usr/bin/env bash
# runshore-v2-commit-customer-obs.sh
# RUN ON: Mac. Commits the Customer observability work (New Relic + Splunk registration, Monitor for every
# tool, Customer page layout) on main, then runs repo-sync. Asks before committing and before syncing.
# Leaves out: logs/, runtime/, secrets, and the stray files in the repo root (Auto-updated, Downloading, New, ...).
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"; cd "$REPO"
LOG="$REPO/logs/git/commit-customer-obs-$(date +%Y%m%d-%H%M%S).log"; mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
ask() { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
run() { echo "+ $*"; "$@"; }
trap 'echo; echo "Log: ${LOG#$REPO/}"; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"' EXIT

echo "=== 1. Branch and changes ==="
B="$(git branch --show-current)"; echo "+ git branch --show-current -> $B"
[ "$B" = main ] || { echo "Not on main. Nothing committed."; exit 1; }
NEW=(observability/newrelic/registration/remote observability/splunk/registration/remote tools/ui/payload tools/git/runshore-v2-commit-customer-obs.sh)
while IFS= read -r f; do NEW+=("$f"); done < <(git ls-files --others --exclude-standard tools/environments tools/ui | grep -E '\.sh$' | grep -v '^tools/ui/payload/')
echo "+ git status --short (tracked changes)"; git status --short --untracked-files=no
echo "  new files/folders to add: ${#NEW[@]}"; printf '    %s\n' "${NEW[@]}"
echo "  left out (stray, root):"; git ls-files --others --exclude-standard | grep -v / | sed 's/^/    /' || true

echo; echo "=== 2. Stage ==="
run git add -u
run git add -- "${NEW[@]}"
BAD="$(git diff --cached --name-only | grep -iE '(^|/)(secrets?\.env|.*\.secrets\.env|\.env)$|/runtime/|^logs/' || true)"
[ -z "$BAD" ] || { echo "  Secret or runtime files staged -- unstaging everything. Nothing committed:"; echo "$BAD" | sed 's/^/    /'; git reset -q; exit 1; }
echo "+ git diff --cached --stat"; git diff --cached --stat | tail -15
ask "Commit these changes on main?" || { git reset -q; echo "Unstaged. Nothing committed."; exit 0; }

echo; echo "=== 3. Commit ==="
git commit -q -F - <<'MSG'
Customer observability: New Relic + Splunk registration, Monitor for every tool, Customer page layout

- New Relic and Splunk customer adapters (observability/<tool>/registration/remote/<engine>/customer_db.sh),
  per-owner names and labels (G4); Splunk via OpenTelemetry collectors, SAP ASE via a tsql collector
- Backend: ?tool=splunk, Monitor asks every registered tool, collectors per tool
- Monitor page tool-neutral: cards across tools, Open PMM / New Relic / Splunk per database
- Customer Databases: one panel with table + Activity, Info column, accordion right column,
  registration log with Copy/Clear, Sybase Test pod choice, tool Start/Stop guard

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01FHkUdssFZdP1iLpevF1Ey1
MSG
run git log --oneline -1

echo; echo "=== 4. Repo sync ==="
if command -v repo-sync >/dev/null 2>&1; then
  ask "Run repo-sync now (other machines pull main)?" && run repo-sync || echo "  Not synced. Run: repo-sync"
else
  echo "  repo-sync is not on PATH here. Run it the way you usually do."
fi
