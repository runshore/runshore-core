#!/usr/bin/env bash
# RunShore two-edition repository sync audit (read-only Git inspection + fetch metadata).
# Run on the Mac. No checkout, merge, rebase, commit, push, reset, clean or service action.
set -Eeuo pipefail

CONTAINERD_REPO="/Users/linusbaptiste/runshore-v2-containerd"
DOCKER_REPO="/Users/linusbaptiste/runshore-v2"
SCRIPT_NAME="runshore-repo-sync-audit-20261209.sh"
EXPECTED_CONTAINERD_BRANCH="work/containerd-runtime"
EXPECTED_CONTAINERD_COMMIT="d94fe4880c0f41640e015dab05bd5af12752edce"
EXPECTED_CONTAINERD_PARENT="5166198a0a2a33dc48fd579b4a96f070a46d360c"
REPORT="$(mktemp "${TMPDIR:-/tmp}/runshore-repo-sync-audit.XXXXXX")"

exec > >(tee "$REPORT") 2>&1

cleanup() {
  rm -f "$REPORT"
}
trap cleanup EXIT
trap 'rc=$?; printf "\nERROR: audit stopped at line %s (exit %s). No Git working-tree changes were made by this audit.\n" "$LINENO" "$rc"; exit "$rc"' ERR

normalise_github_url() {
  printf '%s' "$1" | sed -E 's#^git@github\.com:##; s#^ssh://git@github\.com/##; s#^https://github\.com/##; s#\.git$##'
}

require_repo() {
  local repo="$1"
  local expected_root="$2"
  if [[ ! -d "$repo/.git" && ! -f "$repo/.git" ]]; then
    printf 'ERROR: Git repository not found: %s\n' "$repo"
    return 1
  fi
  local actual_root
  actual_root="$(git -C "$repo" rev-parse --show-toplevel)"
  if [[ "$actual_root" != "$expected_root" ]]; then
    printf 'ERROR: Expected repo root %s but Git reports %s\n' "$expected_root" "$actual_root"
    return 1
  fi
  if [[ ! -d "$repo/tools" ]]; then
    printf 'ERROR: Expected tools directory does not exist: %s/tools\n' "$repo"
    return 1
  fi
}

printf '%s\n' '============================================================'
printf '%s\n' 'RunShore repository sync audit'
printf '%s\n' 'Run location: Mac'
printf '%s\n' '============================================================'
printf '\nThis audit will inspect two independent repositories:\n'
printf '  Containerd: %s\n' "$CONTAINERD_REPO"
printf '  Docker:     %s\n' "$DOCKER_REPO"
printf '\nIt will fetch Git metadata from each origin (updates remote-tracking refs only), then compare each local branch with its configured upstream.\n'
printf 'It will NOT switch branches, merge, rebase, commit, push, reset, clean, edit application files, or stop services.\n'
printf 'It will copy this audit script into each existing tools/ directory.\n'
printf '\nPreflight checks...\n'
command -v git >/dev/null 2>&1 || { printf 'ERROR: git is not installed or not on PATH.\n'; exit 1; }
command -v pbcopy >/dev/null 2>&1 || { printf 'ERROR: pbcopy is unavailable. Run this on macOS.\n'; exit 1; }
require_repo "$CONTAINERD_REPO" "$CONTAINERD_REPO"
require_repo "$DOCKER_REPO" "$DOCKER_REPO"
for repo in "$CONTAINERD_REPO" "$DOCKER_REPO"; do
  if [[ -e "$repo/tools/$SCRIPT_NAME" ]]; then
    printf 'ERROR: Refusing to overwrite existing file: %s/tools/%s\n' "$repo" "$SCRIPT_NAME"
    printf 'Rename or review that file before rerunning.\n'
    exit 1
  fi
done
printf 'Both repository paths and tools/ directories are present.\n'
printf '\n(Type y and Enter. Do not paste other commands while this waits.) '
read -r answer </dev/tty
if [[ "$answer" != "y" ]]; then
  printf '\nCancelled. No repository files or Git refs were changed.\n'
  exit 0
fi

# The prescribed working method keeps a copy of the audit script in each repository.
cp -p "${BASH_SOURCE[0]}" "$CONTAINERD_REPO/tools/$SCRIPT_NAME"
cp -p "${BASH_SOURCE[0]}" "$DOCKER_REPO/tools/$SCRIPT_NAME"
printf '\nAudit script copied into both tools/ directories. These are new untracked files until reviewed/staged.\n'

inspect_repo() {
  local label="$1"
  local repo="$2"
  local expected_remote="$3"
  local expected_branch="${4:-}"
  local expected_commit="${5:-}"
  local expected_parent="${6:-}"
  local branch head origin_url normal_origin upstream upstream_remote upstream_merge counts ahead behind dirty

  printf '\n============================================================\n'
  printf '%s\n' "$label"
  printf 'Repository: %s\n' "$repo"
  printf '%s\n' '============================================================'
  printf '\n[1] Git identity\n'
  branch="$(git -C "$repo" branch --show-current)"
  head="$(git -C "$repo" rev-parse HEAD)"
  origin_url="$(git -C "$repo" remote get-url origin 2>/dev/null || true)"
  normal_origin="$(normalise_github_url "$origin_url")"
  printf 'Branch:       %s\n' "${branch:-DETACHED HEAD}"
  printf 'HEAD:         %s\n' "$head"
  printf 'Origin URL:   %s\n' "${origin_url:-MISSING}"
  printf 'Origin repo:  %s\n' "${normal_origin:-MISSING}"
  if [[ "$normal_origin" == "$expected_remote" ]]; then
    printf 'Remote check:  PASS (expected %s)\n' "$expected_remote"
  else
    printf 'Remote check:  REVIEW (expected %s)\n' "$expected_remote"
  fi
  if [[ -n "$expected_branch" ]]; then
    if [[ "$branch" == "$expected_branch" ]]; then
      printf 'Branch check:  PASS (expected %s)\n' "$expected_branch"
    else
      printf 'Branch check:  REVIEW (expected %s)\n' "$expected_branch"
    fi
  fi
  if [[ -n "$expected_commit" ]]; then
    if git -C "$repo" cat-file -e "$expected_commit^{commit}" 2>/dev/null; then
      if git -C "$repo" merge-base --is-ancestor "$expected_commit" HEAD; then
        printf 'Handover baseline: PASS (HEAD contains %s)\n' "$expected_commit"
      else
        printf 'Handover baseline: REVIEW (HEAD does not contain %s)\n' "$expected_commit"
      fi
      if [[ -n "$expected_parent" ]]; then
        actual_parent="$(git -C "$repo" rev-parse "$expected_commit^" 2>/dev/null || true)"
        if [[ "$actual_parent" == "$expected_parent" ]]; then
          printf 'Handover parent:   PASS (%s)\n' "$expected_parent"
        else
          printf 'Handover parent:   REVIEW (observed %s; expected %s)\n' "${actual_parent:-UNKNOWN}" "$expected_parent"
        fi
      fi
    else
      printf 'Handover baseline: REVIEW (commit object %s not present locally)\n' "$expected_commit"
    fi
  fi

  printf '\n[2] Fetch latest origin metadata (no prune; no worktree update)\n'
  if [[ -z "$origin_url" ]]; then
    printf 'SKIPPED: origin remote is missing.\n'
  else
    git -C "$repo" fetch --no-tags origin
  fi

  printf '\n[3] Upstream comparison\n'
  upstream="$(git -C "$repo" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)"
  if [[ -z "$upstream" ]]; then
    printf 'Upstream: MISSING (local branch has no configured upstream).\n'
  else
    printf 'Upstream: %s\n' "$upstream"
    upstream_remote="$(git -C "$repo" config --get "branch.$branch.remote" 2>/dev/null || true)"
    upstream_merge="$(git -C "$repo" config --get "branch.$branch.merge" 2>/dev/null || true)"
    printf 'Tracking remote: %s\n' "${upstream_remote:-UNKNOWN}"
    printf 'Tracking ref:    %s\n' "${upstream_merge:-UNKNOWN}"
    counts="$(git -C "$repo" rev-list --left-right --count "HEAD...$upstream")"
    ahead="$(printf '%s' "$counts" | awk '{print $1}')"
    behind="$(printf '%s' "$counts" | awk '{print $2}')"
    printf 'Local-only commits (ahead):  %s\n' "$ahead"
    printf 'Remote-only commits (behind): %s\n' "$behind"
    if [[ "$ahead" == "0" && "$behind" == "0" ]]; then
      printf 'Commit sync: PASS (local HEAD equals upstream).\n'
    elif [[ "$ahead" != "0" && "$behind" == "0" ]]; then
      printf 'Commit sync: LOCAL AHEAD (unpublished local commits; do not push without review/approval).\n'
    elif [[ "$ahead" == "0" && "$behind" != "0" ]]; then
      printf 'Commit sync: LOCAL BEHIND (remote commits are not in local HEAD).\n'
    else
      printf 'Commit sync: DIVERGED (local and remote each have unique commits). Do not pull/merge automatically.\n'
    fi
  fi

  printf '\n[4] Working-tree state (filenames/statistics only; no file contents)\n'
  git -C "$repo" status --short --branch
  printf '\nTracked unstaged diff summary:\n'
  git -C "$repo" diff --stat
  printf '\nStaged diff summary:\n'
  git -C "$repo" diff --cached --stat
  printf '\nUntracked paths (excluding ignored files):\n'
  git -C "$repo" ls-files --others --exclude-standard
  dirty="$(git -C "$repo" status --porcelain=v1 --untracked-files=normal)"
  if [[ -z "$dirty" ]]; then
    printf 'Working tree: CLEAN\n'
  else
    printf 'Working tree: HAS LOCAL CHANGES (preserve; do not overwrite or discard).\n'
  fi
}

inspect_repo "CONTAINERD EDITION" "$CONTAINERD_REPO" "runshore/runshore-v2-containerd" "$EXPECTED_CONTAINERD_BRANCH" "$EXPECTED_CONTAINERD_COMMIT" "$EXPECTED_CONTAINERD_PARENT"
inspect_repo "DOCKER EDITION" "$DOCKER_REPO" "runshore/runshore-v2"

printf '\n============================================================\n'
printf '%s\n' 'AUDIT SUMMARY / INTERPRETATION'
printf '%s\n' '============================================================'
printf '%s\n' 'The two repositories are different products and are NOT expected to share commit hashes.'
printf '%s\n' 'Containerd is checked against runshore/runshore-v2-containerd and work/containerd-runtime.'
printf '%s\n' 'Docker is checked against runshore/runshore-v2 and its own configured upstream.'
printf '%s\n' 'A clean sync requires correct origin, intended branch, an upstream, ahead=0, behind=0, and no unexplained local changes.'
printf '%s\n' 'The known Docker-edition local patches should appear as local modifications unless separately reviewed and committed.'
printf '%s\n' 'No merge, pull, rebase, commit, push, reset, clean or checkout was performed.'
printf '\nReport: %s\n' "$REPORT"
pbcopy < "$REPORT"
printf '%s\n' 'Audit output copied to the Mac clipboard with pbcopy.'
