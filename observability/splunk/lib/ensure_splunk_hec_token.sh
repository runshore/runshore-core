#!/usr/bin/env bash
#
# ensure_splunk_hec_token.sh
#
# Splunk's admin password AND every HEC token both regenerate on a real
# Helm/Operator reinstall (confirmed twice in session — secret name and
# value changed from splunk-s1-standalone-secret-v1 to splunk-splunk-secret,
# and the HEC token 4C8004B2-... was replaced by a fresh default-named
# "splunk_hec_token"). This is expected Splunk chart behavior, not a bug,
# but it means no script can hardcode a secret name or token value and
# expect it to survive a reinstall.
#
# This mirrors observability/pmm/lib/ensure_pmm_agent_auth.sh's role for
# PMM: called unconditionally at the top of every Splunk registration
# script, cheap no-op when everything's already fine, self-healing when
# it isn't.
#
# Usage:
#   source ensure_splunk_hec_token.sh
#   ensure_splunk_hec_token <token-name> <index-name>
#
# On success, prints the resolved HEC token value to stdout (only) and
# returns 0. All diagnostic output goes to stderr so callers can safely
# capture just the token with `TOKEN="$(ensure_splunk_hec_token ...)"`.

set -euo pipefail

: "${SPLUNK_NAMESPACE:?SPLUNK_NAMESPACE must be set before sourcing this file}"

_splunk_admin_password=""

# Discover the admin password by trying every secret in the Splunk
# namespace that has a "password" key, authenticating each against the
# management API (8089) until one works. This is intentionally
# secret-NAME-agnostic since that name is not stable across reinstalls.
_discover_splunk_admin_auth() {
  local pod
  pod="$(
    kubectl get pods -n "${SPLUNK_NAMESPACE}" \
      -l app.kubernetes.io/instance=splunk-connect \
      --field-selector=status.phase=Running \
      -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true
  )"

  if [[ -z "${pod}" ]]; then
    # Fallback: any running pod with "standalone" in its name.
    pod="$(
      kubectl get pods -n "${SPLUNK_NAMESPACE}" -o name 2>/dev/null |
        grep standalone | head -n1 | sed 's#pod/##'
    )"
  fi

  if [[ -z "${pod}" ]]; then
    echo "[ERROR] No running Splunk standalone pod found in namespace ${SPLUNK_NAMESPACE}" >&2
    return 1
  fi

  local candidate_secrets
  candidate_secrets="$(
    kubectl get secrets -n "${SPLUNK_NAMESPACE}" -o name |
      sed 's#secret/##'
  )"

  local secret pw
  for secret in ${candidate_secrets}; do
    pw="$(
      kubectl get secret "${secret}" -n "${SPLUNK_NAMESPACE}" \
        -o jsonpath='{.data.password}' 2>/dev/null | base64 --decode 2>/dev/null || true
    )"
    [[ -z "${pw}" ]] && continue

    local http_code
    http_code="$(
      kubectl exec -n "${SPLUNK_NAMESPACE}" "${pod}" -- sh -c \
        "curl -sk -o /dev/null -w '%{http_code}' -u admin:${pw} https://localhost:8089/services/server/info?output_mode=json" \
        2>/dev/null || true
    )"

    if [[ "${http_code}" == "200" ]]; then
      echo "[OK] Resolved Splunk admin credentials from secret: ${secret}" >&2
      _splunk_admin_password="${pw}"
      SPLUNK_POD="${pod}"
      return 0
    fi
  done

  echo "[ERROR] No secret in namespace ${SPLUNK_NAMESPACE} authenticated successfully" >&2
  return 1
}

ensure_splunk_hec_token() {
  local token_name="${1:?token name required}"
  local index_name="${2:?index name required}"

  _discover_splunk_admin_auth

  local existing
  existing="$(
    kubectl exec -n "${SPLUNK_NAMESPACE}" "${SPLUNK_POD}" -- sh -c \
      "curl -sk -u admin:${_splunk_admin_password} https://localhost:8089/services/data/inputs/http/${token_name}?output_mode=json" \
      2>/dev/null | grep -o '"token":"[^"]*"' | sed 's/"token":"//;s/"//' || true
  )"

  if [[ -n "${existing}" ]]; then
    echo "[OK] Existing HEC token '${token_name}' found" >&2
    _splunk_hec_token_result="${existing}"
    echo "${existing}"
    return 0
  fi

  echo "[INFO] No existing token named '${token_name}' — creating one" >&2

  kubectl exec -n "${SPLUNK_NAMESPACE}" "${SPLUNK_POD}" -- sh -c \
    "curl -sk -u admin:${_splunk_admin_password} https://localhost:8089/services/data/inputs/http \
      -d name=${token_name} -d index=${index_name} -d indexes=${index_name}" \
    >/dev/null 2>&1 || true

  local created
  created="$(
    kubectl exec -n "${SPLUNK_NAMESPACE}" "${SPLUNK_POD}" -- sh -c \
      "curl -sk -u admin:${_splunk_admin_password} https://localhost:8089/services/data/inputs/http/${token_name}?output_mode=json" \
      2>/dev/null | grep -o '"token":"[^"]*"' | sed 's/"token":"//;s/"//' || true
  )"

  if [[ -z "${created}" ]]; then
    echo "[ERROR] Failed to create HEC token '${token_name}'" >&2
    return 1
  fi

  echo "[OK] Created HEC token '${token_name}'" >&2
  _splunk_hec_token_result="${created}"
  echo "${created}"
}
