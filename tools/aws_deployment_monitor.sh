#!/usr/bin/env bash

set -Eeuo pipefail

CLUSTER="${1:?cluster name required}"
REGION="${AWS_REGION:-eu-west-2}"

START=$(date +%s)

line() {
    printf '%*s\n' 80 '' | tr ' ' '='
}

elapsed() {
    local NOW
    NOW=$(date +%s)
    printf "%02d:%02d:%02d" \
        $(((NOW-START)/3600)) \
        $((((NOW-START)%3600)/60)) \
        $(((NOW-START)%60))
}

while true
do
    clear

    line
    echo "AWS DEPLOYMENT MONITOR"
    line
    echo
    echo "Time      : $(date)"
    echo "Elapsed   : $(elapsed)"
    echo "Region    : ${REGION}"
    echo "Cluster   : ${CLUSTER}"
    echo

    STATUS=$(aws eks describe-cluster \
        --region "${REGION}" \
        --name "${CLUSTER}" \
        --query 'cluster.status' \
        --output text 2>/dev/null || true)

    VERSION=$(aws eks describe-cluster \
        --region "${REGION}" \
        --name "${CLUSTER}" \
        --query 'cluster.version' \
        --output text 2>/dev/null || true)

    ENDPOINT=$(aws eks describe-cluster \
        --region "${REGION}" \
        --name "${CLUSTER}" \
        --query 'cluster.endpoint' \
        --output text 2>/dev/null || true)

    echo "Cluster Status : ${STATUS:-NOT CREATED}"
    echo "Version        : ${VERSION:-N/A}"
    echo
    echo "Endpoint"
    echo "${ENDPOINT:-Unavailable}"
    echo

    line
    echo "NODEGROUPS"
    line

    aws eks list-nodegroups \
        --cluster-name "${CLUSTER}" \
        --region "${REGION}" \
        --output table 2>/dev/null || true

    echo
    line
    echo "EC2 INSTANCES"
    line

    aws ec2 describe-instances \
        --region "${REGION}" \
        --filters Name=instance-state-name,Values=pending,running \
        --query \
'Reservations[].Instances[].[
InstanceId,
State.Name,
PrivateIpAddress,
InstanceType]' \
        --output table || true

    echo
    line
    echo "NETWORK INTERFACES"
    line

    aws ec2 describe-network-interfaces \
        --region "${REGION}" \
        --query \
'NetworkInterfaces[?contains(Description,`Amazon EKS`) == `true`].[NetworkInterfaceId,Status,Description]' \
        --output table || true

    echo
    sleep 15
done
