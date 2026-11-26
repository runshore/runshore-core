#!/usr/bin/env bash
###############################################################################
# platform/local/docker/verify_shutdown.sh
#
# Read-only check that local platform services are down (after SHUTDOWN):
#   - Docker engine: stopped, or running with no platform containers
#   - minikube: not running
# Exit 0 = everything down, 1 = something still running.
###############################################################################
set -uo pipefail

FOUND=0
with_timeout() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "${s}" "$@"; }
section() { echo; echo "===================================================================="; echo "$1"; echo "===================================================================="; }

echo
echo "LOCAL ENVIRONMENT CHECK"

section "DOCKER ENGINE"
if ! command -v docker >/dev/null 2>&1; then
    echo "OK Docker CLI not installed -- nothing running"
    DOCKER_UP=0
elif out="$(with_timeout 15 docker ps --format '{{.Names}}\t{{.Status}}' 2>&1)" && ! echo "${out}" | grep -qi 'Internal Server Error\|Cannot connect'; then
    DOCKER_UP=1
    echo "RUNNING Docker engine is up"
else
    DOCKER_UP=0
    echo "OK Docker engine is stopped (or not answering)"
fi

section "CONTAINERS"
if [[ "${DOCKER_UP}" == "1" ]]; then
    platform="$(echo "${out}" | grep -v '^minikube' | sed '/^$/d' || true)"
    if [[ -z "${platform}" ]]; then
        echo "OK No platform containers running"
    else
        FOUND=1
        echo "FOUND Still running:"
        echo "${platform}" | sed 's/^/  /'
    fi
else
    echo "OK None (engine stopped)"
fi

section "MINIKUBE"
if ! command -v minikube >/dev/null 2>&1; then
    echo "OK minikube not installed"
else
    host="$(with_timeout 30 minikube status --format '{{.Host}}' 2>/dev/null || true)"
    case "${host}" in
        Running) FOUND=1; echo "FOUND minikube is Running" ;;
        "")      echo "OK minikube not running (no profile or engine stopped)" ;;
        *)       echo "OK minikube is ${host}" ;;
    esac
fi

section "SUMMARY"
if [[ "${FOUND}" == "0" ]]; then
    echo "ALL SERVICES DOWN"
    exit 0
fi
echo "SERVICES STILL RUNNING"
exit 1
