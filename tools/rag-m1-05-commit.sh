#!/usr/bin/env bash
# rag-m1-05-commit.sh - RunShore RAG M1, step 5: commit the M1 files (local commit only, no push).
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd, branch work/containerd-runtime.
# WHAT IT DOES:
#   1. Checks the branch and that the 10 M1 files exist.
#   2. Re-runs gofmt, go vet, go test (ai) and go build - nothing is committed unless they pass.
#   3. Stages ONLY the 10 M1 paths and commits ONLY those paths. Anything else already staged
#      (for example PRE_REQUISITES.md) stays staged and is NOT part of this commit.
#   4. Commits as "RunShore <linick@runshore.co.uk>" for this one commit (matches earlier commits;
#      your git config is not changed).
#   5. Verifies the commit holds exactly the 10 files; if not, undoes the commit (soft reset).
#   NO push. Idempotent: if the M1 files are already committed, it says so and stops.
# Every command is printed with "$ " before it runs. No secrets are printed.

set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
BACKEND="$REPO/ui/backend"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/m1-05-commit.log"
SELF_DEST="$REPO/tools/rag-m1-05-commit.sh"
AUTHOR_NAME="RunShore"
AUTHOR_EMAIL="linick@runshore.co.uk"

# The 10 M1 paths. This script itself (tools/rag-m1-05-commit.sh) is left out of the commit.
M1_FILES=(
  "docs/ai/retrieval/m1-lexical-baseline.md"
  "docs/ai/retrieval/m1-case-set-and-findings.md"
  "tools/rag-m1-01-inspect.sh"
  "tools/rag-m1-02-harness.sh"
  "tools/rag-m1-03-cases.sh"
  "tools/rag-m1-04-docs.sh"
  "ui/backend/ai/eval/README.md"
  "ui/backend/ai/eval/retrieval_cases.json"
  "ui/backend/ai/retrieval_cases_test.go"
  "ui/backend/ai/retrieval_eval_test.go"
)

say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }
g()   { git -C "$REPO" "$@"; }

echo "RunShore RAG M1 - step 5: commit the M1 files (local only, no push)"
echo "Run on: Mac. Repo: $REPO"
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
BRANCH="$(g rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" = "work/containerd-runtime" ] || { echo "ERROR: on branch '$BRANCH', expected work/containerd-runtime. Nothing done."; exit 1; }
command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on PATH. Nothing done."; exit 1; }
for f in "${M1_FILES[@]}"; do
  [ -f "$REPO/$f" ] || { echo "ERROR: missing $f - run the earlier M1 steps first. Nothing done."; exit 1; }
done

mkdir -p "$LOGDIR" "$REPO/tools"
exec > >(tee "$LOG") 2>&1

SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then
  cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"
fi

say "1. What is already staged (these stay OUT of this commit)"
run "git -C '$REPO' diff --cached --name-only"

say "2. What is waiting to be committed among the M1 files"
PENDING="$(g status --porcelain --untracked-files=all -- "${M1_FILES[@]}")"
if [ -z "$PENDING" ]; then
  echo "All M1 files are already committed. Nothing to do."
  run "git -C '$REPO' log -1 --format='%h %an <%ae> | %s'"
  command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
  exit 0
fi
echo "$PENDING"

say "3. Final checks before committing (all must pass)"
printf '$ %s\n' "cd '$BACKEND' && gofmt -l ai/"
OUT="$(cd "$BACKEND" && gofmt -l ai/ 2>&1)"; RC=$?
[ -n "$OUT" ] && echo "$OUT"
{ [ $RC -eq 0 ] && [ -z "$OUT" ]; } || { echo "FAILED: gofmt. Nothing committed."; exit 1; }
run "cd '$BACKEND' && go vet ./ai/" || { echo "FAILED: go vet. Nothing committed."; exit 1; }
run "cd '$BACKEND' && go test -count=1 ./ai/" || { echo "FAILED: go test. Nothing committed."; exit 1; }
run "cd '$BACKEND' && go build ./..." || { echo "FAILED: go build. Nothing committed."; exit 1; }

say "4. Commit message"
MSG="$(mktemp)"; trap 'rm -f "$MSG"' EXIT
cat > "$MSG" <<'EOF_MSG'
RAG M1: retrieval evaluation harness and lexical baseline (ADR-003)

Offline retrieval check, no LLM calls and no change to Ask AI behaviour.
A Go test calls searchKnowledge (the search_runbooks function) against a
temporary bundle built from knowledge/manifest.txt and reports hit@5 and MRR.

- retrieval_eval_test.go: harness; classes scored / out_of_corpus / negative
- eval/retrieval_cases.json: 31 added cases covering MySQL/PXC, PostgreSQL,
  MongoDB, SAP ASE and PMM, New Relic, Splunk, with the known traps
- retrieval_cases_test.go: validity checks for the case file
- docs/ai/retrieval: lexical baseline (hit@5 31/32, MRR 0.885 over 43 cases)
  and the findings write-up
- eval/README.md: how to run the harness and add cases
- tools/rag-m1-01..04: the step scripts that produced the above
EOF_MSG
cat "$MSG"

say "5. Stage ONLY the M1 paths, then commit ONLY those paths"
run "git -C '$REPO' add -- ${M1_FILES[*]}" || { echo "FAILED: git add (a path may be git-ignored). Nothing committed."; exit 1; }
run "git -C '$REPO' diff --cached --stat -- ${M1_FILES[*]}"
printf 'Commit these 10 files as %s <%s>? (Type y and Enter. Do not paste other commands while this waits.) ' "$AUTHOR_NAME" "$AUTHOR_EMAIL"
read -r ans
if [ "$ans" != "y" ]; then
  echo "Stopped. Un-staging the M1 files again; nothing committed."
  run "git -C '$REPO' reset -q -- ${M1_FILES[*]}"
  exit 0
fi
run "git -C '$REPO' -c user.name='$AUTHOR_NAME' -c user.email='$AUTHOR_EMAIL' commit -F '$MSG' -- ${M1_FILES[*]}" || { echo "FAILED: git commit. Un-staging."; g reset -q -- "${M1_FILES[@]}"; exit 1; }

say "6. Verify: the commit must hold exactly the 10 M1 files"
printf '$ %s\n' "git -C '$REPO' show --name-only --format= HEAD"
IN_COMMIT="$(g show --name-only --format= HEAD | sort)"
echo "$IN_COMMIT"
EXPECTED="$(printf '%s\n' "${M1_FILES[@]}" | sort)"
if [ "$IN_COMMIT" != "$EXPECTED" ]; then
  echo "MISMATCH: the commit does not hold exactly the M1 files. Undoing it (files stay on disk, staged)."
  run "git -C '$REPO' reset --soft HEAD~1"
  exit 1
fi
echo "OK: exactly 10 files."

say "7. After the commit"
run "git -C '$REPO' log -1 --format='%h %an <%ae> | %s'"
echo "Still staged but NOT committed (left alone):"
run "git -C '$REPO' diff --cached --name-only"
echo "Not pushed. Remote: unchanged."

say "Done. Log: logs/rag/m1-05-commit.log"
command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
exit 0
