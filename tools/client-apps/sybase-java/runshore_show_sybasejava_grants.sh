#!/usr/bin/env bash
###############################################################################
# runshore_show_sybasejava_grants.sh
# READ-ONLY. Shows exactly which object permissions runshore_app and
# runshore_workload hold in runshore_app (sysprotects, with readable action
# names, who granted them) plus sp_helprotect for both, through the
# application executor. Changes nothing. Output copied to the clipboard.
###############################################################################
set -Euo pipefail
REPO="${RUNSHORE_REPO:-$HOME/platforrm-db-ob-release_v1}"
APP="$REPO/tools/client-apps/sybase-java"
REPORT="$(mktemp)"; SQL="$(mktemp)"
trap 'rm -f "$SQL"; sleep 0.3; command -v pbcopy >/dev/null && pbcopy < "$REPORT" && echo "(report copied to clipboard)"' EXIT
exec > >(tee "$REPORT") 2>&1
cat > "$SQL" <<'EOF_SQL'
print '== object permissions: grantee | object | action | grant type | granted by'
go
select user_name(p.uid), object_name(p.id),
       case p.action when 193 then 'SELECT' when 195 then 'INSERT' when 196 then 'DELETE'
                     when 197 then 'UPDATE' when 151 then 'REFERENCES' when 224 then 'EXECUTE'
                     else 'action ' + convert(varchar(5), p.action) end,
       case p.protecttype when 0 then 'GRANT WITH GRANT' when 1 then 'GRANT' when 2 then 'REVOKE' end,
       user_name(p.grantor)
from sysprotects p
where p.uid in (user_id('runshore_app'), user_id('runshore_workload'))
order by 1, 2, 3
go
print '== sp_helprotect runshore_app'
go
exec sp_helprotect 'runshore_app'
go
EOF_SQL
echo "+ execute_sql.sh <read-only grants query>"
(cd "$REPO" && bash "$APP/execute_sql.sh" "$SQL" 2>&1) | grep -vE 'dbo +public '
echo "[DONE] read-only. Paste this report back."
