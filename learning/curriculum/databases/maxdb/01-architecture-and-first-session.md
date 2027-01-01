---
title: MaxDB architecture and your first session
level: beginner
minutes: 35
summary: How SAP MaxDB stores data, its two kinds of administrator, and a safe first look round with dbmcli and sqlcli.
objectives:
  - Explain data volumes, log volumes, savepoints and the converter
  - Say which tool and which account to use for administration and for SQL
  - Check the state of a MaxDB database without changing it
prerequisites:
  - Basic SQL
  - Opening a shell in a Kubernetes pod
references:
  - title: SAP MaxDB 7.8 - Volumes (Permanent Storage)
    owner: SAP
    url: https://maxdb.sap.com/doc/7_8/44/d77a6368113ee3e10000000a114a6b/content.htm
  - title: SAP MaxDB 7.8 - Converter
    owner: SAP
    url: https://maxdb.sap.com/doc/7_8/44/c49e0f7ca22e17e10000000a114a6b/content.htm
  - title: SAP MaxDB 7.8 - db_state
    owner: SAP
    url: https://maxdb.sap.com/doc/7_8/45/05631c41f30486e10000000a155369/content.htm
  - title: SAP MaxDB 7.8 - Overview of All SQLCLI Commands
    owner: SAP
    url: https://maxdb.sap.com/doc/7_8/45/7bef5b1c1d1c8fe10000000a11466f/content.htm
---

# MaxDB architecture and your first session

## Why it matters

MaxDB still runs under older SAP systems, but few DBAs know it. If you already know another engine, most ideas carry over
under different names. Learn the names, then the two things that really are different: who administers the database, and how
changed pages reach the disk.

## Where MaxDB keeps things

Every MaxDB database has at least one **data volume** and one **log volume**. Think of a volume as a Sybase device or a SQL
Server file. The data volumes hold tables, indexes, the catalog and undo information. The log volumes hold redo entries
and are reused in a cycle.

Sizes are counted in 8 KB pages, so 131072 pages is 1 GB. You cannot resize a volume; you add another one.

## What happens when you change a row

1. The page is read into the data cache and changed there.
2. At commit, the redo entry is written to the log volume. The change is now safe.
3. Later, a **savepoint** writes the changed page to a **new** place in the data volume.
4. The **converter**, a map from page number to disk position, is updated. Only then is the old page released.

Because old pages stay until the savepoint finishes, the disk always holds one complete, consistent version. After a crash,
MaxDB starts from the last savepoint and replays the log.

## Two administrators, two tools

| Job | Account in the RunShore demo | Tool |
|---|---|---|
| Start, stop, configure, back up | `DBM`, the operator | `dbmcli` |
| Tables, users, queries | `DBADMIN`, an SQL user | `sqlcli` |

Using the wrong pair is the usual reason for a first failed login.

## A safe first look

Open a shell in the pod on the machine that runs K3s:

```bash
# State-changing: no. Opens a shell in the MaxDB pod.
kubectl --context k3s exec -it -n maxdb deploy/platform-maxdb -- bash
```

Then, inside the pod:

```bash
# Read-only: is the database up?
dbmcli -d $MAXDB_DATABASE -u $MAXDB_DBM_USER,$MAXDB_DBM_PASSWORD db_state

# Read-only: how full are the data and log areas?
dbmcli -d $MAXDB_DATABASE -u $MAXDB_DBM_USER,$MAXDB_DBM_PASSWORD info STATE

# Read-only: query SAP's tutorial data.
sqlcli -d $MAXDB_DATABASE -u $MAXDB_DBA_USER,$MAXDB_DBA_PASSWORD "SELECT COUNT(*) FROM HOTEL.CUSTOMER"
```

A healthy database answers `ONLINE`. `ADMIN` means it is open for administration only, and `OFFLINE` means it is stopped.

## In RunShore

- `db-platform/maxdb/image/entrypoint.sh` creates the database with the same `dbmcli` steps SAP documents. Read it next to
  this lesson: it is a complete, small example.
- `db-platform/maxdb/deploy/kubernetes/validate.sh` runs `db_state -v` for you.
- MaxDB is on the branch `feature/maxdb-kubernetes`, on local Kubernetes only.

## Quiz

### Why does a MaxDB savepoint write a changed page to a new position?
- [ ] To keep a full history of every change
- [x] So the previous consistent version stays on disk until the savepoint is complete
- [ ] Because pages are too large to overwrite
Explanation: The old page is released only at the end of the savepoint, so a crash in the middle still leaves a complete version to restart from.

### You need to stop the database. Which pair do you use?
- [x] dbmcli with the DBM operator account
- [ ] sqlcli with the DBADMIN account
- [ ] loadercli with either account
Explanation: Starting, stopping and backup are operator work done with dbmcli. DBADMIN is an SQL user.

### A data volume is nearly full. What do you do?
- [ ] Resize the volume
- [x] Add another data volume
- [ ] Switch log overwrite on
Explanation: An existing volume cannot change size. Log overwrite affects the log area, not the data area.

## Exercises

### E1. Describe the running database
Kind: read-only
Run `db_state` and `info STATE` with `dbmcli`, then `\s` in `sqlcli`. Write down the state, how full the data and log areas are, and the server version.
Good answer: State ONLINE, with the Data (%) and Log (%) values from info STATE, and the kernel version from the sqlcli status output. The learner uses the DBM account for the first command and DBADMIN for the second, and changes nothing.

### E2. Translate from an engine you know
Kind: read-only
Pick Sybase ASE, SQL Server or PostgreSQL. For each of these, name the nearest MaxDB equivalent and one difference: a data file or device, a checkpoint, the administrator login.
Good answer: Data file or device is a data volume, which cannot be resized. Checkpoint is a savepoint, which writes pages to new positions rather than overwriting. The single administrator login becomes two: a DBM operator for dbmcli and an SQL administrator for sqlcli.
