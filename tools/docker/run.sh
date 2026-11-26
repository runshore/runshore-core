#!/usr/bin/env bash
set -euo pipefail

echo
echo "=================================================="
echo " START DATABASE ASSESSMENT PLATFORM"
echo "=================================================="
echo

docker run -it --rm \
  --name database-assessment-platform \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v "${HOME}/.kube:/root/.kube" \
  -v "${HOME}/.ssh:/root/.ssh:ro" \
  -v "$(pwd):/workspace" \
  database-assessment-platform:latest

