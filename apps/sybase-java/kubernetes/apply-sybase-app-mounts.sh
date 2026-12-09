#!/usr/bin/env bash
#
# apply-sybase-app-mounts.sh
#
# Attach the dedicated RunShore application data and log PVCs to the existing
# platform-sybase ASE Deployment, prepare their directory ownership, and wait
# for the ASE Deployment rollout to complete.
#
# The strategic-merge patch is embedded below as a quoted heredoc so this
# script is self-contained and does not depend on a separate patch YAML file.
#
# Safety:
#   - Runs only against the Minikube Kubernetes context.
#   - Requires both application PVCs to be Bound before changing the Deployment.
#   - Performs a server-side dry run before making any live change.
#   - Stops immediately if validation or the real patch fails.
#   - Recreates the ASE pod to avoid overlapping ASE processes on shared disks.
#   - Changes ownership of only the two new mount roots, never recursively.
#   - Does not modify assessmentdb or its existing storage claims.
#
# Usage:
#   bash apps/sybase-java/kubernetes/apply-sybase-app-mounts.sh
#
set -Eeuo pipefail

###############################################################################
# Configuration and basic safety checks
###############################################################################

NAMESPACE="sybase"
DEPLOYMENT="platform-sybase"
EXPECTED_CONTEXT="${KUBE_CONTEXT:-$(kubectl config current-context 2>/dev/null || echo minikube)}"   # runshore-node-exec

# Confirm kubectl is available before checking the active cluster context.
command -v kubectl >/dev/null 2>&1 || {
    echo "ERROR: kubectl is not installed or is not on PATH." >&2
    exit 1
}

# Refuse to patch a cloud or otherwise unexpected Kubernetes context.
CURRENT_CONTEXT="$(kubectl config current-context)"
if [[ "$CURRENT_CONTEXT" != "$EXPECTED_CONTEXT" ]]; then
    echo "ERROR: Expected Kubernetes context '$EXPECTED_CONTEXT'; current context is '$CURRENT_CONTEXT'." >&2
    exit 1
fi

# Confirm the target Deployment exists before attempting the patch.
kubectl get deployment "$DEPLOYMENT" -n "$NAMESPACE" >/dev/null || {
    echo "ERROR: Deployment $NAMESPACE/$DEPLOYMENT was not found." >&2
    exit 1
}

###############################################################################
# Confirm that both dedicated application claims are ready to be mounted
###############################################################################

for claim in sybase-app-data sybase-app-log; do
    claim_status="$(kubectl get pvc "$claim" -n "$NAMESPACE" -o jsonpath='{.status.phase}')"
    if [[ "$claim_status" != "Bound" ]]; then
        echo "ERROR: PVC $NAMESPACE/$claim is '$claim_status', not Bound." >&2
        echo "Run the application storage deploy script first." >&2
        exit 1
    fi
done

echo "Pre-checks passed: Minikube context, ASE Deployment and both application PVCs."

###############################################################################
# Define the strategic-merge patch using a quoted heredoc
###############################################################################

# The quoted heredoc prevents shell expansion inside the YAML patch. The
# initContainer runs as root solely to set ownership on the two new mount
# roots; the ASE process itself continues to run as uid/gid 1000:1000.
PATCH="$(cat <<'PATCH_EOF'
spec:
  strategy:
    type: Recreate
  template:
    spec:
      initContainers:
        - name: prepare-runshore-app-storage
          image: sybase-ase-installed:latest
          imagePullPolicy: IfNotPresent
          command: ["/bin/bash", "-c"]
          args:
            - |
              set -Eeuo pipefail

              # ASE runs as uid/gid 1000:1000. Prepare only each mount root.
              for directory in /app-data /app-log; do
                test -d "$directory" || {
                  echo "ERROR: expected mounted directory is missing: $directory" >&2
                  exit 1
                }

                # Do not recursively change ownership of existing database files.
                chown 1000:1000 "$directory"
                chmod 0750 "$directory"

                # Refuse to start ASE if existing items have unexpected ownership.
                unexpected_owner="$(find "$directory" -mindepth 1 \
                  \( ! -uid 1000 -o ! -gid 1000 \) -print -quit)"
                if [[ -n "$unexpected_owner" ]]; then
                  echo "ERROR: existing item has unexpected ownership: $unexpected_owner" >&2
                  echo "Expected UID/GID 1000:1000; no recursive ownership change was made." >&2
                  exit 1
                fi

                stat -c 'Prepared %u:%g %a %n' "$directory"
              done
          securityContext:
            runAsUser: 0
            runAsGroup: 0
          volumeMounts:
            - name: app-data
              mountPath: /app-data
            - name: app-log
              mountPath: /app-log
      containers:
        - name: sybase
          volumeMounts:
            - name: app-data
              mountPath: /opt/sap/platform-app-data
            - name: app-log
              mountPath: /opt/sap/platform-app-log
      volumes:
        - name: app-data
          persistentVolumeClaim:
            claimName: sybase-app-data
        - name: app-log
          persistentVolumeClaim:
            claimName: sybase-app-log
PATCH_EOF
)"

###############################################################################
# Validate the exact patch on the API server before applying it
###############################################################################

echo
echo "Validating ASE storage attachment patch (server-side dry run)..."
if kubectl patch deployment "$DEPLOYMENT" -n "$NAMESPACE" \
    --type=strategic \
    --patch "$PATCH" \
    --dry-run=server \
    -o name; then
    echo "Validation passed."
else
    echo "ERROR: Server-side validation failed; no live Deployment change was made." >&2
    exit 1
fi

###############################################################################
# Apply the same patch only after successful server-side validation
###############################################################################

echo
echo "Applying ASE storage attachment patch..."
kubectl patch deployment "$DEPLOYMENT" -n "$NAMESPACE" \
    --type=strategic \
    --patch "$PATCH" \
    -o name

###############################################################################
# Wait for the controlled ASE Deployment restart to complete
###############################################################################

echo
echo "Waiting for the ASE Deployment rollout..."
kubectl rollout status "deployment/$DEPLOYMENT" -n "$NAMESPACE" --timeout=300s

echo
echo "RunShore application storage mounts are attached and the ASE rollout completed."
echo "The existing assessment storage claims were not changed."
