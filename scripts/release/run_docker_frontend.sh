#!/usr/bin/env bash
# scripts/release/run_docker_frontend.sh
# Bring the Linux test machine (dbplat-linux) and its UI back after a stop -- Docker
# Desktop quit, Mac restart, or the machine container stopped -- WITHOUT re-staging
# (the installed release, its synced fixes, minikube and all data are kept).
#   1. Docker Desktop on the Mac: started if not running
#   2. the machine container: started if stopped
#   3. inside it: memory passed down to containers, then its Docker engine
#   4. the platform (UI 5173, backend 8080, proxy 9999), only if not answering
#   5. the forwarder to your Mac (fwd.py), restarted if missing
#   6. checks http://localhost:5173 from the Mac
# Kubernetes is not started here: press Kubernetes DEPLOY in the UI (it restarts the
# existing minikube cluster and keeps its data). Re-runnable; restarts only what is down.
# Never stops anything else on your Mac.
set -u
M="${DBPLAT_MACHINE:-dbplat-linux}"
UI_URL="${DBPLAT_UI_URL:-http://localhost:5173/}"
say() { printf '%s\n' "$*"; }
code() { curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$1" 2>/dev/null; }
up() { case "$1" in 2*|3*) return 0;; *) return 1;; esac; }

# 1. Docker Desktop
if ! docker info >/dev/null 2>&1; then
  say "[1/6] Docker Desktop is not running -- starting it..."
  open -a Docker 2>/dev/null || { say "      could not start Docker Desktop: start it yourself, then run this again."; exit 1; }
  for i in $(seq 1 60); do docker info >/dev/null 2>&1 && break; sleep 3; done
  docker info >/dev/null 2>&1 || { say "      Docker Desktop did not start within 3 minutes."; exit 1; }
fi
say "[1/6] Docker Desktop running"

# 2. machine container
state="$(docker inspect -f '{{.State.Status}}' "$M" 2>/dev/null || true)"
if [ -z "$state" ]; then
  say "[2/6] The Linux machine '$M' does not exist -- create it with scripts/release/linux_stage_docker.sh."; exit 1
fi
if [ "$state" != running ]; then
  say "[2/6] Starting the Linux machine ($state)..."
  docker start "$M" >/dev/null || { say "      docker start $M failed."; exit 1; }
  sleep 2
fi
say "[2/6] Linux machine running"
REL="$(docker exec -u client "$M" bash -lc 'ls -d ~/database-assessment-platform-v* 2>/dev/null | sort -V | tail -1')"
[ -n "$REL" ] || { say "      no installed release in the machine -- re-stage it."; exit 1; }

# 3. memory to containers, then the machine's Docker engine
if ! docker exec "$M" docker info >/dev/null 2>&1; then
  say "[3/6] Starting Docker inside the machine..."
  docker exec -u 0 "$M" sh -c 'cd /sys/fs/cgroup 2>/dev/null || exit 0
    [ -f cgroup.controllers ] || exit 0
    mkdir -p init
    for p in $(cat cgroup.procs); do echo "$p" > init/cgroup.procs 2>/dev/null; done
    for c in $(cat cgroup.controllers); do echo "+$c" > cgroup.subtree_control 2>/dev/null; done' 
  docker exec -u 0 "$M" sh -c 'pgrep -x dockerd >/dev/null || { rm -f /var/run/docker.pid; nohup setsid dockerd >/var/log/dockerd.log 2>&1 < /dev/null & }'
  for i in $(seq 1 40); do docker exec "$M" docker info >/dev/null 2>&1 && break; sleep 3; done
  docker exec "$M" docker info >/dev/null 2>&1 || { say "      Docker did not start inside the machine:"; docker exec "$M" tail -15 /var/log/dockerd.log; exit 1; }
fi
docker exec "$M" sh -c 'grep -qw memory /sys/fs/cgroup/cgroup.subtree_control 2>/dev/null' \
  && say "[3/6] Docker inside the machine running (memory passed down)" \
  || say "[3/6] Docker inside the machine running -- WARN memory not passed down (Splunk will not start)"

# 4. platform
inner="$(docker exec "$M" sh -c 'for h in 127.0.0.1 "[::1]"; do c=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://$h:5173/" 2>/dev/null); case "$c" in 2*|3*) echo "$c"; exit 0;; esac; done; echo "${c:-000}"')"
if up "$inner"; then
  say "[4/6] Platform already running (UI answers inside the machine)"
else
  say "[4/6] Starting the platform (UI, backend, proxy) -- first start can take a few minutes..."
  docker exec -u client -w "$REL" "$M" bash -c 'export PATH=/usr/local/go/bin:/usr/local/bin:$PATH; bash scripts/runtime/manage-stack.sh full' > /tmp/dbplat-run-frontend.log 2>&1 \
    || { tail -20 /tmp/dbplat-run-frontend.log; say "      platform start failed (full log: /tmp/dbplat-run-frontend.log)"; exit 1; }
  say "      platform started"
fi

# 5. forwarder (after the platform: its port clean-up can kill the forwarder)
if docker exec "$M" sh -c 'ps -eo args | grep -q "^python3 /home/client/fwd.py"'; then
  say "[5/6] Forwarder running"
else
  docker exec "$M" test -f /home/client/fwd.py || { say "[5/6] /home/client/fwd.py missing -- re-stage the machine."; exit 1; }
  docker exec -d -u client "$M" python3 /home/client/fwd.py && say "[5/6] Forwarder started"
fi

# 6. check from the Mac
for i in $(seq 1 100); do c="$(code "$UI_URL")"; up "$c" && break; sleep 3; done
if up "$c"; then
  say "[6/6] PASS  UI: ${UI_URL}"
  say "      For Kubernetes scope press DEPLOY in the UI (restarts the existing cluster, keeps data)."
else
  say "[6/6] UI not answering on your Mac (HTTP ${c:-none})."
  say "      If your Mac runs its own copy of the platform on port 5173, stop it and run this again."
  exit 1
fi
