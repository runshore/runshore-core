# Client setup guide

How to configure the Database Assessment Platform for your own environment and
accounts. You do this once; every setting can be changed later in the web UI
under **ADMIN**.

No credentials ship with a release. Everything you enter stays on the machine
that runs the platform, in `shared/secrets/runtime/` (git-ignored, never
committed, never printed in logs — only setting *names* appear).

---

## 1. Before you start

**Machine** — one of these:

| Machine | What it needs |
|---|---|
| **Linux**: Ubuntu 24.04 / 22.04 or Debian 12, with systemd | A VM on VMware, Hyper-V, VirtualBox or a cloud, or a Linux PC. Nothing to enable inside the VM (RunShore's local Kubernetes, k3s, runs plain containers). 4 CPUs, 8 GB RAM (12 GB or more for the full platform), 20 GB free disk, internet, a user with sudo. See **Linux machine** below. |
| **Windows 10** (build 19041 or newer) **or 11**, Home or Pro | RunShore runs in Ubuntu under WSL 2. CPU virtualisation must be on in the BIOS; a script checks that and sets up the rest. See **Windows PC** below. |
| **Mac**, macOS 13 or newer | **Apple silicon recommended:** Homebrew has no ready-made builds for Intel Macs (since September 2026), so on an Intel Mac the few tools that come from Homebrew (Azure CLI, psql, mysql) may compile and take a long time. |

The tool list below is for the Mac. On Linux and Windows the installer uses k3s
instead of Docker Desktop and minikube; run `bash scripts/install/check_prereqs.sh`
to see what that machine still needs.

**Tools** — setup installs whatever is missing (section 3). To see the list
first without installing anything:

    bash scripts/install/install_prereqs_macos.sh --dry-run

| Group | What is installed when missing |
|---|---|
| Homebrew | Homebrew itself (everything else comes through it or the vendor's own download) |
| Required | Docker Desktop, Go 1.27, Node.js + npm, Google Chrome |
| Kubernetes | kubectl, minikube, Helm |
| Cloud | Terraform, AWS CLI, Azure CLI, Google Cloud CLI (with the GKE login plugin) |
| Platform scripts | python3, jq |
| Database clients | psql, mysql, mongosh |
| Java build tools | Eclipse Temurin JDK 25 LTS (`java`, `javac`, `jar`, `javadoc`) and Apache Maven 3.10.0+ |
| Extras | iTerm2 |

Anything already installed is left alone. Your Mac password is asked once
(Homebrew, Docker Desktop, the JDK and Go install system-wide). Maven is
installed under your home directory. The log is `~/dbplat-install.log`.
On the first start of Docker Desktop, accept its terms in the Docker window.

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

### Linux machine (Ubuntu / Debian)

Everything runs **on that machine**, as your normal user (sudo is asked for when needed).

1. **Get RunShore.** Copy the release file to the machine, then:

       sha256sum -c database-assessment-platform-vX.Y.Z.tar.gz.sha256
       tar -xzf database-assessment-platform-vX.Y.Z.tar.gz
       cd database-assessment-platform-vX.Y.Z

2. **Install:** `bash scripts/install/linux_host.sh deploy`. It installs the
   missing tools (about 15-25 minutes: k3s, Go, Node.js, Chrome, Terraform, the
   AWS / Azure / Google Cloud CLIs, the database clients), starts RunShore (the
   first start builds it), runs setup (section 3) and finally asks to start
   RunShore whenever the machine boots: answer `y`.
3. **Check:** `bash scripts/install/linux_host.sh validate` (changes nothing).
   It must end with `RESULT: PASS`.
4. **Open** <http://127.0.0.1:5173/> in Chrome on that machine. A VM with no
   desktop: open an SSH tunnel from your own computer and browse there. All three
   ports are needed (the UI calls 9999 and 8080 on the same address):

       ssh -L 5173:127.0.0.1:5173 -L 9999:127.0.0.1:9999 -L 8080:127.0.0.1:8080 you@vm-address

5. **After a reboot** RunShore starts by itself. Status:
   `bash scripts/install/runshore_service_linux.sh status`.
6. **Remove:** `bash scripts/install/linux_host.sh destroy`. It asks first, then
   removes the start-at-boot service, stops RunShore and removes only the tools
   the installer added -- **including k3s and anything deployed to the local
   cluster**. Your RunShore folder and settings stay; it prints the command to
   delete them too.

### Windows PC (WSL 2)

1. **Download and unpack** the release file on Windows (PowerShell):

       tar -xzf $HOME\Downloads\database-assessment-platform-vX.Y.Z.tar.gz -C $HOME\Downloads

2. **Prepare Windows.** Open PowerShell with **Run as administrator**, go to the
   unpacked folder, then:

       powershell -NoProfile -ExecutionPolicy Bypass -File scripts\install\windows\prepare_windows_host.ps1

   It checks and sets up, step by step: the Windows version; **CPU virtualisation
   in the BIOS** (the one thing a script cannot switch on -- if it is off, it
   stops and explains how, per PC maker; on a company laptop ask IT); the Windows
   features for WSL (then *restart Windows and run it again*); WSL itself; Ubuntu
   24.04 as `RunShore-Ubuntu-24.04` (you create your Linux user once, then *run it
   again*); systemd; memory for Linux (`.wslconfig`); and a logon task that opens
   RunShore in Chrome when you log on. `-CheckOnly` only reports. It ends with
   `READY`.
3. **Open Ubuntu** (`RunShore-Ubuntu-24.04` in the Start menu) and unpack the
   release **inside Linux** (much faster than working under `/mnt/c`):

       tar -xzf /mnt/c/Users/<you>/Downloads/database-assessment-platform-vX.Y.Z.tar.gz -C ~
       cd ~/database-assessment-platform-vX.Y.Z

4. Continue with **Linux machine** steps 2-6 above. Open RunShore in Chrome on
   Windows. After a restart, it starts when you log on.

Memory: WSL gets this PC's memory minus 4 GB, at most 12 GB. On an 8 GB laptop
that is about 4-5 GB: enough for setup and a small cluster, not the full platform.

---

## 2. Start the platform

**Linux and Windows:** `linux_host.sh deploy` already did this (section 1).

**Mac:**

    bash scripts/runtime/manage-stack.sh full

Then open <http://127.0.0.1:5173> in Chrome. The first run installs the npm
packages, so it takes a few minutes.

---

## 3. Run setup

    bash setup/setup.sh

Setup first lists any missing tools and offers to install them
(*Type y and Enter*). It then makes sure the platform is
running, and walks you through five screens (arrows to move, Enter to tick or
continue, Esc back, Q quit):

1. **Environment** — Docker, Kubernetes (local minikube), AWS, Azure or GCP.
2. **Databases** — MySQL, PostgreSQL, MongoDB, Sybase. Pick at least one.
3. **Monitoring** — PMM, New Relic, Splunk (and CloudWatch on AWS). Every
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

**Splunk** — on Docker, choose the admin password in setup. On Kubernetes and
the clouds Splunk creates its own; see it under CONNECTION INFO → Show.
Upload a licence file in setup or ADMIN, or run on the trial licence.

**Sybase (SAP ASE)** — SAP software is never included or downloaded by the
platform. Download `ASE_Suite.linuxamd64.tgz` from SAP under your own licence
and enter its folder as *SAP ASE Installer Folder*. The first Sybase DEPLOY
builds the image from it (details: `docs/sybase-image.md`).
Sybase runs on **Docker and local Kubernetes**. On AWS, Azure and GCP it is
**available on request**: it needs your licensed image in a private registry
in your own cloud account. Check that your SAP licence allows running ASE in
containers on that cloud.

### Interactive SQL access (local Kubernetes)

Once Sybase ASE has been deployed and its Kubernetes pod is running, you can
open an interactive SQL session directly from your Mac:

    bash tools/client-apps/sybase-isql.sh

The helper uses your active Kubernetes context, locates the running Sybase pod
and launches the SAP ASE `isql` client inside the container. You do not need
to install SAP Open Client on your Mac.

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

- **Linux and Windows:** `bash scripts/install/linux_host.sh validate` -- machine,
  tools, k3s, the service, the UI, proxy and backend; must end with `RESULT: PASS`.
- **Web UI → VALIDATE** on the environment checks your tools, login and settings.
- **Cloud readiness** at any time: `bash platform/lib/cloud_login.sh aws` (or
  `azure`, `gcp`) — prints READY TO DEPLOY or the reason it is not.
- Problems: `docs/troubleshooting.md` (ASK AI knows it too).

---

## 8. Costs and shutting down

A deployed cloud cluster bills by the hour. When you finish, press **DESTROY**
for that cloud, then **VERIFY**: it reports anything still billing.

After DESTROY only the Terraform state store remains (a few kilobytes, a
fraction of a penny a month). Keep it: the next DEPLOY uses it. On GCP the
platform's backup service accounts also remain; they are free.
