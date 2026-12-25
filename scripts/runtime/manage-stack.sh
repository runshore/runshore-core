#!/usr/bin/env bash

# Database Assessment Platform
# Application Process Controller
#
# Runtime policy:
#
#   $0
#       Normal start.
#       - No rebuild
#       - Does NOT start minikube
#       - Does NOT start Docker Desktop
#       - Force-cleans application ports 8080 and 9999
#       - Stops stale RunShore Vite processes by executable + repository cwd
#       - Starts Go backend + Node proxy + Vite frontend
#
#   $0 full
#       Full application rebuild.
#       - Force-cleans application ports 8080 and 9999
#       - Rebuilds frontend
#       - Rebuilds Go backend
#       - Starts application
#
#       - Then starts application
#
#   $0 stop
#       Stops application processes only, including all RunShore Vite instances.
#       Also stops a leftover TEI port-forward (svc/tei-embeddings, local port 18080)
#       from RAG index builds. Other port-forwards (PMM, Splunk Web) are managed
#       elsewhere: they are listed, never stopped. The same applies to reset.
#
#   $0 reset
#       Stops application, then starts normally without rebuilding.
#
#   $0 status
#       Shows application process status.
#
# IMPORTANT:
#   This script deliberately does NOT automatically start infrastructure.
#   Infrastructure lifecycle is managed separately from application startup.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

LOG_DIR="${REPO_ROOT}/logs"

FRONTEND_DIR="${REPO_ROOT}/ui/frontend"
BACKEND_DIR="${REPO_ROOT}/ui/backend"

PROXY_SIGNATURE="src/server/proxy.js"
GO_SIGNATURE="./database-assessment-platform"

FRONTEND_PORT=5173
PROXY_PORT=9999
BACKEND_PORT=8080



###############################################################################
# Logging
###############################################################################

mkdir -p "${LOG_DIR}"


###############################################################################
# Process detection
###############################################################################

# Match processes by both command signature and working directory. This is
# important on developer machines where other repositories may also run Vite,
# Node proxies, or Go services.
process_cwd() {
    local PID="$1"
    lsof -a -p "${PID}" -d cwd -Fn 2>/dev/null |
        sed -n 's/^n//p' |
        head -n 1
}

processes_in_directory_matching() {
    local SIGNATURE="$1"
    local EXPECTED_DIR="$2"
    local PID COMMAND CWD

    while read -r PID COMMAND; do
        [[ "${PID}" =~ ^[0-9]+$ ]] || continue

        case "${COMMAND}" in
            *"${SIGNATURE}"*) ;;
            *) continue ;;
        esac

        CWD="$(process_cwd "${PID}")"
        [[ "${CWD}" == "${EXPECTED_DIR}" ]] && printf '%s\n' "${PID}"
    done < <(ps -axo pid=,command=)
}

frontend_process_pids() {
    local PID COMMAND CWD

    while read -r PID COMMAND; do
        [[ "${PID}" =~ ^[0-9]+$ ]] || continue

        case "${COMMAND}" in
            *"/node_modules/.bin/vite"*|*"/node_modules/vite/bin/vite.js"*|*"npm run dev"*|*"npm-cli.js run dev"*)
                CWD="$(process_cwd "${PID}")"
                [[ "${CWD}" == "${FRONTEND_DIR}" ]] && printf '%s\n' "${PID}"
                ;;
        esac
    done < <(ps -axo pid=,command=)
}

terminate_pid_list() {
    local LABEL="$1"
    local PID_LIST="$2"
    local PID REMAINING=""

    [[ -n "${PID_LIST}" ]] || return 0

    printf '[CLEAN] Sending SIGTERM to %s process(es): %s\n' "${LABEL}" "$(echo "${PID_LIST}" | tr '\n' ' ')"
    kill ${PID_LIST} 2>/dev/null || true
    sleep 1

    for PID in ${PID_LIST}; do
        if kill -0 "${PID}" 2>/dev/null; then
            REMAINING+="${PID} "
        fi
    done

    if [[ -n "${REMAINING}" ]]; then
        printf '[CLEAN] %s process(es) did not exit; sending SIGKILL: %s\n' "${LABEL}" "${REMAINING}"
        kill -9 ${REMAINING} 2>/dev/null || true
        sleep 1
    fi
}

clean_frontend_processes() {
    local PIDS
    PIDS="$(frontend_process_pids | sort -un | tr '\n' ' ')"

    if [[ -z "${PIDS// /}" ]]; then
        printf '%s\n' "[OK] No RunShore Vite/frontend processes found."
        return 0
    fi

    terminate_pid_list "RunShore Vite/frontend" "${PIDS}"

    PIDS="$(frontend_process_pids | sort -un | tr '\n' ' ')"
    if [[ -n "${PIDS// /}" ]]; then
        printf '[ERROR] RunShore frontend processes remain: %s\n' "${PIDS}"
        return 1
    fi

    printf '%s\n' "[OK] RunShore Vite/frontend processes stopped."
}

frontend_running() {
    [[ -n "$(frontend_process_pids)" ]]
}

proxy_running() {
    [[ -n "$(processes_in_directory_matching "${PROXY_SIGNATURE}" "${FRONTEND_DIR}")" ]] \
        || [[ -n "$(app_listeners "${PROXY_PORT}")" ]]   # dbplat-lima-safe-ports: not Lima's forwarder
}

backend_running() {
    [[ -n "$(processes_in_directory_matching "${GO_SIGNATURE}" "${BACKEND_DIR}")" ]] \
        || [[ -n "$(app_listeners "${BACKEND_PORT}")" ]]   # dbplat-lima-safe-ports: not Lima's forwarder
}


###############################################################################
# Status
###############################################################################

status_check() {
    # dbplat-lima-safe-ports: on the Mac, a running Lima VM forwards the RunShore
    # ports to the Linux copy -- show that instead of a misleading ACTIVE.
    local lima_any=0
    status_line() {   # <label> <running-function> <port>
        if "$2"; then
            printf '%-22s: %s\n' "$1" "ACTIVE"
        elif lima_holds_ports "$3"; then
            printf '%-22s: %s\n' "$1" "LINUX VM (Lima)"; lima_any=1
        else
            printf '%-22s: %s\n' "$1" "OFFLINE"
        fi
    }

    printf '\n'
    printf '%s\n' "=== CURRENT APPLICATION RUNTIME PROFILE ==="

    status_line "Node Proxy Server" proxy_running "${PROXY_PORT}"
    status_line "Vite/React UI" frontend_running "${FRONTEND_PORT}"
    status_line "Go Core Platform" backend_running "${BACKEND_PORT}"

    if [[ ${lima_any} -eq 1 ]]; then
        printf '\n'
        printf '%s\n' "LINUX VM (Lima): the port is forwarded to the Linux copy of RunShore;"
        printf '%s\n' "127.0.0.1:${FRONTEND_PORT} in the browser is Linux. Mac copy: limactl stop runshore-linux first."
    fi

    printf '\n'
    printf '%s\n' "Infrastructure is NOT managed by normal application startup."
    printf '%s\n' "=============================================="
    printf '\n'
}


###############################################################################
# Force-kill application ports
#
# This is intentionally aggressive.
#
# Port ownership is the source of truth here rather than process signatures.
# This prevents stale Go/Node processes from surviving a previous session
# and blocking startup.
###############################################################################

# dbplat-lima-safe-ports (23 Nov 2026): act only on processes LISTENING on the
# port (never on clients such as the browser), and never on Lima's port
# forwarder. On the Mac, Lima forwards 5173/9999/8080 to the Linux VM; killing
# its forwarder took the whole VM down. Docs: docs/troubleshooting.md.
port_listeners() {
    lsof -nP -iTCP:"$1" -sTCP:LISTEN -t 2>/dev/null | sort -u || true
}

is_lima_process() {
    local cmd
    cmd="$(ps -o command= -p "$1" 2>/dev/null || true)"
    [[ "${cmd}" == *limactl* || "${cmd}" == *"/.lima/"* || "${cmd}" == *hostagent* ]]
}

lima_holds_ports() {
    local p pid
    for p in "$@"; do
        for pid in $(port_listeners "${p}"); do
            is_lima_process "${pid}" && return 0
        done
    done
    return 1
}

app_listeners() {   # listeners on the port that are NOT Lima
    local pid out=""
    for pid in $(port_listeners "$1"); do
        is_lima_process "${pid}" || out="${out} ${pid}"
    done
    printf '%s' "${out# }"
}

kill_port_processes() {
    local PORT="$1"
    local PIDS LIMA="" pid

    for pid in $(port_listeners "${PORT}"); do
        is_lima_process "${pid}" && LIMA="${LIMA} ${pid}"
    done
    if [[ -n "${LIMA}" ]]; then
        printf '%s\n' "[SKIP] Port ${PORT} is forwarded by the Lima VM (pid${LIMA}) -- not killed. To free it: limactl stop runshore-linux"
    fi

    PIDS="$(app_listeners "${PORT}")"

    if [[ -z "${PIDS}" ]]; then
        [[ -z "${LIMA}" ]] && printf '%s\n' "[OK] Port ${PORT} is already free."
        return 0
    fi

    printf '%s\n' "[CLEAN] Force-killing process(es) listening on port ${PORT}: ${PIDS}"

    # First attempt normal termination.
    kill ${PIDS} 2>/dev/null || true

    sleep 1

    # Anything still listening gets SIGKILL (Lima's forwarder is never included).
    PIDS="$(app_listeners "${PORT}")"

    if [[ -n "${PIDS}" ]]; then
        printf '%s\n' "[CLEAN] Port ${PORT} still occupied -- sending SIGKILL: ${PIDS}"
        kill -9 ${PIDS} 2>/dev/null || true
        sleep 1
    fi

    if [[ -n "$(app_listeners "${PORT}")" ]]; then
        printf '%s\n' "[ERROR] Unable to free port ${PORT}."
        return 1
    fi

    printf '%s\n' "[OK] Port ${PORT} freed."
}


###############################################################################
# Force-clean application runtime
#
# 8080 = Go backend
# 9999 = Node proxy
#
# We also clean their known process signatures so orphaned processes that
# temporarily release/rebind a socket cannot survive the reset.
###############################################################################

force_clean_application() {
    printf '\n'
    printf '%s\n' "=== FORCE CLEAN APPLICATION RUNTIME ==="

    kill_port_processes "${BACKEND_PORT}"
    kill_port_processes "${PROXY_PORT}"

    printf '%s\n' "[CLEAN] Removing stale RunShore application processes..."

    # Scope process-signature cleanup to the expected repository working
    # directory. Other projects' Vite, Node and Go processes are untouched.
    terminate_pid_list "RunShore Go backend" \
        "$(processes_in_directory_matching "${GO_SIGNATURE}" "${BACKEND_DIR}" | sort -un | tr '\n' ' ')"

    terminate_pid_list "RunShore Node proxy" \
        "$(processes_in_directory_matching "${PROXY_SIGNATURE}" "${FRONTEND_DIR}" | sort -un | tr '\n' ' ')"

    # Vite may have been started several times and may be listening on 5173,
    # 5174, 5175, etc. Discover it by executable signature AND frontend cwd,
    # not by killing whichever process happens to own port 5173.
    clean_frontend_processes

    sleep 1

    # Final authoritative port check.
    kill_port_processes "${BACKEND_PORT}"
    kill_port_processes "${PROXY_PORT}"

    printf '%s\n' "=== APPLICATION RUNTIME CLEAN ==="
    printf '\n'
}


###############################################################################
# Stop application
###############################################################################

###############################################################################
# TEI port-forward (RAG index builds)
###############################################################################

# A RAG index build starts "kubectl port-forward svc/tei-embeddings 18080:80" by
# hand and nothing stops it afterwards, so it keeps port 18080 and a dead tunnel
# to a pod that is meant to be scaled to 0. Stop only that one, matched by its
# executable (kubectl) and its target. PMM and Splunk Web run their own managed,
# self-restarting port-forwards: those are listed for information, never stopped.
kubectl_portforward_lines() {   # "pid command" for each kubectl port-forward
    ps -axo pid=,command= | awk '$2 ~ /(^|\/)kubectl$/ && /port-forward/ && !/awk/' || true
}

stop_tei_portforward() {
    local PIDS
    PIDS="$(kubectl_portforward_lines | awk '/svc\/tei-embeddings/ {print $1}' | sort -un | tr '\n' ' ')"
    [[ -n "${PIDS// /}" ]] || return 0
    printf '%s\n' "[STOP] TEI port-forward (svc/tei-embeddings)..."
    terminate_pid_list "TEI port-forward" "${PIDS}"
}

report_other_portforwards() {
    local OTHERS
    OTHERS="$(kubectl_portforward_lines | grep -v 'svc/tei-embeddings' || true)"
    [[ -n "${OTHERS}" ]] || return 0
    printf '%s\n' "[INFO] Other kubectl port-forwards are still running (managed elsewhere, not stopped here):"
    printf '%s\n' "${OTHERS}" | sed 's/^/       /'
}

shutdown_stack() {
    printf '\n'
    printf '%s\n' "=== STOPPING APPLICATION ==="



    if frontend_running; then
        printf '%s\n' "[STOP] RunShore Vite/frontend..."
        clean_frontend_processes
    fi

    if proxy_running; then
        printf '%s\n' "[STOP] Node proxy..."

        terminate_pid_list "RunShore Node proxy" \
            "$(processes_in_directory_matching "${PROXY_SIGNATURE}" "${FRONTEND_DIR}" | sort -un | tr '\n' ' ')"
        kill_port_processes "${PROXY_PORT}"
    fi

    if backend_running; then
        printf '%s\n' "[STOP] Go backend..."

        terminate_pid_list "RunShore Go backend" \
            "$(processes_in_directory_matching "${GO_SIGNATURE}" "${BACKEND_DIR}" | sort -un | tr '\n' ' ')"
        kill_port_processes "${BACKEND_PORT}"
    fi

    sleep 1

    # Final cleanup of application ports.
    kill_port_processes "${BACKEND_PORT}"
    kill_port_processes "${PROXY_PORT}"

    stop_tei_portforward
    report_other_portforwards

    printf '\n'
    printf '%s\n' "[OK] Application stopped."
    printf '\n'

    status_check
}


###############################################################################
# Validate repository layout
###############################################################################

validate_layout() {
    if [[ ! -d "${FRONTEND_DIR}" ]]; then
        printf '%s\n' "[ERROR] Frontend directory not found:"
        printf '%s\n' "        ${FRONTEND_DIR}"
        exit 1
    fi

    if [[ ! -d "${BACKEND_DIR}" ]]; then
        printf '%s\n' "[ERROR] Backend directory not found:"
        printf '%s\n' "        ${BACKEND_DIR}"
        exit 1
    fi

    if [[ ! -f "${FRONTEND_DIR}/package.json" ]]; then
        printf '%s\n' "[ERROR] Frontend package.json not found:"
        printf '%s\n' "        ${FRONTEND_DIR}/package.json"
        exit 1
    fi

    if [[ ! -f "${BACKEND_DIR}/go.mod" ]]; then
        printf '%s\n' "[ERROR] Backend go.mod not found:"
        printf '%s\n' "        ${BACKEND_DIR}/go.mod"
        exit 1
    fi
}


###############################################################################
# Full rebuild
#
# This deliberately rebuilds BOTH application planes:
#
#   React/Vite frontend
#   Go backend
#
# It does NOT start infrastructure.
###############################################################################

rebuild_application() {
    printf '\n'
    printf '%s\n' "=== FULL APPLICATION REBUILD ==="

    validate_layout

    printf '\n'
    printf '%s\n' "[BUILD] React/Vite frontend..."
    cd "${FRONTEND_DIR}"

    npm run build

    printf '\n'
    printf '%s\n' "[BUILD] Go backend..."
    cd "${BACKEND_DIR}"

    go build -o database-assessment-platform .

    printf '\n'
    printf '%s\n' "[OK] Full application rebuild completed."
    printf '\n'
}


###############################################################################
# Start application
###############################################################################

# First start on a fresh install: create settings files that ship only as
# FILE.env.example (they hold passwords): copy the example; every __GENERATE__
# becomes a new random password; readable only by you. Existing files are
# never touched (re-running changes nothing).
ensure_config_files() {
    local root ex target line n=0
    root="$(cd "${SCRIPT_DIR}/../.." && pwd)"
    while IFS= read -r ex; do
        target="${ex%.example}"
        [[ -f "${target}" ]] && continue
        (
            umask 077
            while IFS= read -r line || [[ -n "${line}" ]]; do
                while [[ "${line}" == *__GENERATE__* ]]; do
                    line="${line/__GENERATE__/$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')}"
                done
                printf '%s\n' "${line}"
            done < "${ex}" > "${target}"
        )
        n=$((n + 1))
    done < <(find "${root}" -name '*.env.example' -not -path '*/node_modules/*' -not -path '*/shared/secrets/*' -not -path '*/.git/*' 2>/dev/null)
    [[ ${n} -gt 0 ]] && printf '[SETUP] created %s settings file(s) from their .example (first run only)\n' "${n}"
    return 0
}

# First start on a fresh install: an EMPTY secrets file (no values) so scripts
# that read it do not stop on a missing file. Setup and ADMIN fill it in.
ensure_secrets_file() {
    local root file
    root="$(cd "${SCRIPT_DIR}/../.." && pwd)"
    file="${root}/shared/secrets/runtime/secrets.env"
    [[ -f "${file}" ]] && return 0
    mkdir -p "$(dirname "${file}")"
    ( umask 077; printf '# Created on first start. Values are saved here by setup and ADMIN.\n' > "${file}" )
    printf '[SETUP] created empty %s (first run only)\n' "${file#"${root}"/}"
}

# First run on a fresh install: install the npm packages the UI and proxy need.
ensure_node_modules() {
    local root dir
    root="$(cd "${SCRIPT_DIR}/../.." && pwd)"
    for dir in "${root}/ui/frontend" "${root}/ui"; do
        [[ -f "${dir}/package.json" ]] || continue
        [[ -d "${dir}/node_modules" ]] && continue
        printf '[SETUP] installing npm packages in %s (first run only)...\n' "${dir#"${root}"/}"
        if [[ -f "${dir}/package-lock.json" ]]; then
            ( cd "${dir}" && npm ci --no-audit --no-fund )
        else
            ( cd "${dir}" && npm install --no-audit --no-fund )
        fi
    done
}

startup_stack() {
    ensure_node_modules
    ensure_secrets_file
    ensure_config_files
    local REBUILD="${1:-false}"

    validate_layout

    #
    # Infrastructure deliberately excluded.
    #
    # DO NOT call:
    #   minikube start
    #   open -a Docker
    #
    # Normal application startup must remain lightweight.
    #

    # dbplat-lima-safe-ports: on the Mac, a running Lima VM forwards these ports
    # to the Linux copy of RunShore. Starting the Mac copy too would clash.
    if lima_holds_ports "${FRONTEND_PORT}" "${PROXY_PORT}" "${BACKEND_PORT}"; then
        printf '%s\n' "[STOP] The Lima VM is forwarding the RunShore ports on this Mac: 127.0.0.1:${FRONTEND_PORT} is the Linux copy."
        printf '%s\n' "       Starting the Mac copy as well would clash. Stop the VM first: limactl stop runshore-linux"
        exit 1
    fi

    if [[ "${REBUILD}" == "true" ]]; then
        rebuild_application
    fi

    force_clean_application

    printf '%s\n' "=== STARTING APPLICATION ==="

    mkdir -p "${LOG_DIR}"

    ###########################################################################
    # Node proxy :9999
    ###########################################################################

    printf '%s\n' "[START] Node Proxy Server :${PROXY_PORT}"

    cd "${FRONTEND_DIR}"

    nohup node src/server/proxy.js \
        > "${LOG_DIR}/proxy-daemon.log" 2>&1 < /dev/null &

    ###########################################################################
    # Vite frontend :5173
    ###########################################################################

    printf '%s\n' "[START] Vite/React UI :${FRONTEND_PORT}"

    cd "${FRONTEND_DIR}"

    nohup npm run dev \
        > "${LOG_DIR}/frontend-ui.log" 2>&1 < /dev/null &   # dbplat-no-tty: Vite must not read the terminal (read EIO -> exits)

    ###########################################################################
    # Go backend :8080
    ###########################################################################

    printf '%s\n' "[START] Go Core Platform :${BACKEND_PORT}"

    cd "${BACKEND_DIR}"

    #
    # If the binary doesn't exist, build it even during a normal start.
    # This is not considered a rebuild because it only establishes the
    # required executable when one is missing.
    #
    # NOTE: this script's own documented policy (see header comment)
    # deliberately keeps plain start / reset fast and rebuild-free --
    # use `scripts/runtime/manage-stack.sh full` when Go backend source has changed
    # and needs to be picked up. (This session briefly changed this to
    # always rebuild unconditionally, which broke that documented
    # contract for both plain start and reset -- reverted.)
    #
    if [[ ! -x "./database-assessment-platform" ]]; then
        printf '%s\n' "[BUILD] Go binary missing -- building required executable..."
        go build -o database-assessment-platform .
    fi

    # AI assistant credentials: ADMIN writes the canonical secrets.env.
    # The Go settings reader loads that file directly, so do not source it
    # here: it contains other customer credentials. Keep the older
    # anthropic.env path working for existing installations.
    # The key is never printed. Placeholder values count as "not configured".
    # ADMIN secrets.env: canonical Anthropic credential store
    AI_ENV_FILE="${REPO_ROOT}/shared/secrets/runtime/secrets.env"
    LEGACY_AI_ENV_FILE="${REPO_ROOT}/shared/secrets/runtime/anthropic.env"
    if [[ -f "${AI_ENV_FILE}" ]] &&
       grep -qE '^ANTHROPIC_API_KEY=.+' "${AI_ENV_FILE}" &&
       ! grep -qE '^ANTHROPIC_(API_KEY|MODEL)=REPLACE_ME' "${AI_ENV_FILE}"; then
        printf '%s\n' "[INFO] AI assistant: configured (ADMIN secrets.env)"
        AI_ENV_LOAD=0
    elif [[ -f "${LEGACY_AI_ENV_FILE}" ]] &&
         grep -qE '^ANTHROPIC_API_KEY=.+' "${LEGACY_AI_ENV_FILE}" &&
         ! grep -qE '^ANTHROPIC_(API_KEY|MODEL)=REPLACE_ME' "${LEGACY_AI_ENV_FILE}"; then
        printf '%s\n' "[INFO] AI assistant: configured (legacy anthropic.env)"
        AI_ENV_FILE="${LEGACY_AI_ENV_FILE}"
        AI_ENV_LOAD=1
    else
        printf '%s\n' "[INFO] AI assistant: not configured (add the Anthropic API key in ADMIN)"
        AI_ENV_LOAD=0
    fi

    # Ask AI / Learn sources: a release package has the reviewed corpus in
    # knowledge_bundle/ (built by package_release.sh); a developer checkout has
    # none, so the backend reads docs/ and patch_scripts/ directly.
    KNOWLEDGE_DIR=""
    if [[ -d "${REPO_ROOT}/knowledge_bundle/docs" ]]; then
        KNOWLEDGE_DIR="${REPO_ROOT}/knowledge_bundle"
        printf '%s\n' "[INFO] Ask AI / Learn sources: knowledge_bundle/ (release corpus)"
    else
        printf '%s\n' "[INFO] Ask AI / Learn sources: docs/ and patch_scripts/ (developer checkout)"
    fi

    (
        if [[ -n "${KNOWLEDGE_DIR}" ]]; then
            export RUNSHORE_KNOWLEDGE_DIR="${KNOWLEDGE_DIR}"
        else
            unset RUNSHORE_KNOWLEDGE_DIR
        fi
        if [[ "${AI_ENV_LOAD}" == "1" ]]; then
            set -a
            # shellcheck disable=SC1090
            . "${AI_ENV_FILE}"
            set +a
        fi
        nohup ./database-assessment-platform \
            > "${LOG_DIR}/go-core.log" 2>&1 < /dev/null &
    )

    sleep 2

    printf '\n'
    printf '%s\n' "=== APPLICATION START COMPLETE ==="
    printf '\n'

    status_check
}



###############################################################################
# Main
###############################################################################

case "${1:-start}" in

    start)
        # Explicit compatibility alias.
        # No rebuild. No infrastructure startup.
        startup_stack false
        ;;

    full)
        startup_stack true
        ;;

    stop|shutdown)
        shutdown_stack
        ;;

    reset)
        # dbplat-stop-inflight: stop what is running (assessments, restores, tests,
        # workloads) before restarting the app; databases and monitoring are kept
        bash "${SCRIPT_DIR}/stop_inflight.sh" || true
        shutdown_stack
        startup_stack false
        ;;

    status)
        status_check
        ;;

    *)
        printf '\n'
        printf '%s\n' "Usage:"
        printf '%s\n' "  $0                 Start normally (default)"
        printf '%s\n' "  $0 start           Start normally"
        printf '%s\n' "  $0 full            Rebuild frontend + backend, then start"
        printf '%s\n' "  $0 stop            Stop application only"
        printf '%s\n' "  $0 reset           Stop + start without rebuilding"
        printf '%s\n' "  $0 status          Show application status"
        printf '\n'
        printf '%s\n' "Runtime policy:"
        printf '%s\n' "  Normal startup does NOT start minikube."
        printf '%s\n' "  Normal startup does NOT start Docker Desktop."
        printf '%s\n' "  'full' rebuilds application code only."
        printf '\n'
        exit 1
        ;;

esac
