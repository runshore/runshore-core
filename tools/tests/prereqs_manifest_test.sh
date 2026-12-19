#!/usr/bin/env bash
# tools/tests/prereqs_manifest_test.sh (runshore-sap-media-v1) -- every tool install_prereqs_linux.sh can
# record in installed.list has a remover, a "gone" check and a place in the removal order in
# uninstall_prereqs_linux.sh (or is one the operating system keeps). Static: nothing is run.
#   bash tools/tests/prereqs_manifest_test.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
I="$HERE/../../scripts/install/install_prereqs_linux.sh"
U="$HERE/../../scripts/install/uninstall_prereqs_linux.sh"
P=0; F=0
ok()  { echo "  PASS  $*"; P=$((P+1)); }
bad() { echo "  FAIL  $*"; F=$((F+1)); }
names="$( { grep -oE '^[[:space:]]*step [A-Za-z0-9.-]+' "$I" | awk '{print $2}'
            grep -oE 'step [A-Za-z0-9.-]+ "' "$I" | awk '{print $2}'
            sed -n '/^SCRIPT_TOOLS="/,/"$/p' "$I" | sed 's/^SCRIPT_TOOLS="//' | cut -d'|' -f1; } | sort -u)"
order=" $(sed -n 's/^ORDER="\([^"]*\)".*/\1/p' "$U") "
never=" $(sed -n 's/^NEVER="\([^"]*\)".*/\1/p' "$U") "
[ "$(printf '%s\n' "$names" | grep -c .)" -ge 20 ] && ok "found $(printf '%s\n' "$names" | grep -c .) recordable tools in the installer" || bad "too few tool names found: $names"
for n in $names; do
    case "$never" in *" $n "*) ok "$n: kept by design (the operating system needs it)"; continue ;; esac
    miss=""
    case "$order" in *" $n "*) ;; *) miss="$miss order" ;; esac
    grep -qE "^u_${n}\(\)" "$U" || miss="$miss remover"
    grep -qE "(^|[[:space:];])${n}\)" <(sed -n '/^gone()/,/esac; }/p' "$U") || miss="$miss gone-check"
    [ -z "$miss" ] && ok "$n: removable" || bad "$n: missing in the uninstaller:$miss"
done
grep -q 'step Podman "have podman" i_podman' "$I" && grep -q 'want sybase' "$I" && ok "Podman is its own group (sybase), not in the defaults" || bad "Podman group"
case ",$(sed -n 's/^ONLY="\${RUNSHORE_INSTALL_GROUPS:-\([^}]*\)}"/\1/p' "$I")," in *,sybase,*) bad "sybase is in the default groups" ;; *) ok "Podman is not installed by default" ;; esac
for g in terraform aws azure gcp; do case ",$(sed -n 's/^ONLY="\${RUNSHORE_INSTALL_GROUPS:-\([^}]*\)}"/\1/p' "$I")," in *,$g,*) ok "$g is in the default groups" ;; *) bad "$g is missing from the default groups" ;; esac; done
# The installer's step(): tools one install function adds together are all recorded, and nothing
# that was already there is (so uninstall removes exactly what the installer added).
T="$(mktemp -d)"; trap 'rm -rf "${T:?}"' EXIT
awk '/^ADDED_TOGETHER=" "   #/{f=1} f{print} f&&/^}$/{exit}' "$I" > "$T/step.sh"
out="$(MANIFEST="$T/m" D="$T/d" bash -c '
    set -uo pipefail; LOG=/dev/null; DONE=(); SKIP=(); FAILED=(); : > "$MANIFEST"; mkdir -p "$D"
    row() { printf "%s %s %s\n" "$1" "$2" "$3"; }
    source "'"$T"'/step.sh"
    i_all() { touch "$D/a" "$D/b" "$D/c"; }
    touch "$D/a"; ADDED_TOGETHER=" b c "
    for n in a b c; do step "$n" "[ -e \"\$D/$n\" ]" i_all; done
    tr "\n" " " < "$MANIFEST"')"
rec="$(printf '%s\n' "$out" | tail -n 1)"
[ "$rec" = "b c " ] && ok "step(): every tool added in one install is recorded; one already there is not" || bad "step(): recorded [$rec], expected [b c ]"
echo "== $P passed, $F failed"
[ "$F" = 0 ]
