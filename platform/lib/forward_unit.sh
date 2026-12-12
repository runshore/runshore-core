#!/usr/bin/env bash
###############################################################################
# platform/lib/forward_unit.sh  (runshore-forward-own-unit-v1, 12 Dec 2026)
# Starts a web-access port forward (PMM 18443, Splunk 18000) so that it outlives
# a restart of runshore-stack.service.
#
# The backend starts these forwards when Open is clicked. Started as ordinary
# child processes they belong to the service's control group, and systemd stops
# every process in that group when the service restarts (seen 12 Dec 2026: PMM's
# page "refused to connect" after a backend restart). So when the caller runs
# inside a systemd service and may use systemd-run (as root, or with sudo that
# needs no password), the forward gets a transient unit of its own.
# Anywhere else (a terminal, no systemd, no sudo) it starts with nohup, as before.
#
#   pid="$(forward_unit_start UNIT LOGFILE -- command args...)"
# Prints the PID of the command; always returns 0. Variables named in
# FORWARD_UNIT_ENV (plus PATH, HOME, KUBECONFIG) are passed to the command.
###############################################################################

forward_unit_wanted() {
    [[ -d /run/systemd/system ]] || return 1
    command -v systemd-run >/dev/null 2>&1 || return 1
    # only when started from inside a service (the backend), not from a terminal
    grep -Eq '/[^/]+\.service$' /proc/self/cgroup 2>/dev/null || return 1
    [[ "$(id -u)" == 0 ]] && return 0
    sudo -n true >/dev/null 2>&1
}

forward_unit_start() {
    local unit="$1" log="$2" name pid i
    local -a pre=() envs=()
    shift 2
    [[ "${1:-}" == "--" ]] && shift

    if forward_unit_wanted; then
        [[ "$(id -u)" == 0 ]] || pre=(sudo -n)
        for name in PATH HOME KUBECONFIG ${FORWARD_UNIT_ENV:-}; do
            [[ -n "${!name:-}" ]] && envs+=("--setenv=${name}=${!name}")
        done
        ${pre[@]+"${pre[@]}"} systemctl stop "${unit}" >/dev/null 2>&1 || true
        ${pre[@]+"${pre[@]}"} systemctl reset-failed "${unit}" >/dev/null 2>&1 || true
        : > "${log}"
        if ${pre[@]+"${pre[@]}"} systemd-run --quiet --collect --unit="${unit}" \
               --uid="$(id -u)" --gid="$(id -g)" \
               --property=WorkingDirectory="${PWD}" \
               --property=StandardOutput="append:${log}" \
               --property=StandardError="append:${log}" \
               ${envs[@]+"${envs[@]}"} -- "$@" >/dev/null 2>>"${log}"
        then
            for i in {1..30}; do
                pid="$(systemctl show -p MainPID --value "${unit}" 2>/dev/null || true)"
                if [[ "${pid}" =~ ^[1-9][0-9]*$ ]]; then
                    echo "[INFO] Runs as its own unit ${unit}: a RunShore restart does not stop it" >&2
                    printf '%s\n' "${pid}"
                    return 0
                fi
                sleep 0.1
            done
        fi
        echo "[WARN] systemd-run could not start ${unit}; starting it the plain way (a RunShore restart stops it)" >&2
    fi

    nohup "$@" > "${log}" 2>&1 < /dev/null &
    printf '%s\n' "$!"
    return 0
}
