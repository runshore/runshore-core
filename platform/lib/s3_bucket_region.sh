#!/usr/bin/env bash
# platform/lib/s3_bucket_region.sh <bucket>
# Prints the AWS region an S3 bucket lives in. A bucket keeps the region it was
# created in, even after AWS_REGION changes, so backup tools must talk to it in
# that region. Falls back to AWS_REGION when the bucket cannot be read yet.
b="${1:-}"; r=""
if [[ -n "${b}" ]] && command -v aws >/dev/null 2>&1; then
    r="$(aws s3api get-bucket-location --bucket "${b}" --query LocationConstraint --output text 2>/dev/null || true)"
fi
case "${r}" in
    None|null) r="us-east-1" ;;
    "")        r="${AWS_REGION:-${AWS_DEFAULT_REGION:-eu-west-2}}" ;;
esac
printf '%s\n' "${r}"
