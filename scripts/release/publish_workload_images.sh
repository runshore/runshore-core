#!/usr/bin/env bash
###############################################################################
# scripts/release/publish_workload_images.sh
#
# Publishes the MySQL (sysbench) and MongoDB (YCSB) workload images to the
# GitHub Container Registry so every cloud (AWS, Azure, GCP) -- and a client's
# install -- pulls the same image. Local Kubernetes (minikube) keeps using its
# locally built ":local" images. PostgreSQL needs none (pgbench ships with it).
#
#   ghcr.io/<owner>/mysql-sysbench-workload:<content-hash>
#   ghcr.io/<owner>/mongodb-ycsb-workload:<content-hash>
#
# Idempotent: the tag is a hash of exactly what goes into the image; an image
# already in the registry is not rebuilt or pushed again. Images are built for
# linux/amd64 (cloud nodes) from a minimal folder holding only the files the
# Dockerfile needs. The image-uri files that the cloud workloads read are
# updated. Uses the GitHub CLI login (needs write:packages); the token is
# never printed. Images must be Public so clusters pull them without a secret.
###############################################################################
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "${ROOT_DIR}"
REGISTRY="ghcr.io"
REPO_URL="$(git remote get-url origin 2>/dev/null | sed 's#git@github.com:#https://github.com/#; s#\.git$##')"
OWNER="${GHCR_OWNER:-$(printf '%s' "${REPO_URL}" | sed -n 's#https://github.com/\([^/]*\)/.*#\1#p' | tr 'A-Z' 'a-z')}"
WAIT_PUBLIC="${WAIT_PUBLIC:-1}"

say() { printf '%s\n' "$*"; }
die() { say "[ERROR] $*"; exit 1; }

# image name | Dockerfile | "src=>dest-in-context" ... | image-uri file
IMAGES=(
  "mysql-sysbench-workload|db-platform/mysql/workload/kubernetes/Dockerfile|db-platform/mysql/workload/kubernetes/vendor/sysbench-1.0.20.tar.gz=>vendor/sysbench-1.0.20.tar.gz|db-platform/mysql/workload/kubernetes/image-uri"
  "mongodb-ycsb-workload|db-platform/mongodb/workload/kubernetes/Dockerfile|runtime/tools/ycsb-0.17.0=>runtime/tools/ycsb-0.17.0;db-platform/mongodb/workload/kubernetes/ycsb/workloada.properties=>db-platform/mongodb/workload/kubernetes/ycsb/workloada.properties|db-platform/mongodb/workload/kubernetes/image-uri"
)

preflight() {
    [[ -n "${OWNER}" ]] || die "GitHub owner not found (git remote origin) -- set GHCR_OWNER"
    command -v podman >/dev/null 2>&1 || die "podman is not installed -- brew install podman, then: podman machine init && podman machine start"
    podman info >/dev/null 2>&1 || die "Podman is not running -- run: podman machine start, then run again"
    command -v gh >/dev/null 2>&1 || die "GitHub CLI (gh) is not installed -- brew install gh, then: gh auth login"
    gh auth status >/dev/null 2>&1 || die "GitHub CLI is not logged in -- run: gh auth login"
    if ! gh auth status 2>&1 | grep -qi "write:packages"; then
        say "[INFO] Your GitHub login needs permission to publish packages (write:packages)."
        say "[INFO] A browser window will ask you to approve it."
        gh auth refresh -h github.com -s write:packages </dev/tty || die "could not add write:packages to the GitHub login"
    fi
    gh auth token | podman login "${REGISTRY}" -u "${OWNER}" --password-stdin >/dev/null 2>&1 \
        || die "podman login to ${REGISTRY} failed"
    say "[OK] logged in to ${REGISTRY} as ${OWNER} (token not shown)"
}

# build the minimal context; print its content hash
make_context() {
    local ctx="$1" dockerfile="$2" copies="$3" pair src dest
    mkdir -p "${ctx}"
    cp "${dockerfile}" "${ctx}/Dockerfile"
    IFS=';' read -r -a pairs <<< "${copies}"
    for pair in "${pairs[@]}"; do
        src="${pair%%=>*}"; dest="${pair#*=>}"
        [[ -e "${src}" ]] || die "missing build input: ${src}"
        mkdir -p "${ctx}/$(dirname "${dest}")"
        cp -R "${src}" "${ctx}/${dest}"
    done
    (cd "${ctx}" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 | shasum -a 256 | cut -c1-12)
}

anonymous_pull_ok() {  # public? -> 0
    local name="$1" tag="$2" token
    token="$(curl -fsS "https://${REGISTRY}/token?scope=repository:${OWNER}/${name}:pull" 2>/dev/null \
             | python3 -c 'import json,sys; print(json.load(sys.stdin).get("token",""))' 2>/dev/null)" || return 1
    [[ -n "${token}" ]] || return 1
    [[ "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer ${token}" \
        -H 'Accept: application/vnd.oci.image.index.v1+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.docker.distribution.manifest.v2+json' \
        "https://${REGISTRY}/v2/${OWNER}/${name}/manifests/${tag}")" == "200" ]]
}

publish_one() {
    local spec="$1" name dockerfile copies urifile tmp tag image
    IFS='|' read -r name dockerfile copies urifile <<< "${spec}"
    say ""
    say "== ${name}"
    tmp="$(mktemp -d)"
    tag="$(make_context "${tmp}/ctx" "${dockerfile}" "${copies}")" || { rm -rf "${tmp}"; return 1; }
    image="${REGISTRY}/${OWNER}/${name}:${tag}"
    if podman manifest inspect "${image}" >/dev/null 2>&1; then
        say "[SKIP] ${image} already published (same content)"
    else
        say "[INFO] building ${image} for linux/amd64 (a few minutes the first time)..."
        podman build --platform linux/amd64 \
            --label "org.opencontainers.image.source=${REPO_URL}" \
            --label "org.opencontainers.image.description=${name} for the database assessment platform" \
            -t "${image}" "${tmp}/ctx" || { rm -rf "${tmp}"; die "build failed: ${image}"; }
        podman push "${image}" || { rm -rf "${tmp}"; die "push failed: ${image}"; }
        say "[OK] pushed ${image}"
    fi
    rm -rf "${tmp}"

    if ! anonymous_pull_ok "${name}" "${tag}"; then
        say "[ACTION] ${name} is private. Clusters can only pull it when it is Public:"
        say "         https://github.com/users/${OWNER}/packages/container/${name}/settings"
        say "         -> Danger Zone -> Change visibility -> Public"
        if [[ "${WAIT_PUBLIC}" == "1" ]]; then
            local ans=""
            while ! anonymous_pull_ok "${name}" "${tag}"; do
                read -r -p "Set it to Public, then check again? [y = check / q = stop] (Type y and Enter. Do not paste other commands while this waits.) " ans </dev/tty || ans=q
                [[ "${ans}" =~ ^[Qq]$ ]] && die "${name} is still private"
            done
        else
            die "${name} is private"
        fi
    fi
    say "[OK] ${name} can be pulled without a login (Public)"

    if [[ "$(cat "${urifile}" 2>/dev/null)" == "${image}" ]]; then
        say "[SKIP] ${urifile} already points at ${image}"
    else
        printf '%s\n' "${image}" > "${urifile}"
        say "[OK] ${urifile} -> ${image}"
    fi
}

main() {
    say "== Publish workload images to ${REGISTRY}/${OWNER} (used by AWS, Azure, GCP) =="
    preflight
    local spec
    for spec in "${IMAGES[@]}"; do publish_one "${spec}" || exit 1; done
    say ""
    say "[OK] Workload images published; cloud workloads will pull them from ${REGISTRY}."
}

main "$@"
