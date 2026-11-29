#!/usr/bin/env bash
# =============================================================================
# runshore-customer-site-check.sh
# RUN ON: Mac (any Terminal). Reaches the Windows laptop itself (ssh runshore-laptop,
#   WSL RunShore-Ubuntu-24.04). READ-ONLY: changes nothing, asks for no password.
#
# Reports what the customer site (laptop) has, per customer app:
#   WordPress/MySQL, Django/PostgreSQL, IDURAR/MongoDB, Customer Orders (Spring Boot)/SAP ASE
#   - which app and database ports are listening, and by which program
#   - tools: node, npm, java, mvn, kubectl/k3s/minikube, docker, database clients
#   - Kubernetes on WSL (context, nodes), the repo commit, CPU, memory, disk, libaio
#   - Windows port forwards (netsh portproxy)
# Command lines and connection strings are not printed (they can hold passwords).
# Output logged under logs/environments/ and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LAPTOP=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/environments/customer-site-check-$TS.log"; mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
trap 'sleep 0.3; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to the clipboard. Log: ${LOG#$REPO/})"' EXIT
step() { echo; echo "== $* =="; }
clean() { while IFS= read -r l; do l="${l%$'\r'}"; case "$l" in "** "*|"") ;; *) printf '%s\n' "$l";; esac; done; }

step "0. Where this runs"
L="$REPO/local/machines.env"; [ -f "$L" ] && . "$L"
WUSER="${RS_WIN_USER:-}"; LAN_IP="${RS_LAN_IP:-}"
[ -n "$WUSER" ] || { echo "RS_WIN_USER must be set in local/machines.env. Nothing checked."; exit 1; }
echo "Mac $(hostname -s) -> laptop $LAPTOP (${LAN_IP:-?}), WSL $DISTRO user $WUSER"
echo "+ ssh -o ConnectTimeout=8 $LAPTOP echo ok"
ssh -o ConnectTimeout=8 "$LAPTOP" echo ok >/dev/null 2>&1 || { echo "The laptop is not reachable (asleep or offline?). Nothing checked."; exit 1; }
echo "  reachable"

step "1. Windows port forwards (netsh interface portproxy show v4tov4)"
echo "+ ssh $LAPTOP netsh interface portproxy show v4tov4"
ssh -o ConnectTimeout=10 "$LAPTOP" netsh interface portproxy show v4tov4 2>&1 | clean | sed 's/^/  /' || true

BODY="$(cat <<'RS_WSL'
run() { echo "+ $*"; eval "$@" 2>&1 | sed -E 's#(mongodb(\+srv)?|mysql|postgres(ql)?|jdbc:[a-z]+)://[^@ ]*@#\1://***@#g; s/^/    /' || true; }
ver() { local c="$1"; shift; if command -v "$c" >/dev/null 2>&1; then printf '  %-10s %s\n' "$c" "$("$c" "$@" 2>&1 | head -1)"; else printf '  %-10s %s\n' "$c" "not installed"; fi; }
echo "-- machine"
run 'grep PRETTY_NAME /etc/os-release'
run 'echo "cpus $(nproc)"; free -h | head -2'
run 'df -h / "$HOME" | sort -u'
echo "-- repo"
for r in "$HOME/runshore-v2" "$HOME/runshore"; do [ -d "$r/.git" ] && run "git -C $r --no-optional-locks log -1 --format='%h %cd %s' --date=short"; done
echo "-- tools"
ver node --version; ver npm --version; ver java -version; ver mvn -v; ver kubectl version --client
ver k3s --version; ver minikube version; ver docker --version
ver mysql --version; ver psql --version; ver mongosh --version; ver tsql -C; ver isql -v
echo "-- Kubernetes"
if command -v kubectl >/dev/null 2>&1; then
  run 'kubectl config current-context'
  run 'kubectl get nodes --request-timeout=6s'
  run 'kubectl get ns --request-timeout=6s --no-headers | awk "{print \$1}" | tr "\n" " "'
fi
echo "-- listening ports (app / database) and their program"
for p in 8081 8001 3000 8888 8082 3307 5432 27017 5000; do
  case $p in 8081) w="WordPress web";; 8001) w="Django web";; 3000) w="IDURAR web";; 8888) w="IDURAR api";;
    8082) w="Customer Orders (Spring)";; 3307) w="MySQL";; 5432) w="PostgreSQL";; 27017) w="MongoDB";; 5000) w="SAP ASE";; esac
  l="$(ss -ltnpH "sport = :$p" 2>/dev/null | head -1)"
  if [ -n "$l" ]; then prog="$(printf '%s' "$l" | grep -oE 'users:\(\("[^"]+' | sed 's/users:(("//')"; printf '  %-6s %-26s listening  %s\n' "$p" "$w" "${prog:-(another user: needs sudo to name it)}"
  else printf '  %-6s %-26s -\n' "$p" "$w"; fi
done
echo "-- database services (systemctl is-active)"
for s in mysql postgresql mongod; do printf '  %-11s %s\n' "$s" "$(systemctl is-active $s 2>/dev/null || true)"; done
echo "-- customer-site files (names only)"
run 'ls -1 "$HOME/.runshore-customer" 2>/dev/null || echo "(none)"'
echo "-- IDURAR source on the laptop"
for d in "$HOME/runshore-v2/apps/idurar/application" "$HOME/idurar" "$HOME/idurar-erp-crm"; do [ -d "$d" ] && run "ls $d | tr '\n' ' '"; done
echo "-- SAP ASE prerequisites"
run 'ldconfig -p | grep -E "libaio|libnsl" || echo "libaio/libnsl not found"'
run 'sysctl -n kernel.shmmax'
echo "DONE"
RS_WSL
)"
step "2. Inside WSL"
W='IFS= read -r b; bash -l <(printf "%s" "$b" | base64 -d)'
WB64="$(printf '%s' "$W" | base64 | tr -d '\n')"
echo "+ ssh $LAPTOP wsl.exe -d $DISTRO --user $WUSER --exec /bin/bash -lc \"bash <(echo <wrapper, base64> | base64 -d)\"   (the read-only check on stdin, one base64 line)"
printf '%s\n' "$(printf '%s' "$BODY" | base64 | tr -d '\n')" \
  | ssh -o ConnectTimeout=10 "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec /bin/bash -lc "\"bash <(echo $WB64 | base64 -d)\"" 2>&1 | clean || true
echo; echo "Read-only check finished. Nothing was changed."
