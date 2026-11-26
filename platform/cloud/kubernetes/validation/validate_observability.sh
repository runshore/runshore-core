#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"

cd "$ROOT_DIR"

FAILURES=0

echo
echo "=================================================="
echo " OBSERVABILITY VALIDATION"
echo "=================================================="
echo

echo "[INFO] Validate Kubernetes API"
echo

if kubectl get nodes >/dev/null 2>&1
then

    echo "[OK] Kubernetes API reachable"

else

    echo "[ERROR] Kubernetes API unreachable"

    ((FAILURES++))

fi

echo
echo "[INFO] Validate Metrics API"
echo

if kubectl top nodes >/dev/null 2>&1
then

    echo "[OK] Metrics API available"

else

    echo "[ERROR] Metrics API unavailable"

    ((FAILURES++))

fi

echo
echo "[INFO] Validate metrics-server deployment"
echo

if kubectl get deployment metrics-server \
-n kube-system >/dev/null 2>&1
then

    echo "[OK] metrics-server deployment exists"

else

    echo "[ERROR] metrics-server deployment missing"

    ((FAILURES++))

fi

echo
echo "[INFO] Validate metrics-server pod health"
echo

BAD_METRICS=$(kubectl get pods \
-n kube-system \
-l k8s-app=metrics-server \
--no-headers | grep -Ev "Running|Completed" || true)

if [[ -z "$BAD_METRICS" ]]
then

    echo "[OK] metrics-server pods healthy"

else

    echo "[ERROR] metrics-server unhealthy"

    echo "$BAD_METRICS"

    ((FAILURES++))

fi

echo
echo "[INFO] Validate node readiness"
echo

NOT_READY=$(kubectl get nodes \
--no-headers | grep -vc " Ready ")

if [[ "$NOT_READY" -eq 0 ]]
then

    echo "[OK] All nodes Ready"

else

    echo "[ERROR] Non-ready nodes detected"

    kubectl get nodes

    ((FAILURES++))

fi

echo
echo "[INFO] Check kube-system pod health"
echo

BAD_SYSTEM=$(kubectl get pods \
-n kube-system \
--no-headers | grep -Ev "Running|Completed" || true)

if [[ -z "$BAD_SYSTEM" ]]
then

    echo "[OK] kube-system healthy"

else

    echo "[ERROR] kube-system unhealthy"

    echo "$BAD_SYSTEM"

    ((FAILURES++))

fi

echo
echo "[INFO] Check pod restart counts"
echo

RESTARTS=$(kubectl get pods -A \
--no-headers | awk '$5 > 0')

if [[ -z "$RESTARTS" ]]
then

    echo "[OK] No restarting pods detected"

else

    echo "[WARN] Restarting pods detected"

                             o
echo "[INFO] Check pending pods"
echo

PENDING=$(kubectl get pods -A \
--field-selector=status.phase=Pending \
--no-headers || true)

if [[ -z "$PENDING" ]]
then

    echo "[OK] No pending pods"

else

    echo "[WARN] Pending pods detected"

    echo "$PENDING"

fi

echo
echo "[INFO] Node resource usage"
echo

kubectl top nodes

echo
echo "[INFO] Pod resource usage"
echo

kubectl top pods -A

echo
echo "[INFO] Node summary"
echo

kubectl get nodes -o wide

echo
echo "[INFO] kube-syecho "[INFO] kube-syecho "[INFt echo "[INFbe-systecho "[INFO] kube-syecho "[INFO] kube-syecho "[INFt   echo "[INFO] kube-syility validaecho "[INFO] kube-syecho "[INF[ERROR] Obserecho "[INFO] kube-syecho "[INFO] kube-s

fi

echo
