#!/usr/bin/env bash
set -euo pipefail
REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
printf 'databases.source=repository\n'
for d in postgres mysql mongodb sybase; do
  if [[ -d "$REPO_ROOT/db-platform/$d" ]]; then
    printf 'database.%s.present=true\n' "$d"
  else
    printf 'database.%s.present=false\n' "$d"
  fi
done
