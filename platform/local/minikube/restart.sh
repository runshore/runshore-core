#!/usr/bin/env bash
# Kubernetes-scope RESTART: minikube runs inside Docker Desktop, so repairing
# the Docker engine (and starting minikube again) is the same action.
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/docker/restart.sh" "$@"
