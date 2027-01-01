#!/usr/bin/env bash
###############################################################################
# macos_lima.sh -- macOS customer entry point.
# Creates/reuses an isolated Lima Ubuntu VM, copies the customer source package
# into the guest, then runs the same setup/setup.sh used on Linux and WSL2.
#
# The VM has no host mounts. Only the RunShore web ports are forwarded.
# Existing VMs are not reconfigured; guest source updates require an explicit opt-in.
###############################################################################
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
# shellcheck source=versions.env
source "${SCRIPT_DIR}/versions.env"

VM="${RUNSHORE_LIMA_VM:-${RUNSHORE_LIMA_VM_NAME}}"
CPUS="${RUNSHORE_LIMA_CPUS:-${RUNSHORE_LIMA_VM_CPUS}}"
MEMORY="${RUNSHORE_LIMA_MEMORY_GIB:-${RUNSHORE_LIMA_VM_MEMORY_GIB}}"
DISK="${RUNSHORE_LIMA_DISK_GIB:-${RUNSHORE_LIMA_VM_DISK_GIB}}"
# macOS mktemp only fills in the XXXXXX when they END the template, so a name that ends in ".tar.gz"
# became the literal file "runshore-source.XXXXXX.tar.gz" and the next run failed with "File exists".
# Make a private temp FOLDER (trailing XXXXXX works on macOS and Linux) and keep the archive inside it.
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/runshore-source.XXXXXX")"
ARCHIVE="${WORK_DIR}/runshore-source.tar.gz"
trap '[ -n "${WORK_DIR:-}" ] && rm -rf -- "${WORK_DIR}"' EXIT

fail() { printf '[FAIL] %s\n' "$*" >&2; exit 1; }
step() { printf '\n==== %s ====\n' "$*"; }

step "1. macOS host prerequisites"
bash "${SCRIPT_DIR}/install_prereqs_macos.sh"
command -v limactl >/dev/null 2>&1 || fail "Lima is not available on PATH. Open a new Terminal and run setup again."

step "2. Create or start the isolated Ubuntu VM"
# Read the VM list first, then search it. Piping limactl into 'grep -q' fails under
# pipefail: grep exits at the first match, limactl is cut off (exit 141) and an
# existing VM looks missing, so the script tried to create it again.
VM_NAMES="$(limactl list --format '{{.Name}}' 2>/dev/null || true)"
if ! grep -Fxq "${VM}" <<<"${VM_NAMES}"; then
    SET='.mounts=[] | .containerd.system=false | .containerd.user=false | .portForwards=[{"guestPort":5173,"hostPort":5173},{"guestPort":9999,"hostPort":9999},{"guestPort":8080,"hostPort":8080},{"guestPort":18443,"hostPort":18443},{"guestPort":18000,"hostPort":18000},{"guestPort":8088,"hostPort":8088},{"guestPort":3000,"hostPort":3000},{"guestPort":8888,"hostPort":8888},{"guestPort":8001,"hostPort":8001},{"guestPort":8082,"hostPort":8082},{"guestPortRange":[1,65535],"ignore":true}]'
    echo "+ limactl create --name=${VM} --cpus=${CPUS} --memory=${MEMORY} --disk=${DISK} template:ubuntu-${UBUNTU_VERSION}"
    if ! limactl create --name="${VM}" --tty=false --cpus="${CPUS}" --memory="${MEMORY}" --disk="${DISK}" --set "${SET}" "template:ubuntu-${UBUNTU_VERSION}"; then
        echo "[INFO] Retrying with legacy Lima template syntax."
        limactl create --name="${VM}" --tty=false --cpus="${CPUS}" --memory="${MEMORY}" --disk="${DISK}" --set "${SET}" "template://ubuntu-${UBUNTU_VERSION}"
    fi
else
    echo "[INFO] Reusing existing Lima VM '${VM}'. Its CPU, memory, disk and mount settings are left unchanged."
    VM_CONFIG="${HOME}/.lima/${VM}/lima.yaml"
    [[ -r "${VM_CONFIG}" ]] || fail "cannot inspect existing VM configuration: ${VM_CONFIG}"
    grep -Eq '^[[:space:]]*mounts:[[:space:]]*\[\][[:space:]]*(#.*)?$' "${VM_CONFIG}" \
        || fail "existing VM '${VM}' does not explicitly declare mounts: []. Refusing to run RunShore with an unverified host-share configuration."
    grep -Eq '^[[:space:]]*system:[[:space:]]*false([[:space:]]|$)' "${VM_CONFIG}" \
        || fail "existing VM '${VM}' must disable Lima's system containerd; K3s supplies its own containerd."
    grep -Eq '^[[:space:]]*user:[[:space:]]*false([[:space:]]|$)' "${VM_CONFIG}" \
        || fail "existing VM '${VM}' must disable Lima's user containerd; K3s supplies its own containerd."
    for port in 5173 9999 8080; do
        grep -Eq "guestPort:[[:space:]]*${port}([[:space:]]|$)" "${VM_CONFIG}" \
            && grep -Eq "hostPort:[[:space:]]*${port}([[:space:]]|$)" "${VM_CONFIG}" \
            || fail "existing VM '${VM}' does not forward guest port ${port} to the same Mac port. Recreate/configure it deliberately, then retry."
    done
    # Browser-facing ports (connect-open-v2): PMM 18443, Splunk 18000 (Connect > Open),
    # WordPress 8088, IDURAR 3000 + API 8888, Django 8001, Customer Orders 8082 (Apps).
    # They listen inside the VM; Lima must pass them to the same Mac port. Added to an existing VM
    # here (one backup kept), applied by restarting the VM. Only needed when the VM
    # blocks other ports (guestPortRange ... ignore: true).
    RESTART_FOR_PORTS=0
    if grep -Eq '^- guestPortRange:' "${VM_CONFIG}"; then
        for port in 18443 18000 8088 3000 8888 8001 8082; do
            grep -Eq "guestPort:[[:space:]]*${port}([[:space:]]|$)" "${VM_CONFIG}" && continue
            [[ -f "${VM_CONFIG}.bak-ports" ]] || cp "${VM_CONFIG}" "${VM_CONFIG}.bak-ports"
            awk -v p="${port}" '/^- guestPortRange:/ && !d {print "- guestPort: " p; print "  hostPort: " p; d=1} {print}' \
                "${VM_CONFIG}" > "${VM_CONFIG}.tmp" && mv "${VM_CONFIG}.tmp" "${VM_CONFIG}"
            grep -Eq "guestPort:[[:space:]]*${port}([[:space:]]|$)" "${VM_CONFIG}" \
                || fail "could not add Lima port forward ${port} to ${VM_CONFIG}"
            echo "[INFO] Added Lima port forward ${port} -> Mac ${port}"
            RESTART_FOR_PORTS=1
        done
    fi
    if [[ "${RESTART_FOR_PORTS}" == 1 && "$(limactl list --format '{{.Status}}' "${VM}" 2>/dev/null)" == Running ]]; then
        echo "+ limactl stop ${VM}   (applies the new port forwards; started again below)"
        limactl stop "${VM}"
    fi
fi

STATUS="$(limactl list --format '{{.Status}}' "${VM}" 2>/dev/null || true)"
if [[ "${STATUS}" != Running ]]; then
    echo "+ limactl start --tty=false ${VM}"
    limactl start --tty=false "${VM}"
fi
[[ "$(limactl list --format '{{.Status}}' "${VM}" 2>/dev/null)" == Running ]] || fail "Lima VM '${VM}' did not reach Running state."
GUEST_HOME="$(limactl shell "${VM}" bash -lc 'printf "%s" "$HOME"')"
GUEST_REPO="${RUNSHORE_GUEST_REPO:-${GUEST_HOME}/runshore}"
[[ "${GUEST_REPO}" =~ ^/[A-Za-z0-9._/-]+$ ]] || fail "unsafe RUNSHORE_GUEST_REPO path: ${GUEST_REPO}"

step "3. Prepare the source package"
# Carry the supplied working tree, but never copy Git metadata, credentials,
# runtime state, build output, dependency directories, logs or backup bundles,
# nor software/ (SAP media and built images: the SAP installer goes in by step 4b,
# checked and checksummed, and only when the customer supplies it).
# runshore-private-env: never send this computer's private settings into the VM.
# "._*" are the extra files macOS makes; they are left out too.
PRIVATE=(--exclude='._*' --exclude='*.local.env' --exclude='*.secrets.env')
# 1) every *.env file that is not committed to Git (when this folder is a Git copy)
while IFS= read -r f; do PRIVATE+=("--exclude=./$f"); done \
    < <(git -C "${REPO_ROOT}" ls-files --others -- '*.env' 2>/dev/null)
# 2) every settings file made from a .example template (also works without Git)
for f in "${REPO_ROOT}"/shared/env/*.env.example; do
    [ -e "$f" ] && PRIVATE+=("--exclude=./shared/env/$(basename "${f%.example}")")
done
# COPYFILE_DISABLE and the two --no- options leave out macOS-only file attributes.
COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata -czf "${ARCHIVE}" \
    "${PRIVATE[@]}" \
    --exclude='./.git' --exclude='*/.git' \
    --exclude='*/node_modules' --exclude='./node_modules' \
    --exclude='./shared/secrets' --exclude='./shared/secrets/**' \
    --exclude='./.runshore-backups' --exclude='./.runshore-backups/**' \
    --exclude='./runshore-backups' --exclude='./runshore-backups/**' \
    --exclude='./runtime/state' --exclude='./runtime/state/**' \
    --exclude='./*/runtime/state' --exclude='./*/runtime/state/**' \
    --exclude='./logs' --exclude='./logs/**' \
    --exclude='./*/logs' --exclude='./*/logs/**' \
    --exclude='./runshore-transfer' --exclude='./runshore-transfer/**' \
    --exclude='./setup/bin' --exclude='./setup/bin/**' \
    --exclude='./software' --exclude='./software/**' \
    --exclude='./ui/backend/database-assessment-platform' \
    --exclude='*/.terraform' --exclude='./.terraform' \
    --exclude='.env' --exclude='*/.env' --exclude='secrets.env' --exclude='*/secrets.env' \
    --exclude='*.pem' --exclude='*.key' --exclude='*.p12' --exclude='*.pfx' \
    --exclude='*.log' --exclude='*.lic' --exclude='*.tfstate' --exclude='*.tfstate.*' \
    --exclude='.DS_Store' \
    -C "${REPO_ROOT}" .
echo "[OK] Source package: $(du -h "${ARCHIVE}" | awk '{print $1}')"

step "4. Copy source into the guest without mounting the Mac filesystem"
limactl copy "${ARCHIVE}" "${VM}:/tmp/runshore-source.tar.gz"
limactl shell "${VM}" bash -l -c "
set -Eeuo pipefail
GUEST_REPO='${GUEST_REPO}'
if [[ -e \"\$GUEST_REPO\" ]]; then
    if [[ ! -f \"\$GUEST_REPO/setup/setup.sh\" ]]; then
        echo '[FAIL] Guest path exists but is not a RunShore installation:' \"\$GUEST_REPO\" >&2
        exit 1
    fi
    if [[ '${RUNSHORE_UPDATE_GUEST_SOURCE:-0}' == 1 ]]; then
        BACKUP=\"\$HOME/runshore-source-backup-\$(date +%Y%m%d-%H%M%S).tar.gz\"
        tar -czf \"\$BACKUP\" \
            --exclude='./shared/secrets' --exclude='./shared/secrets/**' \
            --exclude='./runtime/state' --exclude='./runtime/state/**' \
            --exclude='./*/runtime/state' --exclude='./*/runtime/state/**' \
            --exclude='./logs' --exclude='./logs/**' \
            --exclude='./*/logs' --exclude='./*/logs/**' \
            --exclude='./node_modules' --exclude='./*/node_modules' \
            --exclude='./setup/bin' --exclude='./setup/bin/**' \
            --exclude='./software' --exclude='./software/**' \
            --exclude='./.runshore-backups' --exclude='./.runshore-backups/**' \
            --exclude='.env' --exclude='*/.env' --exclude='secrets.env' --exclude='*/secrets.env' \
            --exclude='*.pem' --exclude='*.key' --exclude='*.p12' --exclude='*.pfx' \
            --exclude='*.lic' --exclude='*.tfstate' --exclude='*.tfstate.*' \
            -C \"\$GUEST_REPO\" .
        tar -xzf /tmp/runshore-source.tar.gz --overwrite -C \"\$GUEST_REPO\"
        echo '[OK] Existing source updated. Previous source backup:' \"\$BACKUP\"
        echo '[INFO] Shared secrets, runtime state, logs and dependency directories were preserved.'
    else
        echo '[INFO] Existing RunShore installation found; source and data were not overwritten.'
        echo '[INFO] To update code from this Mac release, run: RUNSHORE_UPDATE_GUEST_SOURCE=1 bash setup/setup.sh'
    fi
else
    mkdir -p \"\$GUEST_REPO\"
    tar -xzf /tmp/runshore-source.tar.gz -C \"\$GUEST_REPO\"
    echo '[OK] RunShore source extracted to' \"\$GUEST_REPO\"
fi
rm -f /tmp/runshore-source.tar.gz
test -d /run/systemd/system || { echo '[FAIL] Ubuntu guest systemd is not running' >&2; exit 1; }
. /etc/os-release
[[ \"\$VERSION_ID\" == '${UBUNTU_VERSION}' ]] || { echo '[FAIL] Expected Ubuntu ${UBUNTU_VERSION}; found' \"\$VERSION_ID\" >&2; exit 1; }
"

step "5. Run the shared Linux setup inside Ubuntu"
echo "+ limactl shell ${VM} -> bash setup/setup.sh"
limactl shell --workdir "${GUEST_REPO}" "${VM}" bash -l -c 'bash setup/setup.sh'

step "6. Open RunShore on macOS"
echo "RunShore URL: http://127.0.0.1:5173/"
open "http://127.0.0.1:5173/" >/dev/null 2>&1 || true
echo "[DONE] RunShore runs in Ubuntu ${UBUNTU_VERSION} under Lima, using K3s + containerd."
echo "       The Mac filesystem remains unmounted inside the VM."
