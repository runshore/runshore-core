#!/usr/bin/env bash
RS_LOCAL_ENV="$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel 2>/dev/null)/local/machines.env"; [ -f "$RS_LOCAL_ENV" ] && . "$RS_LOCAL_ENV"  # this machine's users, paths, addresses (not committed)
# runshore-customer-site-expose.sh
# HOW : bash ~/platform-db-macos-rel_v1/tools/environments/runshore-customer-site-expose.sh setup|status|remove [options]
#   --engine mysql|postgresql|mongodb|none   database engine in WSL (default mysql); none = do not change
#                                            the application, only forward the port (any application)
#   --port N          TCP port of the database or application (default 3307)
#   --laptop HOST     ssh name of the Windows machine (default runshore-laptop)
#   --lan-ip IP       its address on the local network (default 192.0.2.10)
#   --distro NAME     WSL distribution (default RunShore-Ubuntu-24.04)   --user NAME  WSL user (default <win-user>)
# DOCS: docs/design-decisions/build-observe-scopes.md (section 11, pull, another machine)
#
# WHERE TO RUN: on the Mac, in Terminal. It reaches the Windows laptop with `ssh runshore-laptop`
# (as tools/repo-sync.sh does) and the Linux VM with limactl.
#
# WHAT: makes a customer site's database (or any application) running in WSL on a Windows
# machine reachable from other machines on the local network, so RunShore on another machine
# can connect to <lan-ip>:<port> ("Another machine", pull direction). Generic: any engine, any port.
#   setup   1. WSL: the engine listens on all addresses (needs your WSL sudo password):
#                mysql      own file /etc/mysql/mysql.conf.d/zz-runshore-customer-site.cnf (bind-address = 0.0.0.0)
#                postgresql own file conf.d/zz-runshore-customer-site.conf (listen_addresses = '*') and one
#                           marked pg_hba.conf line: hostssl all all samenet scram-sha-256 (encrypted only)
#                mongodb    net.bindIp: 0.0.0.0 in /etc/mongod.conf (original kept as .bak-runshore)
#                none       nothing changed (the application must already listen on all addresses)
#              then the engine is restarted.
#           2. Windows: portproxy 0.0.0.0:<port> -> WSL address:<port>, and a firewall rule
#              "RunShore customer site <port>" (inbound TCP, local network only).
#           3. checks: Mac -> lan-ip:port, Linux VM -> lan-ip:port, PMM pod (Linux VM k3s) -> lan-ip:port
#   status  read-only: the same facts and checks
#   remove  undoes setup (portproxy, firewall rule, the engine change; engine restarted)
# Nothing else is changed: the application, RunShore and k3s are not touched.
# Note: WSL gets a new address after a Windows restart. status shows it; run setup again then.
# Log: logs/environments/customer-site-expose-<action>-<time>.log (also copied to the clipboard)
set -u
usage() { sed -n '2,36p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
ACTION="${1:-}"; case "$ACTION" in setup|status|remove) shift ;; *) usage;; esac
ENGINE=mysql; PORT=3307; LAPTOP=runshore-laptop; LAN_IP="${RS_LAN_IP:?set in local/machines.env}"; DISTRO=RunShore-Ubuntu-24.04; WUSER="${RS_WIN_USER:?set in local/machines.env}"
while [ $# -gt 0 ]; do
  case "$1" in
    --engine) ENGINE="${2:-}"; shift 2;;  --port) PORT="${2:-}"; shift 2;;
    --laptop) LAPTOP="${2:-}"; shift 2;;  --lan-ip) LAN_IP="${2:-}"; shift 2;;
    --distro) DISTRO="${2:-}"; shift 2;;  --user) WUSER="${2:-}"; shift 2;;
    *) echo "unknown option: $1"; usage;;
  esac
done
case "$ENGINE" in mysql|postgresql|mongodb|none) ;; *) echo "--engine must be mysql, postgresql, mongodb or none"; exit 2;; esac
[[ "$PORT" =~ ^[0-9]{1,5}$ ]] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || { echo "--port must be 1-65535"; exit 2; }
[[ "$LAN_IP" =~ ^[0-9.]+$ ]] || { echo "--lan-ip must be an IPv4 address"; exit 2; }
for v in "$LAPTOP" "$DISTRO" "$WUSER"; do [[ "$v" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "invalid name: $v"; exit 2; }; done
MREPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"; TS=$(date +%Y%m%d-%H%M%S)
LOG="$MREPO/logs/environments/customer-site-expose-$ACTION-$TS.log"; mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
LIMA_VM=runshore-linux
RULE="RunShore customer site $PORT"
FAILS=0
ok()  { echo "  [OK]   $*"; }
bad() { echo "  [FAIL] $*"; FAILS=$((FAILS+1)); }
step(){ printf '\n==== %s\n' "$*"; }
echo "RunShore customer site: $ACTION  (machine $LAPTOP $LAN_IP, WSL $DISTRO, engine $ENGINE, port $PORT)"
if [ "$ACTION" != status ]; then
  printf 'Go ahead? (Type y and Enter. Do not paste other commands while this waits.) '
  read -r GO; [ "$GO" = y ] || { echo "Stopped, nothing changed."; exit 0; }
fi

step "0. Reach the laptop"
echo "+ ssh $LAPTOP echo ok"
ssh -o ConnectTimeout=8 "$LAPTOP" echo ok >/dev/null 2>&1 && ok "laptop answers" || { bad "ssh $LAPTOP failed (laptop asleep or offline?)"; echo "RESULT=FAIL"; pbcopy < "$LOG" 2>/dev/null; exit 1; }

# ---- WSL part: runs inside WSL, as the WSL user --------------------------------------------------
WSL_SCRIPT=$(cat <<'WSL_EOF'
set -u
ACTION="$1"; PORT="$2"; ENGINE="$3"
TAG="runshore-customer-site"
listen() { ss -ltnH "sport = :$PORT" 2>/dev/null | awk '{print $4}' | tr '\n' ' '; }
all_addresses() { listen | grep -qE '(0\.0\.0\.0|\*|\[::\]):'"$PORT"; }
echo "  WSL address: $(hostname -I | awk '{print $1}')   engine: $ENGINE"
echo "  + ss -ltn sport = :$PORT   -> listening on: $(listen)"
[ "$ACTION" != status ] && [ "$ENGINE" != none ] && ! sudo -n true 2>/dev/null && echo "  WSL sudo password needed:"
restart() { echo "  + sudo systemctl restart $1"; sudo systemctl restart "$1"; }
case "$ENGINE" in
  mysql)
    D=/etc/mysql/mysql.conf.d; [ -d "$D" ] || D=/etc/mysql/conf.d
    F="$D/zz-$TAG.cnf"; WANT="$(printf '[mysqld]\n# %s: accept connections from the local network (Windows portproxy)\nbind-address = 0.0.0.0\n' "$TAG")"
    if [ "$ACTION" = setup ] && [ "$(sudo cat "$F" 2>/dev/null)" != "$WANT" ]; then
      echo "  + sudo write $F (bind-address = 0.0.0.0)"; printf '%s\n' "$WANT" | sudo tee "$F" >/dev/null && restart mysql
    elif [ "$ACTION" = remove ] && [ -f "$F" ]; then
      echo "  + sudo rm $F"; sudo rm -f "$F" && restart mysql
    fi;;
  postgresql)
    MAIN="$(ls -d /etc/postgresql/*/main 2>/dev/null | sort -V | tail -1)"
    if [ -z "$MAIN" ]; then echo "  PostgreSQL configuration not found under /etc/postgresql"; else
      F="$MAIN/conf.d/zz-$TAG.conf"; HBA="$MAIN/pg_hba.conf"; LINE="hostssl all all samenet scram-sha-256 # $TAG"
      if [ "$ACTION" = setup ]; then
        sudo mkdir -p "$MAIN/conf.d"
        echo "  + sudo write $F (listen_addresses = '*')"; printf "# %s\nlisten_addresses = '*'\n" "$TAG" | sudo tee "$F" >/dev/null
        if ! sudo grep -qF "# $TAG" "$HBA"; then echo "  + add to pg_hba.conf: $LINE"; echo "$LINE" | sudo tee -a "$HBA" >/dev/null; fi
        restart postgresql
      elif [ "$ACTION" = remove ]; then
        sudo rm -f "$F"; sudo sed -i "/# $TAG\$/d" "$HBA"; echo "  + removed $F and the pg_hba.conf line"; restart postgresql
      fi
    fi;;
  mongodb)
    F=/etc/mongod.conf
    if [ ! -f "$F" ]; then echo "  $F not found"; else
      if [ "$ACTION" = setup ] && ! sudo grep -qE '^\s*bindIp:\s*0\.0\.0\.0' "$F"; then
        [ -f "$F.bak-runshore" ] || sudo cp -p "$F" "$F.bak-runshore"
        echo "  + sudo sed bindIp -> 0.0.0.0 in $F (original kept as $F.bak-runshore)"
        sudo sed -i -E 's/^(\s*bindIp:).*/\1 0.0.0.0/' "$F" && restart mongod
      elif [ "$ACTION" = remove ] && [ -f "$F.bak-runshore" ]; then
        echo "  + restore $F from $F.bak-runshore"; sudo mv "$F.bak-runshore" "$F" && restart mongod
      fi
    fi;;
  none) [ "$ACTION" = setup ] && echo "  engine none: the application is not changed; it must already listen on all addresses";;
esac
[ "$ACTION" = setup ] && for i in $(seq 1 20); do all_addresses && break; sleep 1; done
echo "  now listening on: $(listen)"
if all_addresses; then echo "WSL_BIND=ALL"; elif [ -n "$(listen)" ]; then echo "WSL_BIND=LOCAL"; else echo "WSL_BIND=NONE"; fi
echo "WSL_IP=$(hostname -I | awk '{print $1}')"
WSL_EOF
)
step "1. WSL: listening address of port $PORT"
B64=$(printf '%s' "$WSL_SCRIPT" | base64 | tr -d '\n')
[ "$ENGINE" != none ] && [ "$ACTION" != status ] && echo "  NOTE: WSL asks for your sudo password. The Windows console may clear the screen first:
        if the screen goes blank, type your WSL password and press Enter."
echo "+ ssh -t $LAPTOP wsl.exe -d $DISTRO --user $WUSER --exec /bin/bash -lc \"<script, base64> $ACTION $PORT $ENGINE\""
WOUT=$(ssh -t "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec /bin/bash -lc "\"echo $B64 | base64 -d | bash -s -- $ACTION $PORT $ENGINE\"" 2>&1 | tr -d '\r' | tee /dev/stderr)
# ssh -t output carries terminal escape codes and padding: remove them, then accept only known values
WOUT=$(printf '%s\n' "$WOUT" | sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/\x1b\][^\a]*\a//g')
WSL_IP=$(printf '%s\n' "$WOUT" | sed -n 's/^.*WSL_IP=//p' | tail -1 | grep -oE '[0-9]+(\.[0-9]+){3}' | head -1)
WSL_BIND=$(printf '%s\n' "$WOUT" | sed -n 's/^.*WSL_BIND=//p' | tail -1 | grep -oE 'ALL|LOCAL|NONE' | head -1)
[ -n "$WSL_IP" ] && ok "WSL address $WSL_IP" || bad "could not read the WSL address"
if [ "$ACTION" = remove ]; then
  echo "  [INFO] port $PORT listening: $WSL_BIND"
else
  case "$WSL_BIND" in
    ALL)   ok "port $PORT listens on all addresses in WSL";;
    LOCAL) bad "port $PORT listens only locally in WSL$( [ "$ENGINE" = none ] && echo ' -- change the application, or use --engine' || [ "$ACTION" = status ] && echo ' -- run setup')";;
    *)     bad "nothing listens on port $PORT in WSL (is the database running? right --port?)";;
  esac
fi

# ---- Windows part: PowerShell 5.1, ASCII, sent encoded ---------------------------------------------
PS=$(cat <<PS_EOF
\$ErrorActionPreference = 'Continue'
\$ProgressPreference = 'SilentlyContinue'
\$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Write-Output "  Windows admin rights: \$admin"
\$action = '$ACTION'; \$port = $PORT; \$wslIp = '$WSL_IP'; \$rule = '$RULE'
if (\$action -ne 'status' -and -not \$admin) { Write-Output 'WIN_RESULT=NOADMIN'; exit 0 }
if (\$action -eq 'setup') {
  if (-not \$wslIp) { Write-Output 'WIN_RESULT=NOIP'; exit 0 }
  Write-Output "  + Start-Service iphlpsvc (portproxy needs it)"
  Set-Service iphlpsvc -StartupType Automatic; Start-Service iphlpsvc
  Write-Output "  + netsh interface portproxy delete v4tov4 listenport=\$port listenaddress=0.0.0.0"
  netsh interface portproxy delete v4tov4 listenport=\$port listenaddress=0.0.0.0 2>&1 | Out-Null
  Write-Output "  + netsh interface portproxy add v4tov4 listenport=\$port listenaddress=0.0.0.0 connectport=\$port connectaddress=\$wslIp"
  netsh interface portproxy add v4tov4 listenport=\$port listenaddress=0.0.0.0 connectport=\$port connectaddress=\$wslIp | Out-Null
  if (-not (Get-NetFirewallRule -DisplayName \$rule -ErrorAction SilentlyContinue)) {
    Write-Output "  + New-NetFirewallRule '\$rule' inbound TCP \$port, RemoteAddress LocalSubnet"
    New-NetFirewallRule -DisplayName \$rule -Direction Inbound -Protocol TCP -LocalPort \$port -Action Allow -Profile Any -RemoteAddress LocalSubnet | Out-Null
  } else { Write-Output "  firewall rule already present" }
}
if (\$action -eq 'remove') {
  Write-Output "  + netsh interface portproxy delete v4tov4 listenport=\$port listenaddress=0.0.0.0"
  netsh interface portproxy delete v4tov4 listenport=\$port listenaddress=0.0.0.0 2>&1 | Out-Null
  if (Get-NetFirewallRule -DisplayName \$rule -ErrorAction SilentlyContinue) {
    Write-Output "  + Remove-NetFirewallRule '\$rule'"; Remove-NetFirewallRule -DisplayName \$rule
  }
}
\$pp = netsh interface portproxy show v4tov4 | Select-String "^\s*0\.0\.0\.0\s+\$port\s"
Write-Output "  portproxy now: \$((\$pp | Out-String).Trim())"
\$target = ''; if (\$pp) { \$target = ((\$pp | Select-Object -First 1).ToString() -split '\s+' | Where-Object { \$_ })[2] }
Write-Output "WIN_PROXY_TARGET=\$target"
\$fw = Get-NetFirewallRule -DisplayName \$rule -ErrorAction SilentlyContinue
Write-Output "WIN_FIREWALL=\$([bool]\$fw)"
Get-NetConnectionProfile | ForEach-Object { Write-Output "  network '\$(\$_.Name)': \$(\$_.NetworkCategory)" }
Write-Output 'WIN_RESULT=DONE'
PS_EOF
)
step "2. Windows: port forward and firewall"
ENC=$(printf '%s' "$PS" | iconv -f UTF-8 -t UTF-16LE | base64 | tr -d '\n')
echo "+ ssh $LAPTOP powershell -NoProfile -EncodedCommand <script>   (portproxy + firewall rule '$RULE')"
POUT=$(ssh "$LAPTOP" powershell -NoProfile -NonInteractive -EncodedCommand "$ENC" 2>&1 | tr -d '\r')
printf '%s\n' "$POUT" | grep -vE '^WIN_|^#< CLIXML|^<Objs'
WR=$(printf '%s\n' "$POUT" | sed -n 's/^WIN_RESULT=//p' | tail -1)
PT=$(printf '%s\n' "$POUT" | sed -n 's/^WIN_PROXY_TARGET=//p' | tail -1 | grep -oE '[0-9]+(\.[0-9]+){3}' | head -1)
FW=$(printf '%s\n' "$POUT" | sed -n 's/^WIN_FIREWALL=//p' | tail -1 | grep -oE 'True|False' | head -1)
case "$WR" in
  DONE) ;;
  NOADMIN) bad "the ssh session on Windows has no administrator rights (portproxy and firewall need them)";;
  NOIP) bad "no WSL address, so no port forward was made";;
  *) bad "no answer from PowerShell on the laptop"; printf '%s\n' "$POUT" | tail -5;;
esac
if [ "$ACTION" = remove ]; then
  [ -z "$PT" ] && ok "port forward removed" || bad "port forward still there ($PT)"
  [ "$FW" = False ] && ok "firewall rule removed" || bad "firewall rule still there"
else
  if [ -n "$PT" ] && [ "$PT" = "$WSL_IP" ]; then ok "port forward $LAN_IP:$PORT -> WSL $WSL_IP:$PORT"
  elif [ -n "$PT" ]; then bad "port forward points to $PT but WSL is now $WSL_IP (Windows restarted) -- run setup"
  else bad "no port forward for $PORT$( [ "$ACTION" = status ] && echo ' -- run setup')"; fi
  [ "$FW" = True ] && ok "firewall rule '$RULE' present" || bad "firewall rule missing"
fi

step "3. Reachability of $LAN_IP:$PORT"
if [ "$ACTION" = remove ]; then
  echo "  (skipped after remove)"
else
  echo "+ nc -z -w 4 $LAN_IP $PORT   (from the Mac)"
  nc -z -w 4 "$LAN_IP" "$PORT" >/dev/null 2>&1 && ok "Mac reaches $LAN_IP:$PORT" || bad "Mac cannot reach $LAN_IP:$PORT"
  if [ "$(limactl list --format '{{.Status}}' "$LIMA_VM" 2>/dev/null)" = Running ]; then
    echo "+ limactl shell $LIMA_VM bash -c '</dev/tcp/$LAN_IP/$PORT'   (from the Linux VM)"
    limactl shell --workdir / "$LIMA_VM" bash -c "timeout 5 bash -c '</dev/tcp/$LAN_IP/$PORT'" </dev/null >/dev/null 2>&1 \
      && ok "Linux VM reaches $LAN_IP:$PORT" || bad "Linux VM cannot reach $LAN_IP:$PORT"
    POD=$(limactl shell --workdir / "$LIMA_VM" kubectl get pods -n pmm -l app.kubernetes.io/component=pmm-server --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' </dev/null 2>/dev/null)
    if [ -n "$POD" ]; then
      echo "+ limactl shell $LIMA_VM kubectl exec -n pmm $POD -- bash -c '</dev/tcp/$LAN_IP/$PORT'   (from the PMM pod)"
      limactl shell --workdir / "$LIMA_VM" kubectl exec -n pmm "$POD" -- bash -c "timeout 5 bash -c '</dev/tcp/$LAN_IP/$PORT'" </dev/null >/dev/null 2>&1 \
        && ok "PMM pod in the Linux VM reaches $LAN_IP:$PORT (RunShore can register it)" || bad "PMM pod in the Linux VM cannot reach $LAN_IP:$PORT"
    else
      echo "  [INFO] no PMM pod running in the Linux VM -- pod check skipped"
    fi
  else
    echo "  [INFO] Linux VM $LIMA_VM not running -- VM checks skipped"
  fi
fi

echo; echo "==== SUMMARY"
if [ $FAILS -eq 0 ]; then
  echo "  PASS: $ACTION completed"
  [ "$ACTION" != remove ] && echo "  In RunShore (on another machine), OBSERVE > Connect: Another machine, host $LAN_IP, port $PORT, the read-only monitoring account."
else
  echo "  NOT YET: $FAILS problem(s), see the [FAIL] lines above"
fi
echo "Log: $LOG"; pbcopy < "$LOG" 2>/dev/null && echo "Log copied to the clipboard."
