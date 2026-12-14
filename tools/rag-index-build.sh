#!/usr/bin/env bash
# rag-index-build.sh - RunShore RAG: build the vector index of the Ask AI knowledge bundle.
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd (override with REPO=...).
# WHAT IT DOES:
#   1. Chunks every file listed in knowledge/manifest.txt (ui/backend/ai/chunk.go).
#   2. Loads the previous index if there is one and re-embeds ONLY chunks whose hash changed.
#   3. Writes rag/index/knowledge-index.json atomically, and only if its bytes changed.
#      rag/ is git-ignored: the index is a build output and is never committed.
#   Embedder: RAG_EMBED_URL unset -> fake-sha256-384 (deterministic, offline, vectors have NO meaning).
#             RAG_EMBED_URL set   -> BAAI/bge-small-en-v1.5 through the TEI service (step 2.4), e.g.
#             RAG_EMBED_URL=http://127.0.0.1:18080 with a kubectl port-forward to svc/tei-embeddings.
#   Switching embedder changes the model ID in the index, so every chunk is embedded again once.
# USAGE:  bash tools/rag-index-build.sh          (asks first, logs, copies output to clipboard)
#         bash tools/rag-index-build.sh --yes    (no prompt, no log, no clipboard: for other scripts)
# The last line printed starts with RAG_INDEX_RESULT (counts, bytes, sha256, timings).
set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
BACKEND="$REPO/ui/backend"
OUT="${RAG_INDEX_OUT:-$REPO/rag/index/knowledge-index.json}"
LOGDIR="$REPO/logs/rag"; LOG="$LOGDIR/index-build.log"
say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }
YES=0; [ "${1:-}" = "--yes" ] && YES=1

echo "RunShore RAG - build the knowledge index. Run on: Mac."
EMB_URL="${RAG_EMBED_URL:-}"
if [ -n "$EMB_URL" ]; then EMB_DESC="BAAI/bge-small-en-v1.5 via TEI at $EMB_URL"; else EMB_DESC="fake-sha256-384 (offline; set RAG_EMBED_URL for the real model)"; fi
echo "Output: $OUT (git-ignored, not committed)."
echo "Embedder: $EMB_DESC"
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on PATH. Nothing done."; exit 1; }
[ -f "$BACKEND/ai/index.go" ] || { echo "ERROR: ui/backend/ai/index.go missing (RAG M2 step 2.3 not applied). Nothing done."; exit 1; }
case "$OUT" in
  "$REPO"/*) git -C "$REPO" check-ignore -q "${OUT#"$REPO"/}" || { echo "ERROR: $OUT is inside the repo but NOT git-ignored. Nothing done."; exit 1; } ;;
esac
if [ "$YES" = 0 ]; then
  printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
  read -r ans; [ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }
  mkdir -p "$LOGDIR"
  exec > >(tee "$LOG") 2>&1
fi
TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT

say "Build (chunk, re-embed changed chunks only, write if changed)"
run "cd '$BACKEND' && RAG_EMBED_URL='$EMB_URL' RAG_INDEX_OUT='$OUT' go test -count=1 -v -timeout 20m -run '^TestRAGIndexBuild\$' ./ai/ > '$TMP' 2>&1"
RC=$?
sed -e 's/^ *//' "$TMP" | grep -v -E '^(=== RUN|PASS$|ok )' | grep -v 'RAG_INDEX_RESULT'
RESULT="$(grep -o 'RAG_INDEX_RESULT.*' "$TMP" | tail -1)"
if [ "$RC" -ne 0 ] || [ -z "$RESULT" ]; then
  echo "FAILED (exit $RC). Full go test output:"; cat "$TMP"
  [ "$YES" = 0 ] && command -v pbcopy >/dev/null 2>&1 && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard - paste it into the chat.)"; }
  exit 1
fi
run "ls -l '$OUT'"
echo "$RESULT"
if [ "$YES" = 0 ]; then
  say "Done. Log: logs/rag/index-build.log"
  command -v pbcopy >/dev/null 2>&1 && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard - paste it into the chat.)"; }
fi
exit 0
