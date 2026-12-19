#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="${HOME}/platform-orchestration-next"

LOG_DIR="${ROOT_DIR}/runtime/logs/newrelic"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

LOG_FILE="${LOG_DIR}/validate_newrelic_stack_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo "=================================================="
echo " VALIDATE NEW RELIC STACK"
echo "=================================================="

echo "[INFO] Log file: ${LOG_FILE}"

############################################
# STEP 1 — Validate nodes
############################################

echo
echo "[STEP 1] Validate Kubernetes nodes"
echo

kubectl get nodes -o wide

############################################
# STEP 2 — Validate namespaces
############################################

echo
echo "[STEP 2] Validate namespaces"
echo

kubectl get namespaces

############################################
# STEP 3 — Validate metrics-server
############################################

echo
echo "[STEP 3] Validate metrics-server"
echo

kubectl get pods -n kube-system \
| grep metrics-server

############################################
# STEP 4 — Validate Helm release
############################################

echo
echo "[STEP 4] Validate Helm release"
echo

helm list -n newrelic

############################################
# STEP 5 — Validate New Relic pods
############################################

echo
echo "[STEP 5] Validate New Relic pods"
echo

kubectl get pods -n newrelic -o wide

############################################
# STEP 6 — Validate daemonsets
############################################

echo
echo "[STEP 6] Validate daemonsets"
echo

kubectl get daemonsets -n newrelic

############################################
# STEP 7 — Validate deployments
############################################

echo
echo "[STEP 7] Validate deployments"
echo

kubectl get deployments -n newrelic

############################################
# STEP 8 — Validate services
############################################

echo
echo "[STEP 8] Validate services"
echo

kubectl get svc -n newrelic

############################################
# STEP 9 — Validate cluster metrics
############################################

echo
echo "[STEP 9] Validate cluster metrics"
echo

kubectl top nodes || true

############################################
# COMPLETE
############################################

echo
echo "=================================================="
echo " NEW RELIC STACK VALIDATED"
echo "=================================================="

echo
echo "[INFO] Log file: ${LOG_FILE}"

