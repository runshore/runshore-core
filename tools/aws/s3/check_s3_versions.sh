aws s3api list-object-versions \
  --bucket YOUR-BACKUP-BUCKET-NAME \
  --query '[length(Versions),length(DeleteMarkers)]'
