#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

echo "Updating imports..."

find "${ROOT}/src" -type f \( -name "*.jsx" -o -name "*.js" \) \
-exec sed -i '' \
-e 's|"../components/PipelineModal"|"../components/modals/PipelineModal"|g' \
-e 's|"./components/PipelineModal"|"./components/modals/PipelineModal"|g' \
-e 's|"../components/ClusterInfrastructureModal"|"../components/modals/ClusterInfrastructureModal"|g' \
-e 's|"./components/ClusterInfrastructureModal"|"./components/modals/ClusterInfrastructureModal"|g' \
-e 's|"../components/SettingsModal"|"../components/modals/SettingsModal"|g' \
-e 's|"./components/SettingsModal"|"./components/modals/SettingsModal"|g' \
-e 's|"../components/PlatformStatusPanel"|"../components/panels/PlatformStatusPanel"|g' \
-e 's|"./components/PlatformStatusPanel"|"./components/panels/PlatformStatusPanel"|g' \
-e 's|"../components/ConnectionInfoPanel"|"../components/panels/ConnectionInfoPanel"|g' \
-e 's|"./components/ConnectionInfoPanel"|"./components/panels/ConnectionInfoPanel"|g' \
-e 's|"../components/RegistrationPanel"|"../components/panels/RegistrationPanel"|g' \
-e 's|"./components/RegistrationPanel"|"./components/panels/RegistrationPanel"|g' \
-e 's|"../components/DatabaseOperationsPanel"|"../components/operations/DatabaseOperationsPanel"|g' \
-e 's|"./components/DatabaseOperationsPanel"|"./components/operations/DatabaseOperationsPanel"|g' \
-e 's|"../components/ObservabilityOperationsPanel"|"../components/operations/ObservabilityOperationsPanel"|g' \
-e 's|"./components/ObservabilityOperationsPanel"|"./components/operations/ObservabilityOperationsPanel"|g' \
-e 's|"../components/WorkloadPanel"|"../components/operations/WorkloadPanel"|g' \
-e 's|"./components/WorkloadPanel"|"./components/operations/WorkloadPanel"|g' \
{} +

echo "Done."
