#!/usr/bin/env bash
###############################################################################
# observability/pmm/lib/ensure_token.sh  (dbplat-pmm-token)
# Makes sure ADMIN holds a PMM token the PMM server accepts -- no PMM web page
# needed. If ADMIN has no PMM_SERVER_TOKEN, or PMM rejects it (new install, new
# Docker container), it creates an Admin service account "dbplat-platform" with
# a new token through PMM's API (using the PMM admin password the platform
# already holds) and saves it in ADMIN (shared/secrets/runtime/secrets.env).
# A token PMM accepts is never replaced. Never prints the token or password.
# Never fails the caller: problems are [WARN]; the token check after it judges.
#   SCOPE=kubernetes|docker bash ensure_token.sh
###############################################################################
set -Eeuo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="${ROOT_DIR:-$(cd "${DIR}/../../.." && pwd)}"
SECRETS="${PMM_SECRETS_FILE:-${ROOT_DIR}/shared/secrets/runtime/secrets.env}"
U="${PMM_ADMIN_USER:-admin}"; NS="${PMM_NAMESPACE:-pmm}"; SA="dbplat-platform"
# shellcheck disable=SC1091
source "${ROOT_DIR}/observability/lib/credential_checks.sh"   # CRED_PMM_PROBE

case "${SCOPE:-kubernetes}" in
    docker)
        C="${PMM_CONTAINER:-$(docker ps --format '{{.Names}} {{.Image}}' | awk '$2 ~ /pmm-server/ {print $1; exit}')}"
        [[ -n "${C}" ]] || { echo "[WARN] PMM server container not found -- PMM token not checked"; exit 0; }
        in_pmm() { local s="$1"; shift; docker exec -i "${C}" sh -c "${s}" _ "${U}" "$@"; }
        PW="${PMM_ADMIN_PASSWORD:-$(docker exec "${C}" sh -c 'printf %s "${PMM_ADMIN_PASSWORD:-${GF_SECURITY_ADMIN_PASSWORD:-}}"' 2>/dev/null || true)}"
        if [[ -z "${PW}" && -f "${ROOT_DIR}/observability/pmm/registration/client/runtime.env" ]]; then
            PW="$(cd "${ROOT_DIR}" && bash -c 'source observability/pmm/registration/client/runtime.env >/dev/null 2>&1; printf %s "${PMM_PASSWORD:-}"' 2>/dev/null || true)"
        fi
        PW="${PW:-admin}"
        ;;
    *)
        in_pmm() { local s="$1"; shift; kubectl exec -i -n "${NS}" pmm-0 -- sh -c "${s}" _ "${U}" "$@"; }
        PW="$(kubectl get secret pmm-secret -n "${NS}" -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' 2>/dev/null | base64 --decode || true)"
        ;;
esac

saved_token() { [[ -f "${SECRETS}" ]] && sed -n 's/^PMM_SERVER_TOKEN=//p' "${SECRETS}" | tail -1 | sed "s/^[\"']//; s/[\"']$//" || true; }
token_code() { printf '%s\n' "$1" | in_pmm "${CRED_PMM_PROBE}" 2>/dev/null | tail -1 || true; }
# api METHOD PATH [JSON] -> response body. Password and body go on stdin.
api() {
    printf '%s\n%s\n' "${PW}" "${3:-}" | in_pmm 'IFS= read -r p; IFS= read -r d
        if [ -n "$d" ]; then
            curl -sk -m 30 -u "$1:$p" -X "$2" -H "Content-Type: application/json" -d "$d" "https://127.0.0.1:8443/graph/api$3"
        else
            curl -sk -m 30 -u "$1:$p" -X "$2" "https://127.0.0.1:8443/graph/api$3"
        fi' "$1" "$2" 2>/dev/null || true
}
json_get() { python3 -c '
import json, sys
key, name = sys.argv[1], sys.argv[2]
try: j = json.load(sys.stdin)
except Exception: sys.exit(0)
if name:
    for a in (j.get("serviceAccounts") or []):
        if a.get("name") == name: print(a.get(key, "")); break
elif isinstance(j, dict): print(j.get(key, ""))' "$1" "${2:-}"; }

TOK="$(saved_token)"
if [[ -n "${TOK}" ]]; then
    code="$(token_code "${TOK}")"
    case "${code}" in
        200) echo "[OK] The PMM token in ADMIN is accepted -- kept"; exit 0 ;;
        401|403) echo "[INFO] PMM rejects the token in ADMIN (HTTP ${code}) -- making a new one" ;;
        *) echo "[WARN] Could not check the PMM token (PMM answered: ${code:-nothing}) -- kept as it is"; exit 0 ;;
    esac
else
    echo "[INFO] No PMM token in ADMIN -- making one"
fi
[[ -n "${PW}" ]] || { echo "[WARN] PMM admin password not found -- save a PMM token in ADMIN by hand"; exit 0; }

ID="$(api GET "/serviceaccounts/search?query=${SA}" | json_get id "${SA}")"
if [[ -z "${ID}" ]]; then
    ID="$(api POST /serviceaccounts "{\"name\":\"${SA}\",\"role\":\"Admin\"}" | json_get id)"
    [[ -n "${ID}" ]] && echo "[OK] Created PMM service account ${SA} (Admin)"
else
    echo "[OK] PMM service account ${SA} exists (id ${ID})"
fi
[[ -n "${ID}" ]] || { echo "[WARN] PMM did not create the service account (admin password rejected?) -- save a PMM token in ADMIN by hand"; exit 0; }

NEW="$(api POST "/serviceaccounts/${ID}/tokens" "{\"name\":\"dbplat-$(date +%Y%m%d-%H%M%S)\"}" | json_get key)"
[[ -n "${NEW}" ]] || { echo "[WARN] PMM did not return a token -- save a PMM token in ADMIN by hand"; exit 0; }
code="$(token_code "${NEW}")"
[[ "${code}" == "200" ]] || { echo "[WARN] PMM does not accept the token it just made (HTTP ${code:-none}) -- not saved"; exit 0; }

mkdir -p "$(dirname "${SECRETS}")"
DBPLAT_NEW_TOKEN="${NEW}" python3 -I - "${SECRETS}" <<'PY'
import os, sys, tempfile
path = sys.argv[1]; tok = os.environ["DBPLAT_NEW_TOKEN"]
lines = open(path).read().splitlines() if os.path.exists(path) else []
out, done = [], False
for l in lines:
    if l.startswith("PMM_SERVER_TOKEN="):
        if not done: out.append("PMM_SERVER_TOKEN=" + tok); done = True
        continue
    out.append(l)
if not done: out.append("PMM_SERVER_TOKEN=" + tok)
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path) or ".")
with os.fdopen(fd, "w") as f: f.write("\n".join(out) + "\n")
os.chmod(tmp, 0o600); os.replace(tmp, path)
PY
echo "[OK] New PMM token made (service account ${SA}) and saved in ADMIN as PMM_SERVER_TOKEN -- no PMM web page needed"
