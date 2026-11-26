---
title: Activity log header says "Status: running" after the run finished
date: 2026-10-09
area: Activity log, backend execution runner
commit: a581bc2
script: fix_log_header_status.sh
---

# Log header says "Status: running" after the run finished

## Symptom
User: *"the UI still shows RUNNING when the scope is down"*. Every finished Activity log started with:
```
 EXECUTION AUDIT LOG
Started:  2026-10-09T09:13:20+01:00
Status:   running        <-- never changes
Command:  platform/cloud/gcp/orchestrator/validate.sh
...
 EXECUTION COMPLETE
Status:   success        <-- the real result
```
The Platform Status panel (Pipeline IDLE, Workload IDLE) was correct; only the log header misled.

## Root cause
`ui/backend/execution/runner.go` (async runner) wrote the header — including `Status:   running` — when the run **started**,
then appended the final status at the bottom. The header line was never updated.

## Fix
Removed the single line `fmt.Fprintf(logFile, "Status:   running\n")` from the header. The final `Status:` under
`EXECUTION COMPLETE` is unchanged. One shared runner → fixes every cloud, database and tool at once. Old logs under `runtime/` were not touched.

## Gotcha hit during the fix
The fix script's safety check ("does any other code read `Status:   running`?") first matched the **compiled backend binary**
`ui/backend/database-assessment-platform`. Fixed by searching only source files (`grep -I --include=*.go,*.js,*.jsx,*.ts,*.tsx,*.sh`).

## How to verify
New logs show only `Started:` and `Command:` in the header. `check_validate_all_clouds.sh` column **HEADER** = `clean` on all clouds.

## Rules learned
- When a user says "it says RUNNING", ask/find **where**: log header, Platform Status panel, workload badge, or execution status — they are different sources.
- The authoritative result of a run is the `Status:` under `EXECUTION COMPLETE` (or the API `status` field: `running` / `success` / `error`).
- Exclude binaries from text searches (`grep -I`).
