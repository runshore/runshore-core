#!/usr/bin/env bash
# cnpg_main_cluster_test.sh -- tests for cnpg_main_cluster.sh (fake kubectl). Exit 0 = pass.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; source "$HERE/cnpg_main_cluster.sh"
fake() { printf '%b' "${FAKE}"; }; export CNPG_KUBECTL=fake
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then echo "  [PASS] $1"; pass=$((pass+1)); else echo "  [FAIL] $1: got [$2] want [$3]"; fail=$((fail+1)); fi; }
FAKE='postgres platform-postgres\npostgres platform-postgres-pitr\n'
ok "main + PITR clone -> main only"   "$(cnpg_main_clusters)" "postgres platform-postgres"
ok "the clone is reported"            "$(cnpg_pitr_clones)"   "postgres platform-postgres-pitr"
FAKE='postgres platform-postgres-pitr\npostgres platform-postgres\n'
ok "clone listed first -> still main" "$(cnpg_main_clusters)" "postgres platform-postgres"
FAKE='postgres platform-postgres\n'
ok "main only -> unchanged"           "$(cnpg_main_clusters)" "postgres platform-postgres"
FAKE=''
ok "none -> empty"                    "$(cnpg_main_clusters | grep -c . || true)" "0"
FAKE='postgres a\nother b\n'
ok "two real clusters -> both kept"   "$(cnpg_main_clusters | grep -c .)" "2"
# dbplat-count-no-crd: operator not installed (kubectl fails) under set -e + pipefail -> empty, no exit
nocrd() { echo "error: the server doesn't have a resource type" >&2; return 1; }
got="$(set -eo pipefail; CNPG_KUBECTL=nocrd; m="$(cnpg_main_clusters)"; echo "reached:[${m}]")"
ok "no CNPG operator -> empty, script carries on" "$got" "reached:[]"
echo "  $pass passed, $fail failed"; [ "$fail" = 0 ]
