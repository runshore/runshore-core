# Workload evidence (the sampler)

**Design** (built 3 November 2026; tested with a stand-in cluster, not yet on every database
or scope -- check the run's own files for what was really collected).

## What it is
While a workload runs, `platform/lib/workload_sampler.py` saves what it did, so a report can
be made after the workload pod has gone. Same for MySQL, PostgreSQL, MongoDB and Sybase, on
every scope. It needs no monitoring tool: it uses the same collector code as the Splunk
workload feed, but writes local files.

## When it runs
- Starts with the workload's START (through `platform/lib/workload_timer.sh arm`).
- Stops with STOP, and at the workload time limit (`WORKLOAD_MAX_MINUTES`).
- STATUS restarts it if it died (for example after a Mac restart); it continues the same run.
- It also stops by itself 2 minutes after the time limit, or after 6 hours when there is no
  limit, so it never fills the disk. `WORKLOAD_SAMPLER=0` turns it off.

## Where the files are
`runtime/evidence/workload/<scope>/<database>/<run id>/` (run id = START time, YYYYmmdd_HHMMSS)
- `run.json`: database, scope, Kubernetes context, start, end, why it ended
  (`stopped`, `time limit`, `new START`...), how many samples of each kind, restarts.
- `samples.jsonl`: one JSON line per sample, `t` = epoch seconds, `kind` =
  - `workload`: the workload tool's own progress line, parsed (`ops_per_sec`, `latency_ms`,
    `errors`, plus that tool's extra figures: sysbench `qps`, `reads_per_sec`,
    `writes_per_sec`, `threads`, `reconnects_per_sec`; pgbench `latency_stddev_ms`;
    YCSB `<operation>_avg_ms`; Sybase `operations`). Every 10 s.
  - `dbstats`: database counters per node; `*_per_sec` = change since the previous sample
    divided by the seconds between them. Every 30 s.
  - `resources`: `kubectl top` per container: `cpu_millicores`, `memory_mib`. Every 30 s.

## How to read it
- `latency_ms` means different things per tool: sysbench = 95th percentile, pgbench = average,
  YCSB = average. Say which when comparing.
- The first `dbstats` sample of a run (and after a restart) has no rates yet.
- A gap in `t` means nothing was collected then (database down, pod restarting, Mac asleep).
  Do not fill it in.
- No samples of a kind = that source was not available (for example `kubectl top` needs the
  metrics server). Say NOT AVAILABLE rather than zero.
