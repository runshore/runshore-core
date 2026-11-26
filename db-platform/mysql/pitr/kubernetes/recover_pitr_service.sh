#!/usr/bin/env bash
# Recover the AWS MySQL PITR collector safely. Never remove Kubernetes finalizers.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"
SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mysql_secrets.env"
NS="mysql"
log() { echo "[PITR-RECOVERY] $*"; }
fail() { log "ERROR: $*" >&2; exit 1; }

SCOPE="$(python3 - "$SCOPE_FILE" <<'PY_SCOPE'
import json, sys
try:
    with open(sys.argv[1]) as f:
        d=json.load(f)
    print(d.get("provider", d.get("scope", "local")))
except Exception:
    print("local")
PY_SCOPE
)"
# Do not let a local Minikube workflow modify AWS resources, even if AWS creds exist.
case "$SCOPE" in aws|eks) ;; *) log "Skipping: persisted scope is '$SCOPE', not AWS."; exit 0 ;; esac
CTX="$(kubectl config current-context 2>/dev/null || true)"
case "$CTX" in *database-assessment-platform-eks*) ;; *) log "Skipping: current context is not the expected EKS cluster."; exit 0 ;; esac

CTX_ACCOUNT="$(printf '%s' "$CTX" | sed -nE 's#^arn:aws:eks:[^:]+:([0-9]{12}):cluster/.*#\1#p')"
[[ -n "$CTX_ACCOUNT" ]] || fail "Cannot derive AWS account from EKS context."
command -v aws >/dev/null 2>&1 || fail "AWS CLI is unavailable."
AWS_ACCOUNT="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)" || fail "Cannot verify AWS identity."
[[ "$AWS_ACCOUNT" == "$CTX_ACCOUNT" ]] || fail "AWS account $AWS_ACCOUNT does not match EKS context account $CTX_ACCOUNT."

# Distinguish a genuinely absent PXC resource from an API/context failure.
if ! PXC_QUERY="$(kubectl -n "$NS" get pxc pxc-db -o json 2>&1)"; then
  case "$PXC_QUERY" in
    *NotFound*|*"not found"*) log "PXC resource is absent; no PITR collector to recover."; exit 0 ;;
    *) fail "Cannot verify the PXC resource/API state: ${PXC_QUERY}" ;;
  esac
fi
PITR_ENABLED="$(kubectl -n "$NS" get pxc pxc-db -o jsonpath='{.spec.backup.pitr.enabled}' 2>/dev/null || true)"
[[ "$PITR_ENABLED" == "true" ]] || { log "PXC PITR is not enabled; skipping."; exit 0; }
LIVE_BUCKET="$(kubectl -n "$NS" get pxc pxc-db -o jsonpath='{.spec.backup.storages.s3-backup.s3.bucket}' 2>/dev/null || true)"
REGION="$(kubectl -n "$NS" get pxc pxc-db -o jsonpath='{.spec.backup.storages.s3-backup.s3.region}' 2>/dev/null || true)"
REGION="${REGION:-eu-west-2}"
[[ -n "$LIVE_BUCKET" ]] || fail "Live PXC PITR bucket is empty or unreadable."
case "$LIVE_BUCKET" in "mysql-db-backups-${AWS_ACCOUNT}-"*) ;; *) fail "PXC bucket '$LIVE_BUCKET' is not in the expected account naming scheme." ;; esac
CONFIG_BUCKET="$(awk -F= '$1=="MYSQL_BACKUP_BUCKET" {sub(/^[^=]*=/, ""); print; exit}' "$SECRETS_ENV" 2>/dev/null || true)"
[[ "$CONFIG_BUCKET" == "$LIVE_BUCKET" ]] || fail "Persisted bucket '${CONFIG_BUCKET:-unset}' disagrees with live PXC bucket '$LIVE_BUCKET'. Refusing to change storage."

# Only create the bucket if AWS list-buckets succeeds and confirms it's absent.
if ! aws s3api head-bucket --bucket "$LIVE_BUCKET" --region "$REGION" >/dev/null 2>&1; then
  BUCKET_LIST="$(aws s3api list-buckets --output json)" || fail "HeadBucket failed and ListBuckets could not confirm whether the bucket is absent."
  PRESENT="$(printf '%s' "$BUCKET_LIST" | python3 -c 'import json,sys; n=sys.argv[1]; d=json.load(sys.stdin); print("yes" if any(b.get("Name")==n for b in d.get("Buckets",[])) else "no")' "$LIVE_BUCKET")"
  if [[ "$PRESENT" == "yes" ]]; then
    fail "Bucket exists in this account, but HeadBucket failed; likely region or permissions issue."
  fi
  log "Configured S3 bucket is absent; recreating s3://${LIVE_BUCKET} in ${REGION}. Historical objects will not be restored."
  aws s3api create-bucket --bucket "$LIVE_BUCKET" --region "$REGION" --create-bucket-configuration "LocationConstraint=${REGION}" || fail "Bucket creation failed."
  aws s3api put-public-access-block --bucket "$LIVE_BUCKET" --region "$REGION" \
    --public-access-block-configuration 'BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true' || fail "Could not enable S3 public-access blocking."
  aws s3api put-bucket-encryption --bucket "$LIVE_BUCKET" --region "$REGION" \
    --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}' || fail "Could not enable S3 server-side encryption."
fi
aws s3api head-bucket --bucket "$LIVE_BUCKET" --region "$REGION" >/dev/null 2>&1 || fail "Configured bucket is still not accessible after verification."
log "Bucket existence verified: s3://${LIVE_BUCKET}."

PODS_JSON="$(kubectl -n "$NS" get pods -l app.kubernetes.io/component=pitr -o json)" || fail "Cannot list PITR pods."
FAILED_POD="$(printf '%s' "$PODS_JSON" | python3 -c '
import json,sys
for p in json.load(sys.stdin).get("items",[]):
 m=p.get("metadata",{}); s=p.get("status",{})
 if m.get("deletionTimestamp"): continue
 owner=next((o for o in m.get("ownerReferences",[]) if o.get("controller")),{})
 if owner.get("kind") != "ReplicaSet": continue
 for c in s.get("containerStatuses",[]):
  if c.get("name") != "pitr": continue
  waiting=c.get("state",{}).get("waiting",{}).get("reason","")
  terminated=c.get("state",{}).get("terminated",{})
  bad=(waiting in ("CrashLoopBackOff","Error","ContainerCannotRun","RunContainerError") or
       (not c.get("ready",False) and c.get("restartCount",0)>=2) or
       (terminated and terminated.get("exitCode",0)!=0 and c.get("restartCount",0)>0))
  if bad:
   print(m.get("name","")); raise SystemExit(0)
')"
if [[ -z "$FAILED_POD" ]]; then
  log "No failed ReplicaSet-managed PITR pod detected."
  exit 0
fi

POD_JSON="$(kubectl -n "$NS" get pod "$FAILED_POD" -o json)" || fail "Cannot read failed Pod $FAILED_POD."
FINALIZERS="$(printf '%s' "$POD_JSON" | python3 -c 'import json,sys; print(",".join(json.load(sys.stdin).get("metadata",{}).get("finalizers",[]) or []))')"
DELETING="$(printf '%s' "$POD_JSON" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("metadata",{}).get("deletionTimestamp", ""))')"
if [[ -n "$DELETING" ]]; then
  if [[ -n "$FINALIZERS" ]]; then
    fail "Pod $FAILED_POD is already terminating with finalizers [$FINALIZERS]. Finalizers are preserved; investigate their controller."
  fi
  log "Pod $FAILED_POD is already terminating; waiting for controller-managed deletion."
else
  if [[ -n "$FINALIZERS" ]]; then
    log "Pod has finalizers [$FINALIZERS]; requesting normal deletion and preserving finalizers."
  else
    log "Requesting normal deletion of failed PITR Pod $FAILED_POD."
  fi
  kubectl -n "$NS" delete pod "$FAILED_POD" --wait=false >/dev/null || fail "Kubernetes refused Pod deletion."
fi

GONE=0
for ((i=0; i<45; i++)); do
  if ! kubectl -n "$NS" get pod "$FAILED_POD" >/dev/null 2>&1; then GONE=1; break; fi
  sleep 2
done
if [[ "$GONE" != "1" ]]; then
  DETAILS="$(kubectl -n "$NS" get pod "$FAILED_POD" -o json 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin).get("metadata",{}); print("deletionTimestamp="+str(d.get("deletionTimestamp"))+" finalizers="+str(d.get("finalizers",[]))+" owners="+str(d.get("ownerReferences",[])))' 2>/dev/null || true)"
  fail "Pod deletion remains pending after 90s: $DETAILS. No finalizers were removed."
fi

log "Old failed Pod is gone; waiting for its ReplicaSet replacement."
NEW_POD=""
for ((i=0; i<45; i++)); do
  NEW_POD="$(kubectl -n "$NS" get pods -l app.kubernetes.io/component=pitr --sort-by=.metadata.creationTimestamp -o jsonpath='{.items[-1:].metadata.name}' 2>/dev/null || true)"
  if [[ -n "$NEW_POD" && "$NEW_POD" != "$FAILED_POD" ]]; then break; fi
  sleep 2
done
[[ -n "$NEW_POD" && "$NEW_POD" != "$FAILED_POD" ]] || fail "ReplicaSet did not create a replacement PITR Pod within 90s."
if kubectl -n "$NS" wait --for=condition=Ready "pod/$NEW_POD" --timeout=120s; then
  log "PITR collector recovered: $NEW_POD is Ready."
else
  log "Replacement Pod $NEW_POD did not become Ready. Current logs and events follow."
  kubectl -n "$NS" logs "$NEW_POD" -c pitr --tail=100 2>&1 || true
  kubectl -n "$NS" describe pod "$NEW_POD" 2>&1 || true
  exit 1
fi
