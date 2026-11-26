# Incident & Runbook: MongoDB Data Directory Ownership ("Operation not permitted")

**Scope:** Docker scope on macOS (Docker Desktop 4.93.0, VM kernel 7.0.14-linuxkit)
**Date:** 2026-09-30
**Status:** Resolved. `deploy.sh` now repairs ownership automatically. The root cause of the root-owned files is still **unconfirmed** (see section 7).
**Verified:** full MongoDB PITR assessment PASS on MongoDB 8.0.32 after the fix.

---

## 1. Summary

The `mongodb-assessment` container crash-looped with `Restarting (14)`. MongoDB couldn't open its own data files because they had become **owned by root inside the container**. The official `mongo` image runs `mongod` as the `mongodb` user (uid 999), which can't open root-owned files with mode `600`.

The fix normalizes ownership of the data directories to uid 999 before MongoDB starts, then checks that uid 999 can read the data. This now runs on every deploy.

---

## 2. Symptoms

**Container status**

```
mongodb-assessment   mongo:8.0   Restarting (14) 5 seconds ago
```

**MongoDB log (fatal lines)**

```json
{"s":"E","c":"WT","msg":"WiredTiger error message","attr":{"message":{"msg":"__posix_open_file:924:/data/db/WiredTiger.wt: handle-open: open","error_str":"Operation not permitted","error_code":1}}}
{"s":"F","c":"STORAGE","id":28595,"msg":"Terminating.","attr":{"reason":"1: Operation not permitted"}}
{"s":"F","c":"ASSERT","msg":"\n\n***aborting after fassert() failure\n\n"}
```

**How to pull only the errors**

```bash
docker logs --tail 40 mongodb-assessment 2>&1 | grep -E '"s":"(F|E)"' | tail -10
```

**How to tell this apart from similar failures**

| Log message | Cause | This doc? |
|---|---|---|
| `Operation not permitted` on `WiredTiger.wt` | File ownership / access | **Yes** |
| `MongoDB cannot start: Linux kernel versions 6.19 and newer...` | Kernel incompatibility (SERVER-121912) | No. See the version management guide, K-1 |
| Feature compatibility version / incompatible data files | Data from another MongoDB major version | No. See the version management guide, 5.1 |
| WiredTiger checksum / corruption errors | Damaged data files | No |

---

## 3. Diagnosis (evidence collected)

Stop the restart loop first, so MongoDB stops hitting the files:

```bash
docker update --restart no mongodb-assessment && docker stop mongodb-assessment
```

Then run:

```bash
DB=~/platform-orchestration-runtime/mongodb/db

ls -lO@ "$DB/WiredTiger.wt"                                   # macOS flags, owner, xattrs
head -c 16 "$DB/WiredTiger.wt" | xxd | head -1                # can the Mac read it?
docker run --rm -v "$DB":/d alpine sh -c \
  'ls -ln /d/WiredTiger.wt; head -c 16 /d/WiredTiger.wt >/dev/null && echo CONTAINER_READ_OK'
ls -lt "$DB" | head -8                                        # what changed, and when
```

**Observed results**

| Check | Result | Meaning |
|---|---|---|
| macOS flags | `-` (no `uchg`/`schg`) | Not a macOS file lock |
| xattrs | `com.apple.provenance`, `com.docker.grpcfuse.ownership` | Docker Desktop stores the emulated container ownership in an xattr |
| Mac read | OK | The file is intact and readable on the host |
| Container read as root | `CONTAINER_READ_OK` | The bind mount works |
| Ownership inside the container | `-rw------- 1 0 0` (root:root, mode 600) | **Only root can open it** |
| Modification times | All data files changed at 11:12 local | Something wrote to the data directory at 11:12 |
| Largest file | `collection-2-6502112395642768206.wt`, about 4.1 GB | Far bigger than anything the assessment creates |

**Conclusion:** `mongod` runs as uid 999 and can't open root-owned files with mode `600`. Docker Desktop's file sharing layer reports this as `Operation not permitted` (EPERM) rather than `Permission denied`.

**Confirmation test** (reads the file as uid 999, the way `mongod` does):

```bash
docker run --rm --user 999:999 -v "$DB":/d alpine \
  sh -c 'head -c 16 /d/WiredTiger.wt >/dev/null && echo UID999_READ_OK'
```

---

## 4. Manual fix (one-off)

This changes only the emulated ownership, not the data:

```bash
DB=~/platform-orchestration-runtime/mongodb/db

docker run --rm -v "$DB":/d alpine chown -R 999:999 /d
docker run --rm --user 999:999 -v "$DB":/d alpine \
  sh -c 'head -c 16 /d/WiredTiger.wt >/dev/null && echo UID999_READ_OK'

docker update --restart unless-stopped mongodb-assessment
docker start mongodb-assessment
docker exec mongodb-assessment mongosh --quiet --eval 'db.version()'
```

---

## 5. Permanent fix (applied to `deploy.sh`)

**File:** `db-platform/mongodb/deploy/docker/deploy.sh`
**Location:** in "Converging MongoDB container", after the old container is removed and immediately before the MongoDB `docker run -d`.

```bash
###############################################################################
# Data Directory Ownership
# The mongo image runs mongod as uid 999. If anything writes these bind-mounted
# directories as root, Docker Desktop reports "Operation not permitted" on
# WiredTiger.wt and mongod exits with code 14. Normalize ownership before start.
###############################################################################

echo "[INFO] Normalizing MongoDB data directory ownership..."

docker run --rm \
    --user 0:0 \
    --entrypoint chown \
    -v "${MONGODB_DB_DIR}:/data/db" \
    -v "${MONGODB_CONFIG_DIR}:/data/configdb" \
    "${MONGODB_IMAGE}" \
    -R 999:999 /data/db /data/configdb

if ! docker run --rm \
    --user 999:999 \
    --entrypoint sh \
    -v "${MONGODB_DB_DIR}:/data/db" \
    "${MONGODB_IMAGE}" \
    -c 'test ! -e /data/db/WiredTiger.wt || head -c 1 /data/db/WiredTiger.wt >/dev/null'
then
    echo "[FAIL] MongoDB data directory not readable by uid 999: ${MONGODB_DB_DIR}"
    exit 1
fi

echo "[PASS] MongoDB data directory ownership ready."
```

**Design decisions**

| Decision | Reason |
|---|---|
| Uses `${MONGODB_IMAGE}`, not `alpine` | No extra image dependency. The fix follows whichever MongoDB version is configured. |
| Runs before `docker run -d` | Nothing has the data open while ownership is being changed. |
| Checks as uid 999 afterwards | Proves `mongod`'s user can actually read the data, so the deploy fails clearly instead of crash-looping. |
| `test ! -e ... \|\|` | Works on a fresh, empty data directory (no `WiredTiger.wt` yet). |
| Idempotent | Safe on every deploy. `chown` on already-correct files changes nothing. |

**How it was inserted** (the MinIO and PBM `docker run` lines are left alone):

```bash
F=db-platform/mongodb/deploy/docker/deploy.sh
cp "$F" /tmp/mongodb-deploy.sh.orig

BLOCK="$(cat /tmp/mongodb-ownership-block.sh)" awk '
  /Converging MongoDB container/ { found = 1 }
  found && !done && /^docker run -d \\$/ { print ENVIRON["BLOCK"]; print ""; done = 1 }
  { print }
' "$F" > /tmp/deploy.new && mv /tmp/deploy.new "$F"

bash -n "$F" && echo "syntax OK"
```

---

## 6. Verification

The fix was tested against the **actual broken data directory**, not a clean one:

```bash
docker rm -f mongodb-assessment
bash db-platform/mongodb/assessment/docker/run_assessment.sh
```

**Result (2026-09-30):**

```
[INFO] Normalizing MongoDB data directory ownership...
[PASS] MongoDB data directory ownership ready.
[INFO] Waiting for MongoDB...
[PASS] MongoDB responding.
...
MongoDB Version : 8.0.32
ASSESSMENT RESULT : PASS

Order    Expected   Actual      Status
5001     Present    Present     PASS
5002     Present    Present     PASS
5003     Present    Present     PASS
9999     Present    Present     PASS
10000    Absent     Absent      PASS
```

---

## 7. Open item: root cause

The deploy now **repairs** the problem, but it doesn't prevent it. Something wrote about 4.1 GB into MongoDB's data directory **as root at about 11:12** on 2026-09-30.

**Leads**
- The size doesn't match the assessment dataset (a handful of documents), which suggests a workload or stress test, or a restore.
- `pmm-server` and `pmm-client` were running at the time, which suggests possible load testing for PMM.
- Any tool that starts `mongod` directly as root, or writes to the bind-mounted `db` directory as root, would cause this.

**To close it:** identify the tool, then change it to run as uid 999 (`--user 999:999`) or to connect through the running `mongodb-assessment` container instead of opening the data files itself. Record the finding here and in the version management guide as K-6.

---

## 8. Related fixes from the same session

### 8.1 Splunk destroy blocked by `mongodb-splunk-otel`

- **Symptom:** `destroy.sh` refused to run: `Active collectors: - mongodb-splunk-otel`. Unregister reported success.
- **Cause:** `register.sh` creates the collector as `mongodb-splunk-otel` (`OTEL_COLLECTOR_CONTAINER`), but `unregister.sh` removed the old name `mongodb-splunk-collector`. Nothing removed the OTel collector.
- **Fix:** `observability/splunk/registration/docker/mongodb/unregister.sh` now removes both `${OTEL_COLLECTOR_CONTAINER:-mongodb-splunk-otel}` and the legacy `mongodb-splunk-collector`, and checks that both are gone.
- **Verified:** after unregistering, destroy printed `PASS: No active database Splunk collectors detected.` and removed `splunk-assessment`.
- **To check:** the Postgres registration may have the same mismatch. Its `register.sh` defaults to `postgres-splunk-otel-metrics`, but the running collector was `postgres-splunk-otel`.

### 8.2 Incompatible 7.0 backup in MinIO after moving to 8.0

- **Symptom:** `pbm list` shows `2026-09-30T07:45:07Z ... incompatible: backup FCV "7...`, and PITR chunks from 07:45 to 08:48 are marked `(no base snapshot)`.
- **Cause:** that backup was taken on MongoDB 7.0 and can't be restored into 8.0.
- **Impact:** none on the assessment, which always takes and restores its own fresh backup.
- **Optional cleanup:**
  ```bash
  docker exec pbm-agent pbm delete-backup -y 2026-09-30T07:45:07Z
  # If the dependent PITR chunks block that:
  docker exec pbm-agent pbm cleanup --older-than=2026-09-30T08:48:00Z -y   # deletes everything before that time
  docker exec pbm-agent pbm list
  ```

---

## 9. Agent guidance

When MongoDB crash-loops in Docker scope:

1. **Stop the loop first:** `docker update --restart no mongodb-assessment && docker stop mongodb-assessment`.
2. **Read the fatal/error log lines** before changing anything, and use the table in section 2 to classify the failure.
3. **Never delete or move the data directories** to "fix" an ownership error. The data is intact.
4. If the deploy's ownership step prints `[FAIL] MongoDB data directory not readable by uid 999`, the automatic repair didn't work. Collect the section 3 evidence and escalate. Don't retry in a loop.
5. Ask the operator what ran against MongoDB just before the failure. Identifying the tool that wrote as root is the only permanent fix.
