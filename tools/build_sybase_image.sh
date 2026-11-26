cd "$(git rev-parse --show-toplevel)" && \
set -euo pipefail

IMAGE="sybase-ase-installed:latest"
STANDARD="sybase-ase-installed:standard"
MDA="sybase-ase-installed:mda"
BUILDER="sybase-ase-mda-image-builder"

printf '\n===== VERIFY CURRENT IMAGE =====\n'
docker image inspect "$IMAGE" >/dev/null
echo "[PASS] $IMAGE exists"

printf '\n===== PRESERVE CURRENT IMAGE =====\n'
docker tag "$IMAGE" "$STANDARD"
echo "[PASS] Preserved as $STANDARD"

printf '\n===== CREATE MDA VARIANT BUILDER =====\n'
docker rm -f "$BUILDER" >/dev/null 2>&1 || true
docker run -d \
  --name "$BUILDER" \
  "$IMAGE" \
  sleep infinity >/dev/null

printf '\n===== VERIFY ASE CONFIGURATION =====\n'
docker exec "$BUILDER" bash -c '
CFG=/opt/sap/ASE-16_1/SYBASE.cfg
test -f "$CFG"
echo "[PASS] $CFG exists"

for setting in \
  "enable monitoring" \
  "enable stmt cache monitoring" \
  "execution time monitoring" \
  "statement cache size" \
  "per object statistics active" \
  "object lockwait timing" \
  "wait event timing"
do
  grep -Eq "^[[:space:]]*$setting[[:space:]]*=" "$CFG"
  echo "[PASS] Found: $setting"
done
'

printf '\n===== APPLY MDA SETTINGS TO VARIANT =====\n'
docker exec "$BUILDER" bash -c '
set -euo pipefail
CFG=/opt/sap/ASE-16_1/SYBASE.cfg

replace_cfg() {
  local parameter="$1"
  local value="$2"

  count="$(grep -Ec "^[[:space:]]*${parameter}[[:space:]]*=" "$CFG")"

  if [ "$count" -ne 1 ]; then
    echo "[FAIL] Expected exactly one $parameter entry; found $count"
    exit 1
  fi

  sed -i -E "s|^([[:space:]]*${parameter}[[:space:]]*=).*|\1 ${value}|" "$CFG"
}

replace_cfg "enable monitoring" "1"
replace_cfg "enable stmt cache monitoring" "1"
replace_cfg "execution time monitoring" "1"
replace_cfg "statement cache size" "100"
replace_cfg "per object statistics active" "1"
replace_cfg "object lockwait timing" "1"
replace_cfg "wait event timing" "1"

echo "[PASS] MDA settings applied"
'

printf '\n===== VERIFY MDA IMAGE CONFIGURATION =====\n'
docker exec "$BUILDER" bash -c '
CFG=/opt/sap/ASE-16_1/SYBASE.cfg
grep -E \
  "^[[:space:]]*(enable monitoring|enable stmt cache monitoring|execution time monitoring|statement cache size|per object statistics active|object lockwait timing|wait event timing)[[:space:]]*=" \
  "$CFG"
'

printf '\n===== COMMIT MDA IMAGE =====\n'
docker rm -f "$MDA" >/dev/null 2>&1 || true

docker commit \
  --change "USER root" \
  --change "WORKDIR /opt/sap" \
  --change "EXPOSE 5000" \
  --change "EXPOSE 5001" \
  "$BUILDER" \
  "$MDA" >/dev/null

docker image inspect "$MDA" >/dev/null
echo "[PASS] Created $MDA"

printf '\n===== REMOVE TEMPORARY BUILDER =====\n'
docker rm -f "$BUILDER" >/dev/null

printf '\n===== FINAL IMAGES =====\n'
docker image inspect "$STANDARD" "$MDA" \
  --format '{{.RepoTags}}  {{.Id}}  {{.Size}}'

printf '\n===== COMPLETE =====\n'
echo "Standard : $STANDARD"
echo "MDA      : $MDA"


cd "$(git rev-parse --show-toplevel)" && \
set -Eeuo pipefail && \
MONITOR_PASSWORD="$(cat db-platform/sybase/runtime/state/newrelic-registration/newrelic-sybase-monitor-password)" && \
TEST_CONTAINER="sybase-ase-mda-finalizer" && \
docker rm -f "${TEST_CONTAINER}" >/dev/null 2>&1 || true && \
docker run -d \
  --name "${TEST_CONTAINER}" \
  --hostname sybase-image-builder \
  sybase-ase-installed:mda \
  /opt/sap/ASE-16_1/install/RUN_SYBASE >/tmp/sybase-run.log 2>&1 && \
echo "[INFO] Waiting for ASE..." && \
for i in $(seq 1 60); do \
  if docker exec "${TEST_CONTAINER}" \
    /opt/sap/OCS-16_0/bin/isql -Usa -P"${MONITOR_PASSWORD}" -SSYBASE \
    -b -Q "select @@servername go" >/dev/null 2>&1; then \
    break; \
  fi; \
  sleep 2; \
done && \
docker exec "${TEST_CONTAINER}" bash -c \
  "printf '%s\n' \
  'use master' \
  'go' \
  'if exists (select 1 from master..syslogins where name = \"newrelic\")' \
  'begin' \
  '    exec sp_droplogin newrelic' \
  'end' \
  'go' \
  'exec sp_addlogin newrelic, \"${MONITOR_PASSWORD}\", master' \
  'go' \
  'exec sp_role \"grant\", mon_role, newrelic' \
  'go' \
  'if not exists (select 1 from master..sysusers where name = \"newrelic\")' \
  'begin' \
  '    exec sp_adduser newrelic' \
  'end' \
  'go' \
  'grant select on dbo.sysquerymetrics to newrelic' \
  'go' \
  'select name, status from master..syslogins where name = \"newrelic\"' \
  'go' \
  'sp_displayroles newrelic' \
  'go' \
  'select count(*) from master..monState' \
  'go' \
  'exit' | \
  /opt/sap/OCS-16_0/bin/isql -Usa -P\"${MONITOR_PASSWORD}\" -SSYBASE" && \
echo "[PASS] New Relic ASE login and MDA permissions configured." && \
docker stop "${TEST_CONTAINER}" >/dev/null && \
docker commit \
  --change 'USER root' \
  --change 'WORKDIR /opt/sap' \
  --change 'EXPOSE 5000' \
  --change 'EXPOSE 5001' \
  "${TEST_CONTAINER}" \
  sybase-ase-installed:mda >/dev/null && \
docker rm "${TEST_CONTAINER}" >/dev/null && \
unset MONITOR_PASSWORD && \
echo "[PASS] sybase-ase-installed:mda now contains the New Relic ASE identity." && \
docker image inspect sybase-ase-installed:mda \
  --format 'Image={{index .RepoTags 0}} ID={{.Id}} Size={{.Size}}'

