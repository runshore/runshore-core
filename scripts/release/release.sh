#!/usr/bin/env bash
###############################################################################
# scripts/release/release.sh -- cut a new version of the Database Assessment Platform.
#
#   bash scripts/release/release.sh patch    1.1.0 -> 1.1.1   fixes only
#   bash scripts/release/release.sh minor    1.1.0 -> 1.2.0   new features, nothing breaks
#   bash scripts/release/release.sh major    1.1.0 -> 2.0.0   something incompatible
#   bash scripts/release/release.sh 1.4.0    an exact version
#
# It: checks the tree is clean, works out the next version (from the latest
# vX.Y.Z tag), lists every commit since the last release, writes that into
# docs/CHANGELOG.md, commits "Release vX.Y.Z" and creates the annotated git
# tag vX.Y.Z. The tag is the version (there is no VERSION file). Shows everything and asks before writing.
# Then: git push --follow-tags   and   bash scripts/release/package_release.sh
###############################################################################
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "[FAIL] run inside the repo"; exit 2; }
cd "${ROOT}"
fail() { echo "[FAIL] $*"; exit 1; }
BUMP="${1:-}"
[[ -n "${BUMP}" ]] || fail "say which kind: patch | minor | major | X.Y.Z   (e.g. bash scripts/release/release.sh minor)"
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || fail "uncommitted changes -- commit them first"

LAST_TAG="$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -1)"
CUR="${LAST_TAG#v}"; CUR="${CUR:-1.0.0}"
[[ "${CUR}" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || fail "current version '${CUR}' is not X.Y.Z"
MA="${BASH_REMATCH[1]}"; MI="${BASH_REMATCH[2]}"; PA="${BASH_REMATCH[3]}"
case "${BUMP}" in
    patch) NEXT="${MA}.${MI}.$((PA+1))" ;;
    minor) NEXT="${MA}.$((MI+1)).0" ;;
    major) NEXT="$((MA+1)).0.0" ;;
    *) [[ "${BUMP}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "'${BUMP}' is not patch, minor, major or X.Y.Z"; NEXT="${BUMP}" ;;
esac
git rev-parse -q --verify "refs/tags/v${NEXT}" >/dev/null && fail "tag v${NEXT} already exists"

RANGE="HEAD"; [[ -n "${LAST_TAG}" ]] && RANGE="${LAST_TAG}..HEAD"
# dbplat-release-unreleased: repo-sync working-tree commits carry no information -- left out
NOTES="$(git log --no-merges --reverse --format='- %s (%h)' ${RANGE} | grep -v -- '- Release v' | grep -v -- '- repo-sync: Mac working tree at ' || true)"
SYNCS="$(git log --no-merges --format='%s' ${RANGE} | grep -c '^repo-sync: Mac working tree at ' || true)"
[[ -n "${NOTES}" || "${SYNCS:-0}" -gt 0 ]] || fail "no commits since ${LAST_TAG:-the start} -- nothing to release"
[[ -n "${NOTES}" ]] || NOTES="- (only repo-sync commits; see the notes above)"
N="$(echo "${NOTES}" | wc -l | tr -d ' ')"
DAY="$(date +%Y-%m-%d)"

echo "=================================================="
echo " RELEASE v${NEXT}   (current: ${CUR}, last tag: ${LAST_TAG:-none})"
echo "=================================================="
echo " ${N} commit(s) since ${LAST_TAG:-the start}:"
echo "${NOTES}" | sed 's/^/   /' | head -60
[[ "${N}" -gt 60 ]] && echo "   ... and $((N-60)) more (all go into docs/CHANGELOG.md)"
echo
[[ "${SYNCS:-0}" -gt 0 ]] && echo "   (+ ${SYNCS} 'repo-sync: Mac working tree' commits, left out of the notes)"
if grep -q '^## Unreleased' docs/CHANGELOG.md 2>/dev/null; then
    echo " The '## Unreleased' section of docs/CHANGELOG.md becomes '## v${NEXT}' (its notes kept),"
    echo " with the commit list above added under it."
fi
echo " Will: add a v${NEXT} section to docs/CHANGELOG.md,"
echo "       commit 'Release v${NEXT}', create tag v${NEXT}."
echo " (Type y and Enter. Do not paste other commands while this waits.)"
a=""
if [[ "${RELEASE_YES:-}" == 1 ]]; then   # dbplat-release-yes: the caller already asked
    a=y; echo " Release v${NEXT}? yes (answered once at the start)"
else
    read -r -p "Release v${NEXT}? (y/N) " a </dev/tty || true
fi
[[ "${a}" == y || "${a}" == Y ]] || { echo " Nothing changed."; exit 0; }

python3 - "${NEXT}" "${DAY}" "${NOTES}" <<'PY'
import sys
from pathlib import Path
ver, day, notes = sys.argv[1], sys.argv[2], sys.argv[3]
p = Path("docs/CHANGELOG.md")
section = f"## v{ver} -- {day}\n\n{notes}\n"
s0 = p.read_text() if p.exists() else ""
L0 = s0.split("\n")
u = next((k for k, l in enumerate(L0) if l.startswith("## Unreleased")), None)
if u is not None:   # dbplat-release-unreleased: the hand-written notes become this version
    e = next((k for k in range(u + 1, len(L0)) if L0[k].startswith("## ")), len(L0))
    body = "\n".join(L0[u + 1:e]).strip("\n")
    new = [f"## v{ver} -- {day}", "", body, "", "Commits:", "", notes, ""]
    out = "\n".join(L0[:u] + new + L0[e:])
    p.write_text(out if out.endswith("\n") else out + "\n")
elif p.exists():
    s = p.read_text()
    lines = s.split("\n")
    # insert after the title block (first line starting with '# ' and its following blank/intro lines)
    i = 0
    if lines and lines[0].startswith("# "):
        i = 1
        while i < len(lines) and not lines[i].startswith("## "):
            i += 1
    out = "\n".join(lines[:i]).rstrip("\n") + "\n\n" + section + "\n" + "\n".join(lines[i:]).lstrip("\n")
else:
    out = ("# Changelog\n\nAll notable changes to the Database Assessment Platform. "
           "Versions follow MAJOR.MINOR.PATCH (semantic versioning).\n\n" + section)
p.write_text(out if out.endswith("\n") else out + "\n")
PY
git add docs/CHANGELOG.md
git commit -q -m "Release v${NEXT}

$(echo "${NOTES}" | head -40)" || fail "commit failed"
git tag -a "v${NEXT}" -m "v${NEXT} -- ${DAY}

${NOTES}" || fail "tag failed"
echo
echo "[OK]   released v${NEXT}: commit $(git rev-parse --short HEAD), tag v${NEXT}"
echo " Next:"
echo "   git push --follow-tags          (sends the commits AND the tag to GitHub)"
echo "   bash scripts/release/package_release.sh   (builds database-assessment-platform-v${NEXT}.tar.gz)"
exit 0
