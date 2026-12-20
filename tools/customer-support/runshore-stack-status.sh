#!/usr/bin/env bash
set -Eeuo pipefail

umask 077

OUT="${1:-$HOME/runshore-stack-status-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT"
chmod 0700 "$OUT"
REPORT="$OUT/stack-status.txt"
: > "$REPORT"
chmod 0600 "$REPORT"
exec > >(tee "$REPORT") 2>&1

section() { printf '\n========== %s ==========\n' "$1"; }
run() {
  printf '+'
  printf ' %q' "$@"
  printf '\n'
  "$@" 2>&1 || echo "[WARN] command returned non-zero; see output above."
}

command -v kubectl >/dev/null 2>&1 || {
  echo "ERROR: kubectl not found." >&2
  exit 2
}

PLATFORM_NAMESPACES=(pmm mysql postgres mongodb sybase newrelic splunk runshore-ai)

section "COLLECTION METADATA"
date -u
hostname
kubectl config current-context 2>&1 || true
kubectl version --client 2>&1 || true

section "CLUSTER API"
run kubectl get --raw=/readyz
run kubectl get nodes \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,KUBELET:.status.nodeInfo.kubeletVersion'

section "RUNSHORE NAMESPACE STATUS"
for ns in "${PLATFORM_NAMESPACES[@]}"; do
  if kubectl get namespace "$ns" >/dev/null 2>&1; then
    echo
    echo "--- namespace: $ns ---"
    run kubectl get deployments,statefulsets,daemonsets -n "$ns"
    run kubectl get pods -n "$ns"
    run kubectl get services -n "$ns" \
      -o custom-columns='NAME:.metadata.name,TYPE:.spec.type,PORTS:.spec.ports[*].port'
  else
    echo "[INFO] namespace absent: $ns"
  fi
done

section "ENDPOINT SUMMARY"
for ns in "${PLATFORM_NAMESPACES[@]}"; do
  kubectl get namespace "$ns" >/dev/null 2>&1 || continue
  echo "--- $ns ---"
  if endpoint_rows="$(kubectl get endpoints -n "$ns" --no-headers 2>/dev/null)"; then
    if [[ -z "$endpoint_rows" ]]; then
      echo "[INFO] no endpoint objects found"
    else
      awk '{
        if ($2 == "<none>") {
          print $1, "NO READY ENDPOINTS"
        } else {
          print $1, "READY ENDPOINTS PRESENT"
        }
      }' <<< "$endpoint_rows"
    fi
  else
    echo "[WARN] endpoint status unavailable (check Kubernetes permissions)."
  fi
done

section "END"
echo "Report saved: stack-status.txt"
echo "Read-only: no resources changed; Kubernetes Secret objects/data were not requested."
