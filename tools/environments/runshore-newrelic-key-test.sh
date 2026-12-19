#!/usr/bin/env bash
# RunShore - test the New Relic account ID + insert key against New Relic (no secrets printed). Run on: Mac.
# Sends one test event (eventType RunShoreKeyTest) to the EU and US endpoints and shows the answers.
set -u
REPO="$HOME/runshore-v2"
SEC="$REPO/shared/secrets/runtime/secrets.env"
LOG="$REPO/logs/environments/newrelic-key-test-$(date +%Y%m%d-%H%M%S).log"
mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1

getv() { grep -E "^$1=" "$SEC" | tail -1 | cut -d= -f2- | sed -E 's/^["'\'']//; s/["'\'']$//'; }
kind() { case "$1" in
  NRII-*) echo "Insights insert key (NRII-)";;
  NRAK-*) echo "user API key (NRAK-)";;
  *NRAL)  echo "licence key (ends NRAL)";;
  "")     echo "empty";;
  *)      echo "unknown format (length ${#1})";; esac; }
fp() { printf '%s' "$1" | shasum -a 256 | cut -c1-8; }

echo "== 1. what ADMIN saved (secrets.env)"
echo "+ read NEW_RELIC_ACCOUNT_ID, NEW_RELIC_INSERT_KEY, NEW_RELIC_LICENSE_KEY from $SEC (values not shown)"
ACC="$(getv NEW_RELIC_ACCOUNT_ID)"; KEY="$(getv NEW_RELIC_INSERT_KEY)"; LIC="$(getv NEW_RELIC_LICENSE_KEY)"
echo "  account ID      : $ACC"
echo "  insert key      : $(kind "$KEY") $(case "$KEY" in NRII-*) echo "- correct";; *) echo "- WRONG: this field needs an Insights insert key (NRII-)";; esac)   fingerprint $(fp "$KEY")"
echo "  licence key     : $(kind "$LIC") $(case "$LIC" in *NRAL) echo "- correct";; *) echo "- check: expected a licence key";; esac)   fingerprint $(fp "$LIC")"
[ -n "$KEY" ] && [ "$KEY" = "$LIC" ] && echo "  NOTE: insert key and licence key are the SAME value"

echo
echo "== 2. what the collector in the cluster uses"
echo "+ kubectl -n newrelic get secret customer-spring-sybase-nridb-config -> plugin.json (values not shown)"
PJ="$(kubectl -n newrelic get secret customer-spring-sybase-nridb-config -o jsonpath='{.data.plugin\.json}' 2>/dev/null | base64 -d 2>/dev/null)"
CKEY="$(printf '%s' "$PJ" | python3 -c 'import json,sys;print(json.load(sys.stdin)["global"]["insights_mode"]["insights_insert_key"])' 2>/dev/null)"
CACC="$(printf '%s' "$PJ" | python3 -c 'import json,sys;print(json.load(sys.stdin)["global"]["account_id"])' 2>/dev/null)"
echo "  account ID      : $CACC"
echo "  insert key      : $(kind "$CKEY")   fingerprint $(fp "$CKEY")"
[ "$CKEY" = "$KEY" ] && echo "  same key as secrets.env" || echo "  DIFFERENT key from secrets.env"

echo
echo "== 3. send one test event with that key"
BODY='[{"eventType":"RunShoreKeyTest","source":"runshore-key-test"}]'
for ep in "EU https://insights-collector.eu01.nr-data.net" "US https://insights-collector.newrelic.com"; do
  set -- $ep
  echo "+ curl -X POST $2/v1/accounts/$CACC/events  -H X-Insert-Key:<hidden>   ($1)"
  printf '%s' "$BODY" | curl -sS -m 20 -o /tmp/nrkt.out -w "  HTTP %{http_code}" \
    -H "Content-Type: application/json" -H "X-Insert-Key: $CKEY" \
    --data-binary @- "$2/v1/accounts/$CACC/events"
  echo "   answer: $(head -c 300 /tmp/nrkt.out)"
done
rm -f /tmp/nrkt.out

echo
echo "== 4. Demo's Sybase collector, for comparison (if it is running)"
echo "+ kubectl get deploy -A | grep -i nri-db ; logs --since=30m | count 'Error posting'"
kubectl get deploy -A 2>/dev/null | grep -iE 'nri-?db|sybase' | grep -v customer- | while read ns name _; do
  n=$(kubectl -n "$ns" logs "deploy/$name" --since=30m 2>/dev/null | grep -c 'Error posting')
  ok=$(kubectl -n "$ns" logs "deploy/$name" --since=30m 2>/dev/null | grep -ciE 'posted|success.*insights|Inserted')
  echo "  $ns/$name: 'Error posting' x$n, success lines x$ok"
done

echo
echo "Reading the answer: HTTP 200 {\"success\":true} on EU = key and account are good."
echo "HTTP 403 on both = the key is not an insert key for this account. 200 on US only = the account is in the US region."
echo "Log: $LOG"
command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to clipboard)"
