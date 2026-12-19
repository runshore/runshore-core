#!/usr/bin/env bash
# =============================================================================
# runshore-v2-inhouse-import-smoke.sh   (Inhouse phase 3: first run against real images)
# RUN ON: Mac (backend on :8080, kubectl pointing at minikube in the Lima VM).
# For each engine it builds a tiny sample dump, sends it through INHOUSE > Import (the real API,
# ?workspace=inhouse), follows validate -> provision -> load -> verify, then drops the copy.
#   MySQL       : hand-written mysqldump-style .sql (includes a GRANT, CREATE DATABASE/USE and a
#                 DEFINER view, so the sanitiser's removals are tested too)
#   PostgreSQL  : hand-written pg_dump-style .sql (COPY FROM stdin, OWNER TO, GRANT)
#   MongoDB     : real mongodump --archive made in a throwaway PSMDB pod (also proves mongodump,
#                 mongorestore and mongosh are in the image)
#   Sybase ASE  : only when you pass a real ASE dump file:  ... smoke.sh /path/to/db.dmp
# Clean start: earlier smoke imports (customer "smoke") are dropped first. A failed import is LEFT
# in place for inspection (the next run drops it). Changes nothing outside namespace inhouse and
# customer "smoke". Prints no secrets. Output: logs/inhouse-smoke/<time>/ (+ clipboard).
# =============================================================================
set -Euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; OUT="$REPO/logs/inhouse-smoke/$TS"; mkdir -p "$OUT"; LOG="$OUT/smoke.log"
exec > >(tee "$LOG") 2>&1
API="${RUNSHORE_API:-http://localhost:8080}/api/v1/inhouse/imports"
NS=inhouse; CUST=smoke; APP=smoke
ASE_DUMP="${1:-}"
JOB_TIMEOUT=$((45*60))
run() { echo "+ $*"; "$@"; }
ask() { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
step() { echo; echo "=== $* ==="; }
setres() { printf -v "R_$1" '%s' "$2"; }   # bash 3.2 (macOS) has no associative arrays

# ---------------------------------------------------------------- helpers
q() { curl -s --max-time 30 "$@"; }
jobs_json() { q "$API?workspace=inhouse"; }
# smoke_ids: "<id> <name>" for every import of customer smoke
smoke_ids() { jobs_json | python3 -c 'import json,sys; [print(j["id"], j["name"]) for j in json.load(sys.stdin).get("imports",[]) if j.get("customer")=="smoke"]'; }
show_job() { python3 - "$1" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); j = d.get("import", {})
print(f"  status: {j.get('status')}   {j.get('message','')}")
for s in j.get("stages", []):
    print(f"  [{s['status']:>7}] {s['name']}")
    for c in s.get("checks") or []:
        print(f"            CHECK {c.get('status')} {c.get('text')}")
PY
}
job_field() { python3 -c "import json,sys; j=json.load(open(sys.argv[1])).get('import',{}); print(j.get(sys.argv[2],''))" "$1" "$2"; }
stage_line() { python3 -c "import json,sys; j=json.load(open(sys.argv[1])).get('import',{}); print(j.get('status',''), ' '.join(s['name']+'='+s['status'] for s in j.get('stages',[])))" "$1"; }

drop_id() { # drop_id <id> <name>
  echo "+ curl -X DELETE $API/$1?workspace=inhouse   ($2)"
  q -X DELETE "$API/$1?workspace=inhouse" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("  ", d.get("message") or d.get("error")); [print("    CHECK",c["status"],c["text"]) for c in d.get("checks") or []]'
}

# run_import <engine> <name> <source> <target> <file>
run_import() {
  local eng="$1" name="$2" src="$3" tgt="$4" file="$5" resp id f="$OUT/$2.job.json" last="" start now
  step "$eng: import $name ($src -> $tgt, $(wc -c < "$file" | tr -d ' ') bytes)"
  echo "+ curl -X POST $API?workspace=inhouse  customer=$CUST application=$APP name=$name engine=$eng source=$src target=$tgt file=@$(basename "$file")"
  resp="$(q -X POST "$API?workspace=inhouse" --form-string "customer=$CUST" --form-string "application=$APP" --form-string "name=$name" \
          --form-string "engine=$eng" --form-string "source=$src" --form-string "target=$tgt" -F "file=@$file")"
  id="$(printf '%s' "$resp" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("import",{}).get("id",""))' 2>/dev/null || true)"
  if [ -z "$id" ]; then echo "  refused: $resp"; setres $eng "FAIL (refused at upload)"; return; fi
  echo "  job $id queued; following it (checks every 10 s, at most $((JOB_TIMEOUT/60)) min)"
  start=$(date +%s)
  while :; do
    q "$API/$id?workspace=inhouse" > "$f"
    now="$(stage_line "$f")"; [ "$now" != "$last" ] && { echo "  $(date +%H:%M:%S) $now"; last="$now"; }
    case "$(job_field "$f" status)" in done|failed) break;; esac
    [ $(( $(date +%s) - start )) -gt $JOB_TIMEOUT ] && { echo "  gave up waiting"; break; }
    sleep 10
  done
  show_job "$f"
  python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("log",""))' "$f" > "$OUT/$name.import.log"
  if [ "$(job_field "$f" status)" = done ]; then
    setres $eng "OK"
    step "$eng: drop $name (clean up; workload must not keep running)"
    drop_id "$id" "$name"
  else
    setres $eng "FAIL ($(job_field "$f" message))"
    echo "  adapter log (last 40 lines; full log: $OUT/$name.import.log):"
    tail -40 "$OUT/$name.import.log" | sed 's/^/    | /'
    echo "+ kubectl get pods,pvc -n $NS -l runshore.io/database=$name"
    kubectl get pods,pvc -n "$NS" -l "runshore.io/database=$name" 2>&1 | sed 's/^/    /'
    echo "+ kubectl get events -n $NS --sort-by=.lastTimestamp | grep inh-$CUST-$name | tail -8"
    kubectl get events -n "$NS" --sort-by=.lastTimestamp 2>/dev/null | grep "inh-$CUST-$name" | tail -8 | sed 's/^/    /'
    echo "  (left in place for inspection; the next smoke run drops it)"
  fi
}

# ---------------------------------------------------------------- 1. pre-checks (read-only)
step "1. Pre-checks (read-only)"
echo "+ curl $API?workspace=inhouse"
jobs_json > "$OUT/before.json" && python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$OUT/before.json" 2>/dev/null \
  && echo "  backend answers: $(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["imports"]))' "$OUT/before.json") import(s)" \
  || { echo "  FAIL: the backend on :8080 is not answering. Start it with manage-stack.sh, then run this again."; pbcopy < "$LOG"; exit 1; }
echo "+ curl ${RUNSHORE_API:-http://localhost:8080}/api/v1/scope"
SCOPE="$(q "${RUNSHORE_API:-http://localhost:8080}/api/v1/scope" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("scope",{}).get("provider","?"), "("+d.get("environment","?")+")")' 2>/dev/null || echo unknown)"
echo "  RunShore scope: $SCOPE   <- the imports run in this scope's cluster"
run kubectl config current-context
echo "+ kubectl get --raw=/readyz"
kubectl --request-timeout=15s get --raw=/readyz >/dev/null 2>&1 && echo "  Kubernetes ready" \
  || { echo "  FAIL: Kubernetes is not answering (is the Lima VM / minikube up?)"; pbcopy < "$LOG"; exit 1; }
echo "+ minikube image ls | grep -E 'percona|postgres|sybase'"
minikube image ls 2>/dev/null | grep -E 'percona-server|postgres|sybase-ase' | sed 's/^/    /' || echo "    (none cached yet: images will be pulled on first use)"
if [ -n "$ASE_DUMP" ]; then [ -s "$ASE_DUMP" ] && echo "  ASE dump: $ASE_DUMP ($(du -h "$ASE_DUMP" | cut -f1))" || { echo "  FAIL: ASE dump $ASE_DUMP not found or empty"; pbcopy < "$LOG"; exit 1; }
else echo "  ASE: no dump given -> Sybase is skipped (pass a dump file as the first argument to include it)"; fi

echo
echo "Scope: $SCOPE. This will, in namespace $NS only (customer \"$CUST\"):"
echo "  - drop earlier smoke imports and their instances;"
echo "  - start a throwaway MongoDB pod to make a real archive, then delete it;"
echo "  - create one test instance per engine (MySQL 8.0, PostgreSQL 16, MongoDB 7.0$( [ -n "$ASE_DUMP" ] && echo ', ASE 16.1')), one at a time,"
echo "    and drop each one that passes. Images are pulled if not cached (can take minutes)."
ask "Go ahead?" || { echo "Stopped. Nothing changed."; pbcopy < "$LOG"; exit 0; }

# ---------------------------------------------------------------- 2. clean start
step "2. Clean start: earlier smoke imports"
ids="$(smoke_ids)"
if [ -n "$ids" ]; then while read -r id name; do
  # never pull resources from under an import that is still running: wait for it to end first
  w=0; while [ "$(q "$API/$id?workspace=inhouse" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("import",{}).get("status",""))' 2>/dev/null)" = running ]; do
    [ $w = 0 ] && echo "  $name ($id) is still importing (an earlier run); waiting for it to end (at most 15 min)"
    w=$((w+10)); [ $w -gt 900 ] && { echo "  FAIL: $name is still importing after 15 min. Run this again later."; pbcopy < "$LOG"; exit 1; }
    sleep 10
  done
  drop_id "$id" "$name"
done <<< "$ids"; else echo "  none"; fi
for n in smoke-mysql smoke-postgresql smoke-mongodb smoke-sybase smoke-mongogen; do
  echo "+ kubectl delete statefulset,service,pod,secret,pvc -n $NS -l runshore.io/owner=inhouse,runshore.io/database=$n --ignore-not-found"
  kubectl delete statefulset,service,pod,secret,pvc -n "$NS" -l "runshore.io/owner=inhouse,runshore.io/database=$n" --ignore-not-found 2>&1 | sed 's/^/    /'
done

# ---------------------------------------------------------------- 3. sample dumps
step "3. Sample dumps -> $OUT"
cat > "$OUT/smoke-mysql.sql" <<'SQL'
-- MySQL dump 10.13  Distrib 8.0.36, for Linux (x86_64)
--
-- Host: localhost    Database: smokeapp
-- ------------------------------------------------------
-- Server version	8.0.36

/*!40101 SET NAMES utf8mb4 */;
CREATE DATABASE /*!32312 IF NOT EXISTS*/ `smokeapp`;
USE `smokeapp`;
GRANT SELECT ON *.* TO 'someone'@'%';
DROP TABLE IF EXISTS `orders`;
CREATE TABLE `orders` (`id` int NOT NULL, `item` varchar(40) DEFAULT NULL, `qty` int DEFAULT NULL, PRIMARY KEY (`id`)) ENGINE=InnoDB;
INSERT INTO `orders` VALUES (1,'apple',3),(2,'pear',5),(3,'plum',7);
DROP TABLE IF EXISTS `customers`;
CREATE TABLE `customers` (`id` int NOT NULL, `name` varchar(40) DEFAULT NULL, PRIMARY KEY (`id`)) ENGINE=InnoDB;
INSERT INTO `customers` VALUES (1,'acme'),(2,'globex');
CREATE DEFINER=`root`@`localhost` VIEW `v_orders` AS SELECT `id`, `qty` FROM `orders`;
SQL
{ printf -- '--\n-- PostgreSQL database dump\n--\n\n-- Dumped from database version 16.4\n-- Dumped by pg_dump version 16.4\n\n'
  printf "SET statement_timeout = 0;\nSET client_encoding = 'UTF8';\n\n"
  printf 'CREATE TABLE public.orders (\n    id integer NOT NULL,\n    item text,\n    qty integer\n);\n\nALTER TABLE public.orders OWNER TO postgres;\n\n'
  printf 'CREATE TABLE public.customers (id integer PRIMARY KEY, name text);\n\n'
  printf 'COPY public.orders (id, item, qty) FROM stdin;\n1\tapple\t3\n2\tpear\t5\n3\tplum\t7\n\\.\n\n'
  printf "INSERT INTO public.customers VALUES (1, 'acme'), (2, 'globex');\n\n"
  printf 'ALTER TABLE ONLY public.orders\n    ADD CONSTRAINT orders_pkey PRIMARY KEY (id);\n\nGRANT SELECT ON TABLE public.orders TO PUBLIC;\n'
} > "$OUT/smoke-postgresql.sql"
echo "  smoke-mysql.sql ($(wc -c < "$OUT/smoke-mysql.sql" | tr -d ' ') bytes), smoke-postgresql.sql ($(wc -c < "$OUT/smoke-postgresql.sql" | tr -d ' ') bytes)"

MONGO_OK=1; GEN=inh-smoke-mongogen
echo "+ kubectl apply namespace $NS (label runshore.io/owner=inhouse)"
printf 'apiVersion: v1\nkind: Namespace\nmetadata: {name: %s, labels: {runshore.io/owner: inhouse}}\n' "$NS" | kubectl apply -f - 2>&1 | sed 's/^/    /'
run kubectl run "$GEN" -n "$NS" --image=percona/percona-server-mongodb:7.0 --image-pull-policy=IfNotPresent --restart=Never \
  --labels="runshore.io/owner=inhouse,runshore.io/database=smoke-mongogen" || MONGO_OK=0
[ $MONGO_OK = 1 ] && { run kubectl wait -n "$NS" --for=condition=Ready "pod/$GEN" --timeout=600s || MONGO_OK=0; }
if [ $MONGO_OK = 1 ]; then
  echo "+ kubectl exec $GEN -- command -v mongosh mongodump mongorestore"
  kubectl exec -n "$NS" "$GEN" -- bash -c 'for t in mongosh mongodump mongorestore; do printf "    %-13s " $t; command -v $t || echo MISSING; done'
  kubectl exec -n "$NS" "$GEN" -- bash -c 'command -v mongosh && command -v mongodump && command -v mongorestore' >/dev/null 2>&1 || MONGO_OK=0
fi
if [ $MONGO_OK = 1 ]; then
  echo "+ kubectl exec $GEN -- mongosh (wait for ping, then insert 3 orders + 2 customers into smokeapp)"
  for i in $(seq 1 30); do kubectl exec -n "$NS" "$GEN" -- mongosh --quiet --eval 'db.runCommand({ping:1}).ok' 2>/dev/null | grep -q 1 && break; sleep 2; done
  kubectl exec -n "$NS" "$GEN" -- mongosh --quiet --eval 'const d=db.getSiblingDB("smokeapp"); d.dropDatabase(); d.orders.insertMany([{_id:1,item:"apple",qty:3},{_id:2,item:"pear",qty:5},{_id:3,item:"plum",qty:7}]); d.customers.insertMany([{_id:1,name:"acme"},{_id:2,name:"globex"}]); print("    inserted: "+d.orders.countDocuments()+" orders, "+d.customers.countDocuments()+" customers")' || MONGO_OK=0
  echo "+ kubectl exec $GEN -- mongodump --archive --db=smokeapp > smoke-mongodb.archive"
  kubectl exec -n "$NS" "$GEN" -- mongodump --quiet --archive --db=smokeapp > "$OUT/smoke-mongodb.archive" || MONGO_OK=0
  magic="$(head -c 4 "$OUT/smoke-mongodb.archive" | od -An -tx1 | tr -d ' \n')"
  [ "$magic" = 6de29981 ] && echo "    archive OK ($(wc -c < "$OUT/smoke-mongodb.archive" | tr -d ' ') bytes)" || { echo "    archive header $magic is not a mongodump archive"; MONGO_OK=0; }
else
  kubectl describe pod -n "$NS" "$GEN" 2>/dev/null | sed -n '/^Events:/,$p' | tail -8 | sed 's/^/    /'
fi
run kubectl delete pod "$GEN" -n "$NS" --ignore-not-found --wait=false

# ---------------------------------------------------------------- 4. imports, one at a time
run_import mysql      smoke-mysql      8.0 8.0 "$OUT/smoke-mysql.sql"
run_import postgresql smoke-postgresql 16  16  "$OUT/smoke-postgresql.sql"
if [ $MONGO_OK = 1 ]; then run_import mongodb smoke-mongodb 7.0 7.0 "$OUT/smoke-mongodb.archive"
else setres mongodb "FAIL (could not make the sample archive: see step 3)"; fi
if [ -n "$ASE_DUMP" ]; then run_import sybase smoke-sybase 16.1 16.1 "$ASE_DUMP"
else setres sybase "SKIPPED (no ASE dump given)"; fi

# ---------------------------------------------------------------- 5. summary
step "5. Summary"
for e in mysql postgresql mongodb sybase; do v="R_$e"; printf '  %-11s %s\n' "$e" "${!v:-not run}"; done
echo "+ kubectl get statefulset,pod,pvc -n $NS -l runshore.io/owner=inhouse"
kubectl get statefulset,pod,pvc -n "$NS" -l runshore.io/owner=inhouse 2>&1 | sed 's/^/    /'
echo
echo "Output: $OUT"
pbcopy < "$LOG"; echo "(Output copied to clipboard.)"
