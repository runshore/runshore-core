#!/usr/bin/env bash
# RunShore RAG M2.5: read-only inspection of the measurement gate threshold.
set -Eeuo pipefail
REPO="${RUNSHORE_REPO:-$HOME/runshore-v2-containerd}"
SCRIPT="tools/rag-m2-06-tei-measure.sh"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
TS="$(date -u +%Y%m%dT%H%M%SZ)"
say() { printf '%s\n' "$*"; }
run() { printf '$'; printf ' %q' "$@"; printf '\n'; "$@"; }

say "RunShore RAG — inspect M2.5 memory gate threshold"
say "Run on: Mac. Repository: $REPO"
say "Read-only: no source, manifest, Kubernetes resource or service is changed."
say "(Type y and Enter. Do not paste other commands while this waits.)"
run read -r answer
[[ "$answer" == "y" ]] || { say "Cancelled."; exit 1; }
[[ -d "$REPO/.git" ]] || { say "ERROR: not a Git repository: $REPO"; exit 1; }
cd "$REPO"
[[ -f "$SCRIPT" ]] || { say "ERROR: missing $SCRIPT"; exit 1; }
mkdir -p tools logs/rag
TOOL_REL="tools/rag-m2-07-inspect-gate-threshold.sh"
if [[ -e "$TOOL_REL" ]] && ! cmp -s "$SELF" "$TOOL_REL"; then
  say "ERROR: $TOOL_REL exists with different content; preserving it."; exit 1
fi
if [[ ! -e "$TOOL_REL" ]]; then
  run cp -p "$SELF" "$TOOL_REL"
fi
LOG="logs/rag/rag-m2-07-inspect-gate-threshold-${TS}.log"
exec > >(tee "$LOG") 2>&1

say ""
say "========== REPOSITORY STATE =========="
run git branch --show-current
run git log -1 --format='%h %s'
run git status --short -- "$SCRIPT" platform/ai/embeddings/kubernetes/tei-embeddings.yaml "$TOOL_REL"

say ""
say "========== M2.5 THRESHOLD IMPLEMENTATION =========="
run grep -nE -C 5 '691|90%|90[[:space:]]*%|0\.9|GATE|THRESH|MEMORY|memory|LIMIT|limit' "$SCRIPT"

say ""
say "========== CURRENT MANIFEST MEMORY VALUES =========="
run grep -nE -C 3 'memory: (512Mi|576Mi|768Mi|1024Mi)|Step 2\.5 measures|M2\.5 measured' platform/ai/embeddings/kubernetes/tei-embeddings.yaml

say ""
say "========== CHECK FOR FIXED 691 MIB =========="
if grep -n '691' "$SCRIPT"; then
  say "[REVIEW] Literal 691 appears in the measurement script; inspect whether it is a fixed gate or documentation only."
else
  say "[INFO] No literal 691 in the measurement script; inspect the threshold calculation above."
fi
say "Report: $REPO/$LOG"
if command -v pbcopy >/dev/null 2>&1; then
  run pbcopy < "$LOG"
  say "[OK] Report copied to clipboard."
else
  say "[WARN] pbcopy unavailable; report remains at $LOG."
fi
