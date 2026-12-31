# Decision record: SAP MaxDB lives on its own branch

Status: accepted 31 December 2026. Scripts written; NOT RUN against real SAP software.

## Decision

SAP MaxDB is handled like SAP ASE (Sybase) and SQL Server: kept out of `main`, on the branch `feature/maxdb-kubernetes`,
and offered on request. Its purposes are learning, Ask AI knowledge and use as a migration source.

## Why

MaxDB is near the end of its life, and its software cannot be shipped by RunShore. A fourth engine on `main` would also
break the rule that every change applies to every database and cloud.

## Exemptions from the "one rule for all databases" principle

- Local Kubernetes only: no AWS, Azure or GCP step.
- One instance: no replication, failover, recovery assessment or workload yet.
- No PMM. New Relic and Splunk registration can follow; it is not built.
- Not in the UI's database selector. Ask AI uses the MaxDB documents when a question names MaxDB.

## Differences from the SQL Server scripts

- Every `kubectl` call uses the local Kubernetes context. The SQL Server scripts use whichever context is current, so
  their `destroy.sh` could reach a cloud cluster. That should be corrected on its branch.
- The image is built on the customer's machine from the customer's SAP package, as for SAP ASE.

## Open items

- NEEDS VERIFICATION: a real image build, the operating-system libraries it needs, and data surviving a pod restart.
- The meaning-search index must be rebuilt before it covers these pages. Until then Ask AI finds them by keyword.
