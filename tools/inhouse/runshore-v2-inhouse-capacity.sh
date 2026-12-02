#!/usr/bin/env bash
# =============================================================================
# runshore-v2-inhouse-capacity.sh   (Inhouse guards: measure before setting limits)
# RUN ON: Mac. READ-ONLY: changes nothing, stops nothing, prints no secrets.
# Reports: the Mac (RAM, CPUs, free memory), the Lima VM(s), the minikube node (capacity,
# allocatable, requested, really used, disk), memory requested/limited/used per namespace and per
# pod, and the headroom left for Inhouse copies. Output: logs/inhouse-capacity/<time>.log (+ clipboard).
# =============================================================================
set -Euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; OUT="$REPO/logs/inhouse-capacity"; mkdir -p "$OUT"; LOG="$OUT/capacity-$TS.log"
exec > >(tee "$LOG") 2>&1
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
run() { echo "+ $*"; "$@" 2>&1 | sed 's/^/    /'; }
step() { echo; echo "=== $* ==="; }

step "1. Mac"
echo "+ sysctl -n hw.memsize hw.ncpu; vm_stat; memory_pressure -Q"
python3 - "$(sysctl -n hw.memsize)" "$(sysctl -n hw.ncpu)" "$(vm_stat)" <<'PY'
import re, sys
mem, cpu, vm = int(sys.argv[1]), sys.argv[2], sys.argv[3]
ps = int(re.search(r"page size of (\d+)", vm).group(1))
g = lambda k: int(re.search(k + r":\s+(\d+)", vm).group(1)) * ps if re.search(k + r":\s+(\d+)", vm) else 0
free = g("Pages free") + g("Pages speculative"); inact = g("Pages inactive"); comp = g("Pages occupied by compressor")
G = 1024 ** 3
print(f"    RAM {mem/G:.0f} GiB, {cpu} CPUs; free {free/G:.1f} GiB, inactive (reclaimable) {inact/G:.1f} GiB, compressed {comp/G:.1f} GiB")
PY
memory_pressure -Q 2>/dev/null | sed 's/^/    /' || true

step "2. Lima VM(s) and minikube"
command -v limactl >/dev/null && run limactl list || echo "    limactl not found"
command -v minikube >/dev/null && run minikube profile list || echo "    minikube not found"
run kubectl config current-context

step "3. Node capacity and real use"
echo "+ kubectl get nodes -o json; kubectl get --raw /api/v1/nodes/<node>/proxy/stats/summary"
kubectl get nodes -o json > "$TMP/nodes.json"
for n in $(python3 -c 'import json,sys; [print(i["metadata"]["name"]) for i in json.load(open(sys.argv[1]))["items"]]' "$TMP/nodes.json"); do
  kubectl get --raw "/api/v1/nodes/$n/proxy/stats/summary" > "$TMP/summary-$n.json" 2>/dev/null || echo '{}' > "$TMP/summary-$n.json"
done
echo "+ kubectl get pods -A -o json; kubectl top pods -A --no-headers"
kubectl get pods -A -o json > "$TMP/pods.json"
kubectl top pods -A --no-headers > "$TMP/top.txt" 2>/dev/null || : > "$TMP/top.txt"
kubectl get pvc -A --no-headers > "$TMP/pvc.txt" 2>/dev/null || : > "$TMP/pvc.txt"

python3 - "$TMP" <<'PY'
import json, glob, os, re, sys
T = sys.argv[1]
def q(v):  # Kubernetes quantity -> bytes (memory) or millicores (cpu, when it ends in m or is plain)
    if v is None or v == "": return 0
    v = str(v); m = re.match(r"^([0-9.]+)([A-Za-z]*)$", v)
    if not m: return 0
    n, u = float(m.group(1)), m.group(2)
    f = {"Ki":2**10,"Mi":2**20,"Gi":2**30,"Ti":2**40,"K":1e3,"k":1e3,"M":1e6,"G":1e9,"T":1e12,"":1,"m":1}[u] if u in ("Ki","Mi","Gi","Ti","K","k","M","G","T","","m") else 1
    return n * f
def cpu(v):
    v = str(v or "0")
    return float(v[:-1]) if v.endswith("m") else float(v) * 1000
G = 2**30; Mi = 2**20
nodes = json.load(open(os.path.join(T, "nodes.json")))["items"]
pods = json.load(open(os.path.join(T, "pods.json")))["items"]
use = {}
for line in open(os.path.join(T, "top.txt")):
    p = line.split()
    if len(p) >= 4: use[(p[0], p[1])] = (cpu(p[2]), q(p[3]))
ns = {}; rows = []
req_mem_total = req_cpu_total = 0
for p in pods:
    if p["status"].get("phase") not in ("Running", "Pending"): continue
    n, name = p["metadata"]["namespace"], p["metadata"]["name"]
    rm = lm = rc = 0
    for c in p["spec"].get("containers", []):
        r = c.get("resources", {})
        rm += q(r.get("requests", {}).get("memory")); lm += q(r.get("limits", {}).get("memory")); rc += cpu(r.get("requests", {}).get("cpu"))
    u = use.get((n, name), (0, 0))
    d = ns.setdefault(n, [0, 0, 0, 0, 0]); d[0] += 1; d[1] += rm; d[2] += lm; d[3] += u[1]; d[4] += rc
    req_mem_total += rm; req_cpu_total += rc
    rows.append((u[1], n, name, rm, lm))
for nd in nodes:
    name = nd["metadata"]["name"]; cap, al = nd["status"]["capacity"], nd["status"]["allocatable"]
    s = json.load(open(os.path.join(T, f"summary-{name}.json"))).get("node", {})
    mem, fs = s.get("memory", {}), s.get("fs", {})
    print(f"    node {name}: capacity {q(cap['memory'])/G:.1f} GiB / {cap['cpu']} CPU; allocatable {q(al['memory'])/G:.1f} GiB / {al['cpu']} CPU")
    if mem: print(f"    really used (working set) {mem.get('workingSetBytes',0)/G:.1f} GiB; available {mem.get('availableBytes',0)/G:.1f} GiB")
    if fs: print(f"    disk: {fs.get('usedBytes',0)/G:.1f} GiB used of {fs.get('capacityBytes',0)/G:.1f} GiB ({fs.get('availableBytes',0)/G:.1f} GiB free)")
    alm = q(al["memory"]); alc = cpu(al["cpu"])
    print(f"    requested by pods: {req_mem_total/G:.1f} GiB memory ({100*req_mem_total/alm:.0f}% of allocatable), {req_cpu_total/1000:.2f} CPU ({100*req_cpu_total/alc:.0f}%)")
print()
print(f"    {'NAMESPACE':<22}{'PODS':>5}{'REQ MiB':>10}{'LIMIT MiB':>11}{'USED MiB':>10}{'REQ CPU m':>11}")
for n, d in sorted(ns.items(), key=lambda x: -x[1][3]):
    print(f"    {n:<22}{d[0]:>5}{d[1]/Mi:>10.0f}{d[2]/Mi:>11.0f}{d[3]/Mi:>10.0f}{d[4]:>11.0f}")
t = [sum(d[i] for d in ns.values()) for i in range(5)]
print(f"    {'TOTAL':<22}{t[0]:>5}{t[1]/Mi:>10.0f}{t[2]/Mi:>11.0f}{t[3]/Mi:>10.0f}{t[4]:>11.0f}")
print()
print("    Top 12 pods by memory really used:")
print(f"    {'USED MiB':>9}{'REQ MiB':>9}{'LIMIT MiB':>10}  NAMESPACE/POD")
for u, n, name, rm, lm in sorted(rows, reverse=True)[:12]:
    print(f"    {u/Mi:>9.0f}{rm/Mi:>9.0f}{lm/Mi:>10.0f}  {n}/{name}")
if nodes:
    s = json.load(open(os.path.join(T, f"summary-{nodes[0]['metadata']['name']}.json"))).get("node", {})
    avail = s.get("memory", {}).get("availableBytes", 0)
    alm = q(nodes[0]["status"]["allocatable"]["memory"])
    print()
    print("    HEADROOM for Inhouse copies:")
    print(f"      by requests (what the scheduler sees): {(alm-req_mem_total)/G:.1f} GiB")
    if avail: print(f"      by real use (what the node has free):  {avail/G:.1f} GiB  -> keeping 2 GiB spare: room for about {max(0,(avail-2*G)/(1*G)):.0f} copies at ~1 GiB each")
PY

step "4. Persistent volumes (storage claimed)"
echo "+ kubectl get pvc -A"
sed 's/^/    /' "$TMP/pvc.txt"; [ -s "$TMP/pvc.txt" ] || echo "    none"

echo; echo "Read-only: nothing was changed. Output: $LOG"
pbcopy < "$LOG"; echo "(Output copied to clipboard.)"
