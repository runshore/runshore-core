# Decision record: SAP MaxDB lives on its own branch

Status: accepted 31 December 2026. The installer and start-up script ran with real MaxDB 7.9.11.15 on 1 January 2027; the
image build and the K3s deployment are NOT RUN.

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

## Limits from SAP's Community licence

- It covers testing, development, your own non-SAP applications, demonstrations and training.
- It must not be used with SAP applications.
- MaxDB benchmark results must not be given to a third party without SAP's written approval. RunShore reports, the website and
  customer comparisons must therefore not contain MaxDB timings.
- MaxDB is an SAP trademark and must not be part of a RunShore product or service name.

This is a summary, not legal advice. The `LICENSE` file in SAP's package is the authority.

## Open items

- NEEDS VERIFICATION: the image build on Rocky Linux 9 and the deployment on K3s. SAP's optional `diagnose` tool and "slow"
  kernel need the old `libncurses.so.5`, which the image does not have; nothing RunShore uses needs it.
- The meaning-search index must be rebuilt before it covers these pages. Until then Ask AI finds them by keyword.
