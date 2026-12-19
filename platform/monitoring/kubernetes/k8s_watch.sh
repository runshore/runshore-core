#!/usr/bin/env bash
#
# RunShore Kubernetes Monitor
# Supports: Minikube, AWS EKS, Azure AKS and GCP GKE.
# Reads scope configuration from shared/config/scopes.json.
# All Kubernetes operations are read-only.
#
# Usage:
#   k8s_watch.sh <scope> [operation] [arguments]
#
# Scopes:
#   kubernetes | aws | azure | gcp
#
# Operations:
#   watch
#   events
#   problems
#   logs <namespace> [pod-prefix]
#   top
#
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Resolve the repository root by locating the canonical scope configuration.
# This watcher is maintained in both platform/monitoring/kubernetes and
# patch_scripts; a fixed ../ calculation is correct for only one of them.
REPO_ROOT="$SCRIPT_DIR"
while [[ ! -f "$REPO_ROOT/shared/config/scopes.json" ]]; do
    PARENT_DIR="$(cd "$REPO_ROOT/.." && pwd)"
    if [[ "$PARENT_DIR" == "$REPO_ROOT" ]]; then
        printf '[ERROR] Unable to locate shared/config/scopes.json above %s\n' "$SCRIPT_DIR" >&2
        exit 1
    fi
    REPO_ROOT="$PARENT_DIR"
done
SCOPES_FILE="$REPO_ROOT/shared/config/scopes.json"

SCOPE="${1:-}"
OPERATION="${2:-watch}"
NAMESPACE="${3:-}"
POD_PREFIX="${4:-}"

REFRESH="${K8S_WATCH_SECS:-5}"
REQUEST_TIMEOUT="${K8S_REQUEST_TIMEOUT:-10s}"

KUBE_CONTEXT=""
PLATFORM_TYPE=""
CLUSTER_NAME=""

info() { printf '\033[36m[INFO]\033[0m %s\n' "$*"; }
pass() { printf '\033[32m[PASS]\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[WARN]\033[0m %s\n' "$*"; }
fail() { printf '\033[31m[ERROR]\033[0m %s\n' "$*" >&2; }

usage() {
    cat <<'EOF'

RUNSHORE KUBERNETES MONITOR

Usage:
  bash platform/monitoring/kubernetes/k8s_watch.sh <scope> [operation] [arguments]

Scopes:
  kubernetes   Local Minikube
  aws          Amazon EKS
  azure        Azure AKS
  gcp          Google GKE

Operations:
  watch        Live cluster overview (default)
  events       Recent events and live event stream
  problems     Unhealthy pods, events, logs and unbound PVCs
  logs         Follow logs for a namespace
  top          Node and pod CPU/memory usage

Examples:
  bash platform/monitoring/kubernetes/k8s_watch.sh kubernetes
  bash platform/monitoring/kubernetes/k8s_watch.sh aws events
  bash platform/monitoring/kubernetes/k8s_watch.sh azure top
  bash platform/monitoring/kubernetes/k8s_watch.sh gcp problems
  bash platform/monitoring/kubernetes/k8s_watch.sh kubernetes logs default

EOF
}

if [[ -z "$SCOPE" || "$SCOPE" == "-h" || "$SCOPE" == "--help" ]]; then
    usage
    exit 0
fi

case "$SCOPE" in
    kubernetes|aws|azure|gcp) ;;
    *)
        fail "Unsupported Kubernetes scope: $SCOPE"
        usage
        exit 2
        ;;
esac

case "$OPERATION" in
    watch|events|problems|logs|top) ;;
    *)
        fail "Unknown monitoring operation: $OPERATION"
        usage
        exit 2
        ;;
esac

if [[ ! -f "$SCOPES_FILE" ]]; then
    fail "Scope configuration not found: $SCOPES_FILE"
    exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
    fail "python3 is required to read the canonical scope configuration."
    exit 1
fi

if ! command -v kubectl >/dev/null 2>&1; then
    fail "kubectl is not installed or is not on PATH."
    exit 1
fi

if ! command -v awk >/dev/null 2>&1; then
    fail "awk is required."
    exit 1
fi

CONFIG_VALUES="$(
python3 - "$SCOPES_FILE" "$SCOPE" <<'PY'
import json
import sys

config_file, scope = sys.argv[1], sys.argv[2]

try:
    with open(config_file, encoding="utf-8") as handle:
        config = json.load(handle)

    entry = config.get(scope)

    if not isinstance(entry, dict):
        raise ValueError("Scope is missing or invalid")

    platform = entry.get("platform_type")
    context = entry.get("kube_context")

    if not isinstance(platform, str) or not platform.strip():
        raise ValueError("platform_type is missing")

    if not isinstance(context, str) or not context.strip():
        raise ValueError("kube_context is missing")

    print(platform)
    print(context)

except Exception as exc:
    print("ERROR: " + str(exc), file=sys.stderr)
    sys.exit(1)
PY
)" || {
    fail "Unable to resolve scope '$SCOPE'."
    exit 1
}

PLATFORM_TYPE="$(printf '%s\n' "$CONFIG_VALUES" | sed -n '1p')"
CLUSTER_NAME="$(printf '%s\n' "$CONFIG_VALUES" | sed -n '2p')"

if [[ -z "$PLATFORM_TYPE" || -z "$CLUSTER_NAME" ]]; then
    fail "Incomplete scope configuration for '$SCOPE'."
    exit 1
fi

CONTEXT_LIST="$(kubectl config get-contexts -o name 2>/dev/null)" || {
    fail "Unable to read the local Kubernetes context configuration."
    exit 1
}

MATCHES=""

while IFS= read -r context; do
    [[ -n "$context" ]] || continue

    if [[ "$context" == "$CLUSTER_NAME" ||
          "$context" == *"/$CLUSTER_NAME" ||
          "$context" == *"_$CLUSTER_NAME" ]]; then
        MATCHES="${MATCHES}${context}"$'\n'
    fi
done <<EOF
$CONTEXT_LIST
EOF

MATCH_COUNT="$(printf '%s' "$MATCHES" | awk 'NF { count++ } END { print count+0 }')"

if [[ "$MATCH_COUNT" -eq 0 ]]; then
    fail "No kubeconfig context matches '$CLUSTER_NAME'."
    echo "Scope: $SCOPE"
    echo "Platform: $PLATFORM_TYPE"
    echo "Configured cluster: $CLUSTER_NAME"
    echo
    echo "Available contexts:"
    printf '%s\n' "$CONTEXT_LIST"
    exit 1
fi

if [[ "$MATCH_COUNT" -gt 1 ]]; then
    fail "Multiple Kubernetes contexts match '$CLUSTER_NAME'."
    printf '%s\n' "$MATCHES"
    fail "Resolve the ambiguity before monitoring."
    exit 1
fi

KUBE_CONTEXT="$(printf '%s' "$MATCHES" | awk 'NF { print; exit }')"

k() {
    kubectl --context "$KUBE_CONTEXT" "$@"
}

header() {
    clear 2>/dev/null || true
    echo "============================================================"
    echo " RUNSHORE | KUBERNETES MONITOR"
    echo "============================================================"
    printf "Scope       : %s\n" "$SCOPE"
    printf "Platform    : %s\n" "$PLATFORM_TYPE"
    printf "Cluster     : %s\n" "$CLUSTER_NAME"
    printf "Context     : %s\n" "$KUBE_CONTEXT"
    printf "Timestamp   : %s\n" "$(date '+%Y-%m-%d %H:%M:%S')"
    echo "============================================================"
}

check_connection() {
    info "Checking Kubernetes API connectivity..."

    if ! k get --raw=/version --request-timeout="$REQUEST_TIMEOUT" >/dev/null 2>&1; then
        fail "Cannot reach the Kubernetes API."
        echo
        echo "Context: $KUBE_CONTEXT"
        echo "Check cluster availability, network connectivity and credentials."
        exit 1
    fi

    pass "Kubernetes API is reachable."
}

overview() {
    header

    echo
    echo "-------------------- NODES --------------------"
    k get nodes -o wide --request-timeout="$REQUEST_TIMEOUT" 2>&1 || true

    echo
    echo "-------------------- POD HEALTH --------------------"
    k get pods -A --no-headers 2>/dev/null |
        awk '$4 != "Running" && $4 != "Completed" { print "WARNING: " $0 }'

    echo
    echo "-------------------- ALL PODS --------------------"
    k get pods -A -o wide --request-timeout="$REQUEST_TIMEOUT" 2>&1 || true

    echo
    echo "-------------------- PVCs --------------------"
    k get pvc -A --request-timeout="$REQUEST_TIMEOUT" 2>&1 || true

    echo
    echo "-------------------- SERVICES --------------------"
    k get services -A --request-timeout="$REQUEST_TIMEOUT" 2>&1 || true

    echo
    echo "-------------------- WARNING EVENTS --------------------"
    k get events -A \
        --field-selector type=Warning \
        --sort-by=.lastTimestamp 2>/dev/null |
        tail -10

    echo
    echo "Refresh: ${REFRESH}s | Press Ctrl+C to stop"
}

watch_mode() {
    trap 'echo; pass "Monitor stopped."; exit 0' INT TERM

    while true; do
        overview
        sleep "$REFRESH"
    done
}

events_mode() {
    header

    echo
    echo "-------------------- LATEST 30 EVENTS --------------------"
    k get events -A --sort-by=.lastTimestamp |
        tail -30

    echo
    echo "-------------------- LIVE EVENT STREAM --------------------"
    info "Press Ctrl+C to stop."

    k get events -A --watch-only
}

problems_mode() {
    local output_file="$HOME/k8s-problems-${SCOPE}.txt"
    local bad_pods
    local ns
    local pod
    local container

    header

    echo "Generating read-only problem report..."
    echo "Scope: $SCOPE"
    echo "Context: $KUBE_CONTEXT"
    echo

    {
        echo "RUNSHORE KUBERNETES PROBLEM REPORT"
        echo "Date: $(date)"
        echo "Scope: $SCOPE"
        echo "Context: $KUBE_CONTEXT"
        echo

        echo "================ UNHEALTHY PODS ================"

        bad_pods="$(k get pods -A --no-headers 2>/dev/null |
            awk '{
                split($3, ready, "/")
                if ($4 == "Completed") next
                if ($4 != "Running" || ready[1] != ready[2] || $5+0 > 0)
                    print $1, $2
            }')"

        if [[ -z "$bad_pods" ]]; then
            echo "No unhealthy pods detected."
        else
            while read -r ns pod; do
                [[ -n "$pod" ]] || continue

                echo
                echo "########## $ns/$pod ##########"

                k describe pod -n "$ns" "$pod" 2>&1

                echo
                echo "--- Recent events"
                k get events -n "$ns" \
                    --field-selector "involvedObject.name=$pod" \
                    --sort-by=.lastTimestamp 2>&1 | tail -10

                for container in $(
                    k get pod -n "$ns" "$pod" \
                        -o jsonpath='{.spec.containers[*].name}' 2>/dev/null
                ); do
                    echo
                    echo "--- Container: $container (last 15 lines)"
                    k logs -n "$ns" "$pod" \
                        -c "$container" --tail=15 2>&1

                    if k logs -n "$ns" "$pod" \
                        -c "$container" --previous --tail=1 >/dev/null 2>&1; then
                        echo "--- Previous container run"
                        k logs -n "$ns" "$pod" \
                            -c "$container" --previous --tail=15 2>&1
                    fi
                done
            done <<EOF
$bad_pods
EOF
        fi

        echo
        echo "================ PVCs NOT BOUND ================"
        k get pvc -A --no-headers 2>/dev/null |
            awk '$3 != "Bound" { print }'

        echo
        echo "================ NODES NOT READY ================"
        k get nodes --no-headers 2>/dev/null |
            awk '$2 != "Ready" { print }'

    } | tee "$output_file"

    echo
    pass "Problem report saved to $output_file"
}

logs_mode() {
    local pod_list
    local pod
    local count=0

    if [[ -z "$NAMESPACE" ]]; then
        fail "Namespace is required."
        echo
        k get namespaces
        exit 2
    fi

    if ! k get namespace "$NAMESPACE" >/dev/null 2>&1; then
        fail "Namespace '$NAMESPACE' does not exist or is not accessible."
        exit 1
    fi

    header

    echo
    info "Following logs in namespace: $NAMESPACE"
    [[ -n "$POD_PREFIX" ]] && info "Pod prefix: $POD_PREFIX"
    info "Press Ctrl+C to stop."
    echo

    pod_list="$(k get pods -n "$NAMESPACE" -o name)"

    while IFS= read -r pod; do
        [[ -n "$pod" ]] || continue

        pod="${pod#pod/}"

        case "$pod" in
            "$POD_PREFIX"*) ;;
            *) continue ;;
        esac

        count=$((count + 1))

        echo
        echo "================ $pod ================"

        k logs -n "$NAMESPACE" "$pod" \
            --all-containers=true \
            --prefix=true \
            --tail=30 \
            --request-timeout="$REQUEST_TIMEOUT" 2>&1 || true

    done <<EOF
$pod_list
EOF

    if [[ "$count" -eq 0 ]]; then
        warn "No matching pods found."
        exit 1
    fi

    echo
    info "This is a snapshot of recent logs. Use kubectl logs -f for an individual pod."
}

top_mode() {
    header

    echo
    echo "-------------------- NODE CPU / MEMORY --------------------"
    k top nodes 2>&1 || warn "Metrics API unavailable for this cluster."

    echo
    echo "-------------------- POD CPU / MEMORY --------------------"
    k top pods -A --sort-by=memory 2>&1 || true
}

check_connection

case "$OPERATION" in
    watch)    watch_mode ;;
    events)   events_mode ;;
    problems) problems_mode ;;
    logs)     logs_mode ;;
    top)      top_mode ;;
esac
