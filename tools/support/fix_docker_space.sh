#!/usr/bin/env bash
# fix_docker_space.sh -- stop Docker Desktop's disk filling up, and give the
# repo one tool to clear it.
# Found: 94 unused volumes (34 GB) came from the platform itself -- every
# REGISTER/DEPLOY/DESTROY on Docker scope removes its old containers with
# `docker rm -f`, which leaves each container's anonymous volumes behind.
# The Linux test machine's --remove also kept its 124 GB volume without saying.
#   1. every `docker rm -f` in the platform's scripts becomes `docker rm -f -v`
#      (removes that container's anonymous volumes; named volumes such as
#      database data are never removed by -v)
#   2. linux_stage_docker.sh: --remove says how big the kept volume is;
#      new --remove-all also deletes it
#   3. new tools/free_disk_space.sh: report, then each cleanup asked separately
# Then commits and runs the tool in report-only mode. Idempotent.
set -Eeuo pipefail
REPO="${REPO:-$HOME/platforrm-db-ob-release_v1}"
LOG="$(mktemp "${TMPDIR:-/tmp}/fix_docker_space.XXXXXX")"
exec > >(tee "$LOG") 2>&1
finish() { rc=$?; sleep 0.3; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to clipboard)"; exit $rc; }
trap finish EXIT
cd "$REPO"

TOOL=tools/free_disk_space.sh
LINUX=scripts/release/linux_stage_docker.sh
DOC=docs/troubleshooting.md
MARK=dbplat-free-disk

echo "== Docker disk space: stop the leak, add a cleanup tool =="

echo "[1/4] Find platform scripts that remove containers without their volumes"
NEED=()   # (macOS bash 3.2: no mapfile, guard empty arrays)
while IFS= read -r f; do
  [ -n "$f" ] || continue
  grep -E 'docker (container )?rm (-f )?"' "$f" | grep -qv -- ' -v ' && NEED+=("$f")
done <<EOF_FILES
$(git ls-files '*.sh' | grep -vE '(^|/)(archive|legacy)/|^shared/state/' | while IFS= read -r f; do grep -lE 'docker (container )?rm (-f )?"' "$f" 2>/dev/null; done)
EOF_FILES
echo "  ${#NEED[@]} script(s) to update"
CHANGE=(${NEED[@]+"${NEED[@]}"} "$LINUX")
for f in "${CHANGE[@]}"; do
  if ! git diff --quiet -- "$f" || ! git diff --cached --quiet -- "$f"; then
    echo "[FAIL] $f has uncommitted changes -- commit or discard them first. Nothing changed."; exit 1
  fi
done
BK="$(mktemp -d)"; for f in "${CHANGE[@]}"; do mkdir -p "$BK/$(dirname "$f")"; cp "$f" "$BK/$f"; done
trap 'echo "[ROLLBACK] restoring originals"; for f in "${CHANGE[@]}"; do cp "$BK/$f" "$f"; done' ERR

if [ "${#NEED[@]}" -gt 0 ]; then
  python3 - ${NEED[@]+"${NEED[@]}"} <<'PY'
import re, sys
n = 0
for p in sys.argv[1:]:
    s = open(p).read()
    t = re.sub(r'docker (container )?rm -f "', lambda m: 'docker %srm -f -v "' % (m.group(1) or ""), s)
    t = re.sub(r'docker (container )?rm "', lambda m: 'docker %srm -v "' % (m.group(1) or ""), t)
    if t != s:
        n += 1; open(p, "w").write(t)
print("  updated %d script(s): docker rm -f -> docker rm -f -v" % n)
PY
  for f in ${NEED[@]+"${NEED[@]}"}; do bash -n "$f"; done
fi

echo "[2/4] Linux test machine: say what --remove keeps; add --remove-all"
if grep -q "$MARK" "$LINUX"; then
  echo "  already done"
else
  python3 - "$LINUX" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
old = '[[ "${1:-}" == --remove ]] && { docker rm -f -v "${NAME}" >/dev/null 2>&1; echo "Linux machine removed"; exit 0; }'
if s.count(old) != 1:
    old = old.replace('rm -f -v', 'rm -f')
if s.count(old) != 1: sys.exit("ANCHOR linux --remove not found once -- nothing changed")
new = '''# dbplat-free-disk: --remove keeps the machine's Docker data volume (often 100+ GB) so
# the next stage is fast; --remove-all deletes it too.
if [[ "${1:-}" == --remove || "${1:-}" == --remove-all ]]; then
    docker rm -f -v "${NAME}" >/dev/null 2>&1; echo "Linux machine removed"
    if [[ "${1}" == --remove-all ]]; then
        docker volume rm "${VOL}" >/dev/null 2>&1 && echo "Its Docker data volume ${VOL} was deleted too"
    else
        _sz="$(docker system df -v --format '{{json .}}' 2>/dev/null | python3 -c 'import json,sys
try: print(next(v["Size"] for v in json.load(sys.stdin)["Volumes"] if v["Name"]==sys.argv[1]))
except Exception: print("")' "${VOL}" 2>/dev/null)"
        echo "Its Docker data volume ${VOL} was kept${_sz:+ (${_sz})} -- use --remove-all to delete it too"
    fi
    exit 0
fi'''
s = s.replace(old, new)
s = s.replace("#   --remove  deletes the Linux machine (its Docker data volume is kept)",
              "#   --remove      deletes the Linux machine (its Docker data volume is kept; size shown)\n#   --remove-all  deletes the machine and its Docker data volume")
open(p, "w").write(s)
PY
  bash -n "$LINUX"
  echo "  done"
fi

echo "[3/4] Cleanup tool + troubleshooting entry + commit"
cat > "$TOOL" <<'TOOL_EOF'
#!/usr/bin/env bash
###############################################################################
# tools/free_disk_space.sh  (dbplat-free-disk)
#
# Frees disk space on this Mac's Docker Desktop, which local minikube shares:
# when it fills, every local database freezes (seen live: MySQL/PXC froze all
# writes, then crashed). Shows first, removes only after asking.
#
#   bash tools/free_disk_space.sh            report, then offer each cleanup
#   bash tools/free_disk_space.sh --report   report only, change nothing
#
# Cleanups, each asked separately:
#   1. build caches and untagged images (Mac + inside minikube)
#   2. volumes no container uses (left by containers removed without -v)
#   3. stopped containers holding big volumes (e.g. the Linux test machine)
#   4. images no container uses -- except images built here that are slow to
#      rebuild (sybase-*, *:local, dbplat-*, nri-db-*, *-workload*)
#   5. volume folders inside minikube that belong to no volume any more
# Never touches running containers, minikube itself, or volumes in use; a
# stopped container (e.g. a Docker-scope database after SHUTDOWN) is only
# removed when you say yes to it by name.
###############################################################################
set -uo pipefail
REPORT_ONLY=0; [[ "${1:-}" == --report ]] && REPORT_ONLY=1
PROTECT='^(sybase-|dbplat-|nri-db-)|:local$|-workload'

mk_up() { minikube status --format '{{.Host}}' 2>/dev/null | grep -q Running; }
mk() { minikube ssh -- "$@" 2>/dev/null | tr -d '\r'; }
free_now() {
  if mk_up; then mk df -h / | awk 'NR==2{print $4" free of "$2" ("$5" used)"}'
  else echo "(minikube not running -- start it to see the shared disk's free space)"; fi
}
ask() {  # question -> 0 if y
  [[ ${REPORT_ONLY} -eq 1 ]] && return 1
  echo "$1 (Type y and Enter. Do not paste other commands while this waits.)"
  local a; read -r a </dev/tty; [[ "$a" == y ]]
}
to_mb() { awk -v s="$1" 'BEGIN{n=s+0; u=s; gsub(/[0-9.]/,"",u); m=(u=="GB")?1024:(u=="MB")?1:(u=="kB")?1/1024:(u=="TB")?1048576:0; printf "%d", n*m}'; }

command -v docker >/dev/null && docker info >/dev/null 2>&1 || { echo "[FAIL] Docker Desktop is not running"; exit 1; }

echo "== Free disk space (Docker Desktop + minikube) =="
echo "Disk now: $(free_now)"
echo
echo "-- Docker Desktop (this Mac) --"
docker system df | sed 's/^/  /'
if mk_up; then
  echo "-- Docker inside minikube --"
  mk docker system df | sed 's/^/  /'
fi

VOLS="$(mktemp)"
docker system df -v --format '{{json .}}' 2>/dev/null | python3 -c '
import json, sys
try: d = json.loads(sys.stdin.read() or "{}")
except Exception: sys.exit(0)
for v in d.get("Volumes") or []:
    print("%s|%s|%s" % (v.get("Name"), v.get("Links"), v.get("Size")))' > "$VOLS"
echo "-- Biggest volumes --"
while IFS='|' read -r n l s; do echo "$(to_mb "$s")|$n|$l|$s"; done < "$VOLS" | sort -t'|' -k1,1nr | head -8 |
while IFS='|' read -r mb n l s; do
  printf '  %-9s %-44s %s\n' "$s" "${n:0:44}" "$(docker ps -a --filter volume="$n" --format '{{.Names}} ({{.State}})' | head -1)"
done

echo
echo "[1/5] Build caches and untagged images"
if ask "Remove them (Mac and inside minikube)?"; then
  echo "  Mac      : $(docker builder prune -af 2>&1 | tail -1)"
  echo "  Mac      : $(docker image prune -f 2>&1 | tail -1)"
  if mk_up; then
    echo "  minikube : $(mk docker image prune -f | tail -1)"
    echo "  minikube : $(mk docker builder prune -af | tail -1)"
  fi
fi

echo
UN_N=0; UN_MB=0
while IFS='|' read -r n l s; do [[ "$l" == 0 ]] && { UN_N=$((UN_N+1)); UN_MB=$((UN_MB + $(to_mb "$s"))); }; done < "$VOLS"
echo "[2/5] Volumes no container uses: ${UN_N} (about $((UN_MB/1024)) GB)"
if [[ ${UN_N} -gt 0 ]] && ask "Remove them?"; then
  docker volume prune -af 2>/dev/null | tail -1 | sed 's/^/  /'
fi

echo
echo "[3/5] Stopped containers holding volumes over 1 GB"
CANDS=""
while IFS='|' read -r n l s; do
  [[ "$(to_mb "$s")" -ge 1024 ]] || continue
  for c in $(docker ps -a --filter volume="$n" --filter status=exited --filter status=created --format '{{.Names}}'); do
    [[ "$c" == minikube* ]] && continue
    [[ " $CANDS " == *" $c "* ]] || CANDS="$CANDS $c"
  done
done < "$VOLS"
[[ -z "${CANDS// /}" ]] && echo "  none"
for c in $CANDS; do
  vols="$(docker inspect -f '{{range .Mounts}}{{if eq .Type "volume"}}{{.Name}} {{end}}{{end}}' "$c")"
  mb=0; for v in $vols; do s="$(grep "^$v|" "$VOLS" | cut -d'|' -f3)"; mb=$((mb + $(to_mb "${s:-0MB}"))); done
  echo "  $c -- image $(docker inspect -f '{{.Config.Image}}' "$c"), volumes about $((mb/1024)) GB"
  if ask "  Remove this stopped container and its volumes?"; then
    docker rm -v "$c" >/dev/null && for v in $vols; do docker volume rm "$v" >/dev/null 2>&1; done && echo "  removed $c"
  fi
done

echo
echo "[4/5] Images no container uses (images built here are kept)"
USED="$(docker ps -a --format '{{.Image}}' | sort -u)"
IMGS="$(docker images --format '{{.Repository}}:{{.Tag}}|{{.Size}}' | grep -v '<none>' | while IFS='|' read -r i s; do
  printf '%s\n' "$USED" | grep -qx "$i" && continue
  printf '%s\n' "$i" | grep -qE "$PROTECT" && continue
  echo "$i|$s"; done)"
if [[ -z "$IMGS" ]]; then
  echo "  none"
else
  printf '%s\n' "$IMGS" | head -15 | awk -F'|' '{printf "  %-9s %s\n",$2,$1}'
  [[ $(printf '%s\n' "$IMGS" | wc -l) -gt 15 ]] && echo "  ... and $(( $(printf '%s\n' "$IMGS" | wc -l) - 15 )) more"
  if ask "Remove these images? (they are downloaded again when needed)"; then
    printf '%s\n' "$IMGS" | cut -d'|' -f1 | xargs docker rmi >/dev/null 2>&1; echo "  removed"
  fi
fi

echo
echo "[5/5] Volume folders inside minikube that belong to no volume"
if mk_up; then
  LIVE="$(kubectl get pvc -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}' 2>/dev/null)"
  ORPH=""
  for d in $(mk sudo sh -c 'cd /tmp/hostpath-provisioner 2>/dev/null && ls -d */* 2>/dev/null'); do
    printf '%s\n' "$LIVE" | grep -qx "$d" || ORPH="$ORPH $d"
  done
  if [[ -z "${ORPH// /}" ]]; then echo "  none"
  else
    for d in $ORPH; do echo "  $(mk sudo du -sh "/tmp/hostpath-provisioner/$d")"; done
    ask "Delete them?" && for d in $ORPH; do mk sudo rm -rf "/tmp/hostpath-provisioner/$d"; echo "  removed $d"; done
  fi
else
  echo "  minikube is not running -- skipped"
fi
rm -f "$VOLS"
echo
echo "Disk now: $(free_now)"
[[ ${REPORT_ONLY} -eq 1 ]] && echo "(report only -- nothing changed; run without --report to clean up)"
TOOL_EOF
chmod +x "$TOOL"; bash -n "$TOOL"
if ! grep -q "$MARK" "$DOC"; then
cat >> "$DOC" <<'DOC_EOF'

### Docker Desktop disk full (local minikube databases freeze)
<!-- dbplat-free-disk -->
Local minikube uses Docker Desktop's disk, so anything that fills Docker fills the cluster (seen live:
MySQL/PXC froze, then crashed). Usual causes: volumes left behind by removed containers, the Linux test
machine's Docker volume (often 100+ GB, kept by `linux_stage_docker.sh --remove`; use `--remove-all`),
and unused images. Run `bash tools/free_disk_space.sh --report` to see where the space is, then
`bash tools/free_disk_space.sh` -- it asks before each cleanup and keeps images built here (sybase-*,
*:local, dbplat-*, nri-db-*). Platform scripts now remove containers with `docker rm -f -v`, so they no
longer leave volumes behind. VALIDATE and RECOVER warn before the disk is full.
DOC_EOF
fi
trap - ERR
git add ${NEED[@]+"${NEED[@]}"} "$LINUX" "$TOOL" "$DOC"
if git diff --cached --quiet; then
  echo "  nothing new to commit"
else
  git commit -q -m "Docker disk: containers removed with their volumes (-v), Linux machine --remove-all, tools/free_disk_space.sh

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01VcfduKZzp9pkAgs8hjnvbW"
  echo "  [OK] committed $(git rev-parse --short HEAD)"
fi

echo "[4/4] Where the space is now (report only -- nothing removed)"
bash "$TOOL" --report 2>&1 | sed 's/^/  /' || true
echo
echo "To clean up later: bash tools/free_disk_space.sh   (asks before each step)"
