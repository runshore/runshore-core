#!/usr/bin/env bash
# =============================================================================
# runshore-demo-sybasejava-setup.sh
# RUN ON: Mac (Terminal), in any folder. Prepares DEMO's Customer Orders (Spring Boot) on this Mac
# with version 1's own scripts, unchanged.
#
# Version 1's apps/sybase-java/setup-sybase-java.sh needs the SAP jConnect driver at
#   observability/newrelic/registration/kubernetes/sybase/nri-db-build/jconn42.jar
# That file is git-ignored and is not in this repository. It ships inside SAP ASE: this script takes it
# from version 1's saved ASE image on this Mac (software/sybase/images/sybase-ase-installed.tar,
# opt/sap/jConnect-16_1/classes/jconn42.jar) -- the same driver the laptop's customer site uses.
#   1. jconn42.jar into version 1's place (skipped when it is already there)
#   2. Java (25 or later) and Maven: reported; nothing is installed without asking
#   3. version 1's setup, unchanged: bash apps/sybase-java/setup-sybase-java.sh
#      (installs jConnect into your Maven repository and builds the application)
# Then: Demo > Apps > Customer Orders > Start runs version 1's deploy.sh (relay to DEMO's ASE, login
# Secret, schema, seed data, smoke test) and starts it on http://127.0.0.1:8082/.
# Idempotent. Nothing committed. Output logged under logs/environments/ and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
IMAGE="$REPO/software/sybase/images/sybase-ase-installed.tar"
LAYER=blobs/sha256/c4629a248b63f8f7b43aeff5d7f73b75d16031e2284200991aa841b676606407
JC_IN_LAYER=opt/sap/jConnect-16_1/classes/jconn42.jar; JC_SIZE=2176718
JC_V1="$REPO/observability/newrelic/registration/kubernetes/sybase/nri-db-build/jconn42.jar"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/environments/demo-sybasejava-setup-$TS.log"; mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
step() { echo; echo "=== $* ==="; }
finish() { echo; echo "Log: ${LOG#$REPO/}"; if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi; }
trap finish EXIT
fsize() { stat -f %z "$1" 2>/dev/null || stat -c %s "$1" 2>/dev/null || echo 0; }

step "1. SAP jConnect (jconn42.jar) where version 1 expects it"
if [ -f "$JC_V1" ] && [ "$(fsize "$JC_V1")" = "$JC_SIZE" ]; then echo "  already there: ${JC_V1#$REPO/}"
else
  [ -f "$IMAGE" ] || { echo "  Version 1's ASE image is not here (${IMAGE#$REPO/}); jconn42.jar cannot be taken from it. Nothing changed."; exit 1; }
  mkdir -p "$(dirname "$JC_V1")"
  echo "+ tar -xOf ${IMAGE#$REPO/} $LAYER | tar -xO $JC_IN_LAYER > ${JC_V1#$REPO/}   (reads the 2 GB ASE layer: under a minute)"
  tar -xOf "$IMAGE" "$LAYER" | tar -xO "$JC_IN_LAYER" > "$JC_V1.tmp" || true
  if [ "$(fsize "$JC_V1.tmp")" = "$JC_SIZE" ]; then mv "$JC_V1.tmp" "$JC_V1"; echo "  [OK] ${JC_V1#$REPO/} ($JC_SIZE bytes; git-ignored, as in version 1)"
  else rm -f "$JC_V1.tmp"; echo "  [FAIL] jconn42.jar did not come out of the image intact. Nothing else changed."; exit 1; fi
fi

step "2. Java and Maven on this Mac"
echo "+ java -version"
JV="$(java -version 2>&1 | head -1 || true)"; echo "  ${JV:-java not found}"
SPEC="$(printf '%s' "$JV" | sed -nE 's/.*version "([0-9]+).*/\1/p')"
if [ -z "$SPEC" ] || [ "$SPEC" -lt 25 ]; then
  echo "  [STOP] version 1's Customer Orders needs Java 25 or later (pom.xml java.version 25)."
  echo "         Install it, for example: brew install openjdk@25   -- then run this again."
  exit 1
fi
echo "+ mvn -v"; if command -v mvn >/dev/null 2>&1; then echo "  $(mvn -v 2>/dev/null | head -1)"; else echo "  Maven not found: version 1's setup installs it (apps/sybase-java/install-maven.sh)"; fi

step "3. Version 1's setup, unchanged: apps/sybase-java/setup-sybase-java.sh"
echo "+ bash apps/sybase-java/setup-sybase-java.sh   (jConnect into ~/.m2, then the build; first time downloads Spring Boot)"
if bash "$REPO/apps/sybase-java/setup-sybase-java.sh"; then
  echo
  echo "RESULT: DEMO's Customer Orders is built (apps/sybase-java/application/target/sybase-customer-orders-1.0.0.jar)."
  echo "  Next: RunShore > Demo > Apps > Customer Orders > Start (version 1's deploy.sh: relay to DEMO's ASE,"
  echo "  login, schema, seed data, smoke test), then http://127.0.0.1:8082/ on this Mac."
else
  echo; echo "RESULT: version 1's setup stopped (above). Send me this output."; exit 1
fi
