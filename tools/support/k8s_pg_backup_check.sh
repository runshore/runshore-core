#!/usr/bin/env bash
# k8s_pg_backup_check.sh -- read-only. PostgreSQL PITR (Kubernetes) waits at
# "Trigger real backup". Shows what the backup is doing: its phase and error, WAL
# archiving health, the MinIO bucket target, and backup-related lines from the primary.
# Re-run it to watch progress. Saves ~/k8s-pg-backup.txt (+ clipboard).
set -u
M="${DBPLAT_MACHINE:-dbplat-linux}"; OUT="$HOME/k8s-pg-backup.txt"
docker inspect -f '{{.State.Running}}' "$M" 2>/dev/null | grep -q true || { echo "The Linux machine is not running."; exit 1; }
docker exec -i "$M" sh -s <<'IN' 2>&1 | perl -pe 's/((?:ACCESS_KEY|SECRET|password|token)[A-Za-z_]*["]?\s*[=:]\s*"?)[^\s",]{6,}/$1****/gi' | tee "$OUT"
set -u
NS=postgres; C=platform-postgres
echo "=== backups (newest last)"
kubectl get backup -n $NS --sort-by=.metadata.creationTimestamp -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,STARTED:.status.startedAt,STOPPED:.status.stoppedAt,ERROR:.status.error 2>&1 | tail -6
B=$(kubectl get backup -n $NS --sort-by=.metadata.creationTimestamp -o name 2>/dev/null | tail -1)
[ -n "$B" ] && { echo; echo "--- events for $B"; kubectl get events -n $NS --field-selector involvedObject.name="${B#*/}" 2>/dev/null | tail -6; }
echo
echo "=== cluster: phase, WAL archiving, first recoverability point"
kubectl get cluster $C -n $NS -o jsonpath='phase: {.status.phase}{"\n"}continuous archiving: {range .status.conditions[?(@.type=="ContinuousArchiving")]}{.status} {.reason} {.message}{end}{"\n"}last archived WAL: {.status.lastArchivedWAL} at {.status.lastArchivedWALTime}{"\n"}last failed WAL: {.status.lastFailedWAL} at {.status.lastFailedWALTime}{"\n"}first recoverability point: {.status.firstRecoverabilityPoint}{"\n"}' 2>&1
echo
echo "=== backup target (no keys)"
kubectl get cluster $C -n $NS -o jsonpath='destinationPath: {.spec.backup.barmanObjectStore.destinationPath}{"\n"}endpointURL: {.spec.backup.barmanObjectStore.endpointURL}{"\n"}' 2>&1
kubectl get pods -n $NS -l app=minio -o wide 2>/dev/null; kubectl get pods -n $NS 2>/dev/null | grep -i minio
echo
echo "=== backup / archive lines from the primary (last 10 min)"
P=$(kubectl get cluster $C -n $NS -o jsonpath='{.status.currentPrimary}')
kubectl logs -n $NS "$P" -c postgres --since=10m 2>/dev/null | grep -iE 'barman|backup|wal-archive|archive_command|s3|minio|error' | grep -v '"logger":"pgaudit"' | tail -15 | cut -c1-300
IN
command -v pbcopy >/dev/null 2>&1 && pbcopy < "$OUT" && echo "(copied to clipboard -- paste it here)"
