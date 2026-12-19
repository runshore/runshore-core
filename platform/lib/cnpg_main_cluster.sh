#!/usr/bin/env bash
# cnpg_main_cluster.sh -- dbplat-cnpg-main-cluster
#
# cnpg_main_clusters [namespace]
#   Prints "<namespace> <name>" for each CloudNativePG cluster, leaving out
#   PITR clones (names containing "pitr", e.g. platform-postgres-pitr made by
#   PostgreSQL PITR). Same rule as the Splunk collector (workload_to_splunk.py).
#   Uses $CNPG_KUBECTL if set (e.g. a kubectl wrapper function), else kubectl.
#
# cnpg_pitr_clones [namespace]   -- the clones that were left out (for a note)

_cnpg_all() {
    local k="${CNPG_KUBECTL:-kubectl}" scope=(-A)
    [[ -n "${1:-}" ]] && scope=(-n "$1")
    "$k" get cluster.postgresql.cnpg.io "${scope[@]}" \
        -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' 2>/dev/null || true   # dbplat-count-no-crd: no CNPG operator = no clusters
}
cnpg_main_clusters() { _cnpg_all "${1:-}" | awk 'NF==2 && $2 !~ /pitr/'; }
cnpg_pitr_clones()   { _cnpg_all "${1:-}" | awk 'NF==2 && $2 ~ /pitr/'; }
