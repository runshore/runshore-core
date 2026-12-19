# The WORKLOADS window (2 Nov 2026)

Open from DATABASE -> WORKLOADS, or Monitoring -> "Workloads ->".
Page: ui/frontend/public/workload-monitor.html, served by the gateway (port 9999):
/workload-monitor, /api/workloads/monitor/data, /api/workloads/monitor/procs?db=&scope=.

## What it shows, per database (design, installed)
- Status, live throughput, latency and errors, and a 10-minute chart.
- Cluster members, their roles and the current primary.
- PostgreSQL: replication lag and connections. (MySQL/MongoDB lag: not yet - needs database logins.)
- Recent tests and Insights findings.
- Workload pods.
- Processes INSIDE the cluster: read with kubectl exec <pod> -- ps (falls back to /proc if ps
  is missing). Shows pgbench/sysbench/YCSB, database sessions, WAL sender/receiver.
  The workloads run in the cluster, not on the Mac, so this is where they are seen.
- Processes on the Mac, and the last 60 log lines.

## Why it can show "as of <time>" (design)
Reading processes with kubectl exec can be slow or fail while a pod restarts (for example
during a failover). The window therefore keeps the last good reading per pod and labels it
"as of <time>" rather than going blank. Pods are read every 10 s, at most 4 at a time,
cached 8 s, and the page only redraws when something changed.
Earlier, the process list disappeared intermittently; this was the fix.
