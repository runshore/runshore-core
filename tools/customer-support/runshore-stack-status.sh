#!/usr/bin/env bash
# runshore-stack-status.sh
#
# WHAT IT DOES
#   Reports the state of the RunShore platform inside the cluster: for each
#   RunShore namespace, its workloads, pods and services, and whether each
#   service has ready endpoints behind it.
#
# WHEN TO RUN IT
#   When a RunShore screen shows a tool (PMM, Splunk, New Relic, a database) as
#   down, or a service cannot be reached.
#
# HOW TO RUN IT
#   bash runshore-stack-status.sh [output-folder]
#   Without an output folder, a new one is created in your home folder.
#
# WHAT IT NEVER DOES
#   It changes nothing in the cluster, and it never reads Kubernetes Secrets.
#   The cluster context name is not written to the report, and IP addresses are
#   replaced with <ip>.
#   The report is saved in a private folder (only you can read it).
set -Eeuo pipefail

# Files and folders created below are readable by the current user only.
umask 077

# Where the report goes: the folder you pass in, or a new timestamped folder.
OUT="${1:-$HOME/runshore-stack-status-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT"
chmod 0700 "$OUT"
REPORT="$OUT/stack-status.txt"
: > "$REPORT"
chmod 0600 "$REPORT"
# From here on, everything printed is shown on screen and saved to the report.
exec > >(tee "$REPORT") 2>&1

# Replaces IP addresses with <ip> so the report does not reveal your network.
redact_ips() {
  sed -E \
    -e 's/([0-9]{1,3}\.){3}[0-9]{1,3}/<ip>/g' \
    -e 's/([0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}/<ip>/g' \
    -e 's/([0-9a-fA-F]{1,4}:){1,6}:([0-9a-fA-F]{1,4}(:[0-9a-fA-F]{1,4}){0,5})?/<ip>/g'
}

# Prints a heading so the report is easy to scan.
section() { printf '\n========== %s ==========\n' "$1"; }
# Shows the command, runs it, and carries on with a warning if it fails.
run() {
  printf '+'
  printf ' %q' "$@"
  printf '\n'
  "$@" 2>&1 | redact_ips || echo "[WARN] command returned non-zero; see output above."
}

# Everything below needs kubectl, so stop early with advice if it is missing.
command -v kubectl >/dev/null 2>&1 || {
  echo "ERROR: kubectl not found. Run this on the machine where you manage the cluster, or install kubectl and check that 'kubectl get nodes' works." >&2
  exit 2
}

# The namespaces RunShore uses. A namespace that does not exist is skipped.
PLATFORM_NAMESPACES=(pmm mysql postgres mongodb sybase newrelic splunk runshore-ai)

section "COLLECTION METADATA"
date -u
hostname
# Only says whether a context exists, not its name, because names can identify
# the customer's infrastructure.
if kubectl config current-context >/dev/null 2>&1; then
  echo "Kubernetes context: configured"
else
  echo "Kubernetes context: unavailable"
fi
kubectl version --client 2>&1 || true

# If this section fails, nothing else in the cluster can be trusted.
section "CLUSTER API"
run kubectl get --raw=/readyz
run kubectl get nodes \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,KUBELET:.status.nodeInfo.kubeletVersion'

# For each RunShore namespace: what is deployed and what is running.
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

# A service with "NO READY ENDPOINTS" has no healthy pod behind it, which is the
# usual reason a tool cannot be reached.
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
