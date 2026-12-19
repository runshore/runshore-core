#!/usr/bin/env bash

set -euo pipefail

NAMESPACE="postgres"
RESTORE_CLUSTER="platform-postgres-restore"

echo
echo "======================================"
echo "Restore Validation"
echo "======================================"
echo

kubectl get cluster \
  ${RESTORE_CLUSTER} \
  -n ${NAMESPACE}

echo
echo "Pods"
echo

kubectl get pods \
  -n ${NAMESPACE} \
  | grep ${RESTORE_CLUSTER}

echo
echo "Cluster Description"
echo

kubectl describe cluster \
  ${RESTORE_CLUSTER} \
  -n ${NAMESPACE}
