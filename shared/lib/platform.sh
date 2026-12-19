#!/usr/bin/env bash

validate_aws() {

    command -v aws >/dev/null 2>&1 || {
        echo "[WARN] AWS CLI not installed"
        return 1
    }

    aws sts get-caller-identity >/dev/null 2>&1 || {
        echo "[WARN] AWS credentials unavailable"
        return 1
    }

    echo "[OK] AWS available"

    return 0
}

validate_kubernetes() {

    command -v kubectl >/dev/null 2>&1 || {
        echo "[WARN] kubectl not installed"
        return 1
    }

    kubectl version \
        --request-timeout=5s \
        >/dev/null 2>&1 || {
        echo "[WARN] Kubernetes unavailable"
        return 1
    }

    echo "[OK] Kubernetes available"

    return 0
}

validate_terraform() {

    command -v terraform >/dev/null 2>&1 || {
        echo "[WARN] terraform not installed"
        return 1
    }

    echo "[OK] terraform available"

    return 0
}

validate_helm() {

    command -v helm >/dev/null 2>&1 || {
        echo "[WARN] helm not installed"
        return 1
    }

    echo "[OK] helm available"

    return 0
}

discover_running_ec2() {

    aws ec2 describe-instances \
        --filters Name=instance-state-name,Values=running \
        --query 'Reservations[*].Instances[*].[InstanceId,PrivateIpAddress,Tags[?Key==`Name`].Value|[0]]' \
        --output table
}

log_group_exists() {

    aws logs describe-log-groups \
        --region "${AWS_REGION}" \
        --log-group-name-prefix "${CLOUDWATCH_LOG_GROUP}" \
        --query "length(logGroups[?logGroupName=='${CLOUDWATCH_LOG_GROUP}'])" \
        --output text | grep -q '^1$'
}

ensure_log_group() {

    if log_group_exists
    then
        echo "[OK] CloudWatch Log Group exists"
    else
        echo "[INFO] Creating CloudWatch Log Group"

        aws logs create-log-group \
            --region "${AWS_REGION}" \
            --log-group-name "${CLOUDWATCH_LOG_GROUP}"

        echo "[OK] CloudWatch Log Group created"
    fi
}

ensure_log_retention() {

    aws logs put-retention-policy \
        --region "${AWS_REGION}" \
        --log-group-name "${CLOUDWATCH_LOG_GROUP}" \
        --retention-in-days 30

    echo "[OK] Log retention configured"
}

remove_log_group() {

    if log_group_exists
    then
        echo "[INFO] Deleting CloudWatch Log Group"

        aws logs delete-log-group \
            --region "${AWS_REGION}" \
            --log-group-name "${CLOUDWATCH_LOG_GROUP}"

        echo "[OK] CloudWatch Log Group deleted"
    else
        echo "[OK] CloudWatch Log Group already absent"
    fi
}

setup_logging() {

    LOG_DIR="$1"
    LOG_FILE="$2"

    mkdir -p "${LOG_DIR}"

    exec > >(tee -a "${LOG_DIR}/${LOG_FILE}") 2>&1

    echo "[DEBUG] tee enabled"
}
