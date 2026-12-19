# DIAGNOSTICS as evidence, and how Ask AI judges current state

**Design** (built 3 November 2026, after Ask AI reported MongoDB as "0 Ready members" from older
material while the replica set had already recovered).

## What DIAGNOSTICS saves
Every DIAGNOSTICS run (any database, any Kubernetes scope) is also saved as
`runtime/evidence/diagnostics/<scope>/diagnostics-<database>-<YYYYmmdd_HHMMSS>.txt`:
pods, container CPU/memory, events, services and storage, node load, and for each pod its
description, CURRENT LOGS and PREVIOUS CONTAINER LOGS (all containers, last 250 lines). The header
gives the capture time. Values that look like passwords, tokens or logins in connection strings
are masked. The window still shows the same output, plus the saved file's path.

## How Ask AI uses it
- For "is it healthy / why is it failing now": live tools first, then the newest
  `diagnostics-<database>` file; every state it reports comes with its capture time and age.
- If the newest diagnostics are older than 15 minutes, or there are none, it says so and asks
  for DIAGNOSTICS instead of giving a verdict. It never presents an earlier answer as current.
- Restarting containers: it reads the PREVIOUS CONTAINER LOGS and the events for the reason.
- Performance questions: the saved workload run, report.json and ai.json (see
  workload-evidence.md, workload-report-data.md, workload-ai-assessment.md). Ask AI lists files
  up to 4 folder levels below each evidence source so these are visible.
