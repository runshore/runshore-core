#!/usr/bin/env bash

# Strict mode configuration for predictable execution tracking
set -Eeuo pipefail

# SRE Slack and Microsoft Teams Webhook URLs (Supplied via environment variables)
SLACK_WEBHOOK_URL="${SLACK_WEBHOOK_URL:-}"
TEAMS_WEBHOOK_URL="${TEAMS_WEBHOOK_URL:-}"

BUILD_NUM="${1:-UNKNOWN}"
TARGET="${2:-UNKNOWN}"
ACTION="${3:-UNKNOWN}"
STATUS="${4:-UNKNOWN}"

# Choose alert styling color codes based on pipeline metrics
if [ "${STATUS}" = "SUCCESS" ]; then
    COLOR_HEX="#10b981" # Matrix Green
else
    COLOR_HEX="#ef4444" # Critical Failure Red
fi

# 1. Dispatch Payload to Slack Engine Core
if [ -n "${SLACK_WEBHOOK_URL}" ]; then
    echo "[INFO] Dispatching alerting payload to Slack channels..."
    curl -s -X POST -H 'Content-type: application/json' \
    --data "{
        \"text\": \"*SRE DAP Orchestration Notice*\\n*Build*: #${BUILD_NUM}\\n*Target*: ${TARGET^^}\\n*Action*: ${ACTION^^}\\n*Status*: ${STATUS}\"
    }" "${SLACK_WEBHOOK_URL}" > /dev/null || true
fi

# 2. Dispatch Payload to Microsoft Teams Office Connector
if [ -n "${TEAMS_WEBHOOK_URL}" ]; then
    echo "[INFO] Dispatching alerting payload to Microsoft Teams channels..."
    curl -s -X POST -H 'Content-type: application/json' \
    --data "{
        \"@type\": \"MessageCard\",
        \"@context\": \"http://schema.org\",
        \"themeColor\": \"${COLOR_HEX}\",
        \"summary\": \"DAP Pipeline Notification\",
        \"sections\": [{
            \"activityTitle\": \"Database Assessment Platform Alerting Engine\",
            \"activitySubtitle\": \"Automated Pipeline Metrics Summary\",
            \"facts\": [
                {\"name\": \"Execution Build ID:\", \"value\": \"#${BUILD_NUM}\"},
                {\"name\": \"Target Platform Infrastructure:\", \"value\": \"${TARGET^^}\"},
                {\"name\": \"Dispatched Action Payload:\", \"value\": \"${ACTION^^}\"},
                {\"name\": \"Final SRE Operational Gate Status:\", \"value\": \"${STATUS}\"}
            ],
            \"markdown\": true
        }]
    }" "${TEAMS_WEBHOOK_URL}" > /dev/null || true
fi

exit 0
