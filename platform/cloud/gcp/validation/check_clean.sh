#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# GCP ENVIRONMENT CLEANLINESS AUDIT
#
# Purpose:
#   Determine whether GCP runtime / cost-bearing infrastructure created by
#   the platform remains after destruction.
#
# Design:
#   COST-BEARING RESOURCES
#     These determine the final cleanliness status:
#       - GKE clusters
#       - Compute Engine instances
#       - VPC networks
#       - Subnets
#       - Firewall rules
#       - Forwarding rules
#       - Persistent disks
#       - Static IP addresses
#
#   IAM RESOURCES
#     Reported separately for visibility.
#     Service accounts do NOT cause the cost-bearing environment to be
#     reported dirty because service accounts themselves are not runtime
#     infrastructure.
#
# Exit codes:
#   0 = No cost-bearing/runtime resources found
#   1 = Cost-bearing/runtime resources remain
#   2 = Audit could not be completed
###############################################################################

PREFIX="${1:-database-assessment-platform}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Plain text when not on a terminal (UI Activity log).
if [[ ! -t 1 ]]; then RED=''; GREEN=''; YELLOW=''; BLUE=''; NC=''; fi

FOUND_COST_RESOURCES=0
AUDIT_ERRORS=0

###############################################################################
# Helpers
###############################################################################

section() {
    echo
    echo "===================================================================="
    echo "$1"
    echo "===================================================================="
}

cost_found() {
    FOUND_COST_RESOURCES=1
}

audit_error() {
    AUDIT_ERRORS=1
}

require_command() {
    local command_name="$1"

    if ! command -v "${command_name}" >/dev/null 2>&1
    then
        echo -e "${RED}[ERROR]${NC} Required command not found: ${command_name}"
        exit 2
    fi
}

###############################################################################
# Preconditions
###############################################################################

require_command gcloud

if ! gcloud config get-value project >/dev/null 2>&1
then
    echo -e "${RED}[ERROR]${NC} Unable to determine active GCP project."
    exit 2
fi

PROJECT_ID="$(gcloud config get-value project 2>/dev/null)"

if [[ -z "${PROJECT_ID}" || "${PROJECT_ID}" == "(unset)" ]]
then
    echo -e "${RED}[ERROR]${NC} No active GCP project configured."
    exit 2
fi

###############################################################################
# Header
###############################################################################

echo
echo "GCP CLEANLINESS REPORT"
echo "Prefix : ${PREFIX}"
echo "Project: ${PROJECT_ID}"
echo

###############################################################################
section "GKE CLUSTERS"
###############################################################################

clusters="$(
    gcloud container clusters list \
        --filter="name~${PREFIX}" \
        --format="value(name,location)" \
        2>/dev/null
)" || {
    echo -e "${RED}[ERROR]${NC} Unable to query GKE clusters."
    audit_error
    clusters=""
}

if [[ -z "${clusters}" ]]
then
    echo -e "${GREEN}OK${NC} No GKE clusters"
else
    cost_found

    while IFS=$'\t' read -r cluster location
    do
        [[ -z "${cluster}" ]] && continue

        echo -e "${RED}FOUND${NC} Cluster: ${cluster} (${location})"

        if [[ "${location}" == *-* ]]
        then
            gcloud container clusters describe "${cluster}" \
                --region "${location}" \
                --format="table(status,currentMasterVersion,endpoint)" \
                2>/dev/null || true
        else
            gcloud container clusters describe "${cluster}" \
                --zone "${location}" \
                --format="table(status,currentMasterVersion,endpoint)" \
                2>/dev/null || true
        fi
    done <<< "${clusters}"
fi

###############################################################################
section "COMPUTE INSTANCES"
###############################################################################

instances="$(
    gcloud compute instances list \
        --filter="name~${PREFIX} OR name~gke-" \
        --format="value(name,zone,status)" \
        2>/dev/null
)" || {
    echo -e "${RED}[ERROR]${NC} Unable to query compute instances."
    audit_error
    instances=""
}

if [[ -z "${instances}" ]]
then
    echo -e "${GREEN}OK${NC} No compute instances"
else
    cost_found
    echo -e "${RED}FOUND${NC} Compute instances:"
    echo "${instances}"
fi

###############################################################################
section "VPC NETWORKS"
###############################################################################

networks="$(
    gcloud compute networks list \
        --filter="name~${PREFIX}" \
        --format="value(name)" \
        2>/dev/null
)" || {
    echo -e "${RED}[ERROR]${NC} Unable to query VPC networks."
    audit_error
    networks=""
}

if [[ -z "${networks}" ]]
then
    echo -e "${GREEN}OK${NC} No VPC networks"
else
    cost_found
    echo -e "${RED}FOUND${NC} VPC networks:"
    echo "${networks}"
fi

###############################################################################
section "SUBNETS"
###############################################################################

subnets="$(
    gcloud compute networks subnets list \
        --filter="name~${PREFIX}" \
        --format="value(name,region)" \
        2>/dev/null
)" || {
    echo -e "${RED}[ERROR]${NC} Unable to query subnets."
    audit_error
    subnets=""
}

if [[ -z "${subnets}" ]]
then
    echo -e "${GREEN}OK${NC} No subnets"
else
    cost_found
    echo -e "${RED}FOUND${NC} Subnets:"
    echo "${subnets}"
fi

###############################################################################
section "FIREWALL RULES"
###############################################################################

firewalls="$(
    gcloud compute firewall-rules list \
        --filter="name~${PREFIX} OR name~gke-" \
        --format="value(name)" \
        2>/dev/null
)" || {
    echo -e "${RED}[ERROR]${NC} Unable to query firewall rules."
    audit_error
    firewalls=""
}

if [[ -z "${firewalls}" ]]
then
    echo -e "${GREEN}OK${NC} No firewall rules"
else
    cost_found
    echo -e "${RED}FOUND${NC} Firewall rules:"
    echo "${firewalls}"
fi

###############################################################################
section "FORWARDING RULES (LOAD BALANCERS)"
###############################################################################

fwd_rules="$(
    gcloud compute forwarding-rules list \
        --filter="name~${PREFIX} OR name~gke- OR description~kubernetes" \
        --format="value(name,region)" \
        2>/dev/null
)" || {
    echo -e "${RED}[ERROR]${NC} Unable to query forwarding rules."
    audit_error
    fwd_rules=""
}

if [[ -z "${fwd_rules}" ]]
then
    echo -e "${GREEN}OK${NC} No forwarding rules"
else
    cost_found
    echo -e "${RED}FOUND${NC} Forwarding rules:"
    echo "${fwd_rules}"
fi

###############################################################################
section "PERSISTENT DISKS"
###############################################################################

disks="$(
    gcloud compute disks list \
        --filter="name~${PREFIX} OR name~gke- OR name~pvc- OR -users:*" \
        --format="value(name,zone,status)" \
        2>/dev/null
)" || {
    echo -e "${RED}[ERROR]${NC} Unable to query persistent disks."
    audit_error
    disks=""
}

if [[ -z "${disks}" ]]
then
    echo -e "${GREEN}OK${NC} No persistent disks"
else
    cost_found
    echo -e "${RED}FOUND${NC} Persistent disks:"
    echo "${disks}"
fi

###############################################################################
section "STATIC IP ADDRESSES"
###############################################################################

addresses="$(
    gcloud compute addresses list \
        --filter="name~${PREFIX} OR name~gke-" \
        --format="value(name,region,address)" \
        2>/dev/null
)" || {
    echo -e "${RED}[ERROR]${NC} Unable to query static IP addresses."
    audit_error
    addresses=""
}

if [[ -z "${addresses}" ]]
then
    echo -e "${GREEN}OK${NC} No static IP addresses"
else
    cost_found
    echo -e "${RED}FOUND${NC} Static IP addresses:"
    echo "${addresses}"
fi

###############################################################################
section "IAM SERVICE ACCOUNTS"
###############################################################################

service_accounts="$(
    gcloud iam service-accounts list \
        --filter="email~${PREFIX} OR displayName~${PREFIX}" \
        --format="value(email)" \
        2>/dev/null
)" || {
    echo -e "${RED}[ERROR]${NC} Unable to query service accounts."
    audit_error
    service_accounts=""
}

if [[ -z "${service_accounts}" ]]
then
    echo -e "${GREEN}OK${NC} No platform service accounts"
else
    echo -e "${YELLOW}INFO${NC} Platform service accounts remain:"
    echo "${service_accounts}"
    echo
    echo -e "${BLUE}NOTE${NC} Service accounts are IAM resources and are not treated"
    echo "      as cost-bearing runtime infrastructure."
fi

##############################################################################
section "TERRAFORM STATE (informational)"
_tf_state="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/cloud/gcp/gke/terraform/live/dev/terraform.tfstate"
_sj="$(mktemp)"; bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_platform_access.sh" gcp --state-json > "${_sj}" 2>/dev/null || true
[[ -s "${_sj}" ]] && _tf_state="${_sj}"   # the cloud state when Terraform uses it
if [[ -s "${_tf_state}" ]]; then
    _tf_res="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("\n".join(r["type"]+"."+r["name"] for r in d.get("resources",[]) if r.get("mode")=="managed"))' "${_tf_state}" 2>/dev/null)"
    if [[ -n "${_tf_res}" ]]; then
        echo "STATE still lists:"; echo "${_tf_res}"
        echo "(if the sections above are clean, the state is just stale and costs nothing)"
    else
        echo "OK Terraform state empty"
    fi
else
    echo "OK no Terraform state file"
fi

###############################################################################
section "SUMMARY"
###############################################################################

if [[ "${AUDIT_ERRORS}" -ne 0 ]]
then
    echo
    echo -e "${RED}✘ GCP CLEANLINESS AUDIT INCOMPLETE${NC}"
    echo
    echo "One or more GCP resource queries failed."
    echo "The environment cannot be declared clean."
    exit 2
fi

if [[ "${FOUND_COST_RESOURCES}" -eq 0 ]]
then
    echo
    echo -e "${GREEN}✔ GCP COST-BEARING ENVIRONMENT IS CLEAN${NC}"
    echo
    echo "No GKE, compute, networking, disk, load-balancer,"
    echo "or static-IP resources matching the platform were found."

    if [[ -n "${service_accounts}" ]]
    then
        echo
        echo -e "${YELLOW}INFO${NC} IAM service accounts remain by design."
    fi

    exit 0
fi

echo
echo -e "${RED}✘ GCP COST-BEARING RESOURCES STILL EXIST${NC}"
echo
echo "Review the resources reported above."
exit 1
