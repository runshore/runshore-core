for ((i=0; i<TOTAL; i+=1000)); do     jq       --argjson start "$i"       '
      {
        Objects: .Objects[$start:($start+1000)],
        Quiet: true
      }
      '       /tmp/delete.json       > /tmp/batch.json;      COUNT=$(jq '.Objects | length' /tmp/batch.json);      echo;     echo "[INFO] Deleting batch starting at ${i} (${COUNT} objects)";     echo;      aws s3api delete-objects       --bucket YOUR-BACKUP-BUCKET-NAME       --delete file:///tmp/batch.json;  done
