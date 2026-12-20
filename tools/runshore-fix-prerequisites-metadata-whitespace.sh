#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="${HOME}/runshore-v2-containerd"
FILE="PRE_REQUISITES.md"

if [[ ! -d "$ROOT/.git" ]]; then
  echo "ERROR: RunShore repository not found at $ROOT" >&2
  exit 1
fi
cd "$ROOT"

branch="$(git branch --show-current)"
if [[ "$branch" != "work/containerd-runtime" ]]; then
  echo "ERROR: Expected branch work/containerd-runtime; found '$branch'. No changes made." >&2
  exit 1
fi

expected="$(printf '%s\n' PRE_REQUISITES.md README.md | LC_ALL=C sort)"
actual="$(git diff --cached --name-only | LC_ALL=C sort)"
if [[ "$actual" != "$expected" ]]; then
  echo "ERROR: Staged files are not exactly PRE_REQUISITES.md and README.md. No changes made." >&2
  printf '%s\n' "$actual"
  exit 1
fi

if [[ ! -f "$FILE" ]]; then
  echo "ERROR: $FILE is missing. No changes made." >&2
  exit 1
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
python3 - "$FILE" "$tmp" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1])
target = Path(sys.argv[2])
lines = source.read_text(encoding="utf-8").splitlines()
labels = ("**Document:**", "**Version:**", "**Last reviewed:**")
if len(lines) < 5:
    raise SystemExit("ERROR: PRE_REQUISITES.md is shorter than expected; no changes made.")
for index, label in zip(range(2, 5), labels):
    if not lines[index].rstrip().startswith(label):
        raise SystemExit(
            f"ERROR: Expected {label} on line {index + 1}; no changes made."
        )
    lines[index] = "- " + lines[index].strip()
target.write_text("\n".join(lines) + "\n", encoding="utf-8")
PY

echo "Repository: $ROOT"
echo "Branch:     $branch"
echo
echo "===== PROPOSED METADATA FORMATTING CHANGE ====="
diff -u "$FILE" "$tmp" || true

echo
read -r -p "Apply this three-line formatting correction? Type y to approve: " answer
if [[ "$answer" != "y" ]]; then
  echo "Cancelled. No changes made."
  exit 0
fi

backup_dir="$HOME/RunShore-Safe-Backups/prerequisites-metadata-whitespace-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$backup_dir"
cp -p "$FILE" "$backup_dir/PRE_REQUISITES.md.before"
cp "$tmp" "$FILE"

git add -- "$FILE"
if ! git diff --cached --check; then
  cp -p "$backup_dir/PRE_REQUISITES.md.before" "$FILE"
  git add -- "$FILE"
  echo "ERROR: Validation failed; original file restored and restaged." >&2
  echo "Backup: $backup_dir/PRE_REQUISITES.md.before" >&2
  exit 1
fi

new_actual="$(git diff --cached --name-only | LC_ALL=C sort)"
if [[ "$new_actual" != "$expected" ]]; then
  cp -p "$backup_dir/PRE_REQUISITES.md.before" "$FILE"
  git add -- "$FILE"
  echo "ERROR: Staged file set changed unexpectedly; original file restored and restaged." >&2
  echo "Backup: $backup_dir/PRE_REQUISITES.md.before" >&2
  exit 1
fi

echo "Applied successfully."
echo "Backup: $backup_dir/PRE_REQUISITES.md.before"
echo "Validation: git diff --cached --check PASS"
echo
git diff --cached --stat -- README.md PRE_REQUISITES.md
