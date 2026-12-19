# Third-party notices

RunShore uses other people's software and services. Each stays under its own licence or
terms. This list is maintained by hand; check a project's own licence before you
redistribute it.

## Bundled in this repository

| Component | Where | Licence |
|---|---|---|
| YCSB 0.17.0 (MongoDB workload) | `runtime/tools/ycsb-0.17.0/` | Apache-2.0 (its `LICENSE.txt` and `NOTICE.txt` are kept with it) |
| sysbench 1.0.20 source (MySQL workload image) | `db-platform/mysql/workload/kubernetes/vendor/sysbench-1.0.20.tar.gz` | GPL-2.0. The MySQL workload image is built from this unmodified source, which is the corresponding source for that image. |

## Libraries the RunShore code is built with

| Component | Licence |
|---|---|
| Gin, gin-contrib/cors (Go backend) | MIT |
| gopkg.in/yaml.v3 | MIT and Apache-2.0 |
| React, React DOM | MIT |
| Express, cors (Node gateway) | MIT |
| Vite, ESLint (build and development only) | MIT |

## Software RunShore runs but does not ship

Your machine or cluster downloads these from their publishers when RunShore deploys them.

| Software | Licence or terms |
|---|---|
| Kubernetes, minikube, kubectl, Helm | Apache-2.0 |
| Terraform | Business Source License 1.1 (HashiCorp). RunShore uses it to provision your own infrastructure. |
| Docker Desktop | Docker Subscription Service Agreement: free for personal use, education, non-commercial open source and small businesses; larger organisations need a paid subscription. |
| CloudNativePG; PostgreSQL | Apache-2.0; PostgreSQL License |
| Percona Operator for MySQL (PXC), Percona Operator for MongoDB | Apache-2.0 |
| Percona XtraDB Cluster; Percona Server for MongoDB | GPL-2.0; SSPL |
| Percona Monitoring and Management (PMM) | AGPL-3.0 |
| OpenTelemetry Collector Contrib, Fluent Bit | Apache-2.0 |
| HAProxy | GPL-2.0 |
| MinIO | AGPL-3.0 |
| AWS CLI, Azure CLI, Google Cloud CLI | Their publishers' licences |

## Services and software you bring

RunShore never resells, hosts or bundles these. You use your own account, key or licence,
under the provider's own terms, and you pay any charges.

| Provider | What RunShore needs |
|---|---|
| Amazon Web Services, Microsoft Azure, Google Cloud | Your own account. Cloud resources cost money: destroy clusters when you finish. |
| Splunk | You accept the Splunk General Terms yourself (ADMIN, "Splunk terms accepted"); RunShore never accepts them for you. Splunk Free allows 500 MB a day; otherwise use your own licence or Splunk's trial. |
| New Relic | Your own account and keys, under New Relic's terms. |
| Anthropic (Ask AI) | Your own API key, under Anthropic's terms. Optional. |
| SAP Adaptive Server Enterprise (Sybase) | Your own licensed SAP installer. RunShore never ships or downloads SAP software. |

## Trademarks

AWS and Amazon Web Services are trademarks of Amazon.com, Inc. or its affiliates. Microsoft
and Azure are trademarks of Microsoft Corporation. Google Cloud is a trademark of Google LLC.
Kubernetes is a registered trademark of the Linux Foundation. Terraform is a trademark of
HashiCorp, Inc. Splunk is a trademark of Splunk LLC. New Relic is a trademark of New Relic, Inc.
Percona is a trademark of Percona LLC. PostgreSQL is a trademark of the PostgreSQL Community
Association of Canada. MySQL is a trademark of Oracle Corporation. MongoDB is a trademark of
MongoDB, Inc. SAP and Sybase are trademarks of SAP SE. Docker is a trademark of Docker, Inc.
Anthropic and Claude are trademarks of Anthropic, PBC. Other names are trademarks of their
owners.

RunShore is an independent project. It is not affiliated with, sponsored by or endorsed by
any of these companies. Their names are used only to say which products RunShore works with.
