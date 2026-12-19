#!/usr/bin/env bash
set -euo pipefail
REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
printf 'platform.name=Database Assessment Platform\n'
printf 'platform.repo_root=%s\n' "$REPO_ROOT"
printf 'platform.capability_catalogue=%s\n' "$REPO_ROOT/ai/md/capability-catalogue.md"
