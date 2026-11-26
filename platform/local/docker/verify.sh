#!/usr/bin/env bash
###############################################################################
# platform/local/docker/verify.sh
#
# Live health verification for the local Docker environment.
# Checks Docker daemon availability and reports server information.
#
# Shutdown verification is retained separately in verify_shutdown.sh.
###############################################################################
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "${SCRIPT_DIR}/validate.sh" "$@"
