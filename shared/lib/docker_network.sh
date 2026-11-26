#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_NETWORK=assessment-net

ensure_assessment_network() {

    if docker network inspect "${ASSESSMENT_NETWORK}" >/dev/null 2>&1
    then
        return 0
    fi

    docker network create "${ASSESSMENT_NETWORK}" >/dev/null

}

validate_assessment_network() {

    docker network inspect "${ASSESSMENT_NETWORK}" >/dev/null 2>&1

}

destroy_assessment_network() {

    docker network rm "${ASSESSMENT_NETWORK}" >/dev/null 2>&1 || true

}
