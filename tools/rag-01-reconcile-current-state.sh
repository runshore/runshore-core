#!/usr/bin/env bash
set -Eeuo pipefail

###############################################################################
# RunShore RAG — Step 1: reconcile the current repository state
# Run on: Mac, using the primary checkout at ~/runshore-v2-containerd.
# Scope: read-only inspection of Git, RAG docs, AI source and retrieval tooling.
# Writes only: this script copied to tools/ and an ignored logs/rag/ report.
###############################################################################

ROOT="${RUNSHORE_REPO:-${HOME}/runshore-v2-containerd}"
SCRIPT_NAME="rag-01-reconcile-current-state.sh"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

printf '%s\n' 'RunShore RAG — reconcile current repository state'
printf '%s\n' 'Run on: Mac. Repository: ~/runshore-v2-containerd (override: RUNSHORE_REPO).'
printf '%s\n' 'Read-only inspection. It creates an ignored report and copies this script into tools/.'
printf '%s\n' '(Type y and Enter. Do not paste other commands while this waits.)'
printf '$ read -r answer\n'
IFS= read -r answer
if [[ "$answer" != "y" ]]; then
  printf '%s\n' 'Cancelled; no repository files changed.'
  exit 0
fi

printf '$ test -d %q\n' "$ROOT"
if [[ ! -d "$ROOT" ]]; then
  printf '[ERROR] Repository directory not found: %s\n' "$ROOT" >&2
  exit 2
fi

printf '$ git -C %q rev-parse --is-inside-work-tree\n' "$ROOT"
if ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  printf '[ERROR] Not a Git working tree: %s\n' "$ROOT" >&2
  exit 2
fi

printf '$ cd %q\n' "$ROOT"
cd "$ROOT"
printf '$ git check-ignore -q logs/rag/.rag-ignore-probe\n'
if ! git check-ignore -q logs/rag/.rag-ignore-probe; then
  printf '[ERROR] logs/rag is not ignored by Git; refusing to create an unignored report.\n' >&2
  exit 3
fi

printf '$ mkdir -p tools logs/rag\n'
mkdir -p tools logs/rag
TARGET="${ROOT}/tools/${SCRIPT_NAME}"
if [[ -e "$TARGET" ]]; then
  printf '$ cmp -s %q %q\n' "$SELF" "$TARGET"
  if ! cmp -s "$SELF" "$TARGET"; then
    printf '[ERROR] Refusing to overwrite a different existing file: %s\n' "$TARGET" >&2
    exit 4
  fi
  printf '[OK] Identical inspection script already present in tools/.\n'
else
  printf '$ cp -p %q %q\n' "$SELF" "$TARGET"
  cp -p "$SELF" "$TARGET"
  printf '[OK] Inspection script copied to tools/.\n'
fi

printf '$ date -u +%%Y%%m%%dT%%H%%M%%SZ\n'
STAMP="$(date -u '+%Y%m%dT%H%M%SZ')"
LOG="${ROOT}/logs/rag/rag-01-reconcile-current-state-${STAMP}.log"
# Tee is used so the user sees the report live and the same output is retained.
printf '$ tee %q (live report capture)\n' "$LOG"
exec > >(tee "$LOG") 2>&1

section() { printf '\n========== %s ==========\n' "$1"; }
run() {
  printf '$'
  printf ' %q' "$@"
  printf '\n'
  "$@"
}
show_file() {
  local file="$1"
  local start="${2:-1}"
  local count="${3:-260}"
  if [[ -f "$file" ]]; then
    printf '\n$ sed -n %q,%qp %q\n' "$start" "$((start + count - 1))" "$file"
    sed -n "${start},$((start + count - 1))p" "$file"
  else
    printf '[NOT PRESENT] %s\n' "$file"
  fi
}

section 'LOCATION AND GIT IDENTITY'
printf 'Repository: %s\n' "$ROOT"
run git branch --show-current
run git log -1 --format='%H%n%h %an <%ae> | %s'

section 'RECENT COMMITS'
run git log -20 --date=short --pretty=format:'%h %ad %d %s' --all
printf '\n'

section 'COMMITS AFTER THE RECORDED M2 GATE'
printf "$ git cat-file -e 'f3c8863^{commit}'\n"
if git cat-file -e 'f3c8863^{commit}' 2>/dev/null; then
  run git log --oneline --decorate f3c8863..HEAD -- docs/ai/retrieval ui/backend/ai platform/ai/embeddings tools
else
  printf '[NOTE] Commit f3c8863 is not present in this checkout history.\n'
fi

section 'WORKING TREE — PRESERVE ALL EXISTING CHANGES'
run git status --short
run git diff --cached --name-status
run git diff --name-status

section 'RAG DOCUMENT INVENTORY'
if [[ -d docs/ai/retrieval ]]; then
  run find docs/ai/retrieval -maxdepth 3 -type f -print
else
  printf '[NOT PRESENT] docs/ai/retrieval\n'
fi
printf '\nADR-003 candidates:\n'
run find docs -type f -iname '*adr*003*' -print
show_file docs/ai/retrieval/m2-handoff.md 1 320
show_file docs/ai/retrieval/m2-memory-results.md 1 220

section 'RAG AND AI TOOLING INVENTORY'
run find tools -maxdepth 1 -type f -name 'rag*' -print
run find ui/backend/ai -maxdepth 3 -type f -name '*.go' -print
run find platform/ai/embeddings -maxdepth 4 -type f -print

section 'KNOWLEDGE MANIFEST'
show_file knowledge/manifest.txt 1 240

section 'CORE RETRIEVAL SOURCE — CURRENT CONTENT'
for file in \
  ui/backend/ai/chunk.go \
  ui/backend/ai/index.go \
  ui/backend/ai/embed_tei.go \
  ui/backend/ai/retrieval.go \
  ui/backend/ai/retriever.go \
  ui/backend/ai/index_test.go \
  ui/backend/ai/retrieval_test.go \
  ui/backend/ai/provider.go \
  ui/backend/ai/provider_registry.go \
  ui/backend/ai/citations.go
 do
  show_file "$file" 1 300
done

section 'RETRIEVAL IMPLEMENTATION MARKERS'
printf '$ grep -RIn (RAG retrieval markers) ui/backend/ai platform/ai tools docs/ai/retrieval\n'
grep -RIn \
  --include='*.go' --include='*.sh' --include='*.yaml' --include='*.yml' --include='*.md' \
  -E 'hybrid|semantic|nearest\(|RAG_RETRIEVAL|RAG_EMBED_URL|tei-embeddings|circuit.?breaker|relevance|lexical fallback|vector' \
  ui/backend/ai platform/ai tools docs/ai/retrieval 2>/dev/null || true

section 'RETRIEVAL DOCUMENTATION AND DEPLOYMENT CONFIGURATION'
for file in \
  docs/ai/retrieval/ADR-003.md \
  docs/ai/retrieval/adr-003.md \
  docs/ai/retrieval/m2-index-format.md \
  docs/ai/retrieval/m2-tei-service.md \
  docs/ai/retrieval/m2-chunking-stats.md \
  platform/ai/embeddings/kubernetes/tei-embeddings.yaml
 do
  show_file "$file" 1 260
done

section 'GO MODULE AND EXISTING AI TEST NAMES'
show_file ui/backend/go.mod 1 180
if [[ -d ui/backend/ai ]]; then
  printf '$ find ui/backend/ai -type f -name "*_test.go" -print\n'
  find ui/backend/ai -type f -name '*_test.go' -print
fi

section 'FINAL CHANGE SUMMARY'
printf 'Inspection report: %s\n' "$LOG"
printf 'Inspection helper: %s\n' "$TARGET"
printf '%s\n' 'No tracked source, manifest, deployment, index or runtime state was modified by this inspection.'

printf '$ command -v pbcopy\n'
if command -v pbcopy >/dev/null 2>&1; then
  printf '$ pbcopy < %q\n' "$LOG"
  pbcopy < "$LOG"
  printf '[OK] Report copied to clipboard.\n'
else
  printf '[WARN] pbcopy is unavailable; report remains at %s\n' "$LOG"
fi
