#!/usr/bin/env bash
# platform/lib/gcp_bucket_bind.sh  (dbplat-gcp-sa-wait)
# Give a service account a role on a Cloud Storage bucket, waiting for a service account
# created seconds ago: GCP answers "HTTPError 400: Service account ... does not exist" until
# the new account is visible (seen 27 Oct, right after DESTROY had removed it and DEPLOY made
# it again). Retries on that answer only, up to 2 min; any other error is shown and fails.
#   source platform/lib/gcp_bucket_bind.sh
#   gcp_bind_bucket_role <bucket> <service-account-email> <role> [project]
gcp_bind_bucket_role() {
    local bucket="${1#gs://}" sa="$2" role="$3" project="${4:-}" out tries=0
    local args=(storage buckets add-iam-policy-binding "gs://${bucket}" --member="serviceAccount:${sa}" --role="${role}")
    [[ -n "${project}" ]] && args+=(--project="${project}")
    while :; do
        if out="$(gcloud "${args[@]}" 2>&1 >/dev/null)"; then return 0; fi
        tries=$((tries + 1))
        if grep -q "does not exist" <<< "${out}" && [[ "${tries}" -lt 12 ]]; then
            echo "[INFO] Service account not visible to Cloud Storage yet -- retrying in 10 s (${tries}/12)"
            sleep "${GCP_BIND_RETRY_SECONDS:-10}"
            continue
        fi
        printf '%s\n' "${out}" >&2
        return 1
    done
}
