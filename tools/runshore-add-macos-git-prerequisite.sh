#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="${RUNSHORE_REPO:-$HOME/runshore-v2-containerd}"
FILE="PRE_REQUISITES.md"
EXPECTED_BRANCH="work/containerd-runtime"

[[ -d "$ROOT/.git" ]] || { echo "ERROR: RunShore repository not found: $ROOT" >&2; exit 1; }
cd "$ROOT"
BRANCH="$(git branch --show-current)"
[[ "$BRANCH" == "$EXPECTED_BRANCH" ]] || { echo "ERROR: expected $EXPECTED_BRANCH; found $BRANCH" >&2; exit 1; }
[[ -f "$FILE" ]] || { echo "ERROR: $FILE not found" >&2; exit 1; }
git diff --cached --quiet -- "$FILE" && { echo "ERROR: $FILE is not staged; refusing unexpected edit state" >&2; exit 1; }

python3 - "$FILE" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
old = "- Homebrew installed and available in the Terminal environment.\n- Lima (`limactl`). The RunShore macOS prerequisite installer installs Lima with Homebrew when it is missing."
new = "- Homebrew installed and available in the Terminal environment.\n- Git CLI (`git`) available on the Mac for Git-based clone, fetch, and updates. Check with `git --version`; if it is missing, install it using your organisation-approved method before choosing Git-based access. Git is not required for a public guest release archive.\n- Lima (`limactl`). The RunShore macOS prerequisite installer installs Lima with Homebrew when it is missing."
count = s.count(old)
if count != 1:
    print(f"ERROR: expected the macOS Homebrew/Lima prerequisite block exactly once; found {count}. No changes made.", file=sys.stderr)
    sys.exit(2)
Path('/tmp/runshore-prereq-candidate.md').write_text(s.replace(old, new, 1))
PY

CANDIDATE="$(mktemp "${TMPDIR:-/tmp}/runshore-prereq.XXXXXX")"
BACKUP_DIR="$HOME/RunShore-Safe-Backups/macos-git-prerequisite-$(date +%Y%m%dT%H%M%S)"
mkdir -p "$BACKUP_DIR"
cp -p "$FILE" "$BACKUP_DIR/$FILE.before"
cp /tmp/runshore-prereq-candidate.md "$CANDIDATE"
rm -f /tmp/runshore-prereq-candidate.md

printf 'Repository: %s\nBranch: %s\nBackup: %s\n' "$ROOT" "$BRANCH" "$BACKUP_DIR/$FILE.before"
echo
echo '===== PROPOSED MACOS GIT PREREQUISITE ====='
diff -u "$FILE" "$CANDIDATE" || true
echo
read -r -p 'Apply and stage this PRE_REQUISITES.md-only correction? Type y to approve: ' APPROVE
if [[ "$APPROVE" != "y" ]]; then
  rm -f "$CANDIDATE"
  echo 'Not applied. Existing staged document remains unchanged.'
  exit 0
fi

cp "$CANDIDATE" "$FILE"
rm -f "$CANDIDATE"
git add -- "$FILE"
git diff --cached --check

echo
echo '[OK] macOS Git prerequisite added and PRE_REQUISITES.md staged.'
git diff --cached --stat -- "$FILE"
git status --short
