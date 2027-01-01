# Customer database integration

How a client uses RunShore with **their own** database. Status, decisions and open questions.

Related: `docs/CLIENT_SETUP.md` (installing RunShore), `docs/design-decisions/cloud-ownership-guard.md`
(one environment owns each cloud), `docs/history/2026-W48-linux-windows-install-and-v2.6.1.md`.

## 1. The question

A client installs RunShore (Mac, Linux or Windows; local or cloud scope), learns it on the demo
databases, and then wants it to work on **their** database. Two things decide how:

- **Where their database lives:** in a Kubernetes cluster they run, or somewhere else.
- **How big it is:** a sample of a few GB can be copied in; a production database of hundreds of GB
  or terabytes should not be moved at all.

## 2. Decisions

| Date | Decision |
|---|---|
| 15 Nov 2026 | Each customer cluster is a **separate RunShore scope with its own kubeconfig file** |
| 16 Nov 2026 | RunShore should plug into existing customer clusters (which may already run their own monitoring tool), and let other systems plug their databases into a local or online RunShore |
| 18 Nov 2026 | RunShore must serve clients **with** a Kubernetes setup and clients **without** one; production clients will not use minikube |
| 18 Nov 2026 | Simplified to **two client options** (section 3); earlier multi-setup ideas are dropped |

## 3. The two client options

### Option 1: the client brings their database into RunShore

1. RunShore deploys the database engine (MySQL, PostgreSQL, MongoDB or Sybase) on a local or cloud scope.
2. The client loads their data (backup or dump) into it.
3. The client points their own application at it, the way the demo client apps
   (`apps/`: WordPress, IDURAR, Django, Sybase Java) do today.
4. RunShore monitors it (PMM, New Relic, Splunk), runs workloads and produces the assessment.

Good for: trials, sample data, learning, before/after comparisons on a copy.
Limited by: the size of the data (section 5).

### Option 2: RunShore connects to the client's Kubernetes cluster

Nothing is copied. The assessment happens where the data lives.

1. The client gives RunShore a **kubeconfig** for their cluster, for an account with only the rights
   RunShore needs (section 6).
2. RunShore adds it as **its own scope**, for example `CUSTOMER-ACME`, beside Kubernetes, AWS, Azure and GCP.
3. Every action on that scope uses that cluster: RunShore finds the database pods, connects
   monitoring (or works alongside the monitoring the client already has), runs workloads and the
   assessment, and writes the evidence and report on the RunShore machine.

Good for: real and production systems of any size.
Limited by: access and permissions, not size.

## 4. Status (25 Nov 2026)

| Piece | Status |
|---|---|
| Option 1 on local k3s / minikube and on EKS, AKS, GKE | Works today for the demo databases and client apps |
| Option 1: loading the client's own backup or dump | Not packaged as a guided step yet (restore flows exist per database) |
| Option 2: connection idea | Proved against a simulated customer endpoint (Windows laptop), validated from the Mac |
| Option 2: customer scope in the UI, setup and ADMIN | **Not built** |
| Option 2: test against a full customer-style cluster | **Not done** |
| Option 3, stage A: MySQL outside Kubernetes, reached over the network, registered in PMM | **PASS 25 Nov 2026** (section 9) |
| Option 3, stage B: the customer database on another machine (cross-machine network, firewall) | Not done |

## 5. Size: where each database belongs

| Database size | Where RunShore should run it | What limits it |
|---|---|---|
| Small: sample data, up to a few GB | Local k3s on a laptop or VM | the machine's memory and disk; an 8 GB laptop is for learning and demos |
| Medium: tens of GB | Local on a bigger VM (16-32 GB RAM, ample disk), or a cloud scope | disk size; backup and restore time |
| Large: hundreds of GB to TB | Cloud scope with larger nodes and storage | node sizes, storage cost, restore hours |
| Production systems | **Option 2: assess in place, do not move** | access, permissions, change control |

To check before promising larger sizes on Option 1:
- whether the node type, node count and disk size of EKS, AKS and GKE can be chosen in ADMIN, or are
  fixed in the Terraform settings;
- how long a restore of a given size takes, and what it costs, per cloud;
- that restores and evidence logs cannot fill the disk (workloads already stop after a set time).

## 6. Security for Option 2

- The kubeconfig is a credential. It is stored only on the RunShore machine, next to the other local
  settings (`shared/secrets/runtime/`, git-ignored), is never printed, never committed and never
  included in a release package. Only its name appears in logs.
- Ask the client for a dedicated service account, not an administrator login. It should be limited
  to the namespaces that hold the databases, with read access by default; anything that changes the
  cluster (deploying a monitoring agent, running a workload) is a separate, explicit permission.
- RunShore never deploys or destroys a customer's cluster. The cloud DEPLOY / DESTROY actions and the
  cloud ownership guard do not apply to a customer scope.
- Every action on a customer scope is logged with what ran and against which namespace.

## 7. Option 3 (proposed, not decided): databases without Kubernetes

Many clients run databases on plain VMs or managed services (AWS RDS / Aurora, Azure Database,
Google Cloud SQL), with no Kubernetes involved. Options 1 and 2 do not cover them. A third option
would connect with host, port and a database account, run the assessment queries remotely, and use
the monitoring the client already has, or register the database with PMM, New Relic or Splunk
over the network. Decide whether this is in scope before building Option 2's UI, because both need
a "customer target" concept in setup and ADMIN.

## 8. Open questions

1. Option 3: in scope, and for which databases first?
2. Option 2: which rights exactly does RunShore need per action (read-only assessment, monitoring
   agent, workload)? Write them as a ready-made role the client can apply.
3. Option 2: when the client already runs a monitoring tool, does RunShore read from it, or deploy
   its own beside it?
4. Option 1: a guided "load my backup" step per database, with a size check before it starts.
5. Cloud sizing: expose node type, count and disk per cloud in ADMIN (AWS, Azure and GCP together).
6. Test plan for Option 2: a full customer-style cluster (for example a separate k3s or a small
   managed cluster) with a database already running in it, connected from Mac, Linux and Windows.

## 9. Test record: option 3, stage A (25 Nov 2026)

Tool: `tools/environments/runshore-customer-db-test.sh setup | status | remove` (run on the Mac; works on
the Linux Lima VM). It is idempotent, and `remove` undoes everything it created.

- **Customer database:** MySQL 8.0.46 installed directly on the Linux VM (not in k3s), port 3307,
  listening on the VM address `<vm-address>`; database `acme` with 5000 sample orders.
- **Monitoring account:** `runshore_monitor` with SELECT, PROCESS, REPLICATION CLIENT and RELOAD. The
  password is generated once and kept only in `shared/secrets/runtime/customer-acme-mysql.env`
  (mode 600, git-ignored); it is never printed.
- **Connectivity:** login from the VM as the monitoring account; TCP from inside k3s (the PMM server pod)
  to `<vm-address>:3307`. Both OK.
- **PMM:** registered as a remote instance with the same `pmm-admin add mysql --host --port` RunShore
  uses for its own MySQL: service `customer-acme-mysql`, environment `customer`, labels
  `customer=acme, k8s=false`. `mysqld_exporter` Running (push), `mysql_perfschema_agent` Running.
- **Read-only assessment** as the monitoring account: version, buffer pool, uptime, size per schema,
  largest tables, top statements from performance_schema (200 test queries seen).
- **Prerequisite:** PMM deployed in the Linux VM's k3s
  (`SCOPE=kubernetes bash observability/pmm/deploy/kubernetes/deploy_pmm_stack.kubernetes.sh`).
- **Found while building it:** the script that connects a customer MySQL to Percona monitoring (PMM)
  ended without printing anything when the monitoring pod was missing. The cause: sourcing
  `shared/env/pmm.env` switches on `set -e`, which ended the script silently when no PMM pod existed;
  the script now reads the values from the file instead.
  MySQL's default `cte_max_recursion_depth` (1000) stopped the 5000-row seed; it is raised for that
  session only.

**Checklist for a real customer (from this test):** a monitoring account with the four grants above;
`performance_schema` on; a network route from RunShore's PMM (inside its cluster) to the database host
and port, through any firewall or allowlist; the PMM service named and labelled per customer.

**Next, stage B:** the customer database on another machine (the Windows laptop), so the test crosses
a real network and firewall.


## 10. Update 25 Nov 2026: registration from the RunShore app

Stage A2 passed: a customer database outside Kubernetes on another machine (WordPress MySQL on the Windows laptop) was registered with PMM **from the RunShore app** (Customer Integration > Connect), and PMM shows WordPress's real queries. Details, files and lessons: [build-observe-scopes.md](build-observe-scopes.md), section 12.
