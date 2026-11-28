#!/usr/bin/env bash

set -Eeuo pipefail

REGION="${AWS_REGION:-eu-west-2}"
PREFIX="${1:-platform}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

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
echo "AWS CLEANLINESS REPORT"
echo "Region : ${REGION}"
echo "Prefix : ${PREFIX}"
echo

aws sts get-caller-identity >/dev/null

##############################################################################
section "EKS CLUSTERS"

clusters=$(aws eks list-clusters \
    --region "$REGION" \
    --query "clusters[]" \
    --output text)

if [[ -z "${clusters}" || "${clusters}" == "None" ]]; then
    echo -e "${GREEN}OK${NC} No EKS clusters"
else
    found
    for c in $clusters
    do
        echo -e "${RED}FOUND${NC} Cluster: $c"
        aws eks describe-cluster \
            --region "$REGION" \
            --name "$c" \
            --query "cluster.{Status:status,Version:version,Endpoint:endpoint}" \
            --output table
    done
fi

##############################################################################
section "EC2 INSTANCES"

# Fixed: contains() rejects a literal null, which is what
# Tags[?Key=='Name'].Value|[0] returns for an instance with no Name tag
# at all -- confirmed live. Wrapping the tag lookup in parens applies
# the [0] index to the filtered array first, then ORs with an empty
# string so contains() always receives a string, never null.
instances=$(aws ec2 describe-instances \
    --region "$REGION" \
    --filters Name=instance-state-name,Values=pending,running,stopping,stopped \
    --query "Reservations[].Instances[?contains((Tags[?Key=='Name'].Value)[0] || \`\"\"\`, \`${PREFIX}\`)].[InstanceId,State.Name,PrivateIpAddress]" \
    --output text)

if [[ -z "$instances" ]]; then
    echo -e "${GREEN}OK${NC} No EC2 instances"
else
    found
    echo "$instances"
fi

##############################################################################
section "VPCS"

vpcs=$(aws ec2 describe-vpcs \
    --region "$REGION" \
    --filters Name=tag:Name,Values="${PREFIX}*" \
    --query "Vpcs[].VpcId" \
    --output text)

if [[ -z "$vpcs" ]]; then
    echo -e "${GREEN}OK${NC} No VPCs"
else
    found
    echo "$vpcs"
fi

##############################################################################
section "SUBNETS"

subnets=$(aws ec2 describe-subnets \
    --region "$REGION" \
    --filters Name=tag:Name,Values="${PREFIX}*" \
    --query "Subnets[].SubnetId" \
    --output text)

if [[ -z "$subnets" ]]; then
    echo -e "${GREEN}OK${NC} No subnets"
else
    found
    echo "$subnets"
fi

##############################################################################
section "SECURITY GROUPS"

sgs=$(aws ec2 describe-security-groups \
    --region "$REGION" \
    --filters Name=group-name,Values="${PREFIX}*" \
    --query "SecurityGroups[].GroupId" \
    --output text)

if [[ -z "$sgs" ]]; then
    echo -e "${GREEN}OK${NC} No security groups"
else
    found
    echo "$sgs"
fi

##############################################################################
section "NETWORK INTERFACES"

enis=$(aws ec2 describe-network-interfaces \
    --region "$REGION" \
    --query "NetworkInterfaces[?contains(Description,'Amazon EKS') || contains(Description,'platform')].[NetworkInterfaceId,Status,Description]" \
    --output text)

if [[ -z "$enis" ]]; then
    echo -e "${GREEN}OK${NC} No EKS ENIs"
else
    found
    echo "$enis"
fi

##############################################################################
section "LOAD BALANCERS"

lbs=$(aws elbv2 describe-load-balancers \
    --region "$REGION" \
    --query "LoadBalancers[?contains(LoadBalancerName,'${PREFIX}')].[LoadBalancerName,State.Code]" \
    --output text 2>/dev/null || true)

if [[ -z "$lbs" ]]; then
    echo -e "${GREEN}OK${NC} No ALBs/NLBs"
else
    found
    echo "$lbs"
fi

##############################################################################
section "TARGET GROUPS"

tgs=$(aws elbv2 describe-target-groups \
    --region "$REGION" \
    --query "TargetGroups[?contains(TargetGroupName,'${PREFIX}')].[TargetGroupName]" \
    --output text 2>/dev/null || true)

if [[ -z "$tgs" ]]; then
    echo -e "${GREEN}OK${NC} No target groups"
else
    found
    echo "$tgs"
fi

##############################################################################
section "EBS VOLUMES"

vols=$(aws ec2 describe-volumes \
    --region "$REGION" \
    --filters Name=status,Values=available,in-use \
    --query "Volumes[?contains((Tags[?Key=='Name'].Value)[0] || \`\"\"\`, \`${PREFIX}\`)].[VolumeId,State]" \
    --output text)

if [[ -z "$vols" ]]; then
    echo -e "${GREEN}OK${NC} No EBS volumes"
else
    found
    echo "$vols"
fi

##############################################################################
section "IAM ROLES"

roles=$(aws iam list-roles \
    --query "Roles[?contains(RoleName,'${PREFIX}')].RoleName" \
    --output text)

if [[ -z "${roles}" ]]; then
    echo -e "${GREEN}OK${NC} No IAM roles"
else
    found
    echo "${roles}"
fi

##############################################################################
section "SUMMARY"

if [[ $FOUND -eq 0 ]]; then
    echo
    echo -e "${GREEN}✔ AWS ENVIRONMENT IS CLEAN${NC}"
    exit 0
else
    echo
    echo -e "${RED}✘ AWS RESOURCES STILL EXIST${NC}"
    exit 1
fi
