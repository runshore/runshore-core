# RunShore knowledge notes

Written 2 November 2026 from the working sessions that built these features.
They explain how RunShore behaves and why, so answers do not have to guess.

How to read them:
- **Verified** = seen working on the real platform; the note says what showed it.
- **Design** = how it is built to work; not yet proven on every database or scope.
- **Observed** = seen once; treat as likely, not certain.

These notes describe intent and past results. They are not live state: for "is it
working now", check current evidence, logs or the cluster. If a note and newer
evidence disagree, the newer evidence wins, and the note is out of date.

Files:
- insights-how-it-works.md - the Insights report: "normal" throughput, dips, stops, tool readings
- timings-how-counted.md - the scoreboard TIMINGS: what counts, pass rate, typical time
- tests-under-load.md - which tests keep the workload running, how workloads reconnect
- workloads-window.md - the WORKLOADS window: what each part shows and where it comes from
- known-harmless-messages.md - messages that look alarming but are expected
- evidence-and-ask-ai.md - the evidence registry, its rules, and how to search widely
- build-and-restart.md - rebuilding after a code change and what needs restarting
- workload-evidence.md - the workload sampler: what each run saves, where, and how to read it
- workload-report-data.md - the Workload Report data: what each figure means, units, p95, limitations
- workload-ai-assessment.md - the AI assessment: what the model gets, labels, RunShore's checks, rejected findings
- workload-report-page.md - the REPORT window: sections, buttons, historical screenshots, gateway routes
- diagnostics-evidence.md - DIAGNOSTICS saved as evidence; how Ask AI judges current state (capture time, 15 min)
- secure-database-connections.md - TLS: how RunShore connects to PostgreSQL and MySQL, what is verified, what is planned
