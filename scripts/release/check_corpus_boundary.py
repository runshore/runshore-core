#!/usr/bin/env python3
"""Release-time check of the Ask AI knowledge corpus (r5 corpus boundary).

WHAT IT CHECKS
  Every source listed (not commented out) in knowledge/manifest.txt is scanned for
  three things that must not reach a customer unreviewed:
    dev command    docker run / docker exec / docker build, and the word minikube
    private path   a real user folder such as /Users/<name>, /home/<name> or
                   C:\\Users\\<name>  (placeholders like /Users/you are fine)
    LAN address    10.x.x.x, 192.168.x.x and 172.16-31.x.x addresses
  Secrets are NOT checked here: build_knowledge_bundle.py and package_release.sh
  already block credentials.

HOW IT DECIDES (warn only, block new hits)
  - No knowledge/corpus-review-accepted.txt yet: every hit is reported as a
    warning and the check passes. Nothing is blocked until a person has reviewed
    the hits and accepted them.
  - After "--accept": only a hit that is NEW since the review fails the check.
    Accepted hits are counted per file and rule, so editing a line does not make
    an accepted hit "new", but adding another one does.

USAGE
  python3 scripts/release/check_corpus_boundary.py [--root DIR]   check
  python3 scripts/release/check_corpus_boundary.py --accept       record the
      current hits as reviewed (writes knowledge/corpus-review-accepted.txt)

Exit codes: 0 = pass (warnings allowed), 1 = new hits, 2 = could not run.
Held sources (manifest lines starting with "# HELD") are not scanned: they are
not shipped. Nothing is changed except the accepted file written by --accept.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ACCEPTED_NAME = "knowledge/corpus-review-accepted.txt"
PLACEHOLDER_NAMES = {
    "you", "user", "username", "name", "yourname", "your-name", "your_name",
    "me", "someone", "example", "youruser", "your-user", "your_user",
}

DEV_COMMAND = re.compile(r"\bdocker\s+(?:run|exec|build)\b|\bminikube\b", re.I)
PRIVATE_PATH = re.compile(
    r"/(?:Users|home)/([^/\s`'\"]+)|[A-Za-z]:\\Users\\([^\\\s`'\"]+)", re.I
)
LAN_ADDRESS = re.compile(
    r"\b(?:10(?:\.\d{1,3}){3}|192\.168(?:\.\d{1,3}){2}|172\.(?:1[6-9]|2\d|3[01])(?:\.\d{1,3}){2})\b"
)

RULES = ("dev command", "private path", "LAN address")


def is_placeholder(name: str) -> bool:
    n = name.strip().lower()
    return n in PLACEHOLDER_NAMES or n[:1] in ("<", "$", "{", "~", "*", "%")


def line_hits(line: str) -> list[str]:
    found: list[str] = []
    if DEV_COMMAND.search(line):
        found.append("dev command")
    for m in PRIVATE_PATH.finditer(line):
        if not is_placeholder(m.group(1) or m.group(2) or ""):
            found.append("private path")
            break
    if LAN_ADDRESS.search(line):
        found.append("LAN address")
    return found


def shipped_sources(root: Path) -> list[str]:
    manifest = root / "knowledge" / "manifest.txt"
    if not manifest.is_file():
        raise FileNotFoundError(f"{manifest} not found")
    out: list[str] = []
    for raw in manifest.read_text(encoding="utf-8").splitlines():
        value = raw.strip()
        if value and not value.startswith("#") and value not in out:
            out.append(value)
    return out


def scan(root: Path) -> dict[tuple[str, str], list[int]]:
    """Returns {(path, rule): [line numbers]} for every shipped source."""
    hits: dict[tuple[str, str], list[int]] = {}
    for rel in shipped_sources(root):
        source = root / rel
        if not source.is_file():
            continue
        text = source.read_text(encoding="utf-8", errors="replace")
        for number, line in enumerate(text.splitlines(), 1):
            for rule in line_hits(line):
                hits.setdefault((rel, rule), []).append(number)
    return hits


def read_accepted(root: Path) -> dict[tuple[str, str], int] | None:
    path = root / ACCEPTED_NAME
    if not path.is_file():
        return None
    accepted: dict[tuple[str, str], int] = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        value = raw.strip()
        if not value or value.startswith("#"):
            continue
        rel, rule, count = value.split("|")
        accepted[(rel, rule)] = int(count)
    return accepted


def write_accepted(root: Path, hits: dict[tuple[str, str], list[int]]) -> int:
    lines = [
        "# Ask AI corpus review: hits a person has looked at and accepted.",
        "# Format: path|rule|number of lines. A release fails only when a file has MORE",
        "# hits of a rule than recorded here. Refresh with:",
        "#   python3 scripts/release/check_corpus_boundary.py --accept",
    ]
    for (rel, rule), numbers in sorted(hits.items()):
        lines.append(f"{rel}|{rule}|{len(numbers)}")
    (root / ACCEPTED_NAME).write_text("\n".join(lines) + "\n", encoding="utf-8")
    return len(hits)


def describe(rel: str, rule: str, numbers: list[int]) -> str:
    shown = ",".join(str(n) for n in numbers[:6]) + (",..." if len(numbers) > 6 else "")
    return f"{rule:<12} {rel}  x{len(numbers)} (lines {shown})"


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--accept", action="store_true", help="record the current hits as reviewed")
    args = parser.parse_args(argv)
    root = args.root.resolve()
    try:
        hits = scan(root)
        count = len(shipped_sources(root))
        accepted = read_accepted(root)
    except (OSError, ValueError) as err:
        print(f"[FAIL] corpus boundary check could not run: {err}")
        return 2

    if args.accept:
        n = write_accepted(root, hits)
        print(f"Recorded {n} reviewed hit group(s) in {ACCEPTED_NAME}. Commit that file.")
        return 0

    print(f"Ask AI corpus boundary: {count} shipped source(s) scanned.")
    if accepted is None:
        if not hits:
            print("[OK]   no dev-only commands, personal paths or LAN addresses found.")
            return 0
        print(f"[WARN] {len(hits)} hit group(s) have not been reviewed yet "
              f"(no {ACCEPTED_NAME}). Warning only; nothing is blocked.")
        for (rel, rule), numbers in sorted(hits.items()):
            print("       " + describe(rel, rule, numbers))
        print("       Review them, fix any that are wrong, then run with --accept to record the rest.")
        return 0

    new = {k: v for k, v in hits.items() if len(v) > accepted.get(k, 0)}
    unchanged = len(hits) - len(new)
    if new:
        print(f"[FAIL] {len(new)} NEW hit group(s) since the last review:")
        for (rel, rule), numbers in sorted(new.items()):
            extra = len(numbers) - accepted.get((rel, rule), 0)
            print("       " + describe(rel, rule, numbers) + f"  ({extra} new)")
        print("       Fix them, or review and accept with --accept.")
        return 1
    print(f"[OK]   no new hits ({unchanged} accepted hit group(s) unchanged).")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
