#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
#
# Platform Orchestration Next
#
# Standard Header Bootstrap
#
################################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

cd "${REPO_ROOT}"

mkdir -p shared/bootstrap

################################################################################
# bootstrap.sh
################################################################################

cat > shared/bootstrap/bootstrap.sh <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
# Repository Discovery
################################################################################

bootstrap_find_repo_root() {

    local dir="$PWD"

    while [[ "$dir" != "/" ]]; do

        if [[ -d "$dir/.git" ]] &&
           [[ -d "$dir/db" ]] &&
           [[ -d "$dir/platform" ]] &&
           [[ -d "$dir/shared" ]]; then

            printf '%s\n' "$dir"
            return 0
        fi

        dir="$(dirname "$dir")"

    done

    echo "Repository root not found." >&2
    exit 1
}

################################################################################

export REPO_ROOT
REPO_ROOT="$(bootstrap_find_repo_root)"

################################################################################
# Framework
################################################################################

source "${REPO_ROOT}/shared/bootstrap/kernel.sh"
source "${REPO_ROOT}/shared/bootstrap/logging.sh"
source "${REPO_ROOT}/shared/bootstrap/runtime.sh"

################################################################################
EOF

chmod +x shared/bootstrap/bootstrap.sh

################################################################################
# kernel.sh
################################################################################

cat > shared/bootstrap/kernel.sh <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

export LC_ALL=C
export LANG=C

readonly PLATFORM_VERSION="next"
EOF

chmod +x shared/bootstrap/kernel.sh

################################################################################
# logging.sh
################################################################################

cat > shared/bootstrap/logging.sh <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

log_info() {

    printf '[INFO] %s\n' "$*"

}

log_warn() {

    printf '[WARN] %s\n' "$*"

}

log_error() {

    printf '[ERROR] %s\n' "$*" >&2

}

log_success() {

    printf '[ OK ] %s\n' "$*"

}
EOF

chmod +x shared/bootstrap/logging.sh

################################################################################
# runtime.sh
################################################################################

cat > shared/bootstrap/runtime.sh <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

export PLATFORM_RUNTIME="${REPO_ROOT}/platform/runtime"

mkdir -p "${PLATFORM_RUNTIME}"
EOF

chmod +x shared/bootstrap/runtime.sh

echo
echo "Bootstrap framework installed."
echo

tree shared/bootstrap
