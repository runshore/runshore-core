#!/usr/bin/env bash
# observability/pmm/lib/ensure_token_test.sh  (dbplat-pmm-token)
# Tests ensure_token.sh against a stand-in PMM API (fake kubectl/docker/curl in a
# temp folder). Touches no real PMM and not your ADMIN values.
#   bash observability/pmm/lib/ensure_token_test.sh <repo>
set -u
ROOT="$(cd "${1:-.}" && pwd)"
B="$(mktemp -d "${TMPDIR:-/tmp}/pmmtok.XXXXXX")"; trap 'rm -rf "$B"' EXIT
mkdir -p "$B/bin" "$B/bin3" "$B/state" "$B/repo/observability/lib" "$B/repo/observability/pmm/lib"
cp "$ROOT/observability/lib/credential_checks.sh" "$B/repo/observability/lib/"
cp "$ROOT/observability/pmm/lib/ensure_token.sh" "$B/repo/observability/pmm/lib/"
cat > "$B/bin/kubectl" <<'K'
#!/usr/bin/env bash
case " $* " in
  *" get secret pmm-secret "*) printf %s "${FAKE_PW-goodpw}" | base64 ;;
  *" exec "*) while [ "$1" != "--" ]; do shift; done; shift; exec "$@" ;;
esac
K
cat > "$B/bin/curl" <<'C'
#!/usr/bin/env python3
# fake PMM/Grafana API. state in $FAKE_STATE
import sys, os, json, base64
st = os.environ["FAKE_STATE"]; f = os.path.join(st, "db.json")
db = json.load(open(f)) if os.path.exists(f) else {"sas": [], "tokens": []}
a = sys.argv[1:]; user = bearer = data = None; method = "GET"; wcode = False; url = ""
i = 0
while i < len(a):
    x = a[i]
    if x == "-u": user = a[i+1]; i += 1
    elif x == "-H":
        if a[i+1].startswith("Authorization: Bearer "): bearer = a[i+1][22:]
        i += 1
    elif x == "-X": method = a[i+1]; i += 1
    elif x == "-d": data = a[i+1]; i += 1
    elif x == "-w": wcode = True; i += 1
    elif x in ("-o", "-m", "--max-time"): i += 1
    elif not x.startswith("-"): url = x
    i += 1
open(os.path.join(st, "calls"), "a").write(f"{method} {url.split('8443')[-1]} {'basic' if user else 'bearer' if bearer else '-'} argv_has_secret={any('goodpw' in y for y in a if not y.startswith('admin:'))}\n")
def out(code, body=None):
    json.dump(db, open(f, "w"))
    if wcode: sys.stdout.write(str(code))
    elif body is not None: sys.stdout.write(json.dumps(body))
    sys.exit(0)
if "8443" not in url or os.environ.get("FAKE_DOWN"): out("000")
okauth = user == "admin:" + os.environ.get("REAL_PW", "goodpw")
path = url.split("8443", 1)[1]
if path.startswith("/v1/server/version"):
    if bearer: out(200 if bearer in db["tokens"] or bearer == os.environ.get("PRESET_GOOD") else 401)
    out(200 if okauth else 401)
if not okauth: out(401, {"message": "invalid username or password"})
if path.startswith("/graph/api/serviceaccounts/search"):
    q = path.split("query=")[1]
    out(200, {"totalCount": 1, "serviceAccounts": [s for s in db["sas"] if q in s["name"]]})
if path == "/graph/api/serviceaccounts" and method == "POST":
    d = json.loads(data); s = {"id": len(db["sas"]) + 7, "name": d["name"], "role": d["role"]}; db["sas"].append(s); out(201, s)
if path.endswith("/tokens") and method == "POST":
    k = "glsa_" + base64.b16encode(os.urandom(12)).decode(); db["tokens"].append(k); out(200, {"id": 1, "name": json.loads(data)["name"], "key": k})
out(404, {})
C
chmod +x "$B/bin/"*
cd "$B"
export PATH="$B/bin:$PATH" FAKE_STATE="$B/state" ROOT_DIR="$B/repo" PMM_SECRETS_FILE="$B/secrets.env" SCOPE=kubernetes
E="$B/repo/observability/pmm/lib/ensure_token.sh"
pass=0; fail=0
ok(){ if eval "$2"; then echo "  [PASS] $1"; pass=$((pass+1)); else echo "  [FAIL] $1"; echo "$out" | sed 's/^/     | /'; fail=$((fail+1)); fi; }
tokline(){ grep -c '^PMM_SERVER_TOKEN=' secrets.env 2>/dev/null; }
reset(){ rm -f state/* secrets.env; printf 'SPLUNK_PASSWORD=x\nOTHER=1\n' > secrets.env; chmod 600 secrets.env; }
echo "1) no token in ADMIN"; reset
out="$(bash $E 2>&1)"; ok "makes and saves one" "grep -q 'saved in ADMIN' <<<\"\$out\" && [ \$(tokline) = 1 ]"
ok "creates SA dbplat-platform" "grep -q 'Created PMM service account dbplat-platform' <<<\"\$out\""
ok "other ADMIN values kept" "grep -q '^SPLUNK_PASSWORD=x' secrets.env && grep -q '^OTHER=1' secrets.env"
ok "file stays private (600)" "[ \"\$(ls -l secrets.env | cut -c1-10)\" = -rw------- ]"
ok "token never printed" "! grep -q glsa_ <<<\"\$out\""
ok "password never on a command line outside -u" "! grep -q 'argv_has_secret=True' state/calls"
T1="$(sed -n 's/^PMM_SERVER_TOKEN=//p' secrets.env)"
echo "2) run again (token accepted)"
out="$(bash $E 2>&1)"; ok "kept, nothing new" "grep -q 'accepted -- kept' <<<\"\$out\" && [ \"\$(sed -n 's/^PMM_SERVER_TOKEN=//p' secrets.env)\" = '$T1' ]"
echo "3) PMM reinstalled: token rejected, service account still there"
printf 'PMM_SERVER_TOKEN="glsa_old"\nPMM_SERVER_TOKEN=glsa_old2\n' >> secrets.env; grep -v "^PMM_SERVER_TOKEN=$T1" secrets.env > secrets.tmp; mv secrets.tmp secrets.env; chmod 600 secrets.env
out="$(bash $E 2>&1)"; ok "says rejected, makes new" "grep -q 'rejects the token' <<<\"\$out\" && grep -q 'saved in ADMIN' <<<\"\$out\""
ok "reuses the service account" "grep -q 'exists (id' <<<\"\$out\""
ok "exactly one token line, a new one" "[ \$(tokline) = 1 ] && ! grep -q glsa_old secrets.env"
echo "4) a good token made by hand"; reset; printf 'PMM_SERVER_TOKEN=glsa_byhand\n' >> secrets.env
out="$(PRESET_GOOD=glsa_byhand bash $E 2>&1)"; ok "left alone" "grep -q 'accepted -- kept' <<<\"\$out\" && grep -q '^PMM_SERVER_TOKEN=glsa_byhand' secrets.env"
echo "5) PMM unreachable"; reset; printf 'PMM_SERVER_TOKEN=glsa_x\n' >> secrets.env
out="$(FAKE_DOWN=1 bash $E 2>&1; echo rc=$?)"; ok "token kept, exit 0" "grep -q 'Could not check' <<<\"\$out\" && grep -q rc=0 <<<\"\$out\" && grep -q '^PMM_SERVER_TOKEN=glsa_x' secrets.env"
echo "6) admin password wrong"; reset
out="$(REAL_PW=other bash $E 2>&1; echo rc=$?)"; ok "warns, saves nothing, exit 0" "grep -q 'WARN' <<<\"\$out\" && grep -q rc=0 <<<\"\$out\" && [ \$(tokline) = 0 ]"
echo "7) no admin password"; reset
out="$(FAKE_PW= bash $E 2>&1; echo rc=$?)"; ok "warns, exit 0" "grep -q 'password not found' <<<\"\$out\" && grep -q rc=0 <<<\"\$out\""
echo "8) Docker scope"; reset
cat > bin3/docker <<'D'
#!/usr/bin/env bash
case "$1" in ps) echo "pmm-server percona/pmm-server:3";; exec) shift; [ "$1" = -i ] && shift; shift; exec "$@";; esac
D
chmod +x bin3/docker
out="$(PATH="$B/bin3:$PATH" SCOPE=docker REAL_PW=admin bash $E 2>&1)"; ok "fresh container: token made with default admin password" "grep -q 'saved in ADMIN' <<<\"\$out\""
echo "  == $pass passed, $fail failed =="
[ "$fail" = 0 ]
