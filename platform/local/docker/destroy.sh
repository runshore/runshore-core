#!/usr/bin/env bash
#
# Destroy the local Docker environment.
#
# Docker Desktop is host-managed rather than a repository-created
# environment artifact. There is therefore no safe repository-level
# DESTROY operation for Docker.
#
# Deliberately does NOT:
#   - remove containers
#   - remove images
#   - remove volumes
#   - run docker system prune
#   - uninstall Docker Desktop
#
# Those operations either belong to workload lifecycle or host
# administration and must not be hidden behind Environment Control.
#
set -Eeuo pipefail

echo
echo "=================================================="
echo " DESTROY DOCKER ENVIRONMENT"
echo "=================================================="
echo

echo "[ERROR] Docker environment destruction is not supported."
echo
echo "Docker Desktop is host-managed and is not created by this"
echo "repository's Environment Control layer."
echo
echo "No containers, images, volumes, or other Docker resources were"
echo "deleted."
echo
echo "Use the workload-specific lifecycle operations to destroy"
echo "database or observability resources."

exit 1
