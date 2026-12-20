#!/usr/bin/env bash
# rag-m1-06-fix-doc.sh - RunShore RAG M1, step 6: bring the findings doc up to date and commit it.
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd, branch work/containerd-runtime.
# WHAT IT DOES (documentation only - no Go code changes):
#   1. Fixes two stale spots in docs/ai/retrieval/m1-case-set-and-findings.md:
#        - the lead sentence that says "nothing is committed"
#        - the closing section "What is left in M1" (both items are done) -> "M1 status"
#      The doc is backed up first; a rerun finds it already fixed and changes nothing.
#   2. Runs gofmt, go vet, go test (ai) and go build; if any fails the doc is restored from backup.
#   3. Commits ONLY the pending ones of three paths: the findings doc, tools/rag-m1-05-commit.sh and this script.
#      Anything else already staged (PRE_REQUISITES.md) stays staged and out of the commit.
#      Author: RunShore <linick@runshore.co.uk> for this one commit. NO push.
# The checks are the gate: when they pass the commit follows with no second question.
# Every command is printed with "$ " before it runs. No secrets are printed.

set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
BACKEND="$REPO/ui/backend"
DOC_REL="docs/ai/retrieval/m1-case-set-and-findings.md"
DOC="$REPO/$DOC_REL"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/m1-06-fix-doc.log"
TS="$(date +%Y%m%d-%H%M%S)"
BK="$LOGDIR/backups/$TS"
SELF_DEST="$REPO/tools/rag-m1-06-fix-doc.sh"
AUTHOR_NAME="RunShore"
AUTHOR_EMAIL="linick@runshore.co.uk"
FILES=("$DOC_REL" "tools/rag-m1-05-commit.sh" "tools/rag-m1-06-fix-doc.sh")

say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }
g()   { git -C "$REPO" "$@"; }

echo "RunShore RAG M1 - step 6: fix the findings doc, then commit it"
echo "Run on: Mac. Repo: $REPO"
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
BRANCH="$(g rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" = "work/containerd-runtime" ] || { echo "ERROR: on branch '$BRANCH', expected work/containerd-runtime. Nothing done."; exit 1; }
command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on PATH. Nothing done."; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 not found on PATH. Nothing done."; exit 1; }
[ -f "$DOC" ] || { echo "ERROR: $DOC_REL missing - run step 4 first. Nothing done."; exit 1; }
[ -f "$REPO/tools/rag-m1-05-commit.sh" ] || { echo "ERROR: tools/rag-m1-05-commit.sh missing - run step 5 first. Nothing done."; exit 1; }

mkdir -p "$LOGDIR" "$REPO/tools"
SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then
  cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"
fi
for f in "${FILES[@]}"; do [ -f "$REPO/$f" ] || { echo "ERROR: missing $f. Nothing done."; exit 1; }; done

printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
read -r ans
[ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }
exec > >(tee "$LOG") 2>&1

say "1. Back up, then fix the two stale spots"
run "mkdir -p '$BK' && cp -p '$DOC' '$BK/'"
printf '$ %s\n' "python3 -I (exact-text replacements in $DOC_REL)"
python3 -I - "$DOC" <<'PYEOF' || { echo "doc update failed"; exit 1; }
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
old1 = " Git shows the four new files as untracked, none ignored, and nothing is committed."
new1 = " Git showed the new files as untracked and none ignored; they are now committed."
old2 = ("## What is left in M1\n\n"
        "1. Add a short README note in `ui/backend/ai/eval/` describing the two case files and how to run the harness.\n"
        "2. Run the full test suite once more, then list the files to commit. Nothing is committed until the owner asks.")
new2 = ("## M1 status\n\n"
        "M1 is complete and committed. The README note is in `ui/backend/ai/eval/`, and the full backend test suite passed before the commit. "
        "Next is M2, measured against this baseline: a relevance threshold so ASK AI can say it found nothing, "
        "smaller chunks so detail pages outrank summary pages, and semantic search for cases like the Sybase/PMM trap.")
n = t
changed = []
if old1 in n: n = n.replace(old1, new1); changed.append("lead sentence")
if old2 in n: n = n.replace(old2, new2); changed.append("closing section")
if n != t:
    open(p, "w", encoding="utf-8").write(n)
    print("Fixed:", ", ".join(changed))
else:
    print("Already up to date - nothing to change.")
PYEOF
run "git -C '$REPO' diff --stat -- '$DOC_REL'"

rollback() {
  say "FAILED at: $1 - restoring the doc"
  run "cp -p '$BK/$(basename "$DOC")' '$DOC'"
  echo "Rolled back. Nothing committed. Log: $LOG"
  command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
  exit 1
}

say "2. Checks (all must pass before committing)"
printf '$ %s\n' "cd '$BACKEND' && gofmt -l ai/"
OUT="$(cd "$BACKEND" && gofmt -l ai/ 2>&1)"; RC=$?
[ -n "$OUT" ] && echo "$OUT"
{ [ $RC -eq 0 ] && [ -z "$OUT" ]; } || rollback "gofmt"
run "cd '$BACKEND' && go vet ./ai/" || rollback "go vet"
run "cd '$BACKEND' && go test -count=1 ./ai/" || rollback "go test"
run "cd '$BACKEND' && go build ./..." || rollback "go build"

say "3. What is waiting to be committed among the three paths"
PENDING="$(g status --porcelain --untracked-files=all -- "${FILES[@]}")"
if [ -z "$PENDING" ]; then
  echo "All three paths are already committed. Nothing to do."
  run "git -C '$REPO' log -1 --format='%h %an <%ae> | %s'"
  command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
  exit 0
fi
echo "$PENDING"
TO_COMMIT=()
while IFS= read -r line; do [ -n "$line" ] && TO_COMMIT+=("${line:3}"); done <<< "$PENDING"
echo "Already staged and staying OUT of this commit:"
run "git -C '$REPO' diff --cached --name-only"

say "4. Stage ONLY these paths, then commit ONLY these paths"
MSG="$(mktemp)"; trap 'rm -f "$MSG"' EXIT
if printf '%s\n' "${TO_COMMIT[@]}" | grep -qx "$DOC_REL"; then
cat > "$MSG" <<'EOF_MSG'
RAG M1: findings doc brought up to date; add step 5 and 6 scripts

- docs/ai/retrieval/m1-case-set-and-findings.md: M1 is complete and
  committed; next steps point at M2
- tools/rag-m1-05-commit.sh: commits exactly the M1 files, leaves other
  staged changes alone
- tools/rag-m1-06-fix-doc.sh: this doc fix
EOF_MSG
else
cat > "$MSG" <<'EOF_MSG'
RAG M1: step 6 script commits without a second prompt when checks pass

The checks (gofmt, vet, go test, build) are the gate; the commit check now
compares against the files that were actually pending, so a rerun after a
partial run no longer reports a false mismatch.
EOF_MSG
fi
cat "$MSG"
run "git -C '$REPO' add -- ${TO_COMMIT[*]}" || { echo "FAILED: git add. Nothing committed."; exit 1; }
run "git -C '$REPO' diff --cached --stat -- ${TO_COMMIT[*]}"
echo "Checks passed - committing ${#TO_COMMIT[@]} file(s) as $AUTHOR_NAME <$AUTHOR_EMAIL> without asking again."
run "git -C '$REPO' -c user.name='$AUTHOR_NAME' -c user.email='$AUTHOR_EMAIL' commit -F '$MSG' -- ${TO_COMMIT[*]}" || { echo "FAILED: git commit. Un-staging."; g reset -q -- "${TO_COMMIT[@]}"; exit 1; }

say "5. Verify: the commit must hold exactly the files that were pending"
IN_COMMIT="$(g show --name-only --format= HEAD | sort)"
echo "$IN_COMMIT"
EXPECTED="$(printf '%s\n' "${TO_COMMIT[@]}" | sort)"
if [ "$IN_COMMIT" != "$EXPECTED" ]; then
  echo "MISMATCH: undoing the commit (files stay on disk)."
  run "git -C '$REPO' reset --soft HEAD~1"
  exit 1
fi
echo "OK: exactly ${#TO_COMMIT[@]} file(s)."

say "6. After the commit"
run "git -C '$REPO' log -2 --format='%h %an <%ae> | %s'"
echo "Still staged but NOT committed (left alone):"
run "git -C '$REPO' diff --cached --name-only"
echo "Not pushed. Remote: unchanged."

say "Done. Log: logs/rag/m1-06-fix-doc.log"
command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
exit 0
