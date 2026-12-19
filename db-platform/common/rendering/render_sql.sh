#!/usr/bin/env bash

set -Eeuo pipefail

PLATFORM="${1:?platform required}"
INPUT_FILE="${2:?input sql required}"
OUTPUT_FILE="${3:?output sql required}"

case "${PLATFORM}" in

  sybase)
    CURRENT_TIMESTAMP_EXPR="getdate()"
    TERMINATOR="go"
    ;;

  postgres)
    CURRENT_TIMESTAMP_EXPR="current_timestamp"
    TERMINATOR=";"
    ;;

  mysql)
    CURRENT_TIMESTAMP_EXPR="current_timestamp"
    TERMINATOR=";"
    ;;

  mongodb)
    CURRENT_TIMESTAMP_EXPR="new Date()"
    TERMINATOR=""
    ;;

  *)
    echo "Unsupported platform: ${PLATFORM}"
    exit 1
    ;;

esac

mkdir -p "$(dirname "${OUTPUT_FILE}")"

sed \
  -e "s|{CURRENT_TIMESTAMP}|${CURRENT_TIMESTAMP_EXPR}|g" \
  -e "s|{TERMINATOR}|${TERMINATOR}|g" \
  "${INPUT_FILE}" \
  > "${OUTPUT_FILE}"

echo
echo "=================================================="
echo " SQL RENDER COMPLETE"
echo "=================================================="
echo "Platform : ${PLATFORM}"
echo "Input    : ${INPUT_FILE}"
echo "Output   : ${OUTPUT_FILE}"
