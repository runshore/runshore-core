#!/usr/bin/env bash
# observability/pmm/registration/kubernetes/inventory_test.sh  (dbplat-pmm-inventory)
# Tests inventory.sh with a fake kubectl and a stand-in PMM inventory.
#   bash observability/pmm/registration/kubernetes/inventory_test.sh <repo>
set -u
ROOT="$(cd "${1:-.}" && pwd)"; I="$ROOT/observability/pmm/registration/kubernetes/inventory.sh"
B="$(mktemp -d "${TMPDIR:-/tmp}/pmminv.XXXXXX")"; trap 'rm -rf "$B"' EXIT
mkdir -p "$B/bin"
cat > "$B/bin/kubectl" <<'K'
#!/usr/bin/env bash
a="$*"; INV="$FAKE_INV"
case "$a" in
  "get psmdb "*) printf %s "${FAKE_PSMDB-mongodb-psmdb-db}" ;;
  "get pxc "*) printf %s "${FAKE_PXC-cluster1}" ;;
  "get pods -n pmm "*) printf %s pmm-0 ;;
  *"inventory list services"*) printf 'Services list.\n\nService type  Service name  Address and Port  Service ID\n'; cat "$INV" ;;
  *"inventory remove service --force "*) id="${a##* }"; [ -n "${FAKE_STUCK:-}" ] && { echo "Error: denied"; exit 1; }
       grep -v " $id\$" "$INV" > "$INV.t"; mv "$INV.t" "$INV"; echo "Service removed." ;;
esac
K
chmod +x "$B/bin/kubectl"
export PATH="$B/bin:$PATH" FAKE_INV="$B/inv"
base() { cat > "$B/inv" <<'X'
PostgreSQL    pmm-server-postgresql  127.0.0.1:5432  11111111-aaaa-bbbb-cccc-000000000001
MongoDB       mongodb-psmdb-db  mongodb-psmdb-db-rs0.mongodb.svc:27017  22222222-aaaa-bbbb-cccc-000000000002
MySQL         cluster1-pxc-0  cluster1-pxc-0.pxc:3306  33333333-aaaa-bbbb-cccc-000000000003
PostgreSQL    cluster-pg  cluster-pg-rw.postgres:5432  44444444-aaaa-bbbb-cccc-000000000004
X
}
pass=0; fail=0; out=""
ok() { if eval "$2"; then echo "  [PASS] $1"; pass=$((pass+1)); else echo "  [FAIL] $1"; printf '%s\n' "$out" | sed 's/^/     | /'; fail=$((fail+1)); fi; }
base
for d in mongodb mysql postgres; do
  out="$(bash "$I" check $d 2>&1)"; rc=$?; ok "$d registered -> check passes" "[ $rc = 0 ] && grep -q '\[OK\]' <<<\"\$out\""
done
out="$(bash "$I" remove mongodb 2>&1)"; rc=$?
ok "remove mongodb: gone, others kept" "[ $rc = 0 ] && ! grep -q mongodb-psmdb-db '$B/inv' && grep -q cluster1-pxc-0 '$B/inv'"
out="$(bash "$I" check mongodb 2>&1)"; rc=$?; ok "mongodb check now fails (FALSE)" "[ $rc = 1 ]"
out="$(bash "$I" remove mongodb 2>&1)"; rc=$?; ok "remove again: nothing left, ok" "[ $rc = 0 ] && grep -q 'nothing left' <<<\"\$out\""
out="$(bash "$I" remove postgres 2>&1)"; rc=$?
ok "remove postgres keeps PMM's own pmm-server-postgresql" "[ $rc = 0 ] && grep -q pmm-server-postgresql '$B/inv' && ! grep -q cluster-pg '$B/inv'"
base; out="$(FAKE_STUCK=1 bash "$I" remove mysql 2>&1)"; rc=$?
ok "PMM refuses removal -> reports it, exit 1" "[ $rc = 1 ] && grep -q 'still in PMM inventory' <<<\"\$out\""
base; out="$(FAKE_PXC=other bash "$I" remove mysql 2>&1)"; rc=$?
ok "other cluster name -> not touched" "[ $rc = 0 ] && grep -q cluster1-pxc-0 '$B/inv'"
echo "  == $pass passed, $fail failed =="
[ "$fail" = 0 ]
