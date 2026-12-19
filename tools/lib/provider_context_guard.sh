#!/usr/bin/env bash

set -Eeuo pipefail

# Provider / Kubernetes safety guard.
#
# This guard deliberately FAILS CLOSED.
# It never changes the active kubectl context.
#
# Required environment:
#   CLOUD_PROVIDER
#   PLATFORM_TYPE
#
# Optional provider-specific expectations:
#   AWS_EXPECTED_CLUSTER
#   AWS_EXPECTED_REGION
#   AWS_EXPECTED_ACCOUNT
#   AZURE_EXPECTED_CLUSTER
#   AZURE_EXPECTED_SUBSCRIPTION
#   GCP_EXPECTED_CLUSTER
#   GCP_EXPECTED_REGION
#   GCP_EXPECTED_PROJECT

provider_context_guard() {
    local provider="${CLOUD_PROVIDER:-}"
    local platform="${PLATFORM_TYPE:-}"
    local context=""

    command -v kubectl >/dev/null 2>&1 || {
        echo "[ERROR] kubectl is unavailable"
        return 1
    }

    context="$(kubectl config current-context 2>/dev/null || true)"

    if [[ -z "${context}" ]]; then
        echo "[ERROR] No active kubectl context"
        return 1
    fi

    echo
    echo "[SECURITY] Provider Kubernetes Context Guard"
    echo "[INFO] Provider : ${provider:-<unset>}"
    echo "[INFO] Platform : ${platform:-<unset>}"
    echo "[INFO] Context  : ${context}"

    case "${provider}:${platform}" in

        aws:eks)
            if [[ "${context}" != arn:aws:eks:* ]]; then
                echo "[ERROR] AWS/EKS deployment blocked"
                echo "[ERROR] Active context is not an AWS EKS context"
                return 1
            fi

            if [[ -n "${AWS_EXPECTED_CLUSTER:-}" &&
                  "${context}" != *":cluster/${AWS_EXPECTED_CLUSTER}" ]]; then
                echo "[ERROR] AWS/EKS deployment blocked"
                echo "[ERROR] Expected cluster: ${AWS_EXPECTED_CLUSTER}"
                echo "[ERROR] Active context:    ${context}"
                return 1
            fi

            echo "[OK] AWS/EKS context validated"
            ;;

        azure:aks)
            if [[ "${context}" != "${AZURE_EXPECTED_CONTEXT:-database-assessment-platform-aks}" ]]; then
                echo "[ERROR] Azure/AKS deployment blocked"
                echo "[ERROR] Expected context: ${AZURE_EXPECTED_CONTEXT:-database-assessment-platform-aks}"
                echo "[ERROR] Active context:   ${context}"
                return 1
            fi

            echo "[OK] Azure/AKS context validated"
            ;;

        gcp:gke)
            if [[ "${context}" != gke_* ]]; then
                echo "[ERROR] GCP/GKE deployment blocked"
                echo "[ERROR] Active context is not a GKE context"
                return 1
            fi

            if [[ -n "${GCP_EXPECTED_CLUSTER:-}" &&
                  "${context}" != *"_${GCP_EXPECTED_CLUSTER}" ]]; then
                echo "[ERROR] GCP/GKE deployment blocked"
                echo "[ERROR] Expected cluster: ${GCP_EXPECTED_CLUSTER}"
                echo "[ERROR] Active context:    ${context}"
                return 1
            fi

            echo "[OK] GCP/GKE context validated"
            ;;

        *)
            echo "[ERROR] Unsupported provider/platform combination"
            echo "[ERROR] CLOUD_PROVIDER=${provider:-<unset>}"
            echo "[ERROR] PLATFORM_TYPE=${platform:-<unset>}"
            return 1
            ;;
    esac
}
