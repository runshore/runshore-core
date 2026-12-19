#!/usr/bin/env bash

set -Eeuo pipefail

PREFIX="${1:-database-assessment-platform}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Plain text when not on a terminal (UI Activity log).
if [[ ! -t 1 ]]; then RED=''; GREEN=''; YELLOW=''; BLUE=''; NC=''; fi

FOUND=0

section() {
    echo
    echo "===================================================================="
    echo "$1"
    echo "===================================================================="
}

found() {
    FOUND=1
}

echo
echo "AZURE CLEANLINESS REPORT"
echo "Prefix : ${PREFIX}"
echo

az account show >/dev/null

##############################################################################
section "AKS CLUSTERS"

clusters=$(az aks list \
    --query "[?contains(name,'${PREFIX}')].name" \
    --output tsv)

if [[ -z "${clusters}" ]]; then
    echo -e "${GREEN}OK${NC} No AKS clusters"
else
    found
    for c in $clusters
    do
        echo -e "${RED}FOUND${NC} Cluster: $c"
        az aks show \
            --name "$c" \
            --resource-group "$(az aks list --query "[?name=='${c}'].resourceGroup" --output tsv)" \
            --query "{ProvisioningState:provisioningState,KubernetesVersion:kubernetesVersion,Fqdn:fqdn}" \
            --output table
    done
fi

##############################################################################
# AKS creates its own auto-managed node resource group (MC_<rg>_<cluster>_<region>)
# separate from the resource group you actually created -- confirmed real
# during Azure's own successful deploy this session ("VM scale set:
# aks-system-26958856-vmss" lived here, not in the user-facing resource
# group). Easy to miss/orphan since it's never the one you explicitly named.
section "RESOURCE GROUPS (including AKS auto-managed node resource groups)"

groups=$(az group list \
    --query "[?contains(name,'${PREFIX}') || starts_with(name,'MC_')].name" \
    --output tsv)

if [[ -z "${groups}" ]]; then
    echo -e "${GREEN}OK${NC} No resource groups"
else
    found
    echo "$groups"
fi

##############################################################################
section "VM SCALE SETS"

vmss=$(az vmss list \
    --query "[?contains(name,'${PREFIX}') || contains(name,'aks-')].[name,resourceGroup]" \
    --output tsv)

if [[ -z "${vmss}" ]]; then
    echo -e "${GREEN}OK${NC} No VM scale sets"
else
    found
    echo "$vmss"
fi

##############################################################################
section "VIRTUAL NETWORKS"

vnets=$(az network vnet list \
    --query "[?contains(name,'${PREFIX}')].name" \
    --output tsv)

if [[ -z "${vnets}" ]]; then
    echo -e "${GREEN}OK${NC} No virtual networks"
else
    found
    echo "$vnets"
fi

##############################################################################
section "NETWORK SECURITY GROUPS"

nsgs=$(az network nsg list \
    --query "[?contains(name,'${PREFIX}') || contains(name,'aks-')].name" \
    --output tsv)

if [[ -z "${nsgs}" ]]; then
    echo -e "${GREEN}OK${NC} No network security groups"
else
    found
    echo "$nsgs"
fi

##############################################################################
section "NETWORK INTERFACES"

nics=$(az network nic list \
    --query "[?contains(name,'${PREFIX}') || contains(name,'aks-')].[name,provisioningState]" \
    --output tsv)

if [[ -z "${nics}" ]]; then
    echo -e "${GREEN}OK${NC} No network interfaces"
else
    found
    echo "$nics"
fi

##############################################################################
section "LOAD BALANCERS"

lbs=$(az network lb list \
    --query "[?contains(name,'${PREFIX}') || contains(name,'kubernetes') || starts_with(resourceGroup,'MC_')].name" \
    --output tsv)

if [[ -z "${lbs}" ]]; then
    echo -e "${GREEN}OK${NC} No load balancers"
else
    found
    echo "$lbs"
fi

##############################################################################
section "PUBLIC IPS"

pips=$(az network public-ip list \
    --query "[?contains(name,'${PREFIX}') || contains(name,'kubernetes') || starts_with(resourceGroup,'MC_')].[name,ipAddress]" \
    --output tsv)

if [[ -z "${pips}" ]]; then
    echo -e "${GREEN}OK${NC} No public IPs"
else
    found
    echo "$pips"
fi

##############################################################################
section "MANAGED DISKS"

# az disk list requires --resource-group explicitly in this CLI version
# (confirmed live: subscription-wide listing failed with
# "the following arguments are required: --resource-group/-g"). Loops
# over the resource groups already found above instead of assuming
# subscription-wide listing works.
disks=""
for rg in ${groups}
do
    rg_disks=$(az disk list \
        --resource-group "${rg}" \
        --query "[].[name,diskState]" \
        --output tsv 2>/dev/null || true)
    if [[ -n "${rg_disks}" ]]; then
        disks="${disks}${rg_disks}
"
    fi
done

if [[ -z "${disks}" ]]; then
    echo -e "${GREEN}OK${NC} No managed disks"
else
    found
    echo "$disks"
fi

##############################################################################
section "MANAGED IDENTITIES"

# Same class of gotcha as MANAGED DISKS above -- fixed proactively
# rather than waiting to hit the identical error, since az identity
# list commonly has the same --resource-group requirement.
identities=""
for rg in ${groups}
do
    rg_identities=$(az identity list \
        --resource-group "${rg}" \
        --query "[].name" \
        --output tsv 2>/dev/null || true)
    if [[ -n "${rg_identities}" ]]; then
        identities="${identities}${rg_identities}
"
    fi
done

if [[ -z "${identities}" ]]; then
    echo -e "${GREEN}OK${NC} No managed identities"
else
    found
    echo "$identities"
fi

##############################################################################
# 2026-10-08: anything else in the subscription, WHATEVER its name. The
# sections above only match platform names, so e.g. the dbplat-demo-rg demo
# host stayed invisible while billing. Azure's own free groups, a Terraform
# state group and keep=true items are ignored (see destroy/azure_exempt.sh).
section "ANY OTHER RESOURCES IN THE SUBSCRIPTION (any name)"
_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
_exempt="__none__"
if [[ -f "${_root}/platform/cloud/azure/destroy/azure_exempt.sh" ]]; then
    # shellcheck disable=SC1091
    source "${_root}/platform/cloud/azure/destroy/azure_exempt.sh"
    _exempt="$(azure_exempt_groups "${_root}" | sed '/^$/d' | paste -sd'|' - || true)"
fi
if ! _all="$(az resource list --query "[?tags.keep!='true'].[resourceGroup,type,name]" -o tsv 2>/dev/null)"; then
    echo -e "${RED}ERROR${NC} could not list subscription resources -- cannot prove it is clean"
    found
    _others=""
else
    _others="$(printf '%s\n' "${_all}" | awk -F'\t' -v ex="^(${_exempt:-__none__})$" 'NF && tolower($1) !~ tolower(ex)' || true)"
fi
if [[ -z "${_others}" ]]; then
    echo -e "${GREEN}OK${NC} Nothing else in the subscription"
elif [[ -n "${_all:-}" ]]; then
    found
    echo -e "${RED}FOUND${NC} (resource group, type, name):"
    echo "${_others}" | head -40
fi

##############################################################################
section "TERRAFORM STATE (informational)"
_tf_state="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/cloud/azure/aks/terraform/live/dev/terraform.tfstate"
_sj="$(mktemp)"; bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_platform_access.sh" azure --state-json > "${_sj}" 2>/dev/null || true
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

##############################################################################
section "SUMMARY"

if [[ $FOUND -eq 0 ]]; then
    echo
    echo -e "${GREEN}✔ AZURE ENVIRONMENT IS CLEAN${NC}"
    exit 0
else
    echo
    echo -e "${RED}✘ AZURE RESOURCES STILL EXIST${NC}"
    exit 1
fi
