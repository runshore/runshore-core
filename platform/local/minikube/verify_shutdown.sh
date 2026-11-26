#!/usr/bin/env bash
###############################################################################
# platform/local/minikube/verify_shutdown.sh
#
# Delegates to the retained local shutdown verifier.
# Confirms Docker platform containers and Minikube have stopped.
###############################################################################
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "${SCRIPT_DIR}/../docker/verify_shutdown.sh" "$@"
