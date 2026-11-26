#!/usr/bin/env bash
#
# Creates the Minikube platform implementation and Kubernetes wrappers.
#
# Safe to execute multiple times.
#

set -Eeuo pipefail
export DBPLAT_VALIDATE_STRICT=1   # dbplat: always run the full validate

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

echo "Repository : $ROOT"

###############################################################################
# Directories
###############################################################################

mkdir -p \
    "$ROOT/platform/cloud" \
    "$ROOT/platform/kubernetes" \
    "$ROOT/platform/local/minikube/runtime" \
    "$ROOT/platform/local/minikube/manifests" \
    "$ROOT/platform/local/minikube/logs"

###############################################################################
# Minikube Deploy
###############################################################################

cat > "$ROOT/platform/local/minikube/deploy.sh" <<'MINIKUBE_DEPLOY'
#!/usr/bin/env bash

set -Eeuo pipefail

PROFILE="${MINIKUBE_PROFILE:-platform}"
DRIVER="${MINIKUBE_DRIVER:-docker}"
CPUS="${MINIKUBE_CPUS:-4}"
MEMORY="${MINIKUBE_MEMORY:-8192}"
DISK="${MINIKUBE_DISK:-40g}"

command -v docker >/dev/null
command -v kubectl >/dev/null
command -v minikube >/dev/null

docker info >/dev/null

if minikube status -p "$PROFILE" >/dev/null 2>&1; then
    HOST="$(minikube status -p "$PROFILE" --format '{{.Host}}')"

    if [[ "$HOST" == "Running" ]]; then
        echo "Minikube already running."
        exit 0
    fi
fi

minikube start \
    --profile="$PROFILE" \
    --driver="$DRIVER" \
    --cpus="$CPUS" \
    --memory="$MEMORY" \
    --disk-size="$DISK"

minikube addons enable storage-provisioner -p "$PROFILE"
minikube addons enable default-storageclass -p "$PROFILE"

kubectl wait \
    --for=condition=Ready \
    node/minikube \
    --timeout=300s

kubectl get nodes
MINIKUBE_DEPLOY

###############################################################################
# Minikube Validate
###############################################################################

cat > "$ROOT/platform/local/minikube/validate.sh" <<'MINIKUBE_VALIDATE'
#!/usr/bin/env bash

set -Eeuo pipefail

PROFILE="${MINIKUBE_PROFILE:-platform}"

minikube status -p "$PROFILE"

kubectl get nodes
kubectl get pods -A
kubectl get storageclass

echo
echo "Validation PASSED"
MINIKUBE_VALIDATE

###############################################################################
# Minikube Destroy
###############################################################################

cat > "$ROOT/platform/local/minikube/destroy.sh" <<'MINIKUBE_DESTROY'
#!/usr/bin/env bash

set -Eeuo pipefail

PROFILE="${MINIKUBE_PROFILE:-platform}"

minikube delete --profile="$PROFILE"

echo "Minikube removed."
MINIKUBE_DESTROY

###############################################################################
# Kubernetes Wrappers
###############################################################################

cat > "$ROOT/platform/kubernetes/deploy.sh" <<'K8S_DEPLOY'
#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

exec "$ROOT/minikube/deploy.sh" "$@"
K8S_DEPLOY

cat > "$ROOT/platform/kubernetes/validate.sh" <<'K8S_VALIDATE'
#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

exec "$ROOT/minikube/validate.sh" "$@"
K8S_VALIDATE

cat > "$ROOT/platform/kubernetes/destroy.sh" <<'K8S_DESTROY'
#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

exec "$ROOT/minikube/destroy.sh" "$@"
K8S_DESTROY

###############################################################################
# Cloud Placeholders
###############################################################################

cat > "$ROOT/platform/cloud/deploy.sh" <<'CLOUD_DEPLOY'
#!/usr/bin/env bash
set -Eeuo pipefail
echo "Cloud deployment not implemented."
exit 1
CLOUD_DEPLOY

cat > "$ROOT/platform/cloud/validate.sh" <<'CLOUD_VALIDATE'
#!/usr/bin/env bash
set -Eeuo pipefail
echo "Cloud validation not implemented."
exit 1
CLOUD_VALIDATE

cat > "$ROOT/platform/cloud/destroy.sh" <<'CLOUD_DESTROY'
#!/usr/bin/env bash
set -Eeuo pipefail
echo "Cloud destroy not implemented."
exit 1
CLOUD_DESTROY

###############################################################################
# Permissions
###############################################################################

chmod +x \
    "$ROOT/platform/local/minikube/"*.sh \
    "$ROOT/platform/kubernetes/"*.sh \
    "$ROOT/platform/cloud/"*.sh

echo
echo "Platform created successfully."

find "$ROOT/platform" -maxdepth 2 | sort
