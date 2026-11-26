#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

NAMESPACE="mysql"
BUCKET="mysql-backups"
SECRET_NAME="mysql-backup-minio-creds"
SETUP_POD="mc-bucket-setup"

# ---------------------------------------------------------------------------
# Pinned upstream source
# ---------------------------------------------------------------------------
MINIO_SOURCE_REPO="https://github.com/minio/minio.git"
MINIO_SOURCE_COMMIT="7aac2a2c5b7c882e68c1ce017d8256be2feea27f"

MC_SOURCE_REPO="https://github.com/minio/mc.git"
MC_SOURCE_COMMIT="77f82e18b5401a65958f1619df6ebb994634bd88"

# Local image tags are tied directly to the source commits.
MINIO_IMAGE="cgr.dev/chainguard/minio:latest"
MC_IMAGE="cgr.dev/chainguard/minio-client:latest-dev"

# Validated Alpine image used for the local runtime images.
ALPINE_IMAGE="alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"


source "${ROOT_DIR}/scripts/lib/minio_credentials.sh" && dbplat_minio_credentials "${ROOT_DIR}" || exit 1
MINIO_ENDPOINT="${MINIO_ENDPOINT:-http://minio:9000}"

BUILD_ROOT="${TMPDIR:-/tmp}/database-assessment-minio-build"
MINIO_SOURCE_DIR="${BUILD_ROOT}/minio-source"
MC_SOURCE_DIR="${BUILD_ROOT}/mc-source"
MINIO_IMAGE_CONTEXT="${BUILD_ROOT}/minio-image"
MC_IMAGE_CONTEXT="${BUILD_ROOT}/mc-image"

cleanup() {
    rm -rf "${BUILD_ROOT}"
}
trap cleanup EXIT

require_command() {
    command -v "$1" >/dev/null 2>&1 || {
        echo "[FAIL] Required command not found: $1"
        exit 1
    }
}

clone_exact_commit() {
    local repo="$1"
    local commit="$2"
    local destination="$3"

    rm -rf "${destination}"
    mkdir -p "${destination}"

    echo "[INFO] Fetching source:"
    echo "       ${repo}"
    echo "       commit=${commit}"

    git init -q "${destination}"
    git -C "${destination}" remote add origin "${repo}"
    git -C "${destination}" fetch --quiet --depth 1 origin "${commit}"
    git -C "${destination}" checkout --quiet --detach FETCH_HEAD

    local actual
    actual="$(git -C "${destination}" rev-parse HEAD)"

    if [[ "${actual}" != "${commit}" ]]; then
        echo "[FAIL] Source commit mismatch"
        echo "       expected=${commit}"
        echo "       actual=${actual}"
        exit 1
    fi

    echo "[OK] Source pinned to ${actual}"
}

build_minio_image() {
    if docker image inspect "${MINIO_IMAGE}" >/dev/null 2>&1; then
        echo "[OK] MinIO image already exists: ${MINIO_IMAGE}"
        return
    fi

    echo
    if docker pull -q "${MINIO_IMAGE}" >/dev/null 2>&1; then
        echo "[OK] MinIO image pulled: ${MINIO_IMAGE}"
        return
    fi

    echo "[STEP 1] Build MinIO Community image"

    clone_exact_commit \
        "${MINIO_SOURCE_REPO}" \
        "${MINIO_SOURCE_COMMIT}" \
        "${MINIO_SOURCE_DIR}"

    (
        cd "${MINIO_SOURCE_DIR}"

        echo "[INFO] Building Linux/amd64 MinIO binary"

        GOOS=linux \
        GOARCH=amd64 \
        GOTOOLCHAIN=auto \
        make build
    )

    [[ -f "${MINIO_SOURCE_DIR}/minio" ]] || {
        echo "[FAIL] MinIO binary was not produced"
        exit 1
    }

    mkdir -p "${MINIO_IMAGE_CONTEXT}"

    cp "${MINIO_SOURCE_DIR}/minio" \
       "${MINIO_IMAGE_CONTEXT}/minio"

    cp "${MINIO_SOURCE_DIR}/dockerscripts/docker-entrypoint.sh" \
       "${MINIO_IMAGE_CONTEXT}/docker-entrypoint.sh"

    chmod +x \
        "${MINIO_IMAGE_CONTEXT}/minio" \
        "${MINIO_IMAGE_CONTEXT}/docker-entrypoint.sh"

    cat > "${MINIO_IMAGE_CONTEXT}/Dockerfile" <<EOF
FROM ${ALPINE_IMAGE}

COPY minio /usr/bin/minio
COPY docker-entrypoint.sh /usr/bin/docker-entrypoint.sh

RUN chmod +x /usr/bin/minio /usr/bin/docker-entrypoint.sh

ENTRYPOINT ["/usr/bin/docker-entrypoint.sh"]

VOLUME ["/data"]

CMD ["minio"]
EOF

    docker build \
        --platform linux/amd64 \
        -t "${MINIO_IMAGE}" \
        "${MINIO_IMAGE_CONTEXT}"

    echo "[INFO] Validating MinIO image"

    docker run --rm \
        --platform linux/amd64 \
        "${MINIO_IMAGE}" \
        --version >/dev/null

    echo "[OK] MinIO image ready: ${MINIO_IMAGE}"
}

build_mc_image() {
    if docker image inspect "${MC_IMAGE}" >/dev/null 2>&1; then
        echo "[OK] MinIO Client image already exists: ${MC_IMAGE}"
        return
    fi

    echo
    if docker pull -q "${MC_IMAGE}" >/dev/null 2>&1; then
        echo "[OK] MinIO Client image pulled: ${MC_IMAGE}"
        return
    fi

    echo "[STEP 2] Build MinIO Client image"

    clone_exact_commit \
        "${MC_SOURCE_REPO}" \
        "${MC_SOURCE_COMMIT}" \
        "${MC_SOURCE_DIR}"

    (
        cd "${MC_SOURCE_DIR}"

        echo "[INFO] Building Linux/amd64 mc binary"

        TARGET_GOOS=linux \
        TARGET_GOARCH=amd64 \
        GOTOOLCHAIN=auto \
        make build
    )

    [[ -f "${MC_SOURCE_DIR}/mc" ]] || {
        echo "[FAIL] mc binary was not produced"
        exit 1
    }

    mkdir -p "${MC_IMAGE_CONTEXT}"

    cp "${MC_SOURCE_DIR}/mc" \
       "${MC_IMAGE_CONTEXT}/mc"

    cp "${MC_SOURCE_DIR}/LICENSE" \
       "${MC_IMAGE_CONTEXT}/LICENSE"

    cp "${MC_SOURCE_DIR}/CREDITS" \
       "${MC_IMAGE_CONTEXT}/CREDITS"

    chmod +x "${MC_IMAGE_CONTEXT}/mc"

    cat > "${MC_IMAGE_CONTEXT}/Dockerfile" <<EOF
FROM ${ALPINE_IMAGE}

RUN apk add --no-cache ca-certificates

COPY mc /usr/bin/mc
COPY LICENSE /licenses/LICENSE
COPY CREDITS /licenses/CREDITS

ENTRYPOINT ["mc"]
EOF

    docker build \
        --platform linux/amd64 \
        -t "${MC_IMAGE}" \
        "${MC_IMAGE_CONTEXT}"

    echo "[INFO] Validating mc image"

    docker run --rm \
        --platform linux/amd64 \
        "${MC_IMAGE}" \
        --version

    echo "[OK] MinIO Client image ready: ${MC_IMAGE}"
}

load_images_into_minikube() {
    echo
    echo "[STEP 3] Load local images into Minikube"

    minikube image load "${MINIO_IMAGE}"
    minikube image load "${MC_IMAGE}"

    echo "[OK] Images loaded into Minikube"

    minikube image ls | grep -F "${MINIO_IMAGE}" >/dev/null || {
        echo "[FAIL] MinIO image not visible inside Minikube"
        exit 1
    }

    minikube image ls | grep -F "${MC_IMAGE}" >/dev/null || {
        echo "[FAIL] mc image not visible inside Minikube"
        exit 1
    }
}

deploy_minio() {
    echo
    echo "[STEP 4] Deploy MinIO"

    kubectl create namespace "${NAMESPACE}" \
        --dry-run=client \
        -o yaml | kubectl apply -f -

    # FIX (confirmed live 2026-09-28): minio.yaml previously hard-coded its
    # own copy of the image tag, independent of MINIO_SOURCE_COMMIT above --
    # it had drifted by one character (...feaa27f vs the real ...feea27f
    # commit built and loaded above), leaving the Deployment referencing an
    # image that was never built or loaded anywhere (empty imageID on the
    # running pod). minio.yaml now holds a __MINIO_SOURCE_COMMIT__
    # placeholder instead of a real tag; it is substituted here from the
    # same MINIO_SOURCE_COMMIT used above, so there is exactly one place
    # this value is ever typed by hand.
    sed -e "s|__MINIO_SOURCE_COMMIT__|${MINIO_SOURCE_COMMIT}|g" -e "s|__MINIO_ROOT_PASSWORD__|${MINIO_ROOT_PASSWORD}|g" "${SCRIPT_DIR}/minio.yaml" | \
        kubectl apply -f -

    echo
    echo "[STEP 5] Wait for MinIO readiness"

    kubectl rollout status \
        deployment/minio \
        -n "${NAMESPACE}" \
        --timeout=180s

    echo "[OK] MinIO deployment ready"
}

configure_bucket() {
    echo
    echo "[STEP 6] Create backup bucket"

    kubectl delete pod "${SETUP_POD}" \
        -n "${NAMESPACE}" \
        --ignore-not-found=true \
        --wait=true

    kubectl run "${SETUP_POD}" \
        -n "${NAMESPACE}" \
        --restart=Never \
        --image="${MC_IMAGE}" \
        --image-pull-policy=IfNotPresent \
        --command -- \
        /bin/sh -c "
set -Eeuo pipefail

mc alias set local '${MINIO_ENDPOINT}' '${MINIO_ROOT_USER}' '${MINIO_ROOT_PASSWORD}'

mc mb 'local/${BUCKET}' --ignore-existing

mc anonymous set private 'local/${BUCKET}' || true

echo '[OK] Bucket ${BUCKET} ready'
"

    echo "[INFO] Waiting for bucket setup pod to complete"

    if ! kubectl wait \
        --for=jsonpath='{.status.phase}'=Succeeded \
        "pod/${SETUP_POD}" \
        -n "${NAMESPACE}" \
        --timeout=180s; then

        echo "[FAIL] Bucket setup failed"
        kubectl logs "${SETUP_POD}" -n "${NAMESPACE}" || true
        exit 1
    fi

    echo "[OK] Bucket setup completed"

    kubectl delete pod "${SETUP_POD}" \
        -n "${NAMESPACE}" \
        --wait=true
}

create_backup_secret() {
    echo
    echo "[STEP 7] Create Kubernetes secret for PXC backup"

    kubectl create secret generic "${SECRET_NAME}" \
        -n "${NAMESPACE}" \
        --from-literal=AWS_ACCESS_KEY_ID="${MINIO_ROOT_USER}" \
        --from-literal=AWS_SECRET_ACCESS_KEY="${MINIO_ROOT_PASSWORD}" \
        --dry-run=client \
        -o yaml | kubectl apply -f -

    echo "[OK] Secret ${SECRET_NAME} ready"
}

main() {
    echo
    echo "=================================================="
    echo " MINIO DEPLOYMENT (KUBERNETES)"
    echo "=================================================="
    echo
    echo "[INFO] MinIO source commit : ${MINIO_SOURCE_COMMIT}"
    echo "[INFO] mc source commit    : ${MC_SOURCE_COMMIT}"
    echo "[INFO] MinIO image         : ${MINIO_IMAGE}"
    echo "[INFO] mc image            : ${MC_IMAGE}"
    echo

    require_command kubectl

    # Same as PostgreSQL: the public images are pulled into the local cluster
    # (minikube: docker pull + image load; k3s: crictl pull, no Docker needed).
    # The build_* and load_images_into_minikube functions above are no longer used.
    echo "[STEP 1] Ensure images in the local cluster (minikube: docker pull + image load; k3s: crictl pull)"
    # shellcheck source=/dev/null
    source "${ROOT_DIR}/platform/lib/local_cluster.sh"
    local_images_prepare "${MINIO_IMAGE}" "${MC_IMAGE}" || exit 1

    deploy_minio
    configure_bucket
    create_backup_secret

    echo
    echo "=================================================="
    echo " MINIO READY"
    echo "=================================================="
    echo "[INFO] Endpoint (in-cluster): http://minio.${NAMESPACE}.svc.cluster.local:9000"
    echo "[INFO] Bucket: ${BUCKET}"
    echo "[INFO] Secret: ${SECRET_NAME}"
    echo "[INFO] MinIO image: ${MINIO_IMAGE}"
    echo "[INFO] mc image: ${MC_IMAGE}"
    echo
}

main "$@"
