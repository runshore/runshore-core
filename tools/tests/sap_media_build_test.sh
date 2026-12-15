#!/usr/bin/env bash
# tools/tests/sap_media_build_test.sh (runshore-sap-media-v1) -- the Sybase image build and the setup
# status check find, check and unpack the SAP installer by the one rule in scripts/install/sap_media.sh.
# Runs build.sh steps 1-3 in a temporary copy of the repo with a stand-in "podman" that stops the
# build at step 4, so nothing is built and no container engine is needed. Mac or Linux.
#   bash tools/tests/sap_media_build_test.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
FX="$HERE/fixtures/sap_media"
P=0; F=0
ok()  { echo "  PASS  $*"; P=$((P+1)); }
bad() { echo "  FAIL  $*"; F=$((F+1)); }
T="$(mktemp -d)"; trap 'rm -rf "${T:?}"' EXIT
R="$T/repo"; mkdir -p "$R/db-platform/sybase" "$R/scripts" "$R/shared/secrets/runtime" "$T/bin" "$T/cust"
cp -R "$REPO/db-platform/sybase/image" "$R/db-platform/sybase/"
cp -R "$REPO/scripts/install" "$R/scripts/"
mkdir -p "$R/apps/sybase-java"; printf 'exit 1\n' > "$R/apps/sybase-java/find_jconnect.sh"
cat > "$T/bin/podman" <<'STUB'
#!/bin/sh
case "$1" in build) echo "STUB: build reached"; exit 3 ;; *) exit 0 ;; esac
STUB
printf '#!/bin/sh\n[ "$1" = -n ] && shift\nexec "$@"\n' > "$T/bin/sudo"   # build.sh runs podman through sudo -n
chmod +x "$T/bin/podman" "$T/bin/sudo"
command -v shasum >/dev/null 2>&1 || { printf '#!/bin/sh\nexec sha256sum "$@"\n' > "$T/bin/shasum"; chmod +x "$T/bin/shasum"; }
SET="$R/shared/secrets/runtime/secrets.env"
UNP="$R/software/sybase/media/unpacked"
build() { (cd "$R" && env -u SYBASE_ASE_MEDIA PATH="$T/bin:$PATH" bash db-platform/sybase/image/build.sh) > "$T/out" 2>&1; }
status() { (cd "$R" && env -u SYBASE_ASE_MEDIA bash scripts/install/sap_status.sh) 2>&1 | grep 'ASE installer'; }
has() { grep -q -- "$1" "$T/out"; }

echo "== build.sh: find, check, unpack"
: > "$SET"
build; has 'ASE archive missing' && ! has 'STUB' && ok "nothing supplied -> clear 'missing' message, stops at step 2" || bad "nothing supplied"
echo "SYBASE_ASE_MEDIA=/no/such/place" > "$SET"
build; has 'RS-SAP-008' && ! has 'STUB' && ok "setting points nowhere -> RS-SAP-008 (not quietly the default folder)" || bad "setting points nowhere"
cp "$FX/link-escape.tgz" "$T/cust/ASE_Suite.linuxamd64.tgz"; echo "SYBASE_ASE_MEDIA=$T/cust" > "$SET"
build; has 'RS-SAP-004' && has 'Nothing was unpacked' && [ ! -e "$UNP" ] && ok "unsafe archive -> refused before unpacking, nothing unpacked" || bad "unsafe archive"
cp "$FX/good.tgz" "$T/cust/ase-other-name.tgz"; echo "SYBASE_ASE_MEDIA=$T/cust/ase-other-name.tgz" > "$SET"
build; has 'STUB' && [ -f "$UNP/setup.bin" ] && [ -s "$UNP/.runshore-source-sha256" ] && ok "setting = the file (any name) -> checked, unpacked into software/sybase/media/unpacked" || bad "good archive as a file: $(grep '^\[' "$T/out" | tail -n 2)"
[ "$(ls -A "$T/cust" | sort | tr '\n' ' ')" = "ASE_Suite.linuxamd64.tgz ase-other-name.tgz " ] && ok "the customer's folder is left as it was (nothing unpacked there)" || bad "customer folder changed: $(ls -A "$T/cust")"
build; has 'STUB' && ! has 'Unpacking ASE media' && ok "same archive again -> not unpacked a second time" || bad "re-run unpacked again"
cp "$FX/other-version.tgz" "$T/cust/ase-other-name.tgz"
build; has 'Unpacking ASE media' && has 'not the build this platform was tested with' && has 'STUB' && ok "another ASE release -> accepted with a note, unpacked afresh" || bad "other release"
[ ! -e "$UNP.partial" ] && ok "no .partial folder left behind" || bad ".partial left"

echo "== sap_status.sh: the same rule"
: > "$SET"; rm -rf "$R/software"
status | grep -q 'not supplied' && ok "nothing supplied -> 'not supplied'" || bad "status nothing: $(status)"
echo "SYBASE_ASE_MEDIA=/no/such/place" > "$SET"
status | grep -q 'RS-SAP-008' && ok "setting points nowhere -> RS-SAP-008" || bad "status nowhere: $(status)"
: > "$SET"; mkdir -p "$R/software/sybase/media"; cp "$FX/good.tgz" "$R/software/sybase/media/ASE_Suite.linuxamd64.tgz"
status | grep -q 'found: software/sybase/media/ASE_Suite.linuxamd64.tgz' && ok "staged by setup -> found" || bad "status staged: $(status)"
echo "SYBASE_ASE_MEDIA=$T/cust/ase-other-name.tgz" > "$SET"
status | grep -q "found: $T/cust/ase-other-name.tgz" && ok "setting = the file -> found" || bad "status file: $(status)"

echo "== $P passed, $F failed"
[ "$F" = 0 ]
