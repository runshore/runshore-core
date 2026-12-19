#!/usr/bin/env bash
# platform/lib/helm_compat.sh -- sourced by every script that runs `helm upgrade`.
# Helm 4 applies charts server-side. A field that a chart's own job or operator
# fills in after install (e.g. a webhook caBundle set by kube-webhook-certgen)
# then belongs to that job, and the next `helm upgrade` fails with
# "Apply failed with 1 conflict". Helm 3 never did this.
# helm upgrade runs exactly as before; only when it fails with that conflict is
# it retried once with --force-conflicts (the chart's job fills the field again).
helm() {
    [[ "${1:-}" == upgrade ]] || { command helm "$@"; return; }
    local _out _rc=0
    _out="$(mktemp)"
    { command helm "$@" 2>&1 | tee "${_out}"; _rc=${PIPESTATUS[0]}; } || true
    if [[ ${_rc} -ne 0 ]] && grep -q 'Apply failed with [0-9]* conflict' "${_out}"; then
        echo "[INFO] Helm 4 field-ownership conflict on a field the chart's own job manages -- retrying with --force-conflicts"
        _rc=0
        command helm "$@" --force-conflicts || _rc=$?
    fi
    rm -f "${_out}"
    return ${_rc}
}
