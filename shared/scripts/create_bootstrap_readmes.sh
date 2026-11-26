#!/usr/bin/env bash

set -euo pipefail

REPO_ROOT="${HOME}/platform-orchestration-next"

echo "=================================================="
echo "BOOTSTRAP README GENERATOR"
echo "=================================================="

echo
echo "[STEP 1] Validate repository"

if [[ ! -d "${REPO_ROOT}" ]]; then
  echo "[ERROR] Repository not found"
  exit 1
fi

echo "[OK] Repository located"

echo
echo "[STEP 2] Detect bootstrap directories"

BOOTSTRAP_DIRS=$(find "${REPO_ROOT}" -type d -name bootstrap | sort)

if [[ -z "${BOOTSTRAP_DIRS}" ]]; then
  echo "[ERROR] No bootstrap directories found"
  exit 1
fi

echo "[OK] Bootstrap directories detected"

echo
echo "[STEP 3] Generate README files"

generate_intro() {

  local path="$1"

  case "${path}" in

    *mysql/backup/bootstrap*)
cat <<'TEXT'
# MySQL Backup Automation

This area of the repository evolved once the Kubernetes platform became stable enough to begin testing operational database recovery workflows.

Initially backups were tested locally using Minikube, local-path storage and MinIO before eventually moving into AWS with EBS storage and S3-backed recovery workflows.

The objective here was not simply to create backups, but to understand:
- operator reconciliation
- backup orchestration
- storage behaviour
- PITR workflows
- S3 integration
- recovery validation
- restore sequencing

A large amount of troubleshooting in this section came from:
- backup CR validation failures
- PITR storage issues
- S3 region mismatches
- operator reconciliation behaviour
- failed backup lifecycle handling

This area became one of the most operationally valuable parts of the platform journey because it moved beyond deployment into recoverability engineering.
TEXT
;;
    *mysql/restore/bootstrap*)
cat <<'TEXT'
# MySQL Restore Automation

These restore workflows were developed after backup validation became stable.

The main objective was validating that backups were genuinely recoverable rather than simply assuming backup success meant operational recovery capability.

Several restore scenarios were intentionally tested repeatedly:
- cluster shutdown
- restore sequencing
- PVC lifecycle handling
- stateful workload recovery
- reconciliation behaviour during restore operations

This section reflects the transition from:
- deployment-focused learning
to:
- operational resilience validation.
TEXT
;;
    *mysql/bootstrap*)
cat <<'TEXT'
# MySQL Platform Bootstrap

This directory contains the operational bootstrap workflows for deploying Percona XtraDB Cluster into Kubernetes.

The deployment process evolved significantly over time.

Initially the environment started locally under Minikube before eventually moving into AWS with Terraform-provisioned infrastructure and EBS-backed storage.

The focus here was understanding:
- stateful Kubernetes workloads
- operator behaviour
- cluster bootstrap sequencing
- PMM integration
- storage orchestration
- readiness validation
- reconciliation troubleshooting

A major lesson during this phase was that successful deployment does not necessarily mean operational stability.

Many scripts in this section were introduced after repeated deployment failures and rebuild exercises.
TEXT
;;
    *infrastructure/bootstrap*)
cat <<'TEXT'
# AWS Infrastructure Bootstrap

This section represents the transition from local Kubernetes labs into cloud-hosted infrastructure running in AWS.

Terraform was introduced to eliminate manual infrastructure provisioning and move toward deterministic infrastructure lifecycle management.

The objective was creating:
- reproducible EC2 infrastructure
- automated Kubernetes node provisioning
- deterministic cluster rebuilds
- runtime inventory generation
- repeatable deployment workflows

Operational issues encountered during this phase included:
- kubeadm certificate mismatches
- stale kubeconfig drift
- containerd configuration issues
- Kubernetes networking problems
- worker node reconciliation timing
- DiskPressure conditions

This section reflects the beginning of Infrastructure-as-Code driven platform engineering workflows.
TEXT
;;
    *kubernetes/bootstrap*)
cat <<'TEXT'
# Kubernetes Bootstrap

This area contains the operational scripts used to bootstrap and manage the Kubernetes control plane and worker node lifecycle.

The environment evolved from local Minikube testing into a multi-node AWS Kubernetes cluster.

The focus here became:
- kubeadm orchestration
- deterministic bootstrap
- cluster convergence
- node joining automation
- readiness validation
- networking configuration
- runtime inventory management

A large amount of operational learning came from repeatedly destroying and rebuilding the cluster to validate reproducibility and recovery behaviour.
TEXT
;;
    *storage/bootstrap*)
cat <<'TEXT'
# Kubernetes Storage Bootstrap

Storage became a major operational focus once stateful workloads were introduced into the platform.

This section primarily evolved around:
- EBS CSI integration
- gp3 storage provisioning
- PVC lifecycle behaviour
- stateful recovery validation
- Kubernetes storage orchestration

Several issues encountered here included:
- pending PVCs
- storageclass inconsistencies
- volume attachment timing
- storage reconciliation behaviour

This section became critical once backups, restores and PITR workflows were introduced.
TEXT
;;
    *observability/pmm/bootstrap*)
cat <<'TEXT'
# PMM Observability Bootstrap

PMM was introduced once troubleshooting stateful database workloads became difficult without proper observability.

The focus was gaining visibility into:
- query behaviour
- MySQL internals
- InnoDB metrics
- replication state
- cluster health
- backup visibility

This section reflects the transition from:
- infrastructure deployment
to:
- operational observability engineering.

PMM became heavily integrated into the troubleshooting workflow during:
- reconciliation failures
- startup issues
- PITR validation
- backup diagnostics
- runtime troubleshooting
TEXT
;;
    *observability/newrelic/bootstrap*)
cat <<'TEXT'
# New Relic Observability Bootstrap

New Relic was introduced to provide broader platform visibility beyond database-focused telemetry.

While PMM focused heavily on MySQL internals, New Relic provided:
- Kubernetes observability
- infrastructure telemetry
- workload visibility
- cluster-wide operational awareness

This section represents the evolution toward more complete observability across the platform stack.
TEXT
;;
    *)
cat <<'TEXT'
# Platform Bootstrap Automation

This section contains operational bootstrap workflows developed during the evolution of the platform engineering repository.

The scripts in this area were generally introduced after repeated rebuild and troubleshooting exercises exposed the need for more deterministic and repeatable operational workflows.

The overall objective throughout the repository has been:
- reproducibility
- operational visibility
- deterministic automation
- recovery validation
- infrastructure consistency
TEXT
;;
  esac
}

generate_execution_section() {

  local dir="$1"

  echo
  echo "## Scripts"
  echo

  for script in "${dir}"/*.sh; do

    [[ -f "${script}" ]] || continue

    base=$(basename "${script}")

    echo "### ${base}"
    echo

    case "${base}" in

      deploy*)
        echo "Used to deploy or bootstrap part of the platform stack."
        ;;
      destroy*|teardown*)
        echo "Used to safely remove or clean down deployed resources."
        ;;
      validate*)
        echo "Used to validate operational state and deployment health."
        ;;
      create*)
        echo "Used to create supporting runtime assets or secrets."
        ;;
      enable*)
        echo "Used to enable operational platform capabilities."
        ;;
      fix*)
        echo "Introduced after troubleshooting and reconciliation failures."
        ;;
      *)
        echo "Operational support script used during platform lifecycle workflows."
        ;;
    esac

    echo
    echo '```bash'
    echo "./${base}"
    echo '```'
    echo
  done
}

generate_notes() {

cat <<'TEXT'

---

## Operational Notes

This repository intentionally evolved through repeated deployment, teardown, troubleshooting and rebuild exercises.

Many scripts in this directory were created after operational failures exposed:
- manual workflow weaknesses
- reconciliation inconsistencies
- runtime drift
- deployment sequencing issues
- observability gaps

The objective throughout the platform journey has been operational understanding rather than simple deployment success.

---

## Future Direction

The platform is continuing to evolve toward:
- Ansible-driven configuration management
- GitOps workflows using ArgoCD
- expanded observability
- centralized logging
- CI/CD integration
- multi-environment promotion workflows
- production-grade platform lifecycle management

TEXT
}

for dir in ${BOOTSTRAP_DIRS}; do

  README="${dir}/README.md"

  echo
  echo "[INFO] Processing: ${dir}"

  TMP_FILE=$(mktemp)

  generate_intro "${dir}" > "${TMP_FILE}"

  generate_execution_section "${dir}" >> "${TMP_FILE}"

  generate_notes >> "${TMP_FILE}"

  mv "${TMP_FILE}" "${README}"

  echo "[OK] README generated: ${README}"

done

echo
echo "[STEP 4] Detect suspicious repository artifacts"

find "${REPO_ROOT}" -maxdepth 1 -type f | while read -r file; do

  base=$(basename "${file}")

  case "${base}" in
    echo|EOF|Failed|Registering|aws|kubectl|pmm-agent|--query|--output|time*)
      echo "[WARN] Suspicious artifact detected: ${base}"
      ;;
  esac

done

echo
echo "=================================================="
echo "README GENERATION COMPLETE"
echo "=================================================="

