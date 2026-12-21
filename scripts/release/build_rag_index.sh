#!/usr/bin/env bash
# build_rag_index.sh - build and verify the Ask AI vector index for a release.
# WHERE TO RUN: the machine that packages the release (Mac), called by package_release.sh.
# USAGE: RAG_EMBED_URL=http://127.0.0.1:18080 bash scripts/release/build_rag_index.sh --root <staged release folder>
# WHAT IT DOES
#   1. Builds <root>/rag/index/knowledge-index.json from the files listed in <root>/knowledge/manifest.txt,
#      using the real embedding model (BAAI/bge-small-en-v1.5 through the TEI service at RAG_EMBED_URL).
#   2. Builds a second time: it must embed 0 chunks and leave the file byte-for-byte identical.
#   3. Verifies the index against the same corpus: right model and size, one entry per current chunk with the
#      same hash and text, and no chunk from a file the release does not contain.
#   Any failure removes the index and exits non-zero: no index is better than a wrong one (search falls back to keywords).
# RAG_ALLOW_FAKE=1 allows the offline test embedder (vectors have no meaning). Never use it for a release.
set -u -o pipefail
ROOT=""
while [ $# -gt 0 ]; do case "$1" in --root) ROOT="${2:-}"; shift 2;; *) echo "unknown argument: $1" >&2; exit 2;; esac; done
[ -n "$ROOT" ] && [ -f "$ROOT/knowledge/manifest.txt" ] && [ -f "$ROOT/ui/backend/ai/index.go" ] || { echo "ERROR: --root must be a release folder with knowledge/manifest.txt and ui/backend/ai" >&2; exit 2; }
ROOT="$(cd "$ROOT" && pwd)"
GO="${GO:-go}"; command -v "$GO" >/dev/null 2>&1 || { echo "ERROR: go not found" >&2; exit 2; }
OUT="$ROOT/rag/index/knowledge-index.json"
URL="${RAG_EMBED_URL:-}"
if [ -z "$URL" ] && [ "${RAG_ALLOW_FAKE:-0}" != "1" ]; then
  echo "ERROR: RAG_EMBED_URL is not set. A release index must use the real embedding model." >&2; exit 2
fi
MODEL="BAAI/bge-small-en-v1.5"; [ -z "$URL" ] && MODEL="fake-sha256-384"
fail() { echo "[FAIL] $*" >&2; rm -f "$OUT"; exit 1; }
build() { ( cd "$ROOT/ui/backend" && RAG_EMBED_URL="$URL" RAG_INDEX_OUT="$OUT" "$GO" test -count=1 -v -timeout 30m -run '^TestRAGIndexBuild$' ./ai/ 2>&1 ) | grep -o 'RAG_INDEX_RESULT.*' | tail -1; }
field() { printf '%s\n' "$1" | tr ' ' '\n' | sed -n "s/^$2=//p" | head -1; }
mkdir -p "$(dirname "$OUT")"; rm -f "$OUT"
echo "[..] building index with $MODEL"
R1="$(build)"; [ -n "$R1" ] || fail "the index build failed (run the Go test by hand for details)"
# TEI reports the model with its revision ("<model>@<sha>"). Accept exactly the model or the model plus a revision; nothing else.
BUILT_MODEL="$(field "$R1" model)"
case "$BUILT_MODEL" in "$MODEL"|"$MODEL"@*) ;; *) fail "index model is $BUILT_MODEL, expected $MODEL (optionally with @revision)";; esac
echo "[OK] built: model=$BUILT_MODEL chunks=$(field "$R1" chunks) embedded=$(field "$R1" embedded) bytes=$(field "$R1" bytes)"
S1="$(field "$R1" sha256)"
R2="$(build)"; [ -n "$R2" ] || fail "the second build failed"
[ "$(field "$R2" embedded)" = "0" ] || fail "second build embedded $(field "$R2" embedded) chunks; it must embed 0"
[ "$(field "$R2" written)" = "false" ] && [ "$(field "$R2" sha256)" = "$S1" ] || fail "second build changed the index file"
echo "[OK] rebuild is a no-op: embedded=0, file identical"
V="$( cd "$ROOT/ui/backend" && RAG_VERIFY_INDEX="$OUT" RAG_VERIFY_MODEL="$BUILT_MODEL" "$GO" test -count=1 -v -run '^TestRAGIndexVerifyFile$' ./ai/ 2>&1 )"
printf '%s\n' "$V" | grep -q 'RAG_INDEX_VERIFIED' || { printf '%s\n' "$V" | grep -E 'index_verify_test|FAIL' | head -20 >&2; fail "the index does not match the shipped corpus"; }
echo "[OK] verified against the shipped corpus: $(printf '%s\n' "$V" | grep -o 'RAG_INDEX_VERIFIED.*' | head -1)"
echo "RAG_RELEASE_INDEX model=$BUILT_MODEL sha256=$S1 path=rag/index/knowledge-index.json"
