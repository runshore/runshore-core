#!/usr/bin/env bash
###############################################################################
# platform/local/minikube/verify.sh
#
# Live health verification for the local Minikube environment.
# Checks Minikube status, Kubernetes nodes, pods and storage classes.
#
# Shutdown verification is retained separately in verify_shutdown.sh.
###############################################################################
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "${SCRIPT_DIR}/validate.sh" "$@"
