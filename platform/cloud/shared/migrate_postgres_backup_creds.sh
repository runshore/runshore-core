#!/usr/bin/env bash
###############################################################################
# platform/cloud/shared/migrate_postgres_backup_creds.sh
# PostgreSQL's backup credentials are created by the platform and live in
# shared/secrets/runtime/postgres_secrets.env -- like MySQL (mysql_secrets.env)
# and MongoDB (mongodb_secrets.env). The ADMIN store (secrets.env) holds only
# what the client enters. Older versions wrote them into ADMIN; this moves them:
#   POSTGRES_BACKUP_BUCKET, POSTGRES_AZURE_STORAGE_ACCOUNT/_KEY,
#   POSTGRES_GCP_KEY_FILE, POSTGRES_GCP_BACKUP_BUCKET, and the AWS key pair
#   when it belongs to the backup user postgres-backup-svc (it had replaced
#   the client's own AWS deploy key).
# Run by every setup_postgres_backup_creds*.sh. Idempotent. Never prints values.
###############################################################################
set -uo pipefail
_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
ADMIN="${DBPLAT_SECRETS_FILE:-${_root}/shared/secrets/runtime/secrets.env}"
PG="${DBPLAT_PG_SECRETS_FILE:-${_root}/shared/secrets/runtime/postgres_secrets.env}"
[[ -f "${ADMIN}" ]] || exit 0

_val() { sed -n "s/^$1=//p" "${ADMIN}" | tail -1 | sed "s/^[\"']//; s/[\"']\$//"; }

move=(POSTGRES_BACKUP_BUCKET POSTGRES_AZURE_STORAGE_ACCOUNT POSTGRES_AZURE_STORAGE_KEY
      POSTGRES_GCP_KEY_FILE POSTGRES_GCP_BACKUP_BUCKET)
kid="$(_val AWS_ACCESS_KEY_ID)"; sec="$(_val AWS_SECRET_ACCESS_KEY)"
if [[ -n "${kid}" && -n "${sec}" ]] && command -v aws >/dev/null 2>&1; then
    arn="$(env -u AWS_PROFILE -u AWS_SESSION_TOKEN AWS_ACCESS_KEY_ID="${kid}" AWS_SECRET_ACCESS_KEY="${sec}" \
        aws sts get-caller-identity --query Arn --output text 2>/dev/null)" || arn=""
    if [[ "${arn}" == *":user/postgres-backup-svc" ]]; then
        move+=(AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY)
        echo "[MIGRATE] The AWS key in ADMIN belonged to PostgreSQL's backup user (postgres-backup-svc);"
        echo "          moved to postgres_secrets.env. Enter your own AWS deploy key in ADMIN."
    fi
fi

python3 - "${ADMIN}" "${PG}" "${move[@]}" <<'PY'
import os, sys
admin, pg, keys = sys.argv[1], sys.argv[2], sys.argv[3:]

def parse(path):
    out = {}
    if os.path.exists(path):
        for line in open(path):
            s = line.strip()
            if s.startswith("export "):
                s = s[7:]
            k, sep, v = s.partition("=")
            if sep and not s.startswith("#"):
                out[k.strip()] = v.strip()
    return out

a, p = parse(admin), parse(pg)
moved = [k for k in keys if k in a]
if not moved:
    sys.exit(0)
add = [k for k in moved if k not in p]
if add:
    os.makedirs(os.path.dirname(pg), exist_ok=True)
    with open(pg, "a") as f:
        f.write("# moved from the ADMIN store by migrate_postgres_backup_creds.sh\n")
        for k in add:
            f.write("%s=%s\n" % (k, a[k]))
    os.chmod(pg, 0o600)
keep = []
for line in open(admin):
    s = line.strip()
    if s.startswith("export "):
        s = s[7:]
    if s.partition("=")[0].strip() in moved and "=" in s and not s.startswith("#"):
        continue
    keep.append(line)
with open(admin, "w") as f:
    f.writelines(keep)
os.chmod(admin, 0o600)
print("[MIGRATE] moved out of ADMIN into postgres_secrets.env: " + ", ".join(moved))
PY
