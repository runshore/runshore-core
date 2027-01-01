# Vendor and upstream sources used by RunShore

This page lists the vendor, upstream and standards locations that RunShore's installers, deploy scripts and LEARN lessons rely on, and what each one is used for. Every address below appears in the repository, in the file named beside it. Use it to find where a tool, chart or manifest comes from, and which official documentation to read when something fails.

Nothing here is a certification or a pinned version unless a version is shown. Check the vendor page for the current release. RunShore pins some versions (for example the PXC operator at v1.20.0, the Calico manifest at v3.28.0 and Kubernetes packages at v1.30); the scripts named below are the source of truth.

## Where installers download from

These are fetched by `scripts/install/install_prereqs_linux.sh` and related scripts on a Linux host. Installers that run as root verify what they download; see `docs/reference/security-model.md`.

| Tool | Source | Used in |
|---|---|---|
| K3s (local Kubernetes) | `https://get.k3s.io` | `scripts/install/install_prereqs_linux.sh` |
| kubectl | `https://dl.k8s.io/release/stable.txt` (version lookup) | `scripts/install/install_prereqs_linux.sh` |
| Terraform (HashiCorp apt repository) | `https://apt.releases.hashicorp.com` and its `/gpg` key | `scripts/install/install_prereqs_linux.sh` |
| AWS CLI | `https://awscli.amazonaws.com` | `scripts/install/install_prereqs_linux.sh` |
| Azure CLI (Microsoft apt repository) | `https://packages.microsoft.com/repos/azure-cli/` and `https://packages.microsoft.com/keys/microsoft.asc` | `scripts/install/install_prereqs_linux.sh` |
| Google Cloud CLI (apt repository) | `https://packages.cloud.google.com/apt` and its `apt-key.gpg` | `scripts/install/install_prereqs_linux.sh` |
| MongoDB database tools | `https://fastdl.mongodb.org/tools/db` | `scripts/install/install_prereqs_linux.sh` |
| Kubernetes packages for self-built clusters (v1.30) | `https://pkgs.k8s.io/core:/stable:/v1.30/deb/` and its `Release.key` | `platform/cloud/kubernetes/bootstrap/install_kubernetes_prerequisites.sh` |
| Homebrew (macOS) | `https://brew.sh` | `README.md` |
| Inno Setup 6.7.4 (Windows installer builder) | the `jrsoftware/issrc` GitHub release `is-6_7_4` | `scripts/install/windows/app/build.ps1` |

## Software the customer downloads

| Software | Source | Used in |
|---|---|---|
| SAP MaxDB Community Edition (branch `feature/maxdb-kubernetes` only) | `https://developers.sap.com/trials-downloads.html` | `db-platform/maxdb/image/build.sh` |

## Helm charts and Kubernetes manifests

| Component | Source | Used in |
|---|---|---|
| Percona Monitoring and Management (PMM) chart | `https://percona.github.io/percona-helm-charts` | `observability/pmm/deploy/kubernetes/deploy_pmm.sh` |
| Percona Server for MongoDB operator chart | `https://percona.github.io/percona-helm-charts/` | `db-platform/mongodb/deploy/kubernetes/deploy_operator.sh` |
| Percona XtraDB Cluster operator v1.20.0 (CRDs and RBAC) | `https://raw.githubusercontent.com/percona/percona-xtradb-cluster-operator/v1.20.0/deploy/` (`crd.yaml`, `rbac.yaml`) | `db-platform/mysql/deploy/kubernetes/upgrade_operator_1_20.sh` |
| CloudNativePG Barman Cloud plugin chart | `https://cloudnative-pg.github.io/charts` | `db-platform/postgres/deploy/kubernetes/deploy_barman_cloud_plugin.sh` |
| cert-manager chart (needed by the plugin) | `https://charts.jetstack.io` | `db-platform/postgres/deploy/kubernetes/deploy_barman_cloud_plugin.sh` |
| New Relic Helm charts | `https://helm-charts.newrelic.com` | `observability/newrelic/deploy/kubernetes/deploy.sh` |
| AWS EBS CSI driver chart (EKS storage) | `https://kubernetes-sigs.github.io/aws-ebs-csi-driver` | `platform/cloud/kubernetes/storage/bootstrap/deploy_ebs_csi.sh` |
| Kubernetes metrics server | the `kubernetes-sigs/metrics-server` GitHub release `components.yaml` | `platform/cloud/kubernetes/addons/bootstrap/deploy_metrics_server.sh` |
| Calico v3.28.0 network manifest | the `projectcalico/calico` v3.28.0 `manifests/calico.yaml` on raw.githubusercontent.com | `platform/cloud/kubernetes/bootstrap/scripts/bootstrap_cluster.sh` |

## Monitoring and logging services

| Service | Address | Used for |
|---|---|---|
| New Relic one (US) and EU regions | `https://one.newrelic.com`, `https://one.eu.newrelic.com` | The console link shown for the account region (`ui/backend/routes/connectioninfo_credentials.go`) |
| New Relic NerdGraph API | `https://api.newrelic.com/graphql` (EU: `https://api.eu.newrelic.com/graphql`) | Installing dashboards (`observability/newrelic/dashboards/install_dashboards.sh`) |
| New Relic log API | `https://log-api.newrelic.com/log/v1` (EU: `https://log-api.eu.newrelic.com/log/v1`) | Licence and log checks (`observability/newrelic/lib/licence.sh`) |
| Splunk general terms | `https://www.splunk.com/en_us/legal/splunk-general-terms.html` | Terms shown before the Splunk licence is accepted (`platform/lib/splunk_terms.sh`) |

## Cloud status and capacity pages

Destroy and capacity scripts point to the provider's own status pages when a cloud call keeps failing:

| Cloud | Page | Used in |
|---|---|---|
| AWS | `https://health.aws.amazon.com` | `platform/cloud/aws/eks/bootstrap/destroy_eks.sh` |
| Azure | `https://azure.status.microsoft` | `platform/cloud/azure/aks/destroy/destroy_aks.sh` |
| Google Cloud | `https://status.cloud.google.com` | `platform/cloud/gcp/gke/destroy/destroy_gke.sh` |
| AWS Service Quotas console, EC2 vCPU quota L-1216C47A (Service Quotas page in the AWS console) | the AWS console (`console.aws.amazon.com`) | `platform/lib/cloud_capacity_check.sh` |

## Official documentation used by LEARN and the docs

The LEARN curriculum cites these official pages. Ask AI may also search the allowed documentation sites listed below.

| Topic | Documentation |
|---|---|
| PMM | `https://docs.percona.com/percona-monitoring-and-management/` (FAQ: `.../faq.html`; connect a PostgreSQL database: `.../3/install-pmm/install-pmm-client/connect-database/postgresql.html`; `pmm-admin add`: `.../3/use/commands/pmm-admin/add.html`; query analytics metrics: `.../3/use/qan/QAN-stored-metrics.html`) |
| PostgreSQL | `https://www.postgresql.org/docs/current/` (SSL and client options: `libpq-ssl.html`, `ssl-tcp.html`, `auth-pg-hba-conf.html`) |
| MySQL 8.4 | `https://dev.mysql.com/doc/refman/8.4/en/` (encrypted connections: `encrypted-connections.html`, `using-encrypted-connections.html`) |
| MongoDB | `https://www.mongodb.com/docs/manual/` |
| New Relic glossary | `https://docs.newrelic.com/docs/new-relic-solutions/get-started/glossary/` |
| Splunk Enterprise | `https://help.splunk.com/en/splunk-enterprise` |
| Prometheus | `https://prometheus.io/docs/` |
| Kubernetes | `https://kubernetes.io/docs/home/` |
| Helm | `https://helm.sh/docs/helm/helm/` |
| Terraform | `https://developer.hashicorp.com/terraform/docs` |
| Docker (background only; RunShore on Linux uses containerd) | `https://docs.docker.com/get-started` |
| AWS | `https://aws.amazon.com/documentation/` |
| Azure | `https://learn.microsoft.com/en-us/azure` |
| Google Cloud | `https://docs.cloud.google.com/docs` |
| Go | `https://go.dev/doc/` |
| React | `https://react.dev/learn` |
| JavaScript language specification | `https://tc39.es/ecma262/` |
| Python | `https://docs.python.org/3/` |
| GitHub SSH and authentication | pages under `https://docs.github.com/en/authentication/` (about SSH, generating and adding a key, testing the connection, SSH key fingerprints) and `https://docs.github.com/en/github-cli/github-cli/authenticating-with-github-cli`; see `PRE_REQUISITES.md` |

Operating-system references used by the lessons in `learning/curriculum/operating-systems/`:

- **macOS:** Terminal guide at `https://support.apple.com/guide/terminal/welcome/mac`, `https://support.apple.com/en-us/102360`, the launchd job documentation at developer.apple.com, Homebrew (`https://docs.brew.sh/Installation`, `https://docs.brew.sh/Manpage`), iTerm2 (`https://iterm2.com/documentation`).
- **Linux:** file system hierarchy (`https://refspecs.linuxfoundation.org/fhs`), systemd (`systemctl`, `journalctl` on freedesktop.org), `apt` (manpages.debian.org), `dnf` (dnf.readthedocs.io), and man pages at man7.org for `chmod`, `kill`, `ps`, `ip`, `ss`, `crontab` and signals.
- **Bash and zsh:** the GNU Bash manual (conditional expressions, parameter expansion, startup files, builtins, the `set` builtin), the GNU coreutils and sed manuals, the FreeBSD `sed` manual, and the zsh documentation at zsh.sourceforge.io.

## Sources Ask AI may search on the web

When web search is switched on, Ask AI searches only an allowed list of sites, and it can open only addresses already in the conversation: Percona, PostgreSQL, CloudNativePG, MongoDB, MySQL, Galera, Kubernetes, Helm, Artifact Hub, Docker, HashiCorp and Terraform, AWS, Azure and Google Cloud documentation, New Relic, Splunk, Grafana, Prometheus, OpenTelemetry, Go, React, Vite, Node.js, npm, Python, GNU, Ubuntu, GitHub, endoflife.date, the NVD vulnerability database, Wikipedia, and the documentation sites used by LEARN. The list can be replaced with the `AI_WEB_DOMAINS` setting. The code is `ui/backend/ai/websearch.go`.

## How to use this page

- A failed install or deploy step names a script. Find that script above to see which vendor address it reads from, then check that the address is reachable from the host (a proxy or an allowlist often blocks it).
- When an operator or chart behaves differently from the docs, check the version the script pins before reading current documentation.
- Treat vendor pages as the authority for vendor behaviour. This repository's own pages describe how RunShore uses a tool, not how the tool works.
