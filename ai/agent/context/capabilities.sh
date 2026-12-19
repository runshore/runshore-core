#!/usr/bin/env bash
set -euo pipefail
REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
CATALOGUE="$REPO_ROOT/ai/md/capability-catalogue.md"
[[ -f "$CATALOGUE" ]] || { echo 'capabilities.status=unavailable'; echo 'capabilities.reason=catalogue_not_found'; exit 0; }
printf 'capabilities.status=available\n'
printf 'capabilities.source=%s\n' "$CATALOGUE"
printf 'capabilities.catalogue_sha256=%s\n' "$(shasum -a 256 "$CATALOGUE" | awk '{print $1}')"
