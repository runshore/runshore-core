#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${REPO_ROOT:-$(cd "$SCRIPT_DIR/../../.." && pwd)}"
export REPO_ROOT
printf 'AI_CONTEXT_BEGIN\n'
printf '[PLATFORM]\n'; "$SCRIPT_DIR/platform.sh"
printf '[CAPABILITIES]\n'; "$SCRIPT_DIR/capabilities.sh"
printf '[DATABASES]\n'; "$SCRIPT_DIR/databases.sh"
printf '[RUNTIME]\n'; "$SCRIPT_DIR/runtime.sh"
printf '[ASSESSMENTS]\n'; "$SCRIPT_DIR/assessments.sh"
printf '[OBSERVABILITY]\n'; "$SCRIPT_DIR/observability.sh"
printf 'AI_CONTEXT_END\n'
