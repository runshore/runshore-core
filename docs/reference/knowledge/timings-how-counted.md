# Scoreboard TIMINGS - how runs are counted (2 Nov 2026)

Code: ui/backend/routes/scoreboard_timings.go, ui/frontend/src/components/ScoreboardTimings.jsx.
Source data: the results ledger runtime/results/results.jsonl (one OVERALL record per test run:
database, scope, test, check, outcome, run_id, start, end, duration_s).

## Rules (design, installed 2 Nov)
- Every run counts, including runs with no recorded time. Example: Sybase PITR shows
  22/34 passed, not 10/10 (the old view hid untimed runs).
- "Did not start": a run that ended without passing within 5 s (refused at once).
- "Untimed": a run with no start/end time. Counted in pass rate, not in typical time.
- "Under load": a run that started while a workload was running (from Insights run ids and
  runtime/results/under_load.jsonl, within +/-180 s). Under-load times are compared only
  with other under-load runs, because a loaded database is slower by design.
- Typical time = the usual duration of passed, timed runs.
- Default window: last 30 days. "All time" is a toggle. The trend uses the last 40 runs.
- Docker is hidden from TIMINGS (and everywhere else); its old results are kept.

## Colours
One colour per database: PostgreSQL #3987E5, MySQL #D95926, MongoDB #199E70, Sybase #C98500
(checked colour-blind safe on the slate background).

## Known gap
PostgreSQL PITR durations (5m 01s, 10m 17s) look wrong, and some Sybase runs are untimed,
because the PITR scripts do not record their own start time yet. Planned fix: each
run_pitr_demo.sh writes its start line itself.
