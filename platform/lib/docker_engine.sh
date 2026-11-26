# platform/lib/docker_engine.sh -- start / restart the Docker engine on
# macOS (Docker Desktop) and Linux (the docker system service, or dockerd
# directly on a machine without systemd, e.g. a container).
# Sourced by platform/local/docker/start.sh and restart.sh.

docker_engine_name() { if [[ "$(uname -s)" == Darwin ]]; then echo "Docker Desktop"; else echo "Docker engine"; fi; }

# run as root: directly when root, else passwordless sudo; 90 = needs a password
_docker_engine_root() {
    if [[ "$(id -u)" -eq 0 ]]; then "$@"
    elif sudo -n true 2>/dev/null; then sudo -n "$@"
    else return 90; fi
}

docker_engine_start() {
    if [[ "$(uname -s)" == Darwin ]]; then open -a Docker; return; fi
    local rc
    if [[ -d /run/systemd/system ]]; then
        _docker_engine_root systemctl start docker; rc=$?
    else
        _docker_engine_root sh -c 'nohup dockerd >/var/log/dockerd.log 2>&1 &'; rc=$?
    fi
    [[ ${rc} -eq 90 ]] && echo "[ERROR] Starting the Docker engine needs admin rights: run  sudo systemctl start docker" >&2
    return ${rc}
}

docker_engine_restart_linux() {
    if [[ -d /run/systemd/system ]]; then
        _docker_engine_root systemctl restart docker
        return
    fi
    _docker_engine_root pkill -x dockerd || true
    local i
    for i in $(seq 1 30); do pgrep -x dockerd >/dev/null 2>&1 || break; sleep 1; done
    docker_engine_start
}
