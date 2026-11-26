#!/usr/bin/env bash

set -Eeuo pipefail

echo
echo "=================================================="
echo " SYBASE PITR CONTRACT VALIDATION"
echo "=================================================="

docker exec sybase-assessment bash -c '
export SYBASE=/opt/sap
export SYBASE_OCS=OCS-16_1
export PATH=$PATH:/opt/sap/OCS-16_1/bin

su - sybase -c "
isql -Usa -PSybase123 -SSYBASE <<SQL

delete customer_orders
where order_id in (9999,10000,10001)
go

insert customer_orders
values
(
  9999,
  '\''PITR-MARKER'\'',
  9999.99,
  getdate()
)
go

insert customer_orders
values
(
  10000,
  '\''POST-PITR-ORDER-1'\'',
  10000.00,
  getdate()
)
go

insert customer_orders
values
(
  10001,
  '\''POST-PITR-ORDER-2'\'',
  10001.00,
  getdate()
)
go

select order_id,
       customer_name,
       order_total
from customer_orders
order by order_id
go

SQL
"
'

echo
echo "=================================================="
echo " CONTRACT COMPLETE"
echo "=================================================="
