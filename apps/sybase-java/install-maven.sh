
#!/usr/bin/env bash

###############################################################################
# RunShore Maven Installer
#
# PURPOSE:
#   Install Apache Maven from its official binary distribution.
#
# INSTALLATION:
#   ~/.local/opt/apache-maven-3.10.0
#
# COMMAND:
#   ~/.local/bin/mvn
#
# DESIGN:
#   - Does not use Homebrew.
#   - Does not modify Java installations.
#   - Verifies the official SHA-512 download checksum.
#   - Keeps Maven installation separate from RunShore application builds.
#   - Safe to execute again.
###############################################################################

set -Eeuo pipefail

# Centralise version and installation paths for easy maintenance.
MAVEN_VERSION="${MAVEN_VERSION:-3.10.0}"
INSTALL_ROOT="${HOME}/.local/opt"
INSTALL_DIR="${INSTALL_ROOT}/apache-maven-${MAVEN_VERSION}"
CURRENT_LINK="${INSTALL_ROOT}/apache-maven-current"
BIN_DIR="${HOME}/.local/bin"
MAVEN_SHIM="${BIN_DIR}/mvn"

# Define the official Apache distribution and checksum locations.
ARCHIVE="apache-maven-${MAVEN_VERSION}-bin.tar.gz"
BASE_URL="https://dlcdn.apache.org/maven/maven-3/${MAVEN_VERSION}/binaries"

LOG_FILE="/tmp/runshore-maven-install-$(date '+%Y%m%d_%H%M%S').log"
exec > >(tee -a "${LOG_FILE}") 2>&1

# Create an isolated temporary workspace and remove it on exit.
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TEMP_DIR}"' EXIT

echo "=================================================="
echo " RUNSHORE APACHE MAVEN INSTALLATION"
echo "=================================================="
echo "Version : ${MAVEN_VERSION}"
echo "Install : ${INSTALL_DIR}"
echo "Log     : ${LOG_FILE}"
echo

# Validate the local prerequisites before downloading anything.
command -v java >/dev/null 2>&1 || {
    echo "[FAIL] Java is not available."
    exit 1
}

command -v curl >/dev/null 2>&1 || {
    echo "[FAIL] curl is not available."
    exit 1
}

command -v shasum >/dev/null 2>&1 || {
    echo "[FAIL] shasum is not available."
    exit 1
}

echo "[PASS] Java: $(java -version 2>&1 | head -1)"

# Create the installation directories without changing existing permissions.
mkdir -p "${INSTALL_ROOT}" "${BIN_DIR}"

# Download and install Maven only when this version is not already present.
if [[ -x "${INSTALL_DIR}/bin/mvn" ]]; then
    echo "[PASS] Maven ${MAVEN_VERSION} already exists."
else
    echo
    echo "===== DOWNLOADING APACHE MAVEN ====="

    curl --fail --location --retry 3 \
        "${BASE_URL}/${ARCHIVE}" \
        --output "${TEMP_DIR}/${ARCHIVE}"

    # Retrieve the SHA-512 checksum published by Apache.
    curl --fail --location --retry 3 \
        "https://downloads.apache.org/maven/maven-3/${MAVEN_VERSION}/binaries/${ARCHIVE}.sha512" \
        --output "${TEMP_DIR}/${ARCHIVE}.sha512"

    echo
    echo "===== VERIFYING DOWNLOAD CHECKSUM ====="

    # Extract the 128-character hexadecimal SHA-512 value.
    EXPECTED_SHA="$(
        awk '{
            for (i = 1; i <= NF; i++) {
                if (length($i) == 128 && $i ~ /^[[:xdigit:]]+$/) {
                    print tolower($i)
                    exit
                }
            }
        }' "${TEMP_DIR}/${ARCHIVE}.sha512"
    )"

    ACTUAL_SHA="$(
        shasum -a 512 "${TEMP_DIR}/${ARCHIVE}" |
        awk '{print tolower($1)}'
    )"

    [[ -n "${EXPECTED_SHA}" ]] || {
        echo "[FAIL] Could not read Apache SHA-512 checksum."
        exit 1
    }

    [[ "${ACTUAL_SHA}" == "${EXPECTED_SHA}" ]] || {
        echo "[FAIL] Maven archive checksum verification failed."
        exit 1
    }

    echo "[PASS] Apache Maven archive checksum verified."

    # Inspect the archive before extracting its contents.
    tar -tzf "${TEMP_DIR}/${ARCHIVE}" >/dev/null

    # Extract into the temporary directory before moving into the final location.
    tar -xzf "${TEMP_DIR}/${ARCHIVE}" -C "${TEMP_DIR}"

    [[ -x "${TEMP_DIR}/apache-maven-${MAVEN_VERSION}/bin/mvn" ]] || {
        echo "[FAIL] Maven executable missing from extracted archive."
        exit 1
    }

    # Preserve an existing incomplete installation rather than deleting it.
    if [[ -e "${INSTALL_DIR}" ]]; then
        mv "${INSTALL_DIR}" "${INSTALL_DIR}.previous.$(date '+%Y%m%d_%H%M%S')"
    fi

    mv "${TEMP_DIR}/apache-maven-${MAVEN_VERSION}" "${INSTALL_DIR}"

    echo "[PASS] Maven installed."
fi

# Refuse to replace a real directory or unrelated file with the current symlink.
if [[ -e "${CURRENT_LINK}" && ! -L "${CURRENT_LINK}" ]]; then
    echo "[FAIL] Maven current path exists and is not a symbolic link."
    exit 1
fi

# Maintain one stable reference to the installed Maven version.
ln -sfn "${INSTALL_DIR}" "${CURRENT_LINK}"

# Do not silently overwrite an unrelated executable in the user's bin directory.
if [[ -e "${MAVEN_SHIM}" ]] &&
   ! grep -q 'RUNSHORE MANAGED MAVEN SHIM' "${MAVEN_SHIM}" 2>/dev/null; then
    echo "[FAIL] Existing ${MAVEN_SHIM} is not a RunShore-managed Maven shim."
    exit 1
fi

# Create a small launcher so Maven remains accessible through ~/.local/bin.
cat > "${MAVEN_SHIM}" <<'WRAPPER'
#!/usr/bin/env bash
# RUNSHORE MANAGED MAVEN SHIM
set -Eeuo pipefail
export MAVEN_HOME="${HOME}/.local/opt/apache-maven-current"
exec "${MAVEN_HOME}/bin/mvn" "$@"
WRAPPER

chmod +x "${MAVEN_SHIM}"

# Confirm the command is accessible through the user's existing PATH.
case ":${PATH}:" in
    *":${BIN_DIR}:"*) ;;
    *)
        echo "[WARN] Add ${BIN_DIR} to your shell PATH."
        ;;
esac

echo
echo "===== MAVEN VERSION VERIFICATION ====="
"${MAVEN_SHIM}" -version

echo
echo "=================================================="
echo " MAVEN INSTALLATION COMPLETE"
echo "=================================================="
echo "[PASS] Maven executable: ${MAVEN_SHIM}"
echo "[PASS] Maven home      : ${CURRENT_LINK}"
echo "[PASS] Log             : ${LOG_FILE}"

