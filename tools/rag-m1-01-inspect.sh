#!/usr/bin/env bash
# rag-m1-01-inspect.sh — RunShore RAG M1, step 1: READ-ONLY inspection.
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd, branch work/containerd-runtime.
# WHAT IT DOES: looks at knowledge.go, tools.go, the eval folder and the manifest.
#   Changes NO source files. Only writes: this script into tools/ and its log into logs/rag/.
# Every command is printed with "$ " before it runs, so you can see what is executed.

set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
AI="$REPO/ui/backend/ai"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/m1-01-inspect.log"
SELF_DEST="$REPO/tools/rag-m1-01-inspect.sh"

say()  { printf '\n=== %s ===\n' "$*"; }
run()  { printf '$ %s\n' "$*"; eval "$@"; local rc=$?; [ $rc -ne 0 ] && printf '(exit %s)\n' "$rc"; return 0; }

echo "RunShore RAG M1 — step 1: read-only inspection"
echo "Repo: $REPO"
echo "Writes only: $SELF_DEST and $LOG (no source changes)."
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
read -r ans
[ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }

mkdir -p "$LOGDIR" "$REPO/tools"
# Keep a copy of this script in tools/ (idempotent: only copies if different)
SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then
  cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"
fi

# JSON helper: prefer jq, fall back to python3
if command -v jq >/dev/null 2>&1; then JSONTOOL=jq; else JSONTOOL=python3; fi

{
say "1. Where are we (branch, uncommitted files — names only)"
run "cd '$REPO' && git rev-parse --abbrev-ref HEAD"
run "cd '$REPO' && git status --short | head -40"
run "cd '$REPO' && go version"
run "cd '$REPO' && find . -name go.mod -not -path '*/node_modules/*' | head"

say "2. The ai package: files and existing tests"
run "ls -la '$AI'"
run "ls '$AI'/*_test.go 2>/dev/null || echo 'no _test.go files in ai/'"
run "head -5 '$AI/knowledge.go'"

say "3. knowledge.go — size and every function"
run "wc -l '$AI/knowledge.go' '$AI/tools.go'"
run "grep -n '^func ' '$AI/knowledge.go'"

say "4. knowledge.go — searchKnowledge body (from 'func searchKnowledge' to the closing brace)"
run "awk '/^func searchKnowledge/{p=1} p{print NR\": \"\$0} p&&/^}/{exit}' '$AI/knowledge.go'"

say "5. knowledge.go — full file if short (<= 400 lines), so we see the scoring helpers"
N=$(wc -l < "$AI/knowledge.go" 2>/dev/null || echo 0)
if [ "$N" -le 400 ]; then run "cat -n '$AI/knowledge.go'"; else echo "($N lines — too long; functions listed in section 3)"; fi

say "6. tools.go — how search_runbooks calls searchKnowledge"
run "grep -n '^func ' '$AI/tools.go'"
run "grep -n -B3 -A25 'search_runbooks' '$AI/tools.go' | head -120"

say "7. The eval folder"
run "ls -la '$AI/eval'"
run "head -c 1500 '$AI/eval/cases.json'; echo"

say "8. cases.json — counts and the retrieval cases"
if [ "$JSONTOOL" = jq ]; then
  run "jq 'length' '$AI/eval/cases.json'"
  run "jq '[.[] | select(.retrieval_expected==true)] | length' '$AI/eval/cases.json'"
  run "jq -r '.[0] | keys | join(\", \")' '$AI/eval/cases.json'"
  run "jq -r '.[] | select(.retrieval_expected==true) | [.id, (.expected_sources|tostring), .question] | @tsv' '$AI/eval/cases.json'"
else
  run "python3 -I -c 'import json,sys; c=json.load(open(sys.argv[1])); r=[x for x in c if x.get(\"retrieval_expected\")]; print(\"total\",len(c),\"retrieval\",len(r)); print(\"keys:\",\", \".join(c[0].keys())); [print(x.get(\"id\"),x.get(\"expected_sources\"),x.get(\"question\"),sep=\"\\t\") for x in r]' '$AI/eval/cases.json'"
fi

say "9. knowledge/manifest.txt — where it is, size, first lines"
run "cd '$REPO' && find . -path '*/knowledge/manifest.txt' -not -path '*/node_modules/*'"
MAN=$(cd "$REPO" && find . -path '*/knowledge/manifest.txt' -not -path '*/node_modules/*' | head -1)
if [ -n "$MAN" ]; then
  run "wc -l '$REPO/$MAN'"
  run "head -60 '$REPO/$MAN'"
fi

say "10. Where the baseline could live (existing docs/ and logs/ folders)"
run "cd '$REPO' && ls -d docs/* logs/* 2>/dev/null | head -40"
run "cd '$REPO' && git check-ignore -v logs/rag/m1-01-inspect.log || echo 'logs/rag is NOT git-ignored'"

say "Done. Read-only. Log: $LOG"
} 2>&1 | tee "$LOG"

if command -v pbcopy >/dev/null 2>&1; then pbcopy < "$LOG" && echo "(Output copied to clipboard — paste it into the chat.)"; fi
