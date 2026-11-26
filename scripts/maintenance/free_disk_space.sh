#!/usr/bin/env bash
###############################################################################
# scripts/maintenance/free_disk_space.sh  (dbplat-free-disk)
#
# Frees disk space on this Mac's Docker Desktop, which local minikube shares:
# when it fills, every local database freezes (seen live: MySQL/PXC froze all
# writes, then crashed). Shows first, removes only after asking.
#
#   bash scripts/maintenance/free_disk_space.sh            report, then offer each cleanup
#   bash scripts/maintenance/free_disk_space.sh --report   report only, change nothing
#                                     (what the app's DISK SPACE button shows)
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


ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
echo "== Disk space =="
echo "-- Kubernetes nodes (context: $(kubectl config current-context 2>/dev/null || echo none)) --"
if [[ -f "${ROOT}/platform/lib/k8s_disk_check.sh" ]]; then
  ( source "${ROOT}/platform/lib/k8s_disk_check.sh"; dbplat_check_node_disk ) | sed 's/^/  /'
fi
echo "-- Shared minikube / Docker Desktop disk: $(free_now)"
echo
if ! { command -v docker >/dev/null && docker info >/dev/null 2>&1; }; then
  echo "Docker Desktop is not running on this Mac -- nothing local to check or clean."
  exit 0
fi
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
[[ ${REPORT_ONLY} -eq 1 ]] && echo "To clean up: bash scripts/maintenance/free_disk_space.sh  (asks before each step)"
exit 0
