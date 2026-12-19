#!/usr/bin/env bash
# platform/local/k3s/verify.sh -- live health verification (same as validate.sh).
set -Eeuo pipefail
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/validate.sh" "$@"
