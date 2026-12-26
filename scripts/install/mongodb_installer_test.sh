#!/usr/bin/env bash
# Test: i_mongodb_tools (scripts/install/install_prereqs_linux.sh) installs the MongoDB Database Tools .deb only when
# it is signed by the pinned key. Uses throwaway keys, a fake package served from a local folder and a fake apt:
# no network, no root, nothing is installed on this machine. Needs gpg; without it the test reports NOT RUN.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="${ROOT}/scripts/install/install_prereqs_linux.sh"
if ! command -v gpg >/dev/null 2>&1; then
  echo "NOT RUN: gpg is not installed here (install gnupg to run this test)"
  [ -n "${SHIM_MARK:-}" ] && touch "${SHIM_MARK}"
  exit 99
fi
W="$(mktemp -d "${TMPDIR:-/tmp}/mongotest.XXXXXX")"; chmod 700 "$W"
trap 'rm -rf "${W:?}"' EXIT
export TMPDIR="$W/tmp"; mkdir -p "$TMPDIR"
fails=0
ok()  { printf 'PASS %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fails=$((fails+1)); }

eval "$(sed -n '/^dl_begin()/p; /^dl_end()/p; /^dl_get()/,/^}/p; /^i_mongodb_tools()/,/^}/p' "$SRC")"
type i_mongodb_tools >/dev/null 2>&1 || { echo "FAIL i_mongodb_tools not found in $SRC"; exit 1; }
apt_base() { :; }
SUDO=""; ID=ubuntu; VERSION_ID=24.04; ARCH=amd64; PRETTY_NAME="Ubuntu 24.04"; MONGODB_TOOLS_VERSION=100.20.1
export MARKER="$W/installed.marker"
PKG="mongodb-database-tools-ubuntu2404-x86_64-${MONGODB_TOOLS_VERSION}.deb"
mkdir -p "$W/bin"   # a fake apt: records that it was asked to install a file, installs nothing
printf '#!/bin/sh\nshift; shift\necho "$1" > "$MARKER"\n' > "$W/bin/apt"; chmod +x "$W/bin/apt"
export PATH="$W/bin:$PATH"

mk_key() { local h="$W/gpg-$1"; mkdir -m 700 "$h"
  if [ "${2:-}" = expired ]; then
    GNUPGHOME="$h" gpg --batch --quiet --pinentry-mode loopback --passphrase '' --faked-system-time 20200101T000000 \
      --quick-generate-key "Test $1 <$1@test.invalid>" rsa2048 sign 1d >/dev/null 2>&1
  else
    GNUPGHOME="$h" gpg --batch --quiet --pinentry-mode loopback --passphrase '' \
      --quick-generate-key "Test $1 <$1@test.invalid>" rsa2048 sign never >/dev/null 2>&1
  fi
  GNUPGHOME="$h" gpg --batch --with-colons --fingerprint 2>/dev/null | awk -F: '$1=="fpr"{print $10; exit}' > "$W/fpr-$1"
  GNUPGHOME="$h" gpg --batch --export --armor > "$W/key-$1.asc" 2>/dev/null; }
mk_pkg() { mkdir -p "$1"; printf 'fake deb\n' > "$1/$PKG"; }
sign() { GNUPGHOME="$W/gpg-$2" gpg --batch --quiet --pinentry-mode loopback --passphrase '' --yes --detach-sign -o "$1/$PKG.sig" "$1/$PKG" 2>/dev/null; }
leftovers() { find "$TMPDIR" -mindepth 1 -maxdepth 1 -name 'dbplat-dl.*' 2>/dev/null | wc -l | tr -d ' '; }
try() { rm -f "$MARKER"; ( set -e; MONGODB_TOOLS_KEY_FILE="$2" MONGODB_TOOLS_KEY_FPR="$3" MONGODB_TOOLS_BASE_URL="file://$4" i_mongodb_tools ) >"$W/out" 2>&1; }

mk_key good; mk_key other; mk_key old expired
GOOD="$(cat "$W/fpr-good")"
mk_pkg "$W/p-good";    sign "$W/p-good" good
mk_pkg "$W/p-tamper";  sign "$W/p-tamper" good; printf 'x' >> "$W/p-tamper/$PKG"
mk_pkg "$W/p-other";   sign "$W/p-other" other
mk_pkg "$W/p-nosig"
mk_pkg "$W/p-expired"; sign "$W/p-expired" old

try t "$W/key-good.asc" "$GOOD" "$W/p-good"; rc=$?
{ [ $rc -eq 0 ] && [ -f "$MARKER" ]; } && ok "signed by the pinned key -> installed" || bad "good package was not installed"
grep -q "/${PKG}\$" "$MARKER" 2>/dev/null && ok "apt was given the verified file from the private folder" || bad "apt was not given the verified file"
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
try t "$W/key-good.asc" "" "$W/p-good"; rc=$?
{ [ $rc -ne 0 ] && [ ! -f "$MARKER" ]; } && ok "no fingerprint pin set -> refused" || bad "installer ran without a pin"
( set -e; ID=fedora; MONGODB_TOOLS_KEY_FILE="$W/key-good.asc" MONGODB_TOOLS_KEY_FPR="$GOOD" MONGODB_TOOLS_BASE_URL="file://$W/p-good" i_mongodb_tools ) >"$W/out" 2>&1; rc=$?
{ [ $rc -ne 0 ] && [ ! -f "$MARKER" ]; } && ok "unsupported platform -> refused, as before" || bad "unsupported platform was not refused"
[ "$(leftovers)" = 0 ] && ok "no temp folder left after the failures" || bad "temp folder left after a failure"
sed -n '/^i_mongodb_tools()/,/^}/p' "$SRC" | grep -q '/tmp/' && bad "i_mongodb_tools still uses a fixed /tmp path" || ok "i_mongodb_tools has no fixed /tmp path"
[ "$fails" -eq 0 ] && { echo "RESULT: PASS"; exit 0; } || { echo "RESULT: FAIL ($fails)"; exit 1; }
