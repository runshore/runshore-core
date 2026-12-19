# Workload Report data

**Design** (built 3 November 2026; tested with a made-up run whose figures are known, not yet
on a real workload -- check the report's own evidence paths for what was really collected).

## What it is
`platform/lib/workload_report.py` turns one saved workload run (see workload-evidence.md) into
the measured figures for the Workload Insights and Assessment Report. Same for MySQL,
PostgreSQL, MongoDB and Sybase. What is read for each database -- metric, unit, source, how the
nodes are combined -- is in `shared/config/report_metrics/<database>.json`.

## When it runs
DATABASE -> Insights builds it after the Insights report, from the last saved run (it reuses the
monitoring-tool readings Insights has just taken). By hand:
`python3 platform/lib/workload_report.py <db> <scope> [--run <run id>] [--no-tools]`

Its output names the run it used and that run's period ("from the last saved workload run <run id>: <from> to <to>").
When that run ended more than 6 hours earlier it adds "an earlier run, ended N day(s) before this report" (17 Nov 2026).
Its figures and test count then describe that earlier run, not the Insights window.

## Where it is
`runtime/evidence/reports/<scope>/<database>/<run id>/report.json` (and `report.md`), next to
the raw evidence it came from (`runtime/evidence/workload/...`), which it never changes.

## How to read it
- `metrics[]`: one entry per metric: `unit`, `source`, `method`, `combine_nodes` (sum / avg /
  max / min over the database nodes), `stats` (samples, from, to, avg, median, p95, min, max --
  all *calculated* from the measured samples), and a thinned `series` for charts.
- Workload figures leave out the first 60 s (warm-up) in avg/median/p95/min; max is the whole run.
- p95 here = nearest-rank 95th percentile of the 10 s / 30 s samples -- NOT a per-query latency
  percentile. The workload tool's own latency percentile (sysbench p95) is a separate metric.
- `available: false` + `why_not` = no data; never read it as zero.
- `limitations[]`: what RunShore does not collect yet (kind "not collected by RunShore"), what
  this run lacked ("no data in this run"), gaps and restarts. `coverage` maps the brief's
  sections A-F to what was measured and what was not.
- `tests[]`: tests from the results ledger that overlapped the workload, with the throughput dip
  worked out exactly as Insights does.
- `tools`: New Relic / PMM / Splunk for the same window, with what each one counts
  (`measures`). Different tools count different things (transactions vs statements).
