# RunShore — Customer Pre-requisites

- **Document:** `PRE_REQUISITES.md`
- **Version:** 1.1
- **Last reviewed:** 10 December 2026
- **Audience:** Customer administrators and engineers preparing a RunShore containerd-edition installation

> **Read this document before installation.** It covers the three supported host paths: macOS with Lima, Windows with WSL2, and native Linux. It also explains guest release downloads, Git authentication, and the information RunShore must provide before installation.

---

## 1. Choose how to obtain RunShore

Agree the delivery method and exact release with your RunShore supplier before starting.

### Option A — Guest download of a release archive

A customer may download a publicly accessible RunShore release archive (`.tar.gz` or `.zip`) without signing in to GitHub.

- Use the release URL supplied by RunShore; do not substitute an unpinned development snapshot for an approved release.
- Record the release version and verify the published SHA-256 checksum when one is supplied.
- A release archive is a source snapshot. It does **not** contain the Git repository history or `.git` metadata required for `git pull`, branch switching, or ordinary Git-based updates.
- A public archive does not require a GitHub account or Git credentials. A private archive requires an authorised delivery route or repository access.
- Use the installation path for your operating system in Section 2, 3, or 4. The Windows PowerShell bundle installer described in Section 3 accepts a **Git bundle**, not a `.tar.gz` release archive.

### Option B — Git clone and Git-based updates

Use this route when your organisation will clone the repository and retrieve approved updates using Git.

For private repository access, each person or automation identity needs:

1. A GitHub account or approved organisation identity.
2. Explicit permission to the RunShore repository from its owner/administrator.
3. A configured authentication method (HTTPS or SSH, Section 5).
4. Network access to GitHub, including any corporate proxy/firewall approvals.

A public repository can generally be cloned over HTTPS without signing in. Private repository access requires authorisation. Authentication does not itself grant repository permissions.

**Important:** Git credentials are separate from RunShore database, Kubernetes, cloud, and application credentials. Do not put Git passwords, access tokens, or private SSH keys in RunShore configuration files.

### Release archive versus Git bundle

These are different formats:

- A `.tar.gz` or `.zip` release archive contains source files, but no Git history.
- A Git bundle is a Git transport file containing Git objects and refs. It is not a tarball and cannot be substituted for one.

The current Windows PowerShell installer (`scripts/install/windows/install_runshore_windows.ps1`) verifies its `-Bundle` input using `git bundle verify` and checks for the requested branch ref. Do not pass a `.tar.gz` or `.zip` file to `-Bundle`.

---

## 2. macOS host — Lima Ubuntu guest

RunShore does not run its Kubernetes platform directly on macOS. The macOS installer creates or reuses an isolated Ubuntu virtual machine managed by Lima. The application, Go, Node.js, K3s, and containerd run inside that Linux guest.

### Host prerequisites

- A supported macOS host with hardware virtualisation available and enough resources for the selected databases and workloads.
- Homebrew installed and available in the Terminal environment.
- Git CLI (`git`) available on the Mac for Git-based clone, fetch, and updates. Check with `git --version`; if it is missing, install it using your organisation-approved method before choosing Git-based access. Git is not required for a public guest release archive.
- Lima (`limactl`). The RunShore macOS prerequisite installer installs Lima with Homebrew when it is missing.
- An internet connection to the required official package and container registries.

The current shared installer manifest specifies Ubuntu **24.04** for the Lima guest. Its default VM profile is **4 CPUs, 8 GiB memory, and 80 GiB disk**. The installer supports overrides through `RUNSHORE_LIMA_CPUS`, `RUNSHORE_LIMA_MEMORY_GIB`, and `RUNSHORE_LIMA_DISK_GIB`. These are defaults, not a guarantee that every database/workload profile will fit; follow the sizing guidance supplied for your deployment.

The Lima configuration is intentionally isolated:

- No macOS host directories are mounted into the guest (`mounts: []`).
- Lima's own system and user containerd are disabled; K3s provides the guest containerd runtime.
- The installer forwards RunShore web/API ports `5173`, `9999`, and `8080`. Additional application/observability ports are forwarded when included in the configured VM profile.

An existing Lima VM is reused rather than silently reconfigured. Its CPU, memory, disk, and mount settings are not automatically resized. The installer checks required isolation and port-forward settings and stops if the existing VM does not meet its safety checks.

### Installation

1. Obtain the approved source release archive, or clone the approved Git repository onto the Mac (Section 5).
2. Open Terminal in the extracted source directory or the Git working tree.
3. Run the macOS customer entry point:

   ```bash
   bash scripts/install/macos_lima.sh
   ```

4. Follow the installer and the shared setup prompts. RunShore is opened at `http://127.0.0.1:5173/` when setup completes.

### Git authentication on macOS

If you use Git, authenticate on the **Mac host**, as the macOS user who owns the checkout. The macOS installer transfers a source archive into Lima and excludes `.git` metadata, credentials, secrets, runtime state, and dependency directories. It does not copy your Mac SSH private key or GitHub CLI credentials into Ubuntu.

For a Git-based update, fetch/pull the approved source on the Mac first. Then use the explicit source-update path supplied by the RunShore installer documentation. The macOS installer requires `RUNSHORE_UPDATE_GUEST_SOURCE=1` to replace source in an existing guest; it backs up the existing guest source before updating and preserves runtime state and customer secrets.

For a guest archive installation, no Git credentials are required for a public archive.

---

## 3. Windows host — WSL2 Ubuntu

RunShore runs inside an Ubuntu WSL2 distribution. Windows PowerShell prepares the Windows host; the RunShore application, K3s, and containerd run inside Ubuntu.

### Windows host prerequisites

The current Windows preparation script checks for:

- Windows 10 build **19041 or newer**, or Windows 11.
- CPU virtualisation enabled in BIOS/UEFI (Intel VT-x or AMD-V/SVM). A script cannot enable this firmware setting.
- Windows Subsystem for Linux and Virtual Machine Platform features enabled.
- An up-to-date WSL installation with WSL version 2 as the default.
- The Ubuntu version specified by the release manifest (currently Ubuntu **24.04**).
- A named, normal non-root Linux user created during the first Ubuntu launch.
- `systemd=true` in `/etc/wsl.conf` because the K3s service requires systemd.

The preparation script also configures WSL resource/idle behaviour and a Windows logon task for starting RunShore. The resource values are derived from the host and customer configuration; review the resulting settings for your machine and workload profile.

### Prepare the Windows host

Run **Windows PowerShell as Administrator** from the extracted RunShore source directory:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install\windows\prepare_windows_host.ps1
```

For a read-only assessment (no host changes), run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install\windows\prepare_windows_host.ps1 -CheckOnly
```

The preparation script may ask for Windows features to be enabled and a Windows restart. Complete the requested restart, create the Linux user if prompted, and rerun the preparation script as instructed.

### Install from a guest release archive

The current PowerShell installer does not accept a `.tar.gz` release archive. For the guest-archive route:

1. Complete Windows/WSL host preparation above.
2. Extract the supplied release archive into a directory inside the Ubuntu WSL filesystem (not under `/root`). Follow the extraction instructions supplied with that exact archive format.
3. Open the WSL distribution as the named, non-root Linux user.
4. Change into the extracted RunShore directory and confirm that `setup/setup.sh` exists.
5. Run the shared Linux setup:

   ```bash
   bash setup/setup.sh
   ```

### Install from a Git bundle using the PowerShell installer

The current convenience installer `scripts/install/windows/install_runshore_windows.ps1` requires `-Bundle` to be a **Git bundle**. The bundle must contain the branch named by `-Branch`. Run PowerShell as Administrator:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install\windows\install_runshore_windows.ps1 -Bundle C:\path\to\runshore.bundle -Branch APPROVED_BRANCH
```

Replace the path and branch with the exact values provided by RunShore. Do not use the script's development default branch for a production installation unless RunShore explicitly approves it. The installer creates or fast-forwards the WSL checkout from the bundle, then runs `bash setup/setup.sh` inside WSL.

The installer configures the checkout's Git remote to the RunShore GitHub SSH URL. For subsequent Git-based updates, configure and test SSH authentication **inside the same WSL Linux user account** (Section 5). A key configured in Windows or under WSL `root` is not automatically available to the normal WSL user.

---

## 4. Native Linux host

The native Linux path runs RunShore directly on the Linux host. The installer documentation identifies these tested operating-system targets:

- Ubuntu 24.04
- Ubuntu 22.04
- Debian 12

The host must use systemd because K3s runs as a systemd service. The installer supports AMD64 (`amd64`) and ARM64 (`arm64`) for its core architecture-aware setup; individual optional database tools and vendor packages may have narrower platform support.

### Recommended host resources

The Linux validation script reports these as recommendations:

- **CPU:** 4 or more cores.
- **Memory:** 8 GiB or more.
- **Free disk:** 20 GiB or more in the RunShore filesystem.

Actual requirements depend on the database engines, replicas, observability components, and workloads selected. Obtain a deployment-specific sizing profile from RunShore.

### User and software prerequisites

- Run installation as a normal, non-root Linux user. The installer requests `sudo` only when required.
- Ensure systemd is running.
- Have network access to the official operating-system, Go, Node.js, Kubernetes, Helm, and container registries/package sources required by the chosen deployment.
- The standard installer profile installs the RunShore source runtime (Go and Node.js), K3s/containerd, `kubectl`, Helm, and platform utilities including Python 3, `jq`, Git, `curl`, and `lsof`, plus Terraform and the AWS, Azure and GCP CLIs.
- Database clients and SAP ASE/Podman tooling are optional profiles or feature-specific prerequisites; install only those required by your selected deployment.
- Docker and Minikube are not installed by the containerd-edition customer installer.

### Installation and validation

From the RunShore source directory (either extracted from the approved archive or cloned from the approved Git repository), run:

```bash
bash scripts/install/linux_host.sh deploy
```

The deploy action runs `setup/setup.sh`. After installation, run the read-only host validation:

```bash
bash scripts/install/linux_host.sh validate
```

The validation checks the operating system, systemd, required tools, database clients, containerd CLI, K3s node readiness, service state, and the RunShore UI/proxy/backend health endpoints.

---

## 5. Git authentication — common requirements for macOS, Windows, and Linux

Configure Git authentication on the machine and under the user account that actually runs `git`:

| Platform | Where Git authentication belongs |
|---|---|
| macOS with Lima | On the macOS host account that clones/updates the source. Git metadata and credentials are not copied into the Lima guest by the macOS installer. |
| Windows with WSL2 | Inside the Ubuntu WSL distribution, under the named non-root Linux account. |
| Native Linux | On the Linux host, under the named non-root Linux account. |

For a private repository, confirm the user's GitHub account has repository permission before attempting to clone or fetch. Do not share a colleague's account or use a common team login.

### Method A — HTTPS with GitHub CLI

Install GitHub CLI (`gh`) using the approved package source for your host, then run this in the terminal/user account that will perform the Git operations:

```bash
gh auth login
```

Choose `GitHub.com`, `HTTPS`, and the browser-based authentication option when offered. Then run:

```bash
gh auth setup-git
gh auth status
```

Confirm that the intended GitHub account is authenticated and has access to the RunShore repository. GitHub CLI is an additional tool; it is not installed by every RunShore host-prerequisite script.

If your organisation requires a personal access token, use an organisation-approved fine-grained token with minimum repository permissions and an expiry policy. Store it only in an approved credential manager. Do not paste it into command arguments, scripts, logs, or shared documents.

### Method B — SSH key authentication

Use SSH when required by your organisation. Generate and register the key on the platform/user account that will run Git. Do not overwrite an existing key without checking it first.

Check for existing keys:

```bash
ls -la ~/.ssh
```

If no suitable key exists, create an Ed25519 key:

```bash
ssh-keygen -t ed25519 -C "your-work-email@example.com"
```

Use a strong passphrase. Add the public key (`id_ed25519.pub`) to the correct GitHub account under **Settings → SSH and GPG keys → New SSH key**. Never upload or share the private key (`id_ed25519`).

For a shell session, start the agent and add the key:

```bash
eval "$(ssh-agent -s)"
ssh-add ~/.ssh/id_ed25519
```

Then verify the GitHub host identity (Section 6) and test user authentication:

```bash
ssh -T git@github.com
```

A successful test displays a greeting naming the authenticated GitHub account and says that GitHub does not provide shell access. GitHub documents that this command may return exit code 1; inspect the authentication message rather than relying only on the exit code.

---

## 6. First SSH connection — verify GitHub's host key

SSH performs two distinct checks:

- **Host verification** confirms that the server responding as `github.com` is the genuine GitHub host.
- **User authentication** confirms that the SSH key belongs to an authorised GitHub account.

Passing one check does not mean the other has passed.

Before trusting a first connection, compare the Ed25519 fingerprint shown by SSH with GitHub's currently published fingerprint:

```text
SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU
```

Official reference: [GitHub's SSH key fingerprints](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints).

For an auditable check, capture the key once and inspect that captured key's fingerprint:

```bash
keyfile="$(mktemp)"
ssh-keyscan -t ed25519 github.com 2>/dev/null > "$keyfile"
ssh-keygen -lf "$keyfile"
```

Proceed only if the displayed fingerprint exactly matches GitHub's official documentation at the time of installation. If it matches, install the same captured key (do not fetch it again between verification and installation):

```bash
mkdir -p ~/.ssh
chmod 700 ~/.ssh
cat "$keyfile" >> ~/.ssh/known_hosts
chmod 600 ~/.ssh/known_hosts
rm -f "$keyfile"
```

If the fingerprint differs, stop and contact your IT/security team or RunShore supplier. Do not accept an unexpected key, delete existing host records to suppress an error, disable host-key checking, or use `StrictHostKeyChecking=no`.

For GitHub Enterprise or another SSH host, obtain that host's name and fingerprint from your organisation administrator; do not use the `github.com` fingerprint.

---

## 7. Keep user accounts and repository locations consistent

SSH keys, `known_hosts`, Git configuration, and GitHub CLI credentials belong to a particular OS/Linux user. For example, `/home/customer/.ssh/known_hosts` and `/root/.ssh/known_hosts` are separate. Authentication configured for one user is not automatically available to another.

- Use one designated, non-root account for RunShore source and application work.
- On Windows, perform Linux Git operations as the named WSL user, not `root`.
- On macOS with Lima, perform Git clone/fetch on the Mac host if using the standard macOS source-transfer installer.
- Do not alternate between `sudo git`, a root shell, and the normal account.
- Do not create duplicate working copies under different home directories unless the deployment design explicitly requires them.

Before a Git operation, confirm the identity and working directory:

```bash
whoami
printf 'HOME=%s\n' "$HOME"
pwd
git status --short --branch
```

For Git clone, obtain the exact repository URL and approved branch/tag from RunShore. HTTPS URL example:

```text
git clone https://github.com/OWNER/REPOSITORY.git
```

SSH URL example:

```text
git clone git@github.com:OWNER/REPOSITORY.git
```

Do not commit or push customer changes to a supplier repository unless RunShore has explicitly authorised that workflow.

---

## 8. Sleep, resume, and interrupted operations

A computer entering sleep can interrupt network connections used by Git/SSH and suspend virtual machines or WSL. After resume:

- Confirm the host and the relevant Linux guest/distribution are running.
- Confirm network access to GitHub and required registries has returned.
- Check whether a Git operation is still running before starting another fetch, pull, or sync.
- Do not launch duplicate synchronisation jobs against the same working copy.
- Complete or safely stop installation, upgrade, backup, and restore operations before deliberately putting the computer to sleep.
- Do not use `wsl --shutdown`, unregister a WSL distribution, or reset a VM as an initial troubleshooting step; these actions stop running services and can interrupt database workloads.
- If SSH reports `Host key verification failed`, check the active user, home directory, `~/.ssh/known_hosts`, and GitHub's official fingerprint. Do not disable host verification.

Capture the exact command and error for your RunShore administrator. Never send private keys, passwords, or access tokens.

---

## 9. Customer preparation checklist

### Required for every installation

- [ ] Confirm the approved RunShore edition, release number, and deployment profile.
- [ ] Choose public guest archive delivery or Git-based access.
- [ ] Obtain the matching installation instructions and published checksum/signature information where available.
- [ ] Confirm network access to required package registries, container registries, and other release-specific endpoints.
- [ ] Confirm host CPU, memory, disk, and virtualisation capacity for the selected databases and workloads.
- [ ] Decide which optional database clients, observability components, and SAP ASE capabilities are required.

### macOS with Lima

- [ ] Homebrew is installed and available in Terminal.
- [ ] Lima can be installed or is already installed.
- [ ] The Mac has capacity for the Ubuntu guest (current default: 4 CPUs, 8 GiB RAM, 80 GiB disk; tune to the deployment profile).
- [ ] The customer understands that the app runs inside the Ubuntu Lima guest and that the standard installer does not mount the Mac filesystem into it.
- [ ] Git access, when required, is configured on the Mac host account.

### Windows with WSL2

- [ ] Windows 10 build 19041 or newer, or Windows 11.
- [ ] CPU virtualisation is enabled in BIOS/UEFI.
- [ ] WSL and Virtual Machine Platform features are enabled; WSL2 is installed and updated.
- [ ] The release-approved Ubuntu WSL distribution is installed (currently Ubuntu 24.04).
- [ ] A named, non-root Linux user exists and systemd is enabled.
- [ ] The customer knows whether the supplied file is a `.tar.gz`/`.zip` archive or a Git `.bundle`; they are not interchangeable.
- [ ] Git authentication, if required for future fetches/updates, is configured inside WSL for the named Linux user.

### Native Linux

- [ ] Ubuntu 24.04/22.04 or Debian 12 is available with systemd running.
- [ ] Installation will be run as a normal, non-root user with sudo access.
- [ ] Recommended resources are available: 4+ CPUs, 8+ GiB RAM, and 20+ GiB free disk (confirm deployment-specific sizing).
- [ ] Required core packages and optional feature profiles are agreed.
- [ ] Git authentication, if using Git, is configured for the normal Linux user.

### If using Git

- [ ] Exact repository URL and approved branch/tag have been supplied.
- [ ] Named GitHub account has the required repository permission.
- [ ] HTTPS/GitHub CLI or SSH authentication is configured and tested on the correct host/user.
- [ ] For SSH, the public key is registered with the intended GitHub account and the GitHub host fingerprint has been verified.
- [ ] Any corporate firewall/proxy approval is complete.

---

## 10. Information RunShore must provide

The RunShore supplier should provide these release-specific details; customers should not infer them:

- Approved edition and release number, release archive or Git bundle location, and checksum/signature.
- Whether the Git repository is public or private.
- Exact Git repository URL and approved branch/tag.
- For Windows PowerShell bundle installation: the Git bundle file and the exact branch ref contained in it. A `.tar.gz` archive is not a valid `-Bundle` input.
- GitHub organisation/repository access process and support contact.
- Supported macOS version, Windows version, Ubuntu/WSL version, and Linux distribution for the release.
- Sizing guidance for the selected databases and workloads.
- Required network destinations, ports, proxy settings, and package/container registry access.
- Installation, backup, restore, upgrade, and support instructions.
- Which optional database clients, observability agents, and SAP ASE capabilities are included in the installation profile.

---

## 11. Security reminders

- Never share a GitHub password, personal access token, SSH private key, database password, cloud secret, or Kubernetes credential with support personnel.
- Only the SSH **public** key (`.pub`) may be added to GitHub or shared for key registration.
- Use an organisation-approved credential manager and token policy.
- Grant repository access to named users or approved automation identities; do not share one employee's GitHub login with a team.
- Keep customer configuration, secrets, database dumps, and backups out of public repositories.
- Report unexpected SSH host-key changes to your IT/security team before proceeding.
- SAP ASE installation media is customer-supplied licensed software. Customers must obtain it from SAP using their own entitlement. RunShore does not bundle or redistribute SAP installation media.

---

## Official references

- [GitHub authentication](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/about-authentication)
- [Authenticating with GitHub CLI](https://docs.github.com/en/github-cli/github-cli/authenticating-with-github-cli)
- [About SSH](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/about-ssh)
- [Generating an SSH key and adding it to the ssh-agent](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/generating-a-new-ssh-key-and-adding-it-to-the-ssh-agent)
- [Adding an SSH key to your GitHub account](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/adding-a-new-ssh-key-to-your-github-account)
- [Testing your SSH connection](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/testing-your-ssh-connection)
- [GitHub SSH key fingerprints](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints)
- [Downloading source code archives](https://docs.github.com/en/repositories/working-with-files/using-files/downloading-source-code-archives)

---

**End of customer pre-requisites.**
