#!/usr/bin/env python3
"""
Checks every shell script under platform/cloud/ for the exact class of
off-by-one path-depth bug found and fixed three times this session
(deploy_eks.sh, destroy_aws_infrastructure.sh, destroy_eks.sh): a script
computes its own "repository root" via a relative cd from its own
location, but the relative path is wrong for its actual depth under the
platform/cloud/ migration -- landing at platform/, platform/cloud/, or
similar instead of the real repo root.

Does NOT execute any script -- only reads and statically resolves the
relative-path expression, then checks the REAL filesystem to see if the
resolved location actually looks like the repo root (contains
shared/env/platform.env, which every real repo root has).

Run from the repository root:
    python3 tools/check_cloud_script_depths.py
"""

import os
import re
import sys

REPO_ROOT = os.getcwd()
CLOUD_DIR = os.path.join(REPO_ROOT, "platform", "cloud")

# Matches the two real patterns seen this session:
#   A) cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../" && pwd
#   B) ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"   (SCRIPT_DIR
#      itself always resolves to dirname "${BASH_SOURCE[0]}" one line
#      earlier in every script seen this session)
PATTERN_A = re.compile(
    r'dirname\s+"\$\{BASH_SOURCE\[0\]\}"\)([./]+)"?\s*&&\s*pwd'
)
PATTERN_B = re.compile(
    r'\$\{SCRIPT_DIR\}([./]+)"?\s*&&\s*pwd'
)


def find_relpath(content):
    """Return the first relative-path expression found, or None."""
    m = PATTERN_A.search(content)
    if m:
        return m.group(1)
    m = PATTERN_B.search(content)
    if m:
        return m.group(1)
    return None


def check_file(filepath):
    with open(filepath, "r", errors="replace") as f:
        content = f.read()

    relpath = find_relpath(content)
    if relpath is None:
        return None  # doesn't compute a root this way -- not applicable

    script_dir = os.path.dirname(filepath)
    # relpath starts with "/" (e.g. "/../../../../../") since the regex
    # captures it directly after the closing paren -- os.path.join
    # would treat a leading "/" as an absolute-path override and
    # silently discard script_dir entirely. Strip it first; confirmed
    # by testing this against a known-correct reproduction and finding
    # it wrongly reported as failing before this fix.
    resolved = os.path.normpath(os.path.join(script_dir, relpath.lstrip("/")))

    marker = os.path.join(resolved, "shared", "env", "platform.env")
    ok = os.path.isfile(marker)

    return {
        "file": os.path.relpath(filepath, REPO_ROOT),
        "relpath": relpath,
        "resolved": os.path.relpath(resolved, REPO_ROOT) or ".",
        "ok": ok,
    }


def main():
    if not os.path.isdir(CLOUD_DIR):
        print(f"[ERROR] {CLOUD_DIR} not found -- run this from the repo root.")
        sys.exit(1)

    results = []
    for dirpath, _, filenames in os.walk(CLOUD_DIR):
        for name in filenames:
            if name.endswith(".sh"):
                filepath = os.path.join(dirpath, name)
                result = check_file(filepath)
                if result is not None:
                    results.append(result)

    if not results:
        print("[INFO] No scripts with a recognizable root-path pattern found.")
        return

    results.sort(key=lambda r: (not r["ok"], r["file"]))

    fail_count = sum(1 for r in results if not r["ok"])

    print()
    print("=" * 70)
    print(" CLOUD SCRIPT ROOT-PATH DEPTH CHECK")
    print("=" * 70)
    print()

    for r in results:
        status = "[OK]  " if r["ok"] else "[FAIL]"
        print(f"{status} {r['file']}")
        print(f"       resolves to: {r['resolved']}")
        if not r["ok"]:
            print(f"       (relative path used: {r['relpath']})")
        print()

    print("=" * 70)
    print(f" {len(results)} script(s) checked, {fail_count} failing")
    print("=" * 70)
    print()

    sys.exit(1 if fail_count > 0 else 0)


if __name__ == "__main__":
    main()
