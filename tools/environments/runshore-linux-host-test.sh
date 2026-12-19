#!/usr/bin/env bash
# runshore-linux-host-test.sh
# HOW : bash ~/platform-db-macos-rel_v1/tools/environments/runshore-linux-host-test.sh
#
# WHERE TO RUN: on the Mac, in Terminal. It creates its own throwaway Linux VM.
#
# WHAT IT PROVES: RunShore installs, runs, survives a reboot and uninstalls on a CLEAN
# Ubuntu 24.04 machine -- the stand-in for a company's VMware / Hyper-V / cloud VM.
#   0. checks; a leftover test VM is deleted first (clean start)
#   1. creates Lima VM 'runshore-test' (Ubuntu 24.04, 4 CPU, 8 GiB, 40 GiB):
#      NO shared folders and NO port forwarding, so it is clean and cannot clash with
#      runshore-linux or the Mac stack (nothing of yours is stopped)
#   2. copies RunShore in the way a client gets it: git archive of the COMMITTED code
#   3. installs the tools   scripts/install/install_prereqs_linux.sh     (~15-25 min)
#   4. starts RunShore      scripts/runtime/manage-stack.sh start        (npm ci + Go build)
#   5. start at boot        scripts/install/runshore_service_linux.sh install
#   6. validate             scripts/install/linux_host.sh validate
#   7. reboots the VM, waits for the UI, validates again (proves start at boot)
#   8. destroy              scripts/install/linux_host.sh destroy --yes, then checks the
#                           service and the installed tools are gone
#   9. deletes the VM       (keep it with RUNSHORE_KEEP_TEST_VM=1)
# The setup screens (credentials) are interactive and are not part of this test.
# Log: logs/environments/runshore-linux-host-test-<time>.log (also to the clipboard)
set -u
VM=runshore-test; TS=$(date +%Y%m%d-%H%M%S)
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LOG="$REPO/logs/environments/runshore-linux-host-test-$TS.log"; mkdir -p "$REPO/logs/environments" "$REPO/logs/tmp"
TGZ="$REPO/logs/tmp/runshore-test-$TS.tgz"
exec > >(tee "$LOG") 2>&1
T0=$(date +%s); RES=()
step() { printf '\n==== %s   [%s, +%ss]\n' "$*" "$(date +%H:%M:%S)" $(( $(date +%s) - T0 )); }
res()  { RES+=("$(printf '%-26s %s' "$1" "$2")"); echo "  -> $1: $2"; }
vm()   { echo "+ [VM] $*"; printf 'set -o pipefail\n%s\n' "$*" | limactl shell --workdir / "$VM" bash -l -s 2>&1 | sed 's/^/    /'; return "${PIPESTATUS[1]}"; }
finish() { step "SUMMARY"; printf '  %s\n' "${RES[@]}"; echo "  total: $(( ($(date +%s) - T0) / 60 )) min"
  rm -f "$TGZ"; echo "Log: $LOG"; pbcopy < "$LOG" && echo "Log copied to the clipboard."; exit "${1:-0}"; }

step "0. Checks"
command -v limactl >/dev/null || { echo "limactl not found"; exit 1; }
echo "+ limactl --version -> $(limactl --version)"
echo "+ git -C repo rev-parse --abbrev-ref HEAD -> $(git -C "$REPO" rev-parse --abbrev-ref HEAD)   commit $(git -C "$REPO" rev-parse --short HEAD)"
[ -n "$(git -C "$REPO" status --porcelain)" ] && echo "  note: uncommitted changes are NOT in the test (it uses the committed code)"
echo "+ Mac memory: $(( $(sysctl -n hw.memsize) / 1073741824 )) GiB   free disk: $(df -g "$HOME" | awk 'NR==2{print $4}') GiB"
EXIST=$(limactl list --format '{{.Name}}' 2>/dev/null | grep -x "$VM" || true)
echo "+ limactl list -> test VM '$VM' $( [ -n "$EXIST" ] && echo 'EXISTS (leftover, will be deleted first)' || echo 'not present')"
echo
echo "This creates the throwaway VM '$VM' (8 GiB, 40 GiB disk), runs the full install -> reboot"
echo "-> destroy test (about 30-40 min, mostly downloads), then deletes the VM."
echo "runshore-linux and the Mac stack are not touched."
printf 'Go ahead? (Type y and Enter. Do not paste other commands while this waits.) '
read -r GO; [ "$GO" = y ] || { echo "Stopped, nothing changed."; exit 0; }
if [ -n "$EXIST" ]; then echo "+ limactl delete --force $VM"; limactl delete --force "$VM" 2>&1 | sed 's/^/    /'; fi

step "1. Create the clean VM"
SET='.mounts=[] | .portForwards=[{"guestPortRange":[1,65535],"ignore":true}]'
echo "+ limactl create --name=$VM --tty=false --cpus=4 --memory=8 --disk=40 --set '$SET' template://ubuntu-24.04"
limactl create --name="$VM" --tty=false --cpus=4 --memory=8 --disk=40 --set "$SET" template://ubuntu-24.04 2>&1 | tail -3 | sed 's/^/    /'
if ! limactl list --format '{{.Name}}' | grep -qx "$VM"; then
  echo "  retry with the newer template syntax (Lima 2.x)"
  echo "+ limactl create ... template:ubuntu-24.04"
  limactl create --name="$VM" --tty=false --cpus=4 --memory=8 --disk=40 --set "$SET" template:ubuntu-24.04 2>&1 | tail -3 | sed 's/^/    /'
fi
limactl list --format '{{.Name}}' | grep -qx "$VM" || { res "create VM" FAIL; finish 1; }
echo "+ limactl start $VM   (first time downloads the Ubuntu image)"
limactl start --tty=false "$VM" 2>&1 | tail -3 | sed 's/^/    /'
[ "$(limactl list --format '{{.Status}}' "$VM")" = Running ] && res "create VM" OK || { res "create VM" FAIL; finish 1; }
vm 'cat /etc/os-release | grep PRETTY; nproc; free -g | head -2; ls /tmp/lima 2>/dev/null | head -1; mount | grep -c " /Users" || true'

step "2. Copy RunShore in (committed code, like a release)"
echo "+ git archive --format=tar.gz --prefix=runshore/ HEAD > $TGZ"
git -C "$REPO" archive --format=tar.gz --prefix=runshore/ HEAD > "$TGZ" && ls -lh "$TGZ" | awk '{print "    " $5}'
echo "+ limactl copy $TGZ $VM:/tmp/runshore.tgz"
limactl copy "$TGZ" "$VM:/tmp/runshore.tgz" 2>&1 | sed 's/^/    /'
vm 'cd ~ && tar xzf /tmp/runshore.tgz && rm /tmp/runshore.tgz && ls ~/runshore | head -5 && echo files: $(find ~/runshore -type f | wc -l)' && res "copy RunShore" OK || { res "copy RunShore" FAIL; finish 1; }

step "3. Install the tools (install_prereqs_linux.sh; the longest step)"
vm 'for t in k3s go node kubectl helm terraform aws az gcloud psql mysql mongosh java jq ansible; do command -v $t >/dev/null && echo $t; done > ~/.tools-before-install; echo "already on the clean VM: $(tr "\n" " " < ~/.tools-before-install)"'
if vm 'cd ~/runshore && bash scripts/install/install_prereqs_linux.sh 2>&1 | tail -40'; then res "install tools" OK; else res "install tools" "FAIL (see above)"; fi
vm 'cd ~/runshore && bash scripts/install/check_prereqs.sh >/dev/null && echo all required tools present' && res "tools present" OK || { res "tools present" FAIL; finish 1; }

step "4. Start RunShore (first run: npm ci + Go build)"
vm 'cd ~/runshore && bash scripts/runtime/manage-stack.sh start 2>&1 | tail -25'
vm 'for i in $(seq 1 36); do c=$(curl -s -o /dev/null -m 5 -w "%{http_code}" http://127.0.0.1:5173/); [ "$c" = 200 ] && break; sleep 5; done; echo "UI -> HTTP $c after $((i*5)) s"; [ "$c" = 200 ]' \
  && res "start RunShore" OK || res "start RunShore" FAIL

step "5. Start at boot (runshore_service_linux.sh install)"
vm 'cd ~/runshore && bash scripts/install/runshore_service_linux.sh install 2>&1 | grep -vE "^    (\[|Description|After|Wants|Type|Remain|User|Working|Exec|Timeout|Wanted|$)"' \
  && res "service install" OK || res "service install" FAIL

step "6. Validate"
vm 'cd ~/runshore && bash scripts/install/linux_host.sh validate 2>&1 | grep -E "PASS|WARN|FAIL|INFO|RESULT"' \
  && res "validate" PASS || res "validate" FAIL

step "7. Reboot the VM, then validate again"
echo "+ limactl stop $VM"; limactl stop "$VM" 2>&1 | tail -1 | sed 's/^/    /'
echo "+ limactl start $VM"; limactl start --tty=false "$VM" 2>&1 | tail -1 | sed 's/^/    /'
vm 'for i in $(seq 1 60); do c=$(curl -s -o /dev/null -m 5 -w "%{http_code}" http://127.0.0.1:5173/); [ "$c" = 200 ] && break; sleep 5; done; echo "UI after reboot -> HTTP $c after $((i*5)) s (nobody started it)"; [ "$c" = 200 ]' \
  && res "UI back after reboot" OK || res "UI back after reboot" FAIL
vm 'cd ~/runshore && bash scripts/install/linux_host.sh validate 2>&1 | grep -E "FAIL|RESULT"' \
  && res "validate after reboot" PASS || res "validate after reboot" FAIL

step "8. Destroy, then check it is gone"
vm 'cd ~/runshore && bash scripts/install/linux_host.sh destroy --yes 2>&1 | grep -vE "^\s*$" | tail -30' \
  && res "destroy" OK || res "destroy" "FAIL (uninstaller reported a failure, see above)"
vm 'e=$(systemctl is-enabled runshore-stack.service 2>&1); echo "service: $e"; left=""; for t in k3s go node kubectl helm terraform aws az gcloud psql mysql mongosh java jq ansible; do grep -qx $t ~/.tools-before-install && continue; command -v $t >/dev/null && left="$left $t"; done; echo "installed tools still on PATH:${left:- none}   (kept by design, were there before: $(tr "\n" " " < ~/.tools-before-install))"; c=$(curl -s -o /dev/null -m 3 -w "%{http_code}" http://127.0.0.1:5173/); echo "UI -> HTTP $c"; [ -z "$left" ] && [ "$c" != 200 ] && ! systemctl is-enabled --quiet runshore-stack.service' \
  && res "destroy leaves it clean" OK || res "destroy leaves it clean" "CHECK (see above)"
vm 'ls -d ~/runshore >/dev/null && echo "RunShore folder kept (by design)"'

step "9. Delete the test VM"
if [ "${RUNSHORE_KEEP_TEST_VM:-}" = 1 ]; then echo "  kept (RUNSHORE_KEEP_TEST_VM=1): limactl shell $VM"; res "test VM" kept
else echo "+ limactl delete --force $VM"; limactl delete --force "$VM" 2>&1 | tail -1 | sed 's/^/    /'; res "test VM" deleted; fi
F=0; for r in "${RES[@]}"; do case "$r" in *FAIL*|*CHECK*) F=1;; esac; done
[ $F = 0 ] && RES+=("RESULT: PASS -- clean Ubuntu install, reboot and uninstall all work") || RES+=("RESULT: NOT YET -- see the steps marked FAIL/CHECK")
finish $F
