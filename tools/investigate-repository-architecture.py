#!/usr/bin/env python3
"""
RunShore V2 Repository Architecture Investigation

Read-only repository inspection.
Produces a Markdown report outside the repository.

Does not execute project scripts or inspect secret values.
"""

from pathlib import Path
from datetime import datetime, timezone
from collections import Counter
import subprocess
import sys
import json
import re

ROOT = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()

STAMP = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
OUTPUT = Path("/tmp") / f"runshore-architecture-investigation-{STAMP}.md"

EXCLUDED_DIRS = {
    ".git", ".svn", ".hg",
    "node_modules", "vendor", "__pycache__",
    ".venv", "venv", "dist", "build",
    "coverage", ".next", ".vite",
    "runtime", "logs", "backups",
    "data", "secrets", "certs",
    "certificates", "private",
    "target", "tmp", "temp"
}

SECRET_NAME = re.compile(
    r"(^\.env|secret|credential|password|token|private.key|"
    r"id_rsa|id_ed25519|\.pem$|\.p12$|\.pfx$|\.key$)",
    re.IGNORECASE
)

SAFE_MANIFESTS = {
    "package.json", "go.mod", "Cargo.toml",
    "pyproject.toml", "requirements.txt",
    "Chart.yaml", "composer.json",
    "Makefile", "Dockerfile"
}

DOC_SUFFIXES = {".md", ".rst", ".txt"}

CODE_SUFFIXES = {
    ".go", ".py", ".js", ".jsx", ".ts", ".tsx",
    ".sh", ".bash", ".sql", ".tf", ".hcl",
    ".yaml", ".yml", ".json", ".toml",
    ".dockerfile"
}


def run_git(*args):
    try:
        result = subprocess.run(
            ["git", "-C", str(ROOT), *args],
            capture_output=True,
            text=True,
            timeout=10
        )
        return result.stdout.strip() if result.returncode == 0 else "Unavailable"
    except Exception:
        return "Unavailable"


def safe_read(path, limit=12000):
    """Read only explicitly permitted documentation/manifests."""
    try:
        if SECRET_NAME.search(path.name):
            return None
        if path.is_symlink() or not path.is_file():
            return None
        if path.stat().st_size > limit:
            return None
        return path.read_text(encoding="utf-8", errors="replace")
    except (OSError, PermissionError):
        return None


def safe_entries(directory):
    try:
        return sorted(
            (
                p for p in directory.iterdir()
                if not SECRET_NAME.search(p.name)
                and not p.is_symlink()
            ),
            key=lambda p: (not p.is_dir(), p.name.lower())
        )
    except (OSError, PermissionError):
        return []


def relative(path):
    return str(path.relative_to(ROOT))


def collect_tree():
    lines = []
    count = 0

    def walk(directory, depth):
        nonlocal count

        if depth > 3 or count >= 600:
            return

        entries = safe_entries(directory)

        for path in entries:
            if count >= 600:
                break

            if path.is_dir() and path.name in EXCLUDED_DIRS:
                continue

            lines.append(
                "  " * depth
                + ("[DIR] " if path.is_dir() else "[FILE] ")
                + path.name
            )
            count += 1

            if path.is_dir():
                walk(path, depth + 1)

    walk(ROOT, 0)
    return lines


def collect_files():
    result = []

    for path in ROOT.rglob("*"):
        try:
            if path.is_symlink() or not path.is_file():
                continue

            rel_parts = path.relative_to(ROOT).parts

            if any(part in EXCLUDED_DIRS for part in rel_parts):
                continue

            if any(SECRET_NAME.search(part) for part in rel_parts):
                continue

            result.append(path)

        except (OSError, ValueError):
            continue

    return result


def markdown_sections(files):
    documents = []

    for path in files:
        if path.suffix.lower() not in DOC_SUFFIXES:
            continue

        content = safe_read(path, 20000)
        if content is None:
            continue

        headings = []

        for line in content.splitlines():
            match = re.match(r"^\s{0,3}(#{1,4})\s+(.+)", line)
            if match:
                headings.append(
                    f"{match.group(1)} {match.group(2).strip()}"
                )

        if headings:
            documents.append((relative(path), headings[:20]))

    return documents


def collect_manifests(files):
    manifests = []

    for path in files:
        if path.name not in SAFE_MANIFESTS:
            continue

        content = safe_read(path, 12000)
        if content is None:
            continue

        if path.name == "package.json":
            try:
                data = json.loads(content)
                manifests.append((
                    relative(path),
                    {
                        "name": data.get("name"),
                        "version": data.get("version"),
                        "scripts": sorted(data.get("scripts", {}).keys()),
                        "dependencies": sorted(
                            data.get("dependencies", {}).keys()
                        ),
                        "devDependencies": sorted(
                            data.get("devDependencies", {}).keys()
                        )
                    }
                ))
            except Exception:
                manifests.append((relative(path), "JSON parse failed"))

        elif path.name == "go.mod":
            first_lines = content.splitlines()[:12]
            manifests.append((relative(path), first_lines))

        elif path.name in {"pyproject.toml", "Cargo.toml"}:
            headings = [
                line.strip()
                for line in content.splitlines()
                if re.match(r"^\s*\[", line)
            ]
            manifests.append((relative(path), headings[:20]))

        elif path.name == "requirements.txt":
            entries = [
                line.strip()
                for line in content.splitlines()
                if line.strip() and not line.lstrip().startswith("#")
            ]
            manifests.append((relative(path), entries[:30]))

        elif path.name == "Chart.yaml":
            manifests.append((
                relative(path),
                content.splitlines()[:15]
            ))

        elif path.name == "Makefile":
            targets = [
                line.strip()
                for line in content.splitlines()
                if re.match(r"^[A-Za-z0-9_.-]+:", line)
            ]
            manifests.append((relative(path), targets[:40]))

        else:
            # Dockerfile: record only instruction names, not values.
            instructions = []
            for line in content.splitlines():
                match = re.match(r"^\s*([A-Z]+)\b", line)
                if match:
                    instructions.append(match.group(1))
            manifests.append((
                relative(path),
                instructions[:40]
            ))

    return manifests


def count_by_area(files):
    areas = Counter()
    extensions = Counter()

    for path in files:
        rel = path.relative_to(ROOT)

        area = rel.parts[0] if len(rel.parts) > 1 else "(root)"
        areas[area] += 1

        ext = path.suffix.lower() or "(no extension)"
        extensions[ext] += 1

    return areas, extensions


def classify_evidence(files):
    names = [str(p.relative_to(ROOT)).lower() for p in files]

    groups = {
        "Application engineering": [
            "package.json", ".jsx", ".tsx", ".vite",
            "vite.config", "react"
        ],
        "Database engineering": [
            "mysql", "postgres", "mongodb",
            "sybase", "ase", "pxc", "database"
        ],
        "Platform engineering": [
            "kubernetes", "containerd", "helm",
            "k3s", "operator", "platform"
        ],
        "Observability": [
            "pmm", "prometheus", "grafana",
            "newrelic", "splunk", "cloudwatch",
            "datadog", "observability", "monitoring"
        ],
        "AI engineering": [
            "/ai/", "ai-", "agent", "diagnostic",
            "insight", "llm"
        ],
        "Infrastructure automation": [
            ".tf", "terraform", "deploy",
            "install", "setup", "bootstrap",
            "gitops", "workflow"
        ],
        "Knowledge engineering": [
            ".md", "documentation", "docs/",
            "guide", "runbook", "tutorial"
        ]
    }

    findings = {}

    for category, terms in groups.items():
        matches = sorted({
            name for name in names
            if any(term in name for term in terms)
        })

        findings[category] = matches[:35]

    return findings


def main():
    if not ROOT.is_dir():
        sys.exit(f"ERROR: Repository directory not found: {ROOT}")

    files = collect_files()
    tree = collect_tree()
    areas, extensions = count_by_area(files)
    manifests = collect_manifests(files)
    documents = markdown_sections(files)
    evidence = classify_evidence(files)

    branch = run_git("branch", "--show-current")
    commit = run_git("rev-parse", "--short", "HEAD")
    status = run_git("status", "--short")

    lines = []

    def add(value=""):
        lines.append(str(value))

    add("# RunShore V2 — Repository Architecture Investigation")
    add()
    add(f"- Investigation time: {datetime.now(timezone.utc).isoformat()}")
    add(f"- Repository: `{ROOT}`")
    add(f"- Git branch: `{branch}`")
    add(f"- Git commit: `{commit}`")
    add(f"- Files inspected by metadata: {len(files)}")
    add()
    add("## 1. Executive overview")
    add()
    add(
        "This report records repository evidence to support an "
        "engineering architecture overview. Directory and filename "
        "evidence does not independently prove that a feature is "
        "complete, operational or production-certified."
    )
    add()
    add("## 2. Repository structure")
    add()
    add("```text")
    add(ROOT.name + "/")
    for item in tree:
        add(item)
    add("```")
    add()
    add("## 3. File distribution by top-level area")
    add()
    add("| Area | File count |")
    add("|---|---:|")
    for area, count in areas.most_common():
        add(f"| `{area}` | {count} |")
    add()
    add("## 4. File types")
    add()
    add("| Extension | Count |")
    add("|---|---:|")
    for ext, count in extensions.most_common(25):
        add(f"| `{ext}` | {count} |")
    add()
    add("## 5. Project manifests and build evidence")
    add()
    if not manifests:
        add("No permitted project manifests were identified.")
    for filename, details in manifests[:70]:
        add(f"### `{filename}`")
        add("```text")
        if isinstance(details, dict):
            add(json.dumps(details, indent=2))
        else:
            for item in details:
                add(item)
        add("```")
        add()
    add("## 6. Engineering capability evidence")
    add()
    add(
        "The following matches are filename/path indicators. "
        "They are investigation leads, not proof of working features."
    )
    add()

    for category, matches in evidence.items():
        add(f"### {category}")
        if matches:
            for match in matches:
                add(f"- `{match}`")
        else:
            add("- No matching path evidence identified.")
        add()

    add("## 7. Documentation and architecture headings")
    add()
    if not documents:
        add("No documentation headings were found.")
    for filename, headings in documents[:70]:
        add(f"### `{filename}`")
        for heading in headings:
            add(f"- {heading}")
        add()

    add("## 8. Implementation script inventory")
    add()
    scripts = [
        p for p in files
        if p.suffix.lower() in {".sh", ".py", ".ps1"}
    ]

    add(f"Total discovered scripts: {len(scripts)}")
    add()
    for path in scripts[:100]:
        add(f"- `{relative(path)}`")
    if len(scripts) > 100:
        add(f"- ... and {len(scripts) - 100} additional scripts")
    add()

    add("## 9. Git working-tree evidence")
    add()
    add("```text")
    add(status if status else "Clean working tree or no status output")
    add("```")
    add()
    add(
        "Git status is reported for context only. No files were "
        "staged, committed, reset or modified by this investigation."
    )
    add()
    add("## 10. Investigation limitations")
    add()
    add("- Application and deployment scripts were not executed.")
    add("- Runtime data, logs, backups and dependency directories were excluded.")
    add("- Secret-like filenames and sensitive directories were excluded.")
    add("- Secret values and environment variable contents were not inspected.")
    add("- Code was not statically analysed for execution paths or correctness.")
    add("- File presence does not establish functional completeness.")
    add("- Production readiness requires separate validation and testing.")
    add()
    add("## 11. Recommended next investigation")
    add()
    add(
        "Review the actual implementation of db-platform/, "
        "observability/, platform/ and ai/ where present. "
        "Inspect entry points, API routes, deployment definitions, "
        "tests and documented workflows before assigning maturity levels."
    )

    OUTPUT.write_text("\n".join(lines) + "\n", encoding="utf-8")

    print()
    print("INVESTIGATION COMPLETED")
    print("----------------------")
    print(f"Repository: {ROOT}")
    print(f"Files inventoried: {len(files)}")
    print(f"Scripts identified: {len(scripts)}")
    print(f"Report: {OUTPUT}")
    print()
    print("No application or deployment scripts were executed.")
    print("No repository source files were modified.")


if __name__ == "__main__":
    main()
