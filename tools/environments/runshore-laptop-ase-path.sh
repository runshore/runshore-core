#!/usr/bin/env bash
# RunShore - test each hop to the laptop's databases (read-only). Run on: Mac.
# Hops: Mac -> laptop, minikube -> laptop, Windows -> WSL, inside WSL. Changes nothing.
set -u
REPO="$HOME/runshore-v2"
LOG="$REPO/logs/environments/laptop-ase-path-$(date +%Y%m%d-%H%M%S).log"
mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
LAPTOP=192.168.0.120
PORTS="3307 5432 27017 5000"
noise='post-quantum|store now|openssh.com/pq'

echo "== Hop 1: Mac -> laptop $LAPTOP"
for p in $PORTS; do
  echo "+ nc -vz -w5 $LAPTOP $p"
  nc -vz -w5 "$LAPTOP" "$p" 2>&1 | tail -1
done

echo
echo "== Hop 2: minikube (the cluster) -> laptop"
for p in $PORTS; do
  echo "+ minikube ssh -- timeout 5 bash -c 'echo > /dev/tcp/$LAPTOP/$p'"
  if minikube ssh -- "timeout 5 bash -c 'echo > /dev/tcp/$LAPTOP/$p' && echo open || echo NO ANSWER" 2>&1 | tr -d '\r' | tail -1; then :; fi
done

echo
echo "== Hop 3: Windows -> WSL (portproxy listeners, firewall rules, direct test)"
PS='
"--- listeners on 5000 (portproxy should show as svchost/iphlpsvc)"
Get-NetTCPConnection -LocalPort 5000 -State Listen -ErrorAction SilentlyContinue | Select LocalAddress,LocalPort,OwningProcess | Format-Table -Auto | Out-String
"--- IP Helper service"
(Get-Service iphlpsvc).Status
"--- inbound firewall rules covering 3307/5432/27017/5000"
Get-NetFirewallPortFilter -Protocol TCP | Where-Object { $_.LocalPort -match "^(3307|5432|27017|5000)$" } | ForEach-Object { $r = $_ | Get-NetFirewallRule; "{0,-6} {1,-40} enabled={2} action={3} dir={4} profile={5}" -f $_.LocalPort,$r.DisplayName,$r.Enabled,$r.Action,$r.Direction,$r.Profile }
"--- network profile"
Get-NetConnectionProfile | Select InterfaceAlias,NetworkCategory | Format-Table -Auto | Out-String
"--- Windows to WSL 172.24.0.89:5000, and to its own portproxy 127.0.0.1:5000"
foreach ($t in @("172.24.0.89","127.0.0.1")) { $c = New-Object Net.Sockets.TcpClient; $ok = $c.ConnectAsync($t,5000).Wait(4000); "{0}:5000 -> {1}" -f $t, $(if ($ok -and $c.Connected) {"open"} else {"NO ANSWER"}); $c.Close() }
'
ENC=$(printf '%s' "$PS" | iconv -f UTF-8 -t UTF-16LE | base64 | tr -d '\n')
echo "+ ssh runshore-laptop powershell -NoProfile -EncodedCommand <listeners, firewall, profile, Windows->WSL test>"
ssh -o ConnectTimeout=10 runshore-laptop "powershell -NoProfile -EncodedCommand $ENC" 2>&1 | grep -v -iE "$noise"

echo
echo "== Hop 4: inside WSL (ASE answering on its own addresses, current WSL IP, ASE log)"
ssh -o ConnectTimeout=10 runshore-laptop "wsl.exe -d RunShore-Ubuntu-24.04 --user baptilin --exec /bin/bash -s" <<'INNER' 2>&1 | grep -v -iE "$noise"
run() { echo "+ $*"; bash -c "$*" 2>&1; echo; }
run "ip -4 addr show eth0 | grep inet"
run "for a in 172.24.0.89 127.0.0.1; do timeout 4 bash -c \"echo > /dev/tcp/\$a/5000\" && echo \"\$a:5000 open\" || echo \"\$a:5000 NO ANSWER\"; done"
run "ss -tn state established '( sport = :5000 )' | wc -l"
run "sudo -n tail -30 /opt/sap/ASE-16_1/install/SYBASE.log 2>&1 || echo 'ASE log needs sudo password - skipped'"
INNER

echo
echo "Log: $LOG"
command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to clipboard)"
