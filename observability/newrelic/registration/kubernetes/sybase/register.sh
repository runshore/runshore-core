#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../../" && pwd)"

ENV_DIR="${ROOT_DIR}/shared/env"

[ -f "${ENV_DIR}/platform.env" ] && source "${ENV_DIR}/platform.env"
[ -f "${ENV_DIR}/runtime.env" ] && source "${ENV_DIR}/runtime.env"
[ -f "${ENV_DIR}/newrelic.env" ] && source "${ENV_DIR}/newrelic.env"
[ -f "${ENV_DIR}/newrelic.local.env" ] && source "${ENV_DIR}/newrelic.local.env"

# >>> dbplat-newrelic-licence-shared >>>
# Same key lookup as every other New Relic REGISTER (ADMIN / setup first, never printed):
# observability/newrelic/lib/licence.sh. This collector also needs the account ID and insert
# key; they come from the same places, in the same order.
source "${ROOT_DIR}/observability/newrelic/lib/licence.sh"
dbplat_newrelic_licence || exit 1   # dbplat-newrelic-licence-shared
for _dbplat_v in NEW_RELIC_ACCOUNT_ID NEW_RELIC_INSERT_KEY; do
    _dbplat_nr_usable "${!_dbplat_v:-}" && continue
    for _dbplat_f in "${ROOT_DIR}/shared/secrets/runtime/secrets.env" \
                     "${ROOT_DIR}/shared/env/newrelic.local.env" \
                     "${ROOT_DIR}/shared/env/newrelic.env"; do
        if _dbplat_x="$(_dbplat_nr_from_file "${_dbplat_f}" "${_dbplat_v}")"; then
            printf -v "${_dbplat_v}" '%s' "${_dbplat_x}"
            export "${_dbplat_v}"
            break
        fi
    done
done
unset _dbplat_v _dbplat_f _dbplat_x
_dbplat_nr_usable "${NEW_RELIC_ACCOUNT_ID:-}" || { echo "[FAIL] New Relic account ID (NEW_RELIC_ACCOUNT_ID) is not set. Enter it in ADMIN or in setup, then try again."; exit 1; }
_dbplat_nr_usable "${NEW_RELIC_INSERT_KEY:-}" || { echo "[FAIL] New Relic insert key (NEW_RELIC_INSERT_KEY) is not set. Enter it in ADMIN or in setup, then try again."; exit 1; }
# <<< dbplat-newrelic-licence-shared <<<

SYBASE_NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
SYBASE_DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"
SYBASE_SERVICE="${SYBASE_SERVICE:-platform-sybase}"
SYBASE_SERVICE_PORT="${SYBASE_SERVICE_PORT:-5000}"
SYBASE_SECRET="${SYBASE_SECRET:-platform-sybase-credentials}"
SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_HOST="${SYBASE_HOST:-${SYBASE_SERVICE}.${SYBASE_NAMESPACE}.svc.cluster.local}"

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
NRI_DB_DEPLOYMENT="${NRI_DB_DEPLOYMENT:-newrelic-sybase-nridb}"
NRI_DB_IMAGE="${NRI_DB_IMAGE:-nri-db-sybase:local}"
NRI_DB_REF="docker.io/library/${NRI_DB_IMAGE}"   # the name K3s containerd gives this image (pod spec keeps ${NRI_DB_IMAGE})
NRI_DB_ENV_SECRET="${NRI_DB_ENV_SECRET:-newrelic-sybase-nridb-env}"
NRI_DB_CONFIG_SECRET="${NRI_DB_CONFIG_SECRET:-newrelic-sybase-nridb-config}"

SOURCE_BUILD_DIR="${ROOT_DIR}/observability/newrelic/registration/kubernetes/sybase/nri-db-build"

STATE_DIR="${ROOT_DIR}/runtime/state/newrelic-registration"

BUILD_DIR="${STATE_DIR}/nri-db-build"
DOCKERFILE="${BUILD_DIR}/Dockerfile"
QUERIES_FILE="${BUILD_DIR}/sybase-queries.json"
LOGGING_FILE="${BUILD_DIR}/logging.properties"

MONITOR_PASSWORD_FILE="${STATE_DIR}/newrelic-sybase-monitor-password"
ENCRYPTION_PASSWORD_FILE="${STATE_DIR}/newrelic-sybase-encryption-password"
PLUGIN_CONFIG_FILE="${STATE_DIR}/newrelic-sybase-plugin.json"
STATE_FILE="${STATE_DIR}/newrelic-sybase.json"

log() { printf '[newrelic:sybase] %s\n' "$*"; }
die() { printf '[newrelic:sybase] ERROR: %s\n' "$*" >&2; exit 1; }

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

cleanup() {
    rm -f \
        "${MONITOR_PASSWORD_FILE}.tmp" \
        "${ENCRYPTION_PASSWORD_FILE}.tmp" \
        "${PLUGIN_CONFIG_FILE}.tmp" \
        "${REG_CONF:-}"
}
trap cleanup EXIT

# RunShore containerd edition: Podman builds and tests the image, K3s containerd runs it (no Docker, no minikube).
REG_CONF="$(mktemp)"
printf 'unqualified-search-registries = ["docker.io"]\nshort-name-mode = "permissive"\n' > "${REG_CONF}"
podman_run() { sudo -n env CONTAINERS_REGISTRIES_CONF="${REG_CONF}" podman "$@"; }

require_command kubectl
require_command podman
require_command k3s
require_command sudo
require_command openssl
require_command python3
require_command grep

mkdir -p "${STATE_DIR}"

[[ -d "${SOURCE_BUILD_DIR}" ]] ||
    die "Missing New Relic nri-db build source: ${SOURCE_BUILD_DIR}"

rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"
cp "${SOURCE_BUILD_DIR}/Dockerfile" "${BUILD_DIR}/Dockerfile"
cp "${SOURCE_BUILD_DIR}/sybase-queries.json" "${BUILD_DIR}/sybase-queries.json"
cp "${SOURCE_BUILD_DIR}/logging.properties" "${BUILD_DIR}/logging.properties"

[[ -s "${DOCKERFILE}" ]] || die "Missing Dockerfile: ${DOCKERFILE}"
[[ -s "${QUERIES_FILE}" ]] || die "Missing Sybase query configuration: ${QUERIES_FILE}"
[[ -s "${LOGGING_FILE}" ]] || die "Missing logging.properties: ${LOGGING_FILE}"

grep -Eq \
    '^[[:space:]]*com\.newrelic\.infra\.db\.level[[:space:]]*=[[:space:]]*FINEST[[:space:]]*$' \
    "${LOGGING_FILE}" ||
    die "logging.properties does not contain active FINEST logging"

log "Repository logging configuration validated"

kubectl cluster-info >/dev/null 2>&1 ||
    die "kubectl cannot reach the current Kubernetes cluster"

log "Kubernetes context: $(kubectl config current-context)"

kubectl get deployment "${SYBASE_DEPLOYMENT}" -n "${SYBASE_NAMESPACE}" >/dev/null 2>&1 ||
    die "Sybase deployment does not exist"

kubectl get service "${SYBASE_SERVICE}" -n "${SYBASE_NAMESPACE}" >/dev/null 2>&1 ||
    die "Sybase service does not exist"

SYBASE_READY_REPLICAS="$(
    kubectl get deployment "${SYBASE_DEPLOYMENT}" \
        -n "${SYBASE_NAMESPACE}" \
        -o jsonpath='{.status.readyReplicas}'
)"
[[ "${SYBASE_READY_REPLICAS:-0}" == "1" ]] ||
    die "Sybase deployment is not ready"

SYBASE_POD="$(
    kubectl get pods \
        -n "${SYBASE_NAMESPACE}" \
        -l 'app.kubernetes.io/instance=platform-sybase' \
        -o jsonpath='{.items[0].metadata.name}'
)"
[[ -n "${SYBASE_POD}" ]] || die "Unable to locate running Sybase pod"

log "Sybase pod: ${SYBASE_POD}"

SYBASE_USER="$(
    kubectl get secret "${SYBASE_SECRET}" \
        -n "${SYBASE_NAMESPACE}" \
        -o jsonpath='{.data.username}' | base64 --decode
)"
SYBASE_PASSWORD="$(
    kubectl get secret "${SYBASE_SECRET}" \
        -n "${SYBASE_NAMESPACE}" \
        -o jsonpath='{.data.password}' | base64 --decode
)"

[[ -n "${SYBASE_USER}" ]] || die "Sybase username is empty"
[[ -n "${SYBASE_PASSWORD}" ]] || die "Sybase password is empty"

log "Validating Sybase ASE connectivity"

# FIX (confirmed live 2026-09-28): this used to run isql WITHOUT sourcing
# /opt/sap/SYBASE.sh, so $SYBASE was unset and isql died with "The context
# allocation routine failed when it tried to load localization files"
# (Cannot access file /home/sybase/config/objectid.dat). isql exited 0
# anyway, its output was discarded, and the query had no `go`, so this
# check could never fail. It now sources SYBASE.sh, sends `go`, and
# requires ASE to actually return the row.
CONNECTIVITY_OUTPUT="$(
    kubectl exec -n "${SYBASE_NAMESPACE}" "${SYBASE_POD}" -c sybase -- \
        env SYBASE_USER="${SYBASE_USER}" SYBASE_PASSWORD="${SYBASE_PASSWORD}" \
        SYBASE_SERVER="${SYBASE_SERVER}" sh -c '
            . /opt/sap/SYBASE.sh
            printf "select @@servername\ngo\n" |
            /opt/sap/OCS-16_1/bin/isql \
                -S"${SYBASE_SERVER}" \
                -U"${SYBASE_USER}" \
                -P"${SYBASE_PASSWORD}" \
                -w 1024
        ' 2>&1 || true
)"

grep -q "(1 row affected)" <<< "${CONNECTIVITY_OUTPUT}" ||
    die "Sybase ASE connectivity validation failed. isql output: ${CONNECTIVITY_OUTPUT}"

if [[ ! -s "${MONITOR_PASSWORD_FILE}" ]]; then
    umask 077
    openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 30 > "${MONITOR_PASSWORD_FILE}.tmp"
    printf '\n' >> "${MONITOR_PASSWORD_FILE}.tmp"
    mv "${MONITOR_PASSWORD_FILE}.tmp" "${MONITOR_PASSWORD_FILE}"
fi

if [[ ! -s "${ENCRYPTION_PASSWORD_FILE}" ]]; then
    umask 077
    openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 30 > "${ENCRYPTION_PASSWORD_FILE}.tmp"
    printf '\n' >> "${ENCRYPTION_PASSWORD_FILE}.tmp"
    mv "${ENCRYPTION_PASSWORD_FILE}.tmp" "${ENCRYPTION_PASSWORD_FILE}"
fi

MONITOR_PASSWORD="$(cat "${MONITOR_PASSWORD_FILE}")"
ENCRYPTION_PASSWORD="$(cat "${ENCRYPTION_PASSWORD_FILE}")"

log "Reconciling Sybase monitoring configuration"

kubectl exec -n "${SYBASE_NAMESPACE}" "${SYBASE_POD}" -c sybase -- \
    env \
        SYBASE_USER="${SYBASE_USER}" \
        SYBASE_PASSWORD="${SYBASE_PASSWORD}" \
        SYBASE_SERVER="${SYBASE_SERVER}" \
        NEWRELIC_PASSWORD="${MONITOR_PASSWORD}" \
    sh -c '
        # FIX (confirmed live 2026-09-28): source SYBASE.sh so the SYBASE
        # variable is set. Without it isql aborted before connecting
        # (context allocation routine failed, objectid.dat) and this whole
        # block silently did nothing. Sourced BEFORE set -u because
        # SYBASE.sh reads variables that may be unset.
        . /opt/sap/SYBASE.sh

        set -eu

        sql_file="/tmp/newrelic-sybase-reconcile.sql"
        output_file="/tmp/newrelic-sybase-reconcile.out"
        error_file="/tmp/newrelic-sybase-reconcile.err"

        cat > "${sql_file}" <<SQL
-- dbplat-sybase-stepb: idempotent -- create the login only if missing, else set its password;
-- grant mon_role only if missing (was: drop and re-add every run, which fails once newrelic is a user).
if not exists (select 1 from master..syslogins where name = "newrelic")
begin
    exec sp_addlogin "newrelic", "${NEWRELIC_PASSWORD}", "master"
end
else
begin
    alter login newrelic with password "${SYBASE_PASSWORD}" modify password "${NEWRELIC_PASSWORD}"
end
go
if not exists (select 1 from master..sysloginroles lr, master..syssrvroles r, master..syslogins l
               where lr.srid = r.srid and lr.suid = l.suid and l.name = "newrelic" and r.name = "mon_role")
begin
    exec sp_role "grant", "mon_role", "newrelic"
end
go
use master
go
if not exists (select 1 from sysusers where name = "newrelic")
begin
    exec sp_adduser "newrelic"
end
go
grant select on dbo.sysquerymetrics to newrelic
go
exec sp_configure "enable monitoring", 1
go
exec sp_configure "enable stmt cache monitoring", 1
go
exec sp_configure "statement statistics active", 1
go
exec sp_configure "execution time monitoring", 1
go
exec sp_configure "statement cache size", 100
go
exec sp_configure "per object statistics active", 1
go
exec sp_configure "object lockwait timing", 1
go
exec sp_configure "wait event timing", 1
go
SQL

        /opt/sap/OCS-16_1/bin/isql \
            -S"${SYBASE_SERVER}" \
            -U"${SYBASE_USER}" \
            -P"${SYBASE_PASSWORD}" \
            -i "${sql_file}" \
            -o "${output_file}" \
            -w 1024 2>"${error_file}" || true

        # isql exits 0 even when it fails to start or log in, so its exit
        # status proves nothing. Show everything it said, then fail only on
        # the signatures that mean never connected / never ran.
        cat "${output_file}" "${error_file}" 2>/dev/null || true

        if grep -Eq "context allocation routine failed|Cannot access file|Login failed|Unable to connect|ct_connect" \
            "${output_file}" "${error_file}" 2>/dev/null; then
            rm -f "${sql_file}" "${output_file}" "${error_file}"
            echo "isql could not start or log in -- monitoring configuration was NOT applied" >&2
            exit 1
        fi

        rm -f "${sql_file}" "${output_file}" "${error_file}"
    ' || die "Failed to reconcile Sybase monitoring configuration"

log "Sybase monitoring configuration reconciled"

JAR_DEST="${BUILD_DIR}/jconn42.jar"
kubectl exec -n "${SYBASE_NAMESPACE}" "${SYBASE_POD}" -c sybase -- \
    sh -c 'test -s /opt/sap/jConnect-16_1/classes/jconn42.jar && cat /opt/sap/jConnect-16_1/classes/jconn42.jar' \
    > "${JAR_DEST}.tmp" ||
    die "Unable to extract production jConnect driver"
mv "${JAR_DEST}.tmp" "${JAR_DEST}"
chmod 644 "${JAR_DEST}"

python3 - "${QUERIES_FILE}" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    queries = json.load(f)
if not isinstance(queries, list) or not queries:
    raise SystemExit("sybase-queries.json must contain a non-empty array")
required = {"name", "query", "type", "database", "provider"}
for i, item in enumerate(queries):
    if not isinstance(item, dict):
        raise SystemExit(f"query entry {i} is not an object")
    missing = required - item.keys()
    if missing:
        raise SystemExit(f"query entry {i} missing: {', '.join(sorted(missing))}")
    if item["provider"] != "SYBASE" or item["type"] != "metric":
        raise SystemExit(f"query entry {i} has invalid provider/type")
PY

log "Building ${NRI_DB_IMAGE}"

podman_run build \
    --file "${DOCKERFILE}" \
    --tag "${NRI_DB_REF}" \
    "${BUILD_DIR}"

log "Validating FINEST logging inside built image"

podman_run run --rm --entrypoint /bin/sh "${NRI_DB_REF}" -c '
    test -s /app/nri-db/config/logging.properties &&
    grep -Eq "^[[:space:]]*com\\.newrelic\\.infra\\.db\\.level[[:space:]]*=[[:space:]]*FINEST[[:space:]]*$" \
        /app/nri-db/config/logging.properties
' || die "Built image does not contain active FINEST logging"

podman_run run --rm --entrypoint /bin/sh "${NRI_DB_REF}" -c '
    test -x /app/nri-db/bin/nri-db &&
    test -x /app/nri-db/bin/encrypt-password &&
    test -s /app/nri-db/lib/jconn42.jar &&
    test -s /app/nri-db/config/input_sybase.json &&
    test -s /app/nri-db/config/logging.properties
' || die "Built image failed runtime validation"

log "Loading image into K3s containerd"
_IMG_DIR="$(mktemp -d)"
podman_run save -o "${_IMG_DIR}/nri-db.tar" "${NRI_DB_REF}" || die "Could not save the image with Podman"
sudo -n k3s ctr -n k8s.io images import "${_IMG_DIR}/nri-db.tar" >/dev/null || die "Image import into K3s containerd failed"
rm -rf "${_IMG_DIR}"

_IMGS="$(sudo -n k3s ctr -n k8s.io images ls -q)"
grep -Fq "${NRI_DB_REF}" <<<"${_IMGS}" ||
    die "Image was not loaded into K3s containerd"

log "Encrypting Sybase monitoring password"

# FIX: encrypt-password prints a banner line ("Encrypting password...")
# before the actual "ENC(...)" value on stdout -- confirmed live this
# was being captured whole and written into plugin.json as a single
# malformed password field. Now extracts only the ENC(...) line.
ENCRYPTED_PASSWORD="$(
    podman_run run --rm \
        -e "NRIDB_ENCRYPTION_PASSWORD=${ENCRYPTION_PASSWORD}" \
        "${NRI_DB_REF}" \
        /app/nri-db/bin/encrypt-password \
        "${MONITOR_PASSWORD}" |
        grep -E '^ENC\(.*\)$'
)"
[[ -n "${ENCRYPTED_PASSWORD}" ]] || die "Password encryption failed"

# FIX (confirmed live, two rounds): nri-db's config schema has MIXED
# field types, not uniform. Round 1 crash: "Integer cannot be cast to
# String" when both account_id and port were written as JSON integers --
# account_id must be a string. Round 2 crash (after converting both to
# strings): "String cannot be cast to Integer", occurring in
# InfraDbAgentFactory.createAgent immediately after account_id logged
# successfully -- confirmed port specifically must remain a genuine
# integer. account_id: string. port: integer. Not guessed -- both
# directions confirmed via the collector's own crash logs.
python3 - \
    "${PLUGIN_CONFIG_FILE}" \
    "${NEW_RELIC_ACCOUNT_ID}" \
    "${NEW_RELIC_INSERT_KEY}" \
    "${SYBASE_HOST}" \
    "${SYBASE_SERVICE_PORT}" \
    "${ENCRYPTED_PASSWORD}" <<'PY'
import json, sys
out, account_id, insert_key, host, port, password = sys.argv[1:]
config = {
    "global": {
        "account_id": account_id,
        "insights_mode": {
            "insights_insert_key": insert_key,
            "insights_data_center": "EU",
        },
        "data_center": "EU",
    },
    "agents": [{
        "name": "nri-db/sybase",
        "host": "platform-sybase.sybase.svc.cluster.local",
        "port": int(port),
        "username": "newrelic",
        "password": password,
        "inputfile": "/app/nri-db/config/input_sybase.json",
        "useSsl": False,
    }]
}
with open(out, "w", encoding="utf-8") as f:
    json.dump(config, f, indent=2)
    f.write("\n")
PY
chmod 600 "${PLUGIN_CONFIG_FILE}"

kubectl create namespace "${NEWRELIC_NAMESPACE}" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null

kubectl create secret generic "${NRI_DB_ENV_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --from-literal=NRIA_LICENSE_KEY="${NRIA_LICENSE_KEY}" \
    --from-literal=NRIDB_ENCRYPTION_PASSWORD="${ENCRYPTION_PASSWORD}" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null

kubectl create secret generic "${NRI_DB_CONFIG_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --from-file=plugin.json="${PLUGIN_CONFIG_FILE}" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null

cat <<EOF | kubectl apply -f -
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ${NRI_DB_DEPLOYMENT}
  namespace: ${NEWRELIC_NAMESPACE}
  labels:
    app.kubernetes.io/name: newrelic-nri-db
    app.kubernetes.io/instance: sybase
spec:
  replicas: 1
  strategy:
    type: Recreate
  selector:
    matchLabels:
      app.kubernetes.io/name: newrelic-nri-db
      app.kubernetes.io/instance: sybase
  template:
    metadata:
      labels:
        app.kubernetes.io/name: newrelic-nri-db
        app.kubernetes.io/instance: sybase
    spec:
      containers:
        - name: nri-db
          image: ${NRI_DB_IMAGE}
          imagePullPolicy: Never
          command:
            - /app/nri-db/bin/nri-db
          envFrom:
            - secretRef:
                name: ${NRI_DB_ENV_SECRET}
          volumeMounts:
            - name: plugin-config
              mountPath: /app/nri-db/config/plugin.json
              subPath: plugin.json
              readOnly: true
      volumes:
        - name: plugin-config
          secret:
            secretName: ${NRI_DB_CONFIG_SECRET}
EOF

log "Restarting New Relic Sybase collector to load updated plugin configuration"

kubectl rollout restart deployment "${NRI_DB_DEPLOYMENT}" \
    -n "${NEWRELIC_NAMESPACE}"

kubectl rollout status deployment "${NRI_DB_DEPLOYMENT}" \
    -n "${NEWRELIC_NAMESPACE}" --timeout=180s

NRI_DB_POD="$(
    kubectl get pods \
        -n "${NEWRELIC_NAMESPACE}" \
        -l 'app.kubernetes.io/name=newrelic-nri-db,app.kubernetes.io/instance=sybase' \
        -o jsonpath='{.items[0].metadata.name}'
)"
[[ -n "${NRI_DB_POD}" ]] || die "Unable to locate New Relic Sybase collector pod"

kubectl wait \
    --for=condition=Ready \
    "pod/${NRI_DB_POD}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --timeout=120s

kubectl exec -n "${NEWRELIC_NAMESPACE}" "${NRI_DB_POD}" -c nri-db -- \
    sh -c '
        test -s /app/nri-db/config/logging.properties &&
        grep -Eq "^[[:space:]]*com\\.newrelic\\.infra\\.db\\.level[[:space:]]*=[[:space:]]*FINEST[[:space:]]*$" \
            /app/nri-db/config/logging.properties
    ' || die "Running collector does not contain active FINEST logging"

cat > "${STATE_FILE}.tmp" <<EOF
{
  "resource": "newrelic:sybase",
  "scope": "kubernetes",
  "namespace": "${NEWRELIC_NAMESPACE}",
  "deployment": "${NRI_DB_DEPLOYMENT}",
  "image": "${NRI_DB_IMAGE}",
  "sybase_namespace": "${SYBASE_NAMESPACE}",
  "sybase_deployment": "${SYBASE_DEPLOYMENT}",
  "sybase_service": "${SYBASE_SERVICE}",
  "sybase_host": "${SYBASE_HOST}",
  "sybase_port": ${SYBASE_SERVICE_PORT},
  "monitoring_user": "newrelic",
  "collector_pod": "${NRI_DB_POD}",
  "logging_level": "FINEST"
}
EOF
chmod 600 "${STATE_FILE}.tmp"
mv "${STATE_FILE}.tmp" "${STATE_FILE}"

log "New Relic Sybase registration completed successfully"
