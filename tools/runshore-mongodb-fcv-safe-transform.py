#!/usr/bin/env python3
"""RunShore MongoDB: profiler only after FCV exists on every member (fixes fassert 40652). Idempotent.
Usage: runshore-mongodb-fcv-safe-transform.py <repo root>"""
import os, re, sys
R = sys.argv[1]; MARK = "runshore-fcv-safe-profiling"
def rd(p): return open(os.path.join(R, p), encoding="utf-8").read()
def wr(p, s):
    open(os.path.join(R, p), "w", encoding="utf-8").write(s); print(f"  changed {p}")
def fail(m): print(f"  FAIL: {m}"); sys.exit(2)

# 1. values.yaml: no profiler at first start
p = "db-platform/mongodb/manifests/values.yaml"; s = rd(p)
old = """      # dbplat-mongodb-qan: profiler for PMM Query Analytics, 1 in 100 operations
      operationProfiling:
        mode: all
        slowOpThresholdMs: 200
        rateLimit: 100
"""
new = """      # runshore-fcv-safe-profiling: no profiler at first start. deploy_cluster.sh STEP 11 adds
      # manifests/values-profiling.yaml once every member has its FCV document. A profiler write
      # before FCV exists (admin.system.profile) makes mongod abort on restart: fassert 40652.
"""
if MARK in s: print(f"  ok {p} (already done)")
elif s.count(old) == 1: wr(p, s.replace(old, new))
else: fail(f"{p}: profiler block not found as expected")

# 2. values-profiling.yaml
p = "db-platform/mongodb/manifests/values-profiling.yaml"
want = """# runshore-fcv-safe-profiling: applied by deploy/kubernetes/deploy_cluster.sh STEP 11, only after every
# rs0 member reports its featureCompatibilityVersion. It repeats the whole rs0 configuration because Helm
# replaces the configuration string; keep the security section the same as values.yaml.
# dbplat-mongodb-qan: profiler for PMM Query Analytics, 1 in 100 operations.
replsets:
  rs0:
    configuration: |
      security:
        enableEncryption: false
      operationProfiling:
        mode: all
        slowOpThresholdMs: 200
        rateLimit: 100
"""
if os.path.exists(os.path.join(R, p)) and rd(p) == want: print(f"  ok {p} (already done)")
else: wr(p, want)

# 3. deploy_cluster.sh
p = "db-platform/mongodb/deploy/kubernetes/deploy_cluster.sh"; s = rd(p)
if MARK in s: print(f"  ok {p} (already done)")
else:
    m = re.search(r'\nif \[\[ "\$\{CLOUD_PROVIDER\}" == "aws" \]\]; then\n\n    helm upgrade --install "\$\{RELEASE\}" \\\n.*?\nfi\n(?=\necho\necho "\[STEP 6\] Discover MongoDB custom resource")', s, re.S)
    if not m: fail(f"{p}: helm block not found")
    block = m.group(0)
    n = block.count('--values "${VALUES}" \\\n')
    if n != 4: fail(f"{p}: expected 4 helm --values lines, found {n}")
    block2 = block.replace('--values "${VALUES}" \\\n', '--values "${VALUES}" \\\n        "$@" \\\n')
    body = "\n".join(("    " + l) if l.strip() else l for l in block2.strip("\n").split("\n"))
    pre = '''
# runshore-fcv-safe-profiling: mongod must never write admin.system.profile before its FCV document
# exists (set by replSetInitiate / initial sync), or it aborts on its next start (fassert 40652,
# "missing featureCompatibilityVersion document"). So a new or not-ready replica set is deployed WITHOUT
# the profiler; STEP 11 adds manifests/values-profiling.yaml once every member reports its FCV.
PROFILING_VALUES="${ROOT_DIR}/db-platform/mongodb/manifests/values-profiling.yaml"
[[ -f "${PROFILING_VALUES}" ]] || { echo "[ERROR] ${PROFILING_VALUES} missing"; exit 1; }
PROFILE_NOW=()
EXISTING_STATE="$(kubectl get psmdb -n "${NAMESPACE}" -o jsonpath='{.items[0].status.state}' 2>/dev/null || true)"
if [[ "${EXISTING_STATE}" == "ready" ]]; then
    PROFILE_NOW=(--values "${PROFILING_VALUES}")
    echo "[INFO] Existing replica set is ready: profiler kept in this release"
else
    echo "[INFO] New or not-ready replica set (state: ${EXISTING_STATE:-none}): deploying WITHOUT the profiler; STEP 11 adds it once FCV exists on every member"
fi

helm_release() {
''' + body + '''
}

helm_release ${PROFILE_NOW[@]+"${PROFILE_NOW[@]}"}
'''
    s = s.replace(block, pre, 1)
    end = '\necho\necho "[OK] MongoDB PSMDB deployment complete"'
    if s.count(end) != 1: fail(f"{p}: final OK line not found")
    step11 = r'''
echo
echo "[STEP 11] Profiler for PMM Query Analytics (only after FCV exists on every member)"
# runshore-fcv-safe-profiling
CA_SECRET="${MONGODB_CLUSTER_SECRET_NAME:-${PSMDB_NAME}-secrets}"
CA_USER="$(kubectl get secret "${CA_SECRET}" -n "${NAMESPACE}" -o jsonpath='{.data.MONGODB_CLUSTER_ADMIN_USER}' | base64 --decode)"
CA_PASS="$(kubectl get secret "${CA_SECRET}" -n "${NAMESPACE}" -o jsonpath='{.data.MONGODB_CLUSTER_ADMIN_PASSWORD}' | base64 --decode)"
[[ -n "${CA_USER}" && -n "${CA_PASS}" ]] || { echo "[ERROR] clusterAdmin login not found in Secret ${CA_SECRET}"; exit 1; }
mongo_member() {
    kubectl exec -n "${NAMESPACE}" "$1" -c mongod -- mongosh --quiet \
        --username "${CA_USER}" --password "${CA_PASS}" --authenticationDatabase admin \
        --eval "$2" 2>/dev/null | tail -1 | tr -d '\r'
}
MONGOD_PODS="$(kubectl get pods -n "${NAMESPACE}" -l app.kubernetes.io/component=mongod -o name | sed 's#.*/##' | sort)"
FCV_JS='const r=db.adminCommand({getParameter:1,featureCompatibilityVersion:1}); print((r.featureCompatibilityVersion||{}).version||"none")'
PROF_JS='const o=db.adminCommand({getCmdLineOpts:1}).parsed; print((o.operationProfiling||{}).mode||"off")'
check_fcv() {
    local pod v bad=0
    for pod in ${MONGOD_PODS}; do
        v="$(mongo_member "${pod}" "${FCV_JS}")"
        echo "  ${pod}: featureCompatibilityVersion=${v:-no answer}"
        [[ "${v}" =~ ^[0-9]+\.[0-9]+$ ]] || bad=1
    done
    return "${bad}"
}
echo "[INFO] Checking featureCompatibilityVersion on every member (clusterAdmin from Secret ${CA_SECRET}, not shown)"
check_fcv || { echo "[ERROR] A member has no FCV yet: profiler NOT enabled (it would risk fassert 40652). Re-run the deploy once the replica set is healthy."; exit 1; }
if (( ${#PROFILE_NOW[@]} == 0 )); then
    echo "+ helm upgrade --install ${RELEASE} ... --values ${PROFILING_VALUES}   (operator restarts members one at a time: SmartUpdate)"
    helm_release --values "${PROFILING_VALUES}"
fi
START_TIME="${SECONDS}"
while true; do
    ON=0
    for pod in ${MONGOD_PODS}; do
        [[ "$(mongo_member "${pod}" "${PROF_JS}")" == "all" ]] && ON=$((ON + 1))
    done
    STATE="$(kubectl get psmdb "${PSMDB_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.state}' 2>/dev/null || true)"
    if (( ON >= TARGET_SIZE )) && [[ "${STATE}" == "ready" ]]; then
        echo "[OK] Profiler mode all on ${ON}/${TARGET_SIZE} members; CR ready"
        break
    fi
    if (( SECONDS - START_TIME >= READY_TIMEOUT )); then
        echo "[ERROR] Profiler on ${ON}/${TARGET_SIZE} members after ${READY_TIMEOUT}s (CR state: ${STATE:-unknown})"
        kubectl get pods -n "${NAMESPACE}" -o wide || true
        exit 1
    fi
    echo "[INFO] Profiler on ${ON}/${TARGET_SIZE} members, CR ${STATE:-unknown}: waiting for the rolling restart"
    sleep "${POLL_INTERVAL}"
done
check_fcv || { echo "[ERROR] FCV missing after enabling the profiler"; exit 1; }
echo "[OK] FCV present and profiler on for every member"
'''
    s = s.replace(end, step11 + end, 1)
    wr(p, s)

# 4. Ask AI knowledge
p = "knowledge/troubleshooting/MONGODB.md"; s = rd(p)
if MARK in s: print(f"  ok {p} (already done)")
else:
    note = """## Known issue: mongod aborts with "missing featureCompatibilityVersion document" (fassert 40652)
<!-- runshore-fcv-safe-profiling -->
**Symptom.** Every rs0 member in CrashLoopBackOff, exit code 14. WiredTiger and journal recovery succeed, then
`featureCompatibilityVersion: unset`, "Unable to start up mongod due to missing featureCompatibilityVersion
document", fassert 40652.

**Cause (confirmed on Lima/K3s, 12 Dec 2026).** The FCV document (`admin.system.version`,
`{_id: "featureCompatibilityVersion", version: "8.0"}`) is written only by replSetInitiate on the first
member, or copied by initial sync on the others. The CR set `operationProfiling.mode: all` in the mongod
configuration, so the profiler was on from the first start and wrote `admin.system.profile` before the
replica set was initiated. A member restarted in that window (the VM was slow) then found a non-local
database without FCV and refused to start. Evidence: both data directories held only
`admin.system.profile` and `local.*`; no `local.system.replset`, no `local.oplog.rs`, no
`admin.system.version`. Same mechanism as MongoDB SERVER-31843 (data-bearing, Won't Fix) and
SERVER-107474 (arbiters, Works as Designed). Not disk corruption, not OOM, not a version bug.

**How to recognise it.** On the PV, `strings _mdb_catalog.wt` shows `admin.system.profile` but no
`local.system.replset`. Tool: `tools/runshore-mongodb-fcv-evidence.sh` (read-only).

**Fix in RunShore.** `manifests/values.yaml` has no profiler. `deploy_cluster.sh` STEP 11 checks FCV on every
member, then adds `manifests/values-profiling.yaml` (the operator restarts members one at a time) and
verifies the profiler is on and FCV is still present.

**Recovery.** If the replica set was never initiated there is no data: archive the PV folders, destroy,
redeploy. If it held data, copy the PV first and test `mongod --repair` on the copy.

"""
    i = s.find("## Related")
    s = s[:i] + note + s[i:] if i >= 0 else s + "\n" + note
    wr(p, s)
print("  transform complete")
