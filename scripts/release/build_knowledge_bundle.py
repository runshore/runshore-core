#!/usr/bin/env python3
"""Build the reviewed, text-only Ask AI knowledge bundle from its allowlist."""

from __future__ import annotations

import argparse
import json
import re
import shutil
import sys
from pathlib import Path

MAX_FILE_BYTES = 512 * 1024
ALLOWED_SUFFIXES = {".md", ".sh", ".py", ".sql", ".go", ".yaml", ".yml", ".tf", ".js", ".jsx", ".ts", ".tsx"}
HELD_BACK = {
    "tools/check_mysql_db.sh",
    "tools/check_mysql_workload_activity.sh",
}
SECRET_PATTERNS = [
    re.compile(rb"\b[a-z0-9_.-]*(?:password|passwd|pwd|secret|token|api[_-]?key|access[_-]?key|license[_-]?key|private[_-]?key|connection[_-]?string|authorization|dsn)\b\s*[:=]\s*(?:\"[^\"]+\"|'[^']+'|[^\s,;&]+)", re.I),
    re.compile(rb"\bAKIA[0-9A-Z]{16}\b"),
    re.compile(rb"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-ant-[A-Za-z0-9_-]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|NRAK-[A-Z0-9]{10,}|NRII-[A-Za-z0-9_-]{10,}|AIza[0-9A-Za-z_-]{30,})\b"),
    re.compile(rb"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    re.compile(rb"[a-zA-Z][a-zA-Z0-9+.\-]*://[^:/@\s]+:[^@\s]+@"),
]


def entries(manifest: Path) -> list[str]:
    result: list[str] = []
    for lineno, raw in enumerate(manifest.read_text(encoding="utf-8").splitlines(), 1):
        value = raw.strip()
        if not value or value.startswith("#"):
            continue
        path = Path(value)
        if path.is_absolute() or ".." in path.parts or "\\" in value:
            raise ValueError(f"manifest line {lineno}: path must stay repository-relative")
        if value in HELD_BACK:
            raise ValueError(f"manifest line {lineno}: source is held pending credential review")
        if value not in result:
            result.append(value)
    if not result:
        raise ValueError("manifest has no source files")
    return result


def check_source(rel: str, source: Path) -> bytes:
    if source.is_symlink() or not source.is_file():
        raise ValueError(f"source missing or is a symlink: {rel}")
    if source.suffix.lower() not in ALLOWED_SUFFIXES:
        raise ValueError(f"unsupported source type: {rel}")
    data = source.read_bytes()
    if len(data) > MAX_FILE_BYTES:
        raise ValueError(f"source exceeds size limit: {rel}")
    if b"\0" in data:
        raise ValueError(f"binary content is not allowed: {rel}")
    findings = [n for n, line in enumerate(data.splitlines(), 1) if any(rx.search(line) for rx in SECRET_PATTERNS)]
    if findings:
        lines = ",".join(str(n) for n in findings)
        raise ValueError(f"possible credential pattern in {rel} at line(s) {lines}; values suppressed")
    return data


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True, help="repository or staged release root")
    parser.add_argument("--output", default="knowledge_bundle", help="bundle directory relative to --root")
    parser.add_argument("--verify", action="store_true", help="verify an existing generated bundle without changing it")
    args = parser.parse_args()
    root = args.root.resolve()
    manifest = root / "knowledge" / "manifest.txt"
    requested_output = Path(args.output)
    output = (requested_output if requested_output.is_absolute() else root / requested_output).resolve()
    output_created = False
    try:
        if output.exists():
            if not args.verify:
                raise ValueError("bundle output already exists; refusing to overwrite it")
        elif args.verify:
            raise ValueError("bundle output is missing")
        files = entries(manifest)
        checked: list[tuple[str, bytes]] = []
        for rel in files:
            checked.append((rel, check_source(rel, root / rel)))
        bundle_manifest = json.dumps({"format": 1, "files": files}, indent=2) + "\n"
        if args.verify:
            expected = {rel: data for rel, data in checked}
            expected["BUNDLE-MANIFEST.json"] = bundle_manifest.encode()
            actual = {
                path.relative_to(output).as_posix()
                for path in output.rglob("*")
                if path.is_file() and not path.is_symlink()
            }
            if actual != set(expected):
                raise ValueError("generated bundle file inventory differs from the reviewed manifest")
            for rel, data in expected.items():
                if (output / rel).read_bytes() != data:
                    raise ValueError(f"generated bundle content differs from approved source: {rel}")
        else:
            output.mkdir(parents=True)
            output_created = True
            for rel, data in checked:
                target = output / rel
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(data)
            (output / "BUNDLE-MANIFEST.json").write_text(bundle_manifest, encoding="utf-8")
    except (OSError, ValueError) as exc:
        print(f"knowledge bundle: {exc}", file=sys.stderr)
        if output_created and output.exists():
            shutil.rmtree(output)
        return 1
    print(f"knowledge bundle {'verified' if args.verify else 'created'}: {len(files)} reviewed text files")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
