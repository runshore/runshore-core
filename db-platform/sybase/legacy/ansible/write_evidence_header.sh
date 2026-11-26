#!/usr/bin/env bash

set -Eeuo pipefail

PHASE="${1:?phase required}"
NOTE="${2:?note required}"
FILE="${3:?file required}"

cat > "${FILE}" <<EOT
==================================================
PHASE: ${PHASE}
==================================================

${NOTE}

==================================================
OBSERVED RESULTS
==================================================

EOT

