#!/usr/bin/env bash
# =============================================================================
# runshore-v2-commit-apps-files-v1.sh
# RUN ON: Mac (any Terminal). Local commit only: no push, no sync.
#
# Why: moving tools/client-apps -> apps/ dropped 719 app files from git
#   (WordPress wp-includes/images, js/dist, IDURAR frontend/dist, .vscode).
#   Under tools/ the line '!/tools/**' re-included them; under apps/ the
#   general rules 'images/', '**/dist/', '.vscode/' ignore them. The files are
#   all still on this Mac; only git stopped tracking them.
# Fix: give apps/ the same .gitignore block tools/ has (track everything,
#   except node_modules, venvs, runtime, logs, caches and the 3 credential
#   files, which are re-ignored AFTER the 'track everything' line).
# Checks before committing: every dropped file is trackable again, no
#   credential file is staged, the count matches. Then asks y.
# =============================================================================
set -Eeuo pipefail
REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
TS="$(date +%Y%m%d-%H%M%S)"
LOGDIR="$REPO/logs/ui-changes"; LOG="$LOGDIR/commit-apps-files-$TS.log"
mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1
run()  { echo "+ $*"; "$@"; }
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a; [ "$a" = "y" ]; }
finish() { echo; echo "Log: $LOG"; if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi; }
trap finish EXIT
MARK="# >>> RunShore 2: apps/ is tracked as a whole (as tools/client-apps was) >>>"

step "1. Preflight (read only)"
cd "$REPO"
[ ! -e .git/index.lock ] || { echo "STOP: .git/index.lock exists. If no git is running: rm -f .git/index.lock, then run this again."; exit 1; }
run git log -1 --oneline
git log -1 --format=%s | grep -q '^RunShore 2: workspaces, common registration' || { echo "STOP: the last commit is not today's RunShore 2 commit. Nothing changed."; exit 1; }
echo "+ which files tracked under tools/client-apps (previous commit) are not tracked under apps/ now"
python3 - "$REPO" > "$LOGDIR/apps-dropped-$TS.txt" <<'PY'
import subprocess, sys
repo = sys.argv[1]
def tree(rev, path):
    out = subprocess.run(["git", "-C", repo, "ls-tree", "-r", "-z", "--name-only", rev, "--", path], capture_output=True, check=True).stdout
    return [p.decode("utf-8", "surrogateescape") for p in out.split(b"\0") if p]
old = {p.replace("tools/client-apps/", "apps/", 1) for p in tree("HEAD~1", "tools/client-apps")}
new = set(tree("HEAD", "apps"))
for p in sorted(old - new):
    print(p)
PY
DROPPED="$(wc -l < "$LOGDIR/apps-dropped-$TS.txt" | tr -d ' ')"
echo "  dropped by the move: $DROPPED files (list: logs/ui-changes/apps-dropped-$TS.txt)"
[ "$DROPPED" -gt 0 ] || { echo "Nothing to fix."; exit 0; }
missing=0; while IFS= read -r p; do [ -e "$p" ] || missing=$((missing+1)); done < "$LOGDIR/apps-dropped-$TS.txt"
echo "  of these, missing on disk: $missing (expected 0: they are all still here)"

step "2. .gitignore: track apps/ as a whole"
if grep -qxF "$MARK" .gitignore; then
  echo "Already there."
else
  cat >> .gitignore <<EOF

$MARK
!/apps/
!/apps/**
# still never tracked inside it
**/node_modules/
**/.venv/
**/venv/
**/runtime/
**/logs/
**/__pycache__/
*.log
*.pyc
.DS_Store
*.bak*
# local credentials made by the app setup scripts -- after '!/apps/**' so they stay ignored
/apps/django/application/.env
/apps/idurar/application/backend/.env
/apps/wordpress/application/wp-config.php
# <<< RunShore 2: apps/ <<<
EOF
  echo "+ appended the apps/ block to .gitignore"
fi
echo "+ git check-ignore on the dropped files (should be none ignored now)"
STILL="$(git check-ignore --stdin < "$LOGDIR/apps-dropped-$TS.txt" || true)"
if [ -n "$STILL" ]; then echo "STOP: still ignored:"; printf '%s\n' "$STILL" | head -20 | sed 's/^/  /'; echo "Nothing committed. Send me this output."; exit 1; fi
echo "  none ignored"
for c in apps/django/application/.env apps/idurar/application/backend/.env apps/wordpress/application/wp-config.php; do
  [ -e "$c" ] || continue
  git check-ignore -q "$c" || { echo "STOP: $c would be tracked."; exit 1; }
done
echo "  credential files still ignored"

step "3. Stage and check"
run git add -A -- .gitignore apps
ADDED="$(git diff --cached --name-only --diff-filter=A -- apps | wc -l | tr -d ' ')"
echo "  newly tracked under apps/: $ADDED (dropped by the move: $DROPPED)"
BAD="$(git diff --cached --name-only --diff-filter=AM | grep -E 'wp-config\.php$|/venv/|node_modules/|(^|/)runtime/|(^|/)shared/secrets/|\.pem$|\.key$' || true)"
ENVS="$(git diff --cached --name-only --diff-filter=AM | grep -E '\.env$' || true)"
if [ -n "$BAD$ENVS" ]; then echo "STOP: these look like secrets or local files:"; printf '%s\n%s\n' "$BAD" "$ENVS" | sed '/^$/d; s/^/  /'; run git reset -q; echo "Unstaged. Nothing committed."; exit 1; fi
echo "  secret check: none"
OTHER="$(git diff --cached --name-only | grep -vE '^(apps/|\.gitignore$)' || true)"
[ -z "$OTHER" ] || { echo "Also staged (from before):"; printf '%s\n' "$OTHER" | sed 's/^/  /'; }
run git diff --cached --shortstat

MSG="$(mktemp)"
cat > "$MSG" <<'M'
Keep every client-app file tracked under apps/

Moving tools/client-apps to apps/ dropped 719 app files from git (WordPress
wp-includes/images and js/dist, IDURAR frontend/dist, .vscode): under tools/
'!/tools/**' re-included them, under apps/ the general 'images/', '**/dist/'
and '.vscode/' rules ignored them. apps/ now has the same .gitignore block as
tools/: everything tracked except node_modules, venvs, runtime, logs, caches
and the three local credential files.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01FHkUdssFZdP1iLpevF1Ey1
M
echo; sed 's/^/  | /' "$MSG"; echo
if ask "Commit this locally (no push)?"; then
  run git commit -q -F "$MSG"; rm -f "$MSG"
  run git log -2 --oneline
  echo; echo "RESULT: app files tracked again; committed locally. Not pushed."
else
  rm -f "$MSG"; echo "RESULT: staged, not committed."
fi
