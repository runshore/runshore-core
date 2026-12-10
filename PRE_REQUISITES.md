# RunShore — Customer Pre-requisites

- **Document:** `PRE_REQUISITES.md`
- **Version:** 1.0
- **Last reviewed:** 10 December 2026
**Audience:** Customer administrators and engineers preparing a RunShore installation

> **Please read this document before installing RunShore.** It explains the two supported ways to obtain the RunShore source package, what access is needed for Git, and how to prepare Windows/WSL authentication safely.

---

## 1. Choose how you will obtain RunShore

RunShore can be supplied in either of these ways. Choose the route agreed with your RunShore supplier.

### Option A — Guest download of a release archive

A customer may download a published, publicly accessible RunShore release archive (`.tar.gz` or `.zip`) without signing in to GitHub. This is the guest-download route.

- Use the release/archive link supplied by RunShore.
- Select the agreed release version. Do not use an unpinned development snapshot for a production installation.
- Record the release version and, where supplied, verify the published SHA-256 checksum.
- A source archive is a snapshot. It does **not** contain the complete Git repository history or the `.git` metadata needed for `git pull`, branch changes or normal Git-based updates.
- To upgrade, obtain and install a later approved release archive using the upgrade instructions supplied for that release.

**A GitHub account and Git credentials are not required to download a public guest archive.** If the release or repository is private, guest access is not possible; the supplier must provide an authorised download route or grant repository access.

### Option B — Git clone and Git-based updates

Use this route when your organisation will clone the repository and retrieve approved updates using Git.

Before cloning a private repository, each person or automation identity that accesses it must have:

1. A GitHub account or approved organisation identity.
2. Explicit permission to the RunShore repository from its owner/administrator.
3. A configured Git authentication method (HTTPS or SSH, described below).
4. A working network path to GitHub, including any corporate proxy or firewall approvals.

A public repository can generally be cloned over HTTPS without signing in, but private repository access requires authorisation. Git authentication does not grant repository permission by itself.

**Important:** Git credentials authenticate access to the repository. They are not RunShore database passwords, Kubernetes credentials, cloud credentials or application login details. Those are configured separately during deployment.

---

## 2. Supported customer environment — Windows with WSL2

For the Windows deployment path, prepare the following before installation:

- Windows with Windows Subsystem for Linux 2 (WSL2) enabled.
- An Ubuntu WSL distribution. The RunShore Windows development environment has been exercised with Ubuntu 24.04; use the Ubuntu version specified for the release you received.
- The WSL distribution must be version **2**, not WSL1.
- A normal, non-root Linux user for day-to-day RunShore work.
- `git` installed inside the WSL distribution.
- For browser-assisted GitHub login from WSL, GitHub CLI (`gh`) installed inside WSL. Alternatively, configure SSH as described below.
- Systemd enabled in WSL where required by the supplied RunShore Kubernetes/K3s setup.
- Sufficient host memory, CPU, free disk space and virtualisation resources for the database engines and workloads selected for your RunShore installation. Required capacity varies by deployment profile; use the sizing guidance supplied with that profile.

RunShore's containerd edition uses Kubernetes/K3s with containerd. Docker Desktop and Minikube are not prerequisites for this edition.

### Check WSL

Open **Windows PowerShell** and run:

```powershell
wsl.exe --list --verbose
```

Confirm that your chosen Ubuntu distribution shows `VERSION 2`.

Then open that distribution and check the Linux identity and tools:

```bash
whoami
printf 'HOME=%s\n' "$HOME"
git --version
```

For the normal customer account, `whoami` should show your named Linux user and `HOME` should be that user's home directory (for example, `/home/customername`). Do not perform normal Git operations or run the RunShore application as `root`.

If GitHub CLI is your chosen authentication method, also check:

```bash
gh --version
```

If `gh` is not installed, install it using the approved package source for your Ubuntu release before continuing.

---

## 3. Choose one Git authentication method

For Git-based access, choose **HTTPS** or **SSH**. Do not put passwords, access tokens or private keys in RunShore configuration files, scripts, command history, tickets or shared documents.

### Method A — HTTPS with GitHub CLI (recommended for straightforward browser sign-in)

This method lets the customer authenticate through the GitHub web sign-in flow without manually creating an SSH key.

Run these commands **inside the customer's Ubuntu WSL terminal**, as the normal Linux user:

```bash
gh auth login
```

Choose:

- `GitHub.com` (unless your organisation uses a different GitHub Enterprise host).
- `HTTPS` as the Git protocol.
- The browser-based authentication option when offered.

Complete the sign-in and authorisation in the browser. Return to WSL and configure Git to use the authenticated GitHub CLI credentials:

```bash
gh auth setup-git
gh auth status
```

Confirm that `gh auth status` shows the intended GitHub account and that authentication is valid. The account must still have permission to the RunShore repository.

Do not paste a personal access token (PAT) into a terminal command, script or document. If your organisation requires a PAT instead, use a fine-grained token with only the required repository access and minimum permissions, follow your organisation's expiry policy, and store it only in an approved credential manager.

### Method B — SSH key authentication

SSH is suitable where your organisation standardises on SSH keys. Generate and configure the key **inside the Ubuntu WSL distribution**, as the normal Linux user. A key created in Windows or under the Linux `root` account is a separate key and is not automatically available to the WSL user.

1. Check whether this WSL user already has a key:

   ```bash
   ls -la ~/.ssh
   ```

2. If no suitable key exists, create an Ed25519 key:

   ```bash
   ssh-keygen -t ed25519 -C "your-work-email@example.com"
   ```

   Use a strong passphrase. Accept the default file location unless your organisation's key-management policy requires a named key. Do not overwrite an existing key without first checking its owner and purpose.

3. Start an SSH agent for the current shell and add the key:

   ```bash
   eval "$(ssh-agent -s)"
   ssh-add ~/.ssh/id_ed25519
   ```

4. Display the **public** key:

   ```bash
   cat ~/.ssh/id_ed25519.pub
   ```

   Add that public key to the customer's GitHub account under **Settings → SSH and GPG keys → New SSH key**. Never send or upload the private file `~/.ssh/id_ed25519`.

5. Verify the GitHub server identity before trusting it (see Section 4), then test the account authentication:

   ```bash
   ssh -T git@github.com
   ```

   A successful authentication normally displays a greeting naming the GitHub account and says that GitHub does not provide shell access. GitHub documents that this test can return exit code `1`; judge success by the authentication message, not the exit code alone.

---

## 4. First SSH connection: verify GitHub's host key

There are two different checks in SSH:

- **Host verification** confirms that the server responding as `github.com` is the genuine GitHub host.
- **User authentication** confirms that the customer's SSH key belongs to an authorised GitHub account.

Passing one check does not mean the other has passed.

On a first connection, SSH may ask whether to trust `github.com`. This is normal, but do not accept a key blindly. Compare the displayed Ed25519 fingerprint with the fingerprint published in GitHub's official documentation:

```text
SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU
```

Official reference: [GitHub's SSH key fingerprints](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints).

For a non-interactive WSL setup, a missing `~/.ssh/known_hosts` entry can cause Git operations to fail with `Host key verification failed`, because SSH cannot ask an unattended `git fetch` process to confirm the new host. Capture the host key once, inspect its fingerprint, and only install that same captured key after comparison:

```bash
keyfile="$(mktemp)"
ssh-keyscan -t ed25519 github.com 2>/dev/null > "$keyfile"
ssh-keygen -lf "$keyfile"
```

Proceed only if the displayed fingerprint exactly matches the official GitHub fingerprint above and the official GitHub documentation still publishes that value. If it matches, install the captured key (do not fetch it again between verification and installation):

```bash
mkdir -p ~/.ssh
chmod 700 ~/.ssh
cat "$keyfile" >> ~/.ssh/known_hosts
chmod 600 ~/.ssh/known_hosts
rm -f "$keyfile"
```

If the fingerprint does not match, remove the temporary file and stop. Do not install the key.

If the fingerprint does not match, stop. Do not add the key, delete existing host records, disable host-key checking or use `StrictHostKeyChecking=no`. Contact your IT/security team or RunShore supplier.

If your organisation uses GitHub Enterprise or a GitHub host other than `github.com`, do not use the fingerprint above. Obtain the correct host name and fingerprint from your organisation's administrator.

---

## 5. Keep the Linux user and repository location consistent

WSL keeps SSH keys, known-host records, Git configuration and credentials in the home directory of the Linux user. For example:

- `/home/customername/.ssh/known_hosts` belongs to `customername`.
- `/root/.ssh/known_hosts` belongs to `root`.

These are separate environments. A successful Git login as one user does not automatically authenticate another user.

For this reason:

- Use one designated, non-root Linux account for RunShore Git and application work.
- Clone the repository into that account's home/work directory.
- Do not alternate between `sudo git ...`, a root shell and the normal account.
- Do not create duplicate RunShore working copies under both `/root` and `/home/<user>` unless the deployment design explicitly requires separate copies.
- Do not change the WSL default user to `root` to work around a Git authentication problem.

Before a Git operation, confirm the identity and working directory:

```bash
whoami
printf 'HOME=%s\n' "$HOME"
pwd
git status --short --branch
```

---

## 6. Clone the approved RunShore repository

Obtain the exact repository URL, release branch or tag, and access instructions from your RunShore supplier. Do not guess the repository name or use an unapproved development branch.

For HTTPS, the URL normally has this form:

```text
git clone https://github.com/OWNER/REPOSITORY.git
```

For SSH, the URL normally has this form:

```text
git clone git@github.com:OWNER/REPOSITORY.git
```

Replace `OWNER/REPOSITORY` with the exact values supplied to your organisation. Run the clone from the designated non-root WSL account. After cloning, verify the checkout:

```bash
cd REPOSITORY_DIRECTORY
git status --short --branch
git remote -v
```

Do not commit or push customer changes to a supplier repository unless the supplier has explicitly authorised that workflow.

---

## 7. Laptop sleep, WSL resume and interrupted Git operations

A laptop entering sleep can interrupt network connections used by WSL, including SSH sessions to GitHub. After resuming, check WSL and network access before retrying a failed synchronisation.

Recommended operating practice:

- Complete or safely stop installation, upgrade, backup and restore operations before putting the laptop to sleep.
- Keep the laptop on reliable power and network during lengthy deployment or database operations.
- After resume, confirm that the WSL distribution is running and that network connectivity has returned.
- If a Git command appears stuck, inspect the running processes and repository state before starting another `git fetch`, `git pull` or sync operation.
- Do not launch duplicate synchronisation jobs against the same working copy.
- If SSH reports `Host key verification failed`, check the active Linux user, `$HOME`, `~/.ssh/known_hosts` and the official GitHub fingerprint. Do not disable host verification to make the error disappear.
- Do not use `wsl --shutdown`, unregister a distribution or reset WSL as an initial troubleshooting step. Those actions stop running services and can interrupt database workloads.

If a WSL or Git problem persists, capture the exact command and output and provide it to your RunShore administrator. Do not send private keys, passwords or access tokens.

---

## 8. Customer preparation checklist

Complete the relevant items before the installation appointment.

### Required for every Windows/WSL installation

- [ ] Confirm the Windows host and WSL2 are available.
- [ ] Confirm the approved Ubuntu WSL distribution and version.
- [ ] Confirm the designated non-root Linux username and home directory.
- [ ] Confirm systemd is enabled if required by the supplied K3s deployment.
- [ ] Confirm adequate CPU, memory and free disk capacity for the chosen deployment profile.
- [ ] Confirm network access to required package registries, container registries and other endpoints listed in the release-specific network requirements.
- [ ] Decide whether the installation will use a guest release archive or Git-based access.

### If using a guest release archive

- [ ] Obtain the approved public release/archive URL from RunShore.
- [ ] Record the release version.
- [ ] Obtain and verify the SHA-256 checksum if one is published.
- [ ] Obtain the matching installation and upgrade instructions.

### If using Git-based access

- [ ] Obtain the exact repository URL and approved branch/tag from RunShore.
- [ ] Confirm that the named GitHub account has repository permission where required.
- [ ] Install Git inside the WSL distribution.
- [ ] Choose HTTPS with GitHub CLI or SSH authentication.
- [ ] Complete authentication as the designated non-root WSL user.
- [ ] For SSH, verify the GitHub host fingerprint and confirm that the public key is registered with the correct GitHub account.
- [ ] Confirm that the authorised account can access the repository before the installation appointment.

---

## 9. Information to obtain from your RunShore supplier

The supplier should provide these release-specific details; customers should not infer them:

- Approved RunShore release number and package/archive location.
- Whether the repository/archive is public or private.
- Exact Git repository URL and approved branch/tag, if Git access is required.
- GitHub organisation/repository access process and support contact.
- Supported Windows and Ubuntu/WSL versions for that release.
- Sizing guidance for the selected databases and workloads.
- Required network destinations, ports and proxy settings.
- Installation, backup, restore and upgrade instructions.
- Published checksum/signature verification information for the release package.

---

## 10. Security reminders

- Never share a GitHub password, personal access token, SSH private key, database password, cloud secret or Kubernetes credential with support personnel.
- Only the SSH **public** key (`.pub`) may be added to GitHub or shared for key registration.
- Use an organisation-approved credential manager and token policy.
- Grant repository access to named users or approved automation identities; do not share one employee's GitHub login with a team.
- Keep customer configuration, secrets, database dumps and backups out of public repositories.
- Report unexpected SSH host-key changes to your IT/security team before proceeding.

---

## Official GitHub references

- [About authentication to GitHub](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/about-authentication)
- [Authenticating with GitHub CLI](https://docs.github.com/en/github-cli/github-cli/authenticating-with-github-cli)
- [About SSH](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/about-ssh)
- [Generating a new SSH key and adding it to the ssh-agent](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/generating-a-new-ssh-key-and-adding-it-to-the-ssh-agent)
- [Adding a new SSH key to your GitHub account](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/adding-a-new-ssh-key-to-your-github-account)
- [Testing your SSH connection](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/testing-your-ssh-connection)
- [GitHub's SSH key fingerprints](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints)
- [Downloading source code archives](https://docs.github.com/en/repositories/working-with-files/using-files/downloading-source-code-archives)

---

**End of customer pre-requisites.**
