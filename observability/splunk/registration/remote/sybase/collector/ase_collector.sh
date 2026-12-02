#!/usr/bin/env bash
# RunShore ASE collector (runshore-cdb-splunk): every 60 s, read ASE's MDA tables with tsql and send
# every numeric column as a Splunk metric (HEC multi-metric event). Read-only; mon_role is enough.
set -u
q() { printf '%s\ngo\n' "$1" | TDSVER=5.0 tsql -H "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -P "$DB_PASSWORD" -o fq -t '|' 2>/dev/null | grep -v '^\s*$'; }
add() {  # add <prefix> <sql>: header line, then one row; numeric columns become metrics
  local out hdr row; out="$(q "$2")"; hdr="$(printf '%s\n' "$out" | sed -n 1p)"; row="$(printf '%s\n' "$out" | sed -n 2p)"
  [ -n "$row" ] || return 1
  F="$F$(awk -v p="$1" -v h="$hdr" -v r="$row" 'BEGIN{n=split(h,H,"|");split(r,V,"|");for(i=1;i<=n;i++){gsub(/ /,"",H[i]);gsub(/ /,"",V[i]);if(V[i]~/^-?[0-9]+(\.[0-9]+)?$/&&H[i]!="")printf ",\"metric_name:ase.%s.%s\":%s",p,tolower(H[i]),V[i]}}')"
}
while true; do
  F=""; UP=0
  add sessions "select count(*) as connections from master..sysprocesses where suid > 0" && UP=1
  add state "select * from master..monState"
  add engine "select sum(UserCPUTime) as user_cpu, sum(SystemCPUTime) as system_cpu, sum(IdleCPUTime) as idle_cpu from master..monEngine"
  add cache "select sum(CacheSearches) as cache_searches, sum(LogicalReads) as logical_reads, sum(PhysicalReads) as physical_reads from master..monDataCache"
  EVENT="{\"time\":$(date +%s),\"event\":\"metric\",\"source\":\"runshore\",\"sourcetype\":\"runshore:metrics\",\"index\":\"$SPLUNK_INDEX\",\"fields\":{\"runshore_owner\":\"$RS_OWNER\",\"runshore_customer\":\"$RS_CUSTOMER\",\"runshore_database\":\"$RS_DATABASE\",\"runshore_engine\":\"sybase\",\"metric_name:ase.up\":$UP$F}}"
  code="$(curl -sk -o /dev/null -w '%{http_code}' -H "Authorization: Splunk $SPLUNK_HEC_TOKEN" -d "$EVENT" "$SPLUNK_HEC")"
  echo "$(date -u +%FT%TZ) up=$UP metrics=$(printf '%s' "$F" | grep -o 'metric_name' | wc -l) hec=$code"
  sleep 60
done
