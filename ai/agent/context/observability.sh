#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"

###############################################################################
# Static capability/presence
###############################################################################

for tool in pmm newrelic splunk; do
  if [[ -d "$REPO_ROOT/observability/$tool" ]]; then
    printf 'observability.%s.present=true\n' "$tool"
  else
    printf 'observability.%s.present=false\n' "$tool"
  fi
done

###############################################################################
# PMM live runtime state
#
# Registration is determined from the PMM client inventory.
# Agent state is reported separately from actual telemetry verification.
###############################################################################

if [[ ! -d "$REPO_ROOT/observability/pmm" ]]; then
  exit 0
fi

if ! command -v kubectl >/dev/null 2>&1; then
  printf 'observability.pmm.runtime=unknown\n'
  printf 'observability.pmm.mongodb.registration=unknown\n'
  printf 'observability.pmm.mongodb.registration_source=kubectl_unavailable\n'
  exit 0
fi

PMM_NAMESPACE="${PMM_NAMESPACE:-pmm}"

PMM_CLIENT_POD="$(
  kubectl get pods -n "$PMM_NAMESPACE" \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.status.phase}{"\n"}{end}' \
    2>/dev/null |
  awk '$1 ~ /^pmm-client-/ && $2 == "Running" {print $1; exit}'
)" || true

if [[ -z "$PMM_CLIENT_POD" ]]; then
  printf 'observability.pmm.runtime=unknown\n'
  printf 'observability.pmm.mongodb.registration=unknown\n'
  printf 'observability.pmm.mongodb.registration_source=pmm_client_unavailable\n'
  exit 0
fi

printf 'observability.pmm.runtime=available\n'
printf 'observability.pmm.client_pod=%s\n' "$PMM_CLIENT_POD"

PMM_LIST="$(
  kubectl exec -n "$PMM_NAMESPACE" "$PMM_CLIENT_POD" -- \
    pmm-admin list 2>/dev/null
)" || {
  printf 'observability.pmm.inventory=unavailable\n'
  printf 'observability.pmm.mongodb.registration=unknown\n'
  printf 'observability.pmm.mongodb.registration_source=pmm_inventory_unavailable\n'
  exit 0
}

printf 'observability.pmm.inventory=available\n'

###############################################################################
# Discover the currently deployed MongoDB PSMDB cluster.
#
# We use the live Kubernetes object to identify the expected MongoDB service
# name. We do not hard-code the release name.
###############################################################################

MONGODB_RELEASE_NAME="$(
  kubectl get psmdb -A \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
    2>/dev/null |
  awk 'NF {print; exit}'
)" || true

if [[ -z "$MONGODB_RELEASE_NAME" ]]; then
  printf 'observability.pmm.mongodb.registration=unknown\n'
  printf 'observability.pmm.mongodb.registration_source=no_psmdb_cluster_discovered\n'
  exit 0
fi

printf 'observability.pmm.mongodb.release=%s\n' "$MONGODB_RELEASE_NAME"

###############################################################################
# PMM registration
###############################################################################

if printf '%s\n' "$PMM_LIST" |
   awk '$1 == "MongoDB" && $2 == "'"$MONGODB_RELEASE_NAME"'" {found=1} END {exit !found}'
then
  printf 'observability.pmm.mongodb.registration=registered\n'
  printf 'observability.pmm.mongodb.registration_source=live_pmm_inventory\n'
else
  printf 'observability.pmm.mongodb.registration=not_registered\n'
  printf 'observability.pmm.mongodb.registration_source=live_pmm_inventory\n'
  exit 0
fi

###############################################################################
# PMM agents
#
# Running agents are evidence that the PMM collection components are alive.
# They do NOT, by themselves, prove that telemetry values have been received
# and are queryable. That remains a separate verification state.
###############################################################################

get_agent_status() {
  local agent_type="$1"

  printf '%s\n' "$PMM_LIST" |
    awk -v agent="$agent_type" '
      $1 == agent {
        print $2
        found=1
        exit
      }
      END {
        if (!found) print "not_present"
      }
    '
}

PMM_AGENT_STATUS="$(get_agent_status "pmm_agent")"
NODE_EXPORTER_STATUS="$(get_agent_status "node_exporter")"
MONGODB_EXPORTER_STATUS="$(get_agent_status "mongodb_exporter")"
MONGODB_PROFILER_STATUS="$(get_agent_status "mongodb_profiler_agent")"
VMAGENT_STATUS="$(get_agent_status "vmagent")"

printf 'observability.pmm.mongodb.pmm_agent=%s\n' "$PMM_AGENT_STATUS"
printf 'observability.pmm.mongodb.node_exporter=%s\n' "$NODE_EXPORTER_STATUS"
printf 'observability.pmm.mongodb.mongodb_exporter=%s\n' "$MONGODB_EXPORTER_STATUS"
printf 'observability.pmm.mongodb.mongodb_profiler_agent=%s\n' "$MONGODB_PROFILER_STATUS"
printf 'observability.pmm.mongodb.vmagent=%s\n' "$VMAGENT_STATUS"

###############################################################################
# Telemetry boundary
#
# pmm-admin list proves registration and agent state.
# It does not prove that telemetry values are queryable.
###############################################################################

if [[ "$MONGODB_EXPORTER_STATUS" == "Running" ]]; then
  printf 'observability.pmm.mongodb.telemetry=agent_running_not_verified\n'
else
  printf 'observability.pmm.mongodb.telemetry=not_verified\n'
fi

printf 'observability.pmm.mongodb.telemetry_source=pmm_agent_inventory\n'
