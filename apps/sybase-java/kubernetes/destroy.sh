#!/usr/bin/env bash
# Remove the dedicated RunShore Java application's Sybase PVs/PVCs.
# By default, the Minikube hostPath directories are preserved because the PVs
# use Retain. Use --purge-data together with --yes only to delete those directories.
# This script never deletes or modifies the existing assessmentdb storage claims.

set -Eeuo pipefail

# Resolve the storage manifest relative to this script for consistent resource names.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
STORAGE_MANIFEST="${SCRIPT_DIR}/sybase-app-storage.yaml"

# Default to Minikube, but permit an explicit Kubernetes context/profile override.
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
CONFIRM="false"
PURGE_DATA="false"

# Keep resource names and host paths fixed; do not accept arbitrary deletion targets.
DATA_PV="sybase-app-data-pv"
DATA_PVC="sybase-app-data"
DATA_PATH="/data/runshore/sybase/app-data"
LOG_PV="sybase-app-log-pv"
LOG_PVC="sybase-app-log"
LOG_PATH="/data/runshore/sybase/app-log"

# Print usage and exit successfully when the operator requests help.
usage() {
  cat <<'USAGE'
Usage: destroy.sh [--yes] [--purge-data]

Options:
  --yes         Skip the interactive confirmation prompt.
  --purge-data  Also permanently remove the two Minikube hostPath directories.
                This option requires --yes. Without it, the directories are retained.
  -h, --help    Show this help text.

Environment overrides:
  KUBE_CONTEXT       Kubernetes context (default: minikube)
  KUBECTL_BIN        kubectl executable (default: kubectl)
  MINIKUBE_PROFILE   Minikube profile used with --purge-data (default: minikube)
  MINIKUBE_BIN       Minikube executable (default: minikube)
USAGE
}

# Stop safely whenever a precondition or ownership check fails.
fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

# Parse only the documented options; unexpected arguments must not be ignored.
while (($# > 0)); do
  case "$1" in
    --yes) CONFIRM="true" ;;
    --purge-data) PURGE_DATA="true" ;;
    -h|--help) usage; exit 0 ;;
    *) fail "Unknown option: $1" ;;
  esac
  shift
done

# Require explicit non-interactive confirmation before any irreversible host-data purge.
[[ "$PURGE_DATA" == "false" || "$CONFIRM" == "true" ]] \
  || fail "--purge-data must be combined with --yes."

# Confirm tools and the expected manifest are present before inspecting cluster resources.
command -v "$KUBECTL_BIN" >/dev/null 2>&1 || fail "kubectl was not found in PATH."
[[ -f "$STORAGE_MANIFEST" ]] || fail "Storage manifest not found: ${STORAGE_MANIFEST}"
"$KUBECTL_BIN" config get-contexts -o name | grep -Fxq "$KUBE_CONTEXT" \
  || fail "Kubernetes context '${KUBE_CONTEXT}' does not exist."
"$KUBECTL_BIN" --context "$KUBE_CONTEXT" get namespace "$NAMESPACE" >/dev/null 2>&1 \
  || fail "Namespace '${NAMESPACE}' does not exist in context '${KUBE_CONTEXT}'."

# Refuse to remove claims while any pod specification in the namespace references them.
POD_VOLUME_MAP="$("$KUBECTL_BIN" --context "$KUBE_CONTEXT" -n "$NAMESPACE" get pods \
  -o jsonpath='{range .items[*]}{.metadata.name}{" "}{range .spec.volumes[*]}{.persistentVolumeClaim.claimName}{" "}{end}{"\n"}{end}')"
CLAIM_USERS="$(printf '%s\n' "$POD_VOLUME_MAP" | awk \
  -v data_claim="$DATA_PVC" -v log_claim="$LOG_PVC" \
  '{ for (i = 2; i <= NF; i++) if ($i == data_claim || $i == log_claim) print $1 " uses " $i }')"
if [[ -n "$CLAIM_USERS" ]]; then
  printf 'ERROR: Storage claims are still referenced by pod(s):\n%s\nStop or update those workloads before destroying storage.\n' "$CLAIM_USERS" >&2
  exit 1
fi

# Verify each named PV points to the exact RunShore hostPath before allowing deletion.
assert_expected_pv() {
  local pv_name="$1"
  local expected_path="$2"
  local actual_path=""

  if "$KUBECTL_BIN" --context "$KUBE_CONTEXT" get pv "$pv_name" >/dev/null 2>&1; then
    actual_path="$("$KUBECTL_BIN" --context "$KUBE_CONTEXT" get pv "$pv_name" \
      -o jsonpath='{.spec.hostPath.path}')"
    actual_reclaim_policy="$("$KUBECTL_BIN" --context "$KUBE_CONTEXT" get pv "$pv_name" \
      -o jsonpath='{.spec.persistentVolumeReclaimPolicy}')"
    [[ "$actual_path" == "$expected_path" ]] \
      || fail "Refusing to delete PV '${pv_name}': hostPath is '${actual_path}', expected '${expected_path}'."
    [[ "$actual_reclaim_policy" == "Retain" ]] \
      || fail "Refusing to delete PV '${pv_name}': reclaim policy is '${actual_reclaim_policy}', expected 'Retain'."
  fi
}

# Verify that an existing claim is bound to the PV this script owns.
assert_expected_pvc() {
  local pvc_name="$1"
  local expected_pv="$2"
  local actual_pv=""

  if "$KUBECTL_BIN" --context "$KUBE_CONTEXT" -n "$NAMESPACE" get pvc "$pvc_name" >/dev/null 2>&1; then
    actual_pv="$("$KUBECTL_BIN" --context "$KUBE_CONTEXT" -n "$NAMESPACE" get pvc "$pvc_name" \
      -o jsonpath='{.spec.volumeName}')"
    [[ "$actual_pv" == "$expected_pv" ]] \
      || fail "Refusing to delete PVC '${pvc_name}': it references PV '${actual_pv}', expected '${expected_pv}'."
  fi
}

# Run ownership checks before asking for confirmation or deleting any resources.
assert_expected_pv "$DATA_PV" "$DATA_PATH"
assert_expected_pv "$LOG_PV" "$LOG_PATH"
assert_expected_pvc "$DATA_PVC" "$DATA_PV"
assert_expected_pvc "$LOG_PVC" "$LOG_PV"

printf 'Target Kubernetes context: %s\n' "$KUBE_CONTEXT"
printf 'The following Kubernetes resources will be removed:\n'
printf '  PVC %s/%s and PV %s\n' "$NAMESPACE" "$DATA_PVC" "$DATA_PV"
printf '  PVC %s/%s and PV %s\n' "$NAMESPACE" "$LOG_PVC" "$LOG_PV"

if [[ "$PURGE_DATA" == "true" ]]; then
  printf '\nWARNING: The following Minikube directories will also be permanently deleted:\n'
  printf '  %s\n  %s\n' "$DATA_PATH" "$LOG_PATH"
else
  printf '\nThe Minikube hostPath directories will be preserved.\n'
fi

# Require an affirmative response unless the operator explicitly supplied --yes.
if [[ "$CONFIRM" != "true" ]]; then
  read -r -p "Continue? Type 'yes' to proceed: " reply
  [[ "$reply" == "yes" ]] || fail "Cancelled; no resources were deleted."
fi

# Delete claims first so their Retain PVs can be released cleanly before PV deletion.
for pvc_name in "$DATA_PVC" "$LOG_PVC"; do
  if "$KUBECTL_BIN" --context "$KUBE_CONTEXT" -n "$NAMESPACE" get pvc "$pvc_name" >/dev/null 2>&1; then
    "$KUBECTL_BIN" --context "$KUBE_CONTEXT" -n "$NAMESPACE" delete pvc "$pvc_name" \
      --wait=true --timeout=120s
  else
    printf 'PVC %s/%s is already absent.\n' "$NAMESPACE" "$pvc_name"
  fi
done

# Delete only the two PV objects after their claims have been removed; Retain preserves the data.
for pv_name in "$DATA_PV" "$LOG_PV"; do
  if "$KUBECTL_BIN" --context "$KUBE_CONTEXT" get pv "$pv_name" >/dev/null 2>&1; then
    "$KUBECTL_BIN" --context "$KUBE_CONTEXT" delete pv "$pv_name" --wait=true --timeout=120s
  else
    printf 'PV %s is already absent.\n' "$pv_name"
  fi
done

# Delete hostPath contents only when both destructive flags were supplied deliberately.
if [[ "$PURGE_DATA" == "true" ]]; then
  [[ "$KUBE_CONTEXT" != minikube* ]] || command -v "$MINIKUBE_BIN" >/dev/null 2>&1 || fail "Minikube was not found; Kubernetes resources were removed, but hostPath data remains."
  node_sh \
    "sudo rm -rf -- '${DATA_PATH}' '${LOG_PATH}'"
  printf 'Minikube hostPath data directories removed.\n'
fi

printf '\nApplication storage destruction completed.\n'
if [[ "$PURGE_DATA" == "false" ]]; then
  printf 'The data directories remain on the Minikube node because the PV reclaim policy is Retain.\n'
  printf 'Reapplying the storage manifest will recreate the Kubernetes storage resources.\n'
fi
