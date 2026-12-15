#!/usr/bin/env bash
# rag-m1-04-docs.sh - RunShore RAG M1, step 4: README note, findings doc, final full check.
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd, branch work/containerd-runtime.
# WHAT IT DOES (documentation only - no Go code or Ask AI behaviour changes):
#   1. Adds a "Retrieval evaluation (RAG M1)" section to ui/backend/ai/eval/README.md between
#      marker lines (backed up first; re-running replaces the section, never duplicates it).
#   2. Copies the exported findings doc from ~/Downloads into the repo as
#      docs/ai/retrieval/m1-case-set-and-findings.md, minus its byline line (it carries a display
#      name; RunShore 2 keeps personal identity out of the repo).
#   3. Final check: gofmt, go vet, go test (ai package, gating), go build (gating), then the whole
#      backend test suite (go test ./..., reported, not gating - this step changes no code).
#   4. Lists the M1 files that would go into the commit. NO git commit is made.
# If a gating check fails, README and findings doc are restored from backup (or removed if new).
# Every command is printed with "$ " before it runs. No secrets are printed.

set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
DOWNLOADS="${DOWNLOADS:-$HOME/Downloads}"
BACKEND="$REPO/ui/backend"
README="$BACKEND/ai/eval/README.md"
EXPORT_NAME="RunShore RAG M1 case set and lexical baseline.md"
EXPORT="$DOWNLOADS/$EXPORT_NAME"
FINDINGS="$REPO/docs/ai/retrieval/m1-case-set-and-findings.md"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/m1-04-docs.log"
TS="$(date +%Y%m%d-%H%M%S)"
BK="$LOGDIR/backups/$TS"
SELF_DEST="$REPO/tools/rag-m1-04-docs.sh"
BEGIN='<!-- rag-m1:begin -->'
END='<!-- rag-m1:end -->'

say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }

echo "RunShore RAG M1 - step 4: README note, findings doc, final full check"
echo "Run on: Mac. Repo: $REPO"
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
BRANCH="$(git -C "$REPO" rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" = "work/containerd-runtime" ] || { echo "ERROR: on branch '$BRANCH', expected work/containerd-runtime. Nothing done."; exit 1; }
command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on PATH. Nothing done."; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 not found on PATH. Nothing done."; exit 1; }
[ -f "$BACKEND/ai/eval/retrieval_cases.json" ] || { echo "ERROR: step 3 has not been run (retrieval_cases.json missing). Nothing done."; exit 1; }
[ -f "$README" ] || { echo "ERROR: $README not found. Nothing done."; exit 1; }
printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
read -r ans
[ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }

mkdir -p "$LOGDIR" "$REPO/tools"
exec > >(tee "$LOG") 2>&1

SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then
  cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cat > "$STAGE/section.md" <<'EOF_SECTION'
<!-- rag-m1:begin -->
## Retrieval evaluation (RAG M1)

An offline check of the retrieval step only (`searchKnowledge`, the function behind the
`search_runbooks` tool). It makes no LLM calls and does not change Ask AI behaviour.

Files:

- `cases.json` - the 40-case baseline above; the 12 cases with `retrieval_expected: true`
  are also used here. It stays at exactly 40 cases (`TestEvaluationSuiteHasFiveCasesPerCategory`).
- `retrieval_cases.json` - 31 added retrieval cases. Fields: `id` (`retrieval-NN`), `question`,
  `expected_sources`, `engine`, `tool`, and `trap` where the case is a known trap or corpus gap.
- `../retrieval_eval_test.go` - the harness. `../retrieval_cases_test.go` - validity checks.

How it scores:

- The corpus is the deployed bundle: only the files listed in `knowledge/manifest.txt`, copied
  into a temporary folder, so the result matches what a customer install can search.
- **hit@5**: an expected source appears in the top 5 results. **MRR**: the average of 1/rank of
  the first expected source (0 if absent).
- Only cases whose expected source is in the manifest are scored. Cases that expect a file
  outside the manifest are listed as `out_of_corpus`; cases with no expected source are
  `negative`. Neither is counted as a hit or a miss.

Run it (from `ui/backend`):

    go test -count=1 -run 'TestRetrieval' ./ai/
    RAG_EVAL_REPORT=/path/report.md go test -count=1 -run TestRetrievalEvaluationLexicalBaseline ./ai/

Rules for new cases:

- Write the question in a user's words, not the document's, and keep it under 200 characters
  (the `search_runbooks` limit).
- Every expected source must be listed in `knowledge/manifest.txt`.
- No credentials or tokens in a question.
- Keep engine coverage (MySQL/PXC, PostgreSQL, MongoDB, SAP ASE), tool coverage (PMM, New Relic,
  Splunk) and the known traps. `TestRetrievalCasesFileIsValid` enforces this.

Results: `docs/ai/retrieval/m1-lexical-baseline.md` (scores per case) and
`docs/ai/retrieval/m1-case-set-and-findings.md` (what the baseline showed).
<!-- rag-m1:end -->
EOF_SECTION

say "1. Back up, then update the README section and the findings doc"
run "mkdir -p '$BK' && cp -p '$README' '$BK/README.md'"
FINDINGS_EXISTED=0
if [ -f "$FINDINGS" ]; then FINDINGS_EXISTED=1; run "cp -p '$FINDINGS' '$BK/m1-case-set-and-findings.md'"; fi

printf '$ %s\n' "python3 -I (insert or replace the section between $BEGIN and $END in README.md)"
python3 -I - "$README" "$STAGE/section.md" "$BEGIN" "$END" <<'PYEOF' || { echo "README update failed"; exit 1; }
import sys
path, sec_path, begin, end = sys.argv[1:5]
text = open(path, encoding="utf-8").read()
sec = open(sec_path, encoding="utf-8").read().rstrip("\n") + "\n"
if begin in text and end in text:
    a = text.index(begin)
    b = text.index(end) + len(end)
    new = text[:a] + sec.rstrip("\n") + text[b:]
else:
    new = text.rstrip("\n") + "\n\n" + sec
if new != text:
    open(path, "w", encoding="utf-8").write(new)
    print("README section written.")
else:
    print("README section already up to date.")
PYEOF

if [ -f "$EXPORT" ]; then
  run "mkdir -p '$(dirname "$FINDINGS")'"
  # Drop the byline line (date chip + display name); keep everything else.
  printf '$ %s\n' "grep -v ' · @' '$EXPORT' > '$FINDINGS'   # strips the byline line"
  grep -v ' · @' "$EXPORT" > "$STAGE/findings.md"
  if cmp -s "$STAGE/findings.md" "$FINDINGS" 2>/dev/null; then
    echo "Findings doc already up to date."
  else
    cp "$STAGE/findings.md" "$FINDINGS" && echo "Findings doc written."
  fi
else
  echo "NOTE: export not found at '$EXPORT' - findings doc skipped (re-run when it is in Downloads)."
fi

rollback() {
  say "FAILED at: $1 - rolling back"
  run "cp -p '$BK/README.md' '$README'"
  if [ "$FINDINGS_EXISTED" = 1 ]; then run "cp -p '$BK/m1-case-set-and-findings.md' '$FINDINGS'"
  else run "rm -f '$FINDINGS'"; fi
  echo "Rolled back. Log: $LOG"
  command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
  exit 1
}

say "2. Check: no personal name or secret-like text in the new doc and README section"
if [ -f "$FINDINGS" ]; then
  printf '$ %s\n' "grep -n -i -E '@[a-z]|password|token|secret|api[_-]?key' '$FINDINGS'"
  if grep -n -i -E '@[a-z]|password|token|secret|api[_-]?key' "$FINDINGS"; then rollback "identity/secret scan of findings doc"; else echo "clean"; fi
fi

say "3. gofmt - no file names printed = clean"
printf '$ %s\n' "cd '$BACKEND' && gofmt -l ai/"
OUT="$(cd "$BACKEND" && gofmt -l ai/ 2>&1)"; RC=$?
[ -n "$OUT" ] && echo "$OUT"
{ [ $RC -eq 0 ] && [ -z "$OUT" ]; } || rollback "gofmt"

say "4. go vet (gating)"
run "cd '$BACKEND' && go vet ./ai/" || rollback "go vet"

say "5. go test - ai package (gating)"
run "cd '$BACKEND' && go test -count=1 ./ai/" || rollback "go test ./ai/"

say "6. go build (gating)"
run "cd '$BACKEND' && go build ./..." || rollback "go build"

say "7. Whole backend test suite (reported, not gating: this step changes no code)"
printf '$ %s\n' "cd '$BACKEND' && go test -count=1 ./..."
( cd "$BACKEND" && go test -count=1 ./... ) 2>&1 | tail -40
FULL_RC=${PIPESTATUS[0]}
if [ "$FULL_RC" -eq 0 ]; then echo "FULL SUITE: PASS"; else echo "FULL SUITE: FAIL (exit $FULL_RC) - see lines above; M1 files are not the cause if only other packages fail"; fi

say "8. Files for the M1 commit (names only). NOTHING is committed."
printf '$ %s\n' "cd '$REPO' && git status --short --untracked-files=all -- <M1 files>"
( cd "$REPO" && git status --short --untracked-files=all -- \
    ui/backend/ai/retrieval_eval_test.go ui/backend/ai/retrieval_cases_test.go \
    ui/backend/ai/eval/retrieval_cases.json ui/backend/ai/eval/README.md \
    docs/ai/retrieval/ \
    tools/rag-m1-01-inspect.sh tools/rag-m1-02-harness.sh tools/rag-m1-03-cases.sh tools/rag-m1-04-docs.sh 2>&1 ) || true
echo
echo "Not part of M1 (leave out of the commit): the other untracked files git status showed earlier, e.g. '--caller'."

say "Done. Log: logs/rag/m1-04-docs.log  Backups: $BK"
command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
exit 0
