#!/usr/bin/env bash

# Shared, portable process helpers. These functions deliberately use ps/kill
# rather than /proc so they work on macOS and Linux.

# Return success when the supplied process ID exists and is signalable.
is_running() {
    [[ "${1:-}" =~ ^[1-9][0-9]*$ ]] || return 1
    kill -0 "$1" 2>/dev/null
}

# Return success only when PID is numeric, alive, and its command contains the
# supplied literal marker. This prevents stale PID files targeting reused PIDs.
process_matches() {
    local pid="${1:-}" marker="${2:-}" command_line
    [[ "$pid" =~ ^[1-9][0-9]*$ && -n "$marker" ]] || return 1
    is_running "$pid" || return 1
    command_line="$(ps -p "$pid" -o command= 2>/dev/null)" || return 1
    [[ "$command_line" == *"$marker"* ]]
}

# Write a PID file atomically; parent directory is created when necessary.
process_pidfile_write() {
    local file="${1:-}" pid="${2:-}" tmp
    [[ -n "$file" && "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
    mkdir -p "$(dirname "$file")" || return 1
    tmp="${file}.tmp.$$"
    if ! printf '%s\n' "$pid" > "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$file"
}

# Read a PID file only when it contains one valid positive integer.
process_pidfile_read() {
    local file="${1:-}" pid
    [[ -n "$file" && -f "$file" ]] || return 1
    IFS= read -r pid < "$file" || return 1
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
    printf '%s\n' "$pid"
}

# Remove a PID file only when it still belongs to the supplied PID.
process_pidfile_remove_owned() {
    local file="${1:-}" owner="${2:-}" current
    [[ -n "$file" && "$owner" =~ ^[1-9][0-9]*$ && -f "$file" ]] || return 0
    current="$(process_pidfile_read "$file" 2>/dev/null)" || return 0
    [[ "$current" == "$owner" ]] && rm -f "$file"
}
