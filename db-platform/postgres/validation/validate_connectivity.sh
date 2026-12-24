kubectl run pg-client \
--rm -it \
-n newrelic \
--image=postgres:16 \
-- bash


PGPASSWORD="${PGPASSWORD:?set PGPASSWORD first}" psql \
"host=my-db-pg-primary.postgres.svc.cluster.local \
port=5432 \
user=newrelic \
dbname=postgres \
sslmode=require"
