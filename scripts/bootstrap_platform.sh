#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
#
# Platform Orchestration Next
#
# Platform Bootstrap
#
# Safe to execute multiple times.
#
################################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

cd "${REPO_ROOT}"

ROOT="platform"

create_dir() {

    mkdir -p "$1"

    [[ -f "$1/.gitkeep" ]] || touch "$1/.gitkeep"

    echo "  ✓ $1"
}

create_script() {

    local file="$1"

    [[ -f "$file" ]] && return

    cat > "$file" <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail

echo "\$(basename "$file") not implemented."
exit 0
EOF

    chmod +x "$file"

    echo "  ✓ $file"
}

echo
echo "======================================================="
echo " Platform Bootstrap"
echo "======================================================="
echo

################################################################################
# Local Platforms
################################################################################

create_dir "${ROOT}/local"
create_dir "${ROOT}/local/docker"
create_dir "${ROOT}/local/kubernetes"

for platform in docker kubernetes
do
    create_script "${ROOT}/local/${platform}/deploy.sh"
    create_script "${ROOT}/local/${platform}/destroy.sh"
    create_script "${ROOT}/local/${platform}/validate.sh"
done

################################################################################
# Cloud Providers
################################################################################

create_dir "${ROOT}/provider"

for provider in aws azure gcp oracle
do
    create_dir "${ROOT}/provider/${provider}"

    create_script "${ROOT}/provider/${provider}/deploy.sh"
    create_script "${ROOT}/provider/${provider}/destroy.sh"
    create_script "${ROOT}/provider/${provider}/validate.sh"
done

################################################################################
# Infrastructure
################################################################################

create_dir "${ROOT}/infrastructure"

for tool in terraform ansible helm
do
    create_dir "${ROOT}/infrastructure/${tool}"
done

################################################################################
# Observability
################################################################################

create_dir "${ROOT}/observability"

for tool in pmm newrelic splunk
do
    create_dir "${ROOT}/observability/${tool}"
done

################################################################################
# Capabilities
################################################################################

create_dir "${ROOT}/capabilities"
create_dir "${ROOT}/capabilities/ai"
create_dir "${ROOT}/capabilities/cloud"
create_dir "${ROOT}/capabilities/databases"
create_dir "${ROOT}/capabilities/observability"

################################################################################
# Runtime
################################################################################

create_dir "${ROOT}/runtime"

################################################################################
# Configuration
################################################################################

create_dir "${ROOT}/config"

touch "${ROOT}/config/platform.env"
touch "${ROOT}/config/local.env"

################################################################################
# Libraries
################################################################################

create_dir "${ROOT}/lib"

################################################################################
# Shared
################################################################################

create_dir "${ROOT}/shared"

################################################################################
# Logs
################################################################################

create_dir "${ROOT}/logs"

echo
echo "======================================================="
echo " Platform Bootstrap Complete"
echo "======================================================="
echo

tree "${ROOT}"
