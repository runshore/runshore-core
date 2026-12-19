# 04 Operational Validation and Evidence Report

_Markdown copy of docs/Database_Assessment_Platform_V1_Showcase/04_Operational_Validation_and_Evidence_Report.docx, made so Ask AI and LEARN can read it (they read Markdown only). The Word file stays the original._

**ENGINEERING SHOWCASE / VERSION 1**

Operational Validation & Evidence Report

Chronological summary of PITR, failover, replication and teardown runs

<table>
<tbody>
<tr class="odd">
<td><p><strong>AUDIENCE</strong></p>
<p><strong>Engineering managers • Reliability reviewers • Interview panel</strong></p></td>
</tr>
</tbody>
</table>

Prepared: 28 October 2026 | Prepared by: \[REPOSITORY OWNER\] | Source: captured repository paths and timestamped operational evidence

*Privacy note: personal names, local home paths, AWS account identifiers and account-specific ARNs are replaced with placeholders. No credential values are included.*

# Executive readout

The supplied evidence demonstrates real operational recovery exercises, not only deployment smoke tests. The strongest proofs include MySQL customer-order validation after restore, a MongoDB primary-election test with a surviving marker, PostgreSQL replication marker equality, and a PostgreSQL PITR timing record consistent with a multi-minute execution.

<table>
<tbody>
<tr class="odd">
<td><p><strong>Evidence standard</strong></p>
<p>A claim is treated as verified only when the captured output includes an explicit PASS/success and a relevant validation assertion. Resource snapshots and warning logs are reported as observations, not automatically as failures.</p></td>
</tr>
</tbody>
</table>

# Chronological evidence timeline (UTC)

| **UTC time**                            | **Operation / engine**            | **Observed outcome**                | **Evidence and interpretation**                                                                                                                                                                                                                     |
| --------------------------------------- | --------------------------------- | ----------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 2026-10-27 02:58:34–02:59:25            | PostgreSQL async replication      | SUCCESS; 50.33s                     | Marker committed on primary and read on replica; values matched; replica in recovery/read-only state; replay delay approximately 9.35s.                                                                                                             |
| 2026-10-28 09:30:32–09:31:37            | MongoDB failover                  | PASS; 64.46s                        | Original primary removed; new primary elected and writable; marker survived; replica set returned to 3/3 ready members. Pre-run cleanup also logged an authorization failure when attempting to drop a test collection, which should be cleaned up. |
| 2026-10-28 11:15:06–11:17:49            | MongoDB PITR                      | PASS; 163s                          | Assessment evidence contains explicit start/end timestamps and the result ledger records a meaningful duration.                                                                                                                                     |
| 2026-10-28 13:59 and 14:07              | PostgreSQL PITR (earlier records) | PASS, but duration recorded as 0–1s | These records were known to under-report a multi-minute run. Treat the outcome and timing fields separately; the old durations are not reliable runtime measurements.                                                                               |
| 2026-10-28 14:44 (run ID suffix 144408) | PostgreSQL PITR after timing fix  | PASS; 526s reported                 | Later validation recorded Start and Timestamp in evidence and a matching 526-second ledger duration. This is the clearest proof that the timing correction worked for PostgreSQL.                                                                   |
| 2026-10-28 20:01:16–20:10:14            | MySQL/PXC PITR                    | PASS; 8m 57.78s                     | Real backup and restore completed. Orders 5001, 5002, 5003 and marker order 9999 were present; order 10000 was absent as expected. Final status was success.                                                                                        |
| 2026-10-28 21:15–21:18                  | MySQL pod/TLS/Galera snapshot     | Needs follow-up                     | Two PXC pods were 3/3 ready, one was 2/3. mysql\_main reported TLS support; mysql\_admin explicitly reused its TLS configuration. All three logged missing grastate.dat/default-state messages during this restart/recovery window.                 |
| 2026-10-28 21:22:56–21:26:00            | MySQL AWS teardown                | SUCCESS; 3m 4.79s                   | MySQL namespace/PXC resources, PVCs, backup S3 bucket and the dedicated backup IAM user were deleted. This verifies teardown, not a full fresh rebuild.                                                                                             |
| 2026-10-28 21:47:27–21:49:42            | Splunk teardown                   | SUCCESS reported                    | The capture contains interleaved terminal/editor content; rely on the explicit operation summary rather than treating every pasted shell line as a clean audit record.                                                                              |

# Database-by-database coverage matrix

| **Database**      | **PITR assessment**                            | **HA / failover**                                                                                                     | **Replication**                                                                                                                 | **Evidence status**                                                  |
| ----------------- | ---------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------- |
| MySQL / PXC       | PASS (8m57.78s, 28 Oct 20:01 UTC)              | Earlier lifecycle/evidence exists; the post-restore 21:15 snapshot later showed one pod at 2/3 ready before teardown. | Supporting logs exist; this report does not certify every current run.                                                          | Strong PITR data-assertion evidence; rebuild is not yet certified.   |
| PostgreSQL / CNPG | PASS (526s, 28 Oct 14:44 reported)             | Captured CNPG failover evidence says surviving instance promoted and cluster returned to 3 ready instances.           | PASS (50.33s; marker equality; recovery state validated).                                                                       | Good evidence; ensure latest dashboard shows same duration.          |
| MongoDB / PSMDB   | PASS (163s, 28 Oct 11:17 UTC)                  | PASS (64.46s; new primary; marker survived; 3/3 recovered).                                                           | A previous clean-start failed to drop a test collection due to authorization; verify that this does not remain in current runs. | Good PITR and failover evidence; cleanup authorization merits a fix. |
| Sybase            | No AWS PITR overall record in reviewed ledger. | Not certified from the reviewed evidence.                                                                             | Not certified from the reviewed evidence.                                                                                       | Do not claim parity without fresh evidence.                          |

# PITR data validation detail: MySQL

The MySQL assessment uses an explicit customer-order scorecard rather than treating “restore job completed” as enough. In the captured run, the restored dataset had the expected orders 5001, 5002, 5003 and 9999, while 10000 was absent. Each assertion was marked PASS and the assessment finished successfully at 2026-10-28 20:10:14 UTC.

| **Order / marker**         | **Expected after recovery** | **Observed** | **Result** |
| -------------------------- | --------------------------- | ------------ | ---------- |
| 5001                       | Present                     | Present      | PASS       |
| 5002                       | Present                     | Present      | PASS       |
| 5003                       | Present                     | Present      | PASS       |
| 9999 (PITR marker)         | Present                     | Present      | PASS       |
| 10000 (post-target record) | Absent                      | Absent       | PASS       |

# Observed issues and their implications

| **Observation**                                                               | **Impact**                                                                                                                                           | **Required disposition**                                                                                                                                                                     |
| ----------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Malformed binlog-trimming URL: \`https://s3.euus-east-1west-2.amazonaws.com\` | Binlog trimming was skipped; log stated PITR restore would only be slower. The assessment can pass while maintenance/retention cleanup does not run. | Fix region/endpoint composition and add a test asserting the constructed endpoint; then verify trimming against the intended bucket.                                                         |
| Legacy result durations 0–1 seconds for multi-minute runs                     | Dashboards and comparisons can be misleading even where PASS is correct.                                                                             | Test evidence Start/Timestamp -\> ledger -\> publisher -\> dashboard for each engine, including a known-duration fixture.                                                                    |
| MySQL PXC 2/3 readiness and grastate.dat warnings after recovery              | Indicates transient/recovery state that needs a final stable-health check; not enough evidence to diagnose root cause.                               | Before v1 certification, capture the affected container’s readiness probe/events and a later 3/3 + WSREP Primary/Synced snapshot. Avoid changing TLS based only on the mysql\_admin warning. |
| MongoDB failover clean-start auth error                                       | A collection cleanup failure occurred before a failover test that subsequently passed. This weakens run hygiene and may leave stale test data.       | Align test identity privileges with intended cleanup scope, or make cleanup idempotently detect absence/authorization while preserving a clear failure signal.                               |
| Full rebuild not proven                                                       | The MySQL destroy succeeded and deleted the bucket and IAM user, but a later clean setup+deploy+PITR cycle is not included here.                     | Demonstrate destroy -\> provision -\> deploy -\> secret sync -\> backup -\> restore -\> evidence in an isolated, disposable environment before claiming rebuild certification.               |

# How to verify the evidence chain

1.  Assessment output contains an explicit overall verdict and validation assertions.

2.  Evidence contains Start and Timestamp fields with UTC semantics.

3.  The ledger record has the same run ID, verdict, start/end and duration; time fields are plausible for the operation.

4.  Publisher emits the corresponding database/scope/test labels and duration value.

5.  Dashboard time range includes the run timestamp and the query matches the emitted labels.

6.  Screenshots and exported logs are redacted before external sharing.

# Evidence source index (relative paths)

  - \`db-platform/mysql/runtime/evidence/aws/assessment\_20261028\_200953\_result.txt\` — MySQL customer-order PITR scorecard for the successful 20:01 UTC run.

  - \`db-platform/postgres/runtime/evidence/aws/assessment\_20261028\_144408\_result.txt\` — reported PostgreSQL timing-fix validation run.

  - \`db-platform/mongodb/runtime/evidence/aws/assessment\_20261028\_111749\_result.txt\` — MongoDB PITR, 163 seconds.

  - \`runtime/failover/mongodb/kubernetes/failover\_20261028\_093045/result.txt\` — MongoDB failover evidence.

  - \`runtime/replication/postgres/kubernetes/replication\_20261027\_025846/result.txt\` — PostgreSQL replication scorecard.

  - \`runtime/results/results.jsonl\` — shared append-only test/check ledger, including evidence paths and durations.

  - Captured operational logs: assessment, replication, failover, deploy and destroy text files dated 27–28 October 2026; absolute paths and account identities redacted in this pack.
