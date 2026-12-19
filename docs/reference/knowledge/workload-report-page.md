# Workload Report window

**Design** (built 3 November 2026; tested with made-up report data in a real browser and through
a copy of the gateway; not yet with a real workload run).

## Where
DATABASE panel -> **REPORT** (Kubernetes and the clouds, under WORKLOADS) opens
`http://localhost:9999/workload-report?scope=<scope>&db=<database>`. The list at the top holds
every saved workload run on that scope, newest first; "(no report data yet)" means the run's
evidence is saved but the report data has not been built.

## Buttons
- **Rebuild data**: runs `platform/lib/workload_report.py` for that run (read only; asks the
  monitoring tools for the same period).
- **AI assessment**: runs `platform/lib/workload_assessment.py` for that run (read only; the
  model gets the figures and no tools; uses API credit; asks first).
- **Save as PDF**: the browser's print view (light theme, A4); choose "Save as PDF".

## What the page shows
The 12 report sections: cover, executive summary, environment, workload and timeline,
performance, database health, infrastructure (with storage and activity), observability
evidence (tool readings, tests during the run, historical screenshots), AI insights,
findings and recommendations, limitations (with the A-F coverage), conclusion.
- Every figure comes from report.json; AI statements come from ai.json, each with its label and
  evidence ids. Statements RunShore rejected are listed apart, folded.
- If the report data was rebuilt after the AI assessment, the page says the assessment is out of
  date (fingerprints differ).
- Historical screenshots: only on the local scope, from that database's
  `docs/demos/story/kubernetes/<NN>-deploy-<db>` folder, in capture order, each marked
  HISTORICAL with its capture time. They are not measurements of the run.

## Gateway routes (ui/frontend/src/server/proxy.js, dbplat-workload-report-page)
`GET /api/reports/list?scope=`, `GET /api/reports/data?scope=&db=&run=`,
`GET /api/reports/historical-image?scope=&db=&name=`, `POST /api/reports/build`, `POST /api/reports/assess`.
Inputs are checked against fixed lists (scope, database) and the run-id pattern; images only from
the one demo folder. Changes to proxy.js need a gateway restart (port 9999).
