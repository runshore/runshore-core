#!/usr/bin/env bash
# =============================================================================
# runshore-v2-commit-today-v1.sh
# RUN ON: Mac (any Terminal). Commits today's RunShore 2 work LOCALLY.
# No push, no pull, no repo sync (those come after, when you say so).
#
# Steps
#   1. Show what changed, by area.
#   2. .gitignore: keep tracking IDURAR's frontend .env / temp.env under apps/
#      (no secrets: VITE_BACKEND_SERVER, VITE_FILE_BASE_URL, PROD -- they were
#      tracked under tools/client-apps and repo-sync.sh allows them).
#   3. Offers to delete 2 superseded, never-run scripts in tools/ui/.
#   4. Stages exactly: apps/ support/ ui/ docs/ db-platform/ observability/
#      scripts/ knowledge/ .gitignore tools/  (the empty stray files 'vite' and
#      'frontend@0.0.0' at the repo root are NOT added).
#   5. Secret check on what is staged; stops and unstages if anything looks
#      like a password file.
#   6. Shows the summary and the message; commits only after y.
# Output logged and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
TS="$(date +%Y%m%d-%H%M%S)"
LOGDIR="$REPO/logs/ui-changes"; LOG="$LOGDIR/commit-today-$TS.log"
mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1
run()  { echo "+ $*"; "$@"; }
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a; [ "$a" = "y" ]; }
finish() { echo; echo "Log: $LOG"; if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi; }
trap finish EXIT
PATHS=(apps support ui docs db-platform observability scripts knowledge .gitignore tools)

step "1. What changed (read only)"
cd "$REPO"
run git branch --show-current
run git log -1 --oneline
[ "$(git branch --show-current)" = main ] || { echo "STOP: not on main."; exit 1; }
[ -d apps ] && [ -d support ] || { echo "STOP: apps/ or support/ missing; the moves are not done."; exit 1; }
echo "+ git status --short | (count by area)"
git status --short | awk '{p=$2; gsub(/"/,"",p); split(p,a,"/"); k=a[1]; if (k=="tools" && a[2]=="client-apps") k="tools/client-apps (moved to apps/)"; print $1, k}' | sort | uniq -c | sort -rn

step "2. .gitignore: keep IDURAR's frontend settings tracked under apps/"
if grep -qxF '!/apps/idurar/application/frontend/.env' .gitignore; then
  echo "Already there."
else
  {
    echo ""
    echo "# RunShore 2: IDURAR's frontend settings (VITE_* URLs, no secrets) stay tracked, as under tools/client-apps."
    echo "!/apps/idurar/application/frontend/.env"
    echo "!/apps/idurar/application/frontend/temp.env"
  } >> .gitignore
  echo "+ appended 2 exceptions to .gitignore"
fi

step "3. Superseded scripts in tools/ui (never run, replaced by later versions)"
OLD=(tools/ui/runshore-v2-step2-registration-panel-v1.sh tools/ui/runshore-v2-tidy-databases-v1.sh)
present=(); for f in "${OLD[@]}"; do [ -f "$f" ] && present+=("$f"); done
if [ "${#present[@]}" -gt 0 ]; then
  printf '  %s\n' "${present[@]}"
  if ask "Delete these ${#present[@]} superseded scripts (keeps the rest of tools/ui)?"; then run rm -f "${present[@]}"; else echo "Kept (they will be committed)."; fi
else
  echo "None left."
fi

step "4. Stage"
STAGE=(); for p in "${PATHS[@]}"; do [ -e "$p" ] && STAGE+=("$p"); done
run git add -A -- "${STAGE[@]}"
echo "+ git status --short | grep -c '^??'   (anything still untracked)"
git status --short | grep '^??' | sed 's/^/  untracked (not committed): /' || true

step "5. Secret check on what is staged"
BAD="$(git diff --cached --name-only --diff-filter=AM | grep -E '(^|/)shared/secrets/|wp-config\.php$|(^|/)secrets\.env$|\.pem$|\.key$|/venv/|node_modules/|(^|/)runtime/' || true)"
ENVS="$(git diff --cached --name-only --diff-filter=AM | grep -E '\.env$' | grep -vxE 'apps/idurar/application/frontend/(\.env|temp\.env)' || true)"
if [ -n "$BAD$ENVS" ]; then
  echo "STOP: these look like secrets or local files:"; printf '%s\n%s\n' "$BAD" "$ENVS" | sed '/^$/d; s/^/  /'
  run git reset -q
  echo "Unstaged everything. Nothing committed. Send me this output."; exit 1
fi
echo "  none found"

step "6. Summary"
echo "+ git diff --cached --shortstat"; git diff --cached --shortstat
echo "+ renames detected (moves keep their history): $(git diff --cached -M --name-status | grep -c '^R' || true)"
MSG_FILE="$(mktemp)"
cat > "$MSG_FILE" <<'MSG'
RunShore 2: workspaces, common registration, consistent DEMO screen; apps/ and support/ out of tools/

- Workspaces: CUSTOMER (customer connection details), INHOUSE (customer dump
  import screen: engine/version detection, upgrade check), DEMO (all V1 actions).
- Common Registration panel: one database, many observability tools; a tool
  must be running before a database is registered with it.
- DEMO: one three-column layout on every page (Deployments | page + tabs |
  Platform Status), one button scheme, tab bar wraps.
- Client apps moved tools/client-apps -> apps/ (product code); every
  reference, the Apps tab, the Sybase deploy notes and Ask AI's notes updated.
- Customer-useful support scripts moved tools/ -> support/; Ask AI searches
  support/ only (operator tools no longer reach customers).
- OBSERVE MySQL: the login and network checks run in the same place (PMM
  client pod preferred); the password goes in on stdin.
- Django setup adds missing database connection keys to application/.env.
- tools/ui: the operator scripts used to make these changes.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01FHkUdssFZdP1iLpevF1Ey1
MSG
echo; echo "Commit message:"; sed 's/^/  | /' "$MSG_FILE"; echo
if ask "Commit this locally (no push)?"; then
  run git commit -q -F "$MSG_FILE"
  rm -f "$MSG_FILE"
  run git log -1 --oneline
  echo; echo "RESULT: committed locally. Not pushed. Next: repo sync, when you say so."
else
  rm -f "$MSG_FILE"
  echo "Not committed. The files stay staged (git reset to unstage)."
  echo "RESULT: staged, not committed."
fi
