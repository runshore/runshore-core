#!/usr/bin/env bash

set -Eeuo pipefail

PROFILE="${MINIKUBE_PROFILE:-minikube}"

minikube delete --profile="$PROFILE"

echo "Minikube removed."
