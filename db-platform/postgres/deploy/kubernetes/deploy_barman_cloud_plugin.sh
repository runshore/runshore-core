#!/usr/bin/env bash
# deploy_barman_cloud_plugin.sh -- cert-manager + the CloudNativePG Barman Cloud Plugin (runshore-barman-plugin-v1)
#
# Why: CloudNativePG 1.32.0 removes the built-in barmanObjectStore backups. Their replacement is the
# Barman Cloud Plugin, which needs cert-manager for TLS between the plugin and the operator.
# Called by deploy_cnpg_operator.sh after the operator is ready, so every PostgreSQL deploy (local
# Kubernetes and AWS, Azure, GCP) gets the same components. Safe to run on its own and to re-run.
# Installing it changes no existing PostgreSQL cluster: clusters keep their backup settings until
# they are moved to the plugin.
# Versions are pinned. Override for a test: CERT_MANAGER_CHART_VERSION=... BARMAN_PLUGIN_CHART_VERSION=...
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../platform/lib/helm_compat.sh"
set -Eeuo pipefail

CERT_MANAGER_CHART_VERSION="${CERT_MANAGER_CHART_VERSION:-v1.20.2}"
BARMAN_PLUGIN_CHART_VERSION="${BARMAN_PLUGIN_CHART_VERSION:-0.9.0}"   # plugin v0.16.0
CNPG_NAMESPACE="cnpg-system"

echo
echo "========================================"
echo " Deploy cert-manager and Barman Cloud Plugin"
echo "========================================"
echo "[INFO] cert-manager chart ${CERT_MANAGER_CHART_VERSION} · plugin-barman-cloud chart ${BARMAN_PLUGIN_CHART_VERSION}"

command -v kubectl >/dev/null
command -v helm >/dev/null
kubectl get --raw='/readyz' >/dev/null
kubectl get namespace "${CNPG_NAMESPACE}" >/dev/null 2>&1 || { echo "[FAIL] ${CNPG_NAMESPACE} not found: deploy the CloudNativePG operator first"; exit 1; }

helm repo add jetstack https://charts.jetstack.io >/dev/null 2>&1 || true
helm repo add cnpg https://cloudnative-pg.github.io/charts >/dev/null 2>&1 || true
helm repo update jetstack cnpg >/dev/null

echo "[STEP 1] cert-manager"
helm upgrade --install cert-manager jetstack/cert-manager \
    --version "${CERT_MANAGER_CHART_VERSION}" \
    --namespace cert-manager --create-namespace \
    --set crds.enabled=true \
    --wait --timeout 10m
kubectl -n cert-manager wait --for=condition=Available deployment --all --timeout=300s

echo "[STEP 2] Barman Cloud Plugin (namespace ${CNPG_NAMESPACE}, next to the operator)"
helm upgrade --install barman-cloud cnpg/plugin-barman-cloud \
    --version "${BARMAN_PLUGIN_CHART_VERSION}" \
    --namespace "${CNPG_NAMESPACE}" \
    --wait --timeout 10m
kubectl -n "${CNPG_NAMESPACE}" wait --for=condition=Available deployment --all --timeout=300s

echo "[STEP 3] Check"
kubectl get crd objectstores.barmancloud.cnpg.io >/dev/null
kubectl get pods -n cert-manager
kubectl get pods -n "${CNPG_NAMESPACE}"
echo
echo "[PASS] cert-manager and Barman Cloud Plugin are Ready."
