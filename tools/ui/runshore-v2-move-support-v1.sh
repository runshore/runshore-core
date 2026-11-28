#!/usr/bin/env bash
# =============================================================================
# runshore-v2-move-support-v1.sh
# RUN ON: Mac (any Terminal). Operator script (lives in tools/, not shipped).
#
# Why: tools/ is for the operator only. Ask AI (shipped to customers) searched
#   the whole tools/ folder and cited operator scripts to customers.
#
# What it does
#   1. Moves the 9 scripts that are useful to customers into a product folder,
#      support/ (Ask AI keeps them):
#        free_docker_space.sh  fix_gke_stuck_destroy.sh  check_aws_clean.sh
#        check_azure_clean.sh  check_gcp_clean.sh  check_postgres_replication.sh
#        aws/check_aws_cost_sources.sh  aws/check_aws_charge.sh  aws/check_eks.sh
#   2. The other 10 stay in tools/ and leave Ask AI's list (operator-only:
#      fix_docker_space.sh, k8s_pg_backup_check.sh, check_mysql.sh,
#      check_terraform_state.sh, aws/s3/check_s3_versions.sh, 5 SQL examples).
#   3. Ask AI searches support/ instead of tools/ (knowledge.go, tools.go,
#      knowledge_test.go), knowledge/manifest.txt, 2 evaluation cases, the
#      release test, tools/menu.py and the docs point to the new paths.
#      docs/history is left as written.
#   4. The 2 moved scripts with a hard-coded $HOME/platforrm-db-ob-release_v1
#      work out the repo from where they sit instead.
#   5. Validates: no old path left, bash -n, py_compile, the Ask AI knowledge
#      bundle builds from the new list, go vet + go test ./ai/.
#      Any failure -> everything is put back (automatic rollback).
#
# Safety: backup of every file it touches + ROLLBACK.sh in
#   logs/backups/move-support-<time>/. Idempotent (a second run re-validates).
#   No git commands that change anything, no commit. Output to the clipboard.
# After it: restart your "npm run dev" (Ask AI's backend change).
# =============================================================================
set -Eeuo pipefail

REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$REPO/logs/backups/move-support-$TS"
LOGDIR="$REPO/logs/ui-changes"
LOG="$LOGDIR/move-support-$TS.log"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-support.XXXXXX")"
APPLIED=0
mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1

# old|new
MOVES="tools/support/free_docker_space.sh|support/free_docker_space.sh
tools/support/fix_gke_stuck_destroy.sh|support/fix_gke_stuck_destroy.sh
tools/check_aws_clean.sh|support/check_aws_clean.sh
tools/check_azure_clean.sh|support/check_azure_clean.sh
tools/check_gcp_clean.sh|support/check_gcp_clean.sh
tools/check_postgres_replication.sh|support/check_postgres_replication.sh
tools/aws/check_aws_cost_sources.sh|support/aws/check_aws_cost_sources.sh
tools/aws/check_aws_charge.sh|support/aws/check_aws_charge.sh
tools/aws/check_eks.sh|support/aws/check_eks.sh"
DROP="tools/support/fix_docker_space.sh
tools/support/k8s_pg_backup_check.sh
tools/support/sql/create_table.sql
tools/support/sql/q_creating+the+movies+table+with+a+foreign+key.sql
tools/support/sql/q_creating+the+directors+table.sql
tools/support/sql/q_creating+the+movies_revenues+table.sql
tools/support/sql/q_creating+movies+database+and+actors+table.sql
tools/check_mysql.sh
tools/check_terraform_state.sh
tools/aws/s3/check_s3_versions.sh"
# Files edited even if they do not name an old path.
ALWAYS="ui/backend/ai/knowledge.go
ui/backend/ai/tools.go
ui/backend/ai/knowledge_test.go
tools/menu.py
knowledge/manifest.txt"

run()  { echo "+ $*"; "$@"; }
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a; [ "$a" = "y" ]; }

old_paths() { printf '%s\n' "$MOVES" | cut -d'|' -f1; }
new_paths() { printf '%s\n' "$MOVES" | cut -d'|' -f2; }

# Tracked or untracked text files that still name an old path (history, logs,
# runtime output and this tools/ui folder excluded).
find_refs() {
  cd "$REPO"
  local pats=() p
  while IFS= read -r p; do pats+=(-e "$p"); done < <(old_paths)
  # (git grep / grep return 1 when nothing matches: that is the good case, not an error)
  { git grep -l -F "${pats[@]}" -- . ':!docs/history' ':!logs' ':!runtime' ':!tools/ui' ':!apps/wordpress/application' ':!apps/idurar/application' 2>/dev/null || true
    git ls-files -o --exclude-standard -- . ':!logs' ':!runtime' ':!tools/ui' 2>/dev/null | while IFS= read -r f; do
      if [ -f "$f" ] && grep -Iq -F "${pats[@]}" "$f" 2>/dev/null; then echo "$f"; fi; done || true
  } | sort -u || true
}

rollback() {
  echo "+ rollback: put everything back as it was"
  cd "$REPO"
  printf '%s\n' "$MOVES" | while IFS='|' read -r o n; do
    if [ -f "$n" ] && [ ! -e "$o" ]; then mkdir -p "$(dirname "$o")"; echo "+ mv $n $o"; mv "$n" "$o"; fi
  done
  [ -f "$BACKUP/touched-files.tar" ] && { echo "+ tar -xf touched-files.tar (original contents)"; tar -xf "$BACKUP/touched-files.tar" -C "$REPO"; }
  rmdir support/aws support 2>/dev/null || true
  rm -rf "$REPO/logs/kb-check-$TS"
  echo "Rolled back. The repo is as it was before this script."
}

finish() {
  local rc=$?
  if [ "$APPLIED" = "1" ] && [ "$rc" != "0" ]; then
    echo; echo "=== FAILED (exit $rc): automatic rollback ==="
    rollback || echo "Rollback hit a problem: run bash \"$BACKUP/ROLLBACK.sh\""
  fi
  rm -rf "$WORK"
  echo; echo "Log: $LOG"
  if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi
}
trap finish EXIT

validate() {
  local fail=0 left
  echo "+ leftover check: does anything still name an old path?"
  left="$(find_refs)"
  if [ -n "$left" ]; then echo "  still named in:"; echo "$left" | sed 's/^/    /'; fail=1; else echo "  none left"; fi
  echo "+ Ask AI list: no dropped (operator) file is still listed"
  while IFS= read -r d; do grep -qxF "$d" "$REPO/knowledge/manifest.txt" && { echo "  still listed: $d"; fail=1; }; done <<<"$DROP"
  echo "+ bash -n on the moved scripts"
  while IFS= read -r n; do bash -n "$REPO/$n" || { echo "  syntax error: $n"; fail=1; }; done < <(new_paths)
  echo "+ python3 py_compile tools/menu.py scripts/release/test_knowledge_runtime.py"
  python3 -m py_compile "$REPO/tools/menu.py" "$REPO/scripts/release/test_knowledge_runtime.py" || fail=1
  [ "$fail" = 0 ] || return 1
  echo "+ build the Ask AI knowledge bundle from the new list (into logs/, removed after)"
  ( cd "$REPO" && run python3 scripts/release/build_knowledge_bundle.py --root "$REPO" --output "logs/kb-check-$TS" >/dev/null ) || return 1
  [ -f "$REPO/logs/kb-check-$TS/support/free_docker_space.sh" ] || { echo "  support/ missing from the bundle"; return 1; }
  [ ! -e "$REPO/logs/kb-check-$TS/tools" ] || { echo "  the bundle still has a tools/ folder"; return 1; }
  echo "  bundle OK: support/ present, no tools/"
  rm -rf "$REPO/logs/kb-check-$TS"
  if [ "${RS_SKIP_GO:-0}" = "1" ]; then
    echo "+ go checks skipped (RS_SKIP_GO=1, test machines only)"
  else
    ( cd "$REPO/ui/backend" && run go vet ./ai/ && run go test -count=1 ./ai/ ) || return 1
  fi
}

# ----------------------------------------------------------------------------
step "1. Preflight (read only)"
echo "Repo: $REPO"
cd "$REPO"
run git branch --show-current || true
run git log -1 --oneline || true
command -v python3 >/dev/null || { echo "STOP: python3 not found."; exit 1; }
[ "${RS_SKIP_GO:-0}" = "1" ] || command -v go >/dev/null || { echo "STOP: go not found."; exit 1; }

moved=0; todo=0
while IFS='|' read -r o n; do
  if [ -f "$n" ] && [ ! -e "$o" ]; then moved=$((moved+1))
  elif [ -f "$o" ] && [ ! -e "$n" ]; then todo=$((todo+1))
  else echo "STOP: unexpected state for $o / $n. Nothing changed. Send me this output."; exit 1; fi
done <<<"$MOVES"
if [ "$todo" = 0 ]; then
  echo "Already moved (all 9 in support/). Re-validating only."
  validate && echo && echo "RESULT: already moved, validation OK. Nothing changed." && exit 0
  echo "RESULT: already moved, but validation FAILED. Send me this output."; exit 1
fi
[ "$moved" = 0 ] || { echo "STOP: some scripts are moved and some are not. Nothing changed. Send me this output."; exit 1; }
for f in $ALWAYS; do [ -f "$f" ] || { echo "STOP: $f not found."; exit 1; }; done
grep -q 'filepath.Join(root, "tools")' ui/backend/ai/knowledge.go || { echo "STOP: knowledge.go is not the expected version. Nothing changed."; exit 1; }

{ find_refs; printf '%s\n' "$ALWAYS"; } | sort -u > "$WORK/refs.txt"
echo "Moving 9 scripts to support/. Files that name them or must change: $(wc -l < "$WORK/refs.txt")"
sed 's/^/  /' "$WORK/refs.txt"
echo
ask "Move the 9 customer-useful scripts to support/ and point Ask AI at support/?" || { echo "Cancelled. Nothing changed."; exit 0; }

# ----------------------------------------------------------------------------
step "2. Backup"
run mkdir -p "$BACKUP"
{ cat "$WORK/refs.txt"; old_paths; } | sort -u > "$BACKUP/touched.txt"
( cd "$REPO" && tar -cf "$BACKUP/touched-files.tar" -T "$BACKUP/touched.txt" )
cat > "$BACKUP/ROLLBACK.sh" <<EOF
#!/usr/bin/env bash
# RUN ON: Mac. Puts the 9 scripts back in tools/ and restores every edited file.
set -Eeuo pipefail
cd "$REPO"
while IFS='|' read -r o n; do
  if [ -f "\$n" ] && [ ! -e "\$o" ]; then mkdir -p "\$(dirname "\$o")"; mv "\$n" "\$o"; fi
done <<'LIST'
$MOVES
LIST
tar -xf "$BACKUP/touched-files.tar" -C "$REPO"
rmdir support/aws support 2>/dev/null || true
echo "Rolled back. Restart npm run dev."
EOF
chmod +x "$BACKUP/ROLLBACK.sh"
echo "Backup: $BACKUP (ROLLBACK.sh inside)"

# ----------------------------------------------------------------------------
step "3. Move"
APPLIED=1
run mkdir -p support/aws
while IFS='|' read -r o n; do run mv "$o" "$n"; done <<<"$MOVES"
sed -e 's#^tools/support/free_docker_space.sh$#support/free_docker_space.sh#' "$WORK/refs.txt" > "$WORK/edit.txt"
printf '%s\n' "$MOVES" | while IFS='|' read -r o n; do grep -qxF "$o" "$WORK/edit.txt" && sed -i.bak "s#^$o\$#$n#" "$WORK/edit.txt" && rm -f "$WORK/edit.txt.bak"; true; done
new_paths >> "$WORK/edit.txt"; sort -u -o "$WORK/edit.txt" "$WORK/edit.txt"

# ----------------------------------------------------------------------------
step "4. Update references"
printf '%s\n' "$MOVES" > "$WORK/moves.txt"
printf '%s\n' "$DROP" > "$WORK/drop.txt"
cat > "$WORK/edit.py" <<'PY'
import sys, pathlib
repo = pathlib.Path(sys.argv[1])
files = pathlib.Path(sys.argv[2]).read_text().split("\n")
moves = [l.split("|") for l in pathlib.Path(sys.argv[3]).read_text().split("\n") if l.strip()]
drop = [l for l in pathlib.Path(sys.argv[4]).read_text().split("\n") if l.strip()]
moves.sort(key=lambda m: -len(m[0]))
SPECIFIC = {
  "ui/backend/ai/knowledge.go": [
    ('filepath.Join(root, "tools")', 'filepath.Join(root, "support")', 2),
    ('filepath.Join(filepath.Dir(docRoot), "tools")', 'filepath.Join(filepath.Dir(docRoot), "support")', 1),
    ('searchTextFiles(root, "tools", query, approvedToolExtensions)', 'searchTextFiles(root, "support", query, approvedToolExtensions)', 1),
    ('allowlisted diagnostic references under tools/', 'allowlisted diagnostic references under support/', 1),
    ('(docs, patch_scripts, allowlisted tools)', '(docs, patch_scripts, allowlisted support scripts)', 1),
  ],
  "ui/backend/ai/tools.go": [('allowlisted diagnostic references under tools/', 'allowlisted diagnostic references under support/', 1)],
  "ui/backend/ai/knowledge_test.go": [('tools := filepath.Join(bundle, "tools")', 'tools := filepath.Join(bundle, "support")', 1)],
  "tools/menu.py": [
    ('repo_root / "tools" / "check_aws_clean.sh"', 'repo_root / "support" / "check_aws_clean.sh"', 1),
    ('repo_root / "tools" / "check_azure_clean.sh"', 'repo_root / "support" / "check_azure_clean.sh"', 1),
    ('repo_root / "tools" / "check_gcp_clean.sh"', 'repo_root / "support" / "check_gcp_clean.sh"', 1),
  ],
  "support/free_docker_space.sh": [('REPO="${REPO:-$HOME/platforrm-db-ob-release_v1}"', 'REPO="${REPO:-$(cd "$(dirname "$0")/.." && pwd)}"', 1)],
  "support/fix_gke_stuck_destroy.sh": [('REPO="${DBPLAT_REPO:-${HOME}/platforrm-db-ob-release_v1}"', 'REPO="${DBPLAT_REPO:-$(cd "$(dirname "$0")/.." && pwd)}"', 1)],
}
bad = 0
for rel in [f for f in files if f.strip()]:
    p = repo / rel
    s = p.read_text(encoding="utf-8", errors="surrogateescape")
    for old, new, want in SPECIFIC.get(rel, []):
        n = s.count(old)
        if n != want:
            print(f"  PROBLEM {rel}: expected {want} of {old!r}, found {n}"); bad += 1; continue
        s = s.replace(old, new); print(f"  fixed   {rel}: {old}  ->  {new}")
    if rel == "knowledge/manifest.txt":
        lines = s.split("\n")
        kept = [l for l in lines if l.strip() not in drop and not l.startswith("# SQL examples")]
        print(f"  removed {len(lines) - len(kept)} operator-only lines from Ask AI's list")
        s = "\n".join(kept).replace("support scripts (tools/support/)", "support scripts (support/)")
    count = 0
    for old, new in moves:
        count += s.count(old); s = s.replace(old, new)
    p.write_text(s, encoding="utf-8", errors="surrogateescape")
    print(f"  updated {rel} ({count} path reference{'s' if count != 1 else ''})")
for k in SPECIFIC:
    if k not in files:
        print(f"  PROBLEM {k}: expected in the edit list"); bad += 1
sys.exit(1 if bad else 0)
PY
run python3 "$WORK/edit.py" "$REPO" "$WORK/edit.txt" "$WORK/moves.txt" "$WORK/drop.txt"

# ----------------------------------------------------------------------------
step "5. Validate"
validate
APPLIED=0
echo "Validation OK."

step "6. Done"
echo "Moved to support/: 9 scripts. Stayed in tools/ (operator only, out of Ask AI): 10."
echo
echo "NEXT (you): restart your 'npm run dev' so Ask AI searches support/."
echo
echo "Rollback: bash \"$BACKUP/ROLLBACK.sh\""
echo
echo "RESULT: support/ created, Ask AI points at support/, validation OK. Nothing committed."
