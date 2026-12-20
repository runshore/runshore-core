#!/usr/bin/env bash
# runshore-v2-monitor-password-compare-20261212.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (limactl) and the laptop's customer distro
#               (ssh runshore-laptop, RunShore-Customer-Ubuntu-24.04 only) by itself.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-monitor-password-compare*.sh | head -1)"
#
# WHY : Test of wilco-mysql (192.168.0.120:3307) keeps failing "Access denied for runshore_monitor" while
#       wordpress-mysql (same server, same account) passed earlier. Either the password RunShore stored for
#       wilco-mysql differs, or the account's password changed.
# WHAT: READ-ONLY. NO PASSWORD IS SHOWN OR SENT BETWEEN MACHINES: each side prints only a fingerprint
#       (first 8 characters of its SHA-256) and the length, so the values can be compared without seeing them.
#   1. Laptop: MONITOR_DB_PASSWORD in ~/.runshore-customer/customer-wordpress.env (fingerprint, length);
#      the runshore_monitor accounts in MySQL; does that password log in locally? (one login)
#   2. Lima: the passwords RunShore stored for wilco-mysql and wordpress-mysql (fingerprints, lengths).
set -u
VM=runshore-linux; WIN=runshore-laptop; DISTRO=RunShore-Customer-Ubuntu-24.04
MAC_REPO="${HOME}/runshore-v2-containerd"; TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/monitor-password-compare-${TS}.log"; exec > >(tee "${LOG}") 2>&1
hdr() { printf '\n==== %s ====\n' "$*"; }; why() { printf '+ %s\n      # %s\n' "$1" "$2"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit 0; }
TO() { perl -e '$SIG{ALRM}=sub{kill "TERM",$pid; exit 124}; $pid=fork; if(!$pid){exec @ARGV[1..$#ARGV]} alarm $ARGV[0]; waitpid($pid,0); exit($?>>8)' "$@"; }
clean() { tr -d '\r\000' | grep -v -e 'post-quantum' -e 'store now, decrypt' -e 'may need to be upgraded'; }
DIST() { local b; b=$(printf '%s\n' "$1" | base64 | tr -d '\n'); TO 60 ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" "wsl.exe -d ${DISTRO} -u root -- bash -c \"echo ${b} | base64 -d | bash\"" 2>&1 | clean; }

hdr "1. Laptop (customer distro): the password the customer site gave runshore_monitor"
why "grep -c / sha256 of MONITOR_DB_PASSWORD in /home/baptilin/.runshore-customer/customer-wordpress.env" "fingerprint and length only; the value is never printed"
DIST 'f=/home/baptilin/.runshore-customer/customer-wordpress.env
[ -f "$f" ] || { echo "  file missing: $f"; exit 0; }
echo "  lines named MONITOR_DB_PASSWORD: $(grep -c "^MONITOR_DB_PASSWORD=" "$f")"
p=$(grep "^MONITOR_DB_PASSWORD=" "$f" | tail -1 | cut -d= -f2- | tr -d "\r")
p=${p#\"}; p=${p%\"}
echo "  file password    : fingerprint $(printf %s "$p" | sha256sum | cut -c1-8)  length ${#p}"
echo "+ SELECT user, host, plugin, account_locked, password_expired FROM mysql.user WHERE user=runshore_monitor"
mysql --protocol=socket -t -e "SELECT user, host, plugin, account_locked, password_expired, password_last_changed FROM mysql.user WHERE user=\"runshore_monitor\"" 2>&1 | sed "s/^/  /"
echo "+ mysql -h 127.0.0.1 -P 3307 -u runshore_monitor (password from the file, given through MYSQL_PWD; one login)"
if MYSQL_PWD="$p" mysql -h 127.0.0.1 -P 3307 -u runshore_monitor -N -e "SELECT 1" >/dev/null 2>/tmp/rs-pwc.err; then echo "  PASS the file password logs in"; else echo "  FAIL the file password is refused: $(head -1 /tmp/rs-pwc.err)"; fi; rm -f /tmp/rs-pwc.err; unset p'

hdr "2. Lima: the passwords RunShore stored"
why "find shared/secrets/runtime -name '*wilco-mysql*' -o -name '*wordpress-mysql*'; base64 -d | sha256" "RunShore stores each one base64-encoded in its own file (mode 600)"
limactl shell "${VM}" -- bash -l -s <<'LIMA' 2>&1 | tr -d '\r'
cd ~/runshore-v2-containerd || exit 1
found=0
while IFS= read -r f; do
  found=1
  v=$(grep -h '^CUSTOMER_DB_PASS_B64=' "$f" | tail -1 | cut -d= -f2- | base64 -d 2>/dev/null)
  printf '  %-58s fingerprint %s  length %s  (saved %s)\n' "$f" "$(printf %s "$v" | sha256sum | cut -c1-8)" "${#v}" "$(date -r "$f" '+%d %b %H:%M')"
  unset v
done < <(find shared/secrets/runtime inhouse runtime -type f \( -name '*wilco-mysql*' -o -name '*wordpress-mysql*' \) -name '*.env' 2>/dev/null | sort)
[ $found = 1 ] || echo "  no stored password file found for wilco-mysql or wordpress-mysql"
LIMA

hdr "RESULT"
echo "  Same fingerprint in 1 and 2 = RunShore holds the right password. Different = re-enter it (Edit)."
echo "  Section 1 FAIL = the account's password itself differs from the file."
finish
