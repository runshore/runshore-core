#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd
)"

observability_exists() {

    local OBSERVABILITY="${1:?observability required}"

    case "${OBSERVABILITY}" in

        newrelic)

            docker ps \
            --filter name=newrelic-assessment \
            --filter status=running \
            --format '{{.Names}}' \
            | grep -q '^newrelic-assessment$'
            ;;

        splunk)

            docker ps \
            --filter name=splunk-assessment \
            --filter status=running \
            --format '{{.Names}}' \
            | grep -q '^splunk-assessment$'
            ;;

        pmm)

            docker ps \
            --filter name=pmm-server \
            --filter status=running \
            --format '{{.Names}}' \
            | grep -q '^pmm-server$'
            ;;

        *)

            echo "Unsupported observability: ${OBSERVABILITY}"
            exit 1
            ;;

    esac
}

observability_deploy() {

    local OBSERVABILITY="${1:?observability required}"

    case "${OBSERVABILITY}" in

        newrelic)

            bash \
            "${ROOT_DIR}/observability/newrelic/runtime/docker/deploy.sh"
            ;;

        splunk)

            bash \
            "${ROOT_DIR}/observability/splunk/runtime/docker/deploy.sh"
            ;;

        pmm)

            bash \
            "${ROOT_DIR}/observability/pmm/runtime/docker/deploy.sh"
            ;;

        *)

            echo "Unsupported observability: ${OBSERVABILITY}"
            exit 1
            ;;

    esac
}

observability_wait() {

    local OBSERVABILITY="${1:?observability required}"

    case "${OBSERVABILITY}" in

        newrelic)

            until docker ps \
            --filter name=newrelic-assessment \
            --filter status=running \
            --format '{{.Names}}' \
            | grep -q '^newrelic-assessment$'
            do
                sleep 2
            done
            ;;

        splunk)

            bash \
            "${ROOT_DIR}/observability/splunk/runtime/docker/validate.sh"
            ;;

        pmm)

            bash \
            "${ROOT_DIR}/observability/pmm/runtime/docker/validate.sh"
            ;;

        *)

            echo "Unsupported observability: ${OBSERVABILITY}"
            exit 1
            ;;

    esac
}

ensure_observability_running() {

    local OBSERVABILITY="${1:?observability required}"

    echo
    echo "=================================================="
    echo " OBSERVABILITY CONVERGENCE"
    echo "=================================================="
    echo
    echo "Observability : ${OBSERVABILITY}"
    echo

    if ! observability_exists "${OBSERVABILITY}"
    then

        echo "Status   : NOT RUNNING"
        echo "Action   : DEPLOY"
        echo

        observability_deploy "${OBSERVABILITY}"

    else

        echo "Status   : RUNNING"

    fi

    echo
    echo "Action   : WAIT"
    echo

    observability_wait "${OBSERVABILITY}"

    echo "Status   : READY"
    echo
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then

    echo
    echo "=================================================="
    echo " OBSERVABILITY RUNTIME LIBRARY"
    echo "=================================================="
    echo
    echo "Usage:"
    echo
    echo "source platform/lib/observability_runtime.sh"
    echo
    echo "ensure_observability_running newrelic"
    echo "ensure_observability_running splunk"
    echo "ensure_observability_running pmm"
    echo
    exit 0

fi
