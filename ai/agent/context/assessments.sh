#!/usr/bin/env bash
set -euo pipefail
REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
for d in postgres mysql mongodb sybase; do
  dir="$REPO_ROOT/db-platform/$d/runtime/evidence"
  if [[ -d "$dir" ]]; then
    count=$(find "$dir" -type f | wc -l | tr -d ' ')
    latest=$(find "$dir" -type f -print | sort | tail -1 || true)
    printf 'assessment.%s.evidence_available=%s\n' "$d" "$([[ "$count" -gt 0 ]] && echo true || echo false)"
    printf 'assessment.%s.evidence_file_count=%s\n' "$d" "$count"
    [[ -n "$latest" ]] && printf 'assessment.%s.latest_evidence=%s\n' "$d" "$latest"
  else
    printf 'assessment.%s.evidence_available=false\n' "$d"
    printf 'assessment.%s.evidence_file_count=0\n' "$d"
  fi
done
