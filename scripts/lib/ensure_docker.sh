#!/usr/bin/env bash
# ensure_docker.sh - start Docker if it is not running, then wait until ready.
# Usage: . scripts/lib/ensure_docker.sh; dbplat_ensure_docker || exit 1
# Env: DBPLAT_DOCKER_TIMEOUT (seconds, default 180), DBPLAT_DOCKER_NO_START=1 (test hook)
# marker: dbplat-ensure-docker-lib v1

dbplat_ensure_docker() {
  local timeout="${DBPLAT_DOCKER_TIMEOUT:-180}"
  local waited=0
  local os
  os="$(uname -s)"

  if ! command -v docker >/dev/null 2>&1; then
    if [ "$os" = "Darwin" ] && [ -x /Applications/Docker.app/Contents/Resources/bin/docker ]; then
      PATH="$PATH:/Applications/Docker.app/Contents/Resources/bin"; export PATH
    else
      echo "ERROR: docker is not installed."
      return 1
    fi
  fi

  if docker info >/dev/null 2>&1; then
    echo "Docker: running"
    return 0
  fi

  if [ "${DBPLAT_DOCKER_NO_START:-0}" != "1" ]; then
    case "$os" in
      Darwin)
        echo "Docker: starting Docker Desktop..."
        if ! open -g -a Docker >/dev/null 2>&1; then
          echo "ERROR: Docker Desktop was not found in Applications."
          return 1
        fi
        ;;
      Linux)
        echo "Docker: starting the Docker service..."
        if command -v systemctl >/dev/null 2>&1 && systemctl --user list-unit-files docker-desktop.service >/dev/null 2>&1 \
           && systemctl --user start docker-desktop >/dev/null 2>&1; then
          :
        elif command -v systemctl >/dev/null 2>&1 && systemctl start docker >/dev/null 2>&1; then
          :
        elif command -v sudo >/dev/null 2>&1; then
          if [ -t 0 ]; then
            sudo systemctl start docker >/dev/null 2>&1 || sudo service docker start >/dev/null 2>&1
          else
            sudo -n systemctl start docker >/dev/null 2>&1 || sudo -n service docker start >/dev/null 2>&1
          fi
        elif command -v service >/dev/null 2>&1; then
          service docker start >/dev/null 2>&1
        fi
        ;;
    esac
  fi

  while [ "$waited" -lt "$timeout" ]; do
    if docker info >/dev/null 2>&1; then
      echo "Docker: ready (${waited}s)"
      return 0
    fi
    sleep 2
    waited=$((waited + 2))
  done
  echo "ERROR: Docker did not become ready within ${timeout}s."
  return 1
}
