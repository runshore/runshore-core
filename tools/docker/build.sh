#!/usr/bin/env bash
set -euo pipefail

echo
echo "=================================================="
echo " BUILD DATABASE ASSESSMENT PLATFORM"
echo "=================================================="
echo

docker build \
  -t database-assessment-platform:latest \
  tools/docker

echo
echo "=================================================="
echo " BUILD COMPLETE"
echo "=================================================="
echo
