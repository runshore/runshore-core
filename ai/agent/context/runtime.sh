#!/usr/bin/env bash
set -euo pipefail
REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
for d in postgres mysql mongodb sybase; do
  f="$REPO_ROOT/db-platform/$d/runtime/state.env"
  if [[ -f "$f" ]]; then
    printf 'runtime.%s.state_file=true\n' "$d"
    while IFS='=' read -r key value; do
      case "$key" in
        DEPLOYED|DEPLOYMENT_TARGET|CLOUD_PROVIDER|*_NAMESPACE|*_CLUSTER_NAME|*_CONTAINER|*_HOST|*_PORT)
          printf 'runtime.%s.%s=%s\n' "$d" "$key" "$value" ;;
      esac
    done < "$f"
  else
    printf 'runtime.%s.state_file=false\n' "$d"
  fi
done
