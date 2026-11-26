#!/usr/bin/env bash
#
# Correct Version 1 platform structure.
#
# Safe to run multiple times.
#

set -Eeuo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

echo "Repository : $ROOT"

###############################################################################
# Remove obsolete directories
###############################################################################

rm -rf \
    "$ROOT/platform/local/kuberbetes" \
    "$ROOT/platform/local/kubernetes/bootstrap" \
    "$ROOT/platform/local/kubernetes/deploy" \
    "$ROOT/platform/local/kubernetes/validate" \
    "$ROOT/platform/local/kubernetes/destroy"

###############################################################################
# Remove duplicate wrapper scripts
###############################################################################

rm -f \
    "$ROOT/platform/local/kubernetes/deploy.sh" \
    "$ROOT/platform/local/kubernetes/validate.sh" \
    "$ROOT/platform/local/kubernetes/destroy.sh"

###############################################################################
# Ensure required directories exist
###############################################################################

mkdir -p \
    "$ROOT/platform/cloud" \
    "$ROOT/platform/kubernetes" \
    "$ROOT/platform/local/docker" \
    "$ROOT/platform/local/minikube/runtime" \
    "$ROOT/platform/local/minikube/manifests" \
    "$ROOT/platform/local/minikube/logs"

###############################################################################
# Kubernetes abstraction
###############################################################################

cat > "$ROOT/platform/kubernetes/deploy.sh" <<'DEPLOY'
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

exec "$ROOT/minikube/deploy.sh" "$@"
DEPLOY

cat > "$ROOT/platform/kubernetes/validate.sh" <<'VALIDATE'
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

exec "$ROOT/minikube/validate.sh" "$@"
VALIDATE

cat > "$ROOT/platform/kubernetes/destroy.sh" <<'DESTROY'
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

exec "$ROOT/minikube/destroy.sh" "$@"
DESTROY

###############################################################################
# Permissions
###############################################################################

chmod +x \
    "$ROOT/platform/kubernetes/"*.sh \
    "$ROOT/platform/local/minikube/"*.sh \
    "$ROOT/platform/cloud/"*.sh

###############################################################################
# Result
###############################################################################

echo
echo "Corrected platform structure:"
echo

tree "$ROOT/platform"

echo
echo "Platform structure corrected successfully."

