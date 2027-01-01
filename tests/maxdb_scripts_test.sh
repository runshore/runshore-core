#!/usr/bin/env bash
###############################################################################
# tests/maxdb_scripts_test.sh
#
# Runs the MaxDB scripts against stand-ins for kubectl, k3s, sudo, podman and
# SAP's dbmcli. It proves the logic of the scripts (order, idempotency, refusals,
# no password printed). It does NOT prove that real MaxDB installs or runs.
# Works on a temporary copy, so it changes nothing in the repository or cluster.
###############################################################################
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
mkdir -p "${T}/repo/db-platform" "${T}/repo/shared" "${T}/repo/platform" "${T}/bin" "${T}/state"
cp -R "${ROOT}/db-platform/maxdb" "${T}/repo/db-platform/"
cp -R "${ROOT}/shared/env" "${ROOT}/shared/config" "${ROOT}/shared/lib" "${T}/repo/shared/"
rm -rf "${T}/repo/db-platform/maxdb/runtime"
M="${T}/repo/db-platform/maxdb"
FAILS=0
# FAKE_STATE, not STATE: the scripts under test have a variable called STATE.
export FAKE_STATE="${T}/state" DBPLAT_OS=Linux

check()   # check <description> <expected exit code> <text that must appear> <command...>
{
    local name="$1" want="$2" text="$3" rc=0
    shift 3
    OUT="$("$@" 2>&1 </dev/null)" || rc=$?
    if [[ "${rc}" == "${want}" ]] && grep -qF -- "${text}" <<<"${OUT}"; then
        echo "[PASS] ${name}"
    else
        echo "[FAIL] ${name} (exit ${rc}, wanted ${want} and \"${text}\")"
        tail -15 <<<"${OUT}" | sed 's/^/       /'
        FAILS=$((FAILS + 1))
    fi
}
ok() { if "${@:2}"; then echo "[PASS] $1"; else echo "[FAIL] $1"; FAILS=$((FAILS + 1)); fi; }

###############################################################################
# Stand-ins
###############################################################################
cat > "${T}/bin/kubectl" <<'S'
#!/usr/bin/env bash
if [[ "$1" == "config" ]]; then echo k3s; echo database-assessment-platform-eks; exit 0; fi
[[ "$1" == "--context" && "$2" == "k3s" ]] || { echo "WRONG CONTEXT: $*" >> "${FAKE_STATE}/wrong"; exit 9; }
shift 2
echo "$*" >> "${FAKE_STATE}/calls"
all="$*"
case "${all}" in
    cluster-info*) ;;
    "get nodes"*) ;;
    "get namespace"*) [[ -e "${FAKE_STATE}/ns" ]] ;;
    "create namespace"*) touch "${FAKE_STATE}/ns" ;;
    "delete namespace"*) rm -f "${FAKE_STATE}/ns" "${FAKE_STATE}/secret" ;;
    "get secret"*go-template*) printf 'dbm-password\ndbm-username\npassword\nusername\n' ;;
    "get secret"*) [[ -e "${FAKE_STATE}/secret" ]] ;;
    *--dry-run=client*) cat >/dev/null ;;
    apply*) in="$(cat)"
        if grep -q 'kind: Secret' <<<"${in}"; then printf '%s\n' "${in}" > "${FAKE_STATE}/secret"; else printf '%s\n' "${in}" > "${FAKE_STATE}/manifest"; fi
        echo "applied" ;;
    *readyReplicas*|*availableReplicas*) echo 1 ;;
    "get endpoints"*) echo 10.42.0.9 ;;
    "get pvc"*phase*) echo Bound ;;
    "get pods"*jsonpath*) echo platform-maxdb-abc ;;
    exec*db_state*) printf 'OK\nState\n%s\nLog Full = 1\nDatabase Full = 5\n' "$(cat "${FAKE_STATE}/dbstate" 2>/dev/null || echo ONLINE)" ;;
    exec*HOTEL.CUSTOMER*) [[ -e "${FAKE_STATE}/sqlerror" ]] && exit 1; echo 4495 ;;
    exec*) echo 1 ;;
esac
S
cat > "${T}/bin/sudo" <<'S'
#!/usr/bin/env bash
[[ "$1" == "-n" ]] && shift
exec "$@"
S
cat > "${T}/bin/k3s" <<'S'
#!/usr/bin/env bash
case "$*" in
    *"images ls"*) cat "${FAKE_STATE}/images" 2>/dev/null; exit 0 ;;
    *"images import"*) echo "localhost/runshore-maxdb:latest" > "${FAKE_STATE}/images" ;;
esac
S
cat > "${T}/bin/podman" <<'S'
#!/usr/bin/env bash
echo "$*" >> "${FAKE_STATE}/podman"
if [[ "$1" == save ]]; then while [[ $# -gt 0 ]]; do [[ "$1" == --output ]] && echo image > "$2"; shift; done; fi
exit 0
S
cat > "${T}/bin/uname" <<'S'
#!/usr/bin/env bash
[[ "$1" == "-m" ]] && { echo "${FAKE_ARCH:-x86_64}"; exit 0; }
exec /usr/bin/uname "$@"
S
chmod +x "${T}"/bin/*
export PATH="${T}/bin:${PATH}"

###############################################################################
echo "== image/build.sh"
###############################################################################
B=(bash "${M}/image/build.sh")
check "no package: explains where to get it" 1 "developers.sap.com" "${B[@]}"
mkdir -p "${T}/repo/software/maxdb/media" "${T}/pkg/maxdb-all"
echo '#!/bin/sh' > "${T}/pkg/maxdb-all/SDBINST"
touch "${T}/repo/software/maxdb/media/X.SAR"
check "a .SAR file: explains SAPCAR" 1 "SAPCAR" "${B[@]}"
tar -czf "${T}/repo/software/maxdb/media/maxdb.tgz" -C "${T}/pkg" maxdb-all
check "licence not accepted: refuses" 1 "not accepted" "${B[@]}"
ok "nothing built or installed before acceptance" bash -c '! grep -qE "^(build|run|exec|commit)" "$1"' _ "${FAKE_STATE}/podman"
check "wrong processor: refuses" 1 "x86_64" env FAKE_ARCH=aarch64 "${B[@]}"
check "accepted: builds and saves the image" 0 "[PASS] Archive" env MAXDB_ACCEPT_LICENSE=Y "${B[@]}"
ok "the installer did run after acceptance" grep -qF "./SDBINST -b" "${FAKE_STATE}/podman"
ok "archive written" test -s "${T}/repo/software/maxdb/images/runshore-maxdb.tar"
tgz="${T}/repo/software/maxdb/media/maxdb.tgz"
sum="$(sha256sum "${tgz}" | cut -d' ' -f1)"
check "right checksum: accepted" 0 "Checksum matches" env MAXDB_ACCEPT_LICENSE=Y MAXDB_SHA256="${sum}" "${B[@]}"
check "wrong checksum: refuses" 1 "does not match MAXDB_SHA256" env MAXDB_ACCEPT_LICENSE=Y MAXDB_SHA256=abc123 "${B[@]}"
(cd "${T}/pkg" && python3 -m zipfile -c "${T}/maxdb.zip" maxdb-all)
check "a .zip package: accepted" 0 "[PASS] Archive" env MAXDB_ACCEPT_LICENSE=Y MAXDB_MEDIA="${T}/maxdb.zip" "${B[@]}"
python3 -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1],"w").writestr("../SDBINST","x")' "${T}/evil.zip"
check "a .zip with unsafe paths: refuses" 1 "unsafe paths" env MAXDB_ACCEPT_LICENSE=Y MAXDB_MEDIA="${T}/evil.zip" "${B[@]}"
# -P keeps the "../" in the names; it works with both GNU tar (Linux) and bsdtar (macOS).
tar -P -czf "${T}/evil.tgz" -C "${T}/pkg/maxdb-all" ../maxdb-all
ok "test archive really has an unsafe path" bash -c 'tar -tf "$1" 2>/dev/null | grep -q "^\.\./"' _ "${T}/evil.tgz"
check "archive with unsafe paths: refuses" 1 "unsafe paths" env MAXDB_ACCEPT_LICENSE=Y MAXDB_MEDIA="${T}/evil.tgz" "${B[@]}"

###############################################################################
echo "== deploy.sh, validate.sh, destroy.sh"
###############################################################################
K="${M}/deploy/kubernetes"
for s in deploy validate destroy; do
    check "${s}: refuses a cloud scope" 1 "local Kubernetes only" env SCOPE=aws bash "${K}/${s}.sh"
done
ok "no cluster command was sent for a cloud scope" test ! -s "${FAKE_STATE}/calls"
check "validate before deploy: says so" 1 "Deploy MaxDB first" bash "${K}/validate.sh"
check "bad database name: refuses" 1 "MAXDB_DATABASE" env MAXDB_DATABASE='x;y' bash "${K}/deploy.sh"
mv "${T}/repo/software/maxdb/images/runshore-maxdb.tar" "${T}/keep.tar"
check "deploy without an image: explains the build" 1 "image/build.sh" bash "${K}/deploy.sh"
mv "${T}/keep.tar" "${T}/repo/software/maxdb/images/runshore-maxdb.tar"
check "deploy" 0 "platform converged" bash "${K}/deploy.sh"
first="${OUT}"
ok "manifest has no placeholder left" bash -c '! grep -q "__MAXDB" "$1"' _ "${FAKE_STATE}/manifest"
leak=0
for key in dbm-password password; do
    value="$(sed -n "s/^  ${key}: //p" "${FAKE_STATE}/secret" | base64 -d)"
    [[ "${value}" =~ ^R[A-Z0-9]{15}$ ]] || leak=1
    grep -qF "${value}" <<<"${first}" && leak=1
    grep -rqF "${value}" "${M}/runtime" "${FAKE_STATE}/calls" && leak=1
done
ok "passwords: strong, never printed, logged or passed as arguments" test "${leak}" = 0
before="$(cksum < "${FAKE_STATE}/secret")"
check "second deploy: converges again" 0 "kept unchanged" bash "${K}/deploy.sh"
ok "second deploy keeps the same Secret" test "${before}" = "$(cksum < "${FAKE_STATE}/secret")"
check "validate" 0 "VALIDATION PASSED" bash "${K}/validate.sh"
echo OFFLINE > "${FAKE_STATE}/dbstate"
check "validate reports a stopped database" 1 "not ONLINE" bash "${K}/validate.sh"
rm -f "${FAKE_STATE}/dbstate"
touch "${FAKE_STATE}/sqlerror"
check "validate reports failing SQL" 1 "cannot be read" bash "${K}/validate.sh"
rm -f "${FAKE_STATE}/sqlerror"
check "destroy" 0 "DESTROY COMPLETE" bash "${K}/destroy.sh"
check "second destroy: nothing to do" 0 "Nothing to destroy" bash "${K}/destroy.sh"
ok "every command stayed on the local context" test ! -e "${FAKE_STATE}/wrong"

###############################################################################
echo "== image/entrypoint.sh"
###############################################################################
P="${T}/pod"
mkdir -p "${P}/install/bin" "${P}/gp/bin" "${P}/home" "${P}/seed"
echo data > "${P}/seed/file"
tar -cf "${P}/seed.tar" -C "${P}/seed" file
cat > "${P}/gp/bin/sdbgloballistener" <<'S'
#!/usr/bin/env bash
echo "listener $*" >> "${FAKE_STATE}/pod"
S
cat > "${P}/install/bin/dbmcli" <<'S'
#!/usr/bin/env bash
if [[ "$1" == "-i" ]]; then
    echo create >> "${FAKE_STATE}/pod"
    sed 's/^/>/; a OK' "$2"
    if [[ -e "${FAKE_STATE}/create-fails" ]]; then echo ERR; echo "-24964,ERR_EXECUTE"; else echo ONLINE > "${FAKE_STATE}/poddb"; fi
    exit 0
fi
case "$5" in
    db_state) echo OK; echo State; cat "${FAKE_STATE}/poddb" ;;
    db_online) echo online >> "${FAKE_STATE}/pod"; echo ONLINE > "${FAKE_STATE}/poddb"; echo OK ;;
    db_offline) echo offline >> "${FAKE_STATE}/pod"; echo OFFLINE > "${FAKE_STATE}/poddb"; echo OK ;;
esac
S
# Like the real sqlcli: exit code 0 even when the statement fails.
cat > "${P}/install/bin/sqlcli" <<'S'
#!/usr/bin/env bash
if [[ "$4" == "MONA,RED" && -e "${FAKE_STATE}/mona-changed" ]]; then echo "* -4008: POS(1) Unknown user name/password combination SQLSTATE: 28000" >&2; exit 0; fi
if [[ "$*" == *"ALTER PASSWORD MONA"* && ! -e "${FAKE_STATE}/alter-ignored" ]]; then touch "${FAKE_STATE}/mona-changed"; fi
if [[ "$*" == *"FROM HOTEL.CUSTOMER"* && -e "${FAKE_STATE}/no-tutorial" ]]; then echo "* -4004: POS(22) Unknown table name or unknown schema:CUSTOMER SQLSTATE: 42000" >&2; fi
S
chmod +x "${P}/install/bin/sqlcli" "${P}/install/bin/dbmcli" "${P}/gp/bin/sdbgloballistener"
export MAXDB_INSTALL_PATH="${P}/install" MAXDB_GLOBAL_PROG="${P}/gp" MAXDB_HOME="${P}/home" MAXDB_SEED="${P}/seed.tar" MAXDB_CHECK_SECONDS=1
export MAXDB_DBM_USER=DBM MAXDB_DBM_PASSWORD=RFAKEVALUEONE111 MAXDB_DBA_USER=DBADMIN MAXDB_DBA_PASSWORD=RFAKEVALUETWO222
EP=(timeout -s TERM -k 5 3 bash "${M}/image/entrypoint.sh")

touch "${FAKE_STATE}/create-fails"
check "creation error: stops with a clear message" 1 "reported an error while creating" "${EP[@]}"
rm -f "${FAKE_STATE}/create-fails"
check "half-made volume: refuses to continue" 1 "did not finish" "${EP[@]}"
fresh() { rm -rf "${P:?}/home"; mkdir -p "${P}/home"; : > "${FAKE_STATE}/pod"; rm -f "${FAKE_STATE}/mona-changed"; }
fresh; touch "${FAKE_STATE}/alter-ignored"
check "MONA keeps SAP's published password: refuses" 1 "still has SAP's published password" "${EP[@]}"
rm -f "${FAKE_STATE}/alter-ignored"; fresh; touch "${FAKE_STATE}/no-tutorial"
check "unreadable tutorial table: noticed although sqlcli exits 0" 1 "cannot read the tutorial table" "${EP[@]}"
rm -f "${FAKE_STATE}/no-tutorial"; fresh
check "first start creates the database, stop takes it offline" 124 "[PASS] DEMODB is ONLINE." "${EP[@]}"
ok "no password in the pod log" bash -c '! grep -q "RFAKEVALUE" <<<"$1"' _ "${OUT}"
ok "volume was seeded" test -f "${P}/home/file"
ok "database taken offline on stop" grep -qx offline "${FAKE_STATE}/pod"
: > "${FAKE_STATE}/pod"
check "second start uses the existing database" 124 "existing database DEMODB" "${EP[@]}"
ok "second start did not create it again" bash -c '! grep -qx create "$1"' _ "${FAKE_STATE}/pod"

echo
if (( FAILS == 0 )); then echo "MaxDB script tests: all passed (stand-ins only, not real MaxDB)"; else echo "MaxDB script tests: ${FAILS} FAILED"; exit 1; fi
