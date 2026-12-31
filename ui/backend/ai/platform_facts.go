package ai

// platform_facts.go -- what each database and tool IS on this platform
// (2026-10-08). Without it the assistant saw only "MySQL" and told a user
// "the platform tracks MySQL, not a Percona XtraDB Cluster" -- wrong: on the
// Kubernetes-family scopes MySQL is PXC. Facts here are fixed product
// knowledge, not runtime state; runtime state still comes only from tools.

const platformFacts = `PLATFORM FACTS (fixed product knowledge, not runtime state)
Databases on the kubernetes-family scopes (kubernetes, aws, azure, gcp):
- MySQL = Percona XtraDB Cluster (PXC, Galera synchronous replication), managed by the Percona Operator for MySQL (custom resource "pxc"). Its full-cluster-crash recovery is the platform's RECOVER action; the operator's own autoRecovery has failed here before ("invalid log format" while parsing a node's last log line, likely an operator/PXC image version mismatch).
- PostgreSQL = CloudNativePG (CNPG) cluster.
- MongoDB = Percona Server for MongoDB (PSMDB) replica set, managed by the Percona Operator for MongoDB.
- SAP MaxDB = a single demo instance on the local kubernetes scope only (namespace "maxdb"), for learning and migration assessment. It is not a selectable database in the UI, has no cloud scope, operator, replication or PMM support, and no state tool reports on it. For any MaxDB question use search_runbooks with the word MaxDB in the query, whichever database is selected.
In the docker scope each database runs as containers started by the platform; use get_connection_state for what is actually running there.
Observability: PMM (self-hosted by the platform), New Relic (SaaS account), Splunk (self-hosted; Splunk Operator on Kubernetes).
Use these product names when searching the web (for example "Percona Operator for MySQL" or "CloudNativePG", not just "MySQL" or "PostgreSQL"). When a question names one of these products (e.g. PXC, CNPG, PSMDB), it refers to the matching platform database above.`

// platformFactsSection is appended to the system prompt on every request.
func platformFactsSection() string { return "\n\n" + platformFacts }
