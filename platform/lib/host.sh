#!/usr/bin/env bash
###############################################################################
# platform/lib/host.sh -- what kind of machine this is, and how to open a page or
# copy text to the clipboard on it. Sourced, never run directly.
#   host_kind          -> macos | wsl | linux
#   host_open <url>    -> opens the page in the user's browser (the Windows browser on WSL)
#   host_copy < file   -> copies stdin to the clipboard; returns 1 when there is none
# Works with macOS bash 3.2.
###############################################################################
host_kind() {
    if [[ "$(uname -s)" == Darwin ]]; then echo macos
    elif [[ -n "${WSL_DISTRO_NAME:-}" ]] || grep -qi microsoft /proc/version 2>/dev/null; then echo wsl
    else echo linux; fi
}
host_open() {
    case "$(host_kind)" in
        macos) open "$1" ;;
        wsl)   if command -v wslview >/dev/null 2>&1; then wslview "$1"; else explorer.exe "$1" >/dev/null 2>&1 || true; fi ;;
        linux) command -v xdg-open >/dev/null 2>&1 && xdg-open "$1" >/dev/null 2>&1 || { echo "open $1 in your browser"; return 1; } ;;
    esac
}
host_copy() {
    case "$(host_kind)" in
        macos) pbcopy ;;
        wsl)   clip.exe ;;
        linux) if command -v wl-copy >/dev/null 2>&1; then wl-copy; elif command -v xclip >/dev/null 2>&1; then xclip -selection clipboard; else cat >/dev/null; return 1; fi ;;
    esac
}
