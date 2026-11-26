#!/usr/bin/env bash
#
# Creates the Local Kubernetes platform abstraction.
#
# Safe to execute multiple times.
#

set -Eeuo pipefail
export DBPLAT_VALIDATE_STRICT=1   # dbplat: always run the full validate

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

echo "Repository : $ROOT"

mkdir -p \
    "$ROOT/platform/local/kubernetes/bootstrap" \
    "$ROOT/platform/local/kubernetes/deploy" \
    "$ROOT/platform/local/kubernetes/validate" \
    "$ROOT/platform/local/kubernetes/destroy" \
    "$ROOT/platform/local/kubernetes/runtime" \
    "$ROOT/platform/local/kubernetes/manifests" \
    "$ROOT/platform/local/kubernetes/logs"

###############################################################################
# Bootstrap
###############################################################################

cat > "$ROOT/platform/local/kubernetes/bootstrap/bootstrap.sh" <<'BOOTSTRAP'
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"

exec "$ROOT/platform/local/minikube/deploy.sh"
BOOTSTRAP

###############################################################################
# Deploy
###############################################################################

cat > "$ROOT/platform/local/kubernetes/deploy/deploy.sh" <<'DEPLOY'
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"

exec "$ROOT/platform/local/minikube/deploy.sh" "$@"
DEPLOY

###############################################################################
# Validate
###############################################################################

cat > "$ROOT/platform/local/kubernetes/validate/validate.sh" <<'VALIDATE'
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"

exec "$ROOT/platform/local/minikube/validate.sh" "$@"
VALIDATE

###############################################################################
# Destroy
###############################################################################

cat > "$ROOT/platform/local/kubernetes/destroy/destroy.sh" <<'DESTROY'
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"

exec "$ROOT/platform/local/minikube/destroy.sh" "$@"
DESTROY

chmod +x \
    "$ROOT/platform/local/kubernetes/bootstrap/bootstrap.sh" \
    "$ROOT/platform/local/kubernetes/deploy/deploy.sh" \
    "$ROOT/platform/local/kubernetes/validate/validate.sh" \
    "$ROOT/platform/local/kubernetes/destroy/destroy.sh"

echo
echo "Local Kubernetes platform created."

find "$ROOT/platform/local/kubernetes" | sort
