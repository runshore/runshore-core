#!/usr/bin/env bash
# >>> dbplat-term >>>
# The wizard closes at once without a proper TERM (e.g. docker exec without -e TERM).
case "${TERM:-}" in ''|dumb|unknown) TERM=xterm-256color; export TERM ;; esac
# <<< dbplat-term <<<
# >>> dbplat-tool-path >>>
# Tools installed outside the default PATH (e.g. Go in /usr/local/go/bin) must be
# found even when the login profile was not loaded (docker exec ... bash -c).
for _dbplat_d in /usr/local/go/bin "$HOME/go/bin" /usr/local/bin /snap/bin /opt/homebrew/bin; do
  case ":$PATH:" in *":$_dbplat_d:"*) ;; *) [ -d "$_dbplat_d" ] && PATH="$_dbplat_d:$PATH" ;; esac
done
export PATH
# <<< dbplat-tool-path <<<

set -euo pipefail

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"
bash "$SCRIPT_DIR/env_files.sh"   # runshore-env-files: create missing shared/env/*.env from templates
INSTALL_DIR="$SCRIPT_DIR/../scripts/install"
# shellcheck source=../scripts/install/versions.env
source "$INSTALL_DIR/versions.env"

SUPPORTED_GO_MAJOR="${RUNSHORE_GO_VERSION%%.*}"
SUPPORTED_GO_MINOR="$(printf '%s' "$RUNSHORE_GO_VERSION" | cut -d. -f2)"

fail() {
    printf 'SETUP BOOTSTRAP ERROR: %s\n' "$*" >&2
    exit 1
}

cleanup() {
    if command -v stty >/dev/null 2>&1; then
        stty sane 2>/dev/null || true
    fi
}

trap cleanup EXIT INT TERM

PREREQS="$SCRIPT_DIR/../scripts/install/check_prereqs.sh"
LINUX_INSTALLER="$SCRIPT_DIR/../scripts/install/install_prereqs_linux.sh"
MAC_BOOTSTRAP="$INSTALL_DIR/macos_lima.sh"
OS_NAME="$(uname -s)"
case "$OS_NAME" in
    Darwin)
        [[ -f "$MAC_BOOTSTRAP" ]] || fail "macOS Lima bootstrap is missing: $MAC_BOOTSTRAP"
        # macOS is the Lima host. The application and shared setup engine run
        # inside Ubuntu, exactly as they do on native Linux and WSL 2.
        exec bash "$MAC_BOOTSTRAP"
        ;;
    Linux) ;;
    MINGW*|MSYS*|CYGWIN*) fail "Run the Windows host preparation script, then run setup/setup.sh inside Ubuntu ${UBUNTU_VERSION} (WSL 2)." ;;
    *) fail "unsupported operating system: $OS_NAME (supported: macOS host with Lima, Ubuntu/Debian, WSL 2)" ;;
esac
if [[ -f "$PREREQS" ]] && ! bash "$PREREQS"; then
    if [[ "$OS_NAME" == Linux && -f "$LINUX_INSTALLER" ]]; then
        answer="${SETUP_AUTO_INSTALL:-}"
        if [[ -z "$answer" ]]; then
            read -r -p "Install the missing tools now (scripts/install/install_prereqs_linux.sh)? (y/N) " answer </dev/tty || true
        fi
        [[ "$answer" == y || "$answer" == Y ]] || fail "required tools are missing -- install them with: bash scripts/install/install_prereqs_linux.sh"
        bash "$LINUX_INSTALLER" --only required,kubernetes,scripts || fail "the installer reported failures (see ~/dbplat-install.log)"
        export PATH="/usr/local/go/bin:/usr/local/bin:$PATH"
        bash "$PREREQS" || fail "required tools are still missing after installing"
    else
        fail "required tools are missing (marked with a cross above)"
    fi
fi



# Setup saves credentials through the platform: make sure THIS copy is running.
# shellcheck source=platform_check.sh
source "$SCRIPT_DIR/platform_check.sh"
ensure_platform_running || fail "the platform (this copy) must be running to save credentials"

for required_file in setup.go setup_test.go go.mod go.sum platform_check.sh; do
    if [[ ! -f "$required_file" ]]; then
        fail "required setup file is missing: $required_file"
    fi
done

if ! command -v go >/dev/null 2>&1; then
    fail "Go is not installed or is not available on PATH"
fi

GO_VERSION_OUTPUT="$(go version 2>/dev/null || true)"

if [[ ! "$GO_VERSION_OUTPUT" =~ go([0-9]+)\.([0-9]+) ]]; then
    fail "unable to determine Go version: $GO_VERSION_OUTPUT"
fi

GO_MAJOR="${BASH_REMATCH[1]}"
GO_MINOR="${BASH_REMATCH[2]}"

if [[ "$GO_MAJOR" -ne "$SUPPORTED_GO_MAJOR" || "$GO_MINOR" -ne "$SUPPORTED_GO_MINOR" ]]; then
    fail "Go ${SUPPORTED_GO_MAJOR}.${SUPPORTED_GO_MINOR}.x is required; detected: $GO_VERSION_OUTPUT"
fi

EXPECTED_GOMOD="$SCRIPT_DIR/go.mod"
ACTUAL_GOMOD="$(go env GOMOD 2>/dev/null || true)"

if [[ "$ACTUAL_GOMOD" != "$EXPECTED_GOMOD" ]]; then
    fail "Go module root mismatch. Expected $EXPECTED_GOMOD but Go reports $ACTUAL_GOMOD"
fi

MODULE_NAME="$(go list -m -f '{{.Path}}' 2>/dev/null || true)"

if [[ -z "$MODULE_NAME" ]]; then
    fail "unable to resolve the setup module"
fi

printf '\nDatabase Assessment Platform Setup\n'
printf '%s\n' '-----------------------------------'
printf 'Go:        %s\n' "$GO_VERSION_OUTPUT"
printf 'Module:    %s\n' "$MODULE_NAME"
printf 'Directory: %s\n\n' "$SCRIPT_DIR"

printf 'Verifying module dependencies...\n'
GOFLAGS="-mod=readonly" go mod verify

printf 'Running setup package tests...\n'
GOFLAGS="-mod=readonly" go test .

printf 'Running setup package vet...\n'
GOFLAGS="-mod=readonly" go vet .

printf 'Building setup application...\n'
mkdir -p "$SCRIPT_DIR/bin"

GOFLAGS="-mod=readonly" go build \
    -trimpath \
    -o "$SCRIPT_DIR/bin/setup_tui" \
    .

printf 'Launching setup application...\n\n'

# The wizard writes the chosen environment here; for a cloud, setup then
# connects that cloud's CLI from setup / ADMIN and checks it is ready to
# deploy (platform/lib/cloud_login.sh) -- the same check DEPLOY runs.
SETUP_RESULT="$(mktemp)"
rc=0
DBPLAT_SETUP_RESULT="$SETUP_RESULT" "$SCRIPT_DIR/bin/setup_tui" || rc=$?
CHOSEN_SCOPE="$(tr -d '[:space:]' < "$SETUP_RESULT" 2>/dev/null || true)"
rm -f "$SETUP_RESULT"
# >>> runshore-selected-environment-tools >>>
# Install database utilities and the cloud tools (Terraform, AWS, Azure, GCP CLIs) for every
# RunShore environment, so a cloud scope can be selected at any time.
if [[ $rc -eq 0 && "$OS_NAME" == Linux ]]; then
    INSTALL_GROUPS="clients,terraform,aws,azure,gcp"   # cloud tools are installed for every customer (all scopes stay selectable)
    PROVIDER_CLI=""
    case "$CHOSEN_SCOPE" in
        aws)
            PROVIDER_CLI="aws"
            ;;
        azure)
            PROVIDER_CLI="az"
            ;;
        gcp)
            PROVIDER_CLI="gcloud"
            ;;
    esac

    printf '\nInstalling tools for the selected environment (%s)...\n' "${CHOSEN_SCOPE:-local/Kubernetes}"
    bash "$LINUX_INSTALLER" --only "$INSTALL_GROUPS" \
        || fail "selected environment tools could not be installed (see ~/dbplat-install.log)"
    export PATH="/usr/local/go/bin:/usr/local/bin:$PATH"

    required_db_clients=(psql pg_dump pg_restore mysql mysqldump mongosh mongodump mongorestore java crictl sqsh)
    missing_db_clients=()
    for tool in "${required_db_clients[@]}"; do
        command -v "$tool" >/dev/null 2>&1 || missing_db_clients+=("$tool")
    done
    [[ ${#missing_db_clients[@]} -eq 0 ]] \
        || fail "RunShore client tools still missing after installation: ${missing_db_clients[*]}"

    if [[ -n "$PROVIDER_CLI" ]]; then
        command -v "$PROVIDER_CLI" >/dev/null 2>&1 \
            || fail "${PROVIDER_CLI} is missing after selected-provider installation"
        command -v terraform >/dev/null 2>&1 \
            || fail "Terraform is missing after selected-provider installation"
    fi
    # The other cloud tools are installed too; a gap here is reported, not fatal, for scopes not in use.
    missing_cloud_tools=()
    for tool in terraform aws az gcloud gke-gcloud-auth-plugin; do
        command -v "$tool" >/dev/null 2>&1 || missing_cloud_tools+=("$tool")
    done
    [[ ${#missing_cloud_tools[@]} -eq 0 ]] \
        || printf '[WARN] cloud tools still missing: %s (see ~/dbplat-install.log)\n' "${missing_cloud_tools[*]}"
fi
# <<< runshore-selected-environment-tools <<<

# Authenticate only after the selected provider's CLI has been installed.
if [[ $rc -eq 0 ]]; then
    case "$CHOSEN_SCOPE" in
        aws|azure|gcp)
            cleanup
            printf '\n'
            bash "$SCRIPT_DIR/../platform/lib/cloud_login.sh" "$CHOSEN_SCOPE" || rc=$?
            ;;
    esac
fi
# >>> runshore-sap-media-v1 >>>
# Linux / WSL 2: offer the customer's own SAP ASE installer (optional, only for Sybase): the same
# question and rules as macOS (scripts/install/sap_media_offer.sh); a local copy into
# software/sybase/media, checked and checksummed. RUNSHORE_SAP_ASE_INSTALLER=/path answers it
# unattended (empty = skip). On macOS, macos_lima.sh has already offered it (RUNSHORE_SAP_OFFERED=1).
# Never stops setup.
SAP_OFFER="$SCRIPT_DIR/../scripts/install/sap_media_offer.sh"
if [[ $rc -eq 0 && "${RUNSHORE_SAP_OFFERED:-0}" != 1 && -f "$SAP_OFFER" ]]; then
    cleanup
    if [[ -n "${RUNSHORE_SAP_ASE_INSTALLER+set}" ]] || ! { : </dev/tty; } 2>/dev/null; then
        bash "$SAP_OFFER" local "$SCRIPT_DIR/.." </dev/null || true
    else
        bash "$SAP_OFFER" local "$SCRIPT_DIR/.." </dev/tty || true
    fi
fi
# Podman only when an SAP installer is staged (here or by macos_lima.sh) and nothing else can build
# the Sybase image (scripts/install/sybase_prereqs.sh). Never stops setup.
SYBASE_PREREQS="$SCRIPT_DIR/../scripts/install/sybase_prereqs.sh"
if [[ $rc -eq 0 && "$OS_NAME" == Linux && -f "$SYBASE_PREREQS" ]]; then
    bash "$SYBASE_PREREQS" "$SCRIPT_DIR/.." || true
fi
# <<< runshore-sap-media-v1 <<<
# runshore-sap-guidance-v1: what the customer supplies for Sybase (SAP ASE) -- checks only
if [[ $rc -eq 0 && -f "$SCRIPT_DIR/../scripts/install/sap_status.sh" ]]; then
    bash "$SCRIPT_DIR/../scripts/install/sap_status.sh" || true
fi
# >>> dbplat-linux-service >>>
# Linux: offer to start RunShore at boot (systemd unit runshore-stack.service,
# scripts/install/runshore_service_linux.sh). Any Ubuntu/Debian host with systemd:
# VMware / Hyper-V / VirtualBox / cloud VM, Lima, or WSL 2. Idempotent.
SERVICE_SCRIPT="$SCRIPT_DIR/../scripts/install/runshore_service_linux.sh"
if [[ $rc -eq 0 && "$OS_NAME" == Linux && -f "$SERVICE_SCRIPT" && -d /run/systemd/system ]]; then
    if systemctl is-enabled --quiet runshore-stack.service 2>/dev/null; then
        printf '\nRunShore already starts at boot (runshore-stack.service).\n'
    else
        answer="${SETUP_INSTALL_SERVICE:-}"
        if [[ -z "$answer" ]]; then
            printf '\nStart RunShore automatically when this machine boots?\n'
            printf '  Adds the systemd service runshore-stack.service (asks for sudo). The running\n'
            printf '  copy moves under it, so the UI restarts once (about a minute).\n'
            read -r -p "Add the service? [y/N] (Type y and Enter. Do not paste other commands while this waits.) " answer </dev/tty || true
        fi
        if [[ "$answer" == y || "$answer" == Y ]]; then
            cleanup
            bash "$SERVICE_SCRIPT" install || printf 'The service was not added. Later: bash scripts/install/runshore_service_linux.sh install\n'
        else
            printf 'Not added. Later: bash scripts/install/runshore_service_linux.sh install\n'
        fi
    fi
fi
# <<< dbplat-linux-service <<<
exit $rc
