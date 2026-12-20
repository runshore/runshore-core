#!/usr/bin/env bash
# RunShore RAG M3.1 — focused, read-only Ask AI and retrieval inspection.
# Run on the macOS host from ~/Downloads. It copies itself into tools/ and
# writes only a git-ignored inspection log under logs/rag/.
set -u

REPO="$HOME/runshore-v2-containerd"
SCRIPT_NAME="rag-m3-01-inspect-ask-ai.sh"

printf '%s\n' '============================================================'
printf '%s\n' 'RUNSHORE M3.1 — FOCUSED ASK AI / RETRIEVAL INSPECTION'
printf '%s\n' 'Run on: macOS host'
printf '%s\n' 'Changes: adds this inspection script to tools/ if absent; writes a log only.'
printf '%s\n' 'No application source, index, manifest, staged change or cluster is modified.'
printf '%s\n' '============================================================'

if [ ! -d "$REPO/.git" ]; then
  echo "ERROR: repository not found: $REPO"
  exit 1
fi
cd "$REPO" || exit 1

BRANCH="$(git branch --show-current 2>/dev/null || true)"
if [ "$BRANCH" != "work/containerd-runtime" ]; then
  echo "ERROR: expected branch work/containerd-runtime; found '${BRANCH:-detached/unknown}'"
  echo 'Stop here. Do not inspect a different checkout by accident.'
  exit 1
fi

SELF="${BASH_SOURCE[0]}"
DEST="$REPO/tools/$SCRIPT_NAME"
if [ "$SELF" != "$DEST" ]; then
  if [ -e "$DEST" ] && ! cmp -s "$SELF" "$DEST"; then
    echo "ERROR: $DEST already exists and differs. It will not be overwritten."
    exit 1
  fi
fi

printf '\n(Type y and Enter. Do not paste other commands while this waits.) '
IFS= read -r ANSWER
if [ "$ANSWER" != "y" ]; then
  echo 'Cancelled. No files changed.'
  exit 0
fi

mkdir -p "$REPO/tools" "$REPO/logs/rag"
if [ "$SELF" != "$DEST" ] && [ ! -e "$DEST" ]; then
  cp "$SELF" "$DEST"
  chmod 0755 "$DEST"
fi

if ! git check-ignore -q logs/rag; then
  echo 'ERROR: logs/rag is not ignored by Git. Refusing to write an untracked log.'
  echo 'Inspection script is available at tools/rag-m3-01-inspect-ask-ai.sh.'
  exit 1
fi

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOG="$REPO/logs/rag/m3-01-ask-ai-inspection-$STAMP.log"

inspect() {
  echo
  echo '===== 1. REPOSITORY IDENTITY AND PRESERVATION STATE ====='
  printf 'Repository: '; git rev-parse --show-toplevel
  printf 'Branch: '; git branch --show-current
  printf 'HEAD: '; git rev-parse --short HEAD
  git status --short --branch
  echo 'Staged paths (names only):'
  git diff --cached --name-only
  echo 'Unstaged paths (names only):'
  git diff --name-only

  echo
  echo '===== 2. AI BACKEND FILE INVENTORY ====='
  if [ -d ui/backend/ai ]; then
    find ui/backend/ai -type f \( -name '*.go' -o -name '*.json' -o -name '*.md' \) -print | sort
  else
    echo 'ui/backend/ai not found'
  fi

  echo
  echo '===== 3. AI FRONTEND FILE INVENTORY ====='
  rg -l -i --glob '*.{jsx,tsx,js,ts}' '(AskAiTab|Ask AI|ask.?ai)' ui/frontend/src 2>/dev/null | sort | head -80 || true

  echo
  echo '===== 4. RAG DESIGN AND M2 CONTRACT DOCUMENTS ====='
  for rel in \
    docs/ai/retrieval/m1-case-set-and-findings.md \
    docs/ai/retrieval/m1-lexical-baseline.md \
    docs/ai/retrieval/m2-chunking-stats.md \
    docs/ai/retrieval/m2-index-format.md \
    docs/ai/retrieval/m2-tei-service.md \
    docs/ai/retrieval/m2-memory-results.md \
    docs/ai/retrieval/m2-handoff.md \
    knowledge/adr/ADR_0006_RAG_FOUNDATION.md \
    knowledge/knowledge-reference/METADATA_SCHEMA.md \
    knowledge/manifest.txt; do
    if [ -f "$rel" ]; then
      echo
      echo "--- $rel ---"
      sed -n '1,260p' "$rel"
      LINES="$(wc -l < "$rel" | tr -d ' ')"
      if [ "${LINES:-0}" -gt 260 ]; then echo "[TRUNCATED: $LINES total lines; showing first 260]"; fi
    else
      echo
      echo "--- NOT PRESENT: $rel ---"
    fi
  done

  echo
  echo '===== 5. RAG / RETRIEVAL GO SOURCE AND TESTS ====='
  MATCHES="$(rg -l --glob '*.go' '(retrieval|knowledge-index|ragEmbedder|chunkFile|connectTEIEmbedder|vector|lexical)' ui/backend/ai 2>/dev/null | sort || true)"
  if [ -z "$MATCHES" ]; then
    echo 'No Go files matched the retrieval symbols.'
  else
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      echo
      echo "--- $rel ---"
      sed -n '1,280p' "$rel"
      LINES="$(wc -l < "$rel" | tr -d ' ')"
      if [ "${LINES:-0}" -gt 280 ]; then echo "[TRUNCATED: $LINES total lines; showing first 280]"; fi
    done <<EOF
$MATCHES
EOF
  fi

  echo
  echo '===== 6. ASK AI FRONTEND IMPLEMENTATION ====='
  UI_MATCHES="$(rg -l -i --glob '*.{jsx,tsx,js,ts}' '(AskAiTab|ask.?ai)' ui/frontend/src 2>/dev/null | sort || true)"
  if [ -z "$UI_MATCHES" ]; then
    echo 'No frontend files matched Ask AI identifiers.'
  else
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      echo
      echo "--- $rel ---"
      sed -n '1,260p' "$rel"
      LINES="$(wc -l < "$rel" | tr -d ' ')"
      if [ "${LINES:-0}" -gt 260 ]; then echo "[TRUNCATED: $LINES total lines; showing first 260]"; fi
    done <<EOF
$UI_MATCHES
EOF
  fi

  echo
  echo '===== 7. BACKEND ROUTE REGISTRATION AND ASK AI HANDLERS ====='
  rg -n -i --glob '*.go' '(ask.?ai|askai|chat.?completion|ai.*route|route.*ai)' ui/backend/routes ui/backend 2>/dev/null | head -240 || true

  echo
  echo '===== 8. RAG CONFIGURATION AND FEATURE FLAG REFERENCES ====='
  rg -n -i --hidden \
    --glob '!**/.git/**' --glob '!**/node_modules/**' --glob '!**/vendor/**' \
    --glob '!**/dist/**' --glob '!**/build/**' --glob '!**/*.lock' \
    '(RAG_[A-Z_]+|ASK_AI_[A-Z_]+|retrieval.?mode|feature.?flag.*rag|rag.*feature.?flag)' \
    ui/backend ui/frontend platform/ai tools docs/ai 2>/dev/null | head -240 || true

  echo
  echo '===== 9. ADR REFERENCES ====='
  find knowledge docs -type f \( -iname '*adr*003*' -o -iname '*rag*adr*' \) -print 2>/dev/null | sort
  rg -n -i --glob '*.md' '(ADR-003|ADR_0003|retrieval as an SRE-run service|ASK AI retrieval)' docs knowledge 2>/dev/null | head -160 || true

  echo
  echo '===== 10. INSPECTION SUMMARY ====='
  echo 'This inspection is advisory. No application source or test files were modified.'
  echo 'No tests, builds, commits, pushes, deployments or Kubernetes commands were run.'
  printf 'Log: %s\n' "$LOG"
  printf 'Inspection helper: %s\n' "$DEST"
}

set -o pipefail
inspect 2>&1 | tee "$LOG" | tee /dev/tty | pbcopy
PIPE_RC=$?
if [ "$PIPE_RC" -ne 0 ]; then
  echo "WARNING: inspection/output pipeline returned status $PIPE_RC; log: $LOG" >&2
  exit "$PIPE_RC"
fi

echo
printf 'Inspection output copied to clipboard. Log saved: %s\n' "$LOG"
