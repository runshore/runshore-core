#!/usr/bin/env bash
###############################################################################
# tools/check_image_digests.sh -- READ-ONLY image and Helm chart inventory
#
# Lists every container image and Helm chart RunShore uses, resolves each image
# tag to its exact digest (no image is pulled), and records which chart
# versions are pinned, installed and available. Its output is the input for
# pinning images by digest and charts by --version.
#
# Changes nothing: no repo file is edited, nothing is pulled, deployed or
# pushed, no helm repo update. Secret values are never read or printed.
#
# Sources, each skipped with a note when the tool is missing or unreachable:
#   repo files    image:, imageName:, --image, *IMAGE*=, repository+tag, FROM
#   registries    docker buildx imagetools inspect <ref>   (manifest only)
#   Helm          helm list -A, helm search repo <chart>   (local repo cache)
#   cluster       kubectl get pods -A (current context): images really running,
#                 including the ones charts pull that are not in the repo
#
# Output folder (git-ignored): runtime/repository-audit/images_<timestamp>/
#   inventory.txt     readable summary (also printed and copied to clipboard)
#   image_refs.tsv    status, owner, image, digest reference, files
#   helm_charts.tsv   script, chart, pinned version, installed, repo latest
#   running_images.tsv  namespace, pod, container, image, digest
#
# Run:  bash ~/platforrm-db-ob-release_v1/tools/check_image_digests.sh
###############################################################################
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${RUNSHORE_ROOT:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
if [[ ! -d "${ROOT}/db-platform" || ! -d "${ROOT}/ui" ]]; then
    ROOT="${HOME}/platforrm-db-ob-release_v1"
fi
[[ -d "${ROOT}/db-platform" && -d "${ROOT}/ui" ]] || { echo "[FAIL] RunShore repo not found (set RUNSHORE_ROOT)"; exit 1; }

TS="$(date +%Y%m%d_%H%M%S)"
OUT="${IMAGE_INVENTORY_OUT:-${ROOT}/runtime/repository-audit/images_${TS}}"

echo "=================================================="
echo " RunShore image and chart inventory (read-only)"
echo "=================================================="
echo "[STEP] repo:   ${ROOT}"
echo "[STEP] output: ${OUT}"
echo "+ mkdir -p ${OUT}"
mkdir -p "${OUT}"

command -v python3 >/dev/null 2>&1 || { echo "[FAIL] python3 is required"; exit 1; }
for t in docker helm kubectl; do
    if command -v "$t" >/dev/null 2>&1; then echo "[OK]   $t found"; else echo "[INFO] $t not found -- that part is skipped"; fi
done

python3 -I - "${ROOT}" "${OUT}" <<'PY'
import json, os, re, shlex, shutil, subprocess, sys, datetime

ROOT, OUT = sys.argv[1], sys.argv[2]
SCAN = ["db-platform", "observability", "platform/cloud/kubernetes", "platform/kubernetes",
        "platform/local", "platform/lib", "platform/cloud/aws", "platform/cloud/azure",
        "platform/cloud/gcp", "tools", "shared/env", "shared/config", "scripts", "setup",
        "ui/backend/routes"]
SKIP_DIRS = {"node_modules", ".terraform", "legacy", "archive", "vendor", "target", ".git",
             "__pycache__", "dist", "build", "runtime", "evidence", "logs"}
EXTS = (".sh", ".yaml", ".yml", ".tpl", ".env", ".example", ".json", ".go")
SELF = os.path.join("tools", "check_image_")          # never scan our own tools

REF_OK = re.compile(r"^[a-z0-9][a-z0-9._/-]*(:[A-Za-z0-9._-]+)?(@sha256:[0-9a-f]{64})?$")
PATS = [
    re.compile(r"^\s*-?\s*(?:image|imageName)\s*:\s*[\"']?([^\s\"'#]+)"),
    re.compile(r"--image[= ]\s*[\"']?([^\s\"'\\]+)"),
    re.compile(r"[\"' ]image=([^\s\"']+)"),
    re.compile(r"^\s*(?:export\s+|local\s+|readonly\s+)?([A-Z0-9_]*IMAGE[A-Z0-9_]*)=[\"']?(?:\$\{[A-Z0-9_]+:-)?([^\s\"'}]+)"),
    re.compile(r"\$\{[A-Z0-9_]*IMAGE[A-Z0-9_]*:-([^}\s\"']+)\}"),
]
FROM = re.compile(r"^\s*FROM\s+(?:--platform=\S+\s+)?(\S+)", re.I)
REPO = re.compile(r"^\s*repository\s*:\s*[\"']?([^\s\"'#]+)")
TAG = re.compile(r"^\s*tag\s*:\s*[\"']?([^\s\"'#]+)")

def log(msg): print(msg, flush=True)

def run(cmd, timeout=40):
    log("+ " + shlex.join(cmd))
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired:
        return 124, "", "timed out"
    except FileNotFoundError:
        return 127, "", "not found"

def valid(ref):
    return "$" not in ref and "{" not in ref and REF_OK.match(ref) is not None

def files():
    for top in SCAN:
        base = os.path.join(ROOT, top)
        if not os.path.isdir(base):
            continue
        for d, dirs, fs in os.walk(base):
            dirs[:] = [x for x in dirs if x not in SKIP_DIRS and not x.startswith(".")]
            for f in fs:
                rel = os.path.relpath(os.path.join(d, f), ROOT)
                if rel.startswith(SELF) or ".bak" in f or f.endswith("_test.go"):
                    continue
                if f.startswith("Dockerfile") or f.endswith(EXTS) or f == "image-uri":
                    yield rel

# ---------------------------------------------------------------- 1. repo refs
log("\n[STEP 1] scanning repo files for image references")
refs = {}
for rel in files():
    try:
        lines = open(os.path.join(ROOT, rel), encoding="utf-8", errors="ignore").read().splitlines()
    except OSError:
        continue
    is_docker = os.path.basename(rel).startswith("Dockerfile")
    pending = None
    for n, line in enumerate(lines, 1):
        s = line.strip()
        if s.startswith("#") or s.startswith("//"):
            continue
        found = []
        if os.path.basename(rel) == "image-uri" and s:
            found.append(s)
        if is_docker:
            m = FROM.match(line)
            if m and m.group(1).lower() != "scratch":
                found.append(m.group(1))
        for i, p in enumerate(PATS):
            m = p.search(line)
            if not m:
                continue
            if i == 3:
                name, val = m.group(1), m.group(2)
                if "PULL" in name or "POLICY" in name or not re.search(r"[:/]", val):
                    continue
                found.append(val)
            elif i == 4:
                if re.search(r"[:/]", m.group(1)):
                    found.append(m.group(1))
            else:
                found.append(m.group(1))
        if rel.endswith((".yaml", ".yml", ".tpl")):
            m = REPO.match(line)
            if m:
                pending = (m.group(1), n)
            m = TAG.match(line)
            if m and pending and n - pending[1] <= 4:
                found.append(f"{pending[0]}:{m.group(1)}")
                pending = None
        for ref in found:
            ref = ref.rstrip(",;)")
            if valid(ref):
                refs.setdefault(ref, set()).add(f"{rel}:{n}")
log(f"[OK]   {len(refs)} distinct image references")

OWN_LOCAL = ("mysql-sysbench-workload", "mongodb-ycsb-workload", "nri-db-sybase")
def owner(ref):
    name = ref.split("@")[0]
    if name.startswith("sybase-ase"):
        return "sap-client-built"
    if name.startswith(("ghcr.io/linussbap/", "europe-west2-docker.pkg.dev/")):
        return "own"
    if name.split(":")[0] in OWN_LOCAL or name.endswith(":local") or name.startswith("dbplat/"):
        return "own-local"
    return "third-party"

def status(ref):
    if "@sha256:" in ref:
        return "PINNED"
    last = ref.split("/")[-1]
    if ":" not in last:
        return "NOTAG"
    tag = last.split(":", 1)[1]
    if tag == "latest" or tag.startswith("latest-"):
        return "LATEST"
    if re.fullmatch(r"\d+(\.\d+)?", tag) or not re.search(r"\d+\.\d+\.\d+", tag):
        return "FLOATING"
    return "VERSIONED"

# ---------------------------------------------------- 2. digests from registry
log("\n[STEP 2] resolving each tag to its exact digest (manifest only, nothing pulled)")
have_docker = shutil.which("docker") is not None
digest = {}
for ref in sorted(refs):
    if owner(ref) in ("sap-client-built", "own-local"):
        digest[ref] = "exempt (built locally)"
        continue
    if "@sha256:" in ref:
        digest[ref] = ref
        continue
    if not have_docker:
        digest[ref] = "not resolved (no docker)"
        continue
    target = ref if ":" in ref.split("/")[-1] else ref + ":latest"
    rc, out, err = run(["docker", "buildx", "imagetools", "inspect", target, "--format", "{{json .Manifest}}"])
    d = ""
    if rc == 0:
        try:
            d = json.loads(out).get("digest", "")
        except ValueError:
            d = ""
    digest[ref] = f"{target}@{d}" if d.startswith("sha256:") else f"not resolved ({(err or out).strip().splitlines()[-1][:80] if (err or out).strip() else 'rc ' + str(rc)})"

# ------------------------------------------------------------- 3. helm charts
log("\n[STEP 3] Helm installs in scripts, with pinned / installed / available versions")
HELM = re.compile(r"helm\s+(?:upgrade\s+--install|install|upgrade)\s+(?:--\S+\s+)*(\S+)\s+(\S+)")
VER = re.compile(r"--version[ =]\s*(\S+)")
def resolve(token, text):
    """Replace each ${VAR}, ${VAR:-default} or $VAR in token with the value the
    script assigns (VAR="x" or VAR="${OTHER:-x}"), else its inline default."""
    def one(m):
        var, default = m.group(1) or m.group(3), m.group(2)
        a = re.search(rf"^\s*(?:export\s+|readonly\s+)?{var}=[\"']?(?:\$\{{[A-Z0-9_]+:-)?([^\"'}}\s]+)", text, re.M)
        if a:
            return a.group(1)
        return default if default is not None else m.group(0)
    return re.sub(r"\$\{([A-Z0-9_]+)(?::-([^}]*))?\}|\$([A-Z0-9_]+)", one, token.strip("\"'"))
charts = []
for rel in files():
    if not rel.endswith(".sh"):
        continue
    text = open(os.path.join(ROOT, rel), encoding="utf-8", errors="ignore").read()
    if "helm " not in text:
        continue
    joined = re.sub(r"\\\s*\n\s*", " ", text)
    for line in joined.splitlines():
        s = line.strip()
        if s.startswith("#") or re.match(r"(echo|printf|log|info|warn)\b", s):
            continue
        m = HELM.search(s)
        if not m:
            continue
        chart = resolve(m.group(2), text)
        v = VER.search(s)
        row = {"file": rel, "chart": chart, "pinned": resolve(v.group(1), text) if v else "NONE"}
        if row not in charts:
            charts.append(row)
installed, latest = {}, {}
if shutil.which("helm"):
    rc, out, _ = run(["helm", "list", "-A", "-o", "json"], timeout=25)
    if rc == 0:
        for r in json.loads(out or "[]"):
            c = r.get("chart", "")
            installed[re.sub(r"-v?\d[\w.+-]*$", "", c)] = c.rsplit("-", 1)[-1]
    for c in sorted({x["chart"] for x in charts if "/" in x["chart"] and not x["chart"].startswith(("http", "oci:", "."))}):
        rc, out, _ = run(["helm", "search", "repo", c, "-o", "json"], timeout=25)
        if rc == 0:
            for r in json.loads(out or "[]"):
                if r.get("name") == c:
                    latest[c] = r.get("version", "")
for c in charts:
    short = c["chart"].split("/")[-1]
    c["installed"] = installed.get(short, "-")
    c["latest"] = latest.get(c["chart"], "-")

# ----------------------------------------------------------- 4. running images
log("\n[STEP 4] images really running in the current kubectl context (read-only)")
running = []
context = "-"
if shutil.which("kubectl"):
    rc, out, _ = run(["kubectl", "config", "current-context"], timeout=10)
    context = out.strip() if rc == 0 else "-"
    if rc == 0:
        rc, out, err = run(["kubectl", "get", "pods", "-A", "-o", "json", "--request-timeout=15s"], timeout=30)
        if rc == 0:
            for pod in json.loads(out).get("items", []):
                md = pod.get("metadata", {})
                for cs in (pod.get("status", {}).get("containerStatuses", []) +
                           pod.get("status", {}).get("initContainerStatuses", [])):
                    iid = cs.get("imageID", "")
                    running.append((md.get("namespace", ""), md.get("name", ""), cs.get("name", ""),
                                    cs.get("image", ""), iid.split("@", 1)[1] if "@" in iid else "-"))
        else:
            log(f"[INFO] cluster not reachable: {(err or '').strip()[:100]}")

# ------------------------------------------------------------------ 5. write
log("\n[STEP 5] writing results")
with open(os.path.join(OUT, "image_refs.tsv"), "w") as f:
    f.write("status\towner\timage\tdigest_reference\tfiles\n")
    for ref in sorted(refs, key=lambda r: (status(r), owner(r), r)):
        f.write(f"{status(ref)}\t{owner(ref)}\t{ref}\t{digest[ref]}\t{' '.join(sorted(refs[ref]))}\n")
with open(os.path.join(OUT, "helm_charts.tsv"), "w") as f:
    f.write("file\tchart\tpinned_version\tinstalled\trepo_latest\n")
    for c in charts:
        f.write(f"{c['file']}\t{c['chart']}\t{c['pinned']}\t{c['installed']}\t{c['latest']}\n")
with open(os.path.join(OUT, "running_images.tsv"), "w") as f:
    f.write("namespace\tpod\tcontainer\timage\tdigest\n")
    for r in running:
        f.write("\t".join(r) + "\n")

count = {}
for ref in refs:
    count[status(ref)] = count.get(status(ref), 0) + 1
resolved = sum(1 for v in digest.values() if "@sha256:" in v)
need = [r for r in refs if owner(r) in ("third-party", "own")]
L = []
L.append("RunShore image and chart inventory (read-only)")
L.append(f"Run: {datetime.datetime.now():%Y-%m-%d %H:%M:%S}   repo: {ROOT}")
L.append(f"Output: {OUT}")
L.append("")
L.append(f"IMAGES IN REPO: {len(refs)} distinct")
for k in ("PINNED", "VERSIONED", "FLOATING", "LATEST", "NOTAG"):
    L.append(f"  {k:10} {count.get(k, 0)}")
L.append(f"  digests resolved: {resolved} of {len(need)} that need one (third-party + own registry)")
L.append("")
L.append("NEEDS PINNING (status / owner / image -> digest reference)")
for ref in sorted(refs, key=lambda r: (status(r), r)):
    if status(ref) != "PINNED":
        L.append(f"  {status(ref):9} {owner(ref):16} {ref}")
        L.append(f"            -> {digest[ref]}   [{len(refs[ref])} file(s)]")
L.append("")
L.append("HELM INSTALLS (script / chart / pinned / installed / repo latest)")
for c in charts:
    flag = "  " if c["pinned"] != "NONE" else "!!"
    L.append(f" {flag} {c['file']}")
    L.append(f"      {c['chart']}  pinned={c['pinned']}  installed={c['installed']}  latest={c['latest']}")
L.append("")
L.append(f"RUNNING IN CLUSTER (context {context}): {len(running)} containers")
seen = {}
for r in running:
    seen.setdefault(r[3], r[4])
for img in sorted(seen):
    L.append(f"  {img}  {seen[img]}")
L.append("")
L.append("Files: image_refs.tsv, helm_charts.tsv, running_images.tsv")
L.append("Nothing was changed, pulled, pushed or deployed.")
open(os.path.join(OUT, "inventory.txt"), "w").write("\n".join(L) + "\n")
PY

echo
echo "=================================================="
cat "${OUT}/inventory.txt"
if command -v pbcopy >/dev/null 2>&1; then
    pbcopy < "${OUT}/inventory.txt"
    echo "[OK]   summary copied to the clipboard"
fi
