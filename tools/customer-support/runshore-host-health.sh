#!/usr/bin/env bash
set -Eeuo pipefail

umask 077

OUT="${1:-$HOME/runshore-support-host-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT"
chmod 0700 "$OUT"
REPORT="$OUT/host-health.txt"
: > "$REPORT"
chmod 0600 "$REPORT"
exec > >(tee "$REPORT") 2>&1

section() { printf '\n========== %s ==========\n' "$1"; }
have() { command -v "$1" >/dev/null 2>&1; }

section "COLLECTION METADATA"
date -u
hostname
printf 'Kernel: %s\n' "$(uname -sr)"
printf 'Architecture: %s\n' "$(uname -m)"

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
uptime
if have mpstat; then mpstat 1 3; fi

section "MEMORY"
if have free; then free -h; fi
if [[ -r /proc/meminfo ]]; then
  grep -E '^(MemTotal|MemFree|MemAvailable|Buffers|Cached|SwapTotal|SwapFree):' /proc/meminfo
fi
if [[ -r /proc/pressure/memory ]]; then cat /proc/pressure/memory; fi

section "FILESYSTEM CAPACITY"
df -hT -x tmpfs -x devtmpfs -x overlay -x squashfs -x iso9660
df -i -x tmpfs -x devtmpfs -x overlay -x squashfs -x iso9660

section "BLOCK DEVICES"
if have lsblk; then lsblk -d -o NAME,TYPE,SIZE,ROTA; fi
if have iostat; then iostat -xz 1 3; else echo "iostat not installed (optional sysstat package)."; fi
if have vmstat; then vmstat 1 3; fi
if [[ -r /proc/pressure/io ]]; then cat /proc/pressure/io; fi

section "NETWORK SUMMARY"
if have ip; then
  ip -brief link | awk '{print $1, $2}'
else
  echo "ip command unavailable; network interface state not collected."
fi
if have ss; then ss -s; fi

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
