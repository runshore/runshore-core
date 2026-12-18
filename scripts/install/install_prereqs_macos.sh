#!/usr/bin/env bash
###############################################################################
# RunShore macOS host prerequisite installer.
# macOS is the Lima host only. The application, Go, Node.js, K3s and containerd
# run in the Ubuntu guest; Docker Desktop and Minikube are not installed.
###############################################################################
set -Eeuo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "[FAIL] this installer is for macOS hosts only" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=versions.env
source "${SCRIPT_DIR}/versions.env"

brew_bin=""
for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    [[ -x "$candidate" ]] && { brew_bin="$candidate"; break; }
done
if [[ -z "$brew_bin" ]]; then
    echo "[INFO] Homebrew is required to install Lima."
    echo "       Official instructions: https://brew.sh"
    echo "       Install Homebrew, open a new Terminal, then run setup again."
    exit 1
fi
eval "$("$brew_bin" shellenv)"

if command -v rg >/dev/null 2>&1; then
    echo "[OK] ripgrep already available: $(rg --version | head -1)"
else
    echo "[INSTALL] ripgrep (repository-wide diagnostic search tool)"
    "$brew_bin" install ripgrep
fi

command -v rg >/dev/null 2>&1 || { echo "[FAIL] ripgrep is still missing" >&2; exit 1; }
echo "[OK] ripgrep ready: $(rg --version | head -1)"

if command -v limactl >/dev/null 2>&1; then
    echo "[OK] Lima already installed: $(limactl --version)"
else
    echo "[INSTALL] Lima (macOS runs the Ubuntu guest; it does not run Kubernetes natively)"
    brew install lima
fi

# RunShore diagnostic scripts use ripgrep (rg).
if command -v rg >/dev/null 2>&1; then
    echo "[INFO] ripgrep already installed: $(rg --version | head -1)"
else
    brew install ripgrep
fi

command -v rg >/dev/null 2>&1 || { echo "[FAIL] ripgrep installation did not provide rg"; exit 1; }
echo "[OK] $(rg --version | head -1)"

command -v limactl >/dev/null 2>&1 || { echo "[FAIL] limactl is still missing" >&2; exit 1; }
echo "[OK] Lima ready: $(limactl --version)"
echo "[INFO] Ubuntu guest series: ${UBUNTU_VERSION}"
