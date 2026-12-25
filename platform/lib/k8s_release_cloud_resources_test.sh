#!/usr/bin/env bash
# k8s_release_cloud_resources_test.sh -- runs k8s_release_cloud_resources.sh
# against a fake kubectl (no cluster needed) and checks that every case ends
# with the platform namespaces gone and nothing left locked by a finalizer.
#   bash platform/lib/k8s_release_cloud_resources_test.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="${1:-${HERE}/k8s_release_cloud_resources.sh}"
WORK="$(mktemp -d)"; trap 'rm -rf "${WORK}"' EXIT
mkdir -p "${WORK}/bin"
# Fast python: pyenv's python3 is a shim that costs about 0.5 s per call, and the fake kubectl (Python) is
# called hundreds of times. Put the real interpreter first on this test's PATH.
_py="$(python3 -c 'import sys; print(sys.executable)' 2>/dev/null)"
[[ -n "${_py}" && -x "${_py}" ]] && ln -s "${_py}" "${WORK}/bin/python3"
printf '#!/bin/sh\nexit 0\n' > "${WORK}/bin/sleep"; chmod +x "${WORK}/bin/sleep"
cat > "${WORK}/bin/kubectl" <<'FAKE'
#!/usr/bin/env python3
import sys, os, json
ST = os.environ["FAKE_ST"]
args = [a for a in sys.argv[1:] if not a.startswith("--request-timeout")]
open(os.path.join(ST,"calls.log"),"a").write(" ".join(args)+"\n")
def load():
    return json.load(open(os.path.join(ST,"state.json")))
def save(s): json.dump(s, open(os.path.join(ST,"state.json"),"w"))
s = load()
def gc(s):
    # deleting objects without finalizers vanish; operator removes finalizer if running in ns
    keep=[]
    for o in s["objs"]:
        if o["deleting"] and o["ns"] in s["operators"] and o["ns"] not in s["deleted_ns"]:
            o["fin"]=False
        if o["deleting"] and not o["fin"]: continue
        keep.append(o)
    s["objs"]=keep
    # namespace deletion: operator dies, objects get deleting; ns gone when empty
    for ns in list(s["deleted_ns"]):
        s["operators"]=[x for x in s["operators"] if x!=ns]
        for o in s["objs"]:
            if o["ns"]==ns: o["deleting"]=True
        s["objs"]=[o for o in s["objs"] if not (o["deleting"] and not o["fin"])]
        if not any(o["ns"]==ns for o in s["objs"]):
            s["ns"]=[n for n in s["ns"] if n!=ns]; s["deleted_ns"].remove(ns)
def opt(name):
    return args[args.index(name)+1] if name in args else None
a=args
if a[:2]==["config","view"]:
    jp=opt("-o") or ""
    local = os.environ.get("FAKE_CTX") == "minikube"
    if "server" in jp: print("https://192.168.49.2:8443" if local else "https://34.1.2.3")
    else: print("minikube" if local else "gke_p_europe-west1_c")
    sys.exit(0)
if a[:2]==["config","current-context"]: print("minikube" if os.environ.get("FAKE_CTX")=="minikube" else "gke_p_europe-west1_c"); sys.exit(0)
if a[:2]==["get","nodes"]: print("node1"); sys.exit(0)
if a[:2]==["get","svc"]: sys.exit(0)
if a[:2]==["get","pv"]: sys.exit(0)
if a[:1]==["api-resources"]:
    print("\n".join(["pods","persistentvolumeclaims","configmaps"]+sorted(set(s["kinds"])))); sys.exit(0)
if a[:2]==["get","ns"]:
    gc(s); save(s); print("\n".join(s["ns"])); sys.exit(0)
if a[:2]==["delete","ns"]:
    for n in a[2:]:
        if n.startswith("-"): continue
        if n in s["ns"] and n not in s["deleted_ns"]: s["deleted_ns"].append(n)
    gc(s); save(s); sys.exit(0)
if a[0]=="get" and len(a)>1:
    kind=a[1]
    if kind not in s["kinds"]: sys.stderr.write("error: the server doesn't have a resource type\n"); sys.exit(1)
    gc(s); save(s)
    if "-A" in a:
        for o in s["objs"]:
            if o["kind"]==kind: print(o["ns"], o["name"])
    else:
        ns=opt("-n"); fin_only="finalizers" in (opt("-o") or "")
        for o in s["objs"]:
            if o["kind"]==kind and o["ns"]==ns and (o["fin"] or not fin_only): print(o["name"])
    sys.exit(0)
if a[0] in ("delete","patch"):
    tgt=a[1]
    if "/" in tgt: kind,name=tgt.split("/",1)
    else: kind,name=a[1],a[2]
    ns=opt("-n")
    for o in s["objs"]:
        if o["kind"]==kind and o["name"]==name and o["ns"]==ns:
            if a[0]=="delete": o["deleting"]=True
            else: o["fin"]=False
    gc(s); save(s); sys.exit(0)
sys.stderr.write("UNHANDLED "+" ".join(a)+"\n"); sys.exit(1)
FAKE
chmod +x "${WORK}/bin/kubectl"

fails=0
TO=(); command -v timeout >/dev/null 2>&1 && TO=(timeout 120)
command -v gtimeout >/dev/null 2>&1 && TO=(gtimeout 120)
# case <name> <expected-left> <state-json> [context]
case_run() {
    local name="$1" want="$2" state="$3" ctx="${4:-gke}"
    local st; st="$(mktemp -d "${WORK}/st.XXXX")"
    echo "${state}" > "${st}/state.json"
    FAKE_ST="${st}" FAKE_CTX="${ctx}" PATH="${WORK}/bin:${PATH}" CLOUD_PROVIDER=gcp \
        ${TO[@]+"${TO[@]}"} bash "${SUT}" > "${st}/out.txt" 2>&1
    local got
    got="$(python3 -c "import json;s=json.load(open('${st}/state.json'));print(' '.join(sorted(s['ns']))+' | '+str(len(s['objs'])))")"
    if [[ "${got}" == "${want}" ]]; then
        echo "  PASS  ${name}"
    else
        echo "  FAIL  ${name}: left '${got}', want '${want}'"; sed 's/^/        /' "${st}/out.txt"
        fails=$((fails + 1))
    fi
}

obj() { printf '{"ns":"%s","kind":"%s","name":"%s","fin":true,"deleting":false}' "$1" "$2" "$3"; }
PSMDB=perconaservermongodbs.psmdb.percona.com
PXC=perconaxtradbclusters.pxc.percona.com
CNPG=clusters.postgresql.cnpg.io
SPLUNK=standalones.enterprise.splunk.com

echo "k8s_release_cloud_resources.sh"
case_run "MongoDB left deployed (GCP hang, 2026-10-21)" "default kube-system | 0" \
  "{\"ns\":[\"default\",\"kube-system\",\"mongodb\"],\"deleted_ns\":[],\"operators\":[\"mongodb\"],\"kinds\":[\"${PSMDB}\"],\"objs\":[$(obj mongodb ${PSMDB} psmdb-db)]}"
case_run "operator already gone: lock removed" "default | 0" \
  "{\"ns\":[\"default\",\"mysql\"],\"deleted_ns\":[],\"operators\":[],\"kinds\":[\"${PXC}\"],\"objs\":[$(obj mysql ${PXC} pxc-db)]}"
case_run "unknown object stuck in a namespace" "default | 0" \
  "{\"ns\":[\"default\",\"pmm\"],\"deleted_ns\":[],\"operators\":[],\"kinds\":[\"widgets.example.com\"],\"objs\":[$(obj pmm widgets.example.com w1)]}"
case_run "all databases + Splunk deployed" "default | 0" \
  "{\"ns\":[\"default\",\"mysql\",\"postgres\",\"mongodb\",\"splunk\",\"pmm\"],\"deleted_ns\":[],\"operators\":[\"mysql\",\"postgres\",\"mongodb\",\"splunk\"],\"kinds\":[\"${PXC}\",\"${CNPG}\",\"${PSMDB}\",\"${SPLUNK}\"],\"objs\":[$(obj mysql ${PXC} pxc-db),$(obj postgres ${CNPG} platform-postgres),$(obj mongodb ${PSMDB} psmdb-db),$(obj splunk ${SPLUNK} s1)]}"
case_run "nothing deployed" "default kube-system | 0" \
  "{\"ns\":[\"default\",\"kube-system\"],\"deleted_ns\":[],\"operators\":[],\"kinds\":[],\"objs\":[]}"
case_run "local cluster is never touched" "default mysql | 1" \
  "{\"ns\":[\"default\",\"mysql\"],\"deleted_ns\":[],\"operators\":[\"mysql\"],\"kinds\":[\"${PXC}\"],\"objs\":[$(obj mysql ${PXC} pxc-db)]}" minikube

(( fails == 0 )) && echo "ALL PASS" || { echo "${fails} FAILED"; exit 1; }
