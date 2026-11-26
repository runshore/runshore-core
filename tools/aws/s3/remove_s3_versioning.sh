cat <<'EOF' > /tmp/delete_bucket_versions.sh
#!/usr/bin/env bash

set -euo pipefail

BUCKET="mongodb-db-backups-772054156942-1785249625"

while true
do
    aws s3api list-object-versions \
      --bucket "${BUCKET}" \
      --output json > /tmp/versions.json

    COUNT=$(jq '
      ((.Versions // []) | length) +
      ((.DeleteMarkers // []) | length)
    ' /tmp/versions.json)

    if [[ "${COUNT}" -eq 0 ]]; then
        break
    fi

    jq '
    {
      Objects:
      (
        [(.Versions // [])[] |
          {Key:.Key,VersionId:.VersionId}]
        +
        [(.DeleteMarkers // [])[] |
          {Key:.Key,VersionId:.VersionId}]
      ),
      Quiet: true
    }
    ' /tmp/versions.json > /tmp/delete.json

    aws s3api delete-objects \
      --bucket "${BUCKET}" \
      --delete file:///tmp/delete.json

    echo "[INFO] Deleted batch of ${COUNT}"
done

echo "[INFO] Bucket fully emptied"

EOF

chmod +x /tmp/delete_bucket_versions.sh
/tmp/delete_bucket_versions.sh
