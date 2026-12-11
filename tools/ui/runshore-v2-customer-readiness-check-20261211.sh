#!/usr/bin/env bash
# runshore-v2-customer-readiness-check-20261211.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Windows laptop (ssh runshore-laptop; customer distro
#               RunShore-Customer-Ubuntu-24.04 only, never RunShore-Ubuntu-24.04) and the Lima VM by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-customer-readiness-check-20261211.sh
#
# WHY : before testing RunShore's Customer workspace against the customer site. RunShore (on Lima) must
#       reach each customer database over the network, and only accepts TLS connections.
# WHAT: READ-ONLY. Changes nothing anywhere. Prints every command with the reason it runs.
#   1. Customer distro: which address each database listens on; does each offer TLS (probed locally).
#   2. Windows: the laptop's network address; any port forwarding (portproxy) into WSL.
#   3. Lima: can RunShore's machine reach each database port, and does TLS answer from there.
#   4. Summary per database. No passwords, keys or certificates are printed.
set -u
DISTRO=RunShore-Customer-Ubuntu-24.04; WIN=runshore-laptop; VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/customer-readiness-check-${TS}.log"
exec > >(tee "${LOG}") 2>&1
hdr() { printf '\n==== %s ====\n' "$*"; }
why() { printf '+ %s\n      # %s\n' "$1" "$2"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
TO() { perl -e '$SIG{ALRM}=sub{kill "TERM",$pid; exit 124}; $pid=fork; if(!$pid){exec @ARGV[1..$#ARGV]} alarm $ARGV[0]; waitpid($pid,0); exit($?>>8)' "$@"; }
clean() { tr -d '\r\000' | grep -v -e 'post-quantum' -e 'store now, decrypt' -e 'may need to be upgraded'; }
W() { TO 60 ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" "$@" 2>&1 | clean; }
DIST() { local b; b=$(printf '%s\n' "$1" | base64 | tr -d '\n'); W "wsl.exe -d ${DISTRO} -u root -- bash -c \"echo ${b} | base64 -d | bash\""; }
DBS="MySQL:3307:mysql PostgreSQL:5432:postgres MongoDB:27017:direct"
# one TLS probe, used in the distro and on Lima: prints yes(<protocol>) or no
PROBE='probe() { local h=$1 p=$2 m=$3 o; if [ "$m" = direct ]; then o=$(timeout 6 openssl s_client -connect "$h:$p" -brief </dev/null 2>&1); else o=$(timeout 6 openssl s_client -starttls "$m" -connect "$h:$p" -brief </dev/null 2>&1); fi
  v=$(printf "%s\n" "$o" | sed -n "s/^Protocol version: //p" | head -1); [ -n "$v" ] && echo "yes($v)" || echo no; }'

hdr "0. The laptop's address (as the Mac reaches it)"
why "ssh -G ${WIN} | awk '/^hostname/'" "the name or address in your SSH config for the laptop"
LHOST=$(ssh -G "${WIN}" 2>/dev/null | awk '/^hostname /{print $2}')
case "${LHOST}" in *[!0-9.]*) LIP=$(dscacheutil -q host -a name "${LHOST}" 2>/dev/null | awk '/^ip_address:/{print $2; exit}');; *) LIP="${LHOST}";; esac
echo "  ssh host: ${LHOST}   IPv4: ${LIP:-unknown}"
why "ssh ${WIN} hostname" "is the laptop awake and reachable (15 s limit)"
W hostname | sed 's/^/  /' | grep . || { echo "[FAIL] laptop not reachable: wake it and rerun. Nothing changed."; finish 1; }

hdr "1. Customer distro ${DISTRO} (read-only, as root)"
DIST "${PROBE}
why() { printf '+ %s\n      # %s\n' \"\$1\" \"\$2\"; }
why 'hostname -I' 'the distro address Windows sees (WSL2 NAT network)'
echo \"  distro IPv4: \$(hostname -I | awk '{print \$1}')\"
why 'ss -ltnH sport = :<port>' 'which address each database listens on: 127.0.0.1 = this distro only; 0.0.0.0 or * = any network'
for d in ${DBS}; do n=\${d%%:*}; r=\${d#*:}; p=\${r%%:*}
  a=\$(ss -ltnH \"sport = :\$p\" 2>/dev/null | awk '{print \$4}' | sed \"s/:\$p\$//\" | sort -u | tr '\n' ' ')
  printf '  %-10s :%-6s listening on: %s\n' \$n \$p \"\${a:-NOT LISTENING}\"; done
why 'openssl s_client [-starttls mysql|postgres] -connect 127.0.0.1:<port> -brief' 'does each database offer TLS (RunShore refuses connections without it); prints the protocol only'
for d in ${DBS}; do n=\${d%%:*}; r=\${d#*:}; p=\${r%%:*}; m=\${r#*:}
  printf '  %-10s TLS offered locally: %s\n' \$n \"\$(probe 127.0.0.1 \$p \$m)\"; done"

hdr "2. Windows (read-only)"
why "powershell (Get-NetIPConfiguration | where IPv4DefaultGateway).IPv4Address" "the laptop's network address that other machines use"
W "powershell -NoProfile -Command \"(Get-NetIPConfiguration | Where-Object {\$_.IPv4DefaultGateway}).IPv4Address.IPAddress\"" | sed 's/^/  laptop LAN IPv4: /'
why "netsh interface portproxy show v4tov4" "Windows 10 WSL2 is behind NAT: only forwarded ports are reachable from the network"
PP=$(W "netsh interface portproxy show v4tov4")
printf '%s\n' "${PP}" | sed 's/^/  /'
printf '%s\n' "${PP}" | grep -q -E '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' || echo "  (no port forwarding configured)"

hdr "3. From Lima, where RunShore runs (read-only)"
if [ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" != Running ]; then echo "  Lima VM not running: skipped"; else
limactl shell ${VM} -- bash -s -- "${LIP}" <<VMCHK
${PROBE}
LIP="\$1"
printf '+ %s\n      # %s\n' "timeout 4 bash -c '</dev/tcp/\$LIP/<port>'" "can RunShore's machine open a connection to each database port"
printf '+ %s\n      # %s\n' "openssl s_client ... -connect \$LIP:<port> -brief" "does TLS answer from RunShore's side"
for d in ${DBS}; do n=\${d%%:*}; r=\${d#*:}; p=\${r%%:*}; m=\${r#*:}
  if timeout 4 bash -c "</dev/tcp/\$LIP/\$p" 2>/dev/null; then reach=yes; tls=\$(probe "\$LIP" \$p \$m); else reach=no; tls=-; fi
  printf '  %-10s %s:%-6s reachable: %-4s TLS: %s\n' \$n "\$LIP" \$p \$reach "\$tls"
done
VMCHK
fi

hdr "4. What this means"
echo "  For each database, RunShore's Customer workspace needs all three:"
echo "    listening on a network address (not only 127.0.0.1), reachable from Lima, and TLS answering."
echo "  Anything missing is fixed separately, with your approval: nothing was changed by this check."
finish 0
