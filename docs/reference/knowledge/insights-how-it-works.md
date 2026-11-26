# Insights - how the report works (2 Nov 2026)

Where: DATABASE -> Insights -> Report. Code: platform/lib/workload_insights.py.
Saved under runtime/evidence/insights/<scope>/. Charts appear in ACTIVITY.

## The report window (design, verified on PostgreSQL)
- The report covers the latest workload run. A gap in the workload that a test
  overlaps (for example a failover outage) does not split the run in two.
- Time when the workload produced nothing counts as 0 ops/s (a "stop"), not as missing.

## "Normal throughput" (design)
"Normal" is the throughput the workload reaches when nothing is being tested. It leaves out:
- the warm-up (first 60 s of the run),
- the time of earlier tests,
- stops.
Choice of samples, in order:
1. clean samples before the test, if there are at least 6;
2. otherwise steady samples within +/-300 s of the test ("the normal X around it");
3. otherwise the whole run.
The report says which basis it used.

## Per test (design)
For each test it reports: lowest throughput as % of normal, how long it was below normal,
any stops and their length, and whether it recovered. If there was no dip it says so.

## Monitoring tools (verified, PostgreSQL failover 2 Nov)
- Splunk agreed with the workload's own numbers (0.94-0.97x).
- New Relic's rate went NEGATIVE at the failover. Cause: its counter restarts on the
  new primary, so the difference goes below zero. The report shows this as
  "counter restarted (new primary)". It is not a real negative throughput.

## Real result (verified, PostgreSQL on Kubernetes, 2 Nov)
- Failover PASS in 1m 18s. pgbench stopped for 32 s and reconnected by itself;
  below normal for 1m 27s; normal was 879 ops/s.
- Replication PASS in 13 s. Dip to 73% of 933 ops/s for 25 s.
MySQL and MongoDB under load: not yet tested.

## Reading the monitoring-tool lines (17 Nov 2026, design)
Section 3 of the report gives one line per tool. The words mean:

| Words | Meaning | What to do |
|---|---|---|
| "not deployed on this scope" | The tool is not installed on that scope. Nothing was tried, so nothing failed. | Nothing for this report. Deploying the tool on that scope is a separate job. Do not tie it to an earlier registration failure unless the evidence for this scope shows one. |
| "no data for this window (it reported 0)" | The tool is installed and answered, but counted nothing in the window. | Expected when no workload ran in the window. A fault only if Section 1 shows workload figures for the same window and the tool still reported 0. |
| a number (ops/s) | The tool's average for the window. | Compare it with the workload's own figure (see "Monitoring tools" above). |

## When there is no workload in the window (17 Nov 2026, design)
- "no workload figures in the last 6 hours - showing the last 30 minutes" means no workload ran recently.
- Tests in that window ran WITHOUT load. Their PASS or FAIL stands, but the report cannot show resilience under load.
- Next steps, in this order: 1. start the workload; 2. run the tests while it runs; 3. run Insights before
  the workload stops. Only then, if a tool still reports 0 while the workload runs, investigate that tool.

## The "Workload Report data" lines after the report (17 Nov 2026, design)
- They come from the LAST SAVED workload run, which can be days older than the Insights window.
- The second line names that run and its period, and says "an earlier run, ended N day(s) before this report"
  when it ended more than 6 hours before. See workload-report-data.md.
- Its test count covers that run only, so it can differ from the tests listed in the Insights report.
