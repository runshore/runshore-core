#!/usr/bin/env bash

set -euo pipefail

kubectl delete cluster \
platform-postgres-restore \
-n postgres
