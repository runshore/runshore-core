# Local cluster capacity - one at a time (2 Nov 2026)

## The rule (design)
On the local Kubernetes scope (Minikube) the platform is tested with ONE database and ONE
monitoring tool deployed at a time. Minikube here has 6 CPUs and 13.4 GB (the Mac has 12 CPUs
and 32 GB; Minikube only gets the share it was started with). Settings: shared/config/local_capacity.json.

## What the UI does (design)
DEPLOY of a database or monitoring tool on the local scope opens the usual confirm window with a
warning when something else is already deployed, or when CPU or memory is already more than 85%
reserved. It shows what is deployed, Minikube's size and how much is reserved. The operator can
press "Deploy anyway" (for a machine with more room). Each override is recorded in
runtime/logs/platform/local_capacity_overrides.jsonl. Cloud scopes are not affected.

## Why (verified, 2 Nov)
Kubernetes places a pod by the CPU it RESERVES (requests), not the CPU in use. On 2 Nov the
MySQL PITR backup pod stayed Pending ("0/1 nodes are available: 1 Insufficient cpu") while real
CPU use was only 19%, because 93% of Minikube's CPU was already reserved. The backup hit its
240 s deadline and the assessment failed at STEP 4 (11:31 and 14:24 runs).

## How to read a resource failure
- Events "FailedScheduling ... Insufficient cpu/memory" + a job DeadlineExceeded = no room to start,
  not a database fault.
- Check local_capacity_overrides.jsonl: if a deployment was made over the warning, say so.
- Fix: destroy what is not in use, or give Minikube more CPUs/memory.
