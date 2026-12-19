#!/bin/bash
# observability/splunk/sybase-splunk-integration/deploy/activity-collector.sh
# Runs as the sybase-activity-collector sidecar in the platform-sybase pod (Sybase image,
# so isql is available). Every SYBASE_ACTIVITY_INTERVAL seconds it reads ASE's monitoring
# (MDA) tables and appends one "key=value" line per table / server snapshot to
# /shared-logs/SYBASE_ACTIVITY.log; the Fluent Bit sidecar ships that file to Splunk as
# sourcetype sybase:ase:activity. Counters are cumulative (Splunk can compute deltas).
. /opt/sap/SYBASE.sh >/dev/null 2>&1
set -u
OUT=/shared-logs/SYBASE_ACTIVITY.log
INTERVAL="${SYBASE_ACTIVITY_INTERVAL:-30}"
DB="${SYBASE_ACTIVITY_DATABASE:-assessmentdb}"
ISQL=/opt/sap/OCS-16_1/bin/isql
# The image's /opt/sap/interfaces names the build host (sybase-image-builder); only the
# main container rewrites it at start. Use our own entry for this pod (same hostname and
# network as the main container). dbplat-sybase-activity-interfaces
IFILE=/tmp/dbplat-interfaces
printf '%s\n\tmaster tcp ether %s %s\n\tquery tcp ether %s %s\n\n' \
    "${SYBASE_SERVER}" "$(hostname)" "${SYBASE_PORT:-5000}" "$(hostname)" "${SYBASE_PORT:-5000}" > "${IFILE}"
run_sql() { "${ISQL}" -I "${IFILE}" -S"${SYBASE_SERVER}" -U"${SYBASE_USER}" -P"${SYBASE_PASSWORD}" -w 4000 -i "$1" 2>&1; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

echo "[INFO] Sybase activity collector: waiting for ASE ${SYBASE_SERVER}"
printf 'select 1\ngo\n' > /tmp/ping.sql
tries=0
while :; do
    ping_out="$(run_sql /tmp/ping.sql)"
    printf '%s\n' "${ping_out}" | grep -q '(1 row affected)' && break
    tries=$((tries + 1))
    # show why every minute (ASE still starting is normal for the first minute or two)
    [ $((tries % 12)) -eq 1 ] && printf '[INFO] ASE not answering yet: %s\n' "$(printf '%s' "${ping_out}" | tr '\n\t' '  ' | cut -c1-200)"
    sleep 5
done
echo "[INFO] ASE answered"

# Monitoring (MDA) must be on and the login needs mon_role; repeated at every start so it
# survives restarts. Errors such as "already granted" are harmless and ignored.
cat > /tmp/enable.sql <<SQL
use master
go
sp_role "grant", mon_role, ${SYBASE_USER}
go
sp_configure "enable monitoring", 1
go
sp_configure "per object statistics active", 1
go
sp_configure "object lockwait timing", 1
go
sp_configure "wait event timing", 1
go
SQL
run_sql /tmp/enable.sql >/tmp/enable.out 2>&1 || true
echo "$(now) kind=collector_start server=${SYBASE_SERVER} database=${DB} interval=${INTERVAL}" >> "${OUT}"
echo "[INFO] Sybase activity collector running: ${DB} every ${INTERVAL}s -> ${OUT}"

cat > /tmp/activity.sql <<SQL
set nocount on
go
select 'kind=table database=' + db_name(DBID) + ' table=' + isnull(ObjectName, object_name(ObjectID, DBID))
     + ' inserted=' + convert(varchar(20), RowsInserted) + ' updated=' + convert(varchar(20), RowsUpdated)
     + ' deleted=' + convert(varchar(20), RowsDeleted) + ' logical_reads=' + convert(varchar(20), LogicalReads)
     + ' physical_reads=' + convert(varchar(20), PhysicalReads) + ' operations=' + convert(varchar(20), Operations)
from master..monOpenObjectActivity
where DBID = db_id('${DB}') and IndexID in (0, 1)
go
select 'kind=server connections=' + convert(varchar(20), count(*))
     + ' active=' + convert(varchar(20), sum(case when cmd in ('AWAITING COMMAND', '') then 0 else 1 end))
     + ' blocked=' + convert(varchar(20), sum(case when blocked > 0 then 1 else 0 end))
from master..sysprocesses where suid > 0
go
select 'kind=server_state transactions=' + convert(varchar(20), Transactions)
     + ' deadlocks=' + convert(varchar(20), NumDeadlocks) + ' lock_waits=' + convert(varchar(20), LockWaits)
     + ' checkpoints=' + convert(varchar(20), CheckPoints)
from master..monState
go
SQL

while :; do
    ts="$(now)"
    run_sql /tmp/activity.sql |
        awk -v ts="${ts}" '
            /^[[:space:]]*kind=/ { sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, ""); print ts " " $0; next }
            /^Msg [0-9]+, Level/ { sub(/[[:space:]]+$/, ""); print ts " kind=collector_error " $0 }' >> "${OUT}"
    # keep the file small (Fluent Bit follows truncation)
    if [ "$(stat -c %s "${OUT}" 2>/dev/null || echo 0)" -gt 10485760 ]; then : > "${OUT}"; fi
    sleep "${INTERVAL}"
done
