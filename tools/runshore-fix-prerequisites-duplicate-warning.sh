#!/usr/bin/env bash
set -Eeuo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "ERROR: Run this script from inside the RunShore Git repository."
  exit 1
}
cd "$REPO_ROOT"

EXPECTED_BRANCH="work/containerd-runtime"
ACTUAL_BRANCH="$(git branch --show-current)"
FILE="PRE_REQUISITES.md"

[[ "$ACTUAL_BRANCH" == "$EXPECTED_BRANCH" ]] || {
  echo "ERROR: Expected branch $EXPECTED_BRANCH; found $ACTUAL_BRANCH."
  exit 1
}
[[ -f "$FILE" ]] || { echo "ERROR: $FILE not found."; exit 1; }
git diff --cached --quiet -- "$FILE" && {
  echo "ERROR: $FILE is not staged. Refusing to make an unreviewed change."
  exit 1
}
git diff --quiet -- "$FILE" || {
  echo "ERROR: $FILE has unstaged edits. Review them before continuing."
  exit 1
}

TMP_FILE="$(mktemp)"
trap 'rm -f "$TMP_FILE"' EXIT

python3 - "$FILE" "$TMP_FILE" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text(encoding="utf-8")
old = (
    "If the fingerprint does not match, remove the temporary file and stop. Do not install the key.\n\n"
    "If the fingerprint does not match, stop. Do not add the key, delete existing host records, disable host verification or use `StrictHostKeyChecking=no`. Contact your IT/security team or RunShore supplier."
)
new = (
    "If the fingerprint does not match, remove the temporary file and stop. Do not install the key, "
    "delete existing host records, disable host verification or use `StrictHostKeyChecking=no`. "
    "Contact your IT/security team or RunShore supplier."
)
count = source.count(old)
if count != 1:
    raise SystemExit(f"ERROR: Expected the duplicate warning exactly once; found {count}. No changes made.")
Path(sys.argv[2]).write_text(source.replace(old, new, 1), encoding="utf-8")
PY

echo "Repository: $REPO_ROOT"
echo "Branch:     $ACTUAL_BRANCH"
echo
echo "===== PROPOSED ONE-PARAGRAPH CORRECTION ====="
diff -u --label "$FILE (current)" --label "$FILE (proposed)" "$FILE" "$TMP_FILE" || true

echo
read -r -p "Apply this correction and update the staged PRE_REQUISITES.md? Type y to approve: " APPROVE
[[ "$APPROVE" == "y" ]] || { echo "Cancelled; no files changed."; exit 0; }

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="$HOME/RunShore-Safe-Backups/prerequisites-duplicate-warning-$STAMP"
mkdir -p "$BACKUP_DIR"
cp -p "$FILE" "$BACKUP_DIR/$FILE.before"
mv "$TMP_FILE" "$FILE"
git add -- "$FILE"

if ! git diff --cached --check; then
  echo "ERROR: Staged whitespace validation failed. Restoring backup."
  cp -p "$BACKUP_DIR/$FILE.before" "$FILE"
  git add -- "$FILE"
  exit 1
fi

echo "Applied successfully."
echo "Backup: $BACKUP_DIR/$FILE.before"
echo
echo "===== UPDATED STAGED DIFF ====="
git diff --cached -- "$FILE"
echo
echo "===== STAGED FILES ====="
git diff --cached --name-status
