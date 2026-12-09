#!/usr/bin/env bash
###############################################################################
# platform/lib/db_relay.sh  (runshore-db-relay-v1)
# Takes the same arguments as kubectl port-forward:
#   db_relay.sh --context CTX port-forward -n NS svc/NAME|pod/NAME|deployment/NAME LOCAL:REMOTE --address 127.0.0.1
# On a k3s node (containerd edition: the Lima VM is the node) it does not use kubectl port-forward.
# kubectl 1.37 exits on the first bad connection ("lost connection to pod"), which left a 3 s gap after
# almost every Django connection (seen 7 Dec 2026: 18 restarts). Here socat listens on ADDRESS:LOCAL and
# passes each connection to the service's cluster IP (or the pod IP), which the node reaches directly.
# Every 15 s the target IP is looked up again; if it changed (pod restarted, new primary) the relay exits
# and keep_forwarding.sh starts it again.
# Anywhere else (minikube on the Mac: Docker edition), without socat, or for a service with no cluster IP,
# it runs kubectl port-forward with the same arguments, exactly as before.
# Stopping this process (TERM/INT) also stops socat.
###############################################################################
set -uo pipefail
CTX=""; NS="default"; TARGET=""; PORTS=""; ADDR="127.0.0.1"; prev=""
for a in "$@"; do
    case "$prev" in --context) CTX="$a" ;; -n|--namespace) NS="$a" ;; --address) ADDR="$a" ;; esac
    case "$a" in
        --context=*) CTX="${a#*=}" ;;
        --namespace=*) NS="${a#*=}" ;;
        --address=*) ADDR="${a#*=}" ;;
        svc/*|service/*|pod/*|deployment/*) TARGET="$a" ;;
    esac
    [[ "$a" =~ ^[0-9]+:[0-9]+$ ]] && PORTS="$a"
    prev="$a"
done
say() { echo "[db_relay] $(date '+%Y-%m-%d %H:%M:%S') $*"; }
K() { kubectl ${CTX:+--context "$CTX"} --request-timeout=10s "$@"; }

# This machine is a node of the cluster when one of the node addresses is one of ours.
node_local() {
    local ips mine ip
    command -v socat >/dev/null 2>&1 || return 1
    K get node "$(hostname)" -o name >/dev/null 2>&1 && return 0
    mine=" $(hostname -I 2>/dev/null) "
    ips="$(K get nodes -o jsonpath='{.items[*].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null)"
    for ip in $ips; do [[ "$mine" == *" $ip "* ]] && return 0; done
    return 1
}

resolve() {   # prints the IP to connect to, "None" for a headless service, nothing if not found
    local kind="${TARGET%%/*}" name="${TARGET#*/}" sel
    case "$kind" in
        svc|service) K get svc -n "$NS" "$name" -o jsonpath='{.spec.clusterIP}' 2>/dev/null ;;
        pod) K get pod -n "$NS" "$name" -o jsonpath='{.status.podIP}' 2>/dev/null ;;
        deployment)
            sel="$(K get deployment -n "$NS" "$name" \
                -o go-template='{{range $k, $v := .spec.selector.matchLabels}}{{$k}}={{$v}},{{end}}' 2>/dev/null)"
            sel="${sel%,}"
            [[ -n "$sel" ]] || return 0
            K get pods -n "$NS" -l "$sel" --field-selector=status.phase=Running \
                -o jsonpath='{range .items[*]}{.status.podIP}{" "}{range .status.conditions[?(@.type=="Ready")]}{.status}{end}{"\n"}{end}' 2>/dev/null |
                awk '$2=="True"{print $1; exit}'
            ;;
    esac
}

if [[ -z "$TARGET" || -z "$PORTS" ]] || ! node_local; then
    exec kubectl "$@"
fi
LPORT="${PORTS%%:*}"; RPORT="${PORTS##*:}"
ip="$(resolve)"
if [[ "$ip" == "None" ]]; then
    say "$NS/$TARGET has no cluster IP: using kubectl port-forward"
    exec kubectl "$@"
fi
[[ -n "$ip" ]] || { say "cannot find the IP of $NS/$TARGET (not ready yet?)"; exit 1; }

say "relay $ADDR:$LPORT -> $ip:$RPORT ($NS/$TARGET) with socat on this k3s node (no kubectl port-forward)"
socat "TCP-LISTEN:$LPORT,bind=$ADDR,fork,reuseaddr" "TCP:$ip:$RPORT,connect-timeout=5" &
child=$!
trap 'kill "$child" 2>/dev/null; exit 0' TERM INT
sleep 1
kill -0 "$child" 2>/dev/null || { wait "$child"; say "socat stopped at once (exit $?): is $ADDR:$LPORT already in use?"; exit 1; }
while :; do
    sleep 15 & wait $!
    kill -0 "$child" 2>/dev/null || { say "socat stopped"; exit 1; }
    now="$(resolve)"
    if [[ -n "$now" && "$now" != "$ip" ]]; then
        say "$NS/$TARGET moved $ip -> $now: restarting the relay"
        kill "$child" 2>/dev/null; wait "$child" 2>/dev/null
        exit 1
    fi
done
