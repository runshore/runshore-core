#!/usr/bin/env bash
# >>> dbplat-ensure-docker >>>
# Start Docker automatically (no manual step needed).
_dbplat_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if [ -f "$_dbplat_root/scripts/lib/ensure_docker.sh" ]; then
  . "$_dbplat_root/scripts/lib/ensure_docker.sh"
  dbplat_ensure_docker || exit 1
fi
# <<< dbplat-ensure-docker <<<
###############################################################################
# scripts/release/linux_stage_docker.sh [vX.Y.Z] [--remove]
# Run the platform on the installed Linux test machine and use it from Chrome
# on your Mac -- Docker scope, as a client on Linux would.
#   - needs the machine saved by linux_machine_test.sh (all tools installed)
#   - UI 5173, proxy 9999, API 8080 must be free on your Mac (offers to stop
#     your own platform); any other port already used on your Mac (e.g. your
#     own PostgreSQL on 5432) is mapped to 10000+port instead -- nothing of
#     yours is stopped
#   - starts the Linux machine, unpacks the release, starts the Docker engine
#     with the platform's own start.sh, starts the platform
#   - forwards to your Mac: UI 5173, proxy 9999, API 8080, and the tool / DB
#     ports the Docker scope publishes (PMM 443/8443, Splunk 18000/18088,
#     Grafana 3000, MinIO 9000/9001, MySQL 3306, PostgreSQL 5432, MongoDB 27017)
#   - opens Chrome; prints the checklist; Enter = stop (machine kept for next time)
#   --remove      deletes the Linux machine (its Docker data volume is kept; size shown)
#   --remove-all  deletes the machine and its Docker data volume
###############################################################################
set -uo pipefail
REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "[FAIL] run inside the repo"; exit 2; }
NAME="dbplat-linux"; SAVED="dbplat-linux-machine:installed"; VOL="dbplat-linux-docker"
# dbplat-free-disk: --remove keeps the machine's Docker data volume (often 100+ GB) so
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
fi
VER="${1:-$(git -C "${REPO}" tag -l 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -1)}"
PKG="database-assessment-platform-${VER}"; TB="${HOME}/platform-releases/${VER}/${PKG}.tar.gz"
line() { echo "=================================================="; }
[[ -f "${TB}" ]] || { echo "[FAIL] ${TB} not found"; exit 1; }
docker info >/dev/null 2>&1 || { echo "[FAIL] Docker Desktop is not answering -- RESTART_START_MINIKUBE=0 bash platform/local/docker/restart.sh"; exit 1; }
docker image inspect "${SAVED}" >/dev/null 2>&1 || { echo "[FAIL] installed Linux machine missing -- run: bash scripts/release/linux_machine_test.sh"; exit 1; }
busy() { lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1; }
BUSY=""; for p in 5173 9999 8080; do busy "${p}" && BUSY="${BUSY} ${p}"; done
if [[ -n "${BUSY}" ]]; then
    echo "  platform ports in use on your Mac:${BUSY} (your own platform is running)"
    echo " (Type y and Enter. Do not paste other commands while this waits.)"
    a=""; read -r -p "Stop your own platform to free them? (y/N) " a </dev/tty || true
    [[ "${a}" == y || "${a}" == Y ]] || { echo "  stopped -- nothing changed"; exit 1; }
    ( cd "${REPO}" && bash scripts/runtime/manage-stack.sh stop ) >/dev/null 2>&1
    BUSY=""; for p in 5173 9999 8080; do busy "${p}" && BUSY="${BUSY} ${p}"; done
    [[ -z "${BUSY}" ]] || { echo "[FAIL] still in use:${BUSY}"; exit 1; }
    # stopping your platform also quits Docker Desktop -- the Linux machine needs it
    if ! docker info >/dev/null 2>&1; then
        echo "  starting Docker Desktop again (stopping your platform closed it)..."
        open -a Docker >/dev/null 2>&1 || true
        n=0
        until docker info >/dev/null 2>&1; do
            n=$((n + 1))
            [[ ${n} -ge 90 ]] && { echo "[FAIL] Docker Desktop did not come back -- open it, then: bash scripts/release/linux_stage_docker.sh"; exit 1; }
            sleep 2
        done
        echo "  Docker Desktop is up"
    fi
fi
# tool / database ports: same number on your Mac when free, else 10000+port
docker rm -f -v "${NAME}" >/dev/null 2>&1 || true
docker rm -f -v "${NAME}-pmm-web" >/dev/null 2>&1 || true   # dbplat-pmm-web-port: temporary Mac helper from pmm_web_mac.sh
PUB="-p 127.0.0.1:5173:15173 -p 127.0.0.1:9999:19999 -p 127.0.0.1:8080:18080 -p 127.0.0.1:18443:28443"  # dbplat-pmm-web-port: PMM web 18443
MAP=""
for p in 443 8443 18000 18088 3000 9000 9001 3306 5432 27017; do  # dbplat-splunk-ports: Splunk web 18000, HEC 18088
    m="${p}"; busy "${m}" && m=$((10000 + p))
    busy "${m}" && { echo "  skip port ${p}: ${p} and ${m} both in use on your Mac"; continue; }
    PUB="${PUB} -p 127.0.0.1:${m}:${p}"
    [[ "${m}" != "${p}" ]] && MAP="${MAP}    Linux machine ${p} -> your Mac localhost:${m}   (${p} is used by something on your Mac)\n"
    eval "MAC_${p}=${m}"
done
T="$(mktemp -d)"; trap 'rm -rf "${T}"' EXIT
cat > "${T}/fwd.py" <<'PY'
# forwards 0.0.0.0:<15173,19999,18080> -> localhost:<5173,9999,8080> inside the
# Linux test machine (the platform listens on localhost only)
import asyncio
async def pipe(r, w):
    try:
        while True:
            d = await r.read(65536)
            if not d:
                break
            w.write(d); await w.drain()
    except Exception:
        pass
    finally:
        w.close()
def make(tp):
    async def handle(cr, cw):
        tr = tw = None
        for host in ("127.0.0.1", "::1"):
            try:
                tr, tw = await asyncio.open_connection(host, tp); break
            except OSError:
                pass
        if tr is None:
            cw.close(); return
        await asyncio.gather(pipe(cr, tw), pipe(tr, cw))
    return handle
async def main():
    for lp, tp in ((15173, 5173), (19999, 9999), (18080, 8080), (28443, 18443)):
        await asyncio.start_server(make(tp), "0.0.0.0", lp)
    await asyncio.Event().wait()
asyncio.run(main())
PY

line; echo " LINUX MACHINE -- Docker scope -- ${VER}"; line
docker run -d --name "${NAME}" --privileged --hostname client-linux -v "${VOL}:/var/lib/docker" ${PUB} --init "${SAVED}" sleep infinity >/dev/null \
    || { echo "[FAIL] could not start the Linux machine"; exit 1; }
echo "  machine started"
# >>> dbplat-machine-memory >>>
# Pass memory (and the other resource controllers) down to the containers inside
# the machine, before its Docker starts -- without this, containers there see no
# memory size and Splunk aborts at start. (Standard Docker-in-Docker step.)
docker exec -u 0 "${NAME}" sh -c 'cd /sys/fs/cgroup || exit 0
  [ -f cgroup.controllers ] || exit 0
  mkdir -p init
  for p in $(cat cgroup.procs); do echo "$p" > init/cgroup.procs 2>/dev/null; done
  for c in $(cat cgroup.controllers); do echo "+$c" > cgroup.subtree_control 2>/dev/null; done
  grep -qw memory cgroup.subtree_control' \
    && echo "  memory passed down to containers" \
    || echo "  WARN  containers in the machine will not see their memory size (Splunk will not start)"
# <<< dbplat-machine-memory <<<
docker cp "${TB}" "${NAME}:/home/client/pkg.tgz" >/dev/null; docker cp "${T}/fwd.py" "${NAME}:/home/client/fwd.py" >/dev/null
docker exec -u 0 "${NAME}" chown client:client /home/client/pkg.tgz /home/client/fwd.py
X() { docker exec -u client -w /home/client "${NAME}" bash -c "export PATH=/usr/local/go/bin:/usr/local/bin:\$PATH; $1"; }
X "rm -rf ${PKG} && tar -xzf pkg.tgz && rm pkg.tgz" && echo "  unpacked ${PKG}" || { echo "[FAIL] unpack"; exit 1; }
echo "  starting the Docker engine with the platform's own start.sh"
X "cd ${PKG} && bash platform/local/docker/start.sh" | sed 's/^/    /'
X "docker info >/dev/null" || { echo "[FAIL] Docker engine did not start in the Linux machine"; exit 1; }
X "docker run --rm --entrypoint sh busybox:1.36 -c 'test -e /sys/fs/cgroup/memory.max'" >/dev/null 2>&1 && echo "  PASS  containers see their memory size" || echo "  WARN  containers do not see their memory size -- Splunk will not start"  # dbplat-machine-memory-check
echo "  starting the platform (first start builds it: a few minutes)"
X "cd ${PKG} && bash scripts/runtime/manage-stack.sh full" > "${T}/stack.log" 2>&1 || { tail -20 "${T}/stack.log"; echo "[FAIL] platform did not start"; exit 1; }
docker exec -d -u client "${NAME}" python3 /home/client/fwd.py
ok=0; for i in $(seq 1 60); do [[ "$(curl -s -o /dev/null -w '%{http_code}' -m 3 http://localhost:5173/)" == 200 ]] && { ok=1; break; }; sleep 3; done
[[ ${ok} -eq 1 ]] && echo "  PASS  UI reachable from your Mac: http://localhost:5173" || { echo "[FAIL] UI not reachable from your Mac"; exit 1; }
open -a "Google Chrome" http://localhost:5173 2>/dev/null || true
CL="${HOME}/install-test/linux-docker-checklist.txt"; mkdir -p "$(dirname "${CL}")"
cat > "${CL}" <<CHK
LINUX MACHINE -- DOCKER SCOPE CHECKLIST (${VER})
Setup, in a SECOND Terminal window:
  docker exec -it -u client ${NAME} bash -c 'cd ~/${PKG} && bash setup/setup.sh'
  choose Docker, your databases and tools, enter keys (PMM token: after step 2)
In Chrome (http://localhost:5173), scope Docker:
  1  DEPLOY (environment)                          -> Docker engine ready
  2  OBSERVABILITY PMM: DEPLOY                     -> PMM web UI (https://localhost:${MAC_443:-443} or :${MAC_8443:-8443})
     create a service-account token there, save it in ADMIN or setup
  3  New Relic: DEPLOY, Splunk: DEPLOY (keys from setup)
  4  for MySQL, PostgreSQL, MongoDB in turn:
       DEPLOY, VALIDATE, REGISTER ENABLE (each tool), WORKLOAD START/STOP,
       ASSESSMENT START/STOP, HA START + FAILOVER, RECOVERY RECOVER,
       REPLICATION START/STOP, SCOREBOARD, DESTROY
  5  SHUTDOWN, VERIFY (should say all services down)
Splunk web: http://localhost:${MAC_18000:-18000}
Anything odd: note the database, the button and the message.
Inner containers: docker exec ${NAME} docker ps
CHK
echo; cat "${CL}"; echo
[[ -n "${MAP}" ]] && { echo " Ports moved because yours are in use:"; printf "${MAP}"; echo; }
echo " (checklist saved: ${CL})"
echo " (Type stop and Enter here when done -- the platform stops; the Linux machine is kept.)"
while :; do read -r _dbplat_ans </dev/tty || break; [ "$_dbplat_ans" = "stop" ] && break; echo "  (ignored -- the platform keeps running. Type stop and Enter here to stop it.)"; done  # dbplat-stop-word
X "cd ${PKG} && bash scripts/runtime/manage-stack.sh stop" >/dev/null 2>&1
docker stop "${NAME}" >/dev/null 2>&1
echo "  Linux machine stopped (kept). Start again: bash scripts/release/linux_stage_docker.sh   Remove: --remove"
exit 0
