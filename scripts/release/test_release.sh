#!/usr/bin/env bash
###############################################################################
# scripts/release/test_release.sh [vX.Y.Z] -- test a release tarball the way a
# new user would (default: the newest vX.Y.Z tag).
# Reads ~/platform-releases/vX.Y.Z/database-assessment-platform-vX.Y.Z.tar.gz
# Unpacks it into a temporary folder (NOT your repo), then:
#   1. checksum matches the .sha256 file
#   2. contents: version, manifest, no ai/doc, no secrets/state/node_modules
#   3. same files as the git tag, plus the manifest-verified generated knowledge bundle
#   4. no hard-coded /Users/<you> paths (would break on another machine)
#   5. every shell script passes a syntax check
#   6. builds from scratch: setup (vet/test/build), backend, frontend, proxy
# Nothing is deployed or started; your repo and running stack are not touched.
# The temporary folder is deleted at the end.
###############################################################################
set -uo pipefail
REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "[FAIL] run inside the repo"; exit 2; }
VER="${1:-$(git -C "${REPO}" tag -l 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -1)}"
TB="${HOME}/platform-releases/${VER}/database-assessment-platform-${VER}.tar.gz"
NAME="database-assessment-platform-${VER}"
[[ -f "${TB}" ]] || { echo "[FAIL] ${TB} not found"; exit 1; }
T="$(mktemp -d)"; trap 'rm -rf "${T}"' EXIT
PASS=0; FAIL=0; WARN=0
ok()   { echo "  PASS  $*"; PASS=$((PASS+1)); }
bad()  { echo "  FAIL  $*"; FAIL=$((FAIL+1)); }
warn() { echo "  WARN  $*"; WARN=$((WARN+1)); }
line() { echo "=================================================="; }

line; echo " TEST ${NAME}.tar.gz"; line
echo " 1. checksum"
( cd "$(dirname "${TB}")" && shasum -a 256 -c "$(basename "${TB}").sha256" >/dev/null 2>&1 ) \
    && ok "sha256 matches" || bad "sha256 does NOT match (file changed or corrupt)"

echo " 2. contents"
tar -xzf "${TB}" -C "${T}" || { bad "cannot unpack"; exit 1; }
P="${T}/${NAME}"
[[ -d "${P}" ]] && ok "unpacks to one folder: ${NAME}/" || { bad "expected folder ${NAME}/"; exit 1; }
# The tag is the version: the manifest records it (no VERSION file).
grep -qxF -- "- Version: ${VER}" "${P}/RELEASE-MANIFEST.md" 2>/dev/null && ok "manifest says version ${VER}" || bad "manifest does not say version ${VER}"
CL="${P}/docs/CHANGELOG.md"; [[ -f "${CL}" ]] || CL="${P}/CHANGELOG.md"   # older packages kept it at the root
grep -qE "^## \[?v?${VER#v}([] ]|$)" "${CL}" 2>/dev/null && ok "CHANGELOG has a ${VER#v} section" || warn "CHANGELOG has no ${VER#v} section"
[[ -f "${P}/RELEASE-MANIFEST.md" ]] && ok "RELEASE-MANIFEST.md present" || bad "RELEASE-MANIFEST.md missing"
[[ -e "${P}/ai/doc" ]] && bad "ai/doc is in the package" || ok "no ai/doc (personal notes)"
if python3 "${P}/scripts/release/build_knowledge_bundle.py" --root "${P}" --verify >/dev/null 2>&1; then
    ok "Ask AI knowledge bundle matches the reviewed allowlist and source contents"
else
    bad "Ask AI knowledge bundle is missing, altered, or contains unapproved files"
fi
B="$(cd "${P}" && find . -type f | sed 's|^\./||' | grep -v '^runtime/tools/' | grep -vE '\.(example|sample|template)$' \
     | grep -E '(^|/)secrets\.env$|^shared/secrets/runtime/|\.lic$|\.tfstate|(^|/)node_modules/|(^|/)\.git/|^logs/|kubeconfig$|id_rsa' || true)"
[[ -z "${B}" ]] && ok "no secrets, licences, state, node_modules" || { bad "found:"; echo "${B}" | head -10 | sed 's/^/        /'; }

echo " 3. same files as git tag ${VER}"
# macOS keeps accented file names decomposed (NFD) while git keeps them composed (NFC): compare both as NFC.
nfc() { python3 -c 'import sys,unicodedata as u; sys.stdout.buffer.write(u.normalize("NFC", sys.stdin.buffer.read().decode("utf-8","surrogateescape")).encode("utf-8","surrogateescape"))'; }
if git -C "${REPO}" rev-parse -q --verify "refs/tags/${VER}" >/dev/null; then
    git -C "${REPO}" -c core.quotepath=false ls-tree -r --name-only "${VER}" | grep -v '^tools/ui/payload/' | nfc | sort > "${T}/git.txt"
    ( cd "${P}" && find . \( -type f -o -type l \) | sed 's|^\./||' | grep -v '^RELEASE-MANIFEST.md$' | grep -v '^knowledge_bundle/' | nfc | sort ) > "${T}/tar.txt"
    MISSING="$(comm -23 "${T}/git.txt" "${T}/tar.txt")"; EXTRA="$(comm -13 "${T}/git.txt" "${T}/tar.txt")"
    if [[ -z "${MISSING}${EXTRA}" ]]; then ok "$(wc -l < "${T}/tar.txt" | tr -d ' ') files, identical to the tag"
    else
        [[ -n "${MISSING}" ]] && { bad "in git but not in tarball:"; echo "${MISSING}" | head -10 | sed 's/^/        /'; }
        [[ -n "${EXTRA}" ]] && { bad "in tarball but not in git:"; echo "${EXTRA}" | head -10 | sed 's/^/        /'; }
    fi
else warn "tag ${VER} not in your repo -- skipped"; fi
DL="$(cd "${P}" && find . -type l ! -exec test -e {} \; -print | sed 's|^\./||')"
[[ -z "${DL}" ]] && ok "symlinks all point to files inside the package" || { bad "broken symlinks:"; echo "${DL}" | sed 's/^/        /'; }

echo " 4. hard-coded paths to your Mac"
HP="$(grep -rIl -e "/Users/$(whoami)" -e "platforrm-db-ob-release_v1" "${P}" 2>/dev/null | sed "s|^${P}/||" | grep -vE '\.(md|txt|docx)$|CHANGELOG' || true)"
if [[ -z "${HP}" ]]; then ok "no /Users/$(whoami) or repo-folder paths in code"
else warn "$(echo "${HP}" | wc -l | tr -d ' ') file(s) name your home or repo folder -- may break on another machine:"; echo "${HP}" | head -12 | sed 's/^/        /'; fi

echo " 5. shell script syntax"
NS=0; BS=0
while IFS= read -r f; do NS=$((NS+1)); bash -n "${f}" 2>/dev/null || { BS=$((BS+1)); echo "        syntax error: ${f#${P}/}"; }; done < <(find "${P}" -name '*.sh' -type f)
[[ ${BS} -eq 0 ]] && ok "all ${NS} .sh files pass bash -n" || bad "${BS} of ${NS} .sh files have syntax errors"

# sourced_settings TREE -- repo-relative paths of the .env files that scripts
# under TREE source (${ROOT...}/x.env from the top, ${...SCRIPT_DIR}/x.env
# next to the script). Unknown variables are skipped, never guessed.
sourced_settings() {
    local tree="$1" m file ref var rest
    grep -rHoE '(source|\.)[[:space:]]+"?\$\{?[A-Za-z_]+\}?/[A-Za-z0-9_./-]+\.env"?' --include='*.sh' \
        --exclude-dir=node_modules --exclude-dir=.git "${tree}" 2>/dev/null |
    while IFS= read -r m; do
        file="${m%%:*}"; ref="${m#*:}"
        ref="$(printf '%s' "${ref}" | sed -E 's/^(source|\.)[[:space:]]+"?//; s/"$//')"
        var="$(printf '%s' "${ref}" | sed -E 's#^\$\{?([A-Za-z_]+)\}?/.*#\1#')"; rest="${ref#*/}"
        case "${var}" in
            *ROOT*)                       printf '%s\n' "${rest}" ;;
            *SCRIPT_DIR*|SCRIPTDIR|HERE|DIR) printf '%s/%s\n' "$(dirname "${file#"${tree}"/}")" "${rest}" ;;
        esac
    done | sort -u
}
echo " 5b. settings files the scripts source"
MISS=""
DEAD=""
for f in $(sourced_settings "${P}"); do
    case "${f}" in shared/secrets/*) continue;; esac
    [[ -f "${P}/${f}" || -f "${P}/${f}.example" ]] && continue
    if [[ -f "${REPO}/${f}" ]]; then MISS="${MISS} ${f}"; else DEAD="${DEAD} ${f}"; fi
done
[[ -n "${DEAD}" ]] && warn "scripts refer to settings files that exist nowhere:${DEAD}"
[[ -z "${MISS}" ]] && ok "every settings file a script sources is in the package (or its .example)" \
                   || { bad "settings files missing from the package:"; for f in ${MISS}; do echo "        ${f}"; done; }

echo " 6. build from scratch (downloads Go modules and npm packages -- a few minutes)"
if command -v go >/dev/null 2>&1; then
    ( cd "${P}/setup" && go vet ./... && go test -count=1 ./... && go build -o "${T}/setup_tui" . ) >"${T}/setup.log" 2>&1 \
        && ok "setup: vet, tests, build" || { bad "setup"; tail -8 "${T}/setup.log" | sed 's/^/        /'; }
    ( cd "${P}/ui/backend" && go build -o "${T}/backend" . ) >"${T}/backend.log" 2>&1 \
        && ok "backend builds" || { bad "backend build"; tail -8 "${T}/backend.log" | sed 's/^/        /'; }
else warn "Go not installed -- Go builds skipped"; fi
if command -v npm >/dev/null 2>&1; then
    ( cd "${P}/ui/frontend" && npm ci --no-audit --no-fund && npm run build ) >"${T}/fe.log" 2>&1 \
        && ok "frontend: npm ci + build" || { bad "frontend"; tail -10 "${T}/fe.log" | sed 's/^/        /'; }
    if [[ -f "${P}/ui/package.json" ]]; then
        ( cd "${P}/ui" && npm ci --no-audit --no-fund ) >"${T}/proxy.log" 2>&1 \
            && ok "proxy (ui/): npm ci" || { bad "proxy npm ci"; tail -8 "${T}/proxy.log" | sed 's/^/        /'; }
    fi
else warn "npm not installed -- frontend/proxy skipped"; fi

echo; line
echo " RESULT: ${PASS} passed, ${FAIL} failed, ${WARN} warnings"
line
[[ ${FAIL} -eq 0 ]] && echo " The tarball is good to hand over." || echo " Send me the output -- do not hand the tarball over yet."
exit 0
