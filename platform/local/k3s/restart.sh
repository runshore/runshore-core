#!/usr/bin/env bash
# platform/local/k3s/restart.sh -- KUBERNETES RESTART on Linux: start k3s if it is
# stopped, wait until ready, resume paused databases. Same as DEPLOY (idempotent).
set -Eeuo pipefail
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/deploy.sh" "$@"
