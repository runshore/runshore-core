#!/usr/bin/env python3
"""
menu.py

Parent menu for the platform: start/stop/status via start_stack.py,
plus quick access to cloud-cleanliness checks and teardown across
AWS/Azure/GCP -- built specifically because leftover cloud
infrastructure left running between sessions has genuinely cost real
money on this project (confirmed: a leftover EKS cluster was found
still running and billing after a full day's work had moved on to a
different cloud entirely).

Usage:
    python3 tools/menu.py

Safe to run from anywhere -- the real repo root is detected by
walking up from this script's own location.
"""

import subprocess
import sys
from pathlib import Path

GREEN = "\033[92m"
YELLOW = "\033[93m"
RED = "\033[91m"
CYAN = "\033[96m"
RESET = "\033[0m"


def find_repo_root():
    here = Path(__file__).resolve().parent
    for candidate in [here] + list(here.parents):
        if (candidate / "scripts" / "runtime" / "manage-stack.sh").exists() and (candidate / "ui" / "frontend").exists():
            return candidate
    return None


def run_script(script_path, args=None, description=""):
    """Runs a script relative to the repo root, streaming its output
    directly -- these are all long-running, interactively-relevant
    operations (cloud API calls, teardown), not something to capture
    and parse."""
    args = args or []
    if not script_path.exists():
        print(f"{RED}[ERROR]{RESET} Script not found: {script_path}")
        return False

    print(f"\n{CYAN}--- {description or script_path.name} ---{RESET}\n")
    result = subprocess.run(["bash", str(script_path), *args])
    return result.returncode == 0


def run_python(script_path, args=None, description=""):
    args = args or []
    if not script_path.exists():
        print(f"{RED}[ERROR]{RESET} Script not found: {script_path}")
        return False

    print(f"\n{CYAN}--- {description or script_path.name} ---{RESET}\n")
    result = subprocess.run(["python3", str(script_path), *args])
    return result.returncode == 0


def pause():
    input(f"\n{YELLOW}Press Enter to return to the menu...{RESET}")


def platform_menu(repo_root):
    start_stack = repo_root / "tools" / "start_stack.py"
    while True:
        print(f"\n{CYAN}=== PLATFORM (Docker / Minikube / Proxy / Frontend / Go) ==={RESET}")
        print("  1) Status")
        print("  2) Start (dev)")
        print("  3) Start (live)")
        print("  4) Stop")
        print("  5) Reset (dev)")
        print("  0) Back to main menu")
        choice = input("Choose: ").strip()

        if choice == "1":
            run_python(start_stack, ["status"])
            pause()
        elif choice == "2":
            run_python(start_stack, ["start", "dev"])
            pause()
        elif choice == "3":
            run_python(start_stack, ["start", "live"])
            pause()
        elif choice == "4":
            run_python(start_stack, ["stop"])
            pause()
        elif choice == "5":
            run_python(start_stack, ["reset", "dev"])
            pause()
        elif choice == "0":
            return
        else:
            print(f"{RED}Invalid choice.{RESET}")


def confirm_and_destroy(repo_root, name, path):
    confirm = input(
        f"{RED}Really destroy {name} infrastructure? Type 'yes' to confirm: {RESET}"
    ).strip().lower()
    if confirm == "yes":
        run_script(path, ["infrastructure"], description=f"Destroying {name} infrastructure")
    else:
        print("Cancelled.")


def run_check_with_destroy_offer(repo_root, name, check_path, destroy_path):
    """
    Runs a check_*_clean.sh script and, if it exits non-zero (the
    conventional "a problem was found" signal), immediately offers to
    run the matching destroy script right here -- instead of forcing
    a trip back to the main menu and into a separate destroy submenu.
    Relies on exit code as the primary signal, since that's the
    conventional contract for this kind of script; confirmed directly
    for check_aws_clean.sh this session (prints a clear "IS CLEAN"
    message and is expected to exit 0 when nothing is found). Not
    independently re-verified for check_azure_clean.sh/check_gcp_clean.sh
    -- if either of those scripts doesn't follow the same non-zero-on-
    found convention, this offer may not trigger correctly for them.
    """
    print(f"\n{CYAN}--- Checking {name} ---{RESET}\n")
    result = subprocess.run(["bash", str(check_path)])

    if result.returncode != 0:
        print(f"\n{YELLOW}[INFO] {name} check exited non-zero -- resources may still be present.{RESET}")
        offer = input(
            f"Destroy {name} infrastructure now? (y/N): "
        ).strip().lower()
        if offer == "y":
            confirm_and_destroy(repo_root, name, destroy_path)
    else:
        print(f"\n{GREEN}[OK] {name} appears clean.{RESET}")


def cloud_check_menu(repo_root):
    checks = {
        "1": ("AWS",
              repo_root / "support" / "check_aws_clean.sh",
              repo_root / "tools" / "orchestrator_aws_destroy.sh"),
        "2": ("Azure",
              repo_root / "support" / "check_azure_clean.sh",
              repo_root / "tools" / "orchestrator_azure_destroy.sh"),
        "3": ("GCP",
              repo_root / "support" / "check_gcp_clean.sh",
              repo_root / "tools" / "orchestrator_gcp_destroy.sh"),
    }
    while True:
        print(f"\n{CYAN}=== CHECK CLOUD CLEANLINESS ==={RESET}")
        print(f"{YELLOW}If resources are found, you'll be offered a direct destroy option.{RESET}")
        for key, (name, _, _) in checks.items():
            print(f"  {key}) {name}")
        print("  4) Check ALL THREE")
        print("  0) Back to main menu")
        choice = input("Choose: ").strip()

        if choice in checks:
            name, check_path, destroy_path = checks[choice]
            run_check_with_destroy_offer(repo_root, name, check_path, destroy_path)
            pause()
        elif choice == "4":
            for name, check_path, destroy_path in checks.values():
                run_check_with_destroy_offer(repo_root, name, check_path, destroy_path)
            pause()
        elif choice == "0":
            return
        else:
            print(f"{RED}Invalid choice.{RESET}")


def cloud_destroy_menu(repo_root):
    destroys = {
        "1": ("AWS", repo_root / "tools" / "orchestrator_aws_destroy.sh"),
        "2": ("Azure", repo_root / "tools" / "orchestrator_azure_destroy.sh"),
        "3": ("GCP", repo_root / "tools" / "orchestrator_gcp_destroy.sh"),
    }
    while True:
        print(f"\n{CYAN}=== DESTROY CLOUD INFRASTRUCTURE ==={RESET}")
        print(f"{YELLOW}This tears down real, billable infrastructure. Confirm before each run.{RESET}")
        for key, (name, _) in destroys.items():
            print(f"  {key}) {name}")
        print("  0) Back to main menu")
        choice = input("Choose: ").strip()

        if choice in destroys:
            name, path = destroys[choice]
            confirm_and_destroy(repo_root, name, path)
            pause()
        elif choice == "0":
            return
        else:
            print(f"{RED}Invalid choice.{RESET}")


def main():
    repo_root = find_repo_root()
    if repo_root is None:
        print(f"{RED}[ERROR]{RESET} Could not find the repo root. "
              f"Is this script inside the repo?")
        sys.exit(1)

    print(f"{GREEN}[INFO] Repo root: {repo_root}{RESET}")

    while True:
        print(f"\n{GREEN}{'=' * 50}")
        print(" PLATFORM ORCHESTRATION MENU")
        print(f"{'=' * 50}{RESET}")
        print("  1) Platform (start/stop/status)")
        print("  2) Check cloud cleanliness (AWS/Azure/GCP)")
        print("  3) Destroy cloud infrastructure (AWS/Azure/GCP)")
        print("  0) Exit")
        choice = input("Choose: ").strip()

        if choice == "1":
            platform_menu(repo_root)
        elif choice == "2":
            cloud_check_menu(repo_root)
        elif choice == "3":
            cloud_destroy_menu(repo_root)
        elif choice == "0":
            print("Bye.")
            sys.exit(0)
        else:
            print(f"{RED}Invalid choice.{RESET}")


if __name__ == "__main__":
    main()
