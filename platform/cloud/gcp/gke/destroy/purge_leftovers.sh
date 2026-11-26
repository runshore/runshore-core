#!/usr/bin/env bash
###############################################################################
# purge_leftovers.sh -- last step of the GCP destroy (called by destroy_gke.sh).
#
# After the cluster/subnet/network are gone, removes EVERYTHING else in the
# project that keeps billing, whatever its name, then re-checks and FAILS the
# destroy if anything is left:
#   other GKE clusters, VMs (incl. the dbplat-demo host), load balancers left
#   by Kubernetes LoadBalancer services (forwarding rules + target pools),
#   reserved static IPs, unattached disks (incl. PVC disks), snapshots,
#   custom images, Cloud SQL, Artifact Registry, storage buckets.
# Never deleted:
#   - buckets holding Terraform state (any backend "gcs" bucket in platform/)
#   - anything labelled keep=true
#   - the VM this script is running on (when destroying FROM the demo host)
# Options (environment):
#   KEEP_BACKUPS=1  keep buckets with "backup" in the name
#   KEEP_IMAGES=1   keep Artifact Registry repositories
###############################################################################
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
export CLOUDSDK_CORE_DISABLE_PROMPTS=1
PROJECT="${GCP_PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}"
[[ -n "${PROJECT}" && "${PROJECT}" != "(unset)" ]] || { echo "[ERROR] GCP project unavailable"; exit 1; }
P=(--project "${PROJECT}" --quiet)
ERRF="$(mktemp)"; trap 'rm -f "${ERRF}"' EXIT
FAILED=0

# The VM we are running on, if any (destroying from the demo host must not
# delete the demo host mid-run).
SELF="$(curl -s --max-time 1 -H 'Metadata-Flavor: Google' \
    http://metadata.google.internal/computeMetadata/v1/instance/name 2>/dev/null || true)"
[[ "${SELF}" =~ ^[a-z0-9-]+$ ]] || SELF=""

# Terraform state buckets: never delete (it would orphan Terraform). Only
# real GCS backends count: backend "gcs" blocks in platform/, *.tfbackend
# files, and the backend each initialised .terraform directory records.
TF_BUCKETS="$(python3 - "${REPO_ROOT}/platform" <<'PYB'
import json, os, re, sys
out = set()
for root, dirs, files in os.walk(sys.argv[1]):
    for f in files:
        path = os.path.join(root, f)
        if f == "terraform.tfstate" and os.path.basename(root) == ".terraform":
            try:
                be = json.load(open(path)).get("backend") or {}
                if be.get("type") == "gcs" and (be.get("config") or {}).get("bucket"):
                    out.add(be["config"]["bucket"])
            except Exception:
                pass
            continue
        if "/.terraform" in root or not f.endswith((".tf", ".tfbackend")):
            continue
        try:
            text = open(path, errors="ignore").read()
        except Exception:
            continue
        blocks = re.findall(r'backend\s+"gcs"\s*\{([^}]*)\}', text) if f.endswith(".tf") else ([text] if "gcs" in root.lower() or "gcp" in root.lower() else [])
        for blk in blocks:
            out.update(m for m in re.findall(r'bucket\s*=\s*"([^"$]+)"', blk))
print("\n".join(sorted(out)))
PYB
)"
is_tf_bucket() { grep -qxF "$1" <<<"${TF_BUCKETS}"; }

run() {  # run DESCRIPTION gcloud-args...
    local what="$1"; shift
    if gcloud "$@" "${P[@]}" >/dev/null 2>"${ERRF}"; then
        echo "  [OK] deleted ${what}"
    else
        if grep -qiE 'not found|was not found|404' "${ERRF}"; then echo "  [OK] ${what} already gone"
        else echo "  [FAIL] ${what}: $(grep -v '^$' "${ERRF}" | head -1)"; FAILED=1; fi
    fi
}
LISTERR="$(mktemp)"; trap 'rm -f "${ERRF}" "${LISTERR}"' EXIT
list() {  # list gcloud-args...  (empty if the API is not enabled; other errors are recorded)
    local e; e="$(mktemp)"
    if ! gcloud "$@" --project "${PROJECT}" 2>"$e"; then
        grep -qiE 'not enabled|has not been used|SERVICE_DISABLED' "$e" || { echo "gcloud $1 $2 $3: $(grep -v '^$' "$e" | head -1)" >>"${LISTERR}"; }
    fi
    rm -f "$e"
}

ar_repos() {  # Artifact Registry: "<short name><TAB><location>" per line (JSON keeps the full path)
    list artifacts repositories list --format=json | python3 -c '
import json, sys
try: data = json.load(sys.stdin)
except Exception: data = []
for r in data:
    if (r.get("labels") or {}).get("keep") == "true": continue
    parts = (r.get("name") or "").split("/")
    if "locations" in parts and "repositories" in parts:
        print(parts[parts.index("repositories") + 1] + "\t" + parts[parts.index("locations") + 1])
'
}
echo
echo "[STEP] Remove every remaining cost-bearing resource in ${PROJECT}"
[[ -n "${SELF}" ]] && echo "  [INFO] running on VM ${SELF} -- it will be kept"
[[ -n "${TF_BUCKETS}" ]] && echo "  [INFO] Terraform state bucket(s) kept: $(echo ${TF_BUCKETS})"

while IFS=$'\t' read -r n loc; do [[ -n "$n" ]] && run "GKE cluster ${n}" container clusters delete "$n" --location "$loc"
done <<<"$(list container clusters list --filter='-resourceLabels.keep=true' --format='value(name,location)')"

while IFS=$'\t' read -r n z; do
    [[ -n "$n" ]] || continue
    if [[ "$n" == "${SELF}" ]]; then echo "  [KEEP] VM ${n} (this script is running on it)"; continue; fi
    run "VM ${n}" compute instances delete "$n" --zone "$z" --delete-disks=all
done <<<"$(list compute instances list --filter='-labels.keep=true' --format='value(name,zone.basename())')"

while IFS=$'\t' read -r n r; do
    [[ -n "$n" ]] || continue
    if [[ -n "$r" ]]; then run "load balancer rule ${n}" compute forwarding-rules delete "$n" --region "$r"
    else run "load balancer rule ${n}" compute forwarding-rules delete "$n" --global; fi
done <<<"$(list compute forwarding-rules list --filter='-labels.keep=true' --format='value(name,region.basename())')"

while IFS=$'\t' read -r n r; do [[ -n "$n" ]] && run "target pool ${n}" compute target-pools delete "$n" --region "$r"
done <<<"$(list compute target-pools list --format='value(name,region.basename())')"

while IFS=$'\t' read -r n r; do
    [[ -n "$n" ]] || continue
    if [[ -n "$r" ]]; then run "static IP ${n}" compute addresses delete "$n" --region "$r"
    else run "static IP ${n}" compute addresses delete "$n" --global; fi
done <<<"$(list compute addresses list --filter='-labels.keep=true' --format='value(name,region.basename())')"

while IFS=$'\t' read -r n loc users; do
    [[ -n "$n" ]] || continue
    if [[ -n "${users}" ]]; then echo "  [KEEP] disk ${n} (attached to ${users##*/})"; continue; fi
    if [[ "$loc" =~ -[a-z]$ ]]; then run "disk ${n}" compute disks delete "$n" --zone "$loc"
    else run "disk ${n}" compute disks delete "$n" --region "$loc"; fi
done <<<"$(list compute disks list --filter='-labels.keep=true' --format='value(name,location().basename(),users.list())')"

while read -r n; do [[ -n "$n" ]] && run "snapshot ${n}" compute snapshots delete "$n"
done <<<"$(list compute snapshots list --filter='-labels.keep=true' --format='value(name)')"

while read -r n; do [[ -n "$n" ]] && run "image ${n}" compute images delete "$n"
done <<<"$(list compute images list --no-standard-images --filter='-labels.keep=true' --format='value(name)')"

while read -r n; do [[ -n "$n" ]] && run "Cloud SQL ${n}" sql instances delete "$n"
done <<<"$(list sql instances list --filter='-settings.userLabels.keep=true' --format='value(name)')"

if [[ "${KEEP_IMAGES:-0}" == "1" ]]; then
    echo "  [KEEP] Artifact Registry (KEEP_IMAGES=1)"
else
    while IFS=$'\t' read -r n loc; do
        [[ -n "$n" ]] && run "Artifact Registry ${n}" artifacts repositories delete "$n" --location "$loc"
    done <<<"$(ar_repos)"
fi

while read -r b; do
    [[ -n "$b" ]] || continue
    if is_tf_bucket "$b"; then echo "  [KEEP] bucket ${b} (Terraform state)"; continue; fi
    if [[ "${KEEP_BACKUPS:-0}" == "1" && "$b" == *backup* ]]; then echo "  [KEEP] bucket ${b} (KEEP_BACKUPS=1)"; continue; fi
    run "bucket ${b}" storage rm --recursive "gs://${b}"
done <<<"$(list storage buckets list --filter='-labels.keep=true' --format='value(name)')"

echo
echo "[STEP] Verify nothing cost-bearing remains"
LEFT=""
add() { [[ -n "$2" ]] && LEFT+="$(sed "s/^/  $1: /" <<<"$2")"$'\n'; }
K="-labels.keep=true"
add "GKE cluster"   "$(list container clusters list --filter='-resourceLabels.keep=true' --format='value(name)')"
add "VM"            "$(list compute instances list --filter="$K" --format='value(name)' | grep -vxF "${SELF:-//}")"
add "load balancer" "$(list compute forwarding-rules list --filter="$K" --format='value(name)')"
add "static IP"     "$(list compute addresses list --filter="$K" --format='value(name)')"
add "disk"          "$(list compute disks list --filter="-users:* AND $K" --format='value(name)')"
add "snapshot"      "$(list compute snapshots list --filter="$K" --format='value(name)')"
add "image"         "$(list compute images list --no-standard-images --filter="$K" --format='value(name)')"
add "Cloud SQL"     "$(list sql instances list --filter='-settings.userLabels.keep=true' --format='value(name)')"
[[ "${KEEP_IMAGES:-0}" == "1" ]] || add "Artifact Registry" "$(ar_repos | cut -f1)"
add "bucket"        "$(list storage buckets list --filter="$K" --format='value(name)' | while read -r b; do
    is_tf_bucket "$b" && continue; [[ "${KEEP_BACKUPS:-0}" == "1" && "$b" == *backup* ]] && continue; echo "$b"; done)"

if [[ -s "${LISTERR}" ]]; then
    echo "[FAIL] could not check everything -- cannot prove the project is clean:"; sed 's/^/  /' "${LISTERR}"
    exit 1
fi
if [[ -n "${LEFT}" ]]; then
    echo "[FAIL] still in the project (still billing):"; printf '%s' "${LEFT}"
    echo "       (labelled keep=true items are skipped on purpose; anything else above failed to delete)"
    exit 1
fi
[[ ${FAILED} -eq 0 ]] || { echo "[FAIL] some deletions failed (see above)"; exit 1; }
echo "[OK] GCP project ${PROJECT} is clean: nothing left that bills while idle"
