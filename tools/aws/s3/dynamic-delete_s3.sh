#!/usr/bin/env bash

set -Eeo pipefail


aws s3api list-object-versions   --bucket YOUR-BACKUP-BUCKET-NAME |egrep 'Key|VersionId' > /tmp/s3-versions

###############################################################################
# CONFIGURATION
###############################################################################

BUCKET="mongodb-db-backups-772054156942-1785249625"

INPUT_FILE="/tmp/s3-versions"

###############################################################################
# VALIDATION
###############################################################################

[[ -f "${INPUT_FILE}" ]] || {
    echo
    echo "[ERROR] ${INPUT_FILE} not found"
    echo
    exit 1
}

###############################################################################
# PROCESS
###############################################################################

KEY=""
VERSION_ID=""

while IFS= read -r line
do

    if [[ "${line}" =~ \"Key\": ]]; then

        KEY="$(echo "${line}" \
            | sed 's/.*"Key":[[:space:]]*"//' \
            | sed 's/",*$//')"

        continue

    fi

    if [[ "${line}" =~ \"VersionId\": ]]; then

        VERSION_ID="$(echo "${line}" \
            | sed 's/.*"VersionId":[[:space:]]*"//' \
            | sed 's/",*$//')"

        if [[ -n "${KEY}" && -n "${VERSION_ID}" ]]; then

            echo
            echo "[DELETE]"
            echo "Key       : ${KEY}"
            echo "VersionId : ${VERSION_ID}"
            echo

            aws s3api delete-object \
                --bucket "${BUCKET}" \
                --key "${KEY}" \
                --version-id "${VERSION_ID}"

        fi

        KEY=""
        VERSION_ID=""

    fi

done < "${INPUT_FILE}"

###############################################################################
# COMPLETE
###############################################################################

echo
echo "[INFO] Version cleanup complete"
echo

