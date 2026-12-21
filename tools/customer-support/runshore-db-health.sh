#!/usr/bin/env bash
# runshore-db-health.sh
#
# WHAT IT DOES
#   Reports the Kubernetes-side health of the RunShore databases (MySQL,
#   PostgreSQL, MongoDB, Sybase): their pods, workloads, warning events and,
#   where installed, their operator status.
#
# WHEN TO RUN IT
#   When a database pod will not start, keeps restarting, or a replica is behind.
#
# HOW TO RUN IT
#   bash runshore-db-health.sh [output-folder]
#   Without an output folder, a new one is created in your home folder.
#
# WHAT IT NEVER DOES
#   It does not connect to any database, change anything in the cluster, or read
#   Kubernetes Secrets or database passwords. The cluster context name is not
#   written to the report, and IP addresses are replaced with <ip>.
#   The report is saved in a private folder (only you can read it).
set -Eeuo pipefail

# Files and folders created below are readable by the current user only.
umask 077

# Where the report goes: the folder you pass in, or a new timestamped folder.
OUT="${1:-$HOME/runshore-db-health-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT"
chmod 0700 "$OUT"
REPORT="$OUT/database-health.txt"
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
# Shows the command and runs it. A failure is expected on clusters that do not
# have a given database or operator, so it is reported as information only.
run_optional() {
  printf '+'
  printf ' %q' "$@"
  printf '\n'
  "$@" 2>&1 | redact_ips || echo "[INFO] resource unavailable, not installed, or access denied."
}

# Everything below needs kubectl, so stop early with advice if it is missing.
command -v kubectl >/dev/null 2>&1 || {
  echo "ERROR: kubectl not found. Run this on the machine where you manage the cluster, or install kubectl and check that 'kubectl get nodes' works." >&2
  exit 2
}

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

# One block per database namespace: pods, workloads and warning events.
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

# The database operators keep their own view of cluster health. A section is
# only attempted when its namespace exists.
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

# "top" needs the metrics service; if it is missing, the line above says so.
section "NODE RESOURCE USAGE"
run_optional kubectl top nodes
run_optional kubectl top pods -A

section "END"
echo "Report saved: database-health.txt"
echo "This report describes Kubernetes/operator status; it does not connect to databases."
echo "Read-only: no resources changed; Kubernetes Secret objects/data were not requested."
