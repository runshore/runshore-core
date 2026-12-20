#!/usr/bin/env bash
set -Eeuo pipefail

umask 077

OUT="${1:-$HOME/runshore-db-health-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT"
chmod 0700 "$OUT"
REPORT="$OUT/database-health.txt"
: > "$REPORT"
chmod 0600 "$REPORT"
exec > >(tee "$REPORT") 2>&1

section() { printf '\n========== %s ==========\n' "$1"; }
run_optional() {
  printf '+'
  printf ' %q' "$@"
  printf '\n'
  "$@" 2>&1 || echo "[INFO] resource unavailable, not installed, or access denied."
}

command -v kubectl >/dev/null 2>&1 || {
  echo "ERROR: kubectl not found." >&2
  exit 2
}

section "COLLECTION METADATA"
date -u
hostname
kubectl config current-context 2>&1 || true

section "DATABASE PODS"
for ns in mysql postgres mongodb sybase; do
  if kubectl get namespace "$ns" >/dev/null 2>&1; then
    echo
    echo "--- $ns pods ---"
    run_optional kubectl get pods -n "$ns" -o wide
    run_optional kubectl get statefulsets,deployments -n "$ns" -o wide
    run_optional kubectl get events -n "$ns" --field-selector=type=Warning \
      --sort-by=.metadata.creationTimestamp
  else
    echo "[INFO] namespace absent: $ns"
  fi
done

section "DATABASE OPERATOR STATUS"
# These are read-only status queries. No Secret objects or database credentials
# are retrieved. Missing CRDs are reported as not installed/unavailable.
if kubectl get namespace mysql >/dev/null 2>&1; then
  echo "--- Percona XtraDB Cluster ---"
  run_optional kubectl get perconaxtradbclusters.pxc.percona.com -n mysql -o wide
fi
if kubectl get namespace mongodb >/dev/null 2>&1; then
  echo "--- Percona Server for MongoDB ---"
  run_optional kubectl get perconaservermongodbs.psmdb.percona.com -n mongodb -o wide
fi
if kubectl get namespace postgres >/dev/null 2>&1; then
  echo "--- CloudNativePG clusters ---"
  run_optional kubectl get clusters.postgresql.cnpg.io -n postgres -o wide
fi

section "NODE RESOURCE USAGE"
run_optional kubectl top nodes
run_optional kubectl top pods -A

section "END"
echo "Report saved: database-health.txt"
echo "This report describes Kubernetes/operator status; it does not connect to databases."
echo "Read-only: no resources changed; Kubernetes Secret objects/data were not requested."
