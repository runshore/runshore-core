#!/usr/bin/env bash
# tests setup/platform_check.sh with fake curl/lsof/sleep and a fake manage-stack
set -uo pipefail
PC="$1"; R="$(mktemp -d)"; S="$R/shim"; mkdir -p "$S" "$R/setup" "$R/scripts/runtime"
cp "$PC" "$R/setup/platform_check.sh"
cat > "$S/curl" <<SH
#!/usr/bin/env bash
[[ -f "$R/up" ]] && printf 200 || printf 000
SH
cat > "$S/lsof" <<SH
#!/usr/bin/env bash
[[ -f "$R/up" ]] || exit 1
case "\$*" in *-ti*) echo 4242 ;; *-a*) echo "n\$(cat "$R/owner")" ;; esac
SH
printf '#!/usr/bin/env bash\n:\n' > "$S/sleep"
cat > "$R/scripts/runtime/manage-stack.sh" <<SH
#!/usr/bin/env bash
touch "$R/started.\$1"; [[ -f "$R/start_fails" && "\$1" == start ]] && exit 1; touch "$R/up"
SH
chmod +x "$S"/*
F=0
t() { local name="$1" want="$2"; shift 2
  ( export PATH="$S:$PATH"; unset DBPLAT_API_URL; [[ -n "${XAPI:-}" ]] && export DBPLAT_API_URL="$XAPI"
    PLATFORM_ROOT="$R"; source "$R/setup/platform_check.sh"; ensure_platform_running ) >"$R/out" 2>&1
  local rc=$?; local ok=1
  [[ "$want" == ok && $rc -eq 0 ]] || [[ "$want" == refuse && $rc -ne 0 ]] || ok=0
  for f in "$@"; do case "$f" in !*) [[ ! -e "$R/${f#!}" ]] || ok=0 ;; *) [[ -e "$R/$f" ]] || ok=0 ;; esac; done
  if [[ $ok -eq 1 ]]; then echo "  PASS  $name"; else echo "  FAIL  $name (rc=$rc)"; sed 's/^/        /' "$R/out"; F=1; fi
  rm -f "$R"/started.* "$R/up" "$R/start_fails"; }
touch "$R/up"; echo "$R/ui/backend" > "$R/owner"
t "already running from this folder -> nothing started" ok '!started.start' '!started.full'
touch "$R/up"; echo /somewhere/else > "$R/owner"; echo n > "$R/tty"; export PLATFORM_TTY="$R/tty"
t "running from ANOTHER folder + answer n -> refuse" refuse '!started.start'
touch "$R/up"; echo y > "$R/tty"
t "running from another folder + answer y -> continue" ok '!started.start'
t "not running -> starts it (start), comes up" ok started.start '!started.full'
touch "$R/start_fails"
t "not running, plain start fails -> full rebuild, comes up" ok started.start started.full
XAPI=http://example:1 t "DBPLAT_API_URL set -> never starts anything" ok '!started.start' '!started.full'
exit $F
