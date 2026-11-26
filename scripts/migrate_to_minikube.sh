#!/usr/bin/env bash
#
# migrate_to_minikube.sh
#
# Creates the Version 2 Minikube implementation alongside the Kubernetes
# abstraction and removes the K3d implementation.
#
# Safe to run multiple times.
#

set -Eeuo pipefail
export DBPLAT_VALIDATE_STRICT=1   # dbplat: always run the full validate

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

echo "Repository: $ROOT"

mkdir -p \
    "$ROOT/platform/cloud" \
    "$ROOT/platform/kubernetes" \
    "$ROOT/platform/local/minikube/runtime" \
    "$ROOT/platform/local/minikube/manifests" \
    "$ROOT/platform/local/minikube/logs"

cat > "$ROOT/platform/kubernetes/deploy.sh" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec "$ROOT/minikube/deploy.sh" "$@"
EOF

cat > "$ROOT/platform/kubernetes/validate.sh" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec "$ROOT/minikube/validate.sh" "$@"
EOF

cat > "$ROOT/platform/kubernetes/destroy.sh" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec "$ROOT/minikube/destroy.sh" "$@"
EOF

chmod +x \
    "$ROOT/platform/kubernetes/deploy.sh" \
    "$ROOT/platform/kubernetes/validate.sh" \
    "$ROOT/platform/kubernetes/destroy.sh"

cat > "$ROOT/platform/local/minikube/deploy.sh" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

PROFILE="${MINIKUBE_PROFILE:-platform}"

minikube start \
    --profile "$PROFILE" \
    --driver=docker

kubectl cluster-info
EOF

cat > "$ROOT/platform/local/minikube/validate.sh" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

kubectl get nodes
kubectl get pods -A
kubectl get storageclass
EOF

cat > "$ROOT/platform/local/minikube/destroy.sh" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

PROFILE="${MINIKUBE_PROFILE:-platform}"

minikube delete --profile "$PROFILE"
EOF

chmod +x \
    "$ROOT/platform/local/minikube/deploy.sh" \
    "$ROOT/platform/local/minikube/validate.sh" \
    "$ROOT/platform/local/minikube/destroy.sh"

rm -rf "$ROOT/platform/k3d"

echo
echo "Platform structure"

find "$ROOT/platform" -maxdepth 2 | sort

echo
echo "Migration complete."
