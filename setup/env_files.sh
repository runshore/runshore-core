#!/usr/bin/env bash
# setup/env_files.sh (runshore-env-files): for every *.env.example in the repo, create the .env next to it when
# missing. Empty *PASSWORD* values get a generated random password (RunShore-owned databases). Other empty
# secrets (SECRET/TOKEN/KEY/LICENSE) are listed by name: enter them in Administration. An existing .env is never
# changed. Names only, never values. Idempotent.
set -euo pipefail
R="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
gen() { LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 24; }
find "$R" -name '*.env.example' -not -path '*/node_modules/*' -not -path '*/.git/*' -not -path "$R/logs/*" -not -path "$R/shared/secrets/*" | sort | while IFS= read -r t; do
  f="${t%.example}"; n="${f#$R/}"
  if [ -f "$f" ]; then echo "  env: $n exists (kept)"; continue; fi
  umask 077; tmp="$f.tmp.$$"; : > "$tmp"; g=""; e=""
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ "$line" =~ ^((export[[:space:]]+)?([A-Za-z0-9_]*PASSWORD[A-Za-z0-9_]*))=(\"\"|\'\'|)$ ]]; then
      printf '%s="%s"\n' "${BASH_REMATCH[1]}" "$(gen)" >> "$tmp"; g="$g ${BASH_REMATCH[3]}"
    else
      [[ "$line" =~ ^(export[[:space:]]+)?([A-Za-z0-9_]*(SECRET|TOKEN|KEY|LICENSE)[A-Za-z0-9_]*)=(\"\"|\'\'|)$ ]] && e="$e ${BASH_REMATCH[2]}"
      printf '%s\n' "$line" >> "$tmp"
    fi
  done < "$t"
  mv "$tmp" "$f"; chmod 600 "$f"
  echo "  env: $n created${g:+ (generated:$g)}${e:+ (empty, enter in Administration:$e)}"
done
