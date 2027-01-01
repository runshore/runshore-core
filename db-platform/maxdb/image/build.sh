#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# SAP MaxDB Image Build
#
# Purpose:
#   Builds a MaxDB image from the installation package YOU downloaded from SAP
#   and saves it as an archive that deploy.sh imports into K3s.
#
# RunShore does not supply, download or redistribute SAP software. Never commit
# or publish the package or the finished image (software/ is git-ignored).
#
# Where the package goes (one of):
#   software/maxdb/media/            the folder deploy.sh looks in
#   MAXDB_MEDIA=<file or folder>     anywhere else
# Accepted: .tgz, .tar.gz, .tar, .zip, or a folder that contains SDBINST.
#   MAXDB_SHA256=<value>             the checksum SAP shows next to the download;
#                                    when set, a different file is refused
#
# Build tool: rootful Podman (a build tool only; K3s runs the database).
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
cd "${ROOT_DIR}"

BASE_IMAGE="localhost/runshore-maxdb-base:latest"
IMAGE="${MAXDB_IMAGE:-localhost/runshore-maxdb:latest}"
BUILDER="runshore-maxdb-builder"
MEDIA="${MAXDB_MEDIA:-${ROOT_DIR}/software/maxdb/media}"
UNPACKED="${ROOT_DIR}/software/maxdb/unpacked"
ARCHIVE="${ROOT_DIR}/software/maxdb/images/runshore-maxdb.tar"
LOG_DIR="${ROOT_DIR}/db-platform/maxdb/runtime/logs"

INTERACTIVE="no"
[[ -t 0 && -t 1 ]] && INTERACTIVE="yes"

mkdir -p "${LOG_DIR}" "${ARCHIVE%/*}"
LOG_FILE="${LOG_DIR}/build_image_$(date '+%Y%m%d_%H%M%S').log"
exec > >(tee -a "${LOG_FILE}") 2>&1

engine() { sudo -n podman "$@"; }

on_error()
{
    local exit_code=$?
    echo
    echo "[FAIL] MaxDB image build failed (exit code ${exit_code})."
    echo "[FAIL] Log: ${LOG_FILE}"
    echo "[INFO] The build container, if it exists, is kept so you can look inside:"
    echo "       sudo podman exec -it ${BUILDER} bash"
    exit "${exit_code}"
}
trap on_error ERR

[[ "${IMAGE}" =~ ^[A-Za-z0-9._/:@-]+$ ]] || { echo "[FAIL] MAXDB_IMAGE contains unexpected characters."; exit 1; }

echo
echo "=================================================="
echo " SAP MAXDB IMAGE BUILD"
echo "=================================================="
echo

echo "[1/7] Checking prerequisites..."
[[ "$(uname -m)" == "x86_64" ]] || { echo "[FAIL] MaxDB for Linux needs an x86_64 machine; this is $(uname -m)."; exit 1; }
command -v podman >/dev/null 2>&1 || { echo "[FAIL] Podman is missing. Install it with: sudo apt-get install -y podman"; exit 1; }
sudo -n true 2>/dev/null || { echo "[FAIL] sudo needs your password first. Run: sudo -v   then run this again."; exit 1; }
engine info >/dev/null
echo "[PASS] Prerequisites ready."

echo
echo "[2/7] Finding your MaxDB package..."
no_media()
{
    echo "[FAIL] $1"
    echo "       Download \"SAP MaxDB for Linux (x86, 64 bit)\", the free Community Edition, from"
    echo "       https://developers.sap.com/trials-downloads.html (search for MaxDB) and save it in:"
    echo "       ${ROOT_DIR}/software/maxdb/media/"
    echo "       or set MAXDB_MEDIA to the file or folder."
    exit 1
}
[[ -e "${MEDIA}" ]] || no_media "Nothing found at ${MEDIA}"
PACKAGE=""
if [[ -f "${MEDIA}" ]]; then
    PACKAGE="${MEDIA}"
elif [[ -z "$(find "${MEDIA}" -type f -name SDBINST -print -quit)" ]]; then
    mapfile -t found < <(find "${MEDIA}" -maxdepth 1 -type f \( -iname '*.tgz' -o -iname '*.tar.gz' -o -iname '*.tar' -o -iname '*.zip' \) | sort)
    if (( ${#found[@]} == 0 )); then
        if [[ -n "$(find "${MEDIA}" -maxdepth 1 -type f -iname '*.sar' -print -quit)" ]]; then
            echo "[FAIL] This is a .SAR file. Unpack it with SAP's SAPCAR tool into a folder:"
            echo "       SAPCAR -xvf <file>.SAR"
            echo "       then set MAXDB_MEDIA to that folder (it must contain SDBINST)."
            exit 1
        fi
        no_media "No .tgz, .tar.gz, .tar, .zip or SDBINST in ${MEDIA}"
    fi
    (( ${#found[@]} == 1 )) || { echo "[FAIL] More than one package found. Keep one, or set MAXDB_MEDIA to the file:"; printf '       %s\n' "${found[@]}"; exit 1; }
    PACKAGE="${found[0]}"
fi

if [[ -n "${PACKAGE}" ]]; then
    echo "[INFO] Package: ${PACKAGE}"
    SHA256="$(sha256sum "${PACKAGE}" | cut -d' ' -f1)"
    echo "[INFO] sha256 : ${SHA256}"
    if [[ -n "${MAXDB_SHA256:-}" ]]; then
        [[ "${SHA256}" == "${MAXDB_SHA256,,}" ]] || { echo "[FAIL] This does not match MAXDB_SHA256, so the file is damaged or is not the one SAP lists."; exit 1; }
        echo "[PASS] Checksum matches the one you gave."
    else
        echo "[INFO] Compare it with the SHA-256 on SAP's download page, or set MAXDB_SHA256."
    fi
    IS_ZIP="no"
    [[ "${PACKAGE,,}" == *.zip ]] && IS_ZIP="yes"
    if [[ "${IS_ZIP}" == "yes" ]]; then
        command -v unzip >/dev/null 2>&1 || { echo "[FAIL] unzip is missing. Install it with: sudo apt-get install -y unzip"; exit 1; }
        names="$(unzip -Z1 "${PACKAGE}")" || { echo "[FAIL] ${PACKAGE} is not a readable zip file."; exit 1; }
    else
        names="$(tar -tf "${PACKAGE}")" || { echo "[FAIL] ${PACKAGE} is not a readable tar archive."; exit 1; }
    fi
    if grep -qE '^/|(^|/)\.\.(/|$)' <<<"${names}"; then
        echo "[FAIL] The archive contains unsafe paths. Nothing was unpacked."
        exit 1
    fi
    rm -rf -- "${UNPACKED}"
    mkdir -p "${UNPACKED}"
    if [[ "${IS_ZIP}" == "yes" ]]; then
        unzip -q "${PACKAGE}" -d "${UNPACKED}"
    else
        tar -xf "${PACKAGE}" -C "${UNPACKED}" --no-same-owner
    fi
    SEARCH="${UNPACKED}"
else
    SEARCH="$(cd "${MEDIA}" && pwd)"
fi
SDBINST="$(find "${SEARCH}" -type f -name SDBINST -print -quit)"
[[ -n "${SDBINST}" ]] || no_media "SDBINST (the MaxDB installer) is not in this package"
INSTALLER_DIR="${SDBINST%/*}"
echo "[PASS] Installer: ${SDBINST}"

echo
echo "[3/7] SAP licence terms..."
echo "[INFO] MaxDB is SAP software. The licence that came with your download applies."
echo "[INFO] SAP's free Community Edition must not be used with SAP applications."
accepted="no"
if [[ "${MAXDB_ACCEPT_LICENSE:-}" == "Y" ]]; then
    echo "[INFO] MAXDB_ACCEPT_LICENSE=Y is set by the person running this build."
    accepted="yes"
elif [[ "${INTERACTIVE}" == "yes" ]]; then
    printf '%s' "Have you read SAP's licence terms and do you accept them? (Type y and Enter. Do not paste other commands while this waits.) "
    read -r answer
    [[ "${answer}" == "y" ]] && accepted="yes"
fi
[[ "${accepted}" == "yes" ]] || { echo "[FAIL] SAP's licence terms were not accepted, so nothing was built."; exit 1; }
echo "[PASS] Licence terms accepted."

echo
echo "[4/7] Building the base image (operating-system packages only)..."
engine build --tag "${BASE_IMAGE}" --file "${SCRIPT_DIR}/Containerfile" "${SCRIPT_DIR}"

echo
echo "[5/7] Installing MaxDB with SAP's installer (SDBINST)..."
engine rm -f -v "${BUILDER}" >/dev/null 2>&1 || true
engine run -d --name "${BUILDER}" --hostname maxdb-builder \
    --volume "${INSTALLER_DIR}:/media/maxdb:ro" "${BASE_IMAGE}" sleep infinity >/dev/null
engine exec "${BUILDER}" bash -c '
    set -e
    cp -a /media/maxdb /tmp/maxdb-installer
    cd /tmp/maxdb-installer
    chmod +x SDBINST
    ./SDBINST -b \
        -i MaxDB -path /opt/sdb/MaxDB -description "RunShore demo" \
        -global_prog /opt/sdb/globalprograms \
        -global_data /var/opt/sdb/globaldata \
        -private_datapath /var/opt/sdb/data \
        -global_owner sdb -global_group sdba \
        -network_port 7200
    rm -rf /tmp/maxdb-installer
'

echo
echo "[6/7] Checking what was installed..."
engine exec "${BUILDER}" bash -c '
    rc=0
    for f in /opt/sdb/MaxDB/bin/dbmcli /opt/sdb/MaxDB/bin/sqlcli /opt/sdb/MaxDB/bin/loadercli /opt/sdb/globalprograms/bin/sdbgloballistener; do
        if [[ ! -x "$f" ]]; then echo "[FAIL] Missing: $f"; rc=1; continue; fi
        if ldd "$f" 2>/dev/null | grep "not found"; then echo "[FAIL] $f needs the libraries above"; rc=1; else echo "[PASS] $f"; fi
    done
    exit $rc
'
# SAP's installer can create a demo database itself. The pod creates its own, so show what exists.
echo "[INFO] Databases registered by the installer (normally none):"
engine exec "${BUILDER}" /opt/sdb/MaxDB/bin/dbmcli db_enum || echo "[WARN] dbmcli could not list databases."
# The volume mounted at /var/opt/sdb hides these files, so keep a copy to seed it.
# The folders are named, not ".": the top folder of a Kubernetes volume belongs to
# root, and unpacking "." would fail trying to change it.
engine exec "${BUILDER}" bash -c '
    set -e
    /opt/sdb/globalprograms/bin/sdbgloballistener -all stop >/dev/null 2>&1 || true
    mkdir -p /opt/sdb-seed
    tar -cf /opt/sdb-seed/var-opt-sdb.tar -C /var/opt/sdb data globaldata
    chmod 0644 /opt/sdb-seed/var-opt-sdb.tar
'
for name in entrypoint healthcheck; do
    engine cp "${SCRIPT_DIR}/${name}.sh" "${BUILDER}:/usr/local/bin/maxdb-${name}"
    engine exec "${BUILDER}" chmod 0755 "/usr/local/bin/maxdb-${name}"
done

echo
echo "[7/7] Saving the image..."
engine commit \
    --change 'USER sdb' \
    --change 'ENV PATH=/opt/sdb/MaxDB/bin:/opt/sdb/globalprograms/bin:/usr/local/bin:/usr/bin:/bin' \
    --change 'ENTRYPOINT ["/usr/local/bin/maxdb-entrypoint"]' \
    "${BUILDER}" "${IMAGE}" >/dev/null
sudo -n rm -f -- "${ARCHIVE}"
engine save --format oci-archive --output "${ARCHIVE}" "${IMAGE}"
sudo -n chown "$(id -u):$(id -g)" "${ARCHIVE}"
engine rm -f -v "${BUILDER}" >/dev/null

echo "[PASS] Image  : ${IMAGE}"
echo "[PASS] Archive: ${ARCHIVE}"
echo "[INFO] Log    : ${LOG_FILE}"
echo "[INFO] Next   : bash db-platform/maxdb/deploy/kubernetes/deploy.sh"
