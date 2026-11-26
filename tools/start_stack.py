#!/usr/bin/env python3
"""
start_stack.py

Companion to the project's own manage-stack.sh, adding the two things
it doesn't handle: Docker and Minikube. Everything else (proxy,
frontend, Go backend) is delegated straight to manage-stack.sh itself
-- its own port-based detection, orphan-risk check, and
graceful-then-force shutdown are already correct and proven; this
script never reimplements them.

Usage:
    python3 tools/start_stack.py start [dev|live]
    python3 tools/start_stack.py stop
    python3 tools/start_stack.py status
    python3 tools/start_stack.py reset [dev|live]

Safe to run from anywhere -- the real repo root is detected by
walking up from this script's own location (looking for both
manage-stack.sh and ui/frontend as markers), not assumed to be this
script's own parent directory.
"""

import subprocess
import sys
import time
from pathlib import Path

GREEN = "\033[92m"
YELLOW = "\033[93m"
RED = "\033[91m"
RESET = "\033[0m"


def ok(msg):
    print(f"{GREEN}[OK]{RESET} {msg}")


def info(msg):
    print(f"{YELLOW}[INFO]{RESET} {msg}")


def error(msg):
    print(f"{RED}[ERROR]{RESET} {msg}")


def run(cmd, **kwargs):
    result = subprocess.run(cmd, capture_output=True, text=True, **kwargs)
    return result.returncode, result.stdout.strip(), result.stderr.strip()


def find_repo_root():
    here = Path(__file__).resolve().parent
    for candidate in [here] + list(here.parents):
        if (candidate / "scripts" / "runtime" / "manage-stack.sh").exists() and (candidate / "ui" / "frontend").exists():
            return candidate
    return None


def docker_status():
    rc, _, _ = run(["docker", "info"])
    return rc == 0


def minikube_status():
    import shutil
    if shutil.which("minikube") is None:
        return None  # not installed / not applicable
    rc, stdout, _ = run(["minikube", "status"])
    return rc == 0 and "Running" in stdout


def ensure_docker():
    print("\n[DEPENDENCY] Docker")

    if docker_status():
        ok("Docker is running")
        return True

    info("Docker not running -- starting Docker Desktop")
    subprocess.Popen(["open", "-a", "Docker"])

    info("Waiting for Docker daemon to become ready (up to 90s)...")
    waited = 0
    while waited < 90:
        if docker_status():
            ok("Docker daemon ready")
            return True
        time.sleep(3)
        waited += 3

    error("Docker did not become ready within 90s -- start it manually and re-run")
    return False


def ensure_minikube():
    print("\n[DEPENDENCY] Minikube")

    status = minikube_status()
    if status is None:
        error("minikube not found on PATH -- install it, or adjust this script "
              "if you're actually using Lima for local Kubernetes instead.")
        return False

    if status:
        ok("Minikube already running")
        return True

    info("Minikube not running -- starting it (this can take a couple of minutes)")
    rc, stdout, stderr = run(["minikube", "start"], timeout=300)
    if rc != 0:
        error(f"minikube start failed: {stderr or stdout}")
        return False

    ok("Minikube started")
    return True


def call_manage_stack(repo_root, args):
    """Runs manage-stack.sh with the given args, streaming its own
    output straight through rather than capturing it -- its
    status_check output is colored/formatted for direct reading."""
    manage_stack = repo_root / "scripts" / "runtime" / "manage-stack.sh"
    result = subprocess.run(["bash", str(manage_stack), *args], cwd=repo_root)
    return result.returncode == 0


def cmd_start(repo_root, mode):
    print("=" * 50)
    print(" PLATFORM START")
    print("=" * 50)

    results = {"Docker": ensure_docker()}
    results["Minikube"] = ensure_minikube() if results["Docker"] else False

    if results["Docker"] and results["Minikube"]:
        print(f"\n[DEPENDENCY] Proxy / Frontend / Go Backend (via manage-stack.sh)")
        results["Stack"] = call_manage_stack(repo_root, ["start", mode])
    else:
        results["Stack"] = False
        info("Skipping manage-stack.sh -- Docker/Minikube not both ready")

    return _summary(results)


def cmd_stop(repo_root):
    print("=" * 50)
    print(" PLATFORM STOP")
    print("=" * 50)
    # Deliberately does NOT stop Docker or Minikube -- long-lived local
    # infrastructure, not part of a per-session stop cycle. Only the
    # proxy/frontend/Go backend processes manage-stack.sh itself owns
    # get stopped here.
    print(f"\n[DEPENDENCY] Proxy / Frontend / Go Backend (via manage-stack.sh)")
    success = call_manage_stack(repo_root, ["stop"])
    return _summary({"Stack": success})


def cmd_status(repo_root):
    print("=" * 50)
    print(" PLATFORM STATUS")
    print("=" * 50)

    print("\n[DEPENDENCY] Docker")
    if docker_status():
        ok("Running")
    else:
        error("Not running")

    print("\n[DEPENDENCY] Minikube")
    mk = minikube_status()
    if mk is None:
        error("Not installed / not on PATH")
    elif mk:
        ok("Running")
    else:
        error("Not running")

    print(f"\n[DEPENDENCY] Proxy / Frontend / Go Backend (via manage-stack.sh)")
    call_manage_stack(repo_root, ["status"])
    return True


def cmd_reset(repo_root, mode):
    print("=" * 50)
    print(" PLATFORM RESET")
    print("=" * 50)
    # Real bug caught before shipping: _summary() used to call sys.exit()
    # directly, which meant this reset flow would exit right after
    # cmd_stop()'s own summary -- silently stopping the stack and never
    # reaching the cmd_start() call below at all. _summary() now returns
    # a bool instead of exiting, so both halves genuinely run.
    stop_ok = cmd_stop(repo_root)
    print()
    start_ok = cmd_start(repo_root, mode)
    return stop_ok and start_ok


def _summary(results):
    print("\n" + "=" * 50)
    print(" SUMMARY")
    print("=" * 50)

    all_ok = True
    for name, status in results.items():
        if status:
            ok(name)
        else:
            error(name)
            all_ok = False

    print()
    if all_ok:
        print(f"{GREEN}Done.{RESET}")
    else:
        print(f"{RED}One or more steps failed -- see errors above.{RESET}")
    return all_ok


def main():
    args = sys.argv[1:]
    command = args[0] if args else "status"
    mode = args[1] if len(args) > 1 else "dev"

    if command in ("start", "reset") and mode not in ("dev", "live"):
        error(f"Unknown mode: {mode} (expected 'dev' or 'live')")
        sys.exit(1)

    repo_root = find_repo_root()
    if repo_root is None:
        error(
            "Could not find the repo root (looked for a directory containing "
            "both manage-stack.sh and ui/frontend, walking up from this "
            "script's own location). Is this script inside the repo?"
        )
        sys.exit(1)

    info(f"Repo root: {repo_root}")

    if command == "start":
        success = cmd_start(repo_root, mode)
    elif command == "stop":
        success = cmd_stop(repo_root)
    elif command == "status":
        success = cmd_status(repo_root)
    elif command == "reset":
        success = cmd_reset(repo_root, mode)
    else:
        error(f"Unknown command: {command}")
        print("Usage: start_stack.py {start|stop|status|reset} [dev|live]")
        sys.exit(1)

    sys.exit(0 if success else 1)


if __name__ == "__main__":
    main()
