#!/usr/bin/env bash
# runshore-host-health.sh
#
# WHAT IT DOES
#   Collects a read-only health report on the Linux machine itself: CPU, memory,
#   disk space, disk speed, network interfaces and a count of recent system
#   warnings. It does not need Kubernetes.
#
# WHEN TO RUN IT
#   When the machine feels slow, runs out of disk or memory, or before blaming
#   the cluster for a problem.
#
# HOW TO RUN IT
#   bash runshore-host-health.sh [output-folder]
#   Without an output folder, a new one is created in your home folder.
#
# WHAT IT NEVER DOES
#   It changes nothing. Network addresses are not recorded, and the text of
#   system log messages is left out (only a count is reported).
#   The report is saved in a private folder (only you can read it).
set -Eeuo pipefail

# Files and folders created below are readable by the current user only.
umask 077

# Where the report goes: the folder you pass in, or a new timestamped folder.
OUT="${1:-$HOME/runshore-support-host-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT"
chmod 0700 "$OUT"
REPORT="$OUT/host-health.txt"
: > "$REPORT"
chmod 0600 "$REPORT"
# From here on, everything printed is shown on screen and saved to the report.
exec > >(tee "$REPORT") 2>&1

# Prints a heading so the report is easy to scan.
section() { printf '\n========== %s ==========\n' "$1"; }
# True if a command exists. Optional tools are skipped when they are missing.
have() { command -v "$1" >/dev/null 2>&1; }

section "COLLECTION METADATA"
date -u
hostname
printf 'Kernel: %s\n' "$(uname -sr)"
printf 'Architecture: %s\n' "$(uname -m)"

# The awk block keeps only the useful CPU lines and trims the spaces.
section "CPU AND LOAD"
if have lscpu; then
  lscpu | awk -F: '
    $1 ~ /^CPU\(s\)$/ ||
    $1 ~ /^Model name$/ ||
    $1 ~ /^Thread\(s\) per core$/ ||
    $1 ~ /^Core\(s\) per socket$/ ||
    $1 ~ /^Socket\(s\)$/ {
      key=$1
      value=$2
      gsub(/^[ \t]+|[ \t]+$/, "", key)
      gsub(/^[ \t]+|[ \t]+$/, "", value)
      printf "%s: %s\n", key, value
    }'
else
  printf 'Logical CPUs: %s\n' "$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo unknown)"
fi
# Load averages near or above the CPU count mean the machine is busy.
uptime
if have mpstat; then mpstat 1 3; fi

# MemAvailable is the number that matters; MemFree is often small and normal.
section "MEMORY"
if have free; then free -h; fi
if [[ -r /proc/meminfo ]]; then
  grep -E '^(MemTotal|MemFree|MemAvailable|Buffers|Cached|SwapTotal|SwapFree):' /proc/meminfo
fi
if [[ -r /proc/pressure/memory ]]; then cat /proc/pressure/memory; fi

# Space and inode (file count) usage. Temporary and virtual filesystems are
# left out. A filesystem near 100% in either table causes failures.
section "FILESYSTEM CAPACITY"
df -hT -x tmpfs -x devtmpfs -x overlay -x squashfs -x iso9660
df -i -x tmpfs -x devtmpfs -x overlay -x squashfs -x iso9660

# Disk list and speed. iostat comes from the optional sysstat package.
section "BLOCK DEVICES"
if have lsblk; then lsblk -d -o NAME,TYPE,SIZE,ROTA; fi
if have iostat; then iostat -xz 1 3; else echo "iostat not installed (optional sysstat package)."; fi
if have vmstat; then vmstat 1 3; fi
if [[ -r /proc/pressure/io ]]; then cat /proc/pressure/io; fi

# Only interface names and up/down state are kept; addresses are not recorded.
section "NETWORK SUMMARY"
if have ip; then
  ip -brief link | awk '{print $1, $2}'
else
  echo "ip command unavailable; network interface state not collected."
fi
if have ss; then ss -s; fi

# Only the number of warning-or-worse entries is reported, never their text.
section "RECENT SYSTEM WARNINGS"
if have journalctl; then
  if warning_count="$(journalctl --since '24 hours ago' \
      -p warning..alert --no-pager --output=json 2>/dev/null | wc -l)"; then
    warning_count="$(printf '%s' "$warning_count" | tr -d '[:space:]')"
    printf 'Warning-or-higher journal entries in the last 24 hours: %s\n' \
      "$warning_count"
    echo "Journal message contents are omitted from this report."
  else
    echo "Unable to count journal warnings (access denied or unavailable)."
  fi
else
  echo "journalctl unavailable; no system journal collected."
fi

section "END"
echo "Host evidence saved: host-health.txt"
