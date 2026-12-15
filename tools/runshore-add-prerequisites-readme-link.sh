#!/usr/bin/env bash
set -Eeuo pipefail

# Add the customer pre-requisites link to the RunShore README.
# This script changes README.md only, creates a timestamped backup,
# displays the exact diff, and requires an explicit y confirmation.

ROOT_DIR="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "ERROR: Run this from inside the RunShore Git repository."
  exit 1
}
cd "$ROOT_DIR"

if [[ "$(basename "$ROOT_DIR")" != "runshore-v2-containerd" ]]; then
  echo "ERROR: Expected repository directory runshore-v2-containerd; found: $ROOT_DIR"
  exit 1
fi

BRANCH="$(git branch --show-current)"
if [[ "$BRANCH" != "work/containerd-runtime" ]]; then
  echo "ERROR: Expected branch work/containerd-runtime; found: $BRANCH"
  exit 1
fi

README="$ROOT_DIR/README.md"
GUIDE="$ROOT_DIR/PRE_REQUISITES.md"
[[ -f "$README" ]] || { echo "ERROR: README.md not found."; exit 1; }
[[ -f "$GUIDE" ]] || { echo "ERROR: PRE_REQUISITES.md not found."; exit 1; }

echo "Repository: $ROOT_DIR"
echo "Branch:     $BRANCH"

if grep -q 'PRE_REQUISITES.md' "$README"; then
  echo "No change required: README.md already references PRE_REQUISITES.md."
  exit 0
fi

if ! grep -q '^## What it does$' "$README"; then
  echo "ERROR: Expected insertion heading '## What it does' was not found. No files changed."
  exit 1
fi

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="$HOME/RunShore-Safe-Backups/readme-prerequisites-link-$STAMP"
mkdir -p "$BACKUP_DIR"
cp -p "$README" "$BACKUP_DIR/README.md.before"

TMP_FILE="$(mktemp "$ROOT_DIR/.README.md.XXXXXX")"
trap 'rm -f "$TMP_FILE"' EXIT

awk '
  /^## What it does$/ && !inserted {
    print "## Before Installation"
    print ""
    print "**Customers:** Read [PRE_REQUISITES.md](PRE_REQUISITES.md) before installing or updating RunShore."
    print ""
    print "---"
    print ""
    inserted=1
  }
  { print }
  END { if (!inserted) exit 2 }
' "$README" > "$TMP_FILE"

printf '\n===== PROPOSED README CHANGE =====\n'
diff -u --label README.md.before --label README.md "$README" "$TMP_FILE" || true
printf '\nBackup: %s/README.md.before\n' "$BACKUP_DIR"
printf '\nApply this README-only change? Type y to approve: '
read -r ANSWER
if [[ "$ANSWER" != "y" && "$ANSWER" != "Y" ]]; then
  echo "Not applied. README.md remains unchanged. Backup retained at: $BACKUP_DIR"
  exit 0
fi

cp "$TMP_FILE" "$README"
if ! git diff --check -- README.md; then
  echo "ERROR: git diff --check failed. Restoring README.md from backup."
  cp -p "$BACKUP_DIR/README.md.before" "$README"
  exit 1
fi

echo "Applied successfully."
echo "Backup: $BACKUP_DIR/README.md.before"
printf '\n===== RESULTING README DIFF =====\n'
git --no-pager diff -- README.md
