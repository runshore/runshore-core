#!/usr/bin/env bash
###############################################################################
# fix_gke_stuck_destroy.sh
# GCP DESTROY: "gcloud container clusters delete ... INTERNAL: Failed to delete
# cluster" -- cluster status ERROR, node pool stuck STOPPING (a node had died).
# destroy_gke.sh tried the delete once and gave up, leaving billing machines.
# Now STEP 3 recovers by itself:
#   1. delete the cluster (2 tries)
#   2. still there -> delete each node pool; then delete the node machines
#      (the managed instance groups behind the pools) -- that stops the billing
#   3. delete the cluster again (3 tries, 60s apart)
#   4. still there -> clear message: what is left, what still bills, next step
# Checks: bash -n, self-test with a stand-in gcloud (clean delete, stuck pool
# recovered, permanently stuck). Idempotent. Output -> clipboard.
###############################################################################
set -uo pipefail
REPO="${DBPLAT_REPO:-${HOME}/platforrm-db-ob-release_v1}"
F="platform/cloud/gcp/gke/destroy/destroy_gke.sh"
T="docs/troubleshooting.md"
LOG="$(mktemp -t fix_gke_destroy.XXXXXX)"

main() {
    echo "== GCP DESTROY recovers a stuck GKE cluster (node pool STOPPING / cluster ERROR) =="
    cd "${REPO}" || { echo "[FAIL] repo not found: ${REPO}"; return 1; }
    if ! grep -q '^delete_gke_cluster()' "${F}" && ! git diff --quiet -- "${F}" "${T}"; then
        echo "[FAIL] uncommitted changes in ${F} or ${T} -- not changed"; return 1; fi
    local b1 b2; b1="$(mktemp)"; b2="$(mktemp)"; cp -p "${F}" "${b1}"; cp -p "${T}" "${b2}"
    restore() { cp -p "${b1}" "${F}"; cp -p "${b2}" "${T}"; echo "[RESTORED] nothing changed"; }

    python3 - "${F}" <<'PY' || { restore; return 1; }
import sys
p = sys.argv[1]; s = open(p).read()
if "\ndelete_gke_cluster() {" in s:
    print("[SKIP] %s: already recovers stuck clusters" % p); sys.exit(0)
old = ('        if gcloud container clusters describe "${CLUSTER_NAME}" --region "${REGION}" >/dev/null 2>&1; then\n'
       '            gcloud container clusters delete "${CLUSTER_NAME}" --region "${REGION}" --quiet\n'
       '            echo "[OK] Cluster deleted"\n'
       '        else\n'
       '            echo "[OK] Cluster already gone"\n'
       '        fi\n')
if s.count(old) != 1:
    sys.exit("[FAIL] %s: cluster delete block not found once -- not changed" % p)
new = '        delete_gke_cluster "${CLUSTER_NAME}" "${REGION}" || exit 1\n'
fn = r'''# Delete the GKE cluster; recover when GKE refuses ("INTERNAL: Failed to delete
# cluster" -- e.g. a node died and the node pool is stuck STOPPING): delete the
# node pools, then the node machines behind them (that stops the billing), then
# retry. Waits are ${GKE_DELETE_WAIT:-60}s.
delete_gke_cluster() {
    local name="$1" region="$2" i pool url zone mig
    exists() { gcloud container clusters describe "${name}" --region "${region}" >/dev/null 2>&1; }
    if ! exists; then echo "[OK] Cluster already gone"; return 0; fi
    for i in 1 2; do
        gcloud container clusters delete "${name}" --region "${region}" --quiet && { echo "[OK] Cluster deleted"; return 0; }
        exists || { echo "[OK] Cluster deleted"; return 0; }
        echo "[WARN] GKE refused the delete (try ${i}/2)"
    done
    echo "[INFO] Cluster status: $(gcloud container clusters describe "${name}" --region "${region}" --format='value(status)' 2>/dev/null)"
    echo "[STEP 3b] Recover: delete the node pools, then the node machines behind them"
    for pool in $(gcloud container node-pools list --cluster "${name}" --region "${region}" --format='value(name)' 2>/dev/null); do
        for url in $(gcloud container node-pools describe "${pool}" --cluster "${name}" --region "${region}" \
                       --format='value(instanceGroupUrls)' 2>/dev/null | tr ';,' '  '); do
            zone="$(printf '%s' "${url}" | sed -n 's#.*/zones/\([^/]*\)/.*#\1#p')"
            mig="${url##*/}"
            [[ -n "${zone}" && -n "${mig}" ]] || continue
            echo "[INFO] node machines: ${mig} (${zone})"
            gcloud compute instance-groups managed delete "${mig}" --zone "${zone}" --quiet >/dev/null 2>&1 \
                && echo "[OK] deleted node machines ${mig}" || echo "[WARN] could not delete ${mig} (may already be gone)"
        done
        gcloud container node-pools delete "${pool}" --cluster "${name}" --region "${region}" --quiet >/dev/null 2>&1 \
            && echo "[OK] node pool ${pool} deleted" || echo "[WARN] node pool ${pool} delete refused -- continuing"
    done
    for i in 1 2 3; do
        sleep "${GKE_DELETE_WAIT:-60}"
        gcloud container clusters delete "${name}" --region "${region}" --quiet >/dev/null 2>&1 && { echo "[OK] Cluster deleted (after recovery)"; return 0; }
        exists || { echo "[OK] Cluster deleted (after recovery)"; return 0; }
        echo "[WARN] cluster delete still refused (retry ${i}/3)"
    done
    echo "[ERROR] GKE still refuses to delete ${name} (status: $(gcloud container clusters describe "${name}" --region "${region}" --format='value(status)' 2>/dev/null))."
    echo "        Node machines left: $(gcloud compute instances list --filter="name~^gke-" --format='value(name)' 2>/dev/null | wc -l | tr -d ' ') (0 = compute billing stopped)."
    echo "        Press DESTROY again in 15-30 min; if it persists it is a Google-side fault -- Google Cloud support can remove the cluster."
    return 1
}

'''
anchor = '# Default platform naming fallback'
if s.count(anchor) != 1:
    sys.exit("[FAIL] %s: insertion point not found -- not changed" % p)
s = s.replace(anchor, fn + anchor).replace(old, new)
open(p, "w").write(s); print("[OK] %s: STEP 3 recovers a stuck cluster (node pools -> node machines -> retry)" % p)
PY

    if grep -q 'INTERNAL: Failed to delete cluster' "${T}"; then echo "[SKIP] ${T}: entry exists"; else
        cat >> "${T}" <<'DOC'

### GCP DESTROY: "gcloud container clusters delete ... INTERNAL: Failed to delete cluster"
**Why:** a node died, the node pool got stuck in STOPPING and the cluster went to ERROR; GKE then
refuses the cluster delete, and DESTROY used to give up after one try. **Now:** DESTROY retries,
deletes the node pools and the node machines behind them (which stops the billing), then deletes
the cluster again (3 tries, 60s apart). If GKE still refuses, it says what is left; press DESTROY
again later -- a cluster that stays in ERROR with nothing running is a Google-side fault for support.
DOC
        echo "[OK] ${T}: troubleshooting entry added"
    fi

    echo "-- checking"
    bash -n "${F}" || { echo "[FAIL] bash -n"; restore; return 1; }; echo "[OK] bash -n destroy_gke.sh"
    selftest || { restore; return 1; }

    git --no-pager diff --stat -- "${F}" "${T}"
    if git diff --quiet -- "${F}" "${T}"; then echo "[OK] already committed"; else
        local ans=""
        read -r -p "Commit this? [y/N] (Type y and Enter. Do not paste other commands while this waits.) " ans </dev/tty || ans=""
        if [[ "${ans}" =~ ^[Yy]$ ]]; then
            git add -- "${F}" "${T}"
            git commit -q -F - <<'MSG'
GCP DESTROY recovers a stuck GKE cluster (INTERNAL: Failed to delete cluster)

A dead node left the node pool STOPPING and the cluster in ERROR; destroy gave up
after one delete. Now: retry, delete node pools and their managed instance
groups (stops billing), retry the cluster delete, clear message if GKE still
refuses. Troubleshooting entry.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01VcfduKZzp9pkAgs8hjnvbW
MSG
            echo "[OK] committed: $(git log -1 --format='%h %s')"
        fi
    fi
    echo
    echo "Next: press DESTROY on GCP."
}

# Run the new function with a stand-in gcloud in three situations.
selftest() {
    local t; t="$(mktemp -d)"; mkdir -p "${t}/bin"; local bad=0 fn out
    fn="$(sed -n '/^delete_gke_cluster() {/,/^}/p' "${F}")"
    cat > "${t}/bin/gcloud" <<'S'
#!/usr/bin/env bash
echo "$*" >> "${ST}/calls"
case "$*" in
 "container clusters describe"*"--format=value(status)") echo ERROR;;
 "container clusters describe"*) [[ ! -f "${ST}/gone" ]];;
 "container clusters delete"*) n=$(( $(cat "${ST}/del" 2>/dev/null || echo 0) + 1 )); echo $n > "${ST}/del"
    if [[ "${MODE}" == clean || ( "${MODE}" == stuck && -f "${ST}/mig_gone" ) ]]; then touch "${ST}/gone"; exit 0; fi
    echo "ERROR: INTERNAL Failed to delete cluster" >&2; exit 1;;
 "container node-pools list"*) echo pool-a;;
 "container node-pools describe"*) echo "https://www.googleapis.com/compute/v1/projects/p/zones/europe-west2-a/instanceGroupManagers/gke-x-grp";;
 "compute instance-groups managed delete gke-x-grp --zone europe-west2-a"*) touch "${ST}/mig_gone";;
 "container node-pools delete"*) exit 1;;
 "compute instances list"*) [[ -f "${ST}/mig_gone" ]] || echo gke-x-node;;
esac
S
    chmod +x "${t}/bin/gcloud"
    run() { rm -rf "${t}/st"; mkdir -p "${t}/st"; PATH="${t}/bin:${PATH}" ST="${t}/st" MODE="$1" GKE_DELETE_WAIT=0 \
            bash -c "set -Eeuo pipefail; ${fn}
delete_gke_cluster c europe-west2" 2>&1; }
    out="$(run clean)" && grep -q "^\[OK\] Cluster deleted$" <<<"${out}" && ! grep -q "node-pools" "${t}/st/calls" \
        && echo "[OK] self-test: healthy cluster -> deleted on first try" || { echo "[FAIL] clean"; echo "${out}"; bad=1; }
    out="$(run stuck)" && grep -q "deleted node machines gke-x-grp" <<<"${out}" && grep -q "Cluster deleted (after recovery)" <<<"${out}" \
        && echo "[OK] self-test: stuck node pool -> node machines deleted -> cluster deleted" || { echo "[FAIL] stuck"; echo "${out}"; bad=1; }
    if out="$(run broken)"; then echo "[FAIL] broken: should fail"; bad=1
    else grep -q "GKE still refuses" <<<"${out}" && echo "[OK] self-test: permanently stuck -> clear [ERROR], DESTROY fails" || { echo "[FAIL] broken msg"; echo "${out}"; bad=1; }; fi
    rm -rf "${t}"; return ${bad}
}

main 2>&1 | tee "${LOG}"
rc=${PIPESTATUS[0]}
command -v pbcopy >/dev/null 2>&1 && pbcopy < "${LOG}" && echo "(output copied to clipboard)"
exit "${rc}"
