# Messages that look alarming but are expected (2 Nov 2026)

Treat these as harmless ONLY if the conditions given are true. Otherwise investigate.

## "previous terminated container ... not found" (certain)
From Run Diagnostics (kubectl logs --previous). It means the container never crashed, so
there is no earlier log to fetch. Counted as "commands failed" in the summary, but it is
good news. Harmless whenever the pod is Running and Ready.

## MySQL: [WSREP-SST] "Missing version string in comparison" (observed 2 Nov)
Printed by Percona's state-transfer (SST) script when a PXC node joins
(seen at 11:42 and 11:57 on 2 Nov). The nodes joined and became Ready afterwards.
Harmless if the node reaches Ready. If the node does NOT join, look at the rest of the SST log.

## MySQL: Galera "Fail to access the file ... gvwstate.dat" (expected)
Normal when a node boots for the first time or after a clean shutdown (the log line says so).

## MySQL: HAProxy pods restarting around a failover (observed, likely)
pxc-db-haproxy pods restarted while a PXC node restarted on 2 Nov. Their readiness checks
fail while the backend node is down. Harmless if they return to Ready and the restarts line up
with a failover or node restart. Repeated restarts with no failover need investigating.

## Readiness probe failed ... Can't connect to MySQL server ... (111) at start-up (expected)
Seen in the first minutes after deploy while mysqld starts. Harmless if it stops and the pod becomes Ready.

## New Relic negative rate at a failover (verified)
See insights-how-it-works.md: its counter restarts on the new primary.
