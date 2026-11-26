#!/usr/bin/env bash

set -Eeuo pipefail

PROFILE="${MINIKUBE_PROFILE:-minikube}"
DRIVER="${MINIKUBE_DRIVER:-docker}"
# dbplat-minikube-size: empty = sized from Docker Desktop after the Docker check below
CPUS="${MINIKUBE_CPUS:-}"
MEMORY="${MINIKUBE_MEMORY:-}"
DISK="${MINIKUBE_DISK:-40g}"

# >>> dbplat-minikube-clean-start >>>
# minikube decides between "create" and "restart" from what is on its Docker volume. A
# half-created cluster, or a "minikube" volume left behind by a deleted cluster, makes it
# take the restart path, which never creates the control plane (no /etc/kubernetes/*.conf,
# no static pods) -> K8S_APISERVER_MISSING after 6 minutes. Start clean in exactly those
# cases. A healthy or merely stopped cluster (your databases) is never touched.
if command -v minikube >/dev/null 2>&1 && command -v docker >/dev/null 2>&1; then
    _dbplat_state="$(docker inspect -f '{{.State.Status}}' "${PROFILE}" 2>/dev/null || true)"
    if [[ "${_dbplat_state}" == "running" ]]; then
        if ! docker exec "${PROFILE}" test -f /etc/kubernetes/admin.conf >/dev/null 2>&1; then
            echo "[INFO] Minikube node ${PROFILE} is running but Kubernetes was never set up in it -- recreating it."
            minikube delete -p "${PROFILE}" >/dev/null 2>&1 || true
            docker volume rm "${PROFILE}" >/dev/null 2>&1 || true
        fi
    elif [[ -z "${_dbplat_state}" ]] && docker volume inspect "${PROFILE}" >/dev/null 2>&1; then
        echo "[INFO] Leftover minikube volume '${PROFILE}' from a deleted cluster -- removing it so the new cluster starts clean."
        minikube delete -p "${PROFILE}" >/dev/null 2>&1 || true
        docker volume rm "${PROFILE}" >/dev/null 2>&1 || true
    fi
fi
# <<< dbplat-minikube-clean-start <<<

command -v docker >/dev/null
command -v kubectl >/dev/null
command -v minikube >/dev/null

ensure_docker() {
    if [[ "${SKIP_DOCKER_CHECK:-0}" == "1" ]]; then
        echo "Docker already checked by the caller."
        return 0
    fi

    if [[ "$DRIVER" != "docker" ]]; then
        echo "Docker is not required for Minikube driver: ${DRIVER}"
        return 0
    fi

    # Same health check + repair as the UI RESTART action: a TIMED "docker ps"
    # (docker info can exit 0 while the engine returns 500, and can hang), and a
    # full Docker Desktop restart (incl. stuck background services) if needed.
    local restart_script
    restart_script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/docker/restart.sh"
    if ! RESTART_START_MINIKUBE=0 bash "${restart_script}"; then
        echo "[ERROR] Docker engine is not healthy and could not be repaired." >&2
        exit 1
    fi
}

ensure_docker

# dbplat-minikube-size: a fixed 4 CPUs / 6.5 GB starved Kubernetes (load ~21, 90% memory):
# etcd and MySQL health checks timed out and pods were restarted. Use every CPU Docker
# Desktop has and its memory minus 3 GiB for Docker itself; never less than the old size.
if [[ -z "${CPUS}" ]]; then
    CPUS="$(docker info --format '{{.NCPU}}' 2>/dev/null || echo 4)"
    [[ "${CPUS}" =~ ^[0-9]+$ ]] && (( CPUS >= 4 )) || CPUS=4
fi
if [[ -z "${MEMORY}" ]]; then
    _dbplat_mem_bytes="$(docker info --format '{{.MemTotal}}' 2>/dev/null || echo 0)"
    [[ "${_dbplat_mem_bytes}" =~ ^[0-9]+$ ]] || _dbplat_mem_bytes=0
    MEMORY=$(( (_dbplat_mem_bytes / 1048576 - 3072) / 512 * 512 ))
    (( MEMORY >= 6644 )) || MEMORY=6644
    # >>> dbplat-minikube-cap >>>
    # Small Docker hosts (WSL 2 with memory=5GB in .wslconfig): the floor above asks for more
    # than Docker has and minikube refuses to start. If the size would leave Docker less than
    # 1 GiB, use Docker memory minus 1.5 GiB instead (WSL 5 GB -> 3072 MB). Big hosts: no change.
    _dbplat_docker_mb=$(( _dbplat_mem_bytes / 1048576 ))
    if (( _dbplat_docker_mb > 0 && MEMORY > _dbplat_docker_mb - 1024 )); then
        MEMORY=$(( (_dbplat_docker_mb - 1536) / 512 * 512 ))
        if (( MEMORY < 2048 )); then
            echo "[ERROR] Docker has only ${_dbplat_docker_mb} MB; minikube needs Docker memory of 3.5 GB or more." >&2
            exit 1
        fi
        echo "[INFO] Docker has ${_dbplat_docker_mb} MB -- minikube memory capped at ${MEMORY} MB."
    fi
    # <<< dbplat-minikube-cap <<<
fi
echo "[INFO] Minikube size: ${CPUS} CPUs, ${MEMORY} MB (from Docker Desktop; MINIKUBE_CPUS / MINIKUBE_MEMORY override)"

if minikube status -p "$PROFILE" >/dev/null 2>&1; then
    HOST="$(minikube status -p "$PROFILE" --format '{{.Host}}')"

    if [[ "$HOST" == "Running" ]]; then
        echo "Minikube already running."
    else
        echo "Minikube profile exists but is not running. Starting it..."
        minikube start \
            --profile="$PROFILE" \
            --driver="$DRIVER" \
            --cpus="$CPUS" \
            --memory="$MEMORY" \
            --disk-size="$DISK"
    fi
else
    echo "Creating Minikube profile: ${PROFILE}"
    minikube start \
        --profile="$PROFILE" \
        --driver="$DRIVER" \
        --cpus="$CPUS" \
        --memory="$MEMORY" \
        --disk-size="$DISK"
fi

echo "Reconciling required Minikube addons..."
minikube addons enable storage-provisioner -p "$PROFILE"
minikube addons enable default-storageclass -p "$PROFILE"
minikube addons enable metrics-server -p "$PROFILE"

echo "Waiting for Kubernetes node readiness..."
kubectl wait \
    --for=condition=Ready \
    node/"$PROFILE" \
    --timeout=300s

echo "Waiting for metrics-server deployment..."
kubectl wait \
    --namespace=kube-system \
    --for=condition=Available \
    deployment/metrics-server \
    --timeout=300s

echo "Waiting for Metrics API..."
for attempt in {1..60}; do
    if kubectl get --raw='/apis/metrics.k8s.io/v1beta1' >/dev/null 2>&1; then
        echo "Metrics API is available."
        break
    fi

    if [[ "$attempt" -eq 60 ]]; then
        echo "[ERROR] Metrics API did not become available within 120 seconds." >&2
        exit 1
    fi

    sleep 2
done

kubectl get nodes

# Resume databases paused by a graceful shutdown (no-op if none are paused).
KUBE_CONTEXT="${PROFILE}" bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/databases_lifecycle.sh" resume || true
