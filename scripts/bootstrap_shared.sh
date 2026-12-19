#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
#
# Platform Orchestration Next
#
# Shared Bootstrap
#
################################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

cd "${REPO_ROOT}"

create_dir() {

    mkdir -p "$1"

    [[ -f "$1/.gitkeep" ]] || touch "$1/.gitkeep"

    echo "  ✓ $1"
}

echo
echo "============================================================"
echo " Shared Bootstrap"
echo "============================================================"
echo

################################################################################
# Shared Layout
################################################################################

create_dir shared
create_dir shared/bootstrap
create_dir shared/lib
create_dir shared/logging
create_dir shared/runtime
create_dir shared/utils

################################################################################
# Bootstrap Loader
################################################################################

cat > shared/bootstrap/bootstrap.sh <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
# Repository Discovery
################################################################################

find_repo_root() {

    local dir

    dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

    while [[ "$dir" != "/" ]]; do

        if [[ -d "$dir/.git" ]] &&
           [[ -d "$dir/db" ]] &&
           [[ -d "$dir/platform" ]] &&
           [[ -d "$dir/shared" ]]; then

            echo "$dir"
            return 0
        fi

        dir="$(dirname "$dir")"

    done

    echo "Unable to locate repository root." >&2
    exit 1
}

export REPO_ROOT
REPO_ROOT="$(find_repo_root)"

################################################################################
# Load Common Framework
################################################################################

source "${REPO_ROOT}/shared/bootstrap/kernel.sh"
EOF

chmod +x shared/bootstrap/bootstrap.sh

################################################################################
# Kernel
################################################################################

cat > shared/bootstrap/kernel.sh <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
# Common Logging
################################################################################

log_info() {

    printf '[INFO] %s\n' "$*"

}

log_warn() {

    printf '[WARN] %s\n' "$*"

}

log_error() {

    printf '[ERROR] %s\n' "$*" >&2

}

################################################################################
# Common Runtime
################################################################################

export LC_ALL=C
export LANG=C

################################################################################
EOF

chmod +x shared/bootstrap/kernel.sh

echo
echo "============================================================"
echo " Shared Bootstrap Complete"
echo "============================================================"
echo

tree shared
