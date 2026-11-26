#!/usr/bin/env bash
# cluster_deployed_guard.sh -- used by platform/cloud/<cloud>/orchestrator/validate.sh
#
# skip_validate_if_not_deployed <aws|azure|gcp>
#   If the cloud CLI answers and lists NO cluster: prints
#   "<CLOUD> not deployed -- nothing to validate" and exits 0.
#   If the CLI is missing: says so and returns, so the real validation runs.
#   If listing is refused (no permission / no connection): stops with an
#   error (never hides a deployed cluster, never validates against nothing).

skip_validate_if_not_deployed() {
    [[ "${DBPLAT_VALIDATE_STRICT:-0}" == "1" ]] && return 0   # called by a deploy script: always validate for real
    local cloud label kind where names out p
    cloud="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"
    names=""
    case "${cloud}" in
        gcp)
            label="GCP"; kind="GKE cluster"
            command -v gcloud >/dev/null 2>&1 || { echo "[INFO] gcloud not found -- running full validation"; return 0; }
            where=""
            # the project your gcloud login deploys into, plus GCP_PROJECT_ID if set
            for p in "$(gcloud config get-value project 2>/dev/null)" "${GCP_PROJECT_ID:-}"; do
                [[ -n "${p}" && "${p}" != "(unset)" ]] || continue
                case " ${where} " in *" ${p} "*) continue ;; esac
                out="$(CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud container clusters list --project "${p}" --format='value(name)' 2>/dev/null)" \
                    || { echo "[ERROR] could not list GKE clusters in ${p} (not allowed, or no connection) -- fix the login check above, then VALIDATE"; exit 1; }
                names="${names} ${out}"; where="${where} ${p}"
            done
            [[ -n "${where}" ]] || { echo "[INFO] no GCP project set -- running full validation"; return 0; }
            where="project${where}"
            ;;
        azure)
            label="AZURE"; kind="AKS cluster"
            command -v az >/dev/null 2>&1 || { echo "[INFO] az not found -- running full validation"; return 0; }
            out="$(az aks list --query '[].name' -o tsv 2>/dev/null)" \
                || { echo "[ERROR] could not list AKS clusters (not allowed, or no connection) -- fix the login check above, then VALIDATE"; exit 1; }
            names="${out}"
            where="subscription $(az account show --query name -o tsv 2>/dev/null || true)"
            ;;
        aws)
            label="AWS"; kind="EKS cluster"
            command -v aws >/dev/null 2>&1 || { echo "[INFO] aws not found -- running full validation"; return 0; }
            p="${AWS_REGION:-${AWS_DEFAULT_REGION:-$(aws configure get region 2>/dev/null || true)}}"
            [[ -n "${p}" ]] || { echo "[INFO] no AWS region set -- running full validation"; return 0; }
            out="$(aws eks list-clusters --region "${p}" --query 'clusters[]' --output text 2>/dev/null)" \
                || { echo "[ERROR] could not list EKS clusters (not allowed, or no connection) -- fix the login check above, then VALIDATE"; exit 1; }
            [[ "${out}" == "None" ]] && out=""
            names="${out}"
            where="region ${p}"
            ;;
        minikube|kubernetes)
            label="KUBERNETES"; kind="minikube cluster"
            p="${MINIKUBE_PROFILE:-minikube}"
            where="profile ${p}"
            if ! command -v minikube >/dev/null 2>&1; then
                names=""; where="this computer (minikube not installed)"
            else
                local mrc=0; out="$(minikube status -p "${p}" 2>&1)" || mrc=$?
                if [[ ${mrc} -eq 0 ]]; then
                    echo "[INFO] minikube profile ${p} is running -- validating"; return 0
                elif grep -qiE 'not found|does not exist' <<<"${out}"; then
                    names=""
                elif grep -qiE 'Stopped|Nonexistent' <<<"${out}"; then
                    echo "=================================================="
                    echo " KUBERNETES not running -- nothing to validate"
                    echo "=================================================="
                    echo " Minikube profile ${p} exists but is stopped."
                    echo " Deploy (or start) KUBERNETES first, then press VALIDATE."
                    exit 0
                else
                    echo "[INFO] could not read minikube status -- running full validation"; return 0
                fi
            fi
            ;;
        docker)
            label="DOCKER"; kind="container"
            if ! command -v docker >/dev/null 2>&1; then
                names=""; where="this computer (docker not installed)"
            elif ! docker info >/dev/null 2>&1; then
                echo "=================================================="
                echo " DOCKER not running -- nothing to validate"
                echo "=================================================="
                echo " Docker Desktop is not running."
                echo " Start Docker and deploy DOCKER first, then press VALIDATE."
                exit 0
            else
                out="$(docker ps -aq 2>/dev/null)" || { echo "[INFO] could not list containers -- running full validation"; return 0; }
                names="${out}"; where="Docker on this computer"
            fi
            ;;
        *)
            return 0 ;;
    esac
    if [[ -z "${names//[[:space:]]/}" ]]; then
        echo "=================================================="
        echo " ${label} not deployed -- nothing to validate"
        echo "=================================================="
        echo " No ${kind} found in ${where}."
        echo " Deploy ${label} first, then press VALIDATE."
        exit 0
    fi
    echo "[INFO] ${kind} found:" ${names} "-- validating"
    return 0
}
