# MaxDB deployment (local Kubernetes)

Status: NOT RUN against real SAP software. The scripts were tested with stand-ins for `kubectl` and the SAP tools.
The first real build may show a missing operating-system library or a difference between MaxDB builds.

SAP MaxDB lives on the branch `feature/maxdb-kubernetes`, not on `main`. It is for learning and as a migration source.

## What MaxDB needs

- A Linux host with K3s and an x86_64 processor. MaxDB for Linux does not run on Arm.
- Podman, used only to build the image.
- Your own copy of "SAP MaxDB for Linux (x86, 64 bit)", the free Community Edition, from SAP's developer page:
  https://developers.sap.com/trials-downloads.html (search for MaxDB). SAP listed 7.9.11.15, dated 20 May 2026, when this
  was written. You do not need the separate "Database Studio" or "Parameter Check File" entries. RunShore does not supply,
  download or redistribute SAP software. The Community Edition must not be used with SAP applications; those systems use
  the packages in SAP's Software Download Center.
- About 2 GiB of free memory and 10 GiB of storage in the cluster.

## Deploy MaxDB

Run these on the Linux host, from the RunShore folder.

1. Save the SAP package in `software/maxdb/media/`. If SAP gave you a `.SAR` file, unpack it with SAP's `SAPCAR`
   first and point `MAXDB_MEDIA` at the folder that contains `SDBINST`.
   SAP shows a SHA-256 checksum next to the download. The build prints the checksum of your file so you can compare them,
   or set `MAXDB_SHA256` to SAP's value and a different file is refused.
2. Build the image. It asks you to accept SAP's licence terms.

```bash
bash db-platform/maxdb/image/build.sh
```

3. Deploy MaxDB. A second run changes nothing.

```bash
bash db-platform/maxdb/deploy/kubernetes/deploy.sh
```

4. Validate MaxDB. This is read-only.

```bash
bash db-platform/maxdb/deploy/kubernetes/validate.sh
```

## What gets deployed

Namespace `maxdb`, Deployment and Service `platform-maxdb`, database `DEMODB`, and two 5 GiB volumes: `maxdb-data` for the
software's data folder and the database volumes, and `maxdb-backup`, mounted at `/backup`. SAP's tutorial schema
`HOTEL` is loaded so there is something to query.

The Secret `platform-maxdb-credentials` holds two generated accounts: `DBM`, the operator account for `dbmcli`, and
`DBADMIN`, the SQL administrator for `sqlcli`. Values are never printed.

SAP's tutorial data also creates the SQL user `MONA`, whose default password SAP publishes. Keep this database inside
the cluster and never put real data in it.

## Check that MaxDB data survives a restart

Do this once after the first deploy, because it has not been proven yet. Create a table, replace the pod, then read the
table again:

```bash
kubectl --context k3s rollout restart -n maxdb deployment/platform-maxdb
kubectl --context k3s rollout status -n maxdb deployment/platform-maxdb
bash db-platform/maxdb/deploy/kubernetes/validate.sh
```

## Destroy MaxDB

This deletes the MaxDB database and its data. Your SAP package and the built image stay.

```bash
bash db-platform/maxdb/deploy/kubernetes/destroy.sh
```

## Settings

| Variable | Default | Meaning |
|---|---|---|
| `MAXDB_MEDIA` | `software/maxdb/media` | SAP package file, or the folder that holds it |
| `MAXDB_SHA256` | unset | SAP's published checksum; when set, a file that differs is refused |
| `MAXDB_ACCEPT_LICENSE` | unset | `Y` accepts SAP's licence terms without the prompt |
| `MAXDB_NAMESPACE` | `maxdb` | Namespace |
| `MAXDB_DATABASE` | `DEMODB` | Database name: 1 to 8 upper-case letters or digits |
| `MAXDB_REIMPORT` | unset | `1` loads a rebuilt image into K3s and restarts the pod |

## MaxDB exemptions

These gaps are deliberate: no AWS, Azure or GCP deploy, no replication or failover, no PMM, no RunShore recovery
assessment or workload, and no entry in the database selector. New Relic and Splunk registration is not built yet.

## Why SDBINST and not the graphical installer

SAP ships two MaxDB installers. SAP Note 2300026 says the graphical one, `SDBSETUP`, is not supported on Red Hat 7 and later
or SUSE 12 and later. RunShore uses the command-line one, `SDBINST` (SAP Note 2610374), which needs no display.

SAP's installation page: https://help.sap.com/docs/SUPPORT_CONTENT/maxdb/3362174122.html
