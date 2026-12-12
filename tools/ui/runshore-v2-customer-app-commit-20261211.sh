#!/usr/bin/env bash
# runshore-v2-customer-app-commit-20261211.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Works on ~/runshore-customer-app only (the laptop is not touched).
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-customer-app-commit-20261211.sh ["commit message"]
#
# WHY : the customer site (PostgreSQL+Django, MySQL+WordPress, MongoDB+IDURAR) is installed and verified on the
#       laptop from this Mac's uncommitted files. This commits them, once, as your own git identity.
# WHAT: 0. Facts: branch, last commit, git identity, remote.
#       1. Plan, printed in full: the files to COMMIT (named, no git add -A); what MOVES to an archive OUTSIDE
#          the repo (SAP ASE: apps/sybase-java/ and sap_ase_media_preflight.sh, legal decision 11 Dec); what is
#          LEFT untracked as it is (duplicate folders, one-off MySQL repair tools, .bak copies, .DS_Store).
#       2. Secret scan of every file to be committed: prints file:line and the kind of finding, never the text.
#          Any finding, private key or credential file stops the script before anything changes.
#       3. Asks. Then: .gitignore gains .DS_Store and *.bak*; the SAP ASE files are moved (not deleted);
#          the named files are committed.
#       4. Asks before pushing to GitHub.
#   No reset, clean, stash or checkout. Nothing is deleted.
set -u
REPO="${HOME}/runshore-customer-app"
MSG="${1:-Customer site: MySQL+WordPress, MongoDB+IDURAR stages; PostgreSQL from PGDG; launcher check, push, --no-sync}"
TS=$(date +%Y%m%d-%H%M%S)
ARCH="${HOME}/runshore-archive/customer-app-sap-ase-${TS}"
mkdir -p "${REPO}/logs"
LOG="${REPO}/logs/customer-app-commit-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
ask() { local a; printf '\n%s\n(Type y and Enter. Do not paste other commands while this waits.) ' "$1"; read -r a; [ "$a" = y ]; }

COMMIT_PATHS="README.md MYSQL-WORDPRESS-README.md .gitignore docs/customer-deployment-review.md config/customer-site-ports.conf
apps/django/application/core/settings.py apps/idurar
scripts/customer_site.sh scripts/install/postgres_django.sh
scripts/install/idurar.sh scripts/verify/idurar.sh scripts/backup/idurar.sh scripts/restore/idurar.sh
scripts/customer_mongodb.sh scripts/install/mongodb.sh scripts/verify/mongodb.sh
scripts/customer_mysql_wordpress.sh scripts/install/mysql_wordpress.sh scripts/verify/mysql_wordpress.sh"
MOVE_PATHS="apps/sybase-java scripts/install/sap_ase_media_preflight.sh"
SKIP=(--exclude=.DS_Store --exclude='*.bak*')
# Findings reviewed on 11 Dec (not secrets), recorded as sha256 of "file:line text" (never the text itself).
# A reviewed line that changes, or any new finding, stops the scan again.
#   settings.py:23 Django's generated "django-insecure" dev key, replaced at line 198 by DJANGO_SECRET_KEY from .env
#   isValidAuthToken.js:5 default parameter = an environment variable's NAME; en_us.js:15 (x2) the label "Password";
#   serverApiConfig.js:17 an HTTP header NAME; postgres_django.sh:108 password_encryption = scram-sha-256
REVIEWED="34d2667d216c5150390e590e609966ffea48c75f604d17d018ff0609873dc6a4
9c755d40ca60d970b0d47b5b38035bfe300f89c221c7e6a39060310a10a39442
2af73d9958a22d4cd510731fa20d93a12e8cd33a8d978997bf1a9659827b712c
022b7ec9adaf30e81072f5282b362665be0a4997ad1a86a2030d873ef839517e
ff101c32f9e68a5b513cfafac0649f2553557649e6feed14f9e108b119c1bbe8
d3acbd995777ebb97432c09c0dd849cdc70983f80f59db49eea0bdc402a11ba5"
flag() {  # $1 = kind; stdin = "line:text" from grep -n; prints STOP or OK (reviewed) with the location only
  local l n t h
  while IFS= read -r l; do n=${l%%:*}; t=${l#*:}
    h=$(printf '%s\n' "$f:$t" | shasum -a 256 | cut -c1-64)
    if grep -qx "$h" <<< "${REVIEWED}"; then echo "  OK    $f:$n: $1 (reviewed 11 Dec: not a secret)"
    else echo "  STOP  $f:$n: $1"; fi
  done; }

step "0. Repository (Mac)"
cd "${REPO}" || { echo "[FAIL] ${REPO} not found"; finish 1; }
run git rev-parse --abbrev-ref HEAD
run git log -1 --oneline
echo "  commits as: $(git config user.name) <$(git config user.email)>"
echo "  remote    : $(git remote get-url origin)"
STAGED=$(git -c core.quotePath=false diff --cached --name-only)
[ -z "${STAGED}" ] || { echo "  [STOP] files are already staged (not by this script); nothing changed:"; echo "${STAGED}" | sed 's/^/    /'; finish 1; }
echo "  nothing staged beforehand: OK"

step "1. Plan"
LIST=$(mktemp); trap 'rm -f "${LIST}"' EXIT
echo "+ git diff --name-only -- <paths>; git ls-files --others --exclude-standard (no .DS_Store, no *.bak*) -- <paths>"
{ git -c core.quotePath=false diff --name-only -- ${COMMIT_PATHS}
  git -c core.quotePath=false ls-files --others --exclude-standard "${SKIP[@]}" -- ${COMMIT_PATHS}; } | sort -u > "${LIST}"
# .gitignore is listed only if this script still has to add its two lines (idempotent: a rerun commits nothing)
{ grep -qx '.DS_Store' .gitignore && grep -qx '\*.bak\*' .gitignore; } || echo ".gitignore" >> "${LIST}"
sort -u -o "${LIST}" "${LIST}"; sed -i '' '/^$/d' "${LIST}" 2>/dev/null || sed -i '/^$/d' "${LIST}"
if [ ! -s "${LIST}" ]; then
  echo "  Nothing to commit: everything in the plan is already committed ($(git log -1 --format=%h)). Nothing changed."
  echo "  GitHub: $(git rev-parse --short origin/$(git rev-parse --abbrev-ref HEAD) 2>/dev/null)"; finish 0
fi
N=$(wc -l < "${LIST}" | tr -d ' ')
echo "  COMMIT (${N} files):"
grep -v '^apps/idurar/application/' "${LIST}" | sed 's/^/    /'
echo "    apps/idurar/application/  ($(grep -c '^apps/idurar/application/' "${LIST}") files: the IDURAR app source)"
echo "  MOVE out of the repo, to ${ARCH}  (SAP ASE: not in the customer site):"
for p in ${MOVE_PATHS}; do [ -e "$p" ] && echo "    $p" || echo "    $p (not present: nothing to move)"; done
echo "  LEFT untracked, unchanged (not committed, not deleted):"
git -c core.quotePath=false ls-files --others --exclude-standard | grep -v -x -F -f "${LIST}" \
  | grep -v -E '^apps/sybase-java/|^scripts/install/sap_ase_media_preflight\.sh$' \
  | awk -F/ '{k=(NF>2? $1"/"$2"/": $0); c[k]++} END{for(x in c) printf "    %-58s %d file(s)\n", x, c[x]}' | sort

step "2. Secret scan of the ${N} files (locations only, never the values)"
echo "+ size, file name and content checks"
HITS=0
while IFS= read -r f; do
  [ -f "$f" ] || continue
  case "$f" in *.env|*.env.*|*.pem|*.key|*.p12|*.pfx|*id_rsa*|*id_ed25519*) echo "  STOP  $f: credential file type"; HITS=$((HITS+1)); continue;; esac
  sz=$(wc -c < "$f" | tr -d ' '); [ "$sz" -gt 5000000 ] && { echo "  STOP  $f: larger than 5 MB ($sz bytes)"; HITS=$((HITS+1)); }
  grep -Iq . "$f" 2>/dev/null || continue   # binary (images): no text to scan
  grep -nE -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' "$f" | flag "private key"
  grep -nE -e 'AKIA[0-9A-Z]{16}' -e 'gh[pousr]_[A-Za-z0-9]{30,}' -e 'github_pat_[A-Za-z0-9_]{30,}' -e 'xox[abpr]-[A-Za-z0-9-]{10,}' -e 'sk-[A-Za-z0-9]{32,}' "$f" | flag "cloud or API token"
  grep -nE -e '[a-z+]+://[^/[:space:]:@$"'"'"'{}<>]+:[^/[:space:]@$"'"'"'{}<>]{4,}@' "$f" | grep -v -E 'user:pass(word)?@|username:password@|<[a-z]+>' | flag "address with a user name and password in it"
  grep -niE -e '(password|passwd|secret|token|jwt)[a-z_]*[[:space:]]*[:=][[:space:]]*["'"'"'][^"'"'"'$ {}<>]{8,}["'"'"']' "$f" \
    | grep -v -i -E 'example|placeholder|changeme|your[-_ ]|xxxx|\*\*\*' | flag "a literal password, secret or token value"
done < "${LIST}" > "${LIST}.hits"
HITS=$((HITS + $(grep -c "^  STOP" "${LIST}.hits")))
cat "${LIST}.hits"; rm -f "${LIST}.hits"
if [ "${HITS}" -gt 0 ]; then echo "  [STOP] ${HITS} finding(s). Nothing was changed. Review the lines above, then rerun."; finish 1; fi
echo "  PASS  no keys, tokens, credential files or literal passwords"

step "3. Commit (after you approve)"
echo "+ git diff --stat -- <modified files>"; git --no-pager diff --stat -- ${COMMIT_PATHS} | sed 's/^/  /'
echo "  message: ${MSG}"
ask "Commit these ${N} files, add .DS_Store and *.bak* to .gitignore, and move the SAP ASE files to ${ARCH}?" \
  || { echo "  Stopped. Nothing changed."; finish 0; }
echo "+ add .DS_Store and *.bak* to .gitignore (if missing)"
grep -qx '.DS_Store' .gitignore || printf '%s\n' '# macOS folder files and local backup copies (runshore-v2-customer-app-commit-20261211)' '.DS_Store' >> .gitignore
grep -qx '\*.bak\*' .gitignore || printf '%s\n' '*.bak*' >> .gitignore
for p in ${MOVE_PATHS}; do
  [ -e "$p" ] || continue
  mkdir -p "${ARCH}/$(dirname "$p")"
  run mv "$p" "${ARCH}/$p" || { echo "[FAIL] move failed: $p. Nothing committed."; finish 1; }
done
echo "+ git add --pathspec-from-file=<the ${N} files>"
git add --pathspec-from-file="${LIST}" || { echo "[FAIL] git add failed. Nothing committed."; finish 1; }
EXTRA=$(git -c core.quotePath=false diff --cached --name-only | grep -v -x -F -f "${LIST}")
[ -z "${EXTRA}" ] || { echo "[FAIL] other files were already staged; not committing them:"; echo "${EXTRA}" | sed 's/^/    /'; git reset -q --pathspec-from-file="${LIST}" 2>/dev/null; finish 1; }
run git commit -q -m "${MSG}" \
  -m "Committed with tools/ui/runshore-v2-customer-app-commit-20261211.sh (secret scan passed); SAP ASE kept out of the customer site." \
  || { echo "[FAIL] commit failed. Files are staged; nothing else changed."; finish 1; }
run git log -1 --stat --format='%h %s' | tail -3

step "4. Push to GitHub"
if ask "Push $(git log -1 --format=%h) to GitHub (origin $(git rev-parse --abbrev-ref HEAD))?"; then
  run git push -q origin "$(git rev-parse --abbrev-ref HEAD)" && echo "  PASS pushed" || echo "  [FAIL] push failed: the commit is kept on the Mac."
else echo "  Not pushed. The commit is on the Mac."; fi

step "RESULT"
echo "  Mac: $(git log -1 --oneline)   GitHub: $(git rev-parse --short origin/$(git rev-parse --abbrev-ref HEAD) 2>/dev/null)"
echo "  SAP ASE files: ${ARCH}"
echo "  Next: the laptop clone catches up (its identical untracked copies are moved aside first)."
finish 0
