# RunShore customer support diagnostics

Six read-only scripts that collect evidence about a RunShore environment, so
RunShore support can see what is happening without logging in to your systems.

They **change nothing**, they **never read Kubernetes Secrets or database
passwords**, and every report is saved in a private folder that only you can
read.

## Which script do I run?

| Script | Run it when | Needs |
|---|---|---|
| `runshore-support-bundle.sh` | Support asks for a bundle. It runs all the scripts below and packs the reports into one file. | kubectl |
| `runshore-k8s-health.sh` | Anything on the cluster looks wrong. Start here. | kubectl |
| `runshore-stack-status.sh` | A RunShore screen shows a tool or database as down. | kubectl |
| `runshore-db-health.sh` | A database pod will not start, keeps restarting, or a replica is behind. | kubectl |
| `runshore-storage-health.sh` | A pod is stuck in Pending, a volume will not mount, or a node is short of disk. | kubectl |
| `runshore-host-health.sh` | The machine is slow or out of disk or memory. | nothing extra |

## How to run

On the machine where you manage the cluster (the one where `kubectl get nodes`
works):

    bash runshore-support-bundle.sh

or run any single script the same way, for example:

    bash runshore-k8s-health.sh

Each script prints what it is doing as it runs and saves the same text as a
report. Add a folder name to choose where the report goes:

    bash runshore-k8s-health.sh /path/to/new-folder

Without a folder name, a new folder is created in your home folder, named after
the script and the time.

## What you get

| Script | Report |
|---|---|
| `runshore-support-bundle.sh` | `runshore-support-bundle-<time>.tar.gz` |
| `runshore-k8s-health.sh` | `kubernetes-health.txt` |
| `runshore-stack-status.sh` | `stack-status.txt` |
| `runshore-db-health.sh` | `database-health.txt` |
| `runshore-storage-health.sh` | `storage-health.txt` |
| `runshore-host-health.sh` | `host-health.txt` |

## Before you send anything

Open the reports and read them. They can contain:

- cluster, node, namespace and host names
- resource identifiers and workload details

IP addresses are replaced with `<ip>` in every report, and the name of your
Kubernetes context is never written (the reports only say whether one exists).
The host report also leaves out the text of system log messages and gives only a
count of warnings.

They do not contain Kubernetes Secrets or passwords. Remove anything you are not
willing to share.

## If something goes wrong

- **"kubectl not found"**: run the script on the machine where you manage the
  cluster, or install kubectl and check that `kubectl get nodes` works.
- **"output already exists"**: give the script a new folder name.
- **A line starting with `[WARN]` or `[INFO]`**: one check could not run (for
  example, an optional tool is not installed). The script carries on and the
  rest of the report is still useful. Send it as it is.
