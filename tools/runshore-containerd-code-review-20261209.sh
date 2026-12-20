#!/usr/bin/env bash
set -Eeuo pipefail

REPO="/Users/linusbaptiste/runshore-v2-containerd"
EXPECTED_BRANCH="work/containerd-runtime"
HANDOVER="d94fe4880c0f41640e015dab05bd5af12752edce"
SCRIPT_NAME="runshore-containerd-code-review-20261209.sh"
SCRIPT_DEST="$REPO/tools/$SCRIPT_NAME"

printf '%s\n' '============================================================'
printf '%s\n' 'RunShore containerd code review'
printf '%s\n' 'Run location: Mac'
printf '%s\n' '============================================================'
printf 'Repository: %s\n' "$REPO"
printf 'Review range: %s..HEAD\n' "$HANDOVER"
printf '%s\n' 'This is a read-only code review. It fetches Git metadata only.'
printf '%s\n' 'It will not edit application files, switch branches, merge, rebase, stage, commit, push, reset, clean, delete files, or stop services.'
printf '%s\n' 'It will copy this review script into tools/ only if that destination does not exist.'
printf '\n%s\n' 'Preflight checks...'
[[ -d "$REPO/.git" ]] || { printf 'ERROR: repository not found: %s\n' "$REPO"; exit 2; }
[[ -d "$REPO/tools" ]] || { printf 'ERROR: tools/ directory not found\n'; exit 2; }
cd "$REPO"
[[ "$(git branch --show-current)" == "$EXPECTED_BRANCH" ]] || { printf 'ERROR: expected branch %s, found %s\n' "$EXPECTED_BRANCH" "$(git branch --show-current)"; exit 2; }
git merge-base --is-ancestor "$HANDOVER" HEAD || { printf 'ERROR: handover commit is not an ancestor of HEAD\n'; exit 2; }
if [[ -e "$SCRIPT_DEST" ]]; then
  printf 'ERROR: destination already exists; will not overwrite: %s\n' "$SCRIPT_DEST"
  exit 2
fi
printf '\n(Type y and Enter. Do not paste other commands while this waits.) '
read -r answer
[[ "$answer" == "y" ]] || { printf '%s\n' 'Cancelled; no changes made.'; exit 0; }

cp "$0" "$SCRIPT_DEST"
chmod 700 "$SCRIPT_DEST"
printf 'Review script copied to new untracked path: %s\n' "$SCRIPT_DEST"
REPORT="$(mktemp -t runshore-containerd-code-review.XXXXXX)"
exec > >(tee "$REPORT") 2>&1

run() {
  printf '\n$'
  printf ' %q' "$@"
  printf '\n'
  "$@"
}

redact_stream() {
  perl -pe '
    s{^(\s*(?:export\s+)?\$?[A-Za-z0-9_]*(?:password|passwd|token|secret|api[_-]?key|license[_-]?key|private[_-]?key|access[_-]?key)\s*=\s*)(?:"[^"]*"|\x27[^\x27]*\x27|[^\s#]+)}{$1 . "[REDACTED]"}ie;
    s{((?:password|passwd|token|secret|api[_-]?key|license[_-]?key|private[_-]?key|access[_-]?key)\s*[:=]\s*)(?:"[^"]*"|\x27[^\x27]*\x27|[^,\s;]+)}{$1 . "[REDACTED]"}ige;
    s{(mongodb(?:\+srv)?://)[^/@:\s]+:[^/@\s]+@}{$1 . "[REDACTED]@"}ige;
  '
}

printf '\n%s\n' '============================================================'
printf '%s\n' '[1] Confirm current Git state and upstream'
run pwd
run git status --short --branch --untracked-files=all
run git branch --show-current
run git rev-parse HEAD
run git remote get-url origin
run git fetch --no-prune origin
run git rev-parse '@{upstream}'
run git rev-list --left-right --count HEAD...@{upstream}

printf '\n%s\n' '============================================================'
printf '%s\n' '[2] Review all commits after the 9 Dec handover'
run git log --reverse --format='%h %ad %s' --date=iso-strict "$HANDOVER..HEAD"
run git diff --stat "$HANDOVER..HEAD"
run git diff --check "$HANDOVER..HEAD"

printf '\n%s\n' '============================================================'
printf '%s\n' '[3] Review SAP media, installer, prerequisite and uninstall implementation diffs'
printf '%s\n' '$ git diff --no-ext-diff --no-color HANDOVER..HEAD [selected installer files] | secret-value redaction'
git diff --no-ext-diff --no-color "$HANDOVER..HEAD" -- \
  .gitignore \
  db-platform/sybase/image/build.sh \
  scripts/install/install_prereqs_linux.sh \
  scripts/install/macos_lima.sh \
  scripts/install/sap_media.sh \
  scripts/install/sap_media_offer.sh \
  scripts/install/sap_status.sh \
  scripts/install/sybase_prereqs.sh \
  scripts/install/uninstall_prereqs_linux.sh \
  scripts/install/versions.env \
  setup/setup.sh \
  setup/messages/sap_ase.txt | redact_stream

printf '\n%s\n' '============================================================'
printf '%s\n' '[4] Review tests added after the handover'
printf '%s\n' '$ git diff --no-ext-diff --no-color HANDOVER..HEAD [tests and admin routes] | secret-value redaction'
git diff --no-ext-diff --no-color "$HANDOVER..HEAD" -- \
  tools/check_pre-reqs-instaler.sh \
  tools/tests/prereqs_manifest_test.sh \
  tools/tests/sap_media_build_test.sh \
  tools/tests/sap_media_offer_test.sh \
  tools/tests/sap_media_test.sh \
  tools/tests/sybase_prereqs_test.sh \
  ui/backend/routes/admin_sap_media_test.go \
  ui/backend/routes/admin_setup_checklist.go \
  ui/backend/routes/admin_credentials.go \
  ui/backend/routes/admin_credential_extras.go | redact_stream

printf '\n%s\n' '============================================================'
printf '%s\n' '[5] Inspect the two untracked Windows installer candidates (contents only; never execute)'
for f in scripts/install/windows/install_runshore_windows.ps1 tools/windows/runshore_windows_install.sh; do
  if [[ -f "$f" ]]; then
    printf '\n--- %s ---\n' "$f"
    run wc -l -c "$f"
    printf '%s\n' '[Content review; inspect for secrets before sharing this report.]'
    sed -n '1,360p' "$f" | redact_stream
  else
    printf 'NOT PRESENT: %s\n' "$f"
  fi
done

printf '\n%s\n' '============================================================'
printf '%s\n' '[6] Inspect the existing misspelled helper (contents only; never execute)'
if [[ -f tools/check_intalled.sh ]]; then
  run wc -l -c tools/check_intalled.sh
  sed -n '1,220p' tools/check_intalled.sh | redact_stream
else
  printf '%s\n' 'tools/check_intalled.sh not present'
fi

printf '\n%s\n' '============================================================'
printf '%s\n' '[7] Recheck suspicious root-level placeholder metadata only; do not open or execute'
for f in '!' ')' '-exec' '-name' '-type' command done; do
  if [[ -e "./$f" ]]; then
    printf '\nPath: %q\n' "$f"
    ls -ldT "./$f" 2>/dev/null || ls -ldT "./$f"
    file "./$f" 2>/dev/null || file "./$f"
    stat -f 'Size: %z bytes | Created: %SB | Modified: %Sm' -t '%Y-%m-%d %H:%M:%S' "./$f"
  else
    printf 'NOT PRESENT: %q\n' "$f"
  fi
done

printf '\n%s\n' '============================================================'
printf '%s\n' '[8] Final state (filenames only)'
run git status --short --branch --untracked-files=all
printf '\n%s\n' '============================================================'
printf '%s\n' 'REVIEW COMPLETE — no application files were changed and no existing paths were removed.'
printf '%s\n' 'Review the output before proposing any move, correction, deletion, staging or commit.'
printf 'Report file: %s\n' "$REPORT"
if command -v pbcopy >/dev/null 2>&1; then
  pbcopy < "$REPORT"
  printf '%s\n' 'Report copied to clipboard with pbcopy.'
else
  printf '%s\n' 'pbcopy not available; use the report file path above.'
fi
