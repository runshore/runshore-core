#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# SAP ASE Legacy Runtime Image Builder
#
# Purpose:
#   Recreate and preserve the canonical SAP ASE migration-source image.
#
# Produces:
#   sybase-ase-installed:latest
#
# Important:
#   SAP setup.bin may return non-zero after substantially completing the
#   installation/configuration. Therefore installer RC and runtime validation
#   are deliberately evaluated separately.
#
#   Failed build containers are PRESERVED for forensic inspection.
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../.." && pwd
)"

cd "${ROOT_DIR}"

###############################################################################
# CONFIGURATION
###############################################################################

BASE_IMAGE="${SYBASE_BASE_IMAGE:-sybase-ase-base:latest}"
FINAL_IMAGE="${SYBASE_IMAGE:-sybase-ase-installed:latest}"

BUILD_CONTAINER="${SYBASE_BUILD_CONTAINER:-sybase-ase-image-builder}"

# >>> dbplat-sybase-media-from-settings >>>
# The installer folder the client saved in setup / ADMIN ("SAP ASE Installer Folder").
if [[ -z "${SYBASE_ASE_MEDIA:-}" && -f "${ROOT_DIR}/shared/secrets/runtime/secrets.env" ]]; then
    SYBASE_ASE_MEDIA="$(sed -n 's/^SYBASE_ASE_MEDIA=//p' "${ROOT_DIR}/shared/secrets/runtime/secrets.env" | tail -1)"
fi
[[ "${SYBASE_ASE_MEDIA:-}" == "~/"* ]] && SYBASE_ASE_MEDIA="${HOME}/${SYBASE_ASE_MEDIA#\~/}"
# <<< dbplat-sybase-media-from-settings <<<
# Where the SAP installer archive is: SYBASE_ASE_MEDIA, else software/sybase/media
# in this folder (git-ignored).
if [[ -n "${SYBASE_ASE_MEDIA:-}" ]]; then
    ASE_MEDIA="${SYBASE_ASE_MEDIA}"
elif [[ -f "${ROOT_DIR}/software/sybase/media/ASE_Suite.linuxamd64.tgz" ]]; then
    ASE_MEDIA="${ROOT_DIR}/software/sybase/media"
else
    ASE_MEDIA="${ROOT_DIR}/software/sybase/media"
fi

ASE_ARCHIVE="${ASE_MEDIA}/ASE_Suite.linuxamd64.tgz"

EXPECTED_SHA256="ed066863527049e6ae4d101ee9ae7e60c8d8d3c8b5b41f8d90cdf121e1dd5860"

RESPONSE_FILE="${SCRIPT_DIR}/response-file.txt"

IMAGE_ARCHIVE_DIR="${ROOT_DIR}/software/sybase/images"
IMAGE_ARCHIVE="${SYBASE_IMAGE_ARCHIVE:-${IMAGE_ARCHIVE_DIR}/sybase-ase-installed.tar}"
IMAGE_CHECKSUM="${IMAGE_ARCHIVE}.sha256"

# runshore-build-engine-v1: the build engine. Docker where its daemon answers (Mac, Docker edition);
# otherwise rootful Podman (Linux: the containerd edition in Lima or WSL, which has no Docker).
# Podman takes the same commands, so every "docker ..." below runs on the engine chosen here.
# SYBASE_BUILD_ENGINE=docker|podman forces one.
ENGINE="${SYBASE_BUILD_ENGINE:-auto}"
if [[ "${ENGINE}" == auto ]]; then
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
        ENGINE=docker
    elif command -v podman >/dev/null 2>&1; then
        ENGINE=podman
    else
        ENGINE=docker   # step 1 reports what is missing
    fi
fi
# Podman: "FROM rockylinux:9" means docker.io (no interactive prompt), and the image is named in full
# (docker.io/library/...) so the saved tar imports into k3s under the name the Sybase manifest uses.
REG_CONF="$(mktemp)"
printf 'unqualified-search-registries = ["docker.io"]\nshort-name-mode = "permissive"\n' > "${REG_CONF}"
if [[ "${ENGINE}" == podman && "${FINAL_IMAGE}" != */* ]]; then
    FINAL_IMAGE="docker.io/library/${FINAL_IMAGE}"
fi
docker() {
    if [[ "${ENGINE}" == podman ]]; then
        sudo -n env CONTAINERS_REGISTRIES_CONF="${REG_CONF}" podman "$@"
    else
        command docker "$@"
    fi
}

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"
mkdir -p "${IMAGE_ARCHIVE_DIR}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"

LOG_FILE="${LOG_DIR}/build_image_${TIMESTAMP}.log"

INSTALLER_LOG="${LOG_DIR}/ase_installer_${TIMESTAMP}.log"
ASE_SUITE_LOG="${LOG_DIR}/ase_suite_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

BUILD_SUCCESS=false

###############################################################################
# CLEANUP / ERROR HANDLING
###############################################################################

cleanup()
{
    rm -f "${REG_CONF:-}"
    if [[ "${ENGINE:-}" == podman ]]; then   # runshore-build-engine-v1: podman ran as root
        sudo -n chown -R "$(id -u):$(id -g)" "${LOG_DIR}" "$(dirname "${IMAGE_ARCHIVE}")" 2>/dev/null || true
    fi
    # dbplat-builder-exists-check: nothing to report if the build never got as far as the container
    docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "${BUILD_CONTAINER}" || return 0
    if [[ "${BUILD_SUCCESS}" == "true" ]]
    then
        docker rm -f -v "${BUILD_CONTAINER}" >/dev/null 2>&1 || true
    else
        echo
        echo "[INFO] Failed/incomplete build container preserved:"
        echo "       ${BUILD_CONTAINER}"
        echo
        echo "[INFO] Inspect with:"
        echo "       docker exec ${BUILD_CONTAINER} bash"
    fi
}

on_error()
{
    local exit_code=$?

    echo
    echo "=================================================="
    echo " SYBASE IMAGE BUILD FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Exit code : ${exit_code}"
    echo "[FAIL] Build log : ${LOG_FILE}"

    if docker ps -a \
        --format '{{.Names}}' |
        grep -qx "${BUILD_CONTAINER}"
    then
        echo
        echo "[INFO] Build container:"
        docker ps -a \
            --filter "name=^/${BUILD_CONTAINER}$" || true

        echo
        echo "[INFO] Installed ASE artifacts:"

        docker exec "${BUILD_CONTAINER}" bash -c '
            ls -l /opt/sap/SYBASE.sh 2>/dev/null || true
            ls -l /opt/sap/ASE-16_1/bin/dataserver 2>/dev/null || true
            ls -l /opt/sap/OCS-16_*/bin/isql 2>/dev/null || true
            ls -l /opt/sap/ASE-16_1/install/RUN_SYBASE 2>/dev/null || true
            ls -lh /opt/sap/data 2>/dev/null || true
        ' || true
    fi

    exit "${exit_code}"
}

trap on_error ERR
trap cleanup EXIT

###############################################################################
# BANNER
###############################################################################

echo
echo "=================================================="
echo " SAP ASE LEGACY IMAGE BUILD"
echo "=================================================="
echo
echo "Base image  : ${BASE_IMAGE}"
echo "Final image : ${FINAL_IMAGE}"
echo "Media       : ${ASE_MEDIA}"
echo "Engine      : ${ENGINE}"
echo

###############################################################################
# 1. PREREQUISITES
###############################################################################

echo "[1/10] Validating prerequisites..."

command -v docker >/dev/null 2>&1 || {
    echo "[FAIL] Docker CLI unavailable."
    exit 1
}

command -v shasum >/dev/null 2>&1 || {
    echo "[FAIL] shasum unavailable."
    exit 1
}

docker info >/dev/null 2>&1 || {
    echo "[FAIL] Docker daemon unavailable."
    exit 1
}

[[ -f "${SCRIPT_DIR}/Dockerfile" ]] || {
    echo "[FAIL] Dockerfile missing."
    exit 1
}

[[ -f "${RESPONSE_FILE}" ]] || {
    echo "[FAIL] response-file.txt missing."
    exit 1
}

echo "[PASS] Prerequisites validated."

###############################################################################
# 2. MEDIA
###############################################################################

echo
echo "[2/10] Validating ASE installation media..."

[[ -f "${ASE_ARCHIVE}" ]] || {
    echo "[FAIL] ASE archive missing:"
    echo "       ${ASE_ARCHIVE}"
    echo "       Sybase is SAP software and RunShore does not supply it. Download"
    echo "       ASE_Suite.linuxamd64.tgz with your SAP licence from the SAP Software"
    echo "       Download Center (https://support.sap.com/software.html), then set \"SAP ASE Installer Folder\" in setup or"
    echo "       ADMIN to the folder that holds it. See docs/sybase-image.md."
    exit 1
}

ACTUAL_SHA256="$(
    shasum -a 256 "${ASE_ARCHIVE}" |
    awk '{print $1}'
)"

if [[ -n "${SYBASE_ASE_SHA256:-}" ]]
then
    # The checksum SAP publishes for the client's download: must match.
    if [[ "${ACTUAL_SHA256}" != "${SYBASE_ASE_SHA256}" ]]
    then
        echo "[FAIL] ASE media checksum does not match SYBASE_ASE_SHA256."
        echo "Expected: ${SYBASE_ASE_SHA256}"
        echo "Actual  : ${ACTUAL_SHA256}"
        exit 1
    fi
    echo "[PASS] ASE media checksum matches SYBASE_ASE_SHA256."
elif [[ "${ACTUAL_SHA256}" == "${EXPECTED_SHA256}" ]]
then
    echo "[PASS] ASE media checksum verified (the build this platform was tested with)."
else
    echo "[WARN] This SAP ASE archive is not the build this platform was tested with."
    echo "       sha256: ${ACTUAL_SHA256}"
    echo "       Continuing. To verify the download, set SYBASE_ASE_SHA256 to the"
    echo "       checksum SAP publishes for it. See docs/sybase-image.md."
fi

###############################################################################
# 3. INSTALLER
###############################################################################

echo
echo "[3/10] Validating extracted installer..."

if [[ ! -f "${ASE_MEDIA}/setup.bin" ]]
then
    echo "[INFO] Extracting ASE media..."

    tar -xzf "${ASE_ARCHIVE}" \
        -C "${ASE_MEDIA}"
fi

[[ -f "${ASE_MEDIA}/setup.bin" ]] || {
    echo "[FAIL] setup.bin unavailable."
    exit 1
}

chmod +x "${ASE_MEDIA}/setup.bin"

echo "[PASS] ASE installer available."

###############################################################################
# 4. BASE IMAGE
###############################################################################

echo
echo "[4/10] Building ASE base image..."

docker build \
    --tag "${BASE_IMAGE}" \
    --file "${SCRIPT_DIR}/Dockerfile" \
    "${SCRIPT_DIR}"

echo "[PASS] Base image ready."

###############################################################################
# 5. BUILD CONTAINER
###############################################################################

echo
echo "[5/10] Creating ASE installation container..."

if docker ps -a \
    --format '{{.Names}}' |
    grep -qx "${BUILD_CONTAINER}"
then
    echo "[INFO] Removing previous builder: ${BUILD_CONTAINER}"
    docker rm -f -v "${BUILD_CONTAINER}" >/dev/null
fi

docker run -d \
    --name "${BUILD_CONTAINER}" \
    --hostname sybase-image-builder \
    --volume "${ASE_MEDIA}:/media:ro" \
    --volume "${RESPONSE_FILE}:/tmp/response-file.txt:ro" \
    "${BASE_IMAGE}" \
    sleep infinity

echo "[PASS] Installation container running."

###############################################################################
# 6. INSTALL ASE
###############################################################################

echo
echo "[6/10] Installing SAP ASE..."

docker exec \
    --user root \
    "${BUILD_CONTAINER}" \
    bash -c '
        mkdir -p /opt/sap/data
        chown -R sybase:sybase /opt/sap
    '

set +e
trap - ERR   # dbplat-installer-rc-no-trap: the SAP installer may exit non-zero after a usable install; the runtime check below decides

docker exec \
    --user sybase \
    "${BUILD_CONTAINER}" \
    bash -c '
        /media/setup.bin \
            -i silent \
            -f /tmp/response-file.txt \
            -DAGREE_TO_SAP_LICENSE=true \
            > /tmp/ase_install.log 2>&1
    '

INSTALL_RC=$?

set -e
trap on_error ERR   # dbplat-installer-rc-no-trap

echo
echo "[INFO] SAP installer exit code: ${INSTALL_RC}"

###############################################################################
# COPY INSTALLER EVIDENCE BEFORE MAKING ANY DECISION
###############################################################################

docker cp \
    "${BUILD_CONTAINER}:/tmp/ase_install.log" \
    "${INSTALLER_LOG}" \
    >/dev/null 2>&1 || true

docker cp \
    "${BUILD_CONTAINER}:/opt/sap/log/ASE_Suite.log" \
    "${ASE_SUITE_LOG}" \
    >/dev/null 2>&1 || true

if [[ "${INSTALL_RC}" -eq 0 ]]
then
    echo "[PASS] SAP installer returned success."
else
    echo "[WARN] SAP installer returned non-zero: ${INSTALL_RC}"
    echo "[WARN] Runtime contract will now determine whether ASE is usable."
fi

###############################################################################
# 7. INSTALLATION FORENSICS
###############################################################################

echo
echo "[7/10] Inspecting installation result..."

echo
echo "---------------- Installer errors ----------------"

docker exec "${BUILD_CONTAINER}" bash -c '
    if [[ -f /opt/sap/log/ASE_Suite.log ]]
    then
        grep -niE \
            "error|failed|failure|exception|fatal" \
            /opt/sap/log/ASE_Suite.log |
            tail -100 || true
    fi
'

echo
echo "---------------- Runtime artifacts ----------------"

docker exec "${BUILD_CONTAINER}" bash -c '
    echo
    echo "SYBASE.sh:"
    ls -l /opt/sap/SYBASE.sh 2>/dev/null || true

    echo
    echo "dataserver:"
    ls -l /opt/sap/ASE-16_1/bin/dataserver 2>/dev/null || true

    echo
    echo "isql:"
    ls -l /opt/sap/OCS-16_*/bin/isql 2>/dev/null || true

    echo
    echo "RUN files:"
    ls -lh /opt/sap/ASE-16_1/install/RUN_* 2>/dev/null || true

    echo
    echo "Devices:"
    ls -lh /opt/sap/data 2>/dev/null || true
'

###############################################################################
# 8. REQUIRED RUNTIME CONTRACT
###############################################################################

echo
echo "[8/10] Validating required ASE runtime contract..."

REQUIRED_PATHS=(
    "/opt/sap/SYBASE.sh"
    "/opt/sap/ASE-16_1/bin/dataserver"
    "/opt/sap/OCS-16_*/bin/isql"
    "/opt/sap/ASE-16_1/install/RUN_SYBASE"
    "/opt/sap/data/master.dat"
)

CONTRACT_FAILED=false

for path in "${REQUIRED_PATHS[@]}"
do
    if docker exec "${BUILD_CONTAINER}" \
        bash -c "ls -d ${path} >/dev/null 2>&1"   # accepts version globs, e.g. OCS-16_*
    then
        echo "[PASS] ${path}"
    else
        echo "[FAIL] ${path}"
        CONTRACT_FAILED=true
    fi
done

if [[ "${CONTRACT_FAILED}" == "true" ]]
then
    echo
    echo "[FAIL] Required ASE runtime contract is incomplete."
    echo "[FAIL] Builder has been preserved for inspection."
    exit 1
fi

echo
echo "[PASS] Required ASE runtime filesystem exists."

###############################################################################
# 9. CREATE CANONICAL IMAGE
###############################################################################

echo
echo "[9/10] Creating canonical ASE image..."

# dbplat-sybase-locale: SAP isql does not know C.UTF-8 -- also for login shells (su - sybase)
docker exec --user root "${BUILD_CONTAINER}" bash -c 'echo LANG=C > /etc/locale.conf' || true
docker image rm "${FINAL_IMAGE}" >/dev/null 2>&1 || true

docker commit \
    --change 'USER root' \
    --change 'ENV LANG=C' \
    --change 'ENV LC_ALL=C' \
    --change 'WORKDIR /opt/sap' \
    --change 'EXPOSE 5000' \
    --change 'EXPOSE 5001' \
    "${BUILD_CONTAINER}" \
    "${FINAL_IMAGE}" \
    >/dev/null

docker image inspect "${FINAL_IMAGE}" >/dev/null

echo "[PASS] Image created: ${FINAL_IMAGE}"

###############################################################################
# 10. PRESERVE IMAGE
###############################################################################

echo
echo "[10/10] Preserving ASE image artifact..."

rm -f "${IMAGE_ARCHIVE}"
rm -f "${IMAGE_CHECKSUM}"

docker save \
    --output "${IMAGE_ARCHIVE}" \
    "${FINAL_IMAGE}"

shasum -a 256 "${IMAGE_ARCHIVE}" \
    > "${IMAGE_CHECKSUM}"

BUILD_SUCCESS=true

echo "[PASS] Image archive created."

###############################################################################
# SUMMARY
###############################################################################

echo
echo "=================================================="
echo " SAP ASE LEGACY IMAGE BUILD COMPLETE"
echo "=================================================="
echo

docker image inspect "${FINAL_IMAGE}" \
    --format 'Image : {{index .RepoTags 0}}
ID    : {{.Id}}
Size  : {{.Size}}'

echo
echo "SAP installer RC:"
echo "  ${INSTALL_RC}"

echo
echo "Image artifact:"
echo "  ${IMAGE_ARCHIVE}"

echo
echo "Checksum:"
echo "  ${IMAGE_CHECKSUM}"

echo
echo "Build log:"
echo "  ${LOG_FILE}"

echo
echo "Installer log:"
echo "  ${INSTALLER_LOG}"

echo
echo "ASE Suite log:"
echo "  ${ASE_SUITE_LOG}"

echo
echo "=================================================="
