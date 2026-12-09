#!/usr/bin/env bash
# Deploy the dedicated RunShore Java application's Sybase data and log storage.
# This script creates the Minikube hostPath directories and applies only the
# two PV/PVC pairs in sybase-app-storage.yaml. It does not modify assessmentdb,
# the existing assessment PVCs, or the ASE Deployment.

set -Eeuo pipefail

###############################################################################
# Resolve paths and deployment settings
###############################################################################

# Resolve the manifest relative to this script so it works from any directory.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
STORAGE_MANIFEST="${SCRIPT_DIR}/sybase-app-storage.yaml"

# Keep the Kubernetes context and Minikube profile independently configurable.
KUBECTL_BIN="${KUBECTL_BIN:-kubectl}"
KUBE_CONTEXT="${KUBE_CONTEXT:-$(kubectl config current-context 2>/dev/null || echo minikube)}"
MINIKUBE_BIN="${MINIKUBE_BIN:-minikube}"
MINIKUBE_PROFILE="${MINIKUBE_PROFILE:-minikube}"
# runshore-node-exec: run a command on the cluster node: minikube -> minikube ssh; k3s -> this machine is the node
node_sh() {
  if [[ "$KUBE_CONTEXT" == minikube* ]]; then "$MINIKUBE_BIN" -p "$MINIKUBE_PROFILE" ssh -- "$1"
  else bash -c "$1"; fi
}
NAMESPACE="sybase"
WAIT_ATTEMPTS="60"
WAIT_INTERVAL_SECONDS="2"

# These paths must match the hostPath entries in sybase-app-storage.yaml.
DATA_PATH="/data/runshore/sybase/app-data"
LOG_PATH="/data/runshore/sybase/app-log"

###############################################################################
# Common validation helper
###############################################################################

# Stop with an actionable error rather than continuing after a failed precheck.
fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

###############################################################################
# Validate local tools, manifest and target Kubernetes environment
###############################################################################

# Confirm all required command-line tools and the separate storage manifest exist.
command -v "$KUBECTL_BIN" >/dev/null 2>&1 || fail "kubectl was not found in PATH."
[[ "$KUBE_CONTEXT" != minikube* ]] || command -v "$MINIKUBE_BIN" >/dev/null 2>&1 || fail "minikube was not found in PATH."
[[ -f "$STORAGE_MANIFEST" ]] || fail "Storage manifest not found: ${STORAGE_MANIFEST}"

# Confirm the selected Kubernetes context and the existing Sybase namespace.
"$KUBECTL_BIN" config get-contexts -o name | grep -Fxq "$KUBE_CONTEXT" \
  || fail "Kubernetes context '${KUBE_CONTEXT}' does not exist. Set KUBE_CONTEXT to a valid context."
"$KUBECTL_BIN" --context "$KUBE_CONTEXT" get namespace "$NAMESPACE" >/dev/null 2>&1 \
  || fail "Namespace '${NAMESPACE}' does not exist in context '${KUBE_CONTEXT}'. Deploy the Sybase namespace first."

printf 'Target Kubernetes context: %s\n' "$KUBE_CONTEXT"
printf 'Minikube profile: %s\n' "$MINIKUBE_PROFILE"
printf 'Storage manifest: %s\n' "$STORAGE_MANIFEST"

###############################################################################
# Create hostPath directories before Kubernetes creates or binds the PVs
###############################################################################

# Create the two directories inside the Minikube node. mkdir -p is safe to
# repeat: it creates missing directories but does not remove or overwrite data.
# Existing ownership and permissions are deliberately left unchanged here;
# the ASE pod's storage initialisation step must grant access to user sybase.
printf '\nPreparing Minikube hostPath directories...\n'
node_sh \
  "sudo mkdir -p -- '${DATA_PATH}' '${LOG_PATH}'"

# Show the resulting directories so a missing or inaccessible path is visible.
node_sh \
  "sudo ls -ld -- '${DATA_PATH}' '${LOG_PATH}'"

###############################################################################
# Validate and apply the dedicated PV/PVC resources
###############################################################################

# Ask the API server to validate the manifest without creating or changing resources.
printf '\nRunning server-side validation...\n'
"$KUBECTL_BIN" --context "$KUBE_CONTEXT" apply --dry-run=server -f "$STORAGE_MANIFEST"

# Apply only the two application-specific PV/PVC pairs in the separate manifest.
printf '\nApplying application storage resources...\n'
"$KUBECTL_BIN" --context "$KUBE_CONTEXT" apply -f "$STORAGE_MANIFEST"

###############################################################################
# Wait until both claims have successfully bound to their static PVs
###############################################################################

# Wait for a named claim to reach Bound; print its details if binding times out.
wait_for_claim() {
  local claim_name="$1"
  local phase=""
  local attempt

  for ((attempt = 1; attempt <= WAIT_ATTEMPTS; attempt++)); do
    phase="$("$KUBECTL_BIN" --context "$KUBE_CONTEXT" -n "$NAMESPACE" \
      get pvc "$claim_name" -o jsonpath='{.status.phase}' 2>/dev/null || true)"

    [[ "$phase" == "Bound" ]] && return 0
    sleep "$WAIT_INTERVAL_SECONDS"
  done

  # Describe a claim that did not bind so the reason is available to the operator.
  "$KUBECTL_BIN" --context "$KUBE_CONTEXT" -n "$NAMESPACE" describe pvc "$claim_name" || true
  fail "PVC '${claim_name}' did not reach Bound status within $((WAIT_ATTEMPTS * WAIT_INTERVAL_SECONDS)) seconds."
}

printf '\nWaiting for PVCs to bind...\n'
wait_for_claim "sybase-app-data"
wait_for_claim "sybase-app-log"

###############################################################################
# Report the deployed storage state
###############################################################################

# Display only the new application PVs and PVCs for a clear post-deployment check.
printf '\nPersistentVolumes:\n'
"$KUBECTL_BIN" --context "$KUBE_CONTEXT" get pv sybase-app-data-pv sybase-app-log-pv
printf '\nPersistentVolumeClaims in namespace %s:\n' "$NAMESPACE"
"$KUBECTL_BIN" --context "$KUBE_CONTEXT" -n "$NAMESPACE" get pvc sybase-app-data sybase-app-log

printf '\nApplication storage deployment completed.\n'
printf 'HostPath directories are present on the Minikube node.\n'
printf 'Their ownership must be set for ASE user sybase before ASE writes to the mounts.\n'
printf 'Existing files and directories were not deleted or re-owned by this script.\n'
