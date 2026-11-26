# Runbook: Charting PostgreSQL `blocks_read` from OpenTelemetry in Splunk

**Scope:** Docker scope, database assessment platform
**Date verified:** 2026-09-30
**Status:** Working end-to-end (verified against live Postgres counters)

---

## 1. Summary

Goal: chart per-table PostgreSQL block I/O (`postgresql.blocks_read`) in Splunk, split by table and read/hit type, as a per-minute rate.

The first query returned no results. Six issues were found and fixed along the way. The final query works. Its output was verified by comparing Splunk's values with `pg_statio_user_tables` in Postgres directly.

---

## 2. Environment

| Component | Value |
|---|---|
| Postgres container | `postgres-assessment` (image `postgres:17`, port 5432) |
| OTel collector container | `postgres-splunk-otel` (image `quay.io/signalfx/splunk-otel-collector:0.157.0`) |
| Helper container | `postgres-splunk-collector` (image `docker:cli`) |
| Splunk | Splunk Enterprise 10.4.3, Web UI at `localhost:18000` |
| Index / sourcetype | `index=main`, `sourcetype="postgres:otel"` |
| Database / table observed | `assessmentdb` / `public.customer_orders` |
| Scrape interval (observed) | ~10 seconds |

### How the data looks in Splunk

- Metrics arrive as **events** in an event index, not in a metrics index.
- The metric value is stored in a field named `metric_name:postgresql.blocks_read`. The colon in the name means it has to be quoted.
- Useful fields: `postgresql.database.name`, `postgresql.table.name`, `db.system`, `service.name`, `service.instance.id`, `metric_type`.
- `host = unknown` on every event, because the exporter doesn't set a host.

---

## 3. Final working query

```spl
index=main sourcetype="postgres:otel"
| where isnotnull('metric_name:postgresql.blocks_read')
| rename "metric_name:postgresql.blocks_read" as blocks_read,
         "postgresql.table.name" as tbl,
         "postgresql.database.name" as db
| where like(extracted_source, "%_read") OR like(extracted_source, "%_hit")
| eval series=coalesce(db,"no_db").".".coalesce(tbl,"no_table").":".extracted_source
| bin _time span=1m
| stats max(blocks_read) as v by _time series
| streamstats current=f window=1 last(v) as prev by series
| eval delta=if(isnull(prev) OR v<prev, 0, v-prev)
| timechart span=1m sum(delta) as blocks by series limit=20 useother=f
```

**Output:** one column per series (for example `assessmentdb.public.customer_orders:heap_hit`) and one row per minute. Each value is the number of blocks accessed during that minute.

### What each step does

| Step | Purpose |
|---|---|
| `where isnotnull(...)` | Keep only `blocks_read` events. Single quotes are correct inside `where`/`eval`. |
| `rename` | Remove colons and dots from field names so later commands don't need quoting. |
| `where like(extracted_source, ...)` | Keep `*_read` and `*_hit` series (the OTel `source` attribute; see Issue 2). |
| `eval series=...` | Build a unique key per database, table and source. `coalesce` stops null fields from silently dropping events. |
| `bin` + `stats max` | Reduce each series to one value per minute. |
| `streamstats ... last(v) as prev` | Get the previous minute's value for the same series. |
| `eval delta=...` | Convert the cumulative counter into a per-minute increase. The first point and counter resets become 0. |
| `timechart` | Pivot into one column per series for charting. |

### Quick check: latest raw counter values

Use this to compare Splunk against Postgres:

```spl
index=main sourcetype="postgres:otel"
| where isnotnull('metric_name:postgresql.blocks_read')
| rename "metric_name:postgresql.blocks_read" as blocks_read
| stats latest(blocks_read) as latest_value latest(_time) as last_seen by extracted_source
| convert ctime(last_seen)
```

---

## 4. Issues found and fixes

### Issue 1: `timechart` returned 0 rows although events matched

- **Symptom:** "520 of 2,469 events matched", Statistics (0), "No results in current time range."
- **Cause:** `sum('metric_name:postgresql.blocks_read')`. Single quotes mean "field name" only in `eval` and `where`. Inside `stats`/`timechart` functions, the quotes become part of the field name, and no such field exists.
- **Fix:** `rename` the field to a plain name first, then use `sum(blocks_read)`. Double quotes inside `sum()` also work.

### Issue 2: OTel attribute `source` collides with Splunk's `source`

- **Symptom:** every event shows two `source` values: `postgres` (Splunk metadata) and `heap_read`/`idx_hit`/etc. (the OTel attribute).
- **Cause:** the `postgresql.blocks_read` metric has an OTel attribute called `source`, which is also a reserved Splunk field.
- **Behavior:** Splunk puts the OTel value in a separate field called `extracted_source`, which has 8 values: `heap_read`, `heap_hit`, `idx_read`, `idx_hit`, `toast_read`, `toast_hit`, `tidx_read`, `tidx_hit`.
- **Fix:** filter and group on `extracted_source`, not `source`.

### Issue 3: `| search extracted_source="*_read"` made the whole search return 0 events

- **Symptom:** "0 of 456 events matched". Nothing got past the initial event retrieval.
- **Probable cause:** Splunk's search optimizer moves a later `| search field=value` step into the initial retrieval. `extracted_source` only exists after search-time processing, so the early filter matches nothing. This was inferred from the behavior and was not confirmed through the Job Inspector.
- **Fix:** use `| where like(extracted_source, "%_read")` instead. This worked right away (372 events).
- **Fallback, if needed:** add `| noop search_optimization=false` after the first line.

### Issue 4: filter placed after `timechart`

- **Symptom:** a query that had been working returned 0 results after the hit/read filter was added.
- **Cause:** the new `where like(extracted_source, ...)` was appended after `timechart`. After `stats`/`timechart`, only the group-by and aggregate fields remain, so `extracted_source` no longer existed.
- **Fix:** replace the earlier filter line instead of appending a new one at the end.
- **Rule:** filter on raw event fields before any `stats`/`timechart`.

### Issue 5: typos in pasted queries

- `sort 0 _time$` (a stray `$`) and a trailing `$$` both appeared when queries were pasted into the Splunk search bar. Look for stray characters at line ends when a query suddenly breaks.

### Issue 6: `blocks_read` is a cumulative counter

- **Cause:** the OTel `postgresql` receiver emits `postgresql.blocks_read` as a monotonic cumulative sum, a running total since the stats were last reset. Summing raw values in a time bucket gives meaningless numbers that mostly reflect how many scrapes landed in the bucket.
- **Fix:** compute per-series deltas (`bin` + `stats max` + `streamstats` + `eval delta`). This is the final query above.

### Defensive changes (precautions, not confirmed bugs)

- Renamed `postgresql.table.name` to `tbl` instead of `table`, because `table` is also an SPL command name.
- Wrapped the name fields in `coalesce()` when building `series`, because a null name field would make `series` null and silently drop all events.
- Replaced `sort 0 _time` + per-event `streamstats` with `bin` + `stats max` + `streamstats` on the reduced data. This is lighter and doesn't depend on event order.

---

## 5. Verification procedure

### 5.1 A flat line of zeros is not necessarily a bug

If every `delta` is 0, the counters may simply not be moving because the table is idle. Check Postgres directly before debugging Splunk.

### 5.2 Read the counters from Postgres

```bash
docker exec postgres-assessment psql -U postgres -d assessmentdb -c \
"SELECT relname, heap_blks_read, heap_blks_hit, idx_blks_read, idx_blks_hit
 FROM pg_statio_user_tables WHERE relname='customer_orders';"
```

These are the same counters the OTel receiver reports.

### 5.3 Generate activity

```bash
PG=postgres-assessment
for i in $(seq 1 20); do
  docker exec "$PG" psql -U postgres -d assessmentdb -c "SELECT count(*) FROM public.customer_orders;" >/dev/null
  docker exec "$PG" psql -U postgres -d assessmentdb -c "SELECT * FROM public.customer_orders ORDER BY random() LIMIT 100;" >/dev/null
done
echo done
```

If you get `role "postgres" does not exist`, check the container's superuser with `docker exec "$PG" env | grep -E 'POSTGRES_(USER|DB)'`.

### 5.4 Compare and diagnose

| Postgres counters | Splunk latest values | Meaning |
|---|---|---|
| Unchanged | Unchanged | The load didn't reach the table. Run one query without `>/dev/null` to see errors. |
| Increased | Unchanged | Collector problem. Check `docker logs --tail 50 postgres-splunk-otel` and the `last_seen` age. |
| Increased | Increased, but the chart still shows 0 | Timing. Widen the time range and re-run. The current minute may not have a new scrape yet. |
| Increased | Increased, and the chart shows a spike | Working. |

### 5.5 Verified result (2026-09-30)

| Counter | Before load | After load (Postgres) | After load (Splunk) |
|---|---|---|---|
| heap_hit | 9 | 89 | 89 |
| heap_read | 0 | 0 | 0 |
| idx_hit | 7 | 87 | 87 |
| idx_read | 2 | 2 | 2 |

Splunk `last_seen` was current, which confirms the whole path from Postgres through the OTel collector and HEC to Splunk.

---

## 6. Interpreting the chart

- `*_hit` means the block was already in Postgres shared buffers (memory).
- `*_read` means the block was not in shared buffers and had to be read from the OS page cache or disk.
- `heap_*` is table data, `idx_*` is indexes, `toast_*` is out-of-line large values, and `tidx_*` is TOAST indexes.
- **Healthy pattern:** the `_hit` series rise with activity while the `_read` series stay near 0. The verified test showed this: about 80 blocks in each of `heap_hit` and `idx_hit`, and no new reads.
- To make the `_read` series move, you need a table larger than `shared_buffers`, or a cold cache (for example after a Postgres restart).

---

## 7. Known gotchas

- **Time zone offset:** Splunk showed data about 1 hour behind the Mac clock (for example, 06:43 in Splunk at 07:43 local). This is the Splunk user's time zone setting (UTC vs BST), not an ingestion delay. Change it under Administrator → Preferences → Time zone.
- **Default series limit:** `timechart` shows only 10 series by default and groups the rest into `OTHER`. The final query uses `limit=20 useother=f`.
- **Multiple instances:** because `host = unknown`, counters from several Postgres instances would be mixed together. When more instances are added, include `service.instance.id` in the `series` key.
- **Multiple tables/databases:** the `series` key already includes the database and table, so identical table names in different databases stay separate.

---

## 8. Optional variants

### Split by read type only (single table)

Replace the `eval series=...` line with:

```spl
| eval series=extracted_source
```

### Disk reads only

Replace the filter line with:

```spl
| where like(extracted_source, "%_read")
```

### If the data moves to a Splunk metrics index

`mstats` handles counters natively and is much faster. This variant has not been tested in this environment.

```spl
| mstats rate_sum(postgresql.blocks_read) as blocks_per_sec
    WHERE index=<metrics_index> source="*_read"
    BY postgresql.table.name span=1m
```

---

## 9. Debugging method that worked

1. **Cut the pipeline back** to the last line that returns results. Add lines back one at a time.
2. **Use `| table`** before the final aggregation to look at intermediate fields (`series`, `v`, `prev`, `delta`).
3. **Check the field sidebar** to see which fields actually exist and how many distinct values they have. This showed the `extracted_source` collision.
4. **Compare with the source of truth** (`pg_statio_user_tables`) before assuming the pipeline is broken.
