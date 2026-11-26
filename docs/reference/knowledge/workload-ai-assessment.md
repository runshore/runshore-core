# Workload AI assessment

**Design** (built 3 November 2026; tested against a stand-in model, not yet with the real model
on a real run).

## What it is
`platform/lib/workload_assessment.py` asks the model configured in ADMIN (the Ask AI settings) to
assess ONE `report.json` (see workload-report-data.md). The answer is saved separately, as
`ai.json` and `ai.md` next to the report, so raw evidence, calculated figures and AI
interpretation stay apart.

## What the model gets and can do
- The report's figures only (no chart series, no raw files, no secrets) and **no tools**: it
  cannot run, query or change anything.
- It must answer in the report's 10 sections, each finding with one label -- measured,
  calculated, trend, possible_explanation, recommendation -- and the ids of the evidence it uses
  (metric ids, `test:N`, `tool:<name>`, `timeline:N`, `limitation:N`, `workload`).

## RunShore's checks on every finding
- every cited id must exist in report.json;
- every number quoted for a metric must match that metric's figure (within 1%);
- a metric with no data cannot be quoted (it is not zero);
- measured / calculated / trend findings must cite a metric, test, tool or timeline entry.
A finding that fails is not a finding: it is listed under `rejected` with the reason.
`status`: ok (all passed), partial (some rejected), failed (no usable answer; `error` says why).

## How to read it
- Only `sections[].findings` are findings. `rejected` shows what the model said that the
  evidence did not support -- useful for judging how far to trust the rest.
- `possible_explanation` is never a confirmed cause.
- `report_sha256` ties the assessment to the exact report it read; if the report is rebuilt,
  run the assessment again.

## How to run it
`python3 platform/lib/workload_assessment.py <db> <scope> [--run <run id>]` (uses API credit;
run on request only). The report page (next step) will have a button for it.
