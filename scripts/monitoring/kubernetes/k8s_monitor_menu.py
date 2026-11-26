#!/usr/bin/env python3
"""RunShore interactive, read-only Kubernetes monitor."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

SUPPORTED_SCOPES = {"kubernetes", "aws", "azure", "gcp"}

OPERATIONS = {
    "1": ("Live cluster overview", "watch"),
    "2": ("Kubernetes events", "events"),
    "3": ("Problem diagnostics", "problems"),
    "4": ("Pod logs", "logs"),
    "5": ("CPU and memory", "top"),
}

TIMEOUT = "8s"


def fail(message: str) -> None:
    print(f"\n[ERROR] {message}", file=sys.stderr)
    raise SystemExit(1)


def execute(command: list[str], capture: bool = False):
    return subprocess.run(
        command,
        text=True,
        capture_output=capture,
        env=os.environ.copy(),
    )


def resolve_context(kubectl: str, expected: str) -> str:
    result = execute(
        [kubectl, "config", "get-contexts", "-o", "name"],
        capture=True,
    )

    if result.returncode != 0:
        fail(f"Unable to read kubeconfig contexts: {result.stderr.strip()}")

    contexts = [
        line.strip()
        for line in result.stdout.splitlines()
        if line.strip()
    ]

    matches = [
        context
        for context in contexts
        if context == expected
        or context.endswith("/" + expected)
        or context.endswith("_" + expected)
    ]

    if not matches:
        fail(
            f"No Kubernetes context matches '{expected}'. "
            "Check cluster credentials and kubeconfig."
        )

    if len(matches) > 1:
        fail(
            f"Ambiguous Kubernetes context '{expected}': "
            + ", ".join(matches)
        )

    return matches[0]


def main() -> int:
    if len(sys.argv) != 2:
        fail("Usage: k8s_monitor_menu.py <kubernetes|aws|azure|gcp>")

    scope = sys.argv[1].lower().strip()

    if scope not in SUPPORTED_SCOPES:
        fail(f"Unsupported scope: {scope}")

    repo_root = Path(__file__).resolve().parents[3]

    scopes_file = repo_root / "shared/config/scopes.json"

    # Official reusable monitoring operations.
    watch_script = (
        repo_root
        / "platform/monitoring/kubernetes/k8s_watch.sh"
    )

    if not scopes_file.is_file():
        fail(f"Scope configuration not found: {scopes_file}")

    if not watch_script.is_file():
        fail(f"Monitoring operations script not found: {watch_script}")

    try:
        with scopes_file.open(encoding="utf-8") as handle:
            configuration = json.load(handle)
    except (OSError, json.JSONDecodeError) as error:
        fail(f"Unable to read scopes.json: {error}")

    scope_entry = configuration.get(scope)

    if not isinstance(scope_entry, dict):
        fail(f"Scope '{scope}' is not configured in scopes.json")

    expected_context = scope_entry.get("kube_context")

    if not expected_context:
        fail(f"No kube_context configured for scope '{scope}'")

    kubectl = shutil.which("kubectl")

    if not kubectl:
        fail("kubectl is not installed or is not available on PATH")

    os.environ.setdefault(
        "KUBECONFIG",
        str(Path.home() / ".kube/config"),
    )

    context = resolve_context(kubectl, expected_context)

    print("\033c", end="")
    print("=" * 62)
    print(" RUNSHORE | KUBERNETES MONITOR")
    print("=" * 62)
    print(f"Environment : {'local' if scope == 'kubernetes' else 'cloud'}")
    print(f"Scope       : {scope}")
    print(f"Context     : {context}")
    print("Access      : READ ONLY")
    print("-" * 62)

    connectivity = execute(
        [
            kubectl,
            "--context",
            context,
            "get",
            "--raw=/version",
            f"--request-timeout={TIMEOUT}",
        ],
        capture=True,
    )

    if connectivity.returncode != 0:
        fail(
            "Kubernetes API is unreachable: "
            + connectivity.stderr.strip()
        )

    print("[PASS] Kubernetes API connectivity verified.")

    while True:
        print("\nMONITORING MENU")
        print("-" * 40)
        print("1. Live cluster overview")
        print("2. Kubernetes events")
        print("3. Problem diagnostics")
        print("4. Pod logs")
        print("5. CPU and memory")
        print("6. Nodes and pods snapshot")
        print("0. Exit")

        try:
            choice = input("\nSelect option: ").strip()
        except (EOFError, KeyboardInterrupt):
            print("\nExiting monitor.")
            return 0

        if choice == "0":
            print("Exiting RunShore monitor.")
            return 0

        if choice == "6":
            print("\n========== NODES ==========")
            execute([
                kubectl, "--context", context,
                "get", "nodes", "-o", "wide",
            ])

            print("\n========== PODS ==========")
            execute([
                kubectl, "--context", context,
                "get", "pods", "-A", "-o", "wide",
            ])
            continue

        operation = OPERATIONS.get(choice)

        if not operation:
            print("[WARN] Invalid selection.")
            continue

        description, operation_name = operation

        print(f"\n[INFO] {description}")
        print(f"[INFO] Scope: {scope} | Context: {context}")
        print("[INFO] Press Ctrl-C to return to the menu.\n")

        try:
            result = execute([
                "/bin/bash",
                str(watch_script),
                scope,
                operation_name,
            ])

            if result.returncode != 0:
                print(
                    f"\n[WARN] Operation returned "
                    f"exit code {result.returncode}"
                )

        except KeyboardInterrupt:
            print("\n[INFO] Monitoring operation interrupted.")

        try:
            input("\nPress Return to continue...")
        except (EOFError, KeyboardInterrupt):
            return 0


if __name__ == "__main__":
    raise SystemExit(main())
