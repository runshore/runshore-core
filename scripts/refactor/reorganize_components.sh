#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPONENTS="${ROOT}/src/components"

echo "==> Reorganising component structure"

mkdir -p \
  "${COMPONENTS}/modals" \
  "${COMPONENTS}/panels" \
  "${COMPONENTS}/operations"

move() {
    local src="$1"
    local dst="$2"

    if [[ -f "${COMPONENTS}/${src}" ]]; then
        echo "Moving ${src}"
        mv "${COMPONENTS}/${src}" "${COMPONENTS}/${dst}"
    fi
}

########################
# Modals
########################

move PipelineModal.jsx modals/PipelineModal.jsx
move ClusterInfrastructureModal.jsx modals/ClusterInfrastructureModal.jsx
move SettingsModal.jsx modals/SettingsModal.jsx

########################
# Panels
########################

move PlatformStatusPanel.jsx panels/PlatformStatusPanel.jsx
move ConnectionInfoPanel.jsx panels/ConnectionInfoPanel.jsx
move RegistrationPanel.jsx panels/RegistrationPanel.jsx

########################
# Operations
########################

move DatabaseOperationsPanel.jsx operations/DatabaseOperationsPanel.jsx
move ObservabilityOperationsPanel.jsx operations/ObservabilityOperationsPanel.jsx
move WorkloadPanel.jsx operations/WorkloadPanel.jsx

echo
echo "Done."
