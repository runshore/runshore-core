# Client setup guide

How to configure the Database Assessment Platform for your own environment and
accounts. You do this once; every setting can be changed later in the web UI
under **ADMIN**.

No credentials ship with a release. Everything you enter stays on the machine
that runs the platform, in `shared/secrets/runtime/` (git-ignored, never
committed, never printed in logs — only setting *names* appear).

---

## 1. Before you start

RunShore uses **K3s + containerd** for its default local learning environment
on all three platforms. The application and its Linux installation engine run
on Ubuntu 24.04 in each case.

| Machine | Runtime | Requirements |
|---|---|---|
| **macOS 13 or newer** | Ubuntu 24.04 in an isolated Lima VM | Homebrew, Lima, 4 CPUs, 8 GB RAM (12 GB+ recommended for the full platform), 80 GB VM disk, internet |
| **Linux**: Ubuntu 24.04 / 22.04 or Debian 12, with systemd | Native K3s + containerd | 4 CPUs, 8 GB RAM (12 GB+ recommended), 20 GB free disk, internet, user with sudo |
| **Windows 10** (build 19041 or newer) **or 11**, Home or Pro | Ubuntu 24.04 under WSL 2 | CPU virtualisation enabled in BIOS/UEFI; WSL 2; 8 GB+ physical RAM recommended |

The setup installs Go, Node.js + npm, K3s, kubectl, Helm and the platform
utilities in the Ubuntu environment. It does **not** install Docker Desktop,
Minikube or a Linux browser. Use the browser on your Mac, Windows host or Linux
desktop. Terraform and the AWS, Azure and GCP CLIs are installed by default, so any cloud scope
can be selected later.
Database clients are optional and can be installed with
`bash scripts/install/install_prereqs_linux.sh --only clients`.

The installer versions and Ubuntu release are maintained in
`scripts/install/versions.env`.

**Accounts** — only for what you will use:

| You choose | You need |
|---|---|
| AWS | An AWS account and an IAM user with an access key that can create EKS, VPC, EC2, S3 and IAM resources (a dedicated account with administrator rights is simplest) |
| Azure | An Azure subscription and a login that can create resource groups, AKS and storage |
| GCP | A Google Cloud project **with billing enabled**, and a Google account with Owner or Editor on it |
| New Relic | A New Relic account |
| Splunk | Nothing for a trial; optionally your Splunk Enterprise licence file |
| PMM | Nothing in advance — the platform deploys PMM for you |
| Sybase | Your own SAP ASE installer, under your SAP licence (see section 6) |
| ASK AI (optional) | An Anthropic API key |

### macOS (Lima)

1. Install Homebrew from <https://brew.sh> if it is not already installed.
2. Unpack the release on macOS and enter the release directory.
3. Run the common customer entry point:

       bash setup/setup.sh

The bootstrap installs Lima with Homebrew if needed, creates or starts the
`runshore-linux` Ubuntu 24.04 VM, copies the release into the guest and runs
the same `setup/setup.sh` used on Linux and WSL 2. The VM has **no host
filesystem mounts**. Only the RunShore ports (5173, 9999 and 8080) are forwarded
to macOS. The browser runs on the Mac at <http://127.0.0.1:5173/>.

An existing VM is reused without changing its CPU, memory, disk or mount
settings. The bootstrap stops rather than silently altering a VM whose
isolation or port-forward settings do not match. An existing guest source tree
is not overwritten by default. To update it from a newer Mac release, run

       RUNSHORE_UPDATE_GUEST_SOURCE=1 bash setup/setup.sh

The previous source is backed up in the guest; secrets, runtime state and logs
are excluded from the update.

### Linux machine (Ubuntu / Debian)

Everything runs **on that machine**, as your normal user (sudo is requested
when needed).

1. **Get RunShore.** Copy the release file to the machine, verify its checksum,
   unpack it and enter the release directory:

       sha256sum -c database-assessment-platform-vX.Y.Z.tar.gz.sha256
       tar -xzf database-assessment-platform-vX.Y.Z.tar.gz
       cd database-assessment-platform-vX.Y.Z

2. **Install and configure:**

       bash setup/setup.sh

   The default profile installs Go, Node.js + npm, K3s/containerd, kubectl,
   Helm, platform utilities, Terraform and the AWS, Azure and GCP CLIs. Database
   clients are installed when needed. Setup starts RunShore and guides
   you through the environment, database, monitoring and credential choices.
3. **Check:** `bash scripts/install/linux_host.sh validate` (changes nothing).
   It must end with `RESULT: PASS`.
4. **Open** <http://127.0.0.1:5173/> in a browser on that machine. A VM with no
   desktop: open an SSH tunnel from your own computer and browse there. All
   three ports are needed (the UI calls 9999 and 8080 on the same address):

       ssh -L 5173:127.0.0.1:5173 -L 9999:127.0.0.1:9999 -L 8080:127.0.0.1:8080 you@vm-address

5. **After a reboot:** if you enabled the optional systemd service during setup,
   RunShore starts by itself. Status: `bash scripts/install/runshore_service_linux.sh status`.
6. **Remove:** `bash scripts/install/linux_host.sh destroy`. It asks first, then
   removes the start-at-boot service, stops RunShore and removes only the tools
   the installer added -- including K3s and anything deployed to the local
   cluster. Your RunShore folder and settings stay; it prints the command to
   delete them too.

### Windows PC (WSL 2)

1. **Download and unpack** the release file on Windows (PowerShell):

       tar -xzf $HOME\Downloads\database-assessment-platform-vX.Y.Z.tar.gz -C $HOME\Downloads

2. **Prepare Windows.** Open PowerShell with **Run as administrator**, go to the
   unpacked folder, then run:

       powershell -NoProfile -ExecutionPolicy Bypass -File scripts\install\windows\prepare_windows_host.ps1

   It checks Windows version and BIOS virtualisation, enables the WSL features
   (a restart may be needed), updates WSL, installs the Ubuntu version in
   `scripts/install/versions.env`, enables systemd and configures WSL memory.
   Create your Linux user when Ubuntu first opens, then run the script again
   if it requests this. `-CheckOnly` reports without making changes.
3. **Open the created Ubuntu distribution** and unpack the release **inside
   Linux** (not under `/mnt/c`; this is faster and avoids Windows filesystem
   permission differences):

       tar -xzf /mnt/c/Users/<you>/Downloads/database-assessment-platform-vX.Y.Z.tar.gz -C ~
       cd ~/database-assessment-platform-vX.Y.Z

4. Run the common installer and validate:

       bash setup/setup.sh
       bash scripts/install/linux_host.sh validate

5. Open RunShore in a browser on Windows at <http://127.0.0.1:5173/>. The
   optional Windows logon task starts WSL and opens the UI when it becomes
   available.

WSL memory is configured from the PC's RAM, with at least 4 GB reserved for
Windows and a maximum of 12 GB assigned to Linux. A smaller allocation is
enough for setup and a small cluster; 12 GB+ is recommended for the full
platform.

## 2. Start the platform

The common `bash setup/setup.sh` entry point installs prerequisites, starts the
application and opens the guided setup. Runtime location depends on the host:

- macOS: inside the Ubuntu guest in Lima; the browser is on macOS.
- Linux: on the Ubuntu/Debian host.
- Windows: inside Ubuntu on WSL 2; the browser is on Windows.

`bash scripts/runtime/manage-stack.sh full` is a development/manual rebuild
command, not the normal customer installation path.

## 3. Run setup

    bash setup/setup.sh

Setup first lists any missing tools and offers to install them
(*Type y and Enter*). It then makes sure the platform is
running, and walks you through five screens (arrows to move, Enter to tick or
continue, Esc back, Q quit):

1. **Environment** — Kubernetes (local K3s/containerd), AWS, Azure or GCP.
2. **Databases** — MySQL, PostgreSQL, MongoDB, Sybase. Pick at least one.
3. **Monitoring** — PMM, New Relic, Splunk. Every
   database is deployed with at least one tool. **MySQL always needs PMM.**
4. **Credentials** — only the settings your choices need are listed, each with
   *where to find it*. Secrets are hidden as you type; paste works. Each value
   is checked when you save it (AWS keys are verified live with AWS).
5. **Summary** — what is set, what is still missing, and what comes later.

For AWS, Azure and GCP, setup then connects that cloud's CLI and runs the same
readiness check that DEPLOY runs (section 5).

Missing something? Finish anyway and add it later in **ADMIN** — same list,
same checks, same store.

---

## 4. Settings reference

| Setting | Needed when | Where to find it |
|---|---|---|
| AWS Access Key ID | AWS | AWS console → IAM → Users → your user → Security credentials → Create access key |
| AWS Secret Access Key | AWS | Shown once, together with the key ID, when you create the access key |
| AWS Region | AWS | Region code, e.g. `eu-west-2` (London). Default `eu-west-2` |
| Azure Region | Azure | Lower-case name, e.g. `uksouth`, `westeurope` (`az account list-locations -o table`). Default `uksouth` |
| GCP Project ID | GCP | Console → project picker → *Project ID* column (or `gcloud config get-value project`) |
| GCP Region | GCP | e.g. `europe-west2` (London), `europe-west1` (Belgium) (`gcloud compute regions list`). Default `europe-west2` |
| PMM Server Token | PMM | **After** PMM DEPLOY: PMM web UI → Administration → Users and access → Service accounts → add an Admin service account → Add service token |
| New Relic License Key | New Relic | one.newrelic.com → your name → API keys → key of type *INGEST - LICENSE* |
| New Relic Account ID | New Relic + Sybase | one.newrelic.com → your name → Administration → Access management → Accounts |
| New Relic Insert Key | New Relic + Sybase | one.newrelic.com → your name → API keys → Insights insert keys |
| Splunk Admin Password | Splunk on Docker | Choose one (8+ characters). On Kubernetes and the clouds Splunk creates its own |
| Splunk licence file (.lic) | Splunk, optional | splunk.com → your account → Licenses. Without it Splunk runs on its trial licence |
| SAP ASE Installer Folder | Sybase | The folder holding `ASE_Suite.linuxamd64.tgz`, downloaded from SAP |
| Anthropic API Key | ASK AI, optional | console.anthropic.com → Settings → API keys. Everything else works without it |

**Changing a region:** do it only while that cloud is destroyed. A DEPLOY into
a new region is refused while the old cluster still exists.

---

## 5. Cloud accounts

Each cloud cluster is **3 nodes of 4 vCPU / 16 GB = 12 vCPU**. Before building,
DEPLOY checks your free vCPU quota and stops with a link if it is too low —
nothing is created.

The platform keeps its Terraform state **in your own cloud account** (created
on the first DEPLOY), so any machine with your settings can deploy and destroy
the same cluster.

### AWS
1. Enter the access key, secret and region in setup or ADMIN.
2. If the AWS CLI has no login yet, setup puts the key into it for you. An
   existing working AWS login is left as it is.
3. Quota: *Running On-Demand Standard instances* (L-1216C47A) of at least 12
   vCPU in your region (Service Quotas console).
4. State bucket: `dbplat-tfstate-<account-id>-<region>` (S3).

### Azure
1. Enter the region in setup or ADMIN.
2. Setup signs you in with `az login --use-device-code` if you are not logged
   in: open the link it prints and enter the code.
3. More than one subscription? Choose one: `az account set --subscription "<name or ID>"`.
4. Quota: *Total Regional vCPUs* and *Standard DSv5 Family vCPUs* of at least
   12 each in your region (Portal → Subscriptions → Usage + quotas). New
   subscriptions often start lower; the increase is usually approved in minutes.
5. State store: storage account in resource group `dbplat-tfstate-rg`.

### GCP
1. Enter the project ID and region in setup or ADMIN.
2. Setup runs `gcloud auth login` if you are not logged in, and sets the
   project if gcloud has none.
3. Billing must be enabled on the project. The APIs the platform needs are
   enabled on the first DEPLOY.
4. Quota: *CPUs* in your region and *CPUs (all regions)* of at least 12
   (Console → IAM & Admin → Quotas).
5. State bucket: `dbplat-tfstate-<project-id>` (Cloud Storage).
6. If a zone has no free machines (*ZONE_RESOURCE_POOL_EXHAUSTED*), DEPLOY
   stops after about 5 minutes: DESTROY, choose another GCP region, DEPLOY again.

---

## 6. Monitoring tools and Sybase

**PMM** — deployed by the platform. The token can only be created inside PMM,
so: DEPLOY PMM → open it via CONNECTION INFO → create the token (section 4) →
save it in ADMIN → then register your databases.

**New Relic** — enter the license key before deploying. Sybase monitoring
also needs the account ID and insert key.

**Splunk** (the log analytics server) — on Docker, choose the admin password in setup. On Kubernetes and
the clouds Splunk creates its own login; to look up the login for Splunk running in Kubernetes, open
CONNECTION INFO → Show.
Upload a licence file in setup or ADMIN, or run on the trial licence.

**Sybase (SAP ASE)** — SAP software is never included or downloaded by the
platform. Download `ASE_Suite.linuxamd64.tgz` from SAP under your own licence
and enter its folder as *SAP ASE Installer Folder*. The first Sybase DEPLOY
builds the image from it (details: `docs/sybase-image.md`).
Sybase runs on **local Kubernetes (K3s/containerd)**. On AWS, Azure and GCP it is
**available on request**: it needs your licensed image in a private registry
in your own cloud account. Check that your SAP licence allows running ASE in
containers on that cloud.

### Interactive SQL access (local Kubernetes)

Once Sybase ASE has been deployed and its Kubernetes pod is running, you can
open an interactive SQL session from the RunShore Linux environment (the Lima
guest on macOS, native Linux, or Ubuntu under WSL 2):

    bash apps/sybase-isql.sh

The helper uses the active Kubernetes context, locates the running Sybase pod
and launches the SAP ASE `isql` client inside the container. You do not need
to install SAP Open Client on the host OS.

The default database login is `sa`. The helper prompts for the ASE password
when connecting; the password is not embedded in the command.

At the `isql` prompt, enter SQL statements and execute each batch with `go`.
For example:

    select @@version
    go

To close the SQL session, enter:

    quit

The helper requires a running Sybase deployment in the `sybase` namespace.
It does not deploy ASE or automatically change the database.

---

## 7. Check it works

- **macOS:** run `bash scripts/install/linux_host.sh validate` inside the Lima Ubuntu guest.
- **Linux and Windows:** run the same command in the native Ubuntu/Debian host or WSL 2.
- The read-only check covers the machine, tools, K3s, the service, UI, proxy and backend;
  it must end with `RESULT: PASS`.
- **Web UI → VALIDATE** on the environment checks your tools, login and settings.
- **Cloud readiness** at any time: `bash platform/lib/cloud_login.sh aws` (or
  `azure`, `gcp`) — prints READY TO DEPLOY or the reason it is not.
- Problems: `docs/troubleshooting.md`.

---

## 8. Costs and shutting down

A deployed cloud cluster bills by the hour. When you finish, press **DESTROY**
for that cloud, then **VERIFY**: it reports anything still billing.

After DESTROY only the Terraform state store remains (a few kilobytes, a
fraction of a penny a month). Keep it: the next DEPLOY uses it. On GCP the
platform's backup service accounts also remain; they are free.
