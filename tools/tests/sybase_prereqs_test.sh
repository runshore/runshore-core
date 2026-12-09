#!/usr/bin/env bash
# tools/tests/sybase_prereqs_test.sh (runshore-sap-media-v1) -- scripts/install/sybase_prereqs.sh decides
# when Podman is installed. Stand-in docker, podman and installer on a minimal PATH: nothing is installed.
# Mac or Linux.   bash tools/tests/sybase_prereqs_test.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
SP="$REPO/scripts/install/sybase_prereqs.sh"
FX="$HERE/fixtures/sap_media"
P=0; F=0
ok()  { echo "  PASS  $*"; P=$((P+1)); }
bad() { echo "  FAIL  $*"; F=$((F+1)); }
T="$(mktemp -d)"; trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/bin" "$T/repo/shared/secrets/runtime" "$T/home"
# Only these commands are visible, so a real docker or podman on this machine cannot affect the result.
for c in bash sh grep sed awk head tail tr cat dirname basename mkdir rm cp mv wc cut sort env date ls chmod mktemp printf; do
    p="$(command -v "$c" 2>/dev/null)" && [ "${p#/}" != "$p" ] && ln -sf "$p" "$T/bin/$c"
done
cat > "$T/installer" <<'STUB'
#!/bin/bash
echo "$*" >> "$STUB_CALLS"
[ -n "${STUB_INSTALL_FAIL:-}" ] && { echo "E: Unable to locate package podman" >&2; exit 1; }
printf '#!/bin/sh\nexit 0\n' > "$STUB_BIN/podman"; chmod +x "$STUB_BIN/podman"
STUB
chmod +x "$T/installer"
run() { rm -f "$T/calls"; : > "$T/calls"
    env -i PATH="$T/bin" HOME="$T/home" STUB_CALLS="$T/calls" STUB_BIN="$T/bin" RUNSHORE_INSTALLER="$T/installer" "$@" \
        "$T/bin/bash" "$SP" "$T/repo" > "$T/out" 2>&1; }
has() { grep -q -- "$1" "$T/out"; }
called() { grep -qx -- '--only sybase' "$T/calls"; }
media() { mkdir -p "$T/repo/software/sybase/media"; cp "$FX/good.tgz" "$T/repo/software/sybase/media/ASE_Suite.linuxamd64.tgz"; }

run; rc=$?
[ $rc = 0 ] && has 'not needed: no SAP ASE installer' && ! called && [ ! -e "$T/bin/podman" ] && ok "Sybase skipped (no installer staged) -> no Podman, installer not run" || bad "no media: rc $rc $(cat "$T/out")"
echo "SYBASE_ASE_MEDIA=/no/such/place" > "$T/repo/shared/secrets/runtime/secrets.env"
run; has 'not needed' && ! called && ok "setting points nowhere -> no Podman" || bad "bad setting"
: > "$T/repo/shared/secrets/runtime/secrets.env"
media
printf '#!/bin/sh\nexit 0\n' > "$T/bin/docker"; chmod +x "$T/bin/docker"
run; has 'Docker is running' && ! called && ok "installer staged but Docker is running -> no Podman" || bad "docker: $(cat "$T/out")"
printf '#!/bin/sh\nexit 1\n' > "$T/bin/docker"
run STUB_INSTALL_FAIL=1; rc=$?
[ $rc = 0 ] && called && has 'RS-SAP-009' && has 'sudo apt-get install -y podman' && has 'Everything else is installed' && ok "Podman install fails -> RS-SAP-009 with cause and action, setup continues (rc 0)" || bad "fail: rc $rc $(cat "$T/out")"
run; rc=$?
[ $rc = 0 ] && called && [ -x "$T/bin/podman" ] && has 'Podman installed' && ok "installer staged, no Docker -> installer --only sybase, Podman installed" || bad "install: rc $rc $(cat "$T/out")"
run; has 'already installed' && ! called && ok "run again -> already installed, installer not run" || bad "again"

echo "== $P passed, $F failed"
[ "$F" = 0 ]
