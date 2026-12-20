# Platform changes, 2 to 7 November 2026

What changed in RunShore this week, why, and where it lives: symptom, cause, what the platform
does now, files. Earlier: `docs/history/2026-W44-part2-platform-changes.md`. Summary of the
fortnight: `docs/history/2026-10-24_to_2026-11-07-summary.md`.

No release was tagged this week. The work was committed locally on 7 November:

| Commit | Change |
|---|---|
| 4a9dc36 | Checkpoint: all work since v2.5.17 (tracked changes + untracked source) |
| d4cb8aa | Release scripts: version from the latest tag, changelog in `docs/CHANGELOG.md` |
| 8807a66 | Learn tab, UI polish and RunShore branding |
| e89ac73 | manage-stack: `RUNSHORE_KNOWLEDGE_DIR` only when `knowledge_bundle/` exists |
| 37f8f85 | Ask AI knowledge sources tracked in git (moved out of `patch_scripts/`) |
| e22c733 | `.gitignore`: always ignore `tools/secure.sh` |

## Workloads, failover under load, and measurement (2 November)

### Workloads reconnect after a failover
Each workload client now follows the new primary by itself:
- PostgreSQL: the loop connects through `platform-postgres-rw`.
- MySQL: sysbench connects through `pxc-db-haproxy`, with `--mysql-ignore-errors=all`.
- MongoDB: the client uses the replica-set URI.

### Failover and replication keep a running workload
- `scripts/runtime/stop_inflight.sh --keep-workload` is passed by the six failover and replication scripts.
- PITR, assessment and Reset Stack still stop the workload.
- Tests that start under load are recorded in `runtime/results/under_load.jsonl`.

**First result (PostgreSQL, local Kubernetes):**
- Failover PASS in 1m18s. pgbench stopped for 32s, reconnected by itself, and the run was below the
  normal 1m27s.
- Replication PASS in 13s, with a dip to 73% for 25s.
- Splunk agreed with these figures.
- New Relic goes negative at a failover, because the counter restarts on the new primary.

### Insights and TIMINGS v2
**Insights:**
- Covers the whole run, across test outages; a stop counts as 0 ops/s.
- Compares against an honest "normal" baseline.
- Shows its charts in ACTIVITY.

**TIMINGS v2:**
- Every run counts.
- A refusal within 5 s is shown as "did not start".
- Under-load runs are compared only with each other.
- Shows the last 30 days by default, or all time.
- Has pass-rate, typical-duration and trend charts with drill-down.
- Colours: PostgreSQL #3987E5, MySQL #D95926, MongoDB #199E70, Sybase #C98500.

### The Workloads window
- Files: `ui/frontend/public/workload-monitor.html`, `/api/workloads/monitor/data` and `/api/workloads/monitor/procs`.
- Shows status, live figures, a chart, members, the primary, PostgreSQL replication lag, tests, Insights,
  pods, processes inside the cluster (`kubectl exec ps`, with a `/proc` fallback), Mac processes and the log.
- It redraws only on change and keeps the last good reading per pod. It polls every 10 s, at most 4
  requests at a time.

## Ask AI: evidence and interpretation (2 and 3 November)

### Evidence Source Registry
- Defined in `shared/config/evidence_sources.json`.
- Ask AI reads original files at their original paths, without copies; one source can serve many topics.
- The original source timestamp is the only chronology. Discovery and read times are never substituted.
- The backend was rebuilt and restarted on this build on 2 November, confirmed 3 November.

### Ask AI interprets, not only quotes
**Before:** answers listed what the evidence said and stopped ("that is my inference, the log does not say").

**Now** (`ui/backend/ai/interpretation.go`):
- Ask AI gives a reasoned conclusion with a stated confidence.
- The conclusion is labelled as interpretation and never presented as observed fact.
- Every grounding rule in `prompt.go` still applies.

### Ask AI said "0 Ready members" after MongoDB had recovered (3 November)
**Cause:** DIAGNOSTICS output was shown on screen but never saved, so Ask AI only had older evidence.

**Fix:**
- DIAGNOSTICS output is saved as evidence for the registry.
- Freshness rules make the newest observation win.

## The Workload Insights and Assessment Report (3 to 5 November)

The audience is recruiters, SRE and platform hiring managers, and potential customers. MySQL came
first, with the same framework for PostgreSQL, MongoDB and Sybase.

**Decisions (3 November):**
- Every database's workload has a default run time, and STOP is still available.
- Database stats come from a RunShore-owned sampler that runs with the workload, with no dependency
  on Splunk, PMM or New Relic.
- PDF export uses print styling and the browser's Save as PDF.

**Parts:**
1. `platform/lib/workload_sampler.py` records what one run did as evidence: rates, latency, CPU and
   memory per container.
2. `platform/lib/workload_report.py` turns the run into figures, using the metric map per database in
   `shared/config/report_metrics/<db>.json`.
3. `platform/lib/workload_assessment.py` writes the AI assessment.
   - It is read-only and gets the report's figures only.
   - Every claim must point to a figure.
4. A report page in the browser, with PDF export.

### MongoDB CrashLoopBackOff: "createUser requires authentication" (3 November)
**Cause:** an interrupted replica-set setup left MongoDB half-initialised.

**Diagnosis:** read-only kubectl checks.

**Recovery:** restart Docker Desktop, then redeploy MongoDB.

### Failed MongoDB operations counted as throughput (open, "change 8")
**Symptom:** a validation run showed failed YCSB operations counted in ops/s.

**Agreed in principle, not built yet:**
- Exclude failures from throughput.
- DEPLOY waits for the ready state, and tests wait for ready.

## Documentation and demo apps (3 to 5 November)

- **Capabilities and Repository Guide** for the documentation author. It labels every claim as
  VERIFIED, IMPLEMENTED, PARTIAL, PLANNED or UNVERIFIED.
- **Product name:** RunShore, subtitle "AI Assisted Database Assessment Platform". Docs don't
  present Docker as a scope; Docker is mentioned only as what minikube runs on.
- **Publishing:** published docs go to the GitHub repo (not live yet) and a Docs Pack folder.
- **Client demo apps** in `tools/client-apps`, with start/stop scripts:
  - WordPress with MySQL
  - IDURAR with MongoDB
  - Django with PostgreSQL

## UI polish, LEARN and branding (5 to 7 November)

### UI text too small and fonts mixed
**Causes:**
- Two `!important` style blocks were stacked on top of each other and shrank the text.
- `--font-sans` was used but never defined, because `styles/tokens.css` is not imported. Monospace leaked
  into feed buttons.

**Fix:**
- One typography block in `App.jsx` (`data-runshore-typography="v3"`): 12 px for all text and
  controls, 18 px for the title, 11 px for captions.
- `:root { --font-sans: system-ui, ... }` defines the font.
- Button labels use title case.

### Panels and button rows did not line up
**Causes:**
- The centre card wasn't flexing.
- The SCOPE/PLATFORM row had an 11 px padding mismatch.
- The button rows had different widths.

**Fix:**
- `.runshore-btn-row`: both right-hand rows are 500 px wide with equal buttons, so their edges line up.
- The Observability panel stretches to the bottom of its column.

### LEARN tab
What RunShore has learned, browsable and searchable.

**Backend** (`ui/backend/ai/learn.go`):
- Routes: `GET /api/v1/learn/index`, `/doc?file=` and `/search?q=`.
- Read-only, Markdown only, confined to `docs/` and `patch_scripts/`.
- Secrets masked; empty and unfilled template files hidden.

**Frontend** (`LearnTab.jsx`):
- Library grouped by kind, a search box and a reading pane.
- Markdown is rendered as React elements, never as raw HTML.

**Fixes after first use:**
- **Double scrollbar and a gap below the lists.** Cause: the feed box kept `maxHeight: 340px`. Fix: on LEARN
  the feed box fills the card, and each list scrolls on its own.
- **The centre column pushed the side panels when a search line was long.** Fix: `minWidth: 0` on the centre column.
- **Identical documents and results were listed twice.** Fix: they are shown once.
- **The reading pane kept an old document during a new search.** Fix: it clears when a new search starts.

### Discovery feed and chips
- Clear sits next to Copy Log in the feed header, with no emojis.
- Chip values are uppercase (LOCAL, KUBERNETES).

### Branding
- **Primary logo:** the waves mark (blue and green waves in a rounded square) with "RunShore", the platform
  name and the tagline stacked (`public/runshore-logo.svg`).
- **Horizontal logo:** mark, RunShore, a divider and Database Assessment Platform on one row
  (`public/runshore-logo-horizontal.svg`).
  - The app header uses it, with the tagline "Assess · Observe · Learn · Decide" underneath.
  - It is also for website navigation.
- **Browser tab:** shows "RunShore" with `runshore-mark.svg`.

## Release engineering and repository safety (7 November)

### A test "failed" only because of how it was run
**Symptom:** `TestRepositoryDockerDiskSpaceDemonstration` returned no results.

**Cause:**
- The Go tests ran in a copy of `ui/backend` with the rest of the repo symlinked beside it.
- The knowledge search skips symlinks, and `filepath.WalkDir` on a symlinked root finds nothing.

**Fix:** none needed in the code. Run the tests in the real repo; they all pass. Later scripts do so.

### release.sh needed root VERSION and CHANGELOG.md, which were removed
**Fix:**
- `release.sh` takes the current version from the latest `vX.Y.Z` tag and writes the new section into `docs/CHANGELOG.md`.
- `test_release.sh` checks the version in `RELEASE-MANIFEST.md`.
- It finds the changelog in `docs/`, or at the root for older packages.
- A practice release in a throw-away clone produced v2.5.18 cleanly.

### RUNSHORE_KNOWLEDGE_DIR pointed at a folder that does not exist
**Cause:** `knowledge_bundle/` only exists in release packages; `package_release.sh` builds it.

**Fix:**
- manage-stack sets the variable only when `knowledge_bundle/docs` exists.
- At start-up it prints which sources Ask AI and Learn use.

### A release package could not build its Ask AI knowledge bundle
**Symptom:** packaging would stop with "approved Ask AI knowledge bundle could not be built".

**Cause:**
- The bundle is built from `knowledge/manifest.txt`, but `.gitignore` excluded all of `knowledge/`.
- 12 of the 42 approved files lived in `patch_scripts/`, which is never committed.
- Packages are built from git, so neither was there.

**Fix:**
- 3 incident notes moved to `docs/troubleshooting/`.
- 4 support scripts moved to `tools/support/`, and 5 SQL examples to `tools/support/sql/`.
- The manifest was updated and committed.
- `.gitignore` re-includes only the manifest and `tools/support/`.
- Tests, eval cases and `docs/troubleshooting.md` use the new paths.

**Proof:** a fresh clone builds the bundle (42 files) and passes the Go tests.

### The fresh-clone check found 4 more private sources
**Symptom:** on a fresh clone the eval test reported missing sources. The Ask AI eval cases cited
4 more `patch_scripts/` files, and all 4 fail the bundle's secret check.

**Decision:** the 4 files stay private.

**Fix:** the eval source check skips `patch_scripts/` sources only when that folder is absent, as in a fresh
clone or a release package. On the developer's Mac they are still checked.

### `.gitignore` allowed tools/secure.sh to be tracked
**Cause:** a `!/tools/secure.sh` line re-included the private backup tool. A plain `git add -A` would have
picked it up.

**Fix:**
- The line was removed.
- `/tools/secure.sh` is listed in the "Secrets -- always ignored (keep LAST)" block.

## Open items (7 November)

- Push the local commits.
- Decide whether `docs/demos` (235 MB) is committed.
- MongoDB "change 8".
- MySQL and MongoDB failover under load, and MySQL HA on a cloud.
- PITR tests should write their own start time.
- Workloads window colours.
- Ask AI tool for Kubernetes monitor state.
- `scripts/install/install_prereqs_macos.sh` has an uncommitted change under review (sudo asked once; Maven
  PATH check).
