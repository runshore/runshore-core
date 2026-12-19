#!/usr/bin/env bash
set -Eeo pipefail

PORT=8080

echo "[INFO] Checking for existing process on port ${PORT}..."

PIDS="$(lsof -ti tcp:"${PORT}" || true)"

if [[ -n "${PIDS}" ]]; then
    echo "[INFO] Killing process(es) on port ${PORT}: ${PIDS}"
    kill -9 ${PIDS}
    sleep 1
else
    echo "[INFO] Port ${PORT} is free."
fi

cd ui/backend
go build -o database-assessment-platform .
./database-assessment-platform
