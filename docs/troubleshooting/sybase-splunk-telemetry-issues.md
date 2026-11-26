# Sybase → Splunk telemetry: issues and fixes

**Date:** 13 October 2026
**Scope:** Docker scope, SAP ASE 16.1 (`sybase-assessment`), Splunk 10.4.3 (`splunk-assessment`), Linux test machine (`dbplat-linux`), release v2.2.17
**Outcome:** Sybase logs now reach Splunk, and REGISTER proves it end to end.

---

## Summary

Sybase was "registered" with Splunk and REGISTER reported PASS, but no Sybase log ever arrived in Splunk. Three separate problems hid each other:

1. The collector read the wrong source, so it had nothing to send.
2. REGISTER's validation was not a real check, so it passed anyway.
3. Our own token checks were too strict, so REGISTER failed once the platform's real token was used.

Before any of that could be seen, Splunk itself had to run in the Linux test machine. That surfaced four platform issues, listed at the end.

---

## 1. The collector read the wrong source

| | |
|---|---|
| **Symptom** | Collector `sybase-splunk-collector` up for an hour; Splunk held only 2 events, both `_json` test events. |
| **Evidence** | The collector reached Splunk HEC (`splunk-assessment:8088` → 200), but `docker logs sybase-assessment` had **0 lines** in the last hour. |
| **Root cause** | SAP ASE writes its log to an **errorlog file inside the container** (`/opt/sap/ASE-16_1/install/SYBASE.log`), not to the container output. The collector followed `docker logs`, which for ASE is empty. |
| **Fix** | REGISTER finds the errorlog (`/opt/sap/ASE-*/install/<SERVER>.log`, excluding the Backup Server's `*_BS.log`). The collector follows it with `docker exec … tail -n 0 -F`. |

The fixed collector also:
- sends only new lines, so re-registering never duplicates events;
- restarts with Docker (`--restart unless-stopped`);
- picks the log up again if Sybase restarts;
- tags each event with `sourcetype=sybase:ase:errorlog`, `source=<errorlog path>` and `host=sybase-assessment`.

**Why Sybase differs from the others:** the MySQL, PostgreSQL and MongoDB images log to the container output, so `docker logs` works for them. ASE is the exception, so the collector had to read the file instead.

## 2. REGISTER passed without proving anything

| | |
|---|---|
| **Symptom** | REGISTER ended with `[PASS] Splunk HEC accepted Sybase registration event.` while nothing was forwarded. |
| **Root cause** | Two steps only looked as if they checked the forwarding. Step 6 ran `echo` through `docker exec`, which never appears in the container's log. Step 7 sent a **made-up event** straight to Splunk. That event proves Splunk is up, not that Sybase logs flow; it was the second `_json` event. |
| **Fix** | REGISTER writes a unique check line into the ASE errorlog, then searches Splunk for it (up to 60 seconds) and passes only if it is found. If it fails, it shows the collector's last log lines. |

## 3. Token checks: one too strict, then one of mine wrong

| | |
|---|---|
| **Symptom** | `[ERROR] Splunk HEC token is malformed` |
| **Root cause** | Splunk DEPLOY generates a **36-character hex token without dashes**. The original check required exactly that, which was correct. My first "fix" accepted only the standard formats (32 hex characters, or 36 with dashes), so it **rejected the platform's own token**. The error showed "length 36", which made the mistake clear. |
| **Fix** | Accept 32–64 letters, digits or dashes; Splunk accepts that token as it is. On failure, show only the **length**, never the value, and advise re-running Splunk DEPLOY. |
| **Lesson** | Validate against what the platform actually produces, not against an assumed standard. |

## Verification

REGISTER in the Linux machine:

```
[PASS] Sybase container: sybase-assessment
[PASS] Splunk container: splunk-assessment
[PASS] ASE errorlog: /opt/sap/ASE-16_1/install/SYBASE.log
[PASS] Sybase Splunk collector started.
[PASS] Sybase Splunk collector running.
[PASS] Sybase errorlog line found in Splunk (index=main sourcetype=sybase:ase:errorlog).
```

In Splunk (`index=* sourcetype="sybase:ase:errorlog"`, All time), real ASE events arrived, including:
- `Database 'assessmentdb' has been created with success.`
- `Backup Server SYB_BACKUP started successfully.`
- `Error: 7215, Severity: 18` / `Can't send to site 'SYB_BACKUP'` / `nspacket: send, Connection refused`

The 7215 error is real but transient: ASE tried to reach its Backup Server a moment before it finished starting. This is exactly the kind of event an assessment should surface.

Committed: `86b3008` *Sybase → Splunk (Docker): follow the ASE errorlog; prove delivery end to end.*

---

## Platform issues met on the way (before Sybase telemetry could be tested)

| # | Issue | Root cause | Fix |
|---|---|---|---|
| P1 | Splunk exit 5: *No space left on device* | Docker Desktop's virtual disk was capped at 125.7 GB and full. | Disk limit raised to 228 GB; test leftovers cleaned. |
| P2 | Splunk crashed every ~13 s (signal 6) | In the Docker-in-Docker test machine, containers saw no memory size (`memory.max` missing). Splunk aborts when it can't read it (`ContainerInfo::available_memory_size_in_bytes`). Test machine only; clients are not affected. | The stage script starts the machine with `--init` and passes the memory controller down before its Docker starts. Splunk is also pinned to the tested **10.4.3** instead of `latest`, for consistency. |
| P3 | Splunk "Unauthorized" during DEPLOY | The old settings volume kept the admin password from an earlier install; the fresh release generated a new one. | Test volumes cleared. **Open:** keep the Splunk password stable across reinstalls and upgrades. |
| P4 | `localhost:18000` "connection was reset" | The stage script forwarded the machine's 8000/8088, but Splunk on Docker scope uses 18000/18088. | The stage script forwards 18000/18088. |

---

## Consistency follow-up (all databases)

The same weak validation was found in other databases' Splunk REGISTER:

| Database | Log source | Old validation |
|---|---|---|
| MySQL | `docker logs` | made-up event |
| PostgreSQL | `docker logs` | made-up event |
| MongoDB | `docker logs` | none |
| Sybase | errorlog file (fixed) | real check (fixed) |

**In progress** (`splunk_register_prove_all.sh`):
- One shared check, `observability/splunk/registration/docker/lib/prove_delivery.sh`, used by all four databases.
- MySQL and PostgreSQL events tagged `mysql:docker` / `postgres:docker` with `host`.
- All collectors restart with Docker and report Splunk errors instead of hiding them.
- All four accept the token Splunk DEPLOY actually generates.

## Open items

- Keep the Splunk admin password stable across reinstalls and upgrades (P3).
- Check that the MySQL, PostgreSQL and MongoDB OTel **metrics** pipelines actually land in Splunk. They send to `main`, an event index, which may reject metrics.
- Sybase → New Relic telemetry was not covered by this work.
