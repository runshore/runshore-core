#!/usr/bin/env python3
"""setup-django-postgres.py -- Django demo app on the RunShore PostgreSQL (local minikube scope).

Same steps as setup-django-postgres.sh. Safe to run again: it only creates what is missing,
then makes sure the database link and the app are running.

  database  role + database "django" in the RunShore cluster (namespace postgres, platform-postgres)
  link      127.0.0.1:5433 -> svc/platform-postgres-rw:5432, kept up by platform/lib/keep_forwarding.sh
            (5432 is your Homebrew PostgreSQL; -rw always points at the current primary)
  app       http://127.0.0.1:8001/admin/  (8000 is your httpd: not touched)

Passwords are made once, kept only in django/.env (mode 600) and never printed. PostgreSQL is sent
a SCRAM hash, not the password, so pgaudit's role logging (Splunk) never sees the password.
Stop with: bash ../runshore_apps.sh stop django
"""

import base64, datetime, hashlib, hmac, os, secrets, shutil, subprocess, sys, time, urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = Path(os.environ.get("REPO", HERE.parents[2]))
CTX = os.environ.get("KUBE_CONTEXT", "minikube")
NS = "postgres"
CLUSTER = "platform-postgres"
DB_PORT = 5433
APP_PORT = 8001
ENV = HERE / ".env"
PY = HERE / "venv" / "bin" / "python"
ST = Path.home() / ".runshore-apps"
ST.mkdir(exist_ok=True)
(Path.home() / "Downloads").mkdir(exist_ok=True)
OUT = (
    Path.home()
    / "Downloads"
    / f"setup-django-postgres_{datetime.datetime.now():%Y%m%d_%H%M%S}.txt"
)
report = []


class Stop(Exception):
    pass


def say(text=""):
    print(text, flush=True)
    report.append(text)


def run(cmd, show=None, **kw):
    """Show the command, run it, stop on failure."""
    say("+ " + (show or " ".join(map(str, cmd))))
    r = subprocess.run(list(map(str, cmd)), capture_output=True, text=True, **kw)
    for line in (r.stdout + r.stderr).splitlines():
        say("    " + line)
    if r.returncode != 0:
        raise Stop(f"command failed (exit {r.returncode})")
    return r.stdout


def quiet(cmd, **kw):
    return subprocess.run(list(map(str, cmd)), capture_output=True, text=True, **kw)


def listener(port):
    out = quiet(["lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN", "-t"]).stdout.split()
    return out[0] if out else ""


def cmdof(pid):
    return quiet(["ps", "-o", "command=", "-p", pid]).stdout.strip()


def envget(key):
    for line in ENV.read_text().splitlines():
        if line.startswith(key + "="):
            return line.split("=", 1)[1]
    return ""


def psql_pg(primary, sql, *args):
    """psql as postgres inside the primary pod; SQL on stdin."""
    return quiet(
        [
            "kubectl",
            "--context",
            CTX,
            "exec",
            "-i",
            "-n",
            NS,
            primary,
            "-c",
            "postgres",
            "--",
            "psql",
            "-U",
            "postgres",
            "-v",
            "ON_ERROR_STOP=1",
            "-qAt",
            *args,
        ],
        input=sql,
    )


def scram(password):
    salt = os.urandom(16)
    salted = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, 4096)
    ck = hmac.new(salted, b"Client Key", "sha256").digest()
    sk = hmac.new(salted, b"Server Key", "sha256").digest()
    b = lambda x: base64.b64encode(x).decode()
    return "SCRAM-SHA-256$4096:%s$%s:%s" % (
        b(salt),
        b(hashlib.sha256(ck).digest()),
        b(sk),
    )


def background(cmd, log, pidfile, cwd=None, show=None):
    say(
        "+ "
        + (show or " ".join(map(str, cmd)))
        + "   (in the background, log "
        + str(log)
        + ")"
    )
    p = subprocess.Popen(
        list(map(str, cmd)),
        cwd=cwd,
        stdin=subprocess.DEVNULL,
        stdout=open(log, "ab"),
        stderr=subprocess.STDOUT,
        start_new_session=True,
    )
    pidfile.write_text(str(p.pid))


def wait_for(port, seconds=15):
    for _ in range(seconds * 2):
        if listener(port):
            return True
        time.sleep(0.5)
    return False


SETTINGS_BLOCK = """
# --- RunShore: PostgreSQL (added by setup-django-postgres; passwords come from .env) ---
import os as _os
for _line in (BASE_DIR / ".env").read_text().splitlines():
    if "=" in _line and not _line.startswith("#"):
        _k, _v = _line.split("=", 1)
        _os.environ.setdefault(_k.strip(), _v.strip())
SECRET_KEY = _os.environ["DJANGO_SECRET_KEY"]
DATABASES = {"default": {"ENGINE": "django.db.backends.postgresql", "NAME": "django", "USER": "django",
                         "PASSWORD": _os.environ["DJANGO_DB_PASSWORD"], "HOST": "127.0.0.1", "PORT": "%d"}}
""" % DB_PORT


def main():
    say(
        f"== Django on RunShore PostgreSQL == {datetime.datetime.now():%Y-%m-%d %H:%M:%S}   folder: {HERE}"
    )

    say()
    say("[1/6] RunShore PostgreSQL primary")
    say(
        f"+ kubectl --context {CTX} get pod -n {NS} -l cnpg.io/cluster={CLUSTER},role=primary"
    )
    primary = quiet(
        [
            "kubectl",
            "--context",
            CTX,
            "get",
            "pod",
            "-n",
            NS,
            "-l",
            f"cnpg.io/cluster={CLUSTER},role=primary",
            "-o",
            "jsonpath={.items[0].metadata.name}",
        ]
    ).stdout.strip()
    if not primary:
        raise Stop(
            "PostgreSQL is not deployed. DEPLOY PostgreSQL in the UI, then run this again."
        )
    say(f"  [OK] primary: {primary}")

    say()
    say(f"[2/6] Python environment (venv in {HERE / 'venv'})")
    if not PY.exists():
        run([sys.executable, "-m", "venv", HERE / "venv"])
    if quiet([PY, "-c", "import django, psycopg"]).returncode == 0:
        say("  [OK] django and psycopg already installed")
    else:
        run(
            [
                HERE / "venv/bin/pip",
                "install",
                "-q",
                "--disable-pip-version-check",
                "django",
                "psycopg[binary]",
            ]
        )

    say()
    say(f"[3/6] Passwords ({ENV}, mode 600, values not shown)")
    if ENV.exists():
        say(f"  [OK] reusing {ENV}")
    else:
        ENV.write_text(
            "".join(
                f"{k}={secrets.token_urlsafe(32)}\n"
                for k in (
                    "DJANGO_DB_PASSWORD",
                    "DJANGO_ADMIN_PASSWORD",
                    "DJANGO_SECRET_KEY",
                )
            )
        )
        say("  [OK] new passwords made")
    ENV.chmod(0o600)

    say()
    say(
        "[4/6] Role and database 'django' (SQL sent through stdin; only a SCRAM hash leaves this Mac)"
    )
    say(
        f"+ kubectl exec -i -n {NS} {primary} -c postgres -- psql -U postgres   (CREATE ROLE/DATABASE if missing, set password)"
    )
    sql = (
        "SELECT 'CREATE ROLE django LOGIN' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'django')\\gexec\n"
        f"ALTER ROLE django LOGIN PASSWORD '{scram(envget('DJANGO_DB_PASSWORD'))}';\n"
        "SELECT 'CREATE DATABASE django OWNER django' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'django')\\gexec\n"
    )
    r = psql_pg(primary, sql)
    if r.returncode != 0:
        say("    " + r.stderr.strip())
        raise Stop("PostgreSQL did not accept the SQL")
    say("  [OK] role and database ready")

    say()
    say("[5/6] Django project 'core'")
    if (HERE / "manage.py").exists():
        say("  [OK] project already exists")
    else:
        core = HERE / "core"
        if core.is_dir() and not any(core.iterdir()):
            core.rmdir()  # an empty core/ folder would block startproject
        run([HERE / "venv/bin/django-admin", "startproject", "core", HERE])
    settings = HERE / "core" / "settings.py"
    if "RunShore: PostgreSQL" in settings.read_text():
        say("  [OK] settings already point at RunShore PostgreSQL")
    else:
        say("+ append the RunShore PostgreSQL block to core/settings.py")
        with settings.open("a") as f:
            f.write(SETTINGS_BLOCK)

    say()
    say("[6/6] Database link, tables, admin user, app")
    pid = listener(DB_PORT)
    if pid and f"{DB_PORT}:5432" in cmdof(pid) and "port-forward" in cmdof(pid):
        say(f"  [OK] link 127.0.0.1:{DB_PORT} already open (PID {pid})")
    elif pid:
        raise Stop(
            f"port {DB_PORT} is used by something else (PID {pid}: {cmdof(pid)[:60]}) -- left alone"
        )
    else:
        background(
            [
                "bash",
                REPO / "platform/lib/keep_forwarding.sh",
                "kubectl",
                "--context",
                CTX,
                "port-forward",
                "-n",
                NS,
                f"svc/{CLUSTER}-rw",
                f"{DB_PORT}:5432",
                "--address",
                "127.0.0.1",
            ],
            ST / "django-db-forward.log",
            ST / "django-db-forward.pid",
        )
        if not wait_for(DB_PORT):
            raise Stop("link did not open -- see " + str(ST / "django-db-forward.log"))
        say("  [OK] link open")
    run(
        [PY, "manage.py", "migrate", "--noinput"],
        show="python manage.py migrate --noinput",
        cwd=HERE,
    )
    admins = psql_pg(
        primary,
        "SELECT count(*) FROM auth_user WHERE username = 'admin';",
        "-d",
        "django",
    )
    if admins.stdout.strip() == "1":
        say("  [OK] admin user already exists")
    else:
        run(
            [
                PY,
                "manage.py",
                "createsuperuser",
                "--noinput",
                "--username",
                "admin",
                "--email",
                "admin@example.com",
            ],
            show="python manage.py createsuperuser --noinput --username admin   (password from .env)",
            cwd=HERE,
            env={
                **os.environ,
                "DJANGO_SUPERUSER_PASSWORD": envget("DJANGO_ADMIN_PASSWORD"),
            },
        )
    pid = listener(APP_PORT)
    if pid and "manage.py runserver" in cmdof(pid):
        say(f"  [OK] app already running on {APP_PORT} (PID {pid})")
    elif pid:
        raise Stop(
            f"port {APP_PORT} is used by something else (PID {pid}) -- left alone"
        )
    else:
        background(
            [PY, "manage.py", "runserver", f"127.0.0.1:{APP_PORT}", "--noreload"],
            ST / "django-app.log",
            ST / "django-app.pid",
            cwd=HERE,
            show=f"python manage.py runserver 127.0.0.1:{APP_PORT} --noreload",
        )
        wait_for(APP_PORT)
    try:
        code = urllib.request.urlopen(
            f"http://127.0.0.1:{APP_PORT}/admin/login/", timeout=5
        ).status
    except Exception as e:
        code = getattr(e, "code", 0)
    if code != 200:
        raise Stop(f"app answers HTTP {code} -- see {ST / 'django-app.log'}")
    n = psql_pg(
        primary,
        "SELECT count(*) FROM pg_tables WHERE schemaname = 'public';",
        "-d",
        "django",
    ).stdout.strip()
    say(
        f"  [PASS] app answers HTTP 200; RunShore PostgreSQL database 'django' holds {n} Django tables"
    )
    say()
    say(
        f"  Open http://127.0.0.1:{APP_PORT}/admin/  user: admin  password: DJANGO_ADMIN_PASSWORD in {ENV}"
    )
    say(
        "  Proof of a real write: add a Group in the admin, then it appears in table auth_group."
    )


if __name__ == "__main__":
    rc = 0
    try:
        main()
    except Stop as e:
        say(f"  [STOP] {e}")
        rc = 1
    OUT.write_text("\n".join(report) + "\n")
    if (
        shutil.which("pbcopy")
        and quiet(["pbcopy"], input=OUT.read_text()).returncode == 0
    ):
        print(f"[OK] report copied to the clipboard ({OUT})")
    sys.exit(rc)
