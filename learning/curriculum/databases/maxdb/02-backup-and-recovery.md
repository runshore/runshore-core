---
title: MaxDB backup and recovery
level: intermediate
minutes: 40
summary: Take a MaxDB backup, understand the log area, and know what point-in-time recovery needs before you rely on it.
objectives:
  - Create a backup template and take a complete backup
  - Explain a full log area and the safe way out of it
  - List what point-in-time recovery needs, and why the demo cannot do it
prerequisites:
  - MaxDB architecture and your first session
references:
  - title: SAP MaxDB 7.8 - Backup Templates and Data Carriers
    owner: SAP
    url: https://maxdb.sap.com/doc/7_8/44/d97d157a012754e10000000a1553f6/content.htm
  - title: SAP MaxDB 7.8 - backup_start
    owner: SAP
    url: https://maxdb.sap.com/doc/7_8/39/e89fe68c0f46ad888b055a9f11cb23/content.htm
  - title: SAP MaxDB 7.8 - recover_start
    owner: SAP
    url: https://maxdb.sap.com/doc/7_8/45/ad0ae6ebaf47f6e10000000a114a6b/content.htm
  - title: SAP MaxDB Expert Session - Logging
    owner: SAP
    url: https://maxdb.sap.com/training/expert_sessions/SAP_MaxDB_Logging.pdf
---

# MaxDB backup and recovery

## Three kinds of backup

| Type | Word in dbmcli | What it holds |
|---|---|---|
| Complete | `DATA` | Every used page |
| Incremental | `PAGES` | Pages changed since the last complete backup |
| Log | `LOG` | Redo entries not backed up yet |

## Templates come first

In Sybase or SQL Server you name the file in the backup command. In MaxDB you first define a **template**, called a medium,
and then start a backup that uses it. In a `dbmcli` session:

```text
medium_put FullBackup /backup/DEMODB_FULL FILE DATA 0 8 YES
db_connect
backup_start FullBackup
```

The values after the path are the device type, the backup type, a size limit (0 means none), the block size in pages, and
whether the file may be overwritten. Look for `Returncode 0`. A backup you have never restored is still only a hope.

## The log area can fill up

The log area is reused in a cycle, but by default a part can be reused only after it has been backed up. With no log
backups the area fills, and every change waits. Users report a hang, and the server looks healthy.

- **Safe way out:** take a log backup, then switch automatic log backup on.
- **Risky way out:** switch log overwrite on. Work resumes, but the chain of log backups is broken.

## Point-in-time recovery

You need a complete backup and **every** log backup after it. In the `ADMIN` state you restore the complete backup, then apply
the log backups in order, stopping with `UNTIL`:

```text
recover_start FullBackup
recover_start LogBackup LOG 001 UNTIL 20261231 093000
```

You do not open the database yourself: when the chosen time is reached, MaxDB brings it `ONLINE`. Return code `-8020` looks like an error but means "give me the next log backup". Continue with `recover_replace`.

## In RunShore

`db-platform/maxdb/image/entrypoint.sh` finishes with `SET LOG AUTO OVERWRITE ON`. That keeps a small demo from filling up,
and it is also why the demo can restore a complete backup but cannot recover to a point in time. You can
practise it by following "Restore MaxDB to a point in time" in `docs/reference/maxdb-dba-guide.md`. RunShore has no automated
MaxDB recovery assessment yet.

## Quiz

### Users say every update hangs, but MaxDB is ONLINE. What do you check first?
- [ ] The size of the data cache
- [x] Whether the log area is full, with db_state -v
- [ ] Whether the X server port is open
Explanation: A full log area stops all changes while the database stays ONLINE. Port problems would stop connections, not updates.

### What does return code -8020 mean during a recovery?
- [ ] The backup file is damaged
- [ ] The recovery is complete
- [x] MaxDB is ready for the next log backup
Explanation: -8020 asks for the next data carrier. You carry on with recover_replace.

### Why can the RunShore demo not do point-in-time recovery?
- [x] Log overwrite is on, so there is no unbroken chain of log backups
- [ ] The Community Edition does not include backup
- [ ] The backup volume is too small
Explanation: Point-in-time recovery replays every redo entry since the complete backup. Overwritten entries are gone.

## Exercises

### E1. Take a complete backup of the demo
Kind: configuration
On the RunShore demo database only, create the template from this lesson, take a complete backup and list the file in `/backup`. Note the return code and the file size.
Good answer: medium_put returns OK, backup_start returns Returncode 0, and ls shows a file in /backup. The learner uses the DBM operator in dbmcli and opens a session with db_connect first. A good answer adds that the backup is unproven until it has been restored on a test database.

### E2. Write the plan for a real system
Kind: read-only
A production MaxDB takes a complete backup every Sunday and has log overwrite switched on. Write down what can be recovered after a failure on Thursday, and the steps to make point-in-time recovery possible.
Good answer: Only Sunday's state can be recovered, so up to four days of work is lost. To fix it: switch log overwrite off, take a new complete backup to start a fresh chain, create a log backup template, switch automatic log backup on, copy backups off the server, and test a restore on another database.
