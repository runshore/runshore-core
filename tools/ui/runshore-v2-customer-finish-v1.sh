#!/usr/bin/env bash
# =============================================================================
# runshore-v2-customer-finish-v1.sh
# RUN ON: Mac (reaches minikube with kubectl). Finishes the Customer databases work:
#   item 5  Backend G6: DESTROY of PMM / New Relic / Splunk is refused (every scope) while any
#           customer database is registered with the tool; list unreadable -> refused.
#           TestMain stubs the customer lookup so the other tests never read the real list.
#   item 4  Admin: NEW_RELIC_INSERT_KEY refuses a User API key (NRAK-); it needs an NRII- insert key.
#   item 3  Sybase New Relic adapter: the collector's error lines come out as CHECK FAIL lines
#           (secrets masked) instead of being swallowed.
#   item 2  Removes the leftover collector customer-spring-sybase-nridb in namespace newrelic (asks).
# Steps: back up -> edit (anchors checked) -> bash -n, gofmt (changed files), go vet, go test,
# npm run build. Any failure: every file restored, new files removed. Output copied with pbcopy.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/customer-finish-v1-$TS.log"; mkdir -p "$(dirname "$LOG")"
BACKUP="$REPO/logs/backups/customer-finish-v1-$TS"
exec > >(tee "$LOG") 2>&1
CHANGED=(ui/backend/routes/observability_destroy_guard.go ui/backend/routes/admin_credentials.go observability/newrelic/registration/remote/sybase/customer_db.sh)
NEW=(ui/backend/routes/observability_destroy_customer.go ui/backend/routes/observability_destroy_customer_test.go)
step() { echo; echo "=== $* ==="; }
run()  { echo "+ $*"; "$@"; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
OK=0; APPLIED=0
restore() {
  echo; echo "=== FAILED: restoring the files ==="
  for f in "${CHANGED[@]}"; do cp -p "$BACKUP/$f" "$REPO/$f" && echo "  restored $f"; done
  for f in "${NEW[@]}"; do rm -f "$REPO/$f" && echo "  removed $f"; done
}
on_exit() {
  [ "$APPLIED" = 1 ] && [ "$OK" = 0 ] && restore
  echo; echo "Log: ${LOG#$REPO/}"
  sleep 1; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"
}
trap on_exit EXIT

step "1. Check and back up"
for f in "${NEW[@]}"; do [ ! -e "$REPO/$f" ] || { echo "  $f already exists: this change is already installed. Nothing changed."; OK=1; exit 0; }; done
for f in "${CHANGED[@]}"; do
  [ -f "$REPO/$f" ] || { echo "  missing $f"; exit 1; }
  mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; echo "  backed up $f"
done
echo "  backup: ${BACKUP#$REPO/}"

step "2. Edit"
APPLIED=1
echo "+ python3: insert the G6 customer check into observabilityDestroyBlocked and observabilityDestroyCommand"
echo "+ python3: NEW_RELIC_INSERT_KEY refuses NRAK- in validateSingle"
echo "+ python3: sybase/customer_db.sh prints collector error lines as CHECK FAIL (masked)"
python3 - "$REPO" <<'PY'
import sys, pathlib
root = pathlib.Path(sys.argv[1])
def edit(rel, old, new):
    p = root / rel; s = p.read_text()
    if s.count(old) != 1:
        sys.exit(f"  anchor not found exactly once in {rel}: {old[:60]!r}")
    p.write_text(s.replace(old, new)); print(f"  edited {rel}")
g = "ui/backend/routes/observability_destroy_guard.go"
edit(g, '\tif !guarded {\n\t\treturn ""\n\t}\n',
        '\tif !guarded {\n\t\treturn ""\n\t}\n'
        '\tif msg := customerDBDestroyBlocked(tool, toolName); msg != "" { // runshore-g6-backend\n\t\treturn msg\n\t}\n')
edit(g, '\tif !guarded {\n\t\treturn destroyCmd, ""\n\t}\n',
        '\tif !guarded {\n\t\treturn destroyCmd, ""\n\t}\n'
        '\tif msg := customerDBDestroyBlocked(tool, toolName); msg != "" { // runshore-g6-backend\n\t\treturn "", msg\n\t}\n')
edit("ui/backend/routes/admin_credentials.go",
     '\tcase "NEW_RELIC_LICENSE_KEY":\n\t\tif len(value) < 20 {',
     '\tcase "NEW_RELIC_INSERT_KEY": // runshore-nr-insert-key-type\n'
     '\t\tif strings.HasPrefix(strings.TrimSpace(value), "NRAK-") {\n'
     '\t\t\treturn false, "this is a New Relic User API key (NRAK-); this field needs an insert key (NRII-): one.newrelic.com -> API keys -> Insights insert keys"\n'
     '\t\t}\n'
     '\tcase "NEW_RELIC_LICENSE_KEY":\n\t\tif len(value) < 20 {')
s = "observability/newrelic/registration/remote/sybase/customer_db.sh"
edit(s, 'show "kubectl rollout restart + status deployment/$DEP --timeout=180s"\n',
        '# runshore-nr-sybase-check-lines: collector lines go out as CHECK FAIL lines, secrets masked\n'
        'nr_redact() { sed -E \'s/(password|passwd|PASSWORD|[Kk]ey|KEY)([=:" ]+)[^ ,"]*/\\1\\2***/g; s/NR(II|AK)-[A-Za-z0-9_-]+/NR\\1-***/g; s/[A-Fa-f0-9]{32,}/***/g\'; }\n'
        'show "kubectl rollout restart + status deployment/$DEP --timeout=180s"\n')
edit(s, 'K logs -n "$NR_NS" "deployment/$DEP" --tail=10 2>/dev/null | sed \'s/^/    /\'; finish; }',
        'K logs -n "$NR_NS" "deployment/$DEP" --tail=10 2>/dev/null | nr_redact | sed \'s/^/CHECK FAIL nri-db: /\'; finish; }')
edit(s, '  printf \'%s\\n\' "$BAD" | sed -E \'s/(password|PASSWORD)[=:][^ ,]*/\\1=***/g; s/^/    /\'\n',
        '  printf \'%s\\n\' "$BAD" | nr_redact | sed \'s/^/CHECK FAIL nri-db: /\'\n')
PY

echo "+ write ui/backend/routes/observability_destroy_customer.go"
cat > "$REPO/ui/backend/routes/observability_destroy_customer.go" <<'GO'
package routes

// runshore-g6-backend (guardrail G6): observability tools belong to the platform. DESTROY of a tool
// is refused, on every scope, while any customer database is registered with it -- the same rule
// the page applies (frontend toolUsers.js). The list cannot be read -> refused, never guessed.

import (
	"fmt"
	"sort"
	"strings"
)

// guardCustomerDBUsers returns the customer databases registered with tool. Replaceable in tests.
var guardCustomerDBUsers = func(tool string) ([]string, error) {
	root, err := customerDBRoot()
	if err != nil {
		return nil, err
	}
	customerDBMu.Lock()
	list, err := loadCustomerDBs(root)
	customerDBMu.Unlock()
	if err != nil {
		return nil, err
	}
	var names []string
	for _, rec := range list {
		if !isDemoDBName(rec.Name) && customerDBRegisteredWith(rec, tool) {
			names = append(names, rec.Name)
		}
	}
	sort.Strings(names)
	return names, nil
}

// customerDBDestroyBlocked returns "" when no customer database uses tool, otherwise the message.
func customerDBDestroyBlocked(tool, toolName string) string {
	users, err := guardCustomerDBUsers(tool)
	if err != nil {
		return fmt.Sprintf("[BLOCKED] Could not read the customer databases, so %s was not destroyed.\n"+
			"Nothing was changed.\nNext: try again.\nSTATUS: ERROR\n", toolName)
	}
	if len(users) == 0 {
		return ""
	}
	return fmt.Sprintf(
		"[BLOCKED] %s still collects from customer databases: %s.\n"+
			"Tools belong to the platform (guardrail G6): unregister those databases first.\n"+
			"Nothing was changed.\n"+
			"Next: Customer -> Databases -> the row's P/N/S squares -> untick %s -> Apply, then DESTROY %s again.\n"+
			"STATUS: ERROR\n",
		toolName, strings.Join(users, ", "), toolName, toolName)
}
GO
echo "+ write ui/backend/routes/observability_destroy_customer_test.go"
cat > "$REPO/ui/backend/routes/observability_destroy_customer_test.go" <<'GO'
package routes

import (
	"errors"
	"os"
	"strings"
	"testing"
)

var guardCustomerDBUsersReal = guardCustomerDBUsers

// TestMain: no customer database uses any tool unless a test says so, so no test reads the real
// repository's customer list.
func TestMain(m *testing.M) {
	guardCustomerDBUsers = func(string) ([]string, error) { return nil, nil }
	os.Exit(m.Run())
}

func TestDestroyRefusedWhileCustomerDBRegistered(t *testing.T) {
	old, oldD, oldK := guardCustomerDBUsers, guardDiscoverDocker, guardDiscoverKubernetes
	defer func() { guardCustomerDBUsers, guardDiscoverDocker, guardDiscoverKubernetes = old, oldD, oldK }()
	guardDiscoverDocker = fakeDiscover(nil)
	guardDiscoverKubernetes = fakeDiscover(nil)
	guardCustomerDBUsers = func(tool string) ([]string, error) {
		if tool == "splunk" {
			return []string{"spring-ase", "wordpress-mysql"}, nil
		}
		return nil, nil
	}
	for _, scope := range []string{"docker", "kubernetes", "aws"} {
		msg := observabilityDestroyBlocked("splunk", scope)
		if !strings.Contains(msg, "[BLOCKED]") || !strings.Contains(msg, "spring-ase, wordpress-mysql") {
			t.Errorf("%s: %q", scope, msg)
		}
		if cmd, blocked := observabilityDestroyCommand("splunk", scope, "destroy"); cmd != "" || blocked == "" {
			t.Errorf("%s command: %q %q", scope, cmd, blocked)
		}
	}
	if msg := observabilityDestroyBlocked("pmm", "docker"); msg != "" {
		t.Errorf("pmm has no customer users: %q", msg)
	}
	guardCustomerDBUsers = func(string) ([]string, error) { return nil, errors.New("unreadable") }
	if msg := observabilityDestroyBlocked("pmm", "docker"); !strings.Contains(msg, "Could not read") {
		t.Errorf("unreadable list must refuse: %q", msg)
	}
}

func TestGuardCustomerDBUsersReadsTheStore(t *testing.T) {
	r, _ := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	users, err := guardCustomerDBUsersReal("pmm")
	if err != nil || len(users) != 0 {
		t.Errorf("an unregistered database is not a user: %v %v", users, err)
	}
}

func TestInsertKeyRefusesUserAPIKey(t *testing.T) {
	if ok, reason := validateSingle("NEW_RELIC_INSERT_KEY", "NRAK-"+strings.Repeat("A", 27)); ok || !strings.Contains(reason, "NRII-") {
		t.Errorf("NRAK- accepted: %v %q", ok, reason)
	}
}
GO

step "3. Checks"
run bash -n "$REPO/observability/newrelic/registration/remote/sybase/customer_db.sh"
cd "$REPO/ui/backend"
echo "+ gofmt -l routes/observability_destroy_guard.go routes/admin_credentials.go routes/observability_destroy_customer.go routes/observability_destroy_customer_test.go"
BAD="$(gofmt -l routes/observability_destroy_guard.go routes/admin_credentials.go routes/observability_destroy_customer.go routes/observability_destroy_customer_test.go)"
[ -z "$BAD" ] || { echo "  not gofmt-formatted: $BAD"; exit 1; }; echo "  formatted"
run go vet ./routes/
run go test -count=1 -run 'Destroy|Guard|InsertKey|Credential|Admin|CustomerDB|Collector|MonitorAll' ./routes/
cd "$REPO/ui/frontend"
echo "+ npm run build"; npm run build 2>&1 | tail -3
OK=1
echo; echo "RESULT: installed and checked."

step "4. Item 2: remove the leftover collector customer-spring-sybase-nridb (namespace newrelic)"
echo "+ kubectl -n newrelic get deploy,secret,configmap -o name | grep customer-spring-sybase-nridb"
OLD="$(kubectl -n newrelic get deploy,secret,configmap -o name 2>/dev/null | grep 'customer-spring-sybase-nridb' || true)"
if [ -z "$OLD" ]; then
  echo "  nothing left: already clean"
else
  printf '  %s\n' $OLD
  echo "  (spring-ase's own collector customer-spring-ase-nridb is not touched)"
  if ask "Delete the objects listed above?"; then
    for o in $OLD; do run kubectl -n newrelic delete "$o" --wait=false; done
  else
    echo "  skipped"
  fi
fi

step "5. Next"
echo "  Rebuild + restart RunShore (backend is compiled): limactl stop runshore-linux, then"
echo "  bash scripts/runtime/manage-stack.sh full"
echo "  Admin: paste an NRII- insert key in NEW_RELIC_INSERT_KEY, then re-Register spring-ase with New Relic."
