#!/usr/bin/env bash

validate_ansible() {

    if ! command -v ansible-playbook >/dev/null 2>&1; then
        echo "[ERROR] ansible-playbook not found"
        exit 1
    fi

    echo "[INFO] ansible-playbook detected"
}

validate_terraform() {

    if ! command -v terraform >/dev/null 2>&1; then
        echo "[ERROR] terraform not found"
        exit 1
    fi

    echo "[INFO] terraform detected"
}

