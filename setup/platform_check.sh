# setup/platform_check.sh -- sourced by setup.sh.
# Setup saves credentials through the platform's API, so the platform must be
# running -- and it must be THIS copy, or the credentials would be saved
# somewhere else (another folder, a test container) and be lost.
PLATFORM_ROOT="${PLATFORM_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PLATFORM_API="${DBPLAT_API_URL:-http://127.0.0.1:8080}"
PLATFORM_LOG="${PLATFORM_ROOT}/logs/setup-platform-start.log"

platform_api_up() {
    [[ "$(curl -s -o /dev/null -w '%{http_code}' -m 3 "${PLATFORM_API}/api/v1/admin/credentials?scope=docker" 2>/dev/null || true)" == 200 ]]
}

# the folder of the process serving the API port (empty if unknown)
platform_owner_dir() {
    local port pid
    port="${PLATFORM_API##*:}"; port="${port%%/*}"
    pid="$(lsof -ti "tcp:${port}" -sTCP:LISTEN 2>/dev/null | head -1 || true)"
    [[ -n "${pid}" ]] || return 0
    lsof -a -p "${pid}" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1 || true
}

platform_wait_up() { # seconds
    local i
    for i in $(seq 1 "$(( $1 / 2 ))"); do
        platform_api_up && return 0
        sleep 2
    done
    return 1
}

ensure_platform_running() {
    if [[ -n "${DBPLAT_API_URL:-}" ]]; then
        printf 'Platform:  %s (DBPLAT_API_URL -- not started by setup)\n' "${PLATFORM_API}"
        return 0
    fi
    if platform_api_up; then
        local owner
        owner="$(platform_owner_dir)"
        case "${owner}" in
            "${PLATFORM_ROOT}"|"${PLATFORM_ROOT}"/*)
                printf 'Platform:  running (this folder)\n'
                return 0 ;;
        esac
        printf '\nWARNING: a platform is already answering on %s, but not from this folder\n' "${PLATFORM_API}"
        printf '         (it runs from: %s).\n' "${owner:-unknown, e.g. a container}"
        printf '         Credentials entered now would be saved THERE, not in this copy.\n'
        local a=""
        read -r -p "Continue anyway? (y/N) " a < "${PLATFORM_TTY:-/dev/tty}" || true
        [[ "${a}" == y || "${a}" == Y ]]
        return
    fi
    printf 'Platform:  not running -- starting it (the first start builds it: a few minutes)...\n'
    mkdir -p "$(dirname "${PLATFORM_LOG}")"
    local ms="${PLATFORM_ROOT}/scripts/runtime/manage-stack.sh"
    bash "${ms}" start >"${PLATFORM_LOG}" 2>&1 || true
    if ! platform_wait_up 30; then
        bash "${ms}" full >>"${PLATFORM_LOG}" 2>&1 || true
        if ! platform_wait_up 120; then
            printf 'The platform did not start. Last lines of %s:\n' "${PLATFORM_LOG}"
            tail -15 "${PLATFORM_LOG}" | sed 's/^/  /'
            return 1
        fi
    fi
    printf 'Platform:  started (log: %s)\n' "${PLATFORM_LOG#"${PLATFORM_ROOT}"/}"
}
