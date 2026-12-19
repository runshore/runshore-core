#!/usr/bin/env bash
# PMM VALIDATE (Kubernetes): is mongodb in PMM's inventory -- the same
# check as the app's Registration status.  (dbplat-pmm-inventory)
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/inventory.sh" check mongodb
