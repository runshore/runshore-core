#!/usr/bin/env bash
# Test: i_aws (scripts/install/install_prereqs_linux.sh) installs the AWS CLI only when the download is signed
# by the pinned key. Uses throwaway keys and a fake package served from a local folder: no network, no root, and
# nothing is installed on this machine. Needs gpg and python3; without gpg it reports NOT RUN.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="${ROOT}/scripts/install/install_prereqs_linux.sh"
if ! command -v gpg >/dev/null 2>&1; then
  echo "NOT RUN: gpg is not installed here (install gnupg to run this test)"
  [ -n "${SHIM_MARK:-}" ] && touch "${SHIM_MARK}"   # tells the verify run this is NOT RUN, not PASS
  exit 99
fi
W="$(mktemp -d "${TMPDIR:-/tmp}/awstest.XXXXXX")"; chmod 700 "$W"
trap 'rm -rf "${W:?}"' EXIT
export TMPDIR="$W/tmp"; mkdir -p "$TMPDIR"
fails=0
ok()  { printf 'PASS %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fails=$((fails+1)); }

# the installer functions only (apt_base is replaced; nothing is installed or downloaded from the internet)
eval "$(sed -n '/^dl_begin()/p; /^dl_end()/p; /^dl_get()/,/^}/p; /^i_aws()/,/^}/p' "$SRC")"
type i_aws >/dev/null 2>&1 || { echo "FAIL i_aws not found in $SRC"; exit 1; }
apt_base() { :; }
SUDO=""; AWSA="x86_64"; export MARKER="$W/installed.marker"

mk_key() { # name [faked-time-for-expired]
  local h="$W/gpg-$1"; mkdir -m 700 "$h"
  if [ "${2:-}" = expired ]; then
    GNUPGHOME="$h" gpg --batch --quiet --pinentry-mode loopback --passphrase '' --faked-system-time 20200101T000000 \
      --quick-generate-key "Test $1 <$1@test.invalid>" rsa2048 sign 1d >/dev/null 2>&1
  else
    GNUPGHOME="$h" gpg --batch --quiet --pinentry-mode loopback --passphrase '' \
      --quick-generate-key "Test $1 <$1@test.invalid>" rsa2048 sign never >/dev/null 2>&1
  fi
  GNUPGHOME="$h" gpg --batch --with-colons --fingerprint 2>/dev/null | awk -F: '$1=="fpr"{print $10; exit}' > "$W/fpr-$1"
  GNUPGHOME="$h" gpg --batch --export --armor > "$W/key-$1.asc" 2>/dev/null
}
mk_pkg() { # dir : a fake awscli zip whose installer only writes the marker file
  mkdir -p "$1"; python3 - "$1/awscli-exe-linux-x86_64.zip" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1], "w")
i = zipfile.ZipInfo("aws/install"); i.external_attr = 0o755 << 16
z.writestr(i, '#!/bin/sh\necho installed > "$MARKER"\n'); z.close()
PY
}
sign() { GNUPGHOME="$W/gpg-$2" gpg --batch --quiet --pinentry-mode loopback --passphrase '' --yes \
           --detach-sign -o "$1/awscli-exe-linux-x86_64.zip.sig" "$1/awscli-exe-linux-x86_64.zip" 2>/dev/null; }
leftovers() { find "$TMPDIR" -mindepth 1 -maxdepth 1 -name 'dbplat-dl.*' 2>/dev/null | wc -l | tr -d ' '; }
try() { # name keyfile fpr base -> runs i_aws like the installer's step does (own subshell with set -e)
  rm -f "$MARKER"
  ( set -e; AWSCLI_KEY_FILE="$2" AWSCLI_KEY_FPR="$3" AWSCLI_BASE_URL="file://$4" i_aws ) >"$W/out" 2>&1
}

mk_key good; mk_key other; mk_key old expired
GOOD="$(cat "$W/fpr-good")"
mk_pkg "$W/p-good";     sign "$W/p-good" good
mk_pkg "$W/p-tamper";   sign "$W/p-tamper" good; printf 'x' >> "$W/p-tamper/awscli-exe-linux-x86_64.zip"
mk_pkg "$W/p-other";    sign "$W/p-other" other
mk_pkg "$W/p-nosig"
mk_pkg "$W/p-expired";  sign "$W/p-expired" old

try t "$W/key-good.asc" "$GOOD" "$W/p-good"
{ [ $? -eq 0 ] && [ -f "$MARKER" ]; } && ok "signed by the pinned key -> installed" || bad "good package was not installed"
[ "$(leftovers)" = 0 ] && ok "private temp folder removed afterwards" || bad "temp folder left behind"

try t "$W/key-good.asc" "$GOOD" "$W/p-tamper"; rc=$?
{ [ $rc -ne 0 ] && [ ! -f "$MARKER" ]; } && ok "tampered download -> refused, nothing installed" || bad "tampered download was accepted"

try t "$W/key-good.asc" "$GOOD" "$W/p-other"; rc=$?
{ [ $rc -ne 0 ] && [ ! -f "$MARKER" ]; } && ok "signed by a different key -> refused" || bad "package signed by another key was accepted"

try t "$W/key-good.asc" "$GOOD" "$W/p-nosig"; rc=$?
{ [ $rc -ne 0 ] && [ ! -f "$MARKER" ]; } && ok "missing signature -> refused" || bad "package without a signature was accepted"

try t "$W/key-other.asc" "$GOOD" "$W/p-good"; rc=$?
{ [ $rc -ne 0 ] && [ ! -f "$MARKER" ]; } && ok "key file does not match the pinned fingerprint -> refused" || bad "wrong key file was accepted"

try t "$W/key-old.asc" "$(cat "$W/fpr-old")" "$W/p-expired"; rc=$?
{ [ $rc -ne 0 ] && [ ! -f "$MARKER" ]; } && ok "expired signing key -> refused" || bad "expired key was accepted"

try t "$W/nokey.asc" "$GOOD" "$W/p-good"; rc=$?
{ [ $rc -ne 0 ] && [ ! -f "$MARKER" ]; } && ok "missing key file -> refused" || bad "missing key file was accepted"

[ "$(leftovers)" = 0 ] && ok "no temp folder left after the failures" || bad "temp folder left after a failure"
sed -n '/^i_aws()/,/^}/p' "$SRC" | grep -q '/tmp/' && bad "i_aws still uses a fixed /tmp path" || ok "i_aws has no fixed /tmp path"

[ "$fails" -eq 0 ] && { echo "RESULT: PASS"; exit 0; } || { echo "RESULT: FAIL ($fails)"; exit 1; }
