#!/usr/bin/env bash
###############################################################################
# scripts/release/package_release.sh -- build the release tarball of the Database Assessment
# Platform. (tools/secure.sh stays your private backup/restore tool.)
#
#   bash scripts/release/package_release.sh          newest vX.Y.Z tag
#   bash scripts/release/package_release.sh v2.2.0   a given release
# What goes in: EXACTLY the source of that tag (git archive). runtime/tools/
# (YCSB, used by the workload images) is kept; runtime state is not. So:
#   - no secrets (shared/secrets/, secrets.env, licence files are git-ignored)
#   - no runtime/, logs/, node_modules/, built binaries, personal files
#   - committed config files the scripts need (e.g. */deploy/docker/runtime.env)
#     ARE kept -- v2 dropped every *.env, which broke the Docker deploys
# It does NOT change your repo (v2 rewrote README/setup.sh/go.mod in place).
#
# Checks before the tarball is accepted (any failure -> no tarball):
#   1. the package is exactly a release tag
#   2. required files present
#   3. no forbidden paths (secrets, .git, node_modules, runtime state, binaries)
#   4b. your email (git config user.email) -> your_email in every packaged file
#   4c. Ask AI corpus boundary: dev-only commands, personal paths and LAN addresses in the
#      shipped Ask AI docs are reported; once reviewed (--accept), a NEW hit blocks the package
#   4. credential scan of every file: AWS, GCP, GitHub, Slack, Anthropic,
#      New Relic (incl. eu01x.../...NRAL licence keys), PMM/Grafana glsa_ tokens,
#      Azure storage keys, private keys -- file NAMES shown, never values
#   5. office documents and PDFs are LEFT OUT (they stay in git; clients get the Markdown docs);
#      key files (.pem, .p12, .key...) are listed -> you confirm
#   6. setup builds and its tests pass FROM THE PACKAGE ITSELF (fresh copy)
# Output: ~/platform-releases/vX.Y.Z/database-assessment-platform-vX.Y.Z.tar.gz
#         + .sha256
###############################################################################
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "[FAIL] run inside the repo"; exit 2; }
cd "${ROOT}"
OUTDIR="${HOME}/platform-backups"; mkdir -p "${OUTDIR}"
VER="${1:-$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -1)}"
[[ -n "${VER}" ]] || { echo "[FAIL] no vX.Y.Z tag yet -- run: bash scripts/release/release.sh minor"; exit 1; }
git rev-parse -q --verify "refs/tags/${VER}" >/dev/null || { echo "[FAIL] tag ${VER} does not exist (tags: $(git tag -l 'v*' | tr '\n' ' '))"; exit 1; }
COMMIT="$(git rev-parse --short "${VER}^{commit}")"
NAME="database-assessment-platform-${VER}"
OUTDIR="${HOME}/platform-releases/${VER}"; mkdir -p "${OUTDIR}"
OUT="${OUTDIR}/${NAME}.tar.gz"
T="$(mktemp -d)"; trap 'rm -rf "${T}"' EXIT
STAGE="${T}/${NAME}"
fail() { echo "[FAIL] $*"; echo "       No tarball created."; exit 1; }
ok()   { echo "[OK]   $*"; }
line() { echo "=================================================="; }

line; echo " RELEASE PACKAGE -- ${VER} (commit ${COMMIT})"; line
[[ ! -e "${OUT}" ]] || fail "${OUT} already exists -- this version was packaged before"

# 1. the release is the tag, not your working folder
ok "packaging tag ${VER} = commit ${COMMIT} ($(git log -1 --format=%s "${VER}" | cut -c1-60))"

# stage the committed tree
mkdir -p "${STAGE}"
git archive --format=tar "${VER}" | tar -x -C "${STAGE}" || fail "git archive failed"
# Build the reviewed Ask AI corpus into the release itself. Runtime retrieval
# must not depend on the developer checkout or a manually prepared index.
python3 "${STAGE}/scripts/release/build_knowledge_bundle.py" --root "${STAGE}" \
    || fail "approved Ask AI knowledge bundle could not be built"
# Ask AI vector index (r5): built from the staged corpus, then verified against it. An index copied from a
# developer checkout can never ship. Without an embedding service the package ships no index and Ask AI
# searches by keyword, which works on its own.
rm -rf "${STAGE}/rag"
if [[ -n "${RAG_EMBED_URL:-}" ]]; then
    bash "${STAGE}/scripts/release/build_rag_index.sh" --root "${STAGE}" >"${T}/rag-index.log" 2>&1 \
        || { tail -20 "${T}/rag-index.log" | sed 's/^/    /'; fail "Ask AI vector index could not be built and verified (log above)"; }
    ok "Ask AI vector index built from the staged corpus and verified ($(grep -o 'chunks=[0-9]*' "${T}/rag-index.log" | head -1))"
else
    ok "RAG_EMBED_URL not set: package ships without a vector index (Ask AI uses keyword search)"
fi
cat > "${STAGE}/RELEASE-MANIFEST.md" <<EOF
# Release Manifest

- Project: Database Assessment Platform
- Version: ${VER}
- Commit: $(git rev-parse "${VER}^{commit}")
- Built: $(date -u '+%Y-%m-%d %H:%M:%S UTC')
- Contents: the committed source tree at that commit (git archive). No Git
  history, no secrets, no runtime state, no dependencies, no build output.
- Credentials are NOT included. Enter your own in the web UI (ADMIN) or with
  setup: bash setup/setup.sh
EOF
# dbplat-no-office-docs (25 Nov 2026): client packages carry the Markdown docs only. Word, Excel,
# PowerPoint, PDF, Pages and Numbers files stay in git but are removed from the staged copy.
OFFICE_LEFT_OUT="$(cd "${STAGE}" && find . -type f \( -iname '*.doc' -o -iname '*.docx' -o -iname '*.xls' -o -iname '*.xlsx' -o -iname '*.ppt' -o -iname '*.pptx' -o -iname '*.pdf' -o -iname '*.pages' -o -iname '*.numbers' \) | sed 's|^\./||' | sort)"
if [[ -n "${OFFICE_LEFT_OUT}" ]]; then
    (cd "${STAGE}" && printf '%s\n' "${OFFICE_LEFT_OUT}" | tr '\n' '\0' | xargs -0 rm -f)
    ok "left out $(printf '%s\n' "${OFFICE_LEFT_OUT}" | wc -l | tr -d ' ') office/PDF document(s) -- they stay in git; clients get the Markdown docs"
fi
# Internal UI patch payload snapshots (tools/ui/payload) are developer-only: they stay in git and are left out of the
# package, as RELEASE-CANDIDATE-NOTES.md says. test_release.sh skips the same folder when it compares with the tag.
if [[ -d "${STAGE}/tools/ui/payload" ]]; then
    PAYLOAD_N="$(find "${STAGE}/tools/ui/payload" -type f | wc -l | tr -d ' ')"
    rm -rf "${STAGE}/tools/ui/payload"
    ok "left out ${PAYLOAD_N} internal UI patch payload file(s) (tools/ui/payload) -- they stay in git"
fi
FILES="$(cd "${STAGE}" && find . -type f | sed 's|^\./||' | sort)"
ok "staged $(echo "${FILES}" | wc -l | tr -d ' ') files"

# 2. required files
MISS=""
for f in README.md setup/setup.sh setup/setup.go setup/go.mod setup/go.sum scripts/runtime/manage-stack.sh \
         ui/backend/go.mod ui/frontend/package.json; do
    [[ -f "${STAGE}/${f}" ]] || MISS="${MISS} ${f}"
done
[[ -z "${MISS}" ]] || fail "required files missing:${MISS}"
ok "required files present"
for f in SECURITY.md docs/recruiter/README.md; do
    [[ -f "${STAGE}/${f}" ]] || echo "[INFO] optional ${f} not in the repo (not added -- this script never changes your repo)"
done

# 3. forbidden paths
# dbplat-allow-sysbench-source: the MySQL Kubernetes workload image is built from this vendored source
BAD="$(echo "${FILES}" | grep -v '^runtime/tools/' | grep -vE '^db-platform/mysql/workload/kubernetes/vendor/sysbench-[0-9.]+\.tar\.gz$' | grep -vE '\.(example|sample|template)$' | grep -E '(^|/)\.git/|(^|/)node_modules/|^shared/secrets/runtime/|(^|/)secrets\.env$|\.lic$|\.tfstate(\.backup)?$|(^|/)\.terraform/|^runtime/|^logs/|(^|/)bin/setup_tui$|^ui/backend/backend$|\.tar\.gz$|\.tgz$|\.tar$|(^|/)ASE_Suite[^/]*$' || true)"
[[ -z "${BAD}" ]] || { echo "${BAD}" | head -20 | sed 's/^/    /'; fail "forbidden paths in the package (above) -- they are committed: remove them from git first"; }
ok "no secrets folder, state, dependencies or binaries"

# 4. credential scan
python3 - "${STAGE}" >"${T}/scan.txt" <<'PY'
import re, sys
from pathlib import Path
root = Path(sys.argv[1])
pats = {
 "AWS access key": rb"AKIA[0-9A-Z]{16}",
 "GCP API key": rb"AIza[0-9A-Za-z_-]{35}",
 "GCP service-account private key": rb'"private_key"\s*:\s*"-----BEGIN',
 "GitHub token": rb"gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}",
 "Slack token": rb"xox[baprs]-[A-Za-z0-9-]{20,}",
 "Anthropic key": rb"sk-ant-[A-Za-z0-9_-]{20,}",
 "New Relic licence key": rb"\b[0-9a-fA-F]{36}NRAL\b|\beu01x[0-9a-zA-Z]{30,}",
 "New Relic API/insert key": rb"\bNRAK-[A-Z0-9]{20,}|\bNRII-[A-Za-z0-9_-]{20,}",
 "PMM/Grafana token": rb"\bglsa_[A-Za-z0-9_]{20,}",
 "Azure storage key": rb"(?i)(AccountKey|storage_?key)[\"']?\s*[=:]\s*[\"']?[A-Za-z0-9+/]{86}==",
 "private key": rb"-----BEGIN (?:RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----",
}
for p in sorted(root.rglob("*")):
    if not p.is_file() or p.is_symlink() or p.stat().st_size > 5_000_000: continue
    data = p.read_bytes()
    if b"\0" in data[:4096]: continue
    rel = p.relative_to(root).as_posix()
    for name, rx in pats.items():
        hits = re.findall(rx, data)
        if not hits: continue
        # Known test fixtures only: ui/backend/ai/safety_test.go checks that secrets are redacted, so it holds
        # Amazon's documented example key, an alphabet-order token and one sample key block. Exact values only:
        # any other secret, or an extra one, in that file is still reported.
        if rel == "ui/backend/ai/safety_test.go":
            if name == "AWS access key" and all(h == b"AKIA" + b"IOSFODNN7EXAMPLE" for h in hits): continue
            if name == "GitHub token" and all(h == b"ghp_" + b"abcdefghijklmnopqrstuvwxyz0123456789" for h in hits): continue
            if name == "private key" and len(hits) == 1: continue
        print("%s\t%s" % (rel, name))
PY
if [[ -s "${T}/scan.txt" ]]; then
    sed 's/^/    /' "${T}/scan.txt"
    fail "possible credentials in committed files (file and kind above; values not shown). Check each one; remove real secrets from git."
fi
ok "credential scan: nothing found (AWS, GCP, GitHub, Slack, Anthropic, New Relic, PMM, Azure, private keys)"

# 4c. Ask AI corpus boundary (r5): the shipped Ask AI sources must not carry dev-only commands
# (docker run/exec/build, minikube), real personal paths or LAN addresses. Warn only until a person has
# reviewed the hits and run: python3 scripts/release/check_corpus_boundary.py --accept
# After that, only a NEW hit blocks the package. Held sources (manifest "# HELD" lines) are not shipped.
python3 "${STAGE}/scripts/release/check_corpus_boundary.py" --root "${STAGE}" \
    || fail "new dev-only commands, personal paths or LAN addresses in the Ask AI docs (above). Fix them, or review and accept with: python3 scripts/release/check_corpus_boundary.py --accept"
ok "Ask AI corpus boundary checked (see the lines above for anything awaiting review)"

# 4b. personal email -> your_email (dbplat-scrub-email)
# Your own address (git config user.email, plus any in RELEASE_SCRUB_EMAILS,
# space-separated) is replaced by "your_email" everywhere in the PACKAGE --
# text files and the text inside .docx/.xlsx/.pptx. Your repo is not changed.
# The address itself is never written into this script or printed.
SCRUB="$(git config user.email 2>/dev/null) ${RELEASE_SCRUB_EMAILS:-}"
python3 - "${STAGE}" ${SCRUB} >"${T}/scrub.txt" <<'PY'
import io, re, sys, zipfile
from pathlib import Path
root = Path(sys.argv[1])
emails = sorted({e.strip().lower() for e in sys.argv[2:] if "@" in e}, key=len, reverse=True)
if not emails:
    print("NOEMAIL"); sys.exit(0)
rx = re.compile(b"|".join(re.escape(e.encode()) for e in emails), re.I)
OFFICE = (".docx", ".xlsx", ".pptx")
changed, left = [], []
def strip_tags(b): return re.sub(rb"<[^>]+>", b"", b)
for p in sorted(root.rglob("*")):
    if not p.is_file() or p.is_symlink(): continue
    rel = p.relative_to(root).as_posix()
    if p.suffix.lower() in OFFICE:
        try:
            zin = zipfile.ZipFile(p)
        except zipfile.BadZipFile:
            continue
        out, hit = io.BytesIO(), False
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zout:
            for info in zin.infolist():
                data = zin.read(info.filename)
                if info.filename.endswith((".xml", ".rels")) and rx.search(data):
                    data, hit = rx.sub(b"your_email", data), True
                zout.writestr(info, data)
        if hit:
            p.write_bytes(out.getvalue()); changed.append(rel)
        # still there (e.g. split across formatting runs)?
        with zipfile.ZipFile(p) as z:
            if any(rx.search(strip_tags(z.read(n))) for n in z.namelist() if n.endswith(".xml")):
                left.append(rel)
        continue
    data = p.read_bytes()
    if b"\0" in data[:4096]:
        if rx.search(data): left.append(rel)
        continue
    if rx.search(data):
        p.write_bytes(rx.sub(b"your_email", data)); changed.append(rel)
for c in changed: print("CHANGED\t" + c)
for l in left: print("LEFT\t" + l)
PY
if grep -q '^NOEMAIL' "${T}/scrub.txt"; then
    echo "[WARN] git user.email not set -- personal email scrub skipped"
elif grep -q '^LEFT' "${T}/scrub.txt"; then
    grep '^LEFT' "${T}/scrub.txt" | cut -f2 | sed 's/^/    /'
    fail "your email is still in the files above (binary, or split inside a document) -- edit them in the repo"
else
    n="$(grep -c '^CHANGED' "${T}/scrub.txt" || true)"
    if [[ "${n}" -gt 0 ]]; then
        ok "personal email replaced by your_email in ${n} file(s):"
        grep '^CHANGED' "${T}/scrub.txt" | cut -f2 | sed 's/^/       /'
    else
        ok "personal email: not in any packaged file"
    fi
fi

# 5. key files -> confirm (office documents and PDFs were left out above)
DOCS="$(echo "${FILES}" | grep -iE '\.(docx?|xlsx?|pptx?|pdf|pages|numbers|key|pem|p12|pfx|jks)$' || true)"
if [[ -n "${DOCS}" ]]; then
    echo "[CHECK] these committed files will be in the package -- make sure none is personal or secret:"
    echo "${DOCS}" | sed 's/^/    /'
    echo " (Type y and Enter. Do not paste other commands while this waits.)"
    a=""; read -r -p "Include them? (y/N) " a </dev/tty || true
    [[ "${a}" == y || "${a}" == Y ]] || fail "stopped so you can remove them from git (git rm --cached <file>, then commit)"
else
    ok "no office documents or key files in the package"
fi

# 6. setup builds and passes its tests from the package itself
if command -v go >/dev/null 2>&1; then
    ( cd "${STAGE}/setup" && GOFLAGS=-mod=readonly go vet ./... && GOFLAGS=-mod=readonly go test -count=1 ./... \
      && GOFLAGS=-mod=readonly go build -o "${T}/setup_check" . ) >"${T}/setup.log" 2>&1 \
      || { tail -15 "${T}/setup.log" | sed 's/^/    /'; fail "setup does not build/test from the package"; }
    rm -rf "${STAGE}/setup/bin"   # nothing built inside the package
    ok "setup: vet, tests and build pass from the packaged copy"
else
    echo "[WARN] Go not installed -- setup build check skipped"
fi

# build the tarball
# macOS adds hidden file attributes (com.apple.provenance ...); Linux tar warns
# about every one, so they are left out of the tarball.
TARFLAGS=""; tar --version 2>/dev/null | grep -qi bsdtar && TARFLAGS="--no-xattrs --no-mac-metadata"
COPYFILE_DISABLE=1 tar ${TARFLAGS} -czf "${OUT}.tmp" -C "${T}" "${NAME}" || fail "tar failed"
gzip -t "${OUT}.tmp" || fail "gzip integrity check failed"
N="$(tar -tzf "${OUT}.tmp" | grep -vc '/$')"
mv "${OUT}.tmp" "${OUT}"
( cd "${OUTDIR}" && shasum -a 256 "$(basename "${OUT}")" > "$(basename "${OUT}").sha256" )

echo
line; echo " RELEASE TARBALL CREATED"; line
echo " File     : ${OUT}"
echo " Checksum : ${OUT}.sha256"
echo " Size     : $(du -h "${OUT}" | cut -f1)   (${N} files)"
echo " Version  : ${VER}"
echo " Commit   : $(git rev-parse "${VER}^{commit}")"
echo
echo " To install elsewhere:  tar -xzf $(basename "${OUT}")  then follow README.md > Install"
exit 0
