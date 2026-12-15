#!/usr/bin/env bash
set -Eeuo pipefail

# Run on the Mac. Read-only Git review for commits after the 9 Dec handover
# plus metadata inspection of suspicious root-level untracked paths.

EXPECTED_REPO="$HOME/runshore-v2-containerd"
EXPECTED_BRANCH="work/containerd-runtime"
HANDOVER_COMMIT="d94fe4880c0f41640e015dab05bd5af12752edce"
EXPECTED_PARENT="5166198a0a2a33dc48fd579b4a96f070a46d360c"
SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPT_PATH="$SCRIPT_DIR/$SCRIPT_NAME"

# Re-run through tee so the complete live output can be copied to the clipboard.
if [[ "${RUNSHORE_AUDIT_TEE:-0}" != "1" ]]; then
  LOG_FILE="$(mktemp -t runshore-containerd-followup-audit)"
  set +e
  RUNSHORE_AUDIT_TEE=1 bash "$SCRIPT_PATH" "$@" 2>&1 | tee "$LOG_FILE"
  SCRIPT_STATUS=${PIPESTATUS[0]}
  set -e
  if command -v pbcopy >/dev/null 2>&1; then
    pbcopy < "$LOG_FILE"
    printf '\nFull audit output copied to the Mac clipboard with pbcopy.\n'
  else
    printf '\nWARNING: pbcopy is unavailable; output remains in the terminal.\n'
  fi
  rm -f "$LOG_FILE"
  exit "$SCRIPT_STATUS"
fi

printf '%s\n' '============================================================'
printf '%s\n' 'RunShore containerd follow-up audit'
printf '%s\n' 'Run location: Mac'
printf '%s\n' '============================================================'
printf 'Repository: %s\n' "$EXPECTED_REPO"
printf 'Expected branch: %s\n' "$EXPECTED_BRANCH"
printf 'Handover commit: %s\n' "$HANDOVER_COMMIT"
printf '\nThis audit will fetch Git metadata from origin (no prune), inspect commit history/diffs by path and statistics, and inspect metadata for named untracked paths.\n'
printf 'It will NOT edit application files, switch branches, merge, rebase, stage, commit, push, reset, clean, delete files, or stop services.\n'
printf 'It will copy this audit script into tools/ if a non-conflicting destination is available.\n\n'
printf '(Type y and Enter. Do not paste other commands while this waits.) '
IFS= read -r approval
if [[ "$approval" != "y" ]]; then
  printf 'Not approved. No audit actions were run.\n'
  exit 0
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  printf 'ERROR: Run this script on the Mac, not inside WSL or Linux.\n' >&2
  exit 2
fi
if [[ ! -d "$EXPECTED_REPO/.git" ]]; then
  printf 'ERROR: Expected repository not found: %s\n' "$EXPECTED_REPO" >&2
  exit 2
fi
if ! command -v git >/dev/null 2>&1; then
  printf 'ERROR: git is not available.\n' >&2
  exit 2
fi
if ! command -v pbcopy >/dev/null 2>&1; then
  printf 'WARNING: pbcopy is unavailable; clipboard copy will not be possible.\n'
fi

cd "$EXPECTED_REPO"
printf '\n[1] Verify repository, branch, remote and handover ancestry\n'
printf '$ pwd\n'; pwd
printf '$ git status --short --branch --untracked-files=all\n'
git status --short --branch --untracked-files=all
printf '$ git branch --show-current\n'
BRANCH="$(git branch --show-current)"; printf '%s\n' "$BRANCH"
printf '$ git rev-parse HEAD\n'
HEAD_SHA="$(git rev-parse HEAD)"; printf '%s\n' "$HEAD_SHA"
printf '$ git remote get-url origin\n'
ORIGIN_URL="$(git remote get-url origin)"; printf '%s\n' "$ORIGIN_URL"
if [[ "$BRANCH" != "$EXPECTED_BRANCH" ]]; then
  printf 'WARNING: branch differs from expected %s\n' "$EXPECTED_BRANCH"
fi
if [[ "$ORIGIN_URL" != *"runshore-v2-containerd"* ]]; then
  printf 'WARNING: origin URL does not look like runshore/runshore-v2-containerd.\n'
fi
if ! git cat-file -e "$HANDOVER_COMMIT^{commit}" 2>/dev/null; then
  printf 'ERROR: handover commit is not present locally: %s\n' "$HANDOVER_COMMIT"
  exit 3
fi
if ! git merge-base --is-ancestor "$HANDOVER_COMMIT" HEAD; then
  printf 'ERROR: handover commit is not an ancestor of HEAD.\n'
  exit 3
fi
printf 'Handover ancestry: PASS\n'
HANDOVER_PARENT="$(git rev-parse "$HANDOVER_COMMIT^1")"
printf 'Handover parent: %s\n' "$HANDOVER_PARENT"
if [[ "$HANDOVER_PARENT" == "$EXPECTED_PARENT" ]]; then
  printf 'Expected handover parent: PASS\n'
else
  printf 'WARNING: handover parent differs from expected %s\n' "$EXPECTED_PARENT"
fi

printf '\n[2] Fetch latest origin metadata (no prune; no working-tree update)\n'
printf '$ git fetch --no-prune origin\n'
git fetch --no-prune origin
UPSTREAM="$(git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)"
printf 'Configured upstream: %s\n' "${UPSTREAM:-<none>}"
if [[ -n "$UPSTREAM" ]]; then
  UPSTREAM_SHA="$(git rev-parse "$UPSTREAM")"
  printf 'Local HEAD:          %s\n' "$HEAD_SHA"
  printf 'Upstream HEAD:       %s\n' "$UPSTREAM_SHA"
  printf 'Ahead:  '
  git rev-list --count "$UPSTREAM..HEAD"
  printf 'Behind: '
  git rev-list --count "HEAD..$UPSTREAM"
  if [[ "$HEAD_SHA" == "$UPSTREAM_SHA" ]]; then
    printf 'Local branch equals upstream: PASS\n'
  else
    printf 'Local branch equals upstream: NO\n'
  fi
else
  printf 'WARNING: no configured upstream.\n'
fi

printf '\n[3] Commit(s) after the handover commit\n'
printf '$ git log --graph --decorate --oneline %s..HEAD\n' "$HANDOVER_COMMIT"
git log --graph --decorate --oneline "$HANDOVER_COMMIT..HEAD"
COUNT="$(git rev-list --count "$HANDOVER_COMMIT..HEAD")"
printf 'Commits after handover: %s\n' "$COUNT"
printf '\n$ git diff --stat %s..HEAD\n' "$HANDOVER_COMMIT"
git diff --stat "$HANDOVER_COMMIT..HEAD"
printf '\n$ git diff --name-status %s..HEAD\n' "$HANDOVER_COMMIT"
git diff --name-status "$HANDOVER_COMMIT..HEAD"
printf '\n$ git diff --numstat %s..HEAD\n' "$HANDOVER_COMMIT"
git diff --numstat "$HANDOVER_COMMIT..HEAD"
printf '\n$ git diff --check %s..HEAD\n' "$HANDOVER_COMMIT"
if git diff --check "$HANDOVER_COMMIT..HEAD"; then
  printf 'Intervening commit whitespace check: PASS\n'
else
  printf 'Intervening commit whitespace check: FINDINGS (see above)\n'
fi

printf '\n[4] Handover HEAD and current HEAD metadata\n'
printf '$ git show -s --format=fuller %s\n' "$HANDOVER_COMMIT"
git show -s --format=fuller "$HANDOVER_COMMIT"
printf '\n$ git show -s --format=fuller HEAD\n'
git show -s --format=fuller HEAD

printf '\n[5] Inspect suspicious root-level untracked path metadata\n'
printf 'No contents will be opened or executed. Only existence, type, permissions, owner, size and timestamps are shown.\n'
SUSPICIOUS=( '!' ')' '-exec' '-name' '-type' 'command' 'done' )
for name in "${SUSPICIOUS[@]}"; do
  path="./$name"
  if [[ -e "$path" || -L "$path" ]]; then
    printf '\nPath: %q\n' "$name"
    printf '$ ls -ldT <path>\n'
    ls -ldT "$path"
    printf '$ file <path>\n'
    file "$path" || true
    if [[ -f "$path" ]]; then
      printf 'Byte size: '
      wc -c < "$path"
    elif [[ -d "$path" ]]; then
      printf 'Immediate directory entries:\n'
      find "$path" -maxdepth 1 -mindepth 1 -print
    fi
  else
    printf '\nPath %q: NOT PRESENT\n' "$name"
  fi
done

printf '\n[6] Inspect Windows installer-related path metadata (no file contents)\n'
for path in \
  'scripts/install/windows/install_runshore_windows.ps1' \
  'tools/windows' \
  'tools/windows/runshore_windows_install.sh' \
  'tools/check_intalled.sh' \
  'tools/runshore-containerd-followup-audit-20261209.sh'; do
  if [[ -e "$path" || -L "$path" ]]; then
    printf '\nPath: %s\n' "$path"
    ls -ldT "$path"
    file "$path" || true
  else
    printf '\nPath: %s NOT PRESENT\n' "$path"
  fi
done

printf '\n[7] Final working-tree summary (no file contents)\n'
printf '$ git status --short --branch --untracked-files=all\n'
git status --short --branch --untracked-files=all
printf '\nTracked diff summary:\n'
git diff --stat
printf '\nStaged diff summary:\n'
git diff --cached --stat

printf '\n[8] Copy this audit script into tools/ without overwriting an existing file\n'
DEST="tools/$SCRIPT_NAME"
if [[ -e "$DEST" ]]; then
  DEST="tools/${SCRIPT_NAME%.sh}-$(date +%Y%m%d-%H%M%S).sh"
fi
if [[ -d tools ]]; then
  cp -p "$SCRIPT_PATH" "$DEST"
  printf 'Copied audit script to new untracked path: %s\n' "$DEST"
else
  printf 'WARNING: tools/ directory does not exist; script copy skipped.\n'
fi

printf '\n============================================================\n'
printf 'AUDIT COMPLETE — no application files or existing untracked files were changed.\n'
printf 'Do not delete suspicious paths based on their names alone. Review this report first.\n'
printf '============================================================\n'
