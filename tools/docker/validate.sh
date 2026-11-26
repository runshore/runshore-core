#!/usr/bin/env bash
set -euo pipefail

echo
echo "=================================================="
echo " VALIDATE PLATFORM CONTAINER"
echo "=================================================="
echo

docker run --rm \
  database-assessment-platform:latest \
  bash -c '
echo "Docker:"
docker --version
echo

echo "Kubectl:"
kubectl version --client
echo

echo "Helm:"
helm version
echo

echo "Ansible:"
ansible --version | head -1
echo

echo "PostgreSQL:"
psql --version
echo

echo "MySQL:"
mysql --version
echo

echo "Git:"
git --version
echo

echo "jq:"
jq --version
'

echo
echo "=================================================="
echo " VALIDATION COMPLETE"
echo "=================================================="
echo
