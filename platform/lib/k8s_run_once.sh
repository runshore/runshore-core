#!/usr/bin/env bash
# platform/lib/k8s_run_once.sh  (dbplat-k8s-run-once)
# Run one command in a short-lived pod and print its output -- reliably on every cluster.
# "kubectl run -i --rm" reads the output while attaching; on a slower cluster (AKS, EKS, GKE)
# a pod that finishes before kubectl attaches gives NO output, and a pod that cannot start
# (image not pulled, policy) gives no reason. This starts the pod, waits until it has finished,
# then reads its log; if it never ran, it says why. The pod is always removed.
#   source platform/lib/k8s_run_once.sh
#   k8s_run_once <namespace> <pod-name> <image> <timeout-seconds> -- <command> [args...]
# stdout: the command's output. stderr: why it could not run. Return: the command's exit code
# (1 when it did not run).
k8s_run_once() {
    local ns="$1" name="$2" image="$3" timeout="$4"; shift 4
    [ "${1:-}" = "--" ] && shift
    local k="kubectl --request-timeout=20s" phase="" waited=0 why="" rc
    $k delete pod "$name" -n "$ns" --ignore-not-found --wait=true >/dev/null 2>&1 || true
    if ! $k run "$name" -n "$ns" --image="$image" --restart=Never --command -- "$@" >/dev/null 2>"/tmp/k8s_run_once.$$"; then
        echo "pod $name could not be created: $(head -2 "/tmp/k8s_run_once.$$")" >&2; rm -f "/tmp/k8s_run_once.$$"; return 1
    fi
    rm -f "/tmp/k8s_run_once.$$"
    while [ "$waited" -lt "$timeout" ]; do
        phase="$($k get pod "$name" -n "$ns" -o jsonpath='{.status.phase}' 2>/dev/null)"
        case "$phase" in Succeeded|Failed) break;; esac
        why="$($k get pod "$name" -n "$ns" -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}' 2>/dev/null)"
        case "$why" in ErrImagePull|ImagePullBackOff|InvalidImageName|CreateContainerConfigError|CreateContainerError) break;; esac
        sleep 2; waited=$((waited + 2))
    done
    case "$phase" in
      Succeeded|Failed)
        $k logs "$name" -n "$ns" 2>/dev/null
        rc="$($k get pod "$name" -n "$ns" -o jsonpath='{.status.containerStatuses[0].state.terminated.exitCode}' 2>/dev/null)"
        ;;
      *)
        echo "pod $name did not run to the end (phase: ${phase:-unknown}${why:+, $why}; waited ${waited}s of ${timeout}s)" >&2
        $k get events -n "$ns" --field-selector "involvedObject.name=$name" 2>/dev/null | tail -3 | cut -c1-200 >&2
        rc=1 ;;
    esac
    $k delete pod "$name" -n "$ns" --ignore-not-found --wait=false >/dev/null 2>&1 || true
    return "${rc:-1}"
}
