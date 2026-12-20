#!/usr/bin/env bash
# runshore-v2-pmm-register-diagnose-20261212.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (limactl) and the laptop's customer distro
#               (ssh runshore-laptop, RunShore-Customer-Ubuntu-24.04 only) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-pmm-register-diagnose-20261212.sh
#
# WHY : Register PMM for wordpress-mysql failed with "failed to get connection service info: timeout",
#       although Test (login, TLS, rights) passed from the same cluster. Suspect: MySQL reverse-DNS lookups
#       (skip_name_resolve=OFF) making each new connection slow, longer than PMM's connection check waits.
# WHAT: READ-ONLY. Changes nothing. No passwords used or shown.
#   1. Laptop MySQL (root over the local socket): skip_name_resolve, require_secure_transport, connect_timeout,
#      and the host cache (how connecting addresses resolve).
#   2-3. (measured once at 03:53; not repeated: probes count as MySQL connection errors)
#   4. PMM's own agent in pmm-0: connected? what does it monitor? (pmm-admin status / list)
#   5. PMM's log files about wordpress-mysql.  6. MySQL's error log and connection-error counters.
set -u
VM=runshore-linux; WIN=runshore-laptop; DISTRO=RunShore-Customer-Ubuntu-24.04; HOST=192.168.0.120; PORT=3307; SVC=wordpress-mysql
# the repo by name (not ../..): the script may be run from ~/Downloads
MAC_REPO="${HOME}/runshore-v2-containerd"; TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/pmm-register-diagnose-${TS}.log"; exec > >(tee "${LOG}") 2>&1
hdr() { printf '\n==== %s ====\n' "$*"; }; why() { printf '+ %s\n      # %s\n' "$1" "$2"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit 0; }
TO() { perl -e '$SIG{ALRM}=sub{kill "TERM",$pid; exit 124}; $pid=fork; if(!$pid){exec @ARGV[1..$#ARGV]} alarm $ARGV[0]; waitpid($pid,0); exit($?>>8)' "$@"; }
clean() { tr -d '\r\000' | grep -v -e 'post-quantum' -e 'store now, decrypt' -e 'may need to be upgraded'; }
DIST() { local b; b=$(printf '%s\n' "$1" | base64 | tr -d '\n'); TO 60 ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" "wsl.exe -d ${DISTRO} -u root -- bash -c \"echo ${b} | base64 -d | bash\"" 2>&1 | clean; }

hdr "1. Laptop MySQL settings (root over the local socket; read-only)"
why "mysql --protocol=socket -e 'SELECT @@skip_name_resolve, @@require_secure_transport, @@connect_timeout'" "1 = no reverse-DNS lookups (fast); 0 = every new connection waits for a name lookup"
DIST "mysql --protocol=socket -N -B -e \"SELECT CONCAT('  max_connect_errors=',@@max_connect_errors,'  skip_name_resolve=',@@skip_name_resolve,'  require_secure_transport=',@@require_secure_transport,'  connect_timeout=',@@connect_timeout,'s  version=',@@version)\"
echo '+ performance_schema.host_cache   # how each connecting address resolved; errors show slow or failed lookups'
mysql --protocol=socket -t -e \"SELECT IP, HOST, HOST_VALIDATED, SUM_CONNECT_ERRORS, COUNT_NAMEINFO_TRANSIENT_ERRORS AS dns_transient, COUNT_NAMEINFO_PERMANENT_ERRORS AS dns_permanent, FIRST_SEEN, LAST_SEEN FROM performance_schema.host_cache ORDER BY LAST_SEEN DESC LIMIT 8\" | sed 's/^/  /'"

echo; echo "  (steps 2-3, connection timing, were measured at 03:53: 0.3-0.6 s to MySQL, 26 ms TCP from pmm-0. Not repeated:"
echo "   each probe that hangs up mid-handshake counts as a connection error against Windows' NAT address.)"

hdr "4. Is PMM's own agent (inside pmm-0) connected, and what does it monitor?"
why "kubectl exec -n pmm pmm-0 -c pmm -- pmm-admin status; pmm-admin list" "a disconnected or stuck agent makes every Register time out with 'failed to get connection service info'"
limactl shell ${VM} -- bash -ls <<'LIMA4' 2>&1 | clean | sed -E 's/(password[=:" ]+)[^ ",]+/\1<hidden>/Ig'
kubectl exec -n pmm pmm-0 -c pmm -- pmm-admin status 2>&1 | sed 's/^/  /' | head -30
echo "  --- pmm-admin list (services and agents) ---"
kubectl exec -n pmm pmm-0 -c pmm -- pmm-admin list 2>&1 | sed 's/^/  /' | head -40
LIMA4

hdr "5. PMM's log files about ${SVC} (last 2 hours; passwords hidden)"
why "ls /srv/logs; grep ${SVC}|connection service info|deadline in pmm-managed.log and pmm-agent.log" "PMM's own reason"
limactl shell ${VM} -- bash -ls -- "${SVC}" "${HOST}" <<'LIMA5' 2>&1 | clean | sed -E 's/(password[=:" ]+)[^ ",]+/\1<hidden>/Ig'
kubectl exec -i -n pmm pmm-0 -c pmm -- bash -s -- "$1" "$2" <<'POD'
echo "  log files: $(ls /srv/logs 2>/dev/null | tr '\n' ' ')"
for f in /srv/logs/pmm-managed.log /srv/logs/pmm-agent.log; do
  [ -f "$f" ] || continue; echo "  --- $f ---"
  grep -i -E "$1|$2|connection service info|deadline exceeded" "$f" | tail -14 | cut -c1-230 | sed 's/^/  /'
done
POD
LIMA5

hdr "6. MySQL's own error log on the laptop (around the Register at 03:49-03:50)"
why "tail /var/log/mysql/error.log | grep 172.24|Aborted|SSL|handshake|Access denied" "did PMM's agent reach MySQL, and how did its connection end?"
DIST "f=\$(mysql --protocol=socket -N -B -e 'SELECT @@log_error' 2>/dev/null); echo \"  error log: \$f\"; [ -f \"\$f\" ] && grep -i -E '172\.24|aborted|ssl|handshake|access denied|runshore_monitor' \"\$f\" | tail -15 | cut -c1-230 | sed 's/^/  /'
echo '+ SHOW GLOBAL STATUS LIKE Aborted_connects / Connection_errors_%'
mysql --protocol=socket -N -B -e \"SHOW GLOBAL STATUS WHERE Variable_name IN ('Aborted_connects','Aborted_clients','Connection_errors_internal','Connection_errors_max_connections','Max_used_connections','Threads_connected')\" | sed 's/^/  /'"

hdr "RESULT"
echo "  Nothing was changed. Paste this back: it shows whether reverse DNS is the cause."
finish
