#!/usr/bin/env bash
# runshore-website-publish-architecture-20261210.sh
# WHERE TO RUN: on the Mac, in Terminal.
# HOW : bash ~/runshore-v2-containerd/tools/website/runshore-website-publish-architecture-20261210.sh
#
# WHAT: publishes today's website changes (Technical architecture page, Architecture links,
#       new-console PostgreSQL recovery run in the DEMO walkthrough and Demo story).
#   1. Shows exactly which files changed in ~/Downloads/runshore-website-repo.
#   2. Asks, then commits ONLY those files and pushes to GitHub (linussbap/runshore-website).
#   3. Copies the same files into ~/Downloads/runshore-site-build (adds/overwrites only, never deletes),
#      so your own publish script cannot wipe them again.
#   4. Waits for GitHub Pages and checks the new pages answer HTTP 200.
# Idempotent: if everything is already committed and pushed, it only does steps 3 and 4.
set -u
REPO="$HOME/Downloads/runshore-website-repo"; BUILD="$HOME/Downloads/runshore-site-build"
SITE="https://linussbap.github.io/runshore-website"
TS=$(date +%Y%m%d-%H%M%S); LOGDIR="$HOME/runshore-v2-containerd/logs/website"; mkdir -p "$LOGDIR"
LOG="$LOGDIR/publish-architecture-$TS.log"
exec > >(tee "$LOG") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; "$@"; }
finish() { echo; echo "Log: $LOG"; pbcopy < "$LOG"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
FILES=$(cat <<'LIST'
architecture.html
assets/architecture.css
assets/architecture.js
assets/demo/pg-01-assess-start.webp
assets/demo/pg-02-assess-confirm.webp
assets/demo/pg-03-assess-running.webp
assets/demo/pg-04-assess-console-backup.webp
assets/demo/pg-05-failover-panel.webp
assets/demo/pg-06-failover-running.webp
assets/demo/pg-07-pod-failure.webp
assets/demo/pg-08-pod-failover.webp
assets/demo/pg-09-pod-recovery.webp
assets/demo/pg-10-pod-recovered.webp
assets/demo/pg-11-replica-confirm.webp
assets/demo/pg-12-replica-running.webp
assets/demo/pg-13-replica-result.webp
demo-story/assets/logs/2026-12-10-postgres/pitr-assessment.log.txt
demo-story/assets/logs/2026-12-10-postgres/replication.log.txt
ask-ai.html
assets/demo-walkthrough.js
client-app.html
cloud-platforms.html
cost-control.html
demo-story/index.html
demo-walkthrough.html
demonstrations.html
disclaimer.html
documentation.html
education.html
evidence.html
funding.html
index.html
learn.html
recruiters.html
resources.html
slideshows.html
LIST
)

step "1. Changes in the website repo"
cd "$REPO" || { echo "[FAIL] $REPO not found"; finish 1; }
[ -e .git/stale-maintenance-lock-claude ] && run rm -f .git/stale-maintenance-lock-claude   # left by Claude's git fetch; empty, harmless
for l in $(find .git -name '*.lock' 2>/dev/null); do echo "  [WARN] lock file present: $l (close other git windows first)"; done
run git status -sb | head -1
missing=0; for f in $FILES; do [ -e "$f" ] || { echo "  [FAIL] missing: $f"; missing=1; }; done
[ $missing = 0 ] || finish 1
echo "+ git status --short -- <the $(echo "$FILES" | wc -l | tr -d ' ') files>"; git status --short -- $FILES
OTHER=$(git status --short | grep -v -F -f <(echo "$FILES") || true)
[ -n "$OTHER" ] && { echo "  Other changes in the repo (left alone, not committed):"; echo "$OTHER" | sed 's/^/    /'; }

if [ -n "$(git status --porcelain -- $FILES)" ]; then
  step "2. Commit and push"
  read -r -p "Commit these files and push to GitHub? (Type y and Enter. Do not paste other commands while this waits.) " A
  [ "$A" = y ] || { echo "Stopped. Nothing committed."; finish 0; }
  run git add -- $FILES || finish 1
  run git commit -q -m "Technical architecture page; Architecture links; new-console PostgreSQL PITR, failover, recovery and replication run" || finish 1
  run git log -1 --oneline
else
  step "2. Commit: nothing to commit (already committed)"
fi
if [ "$(git rev-list --count origin/main..HEAD 2>/dev/null || echo 1)" != 0 ]; then
  run git pull --rebase -q origin main || { echo "[FAIL] pull failed; nothing pushed"; finish 1; }
  run git push origin main || { echo "[FAIL] push failed"; finish 1; }
else
  echo "  GitHub already has these commits."
fi

step "3. Copy the same files into runshore-site-build (no deletions)"
if [ -d "$BUILD" ]; then
  n=0; for f in $FILES; do mkdir -p "$BUILD/$(dirname "$f")"; cp -p "$f" "$BUILD/$f" && n=$((n+1)); done
  echo "  copied $n files into $BUILD"
  bad=0; for f in $FILES; do cmp -s "$f" "$BUILD/$f" || { echo "  [WARN] differs: $f"; bad=1; }; done; [ $bad = 0 ] && echo "  runshore-site-build matches the repo for every published file"
else
  echo "  [WARN] $BUILD not found: skipped"
fi

step "4. Live check (GitHub Pages can take a minute or two)"
for i in $(seq 1 18); do
  c=$(curl -s -o /dev/null -w '%{http_code}' "$SITE/architecture.html")
  [ "$c" = 200 ] && break; echo "  waiting... ($((i*10))s, HTTP $c)"; sleep 10
done
for p in architecture.html demo-walkthrough.html documentation.html demo-story/index.html assets/demo/pg-13-replica-result.webp demo-story/assets/logs/2026-12-10-postgres/pitr-assessment.log.txt; do
  printf '  %-62s HTTP %s\n' "$p" "$(curl -s -o /dev/null -w '%{http_code}' "$SITE/$p")"
done
echo; echo "RESULT: $SITE/architecture.html"
echo "        $SITE/demo-walkthrough.html#step-36"
finish 0
