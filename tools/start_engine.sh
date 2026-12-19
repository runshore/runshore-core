cd ~/platforrm-db-ob-release_v1

echo "=== RELEASE BACKEND ==="
pwd

cd ui/backend
go build -o /tmp/platform-db-ob-release-backend .

echo
echo "=== STARTING RELEASE BACKEND ==="
nohup /tmp/platform-db-ob-release-backend \
  > ~/platforrm-db-ob-release_v1/runtime-release-backend.log 2>&1 &

BACKEND_PID=$!
echo "PID=$BACKEND_PID"

sleep 2

echo
echo "=== BACKEND HEALTH ==="
curl -sS -i http://localhost:8080/health

echo
echo "=== BACKEND PROCESS ==="
ps -p "$BACKEND_PID" -o pid,command=

echo
echo "=== PORT 8080 ==="
lsof -nP -iTCP:8080 -sTCP:LISTEN



cd ~/platforrm-db-ob-release_v1/ui/frontend

nohup npm run dev -- --host 127.0.0.1 \
  > ~/platforrm-db-ob-release_v1/runtime-release-frontend.log 2>&1 &

VITE_PID=$!
echo "VITE PID=$VITE_PID"

sleep 2

echo
echo "=== VITE PORT ==="
lsof -nP -iTCP:5173 -sTCP:LISTEN

echo
echo "=== VITE PROCESS CWD ==="
lsof -a -p "$VITE_PID" -d cwd



cd ~/platforrm-db-ob-release_v1/ui/frontend

nohup node src/server/proxy.js \
  > ~/platforrm-db-ob-release_v1/runtime-release-proxy.log 2>&1 </dev/null &

PROXY_PID=$!
echo "PROXY PID=$PROXY_PID"

sleep 2

echo
echo "=== PROXY PROCESS ==="
ps -p "$PROXY_PID" -o pid,stat,command=

echo
echo "=== PROXY CWD ==="
lsof -a -p "$PROXY_PID" -d cwd

echo
echo "=== PORT 9999 ==="
lsof -nP -iTCP:9999 -sTCP:LISTEN

echo
echo "=== PROXY LOG ==="
tail -30 ~/platforrm-db-ob-release_v1/runtime-release-proxy.log

