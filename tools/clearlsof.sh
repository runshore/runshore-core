cd ~/platform-orchestration-next

echo "===== CURRENT UI STACK ====="
for PORT in 5173 9999 8080
do
    echo
    echo "Port ${PORT}:"
    lsof -nP -iTCP:${PORT} -sTCP:LISTEN || true
done

echo
echo "===== STOPPING UI STACK ====="

for PORT in 5173 9999 8080
do
    PID="$(lsof -tiTCP:${PORT} -sTCP:LISTEN || true)"

    if [ -n "${PID}" ]; then
        echo "Stopping PID ${PID} on port ${PORT}"
        kill ${PID} 2>/dev/null || true
    else
        echo "Nothing listening on port ${PORT}"
    fi
done

sleep 2

echo
echo "===== VERIFY PORTS ARE FREE ====="

for PORT in 5173 9999 8080
do
    if lsof -tiTCP:${PORT} -sTCP:LISTEN >/dev/null 2>&1
    then
        echo "[FAIL] Port ${PORT} is still occupied"
        lsof -nP -iTCP:${PORT} -sTCP:LISTEN
    else
        echo "[PASS] Port ${PORT} is free"
    fi
done
