#!/usr/bin/env bash

###############################################################################
# RunShore Sybase Java Customer Orders - Setup
#
# PURPOSE:
#   Prepare and build the Spring Boot Java application that connects to
#   the RunShore SAP ASE application database named runshore_app.
#
# EXECUTION:
#   1. Validate Java and application source files.
#   2. Locate Maven or invoke the dedicated Maven installer.
#   3. Install the existing SAP jConnect JAR into the local Maven repository.
#   4. Build the executable Spring Boot application JAR.
#   5. Verify the resulting application artifact.
#
# DATABASE SEPARATION:
#   This script does NOT create, drop or modify any ASE database.
#   It does NOT modify assessmentdb or any ASE physical devices.
#
# KUBERNETES:
#   This script does NOT deploy or destroy Kubernetes resources.
#   Database connectivity is handled later by the application launcher.
#
# USAGE:
#   bash apps/sybase-java/setup-sybase-java.sh
#
# ENVIRONMENT OVERRIDES:
#   MAVEN_BIN       Maven executable path.
#   JAVA_MIN_VERSION Minimum Java specification version (default: 25).
###############################################################################

set -Eeuo pipefail

###############################################################################
# 1. Resolve repository paths and application configuration
###############################################################################

# Resolve the application directory so this script works from any directory.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# Resolve the repository root from apps/sybase-java.
ROOT_DIR="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"

APP_DIR="${SCRIPT_DIR}/application"
POM_FILE="${APP_DIR}/pom.xml"

# Reuse the existing, separately documented Maven installer.
MAVEN_INSTALLER="${ROOT_DIR}/apps/sybase-java/install-maven.sh"

# runshore-jconnect-find-v1: SAP jConnect 16.1+ from SYBASE_JCONNECT_JAR, an SAP Open Client / ASE on this
# machine, or the RunShore Sybase pod (the customer's own ASE). RunShore never supplies SAP software.
JDBC_DRIVER="$(bash "${ROOT_DIR}/apps/sybase-java/find_jconnect.sh")" || {
    echo "[FAIL] SAP jConnect 16.1+ (jconn42.jar) not found (see above)."
    exit 1
}

# Require the Java version specified by the Maven project.
JAVA_MIN_VERSION="${JAVA_MIN_VERSION:-25}"

# Record setup output outside the application source tree.
LOG_FILE="/tmp/runshore-sybase-java-setup-$(date '+%Y%m%d_%H%M%S').log"
exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# 2. Error handling
###############################################################################

# Report the failure and preserve the setup log for troubleshooting.
on_error() {
    local exit_code=$?
    trap - ERR

    echo
    echo "=================================================="
    echo " RUNSHORE JAVA SETUP FAILED"
    echo "=================================================="
    echo "[FAIL] Exit code: ${exit_code}"
    echo "[INFO] Review log: ${LOG_FILE}"

    exit "${exit_code}"
}

trap on_error ERR

###############################################################################
# 3. Display setup information
###############################################################################

echo
echo "=================================================="
echo " RUNSHORE SYBASE JAVA APPLICATION SETUP"
echo "=================================================="
echo
echo "Repository : ${ROOT_DIR}"
echo "Application: ${APP_DIR}"
echo "Log        : ${LOG_FILE}"
echo

###############################################################################
# 4. Validate Java and application source files
###############################################################################

# Confirm the Java runtime and project files are available.
command -v java >/dev/null 2>&1
command -v jar >/dev/null 2>&1

[[ -f "${POM_FILE}" ]] || {
    echo "[FAIL] Maven project file missing: ${POM_FILE}"
    exit 1
}

[[ -f "${APP_DIR}/src/main/java/uk/co/runshore/sybase/SybaseCustomerOrdersApplication.java" ]] || {
    echo "[FAIL] Java application entry point is missing."
    exit 1
}

echo "===== JAVA RUNTIME ====="
java -version

# Read the Java specification version rather than parsing the display version.
JAVA_SPEC_VERSION="$(
    java -XshowSettings:properties -version 2>&1 |
    sed -n 's/^[[:space:]]*java.specification.version = //p' |
    head -1
)"

[[ "${JAVA_SPEC_VERSION}" =~ ^[0-9]+$ ]] || {
    echo "[FAIL] Could not determine the Java specification version."
    exit 1
}

(( JAVA_SPEC_VERSION >= JAVA_MIN_VERSION )) || {
    echo "[FAIL] Java ${JAVA_MIN_VERSION} or later is required."
    exit 1
}

echo "[PASS] Java specification version: ${JAVA_SPEC_VERSION}"

###############################################################################
# 5. Locate Maven or install it through the dedicated installer
###############################################################################

# Prefer the RunShore-managed Maven installation, which does not depend on
# Homebrew being able to build Maven and its dependencies.
MAVEN_BIN="${MAVEN_BIN:-${HOME}/.local/bin/mvn}"

if [[ ! -x "${MAVEN_BIN}" ]]; then
    # Permit an existing Maven installation elsewhere on the user's PATH.
    if command -v mvn >/dev/null 2>&1; then
        MAVEN_BIN="$(command -v mvn)"
    else
        # Install Maven only when no usable executable is available.
        [[ -f "${MAVEN_INSTALLER}" ]] || {
            echo "[FAIL] Maven is unavailable and its installer is missing."
            exit 1
        }

        echo "[INFO] Maven is not installed. Running the Maven installer."
        bash "${MAVEN_INSTALLER}"

        [[ -x "${HOME}/.local/bin/mvn" ]] || {
            echo "[FAIL] Maven installer did not provide ~/.local/bin/mvn."
            exit 1
        }

        MAVEN_BIN="${HOME}/.local/bin/mvn"
    fi
fi

echo
echo "===== MAVEN VERSION ====="
"${MAVEN_BIN}" -version

echo "[PASS] Maven executable: ${MAVEN_BIN}"

###############################################################################
# 6. Validate the SAP jConnect JDBC driver
###############################################################################

# Confirm that the existing repository copy is present and non-empty.
[[ -s "${JDBC_DRIVER}" ]] || {
    echo "[FAIL] SAP jConnect driver is missing or empty:"
    echo "       ${JDBC_DRIVER}"
    exit 1
}

# Read the driver version from the Maven project to keep both definitions
# aligned rather than maintaining an independent version in this script.
SYBASE_JDBC_VERSION="$(
    sed -nE \
      's/.*<sybase\.jdbc\.version>([^<]+)<\/sybase\.jdbc\.version>.*/\1/p' \
      "${POM_FILE}" |
    head -1
)"

[[ -n "${SYBASE_JDBC_VERSION}" ]] || {
    echo "[FAIL] sybase.jdbc.version is missing from pom.xml."
    exit 1
}

echo
echo "===== SAP JCONNECT DRIVER ====="
echo "Driver : ${JDBC_DRIVER}"
echo "Version: ${SYBASE_JDBC_VERSION}"
ls -lh "${JDBC_DRIVER}"

###############################################################################
# 7. Install jConnect into the local Maven repository
###############################################################################

# SAP jConnect is a local third-party dependency, so install the existing JAR
# rather than attempting to download it from a public Maven repository.
echo
echo "===== INSTALLING SAP JCONNECT ====="

"${MAVEN_BIN}" --batch-mode \
    org.apache.maven.plugins:maven-install-plugin:3.1.4:install-file \
    -Dfile="${JDBC_DRIVER}" \
    -DgroupId=com.sybase \
    -DartifactId=jconn42 \
    -Dversion="${SYBASE_JDBC_VERSION}" \
    -Dpackaging=jar \
    -DgeneratePom=true

# Verify that Maven has installed the expected local artifact.
LOCAL_DRIVER="${HOME}/.m2/repository/com/sybase/jconn42/${SYBASE_JDBC_VERSION}/jconn42-${SYBASE_JDBC_VERSION}.jar"

[[ -s "${LOCAL_DRIVER}" ]] || {
    echo "[FAIL] jConnect was not installed in the local Maven repository."
    exit 1
}

echo "[PASS] Local SAP jConnect dependency verified."

###############################################################################
# 8. Validate application configuration
###############################################################################

# Confirm the application uses the intended separate ASE database and port.
if ! grep -q 'runshore_app' \
    "${APP_DIR}/src/main/resources/application.properties"; then
    echo "[FAIL] Application configuration does not reference runshore_app."
    exit 1
fi

if ! grep -q 'server.port=.*8082' \
    "${APP_DIR}/src/main/resources/application.properties"; then
    echo "[FAIL] Expected application port 8082 was not found."
    exit 1
fi

echo "[PASS] Application configuration references runshore_app."
echo "[PASS] Application HTTP port configuration verified."

###############################################################################
# 9. Build the executable Spring Boot application
###############################################################################

# Build from the application's own Maven project directory.
# clean removes previous build output; package compiles and packages the JAR.
echo
echo "===== BUILDING SPRING BOOT APPLICATION ====="

"${MAVEN_BIN}" --batch-mode \
    --file "${POM_FILE}" \
    clean package

###############################################################################
# 10. Verify the executable application artifact
###############################################################################

# Locate the versioned application JAR produced by Maven.
APP_JAR="$(
    find "${APP_DIR}/target" \
        -maxdepth 1 \
        -type f \
        -name 'sybase-customer-orders-*.jar' \
        ! -name '*.original' \
        -print |
    head -1
)"

[[ -n "${APP_JAR}" && -s "${APP_JAR}" ]] || {
    echo "[FAIL] Executable application JAR was not produced."
    exit 1
}

# Spring Boot executable JARs contain application classes under BOOT-INF.
jar tf "${APP_JAR}" | grep -q '^BOOT-INF/classes/' || {
    echo "[FAIL] Application JAR does not contain the expected Spring Boot structure."
    exit 1
}

echo
echo "=================================================="
echo " RUNSHORE JAVA APPLICATION BUILD COMPLETE"
echo "=================================================="
echo
echo "[PASS] Java runtime verified."
echo "[PASS] Maven verified."
echo "[PASS] SAP jConnect installed."
echo "[PASS] Spring Boot executable JAR verified."
echo
echo "Application JAR:"
echo "  ${APP_JAR}"
echo
echo "Setup log:"
echo "  ${LOG_FILE}"
echo
echo "No ASE databases, physical devices or Kubernetes resources were modified."
