# SAP MaxDB guide for DBAs

For a DBA who knows Sybase ASE, SQL Server or PostgreSQL. Commands follow SAP's MaxDB 7.7 and 7.8 manuals, listed at
the end. The connection, backup, recovery and export commands were run on real MaxDB 7.9.11.15.

## MaxDB in one minute

MaxDB is SAP's relational database, found under older SAP systems, SAP Content Server and SAP liveCache. Version 7.9 is
the last one. A published summary of SAP's notes gives 31 December 2027 as its end of support; confirm it in SAP Notes
1178367 and 1722076, which need an SAP login. Treat MaxDB as a system to look after and move away from.

## MaxDB compared with the engines you know

| Idea | MaxDB | Sybase ASE | SQL Server | PostgreSQL |
|---|---|---|---|---|
| Admin command line | `dbmcli` | `isql` with `sp_` procedures | `sqlcmd` | `pg_ctl`, `psql` |
| SQL command line | `sqlcli` | `isql` | `sqlcmd` | `psql` |
| Bulk export and import | `loadercli` | `bcp` | `bcp` | `COPY`, `pg_dump` |
| Where data lives | Data volumes | Devices | Data files | Data directory |
| Redo log | Log volumes, reused in a cycle | Transaction log | Transaction log | WAL |
| Network process | Global listener and X server | Listener in the engine | Listener in the engine | Postmaster |
| Point where cached data reaches disk | Savepoint | Checkpoint | Checkpoint | Checkpoint |
| Administrator accounts | DBM operator, plus an SQL administrator | `sa` | `sa` | `postgres` |

The biggest difference is that MaxDB has two kinds of administrator. The DBM operator starts, stops and backs up the
database with `dbmcli`. The database system administrator is an SQL user, for tables, users and queries.

## MaxDB architecture: volumes, savepoints and the converter

- A MaxDB database needs at least one data volume and one log volume. An existing volume cannot be resized; add another.
- Pages are 8 KB. Volume sizes are given in pages, so 131072 pages is 1 GB.
- Data volumes hold tables, indexes, the catalog and undo entries. Log volumes hold redo entries only.
- Changes are made in the data cache. A commit writes the redo entries to the log volume.
- A savepoint writes changed pages to a new place in the data volumes. The old pages are released only when the savepoint
  is complete, so there is always one consistent copy on disk. This is called the shadow page method.
- The converter is the map from a logical page number to its present position on disk.

## MaxDB operational states

| State | Meaning |
|---|---|
| `OFFLINE` | The database is not running |
| `ADMIN` | Running for administration only; used for restores |
| `ONLINE` | Open for users |

## Connect to the RunShore MaxDB

Open a shell in the pod. The accounts are already in its environment, so nothing needs typing or printing.

```bash
kubectl --context k3s exec -it -n maxdb deploy/platform-maxdb -- bash
```

Administration session, then an SQL session:

```bash
dbmcli -d $MAXDB_DATABASE -u $MAXDB_DBM_USER,$MAXDB_DBM_PASSWORD
sqlcli -d $MAXDB_DATABASE -u $MAXDB_DBA_USER,$MAXDB_DBA_PASSWORD
```

## Everyday MaxDB commands

In `dbmcli`:

| Command | What it does | Changes anything? |
|---|---|---|
| `db_state -v` | State, and whether the data or log area is full (Yes or No) | No |
| `info STATE` | How full the data and log areas are, in KB and percent, and the sessions | No |
| `info LOG` | Log size, use and whether overwrite is on | No |
| `info DATA` | Each data volume and its free space | No |
| `backup_history_list` | Past backups and their result | No |
| `param_directget CacheMemorySize` | Shows one parameter | No |
| `db_offline` | Stops the database | Yes: disconnects users |
| `db_admin` | Moves to the ADMIN state | Yes: disconnects users |
| `db_online` | Opens the database | Yes |
| `db_addvolume` | Adds a volume while the database runs | Yes |

In `sqlcli`:

| Command | What it does |
|---|---|
| `\s` | Shows the connection, server version and SQL mode |
| `\dt HOTEL.%` | Lists the tables of a schema. The wildcard is `%`; `*` finds nothing |
| `\ds` | Lists schemas |
| `\dp` | Lists database procedures |
| `SELECT * FROM HOTEL.CUSTOMER WHERE ROWNO <= 10` | Reads the first 10 rows of SAP's tutorial data. `ROWNO` is MaxDB's `TOP` or `LIMIT` |

### sqlcli in scripts: do not trust the exit code

`sqlcli` ends with exit code 0 even when the SQL failed or the login was refused. With `-E 1` it ends with 1 even when the
SQL worked. In a script, look at the output instead: an error line starts with `* -` and a number, for example
`* -4004: POS(15) Unknown table name`. `dbmcli` is different: it ends with 1 after an error and prints `ERR`.

## Back up a MaxDB database

MaxDB backs up through a named template, called a medium. Create it once, then use it. In `dbmcli`:

```text
medium_put FullBackup /backup/DEMODB_FULL FILE DATA 0 8 YES
db_connect
backup_start FullBackup
```

`DATA` is a complete backup, `PAGES` is incremental and `LOG` is a log backup. `YES` allows the file to be overwritten.
Success is `Returncode 0`.

On the RunShore demo, `/backup` is a storage volume of its own (`maxdb-backup`, 5 GB), so backup files are still there
after the MaxDB pod is restarted or replaced. `destroy.sh` removes it. It sits on the same machine as the database: copy a
backup you care about somewhere else.

## MaxDB log full

When the log area is full, MaxDB stops accepting changes until log space is released. Users see a hang, not an error.

1. Run `db_state -v` in `dbmcli`. `Log Full = Yes` confirms it. `info LOG` shows how much is waiting to be backed up.
2. On a system you care about, take a log backup. That releases the space. Then switch automatic log backup on.
3. Do not switch log overwrite on to escape a full log on a production system: it breaks the log backup chain, so you can
   no longer recover to a point in time.

The RunShore demo runs with log overwrite on (`SET LOG AUTO OVERWRITE ON`), so it does not fill up and cannot do
point-in-time recovery.

## Restore MaxDB to a point in time

This needs a complete backup and every log backup since. It replaces the data, so practise on a test database.

Prepare, in `dbmcli`. Log overwrite must be off, and the complete backup must be taken after you switch it off:

```text
db_execute SET LOG AUTO OVERWRITE OFF
medium_put FullBackup /backup/DEMODB_FULL FILE DATA 0 8 YES
medium_put LogBackup /backup/DEMODB_LOG FILE LOG 0 8 NO
db_connect
backup_start FullBackup
backup_start LogBackup
```

MaxDB numbers the log backup files itself: `DEMODB_LOG.001`, `DEMODB_LOG.002` and so on.

Recover to a moment, given as `yyyymmdd hhmmss`:

```text
db_admin
db_connect
recover_start FullBackup
recover_start LogBackup LOG 001 UNTIL 20270101 215635
```

- `Returncode 0` with `Until date reached` means it is finished, and the database is `ONLINE` again.
- Return code `-8020` is not a failure: it asks for the next log backup, which you give with `recover_replace`.

In the RunShore test, rows deleted after the chosen time came back, and a row added just before it was kept. Afterwards,
either take regular log backups or switch overwrite on again, or the log area will fill up.

## MaxDB ports

| Port | Used by |
|---|---|
| 7210 | Global listener: clients connect here first |
| 7200 | X server of the first installation |

A JDBC client always needs these, even on the same machine.

## SAP Notes worth knowing for a customer's MaxDB

These apply to MaxDB under SAP applications and need an SAP login. The list comes from SAP's community post "Best practices
for SAP on SAP MaxDB" (October 2016), so check for newer versions.

| SAP Note | Subject |
|---|---|
| 1444241 | Feature list for MaxDB 7.9 |
| 735598 | Installing a patch with `SDBUPD` |
| 2179510 | Database size limits: 32 TB from 7.9.09, 16 TB before it |
| 2219353 | Detection tool for database corruption |
| 1116190 | How SAP Support handles corruption |
| 1464618 | Questions and answers about Database Studio |

## Official MaxDB sources

- Overview of DBM commands: https://maxdb.sap.com/doc/7_8/44/dc0261107c345be10000000a155369/content.htm
- Creating a database by script: https://maxdb.sap.com/doc/7_8/44/dc5dec10916c2fe10000000a114a6b/content.htm
- Volumes: https://maxdb.sap.com/doc/7_8/44/d77a6368113ee3e10000000a114a6b/content.htm
- Converter and savepoints: https://maxdb.sap.com/doc/7_8/44/c49e0f7ca22e17e10000000a114a6b/content.htm
- Backup templates: https://maxdb.sap.com/doc/7_8/44/d97d157a012754e10000000a1553f6/content.htm
- recover_start: https://maxdb.sap.com/doc/7_8/45/ad0ae6ebaf47f6e10000000a114a6b/content.htm
- SQLCLI commands: https://maxdb.sap.com/doc/7_8/45/7bef5b1c1d1c8fe10000000a11466f/content.htm
- Ports: https://maxdb.sap.com/doc/7_8/45/376baca05f6bf1e10000000a1553f6/content.htm
