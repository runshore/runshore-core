#!/usr/bin/env bash
# RunShore RAG M2.5 remediation.
# WHERE TO RUN: macOS host, against ~/runshore-v2-containerd.
# Changes only the TEI memory request/limit and makes the M2.5 gate derive
# its 90% threshold and report values from that same Kubernetes manifest.
# No Kubernetes API calls, deployments, scaling, or service restarts are made.
set -Eeuo pipefail

REPO="${RUNSHORE_REPO:-$HOME/runshore-v2-containerd}"
MANIFEST_REL="platform/ai/embeddings/kubernetes/tei-embeddings.yaml"
MEASURE_REL="tools/rag-m2-06-tei-measure.sh"
SELF_REL="tools/rag-m2-08-memory-and-dynamic-gate.sh"
MANIFEST="$REPO/$MANIFEST_REL"
MEASURE="$REPO/$MEASURE_REL"
SELF_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
AUTHOR_NAME="RunShore"
AUTHOR_EMAIL="linick@runshore.co.uk"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/rag-m2-08-memory-and-dynamic-gate-$STAMP.log"
BACKUP_DIR="$LOGDIR/backups/$STAMP"
COMMITTED=0
BACKED_UP=0
SELF_WAS_PRESENT=0

say() { printf '\n========== %s ==========\n' "$*"; }
run() {
  printf '$'
  printf ' %q' "$@"
  printf '\n'
  "$@"
}
rollback() {
  local rc="${1:-1}"
  if [[ "$COMMITTED" -eq 0 && "$BACKED_UP" -eq 1 ]]; then
    echo "ROLLBACK: restoring both original files from $BACKUP_DIR"
    git -C "$REPO" reset -q -- "$MANIFEST_REL" "$MEASURE_REL" "$SELF_REL" 2>/dev/null || true
    cp -p "$BACKUP_DIR/tei-embeddings.yaml.before" "$MANIFEST" || true
    cp -p "$BACKUP_DIR/rag-m2-06-tei-measure.sh.before" "$MEASURE" || true
    if [[ "$SELF_WAS_PRESENT" -eq 0 ]]; then rm -f "$REPO/$SELF_REL"; fi
    echo "ROLLBACK complete; no commit created."
  fi
  return "$rc"
}
on_error() {
  local rc=$?
  trap - ERR
  rollback "$rc"
  exit "$rc"
}

[[ -d "$REPO/.git" ]] || { echo "ERROR: repository not found: $REPO"; exit 1; }
mkdir -p "$LOGDIR"
exec > >(tee -a "$LOG") 2>&1

echo "RunShore RAG — M2.5 remediation: TEI memory sizing + dynamic gate"
echo "Run on: Mac. Repository: $REPO"
echo "Changes: request 576Mi, limit 1024Mi; gate = 90% of manifest limit."
echo "No Kubernetes API calls or cluster changes are made."
echo '(Type y and Enter. Do not paste other commands while this waits.)'
read -r answer
[[ "$answer" == "y" ]] || { echo "Cancelled. No repository changes made."; exit 0; }

trap on_error ERR

say "PRE-FLIGHT — REPOSITORY AND BRANCH"
run git -C "$REPO" branch --show-current
BRANCH="$(git -C "$REPO" branch --show-current)"
[[ "$BRANCH" == "work/containerd-runtime" ]] || { echo "ERROR: expected work/containerd-runtime; found $BRANCH"; exit 1; }
run git -C "$REPO" log -1 --format='%h %s'
[[ -f "$MANIFEST" && -f "$MEASURE" ]] || { echo "ERROR: required RAG files are missing."; exit 1; }
if [[ -e "$REPO/$SELF_REL" ]] && ! cmp -s "$SELF_SRC" "$REPO/$SELF_REL"; then
  echo "ERROR: $SELF_REL already exists with different content. It will not be overwritten."
  exit 1
fi

# Rerunning after a successful commit is a no-op.
if grep -Fq '              memory: 576Mi' "$MANIFEST" \
  && grep -Fq '              memory: 1024Mi' "$MANIFEST" \
  && grep -Fq 'GATE_MIB=$((LIMIT_MIB * 90 / 100))' "$MEASURE"; then
  echo "[OK] The requested memory settings and manifest-derived gate are already present. No changes needed."
  exit 0
fi

# Never overwrite user edits or staged changes in either target file.
if ! git -C "$REPO" diff --quiet HEAD -- "$MANIFEST_REL" "$MEASURE_REL"; then
  echo "ERROR: one or both target files differ from HEAD. Nothing changed; inspect them first."
  exit 1
fi

say "VERIFY BASELINE CONTENT"
run shasum -a 256 "$MANIFEST"
run shasum -a 256 "$MEASURE"
# Guard against applying this step to a different version of either file.
for rel in "$MANIFEST_REL" "$MEASURE_REL"; do
  committed_sum="$(git -C "$REPO" show "HEAD:$rel" | shasum -a 256 | awk '{print $1}')"
  work_sum="$(shasum -a 256 "$REPO/$rel" | awk '{print $1}')"
  [[ "$committed_sum" == "$work_sum" ]] || { echo "ERROR: checksum differs from HEAD for $rel"; exit 1; }
done

grep -Fqx '              memory: 512Mi' "$MANIFEST" || { echo "ERROR: expected original memory request 512Mi was not found exactly once."; exit 1; }
grep -Fqx '              memory: 768Mi' "$MANIFEST" || { echo "ERROR: expected original memory limit 768Mi was not found exactly once."; exit 1; }
grep -Fqx 'LIMIT_MIB=768; GATE_MIB=691' "$MEASURE" || { echo "ERROR: expected fixed 691Mi gate was not found exactly once."; exit 1; }

say "BACKUP"
run mkdir -p "$BACKUP_DIR"
run cp -p "$MANIFEST" "$BACKUP_DIR/tei-embeddings.yaml.before"
run cp -p "$MEASURE" "$BACKUP_DIR/rag-m2-06-tei-measure.sh.before"
BACKED_UP=1
if [[ -e "$REPO/$SELF_REL" ]]; then SELF_WAS_PRESENT=1; fi
run cp -p "$SELF_SRC" "$REPO/$SELF_REL"

say "APPLY TWO GUARDED FILE CHANGES"
echo '$ python3 - <manifest> <measurement-script>  # exact-match replacements; require one match each'
python3 - "$MANIFEST" "$MEASURE" <<'PY'
from pathlib import Path
import sys

manifest_path, measure_path = map(Path, sys.argv[1:])

def replace_once(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"{label}: expected exactly one match, found {count}")
    return text.replace(old, new, 1)

manifest = manifest_path.read_text()
manifest = replace_once(
    manifest,
    "# Step 2.5 measures real memory on both hosts and confirms the 512Mi / 768Mi sizing.",
    "# M2.5 remediation: measured profile is 576Mi request / 1024Mi limit.",
    "manifest sizing comment",
)
manifest = replace_once(manifest, "              memory: 512Mi", "              memory: 576Mi", "manifest memory request")
manifest = replace_once(manifest, "              memory: 768Mi", "              memory: 1024Mi", "manifest memory limit")

measure = measure_path.read_text()
measure = replace_once(
    measure,
    "#   peak memory <= 691 MiB (90% of the 768Mi limit); the real index builds and a rebuild embeds 0.",
    "#   peak memory <= 90% of the configured manifest memory limit; the real index builds and a rebuild embeds 0.",
    "gate documentation",
)
old_constant = "LIMIT_MIB=768; GATE_MIB=691"
new_constant = '''# Read request/limit from the same manifest deployed by this measurement step.
yaml_mem_mib() {
  awk -v section="$1" '
    /^[[:space:]]*resources:[[:space:]]*$/ { in_resources=1; next }
    in_resources && $0 ~ "^[[:space:]]*" section ":[[:space:]]*$" { in_section=1; next }
    in_resources && in_section && /^[[:space:]]*memory:[[:space:]]*[0-9]+Mi[[:space:]]*$/ {
      value=$0
      sub(/^[[:space:]]*memory:[[:space:]]*/, "", value)
      sub(/Mi[[:space:]]*$/, "", value)
      print value
      exit
    }
    in_resources && in_section && /^[[:space:]]*[[:alnum:]_-]+:[[:space:]]*$/ { in_section=0 }
  ' "$MANIFEST"
}
REQUEST_MIB="$(yaml_mem_mib requests)"
LIMIT_MIB="$(yaml_mem_mib limits)"
if ! [[ "$REQUEST_MIB" =~ ^[0-9]+$ && "$LIMIT_MIB" =~ ^[0-9]+$ ]]; then
  echo "ERROR: cannot read memory request and limit from $MANIFEST"
  exit 1
fi
GATE_MIB=$((LIMIT_MIB * 90 / 100))'''
measure = replace_once(measure, old_constant, new_constant, "dynamic gate calculation")
measure = replace_once(
    measure,
    "manifest today: 512Mi / 768Mi",
    "manifest today: ${REQUEST_MIB}Mi / ${LIMIT_MIB}Mi",
    "sizing suggestion report",
)
measure = replace_once(
    measure,
    'echo "memory request 512Mi / limit ${LIMIT_MIB}Mi. Load:',
    'echo "memory request ${REQUEST_MIB}Mi / limit ${LIMIT_MIB}Mi. Load:',
    "measurement report memory values",
)
manifest_path.write_text(manifest)
measure_path.write_text(measure)
PY

say "LOCAL VALIDATION — NO KUBERNETES API"
if python3 -c 'import yaml' >/dev/null 2>&1; then
  echo '$ python3 - <manifest>  # parse YAML locally with PyYAML'
  python3 - "$MANIFEST" <<'PY'
from pathlib import Path
import sys
import yaml
p = Path(sys.argv[1])
docs = list(yaml.safe_load_all(p.read_text()))
deployments = [d for d in docs if isinstance(d, dict) and d.get("kind") == "Deployment"]
if len(deployments) != 1:
    raise SystemExit(f"expected one Deployment, found {len(deployments)}")
containers = deployments[0]["spec"]["template"]["spec"]["containers"]
if len(containers) != 1:
    raise SystemExit(f"expected one TEI container, found {len(containers)}")
resources = containers[0]["resources"]
expected = {"requests": "576Mi", "limits": "1024Mi"}
for section, value in expected.items():
    actual = resources[section]["memory"]
    if actual != value:
        raise SystemExit(f"{section}.memory={actual!r}; expected {value!r}")
print(f"[OK] Parsed {len(docs)} YAML documents; TEI memory request=576Mi, limit=1024Mi.")
PY
elif command -v ruby >/dev/null 2>&1; then
  echo '$ ruby - <manifest>  # parse YAML locally with Ruby Psych'
  ruby - "$MANIFEST" <<'RUBY'
require 'yaml'
docs = YAML.load_stream(File.read(ARGV.fetch(0)))
deployments = docs.select { |d| d.is_a?(Hash) && d['kind'] == 'Deployment' }
abort "expected one Deployment, found #{deployments.length}" unless deployments.length == 1
containers = deployments.first.dig('spec', 'template', 'spec', 'containers')
abort "expected one TEI container, found #{containers.length}" unless containers.length == 1
resources = containers.first.fetch('resources')
expected = { 'requests' => '576Mi', 'limits' => '1024Mi' }
expected.each do |section, value|
  actual = resources.fetch(section).fetch('memory')
  abort "#{section}.memory=#{actual.inspect}; expected #{value.inspect}" unless actual == value
end
puts "[OK] Parsed #{docs.length} YAML documents; TEI memory request=576Mi, limit=1024Mi."
RUBY
else
  echo "ERROR: local YAML validation requires PyYAML or Ruby Psych; no Kubernetes API fallback is used."
  false
fi

echo '$ bash -n tools/rag-m2-06-tei-measure.sh'
bash -n "$MEASURE"
grep -Fq 'GATE_MIB=$((LIMIT_MIB * 90 / 100))' "$MEASURE"
grep -Fq 'manifest today: ${REQUEST_MIB}Mi / ${LIMIT_MIB}Mi' "$MEASURE"
grep -Fq 'memory request ${REQUEST_MIB}Mi / limit ${LIMIT_MIB}Mi.' "$MEASURE"
if grep -Fq 'GATE_MIB=691' "$MEASURE" || grep -Fq 'memory: 512Mi' "$MANIFEST" || grep -Fq 'memory: 768Mi' "$MANIFEST"; then
  echo "ERROR: stale memory setting or fixed threshold remains."
  false
fi
run git -C "$REPO" diff --check -- "$MANIFEST_REL" "$MEASURE_REL"

say "CHECK THE GATE MATH"
REQUEST_CHECK="$(awk '/^[[:space:]]*requests:/{s=1;next} s && /^[[:space:]]*memory:/{gsub(/[^0-9]/,"",$2);print $2;exit}' "$MANIFEST")"
LIMIT_CHECK="$(awk '/^[[:space:]]*limits:/{s=1;next} s && /^[[:space:]]*memory:/{gsub(/[^0-9]/,"",$2);print $2;exit}' "$MANIFEST")"
GATE_CHECK=$((LIMIT_CHECK * 90 / 100))
echo "Manifest request: ${REQUEST_CHECK}Mi"
echo "Manifest limit:   ${LIMIT_CHECK}Mi"
echo "Computed gate:    ${GATE_CHECK}Mi (90% of the limit)"
[[ "$REQUEST_CHECK" == "576" && "$LIMIT_CHECK" == "1024" && "$GATE_CHECK" == "921" ]]

say "SECRET SCAN — CHANGED FILES ONLY"
if git -C "$REPO" diff -- "$MANIFEST_REL" "$MEASURE_REL" | grep -Eqi '(AKIA[0-9A-Z]{16}|-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{30,}|sk-[A-Za-z0-9]{24,})'; then
  echo "ERROR: possible credential pattern in the patch. Not committing."
  false
fi
echo "[OK] No recognised credential patterns in the patch."

say "REVIEW PATCH"
run git -C "$REPO" diff -- "$MANIFEST_REL" "$MEASURE_REL"

say "COMMIT THIS STEP ONLY"
run git -C "$REPO" add -- "$MANIFEST_REL" "$MEASURE_REL" "$SELF_REL"
run git -C "$REPO" -c user.name="$AUTHOR_NAME" -c user.email="$AUTHOR_EMAIL" commit -m "RAG M2.5 remediation: align TEI memory and dynamic gate" -- "$MANIFEST_REL" "$MEASURE_REL" "$SELF_REL"
COMMITTED=1

say "VERIFY COMMIT CONTENTS"
run git -C "$REPO" show --format='commit %h%nsubject %s' --name-only HEAD
EXPECTED="$(printf '%s\n' "$MANIFEST_REL" "$MEASURE_REL" "$SELF_REL" | sort)"
ACTUAL="$(git -C "$REPO" diff-tree --no-commit-id --name-only -r HEAD | sort)"
[[ "$ACTUAL" == "$EXPECTED" ]] || { echo "ERROR: commit file list differs from this step."; exit 1; }
echo "[OK] Commit contains exactly the three RAG step files."
echo "Unrelated staged PRE_REQUISITES.md has not been included."
echo "Log: $LOG"
if command -v pbcopy >/dev/null 2>&1; then
  echo '$ pbcopy < report'
  pbcopy < "$LOG"
  echo "[OK] Full log copied to clipboard."
else
  echo "[WARN] pbcopy is unavailable; log remains at $LOG."
fi
trap - ERR
