#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"

cd "$ROOT_DIR"

PMM_NAMESPACE="monitoring"

FAILURES=0

echo
echo "=================================================="
echo " PMM3 VALIDATION"
echo "=================================================="
echo

echo "[INFO] Validate monitoring namespace"

if kubectl get namespace "$PMM_NAMESPACE" >/dev/null 2>&1
then

    echo "[OK] Monitoring namespace exists"

else

    echo "[ERROR] Monitoring namespace missing"

    ((FAILURES++))

fi

echo
echo "[INFO] Validate PMM deployment"

if kubectl get deployment \
-n "$PMM_NAMESPACE" >/dev/null 2>&1
then

    echo "[OK] PMM deployment exists"

else

    echo "[ERROR] PMM deployment missing"

    ((FAILURES++))

fi

echo
echo "[INFO] Validate PMM pod health"
echo

BAD_PODS=$(kubectl get pods \
-n "$PMM_NAMESPACE" \
--no-headers | grep -Ev "Running|Completed" || true)

if [[ -z "$BAD_PODS" ]]
then

    echo "[OK] PMM pods healthy"

else

    echo "[ERROR] Unhealthy PMM pods"

    echo "$BAD_PODS"

    ((FAILURES++))

fi

echo
echo "[INFO] Validate PMM service"
echo

kubectl get svc -n "$PMM_NAMESPACE"

echo
echo "[INFO] PMM pod metrics"
echo

kubectl top pods -n "$PMM_NAMESPACE" || true

echo
echo "[INFO] PMM pod details"
echo

kubectl get pods -n "$PMM_NAMESPACE" -o wide

echo

if [[ "$FAILURES" -eq 0 ]]
then

    echo "[OK] PMM3 validation PASSED"

else

    echo "[ERROR] PMM3 validation FAILED"

    exit 1

fi

echo
